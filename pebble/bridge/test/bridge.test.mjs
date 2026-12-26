import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { afterEach, beforeEach, test } from 'node:test'
import { writePrivate } from '../lib/files.mjs'
import { isGhost, isLocked, refusal } from '../lib/privacy.mjs'
import { Bridge, tailscaleAddress } from '../lib/server.mjs'
import { pcmOf, wavHeader } from '../lib/wav.mjs'
import { ambientState, Yap } from '../lib/yap.mjs'
import { fakeYap } from './fake-yap.mjs'

let fake, yap, bridge, server, base, token, logged

beforeEach(async () => {
  fake = await fakeYap()
  yap = new Yap(fake.paths, { port: fake.port, env: {}, token: () => fake.token })
  yap.run = async (args) => {
    fake.ran.push(args)
    await fake.onRun?.(args)
    return { text: 'buy oat milk' }
  }
  logged = []
  bridge = new Bridge(fake.paths, yap, (line) => logged.push(line))
  server = bridge.createServer()
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
  base = `http://127.0.0.1:${server.address().port}`
  writePrivate(fake.paths.pairing, JSON.stringify({ code: '123456', expiresAt: Date.now() + 60_000, guesses: 0 }))
  token = (await call('POST', '/v1/pair', { code: '123456' })).body.token
})

afterEach(async () => {
  bridge.close()
  server.closeAllConnections()
  await new Promise((resolve) => server.close(resolve))
  await bridge.captures.queue
  await fake.close()
})

async function call(method, route, body, headers = {}) {
  const raw = Buffer.isBuffer(body)
  const response = await fetch(base + route, {
    method, body: body === undefined ? undefined : raw ? body : JSON.stringify(body),
    headers: { ...(token && { authorization: `Bearer ${token}` }), ...headers },
  })
  return { status: response.status, body: await response.json() }
}

/** `seconds` of a tone, framed as the phone frames it. */
function speech(seconds, amplitude = 8000) {
  const pcm = Buffer.alloc(seconds * 32_000)
  for (let i = 0; i < pcm.length / 2; i++) pcm.writeInt16LE(Math.round(amplitude * Math.sin(i / 6)), i * 2)
  return Buffer.concat([wavHeader(pcm.length), pcm])
}

const start = async (kind) => (await call('POST', '/v1/audio/start', { kind })).body.id
const chunk = (id, seq, wav = speech(1)) => call('POST', `/v1/audio/${id}/chunk?seq=${seq}`, wav)
const finish = (id) => call('POST', `/v1/audio/${id}/finish`, {})
const spooled = () => fs.readdirSync(fake.paths.captures)
const sessions = () => (fs.existsSync(fake.paths.meetings) ? fs.readdirSync(fake.paths.meetings) : [])

// MARK: The locks

test('whatever cannot be read about the lock counts as locked', () => {
  assert.equal(isLocked(fake.paths, {}), false)
  for (const config of ['{', '[]', 'null', '{}', { ambientEncryptWithSecureEnclave: true }, { ambientEncryptWithSecureEnclave: null },
    { ambientEncryptWithSecureEnclave: false, privacyLockEnabled: true }, { ambientEncryptWithSecureEnclave: false, privacyLockEnabled: 'no' }]) {
    fake.config(config)
    assert.equal(isLocked(fake.paths, {}), true, JSON.stringify(config))
  }
  fs.rmSync(fake.paths.yapConfig)
  assert.equal(isLocked(fake.paths, {}), true, 'missing')
  fs.mkdirSync(fake.paths.yapConfig)
  assert.equal(isLocked(fake.paths, {}), true, 'unreadable')
})

test('the environment and the watch lock too', () => {
  assert.equal(isLocked(fake.paths, { YAP_PRIVACY_LOCK: '1' }), true)
  writePrivate(fake.paths.lock, '')
  assert.equal(isLocked(fake.paths, {}), true)
})

test('Ghost Mode is read as Yap writes it, and counts as on when it cannot be', () => {
  const swift = (seconds) => Date.now() / 1000 - 978_307_200 + seconds
  assert.equal(isGhost(fake.paths), false)
  for (const [state, on] of [[{ active: false }, false], [{ active: true }, true], [{ active: true, expiresAt: swift(60) }, true],
    [{ active: true, expiresAt: swift(-60) }, false], ['{', true], [{}, true]]) {
    fake.ghost(state)
    assert.equal(isGhost(fake.paths), on, JSON.stringify(state))
  }
})

test('Ambient is told from what Yap prints, and an unknown phase is held', () => {
  assert.equal(ambientState('on (Capturing speech · Default input (MacBook Pro Microphone))'), 'listening')
  assert.equal(ambientState('on (Privacy muted until 3:40 PM · Built-in)'), 'paused')
  assert.equal(ambientState('on (Paused · Built-in)'), 'held')
  assert.equal(ambientState('on (Something new)'), 'held')
  assert.equal(ambientState('off (Off)'), 'off')
  assert.equal(ambientState(undefined), 'unknown')
})

test('what stops which recording', () => {
  const open = { locked: false, ghost: false, ambient: 'listening', meeting: 'none' }
  for (const kind of ['note', 'ambient', 'meeting']) {
    assert.equal(refusal(kind, open), null)
    assert.equal(refusal(kind, { ...open, locked: true }), 'locked')
    assert.equal(refusal(kind, { ...open, locked: undefined }), 'locked')
    assert.equal(refusal(kind, { ...open, ambient: 'paused' }), 'paused')
    assert.equal(refusal(kind, { ...open, ambient: 'unknown' }), 'yap_off')
  }
  assert.equal(refusal('note', { ...open, ghost: true }), null)
  assert.equal(refusal('ambient', { ...open, ghost: true }), 'ghost')
  assert.equal(refusal('meeting', { ...open, ghost: true }), 'ghost')
  assert.equal(refusal('meeting', { ...open, ambient: 'held' }), 'held')
  assert.equal(refusal('meeting', { ...open, ambient: 'off' }), null)
})

// MARK: Who may ask

test('nothing is answered without the token, or to a web page', async () => {
  const kept = token
  token = null
  for (const route of ['GET /v1/status', 'POST /v1/action', 'POST /v1/audio/start']) {
    const [method, where] = route.split(' ')
    assert.equal((await call(method, where, method === 'POST' ? {} : undefined)).status, 401)
  }
  token = 'a'.repeat(64)
  assert.equal((await call('GET', '/v1/status')).status, 401)
  token = kept
  assert.equal((await call('GET', '/v1/status', undefined, { origin: 'http://example.com' })).status, 403)
})

test('a pairing code works once, and not after five wrong guesses', async () => {
  assert.equal((await call('POST', '/v1/pair', { code: '123456' })).status, 403)
  writePrivate(fake.paths.pairing, JSON.stringify({ code: '654321', expiresAt: Date.now() + 60_000, guesses: 0 }))
  for (let i = 0; i < 5; i++) assert.equal((await call('POST', '/v1/pair', { code: '000000' })).status, 403)
  assert.equal((await call('POST', '/v1/pair', { code: '654321' })).status, 403)
  writePrivate(fake.paths.pairing, JSON.stringify({ code: '654321', expiresAt: Date.now() - 1, guesses: 0 }))
  assert.equal((await call('POST', '/v1/pair', { code: '654321' })).status, 403)
})

test('the token is kept only as a hash, for this user alone', () => {
  assert.ok(!fs.readFileSync(fake.paths.settings, 'utf8').includes(token))
  assert.equal(fs.statSync(fake.paths.settings).mode & 0o777, 0o600)
})

test('only a Tailscale address is one', () => {
  const at = (address) => tailscaleAddress({ en0: [{ family: 'IPv4', address }] })
  assert.equal(at('100.64.0.1'), '100.64.0.1')
  assert.equal(at('100.128.0.1'), null)
  assert.equal(at('192.168.0.9'), null)
})

// MARK: Status

test('locked, the watch is told that and nothing else', async () => {
  assert.equal((await call('GET', '/v1/status')).body.line, fake.line)
  fake.config({ ambientEncryptWithSecureEnclave: true })
  assert.deepEqual((await call('GET', '/v1/status')).body, { state: 'locked' })
  fake.config({ ambientEncryptWithSecureEnclave: false })
  fake.vaultLocked = true
  assert.deepEqual((await call('GET', '/v1/status')).body, { state: 'locked' })
})

test('no words and no alert while paused, in Ghost Mode, or with Yap gone', async () => {
  writePrivate(fake.paths.alert, JSON.stringify({ id: 7, kind: 'name', at: Date.now() }))
  assert.deepEqual((await call('GET', '/v1/status')).body.alert, { id: 7, kind: 'name' })
  const silent = async (why) => {
    const { body } = await call('GET', '/v1/status')
    assert.equal(body.line, '', why)
    assert.equal(body.alert, undefined, why)
  }
  fake.phase = 'on (Privacy muted)'
  await silent('muted')
  fake.phase = 'on (Paused)'
  await silent('held')
  fake.phase = 'on (Listening quietly)'
  fake.ghost({ active: true })
  await silent('ghost')
  fake.ghost({ active: false })
  await fake.stopSocket()
  await silent('gone')
})

// MARK: Recording

test('a voice note comes back as words, then goes to Yap', async () => {
  const id = await start('note')
  assert.equal((await chunk(id, 0)).status, 200)
  assert.equal((await chunk(id, 0)).status, 200, 'sent twice, taken once')
  assert.equal((await chunk(id, 1)).status, 200)
  assert.deepEqual((await finish(id)).body, { text: 'buy oat milk' })
  await bridge.captures.queue
  const folder = path.join(fake.paths.meetings, id)
  const wav = fs.readFileSync(path.join(folder, 'mic/chunk-0000.wav'))
  assert.equal(pcmOf(wav).length, 2 * 32_000)
  assert.deepEqual(fake.ran.map((args) => args[0]), ['transcribe', 'meeting-finalize'])
  assert.deepEqual(spooled(), [])
})

test('an Ambient recording is kept as one, with its moments', async () => {
  const id = await start('ambient')
  await chunk(id, 0)
  assert.deepEqual((await call('POST', '/v1/action', { action: 'mark' })).body, { ok: true })
  assert.equal((await call('GET', '/v1/status')).body.marks, 1)
  await finish(id)
  await bridge.captures.queue
  const read = (name) => JSON.parse(fs.readFileSync(path.join(fake.paths.meetings, id, name), 'utf8'))
  assert.equal(read('transcript.json').isAmbient, true)
  assert.equal(read('moments.json')[0].timestampSeconds, 1)
  assert.deepEqual(fake.actions, [], 'the moment is in the recording, not in what the Mac hears')
})

test('a lock in the middle of a recording ends it and leaves nothing of it', async () => {
  for (const kind of ['note', 'ambient', 'meeting']) {
    fake.config({ ambientEncryptWithSecureEnclave: false })
    const id = await start(kind)
    await chunk(id, 0)
    fake.config('{ damaged')
    assert.deepEqual(await chunk(id, 1), { status: 423, body: { error: 'locked' } })
    assert.deepEqual(spooled(), [])
    assert.equal((await call('POST', '/v1/audio/start', { kind })).status, 423)
  }
  assert.deepEqual(sessions(), [])
})

test('a lock while a note is transcribed keeps its words from the watch', async () => {
  const id = await start('note')
  await chunk(id, 0)
  fake.onRun = () => fake.config({ ambientEncryptWithSecureEnclave: true })
  assert.deepEqual(await finish(id), { status: 423, body: { error: 'locked' } })
  await bridge.captures.queue
  assert.deepEqual([spooled(), sessions()], [[], []])
})

test('the watch can lock, and not unlock', async () => {
  const id = await start('meeting')
  await chunk(id, 0)
  assert.deepEqual((await call('POST', '/v1/action', { action: 'lock' })).body, { ok: true })
  assert.deepEqual(fake.asked, ['ambient-pause'])
  assert.deepEqual(spooled(), [])
  for (const action of ['resume', 'unlock', 'meetingStart', 'mark']) {
    assert.equal((await call('POST', '/v1/action', { action })).status, 423, action)
  }
  assert.deepEqual((await call('GET', '/v1/status')).body, { state: 'locked' })
})

test('Ghost Mode ends a room recording and drops its last 20 seconds', async () => {
  const id = await start('meeting')
  for (let i = 0; i < 12; i++) await chunk(id, i, speech(2))
  fake.ghost({ active: true })
  assert.deepEqual(await chunk(id, 12), { status: 409, body: { error: 'ghost' } })
  await bridge.captures.queue
  const wav = fs.readFileSync(path.join(fake.paths.meetings, id, 'mic/chunk-0000.wav'))
  assert.equal(pcmOf(wav).length, 4 * 32_000)
})

test('Ghost Mode over less than 20 seconds keeps none of it', async () => {
  const id = await start('ambient')
  await chunk(id, 0)
  fake.phase = 'on (Paused)'
  assert.equal((await chunk(id, 1)).body.error, 'held')
  await bridge.captures.queue
  assert.deepEqual([spooled(), sessions()], [[], []])
})

test('silence, a slip of the finger and foreign audio are not kept', async () => {
  let id = await start('note')
  await chunk(id, 0, speech(1, 0))
  assert.equal((await finish(id)).body.error, 'silent')
  id = await start('note')
  assert.equal((await finish(id)).body.error, 'too_short')
  id = await start('note')
  const foreign = speech(1)
  foreign.writeUInt32LE(44_100, 24)
  assert.equal((await chunk(id, 0, foreign)).status, 400)
  assert.equal((await chunk(id, 5)).body.error, 'out_of_order')
  assert.equal((await chunk('0'.repeat(36), 0)).body.error, 'gone')
  await call('POST', `/v1/audio/${id}/cancel`, {})
  await bridge.captures.queue
  assert.deepEqual([spooled(), sessions()], [[], []])
})

test('a phone that goes away leaves what it sent', async () => {
  const id = await start('meeting')
  await chunk(id, 0)
  bridge.captures.sweep(Date.now() + 60_000)
  assert.equal(bridge.captures.active?.id, id)
  bridge.captures.sweep(Date.now() + 10 * 60_000)
  await bridge.captures.queue
  assert.deepEqual(sessions(), [id])
})

test('a bridge that was stopped takes up what it left, unless locked by now', async () => {
  for (const locked of [false, true]) {
    fake.config({ ambientEncryptWithSecureEnclave: false })
    const id = await start('meeting')
    await chunk(id, 0)
    fake.config({ ambientEncryptWithSecureEnclave: locked })
    const next = new Bridge(fake.paths, yap)
    next.close()
    await next.captures.queue
    assert.equal(sessions().includes(id), !locked)
    assert.deepEqual(spooled(), [])
    if (!locked) assert.equal(pcmOf(fs.readFileSync(path.join(fake.paths.meetings, id, 'mic/chunk-0000.wav'))).length, 32_000)
    bridge.captures.active = null
  }
})

// MARK: Steering

test('steering goes to Yap, and what Yap cannot do is said', async () => {
  const act = async (action) => (await call('POST', '/v1/action', { action })).body
  assert.equal((await act('pause')).ok, true)
  assert.equal((await call('GET', '/v1/status')).body.state, 'paused')
  assert.equal((await act('resume')).ok, true)
  assert.equal((await act('meetingStart')).ok, true)
  assert.equal((await call('GET', '/v1/status')).body.meeting, 'recording')
  assert.equal((await act('meetingStop')).ok, true)
  assert.deepEqual(fake.asked, ['ambient-pause', 'ambient-resume', 'start', 'stop'])
  assert.equal((await act('mark')).ok, true)
  assert.deepEqual(fake.actions, ['markMoment'])
  fake.token = 'e'.repeat(64)
  yap.token = () => 'f'.repeat(64)
  assert.deepEqual(await act('mark'), { ok: false, error: 'needs_yap' })
})

test('nothing that was said is logged', async () => {
  const id = await start('note')
  await chunk(id, 0)
  await finish(id)
  await call('GET', '/v1/status')
  await bridge.captures.queue
  assert.ok(logged.length > 0)
  assert.ok(!logged.join('\n').match(/oat milk|words that were said/))
})
