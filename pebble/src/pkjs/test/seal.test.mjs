import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createCipheriv, createHash, createHmac, randomBytes } from 'node:crypto'
import { createRequire } from 'node:module'
import { test } from 'node:test'

const S = createRequire(import.meta.url)('../shared/seal.js')
const hex = (bytes) => Buffer.from(bytes).toString('hex')

test('hashing is SHA-256, at every length around a block', () => {
  for (let length = 0; length < 200; length++) {
    const data = randomBytes(length), key = randomBytes(length)
    assert.equal(hex(S.sha256(data)), createHash('sha256').update(data).digest('hex'))
    assert.equal(hex(S.hmac(key, data)), createHmac('sha256', key).update(data).digest('hex'))
  }
})

test('sealing is ChaCha20-Poly1305', () => {
  for (let round = 0; round < 300; round++) {
    const key = randomBytes(32), nonce = randomBytes(12), extra = randomBytes(round % 40)
    // All ones is where a slip in the arithmetic of the tag shows.
    const plain = round % 3 ? randomBytes(round) : Buffer.alloc(round, 255)
    const cipher = createCipheriv('chacha20-poly1305', key, nonce, { authTagLength: 16 })
    cipher.setAAD(extra)
    const expected = Buffer.concat([cipher.update(plain), cipher.final()])
    const sealed = S.chacha20(key, nonce, 1, plain)
    assert.equal(hex(sealed), hex(expected))
    assert.equal(hex(S.tagOf(key, nonce, extra, sealed)), hex(cipher.getAuthTag()))
  }
})

test('messages are the ones Yap holds as golden vectors', () => {
  const script = new URL('../../../../scripts/phone-sync-e2ee-vectors.mjs', import.meta.url).pathname
  const golden = execFileSync(process.execPath, [script], { encoding: 'utf8' })
  const run = (from) => Uint8Array.from({ length: 16 }, (_, i) => from + i)
  const keys = new S.Keys(/token = "([0-9a-f]+)"/.exec(golden)[1])
  assert.ok(golden.includes(`"${hex(keys.id)}"`))
  const sealed = S.seal(keys, {
    direction: 1, salt: run(0x10), instance: run(0x40), sequence: 7, timestamp: 1_800_000_000_000, method: 'POST', target: '/v1/sync',
    frame: S.frame({ 'content-type': 'application/json' }, S.utf8('{"text":"Pick up oat milk — 牛奶"}')),
  })
  assert.ok(golden.includes(hex(sealed.header)), 'header')
  assert.ok(golden.includes(hex(sealed.body)), 'body')
})

test('an answer is taken only from the Mac, to this request, unchanged', () => {
  const keys = new S.Keys('a'), salt = randomBytes(16)
  const body = S.utf8('{"ok":true}')
  const answer = (over = {}) => {
    const message = { direction: 2, salt: randomBytes(16), instance: randomBytes(16), sequence: 0, timestamp: 5, method: 'GET', target: '/x', requestSalt: salt, frame: S.frame({ a: 'b' }, body), ...over }
    const { header, body: rest } = S.seal(over.keys ?? keys, message)
    return Uint8Array.from([...header, ...rest])
  }
  const open = (bytes) => S.open(keys, bytes, 'GET', '/x', salt)
  assert.equal(S.fromUTF8(open(answer()).body), '{"ok":true}')
  assert.equal(open(answer({ keys: new S.Keys('b') })), null)
  assert.equal(open(answer({ requestSalt: randomBytes(16) })), null)
  assert.equal(open(answer({ direction: 1 })), null)
  assert.equal(open(answer({ target: '/y' })), null)
  const bytes = answer()
  for (const at of [3, 60, 80, 110, bytes.length - 1]) {
    const changed = Uint8Array.from(bytes)
    changed[at] ^= 1
    assert.equal(open(changed), null, String(at))
  }
  assert.equal(open(new Uint8Array(0)), null)
})

test('text and base64 go there and back', () => {
  assert.equal(S.fromUTF8(S.utf8('Ensō 墨 🖋')), 'Ensō 墨 🖋')
  for (let length = 0; length < 50; length++) {
    const data = randomBytes(length)
    assert.equal(S.base64(data), data.toString('base64'))
    assert.equal(hex(S.fromBase64(data.toString('base64url'))), hex(data))
  }
})

test('a second of audio is sealed quickly', () => {
  const sealer = new S.Sealer('a'.repeat(64)), audio = randomBytes(32_000)
  sealer.seal('POST', '/x', {}, audio)
  const started = performance.now()
  for (let i = 0; i < 10; i++) sealer.seal('POST', '/x', {}, audio)
  assert.ok((performance.now() - started) / 10 < 50)
})
