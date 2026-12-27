import assert from 'node:assert/strict'
import { randomBytes } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import { test } from 'node:test'

const require = createRequire(import.meta.url)
const source = (name) => fs.readFileSync(new URL(name, import.meta.url), 'utf8')
const P = require('../protocol.js')
const S = require('../shared/seal.js')
const link = require('../shared/mac.js')

const KEY = 'b'.repeat(64), TOKEN = 'a'.repeat(64)

/** Yap's end of the sealing. `reply(route, body)`: [status, json], or null for one that does not answer. */
function yap(reply, tokens = [TOKEN]) {
  const keys = tokens.map((token) => new S.Keys(token)), instance = randomBytes(16)
  const seen = []
  return {
    seen,
    answer(method, url, authorization, body) {
      const { host, pathname, search } = new URL(url), target = pathname + search
      seen.push(host)
      if (!authorization) return reply(`${method} ${target}`, JSON.parse(S.fromUTF8(new Uint8Array(body)))) ?? null
      const header = S.fromBase64(authorization.split(' ')[1]), salt = header.subarray(24, 40)
      const key = keys.find((one) => Buffer.from(one.id).equals(Buffer.from(header.subarray(8, 24))))
      if (!key) return [401, { error: 'unpaired' }]
      const known = Buffer.from(header.subarray(40, 56)).equals(instance)
      const seal = (kind, status, json) => {
        const frame = S.frame({}, S.utf8(json))
        frame[0] = status >> 8; frame[1] = status & 255
        const sealed = S.seal(key, { direction: 2, kind, salt: randomBytes(16), instance, sequence: 0, timestamp: Date.now(), method, target, requestSalt: salt, frame })
        return [200, Uint8Array.from([...sealed.header, ...sealed.body])]
      }
      if (!known) return seal(1, 200, '')
      const sealed = new Uint8Array(body), record = key.record(1, salt)
      const nonce = new Uint8Array([0, 0, 0, 0, ...header.subarray(56, 64)])
      const plain = S.chacha20(record, nonce, 1, sealed.subarray(0, sealed.length - 16)).subarray(4)
      const text = plain.length && plain[0] === 123 ? JSON.parse(S.fromUTF8(plain)) : null
      const told = reply(`${method} ${target}`, text, host)
      return told ? seal(0, told[0], JSON.stringify(told[1])) : null
    },
  }
}

function phone(mac, kept = { mac: JSON.stringify({ token: TOKEN, hosts: ['100.64.0.1', '10.0.0.2'], port: 1 }) }) {
  const listeners = {}, watch = [], timers = []
  const globals = {
    localStorage: { getItem: (key) => kept[key] ?? null, setItem: (key, value) => (kept[key] = value) },
    Pebble: {
      addEventListener: (name, listener) => (listeners[name] = listener),
      sendAppMessage: (message, sent) => { watch.push(message); sent() },
      getActiveWatchInfo: () => ({ platform: 'gabbro' }),
      openURL: (url) => (globals.opened = url),
    },
    XMLHttpRequest: class {
      open(method, url) { Object.assign(this, { method, url }) }
      setRequestHeader(name, value) { if (name === 'Authorization') this.authorization = value }
      send(body) {
        const told = mac.answer(this.method, this.url, this.authorization, body)
        if (!told) return this.onerror()
        const bytes = told[1] instanceof Uint8Array ? told[1] : S.utf8(JSON.stringify(told[1]))
        Object.assign(this, { status: told[0], response: Uint8Array.from(bytes).buffer })
        this.onload()
      }
    },
  }
  const load = (name) => {
    if (!name.endsWith('/mac')) return require(name.startsWith('./') ? `../${name}` : name)
    const module = { exports: {} }
    new Function('module', 'require', ...Object.keys(globals), source('../shared/mac.js'))(module, () => S, ...Object.values(globals))
    return module.exports
  }
  new Function('require', ...Object.keys(globals), 'setInterval', 'setTimeout', 'clearTimeout', source('../index.js'))(
    load, ...Object.values(globals), (tick) => timers.push(tick), (run) => run(), () => {})
  listeners.ready()
  return {
    watch, kept, globals, listeners, poll: () => timers[0](),
    command: (Command, rest = {}) => listeners.appmessage({ payload: { Command, ...rest } }),
    told: (key) => watch.filter((message) => key in message).map((message) => message[key]),
  }
}

const listening = [200, { state: 'listening', hosts: ['100.64.0.1', '10.0.0.2'] }]

test('Yap hands over a setup, and the watch is paired with nothing typed', () => {
  let asked
  const mac = yap((route, body) => {
    if (route !== 'POST /v1/wearable/pair') return listening
    asked = body
    return [200, { token: TOKEN, hosts: ['100.64.0.9'], port: 7 }]
  }, [KEY, TOKEN])
  const app = phone(mac, {})
  assert.deepEqual(app.told('Link'), [P.LINK.unpaired])
  app.listeners.webviewclosed({ response: encodeURIComponent(`alo1:100.64.0.1,10.0.0.2:48391:${KEY}`) })
  assert.deepEqual(asked, { name: 'Pebble Round 2', app: 'alo' })
  assert.deepEqual(JSON.parse(app.kept.mac), { token: TOKEN, hosts: ['100.64.0.1', '10.0.0.2'], port: 7 }, 'and it follows the Mac')
  assert.ok(!app.kept.mac.includes(KEY))
  assert.equal(app.told('Link').at(-1), P.LINK.ready)
})

test('six digits pair again over Tailscale, and are never sent over Wi-Fi', () => {
  const mac = yap((route, body) => (route.endsWith('pair-code') && body.code === '123456' ? [200, { token: TOKEN, hosts: [], port: 1 }] : [403, {}]))
  const again = phone(mac)
  mac.seen.length = 0
  again.listeners.webviewclosed({ response: '123%20456' })
  assert.equal(mac.seen[0], '100.64.0.1:1')
  assert.ok(again.told('Toast').includes('Paired'))
  const wifi = phone(mac, { mac: JSON.stringify({ token: TOKEN, hosts: ['10.0.0.2'], port: 1 }) })
  mac.seen.length = 0
  wifi.listeners.webviewclosed({ response: '123456' })
  assert.deepEqual(mac.seen, [])
  assert.deepEqual(wifi.told('Toast'), [P.WHY.needs_setup])
})

test('nothing but a setup line or six digits is taken', () => {
  for (const bad of ['', 'CANCELLED', '%', '12345', 'alo1:x:1:abc', `alo1:a/b:1:${KEY}`, `alo2:h:1:${KEY}`]) assert.equal(link.parse(bad), null, bad)
})

test('another address is tried, and the one that answers is kept first', () => {
  const app = phone(yap((route, body, host) => (host.startsWith('10.') ? [200, { state: 'listening' }] : null)))
  assert.equal(app.told('Link').at(-1), P.LINK.ready)
  assert.deepEqual(JSON.parse(app.kept.mac).hosts, ['10.0.0.2', '100.64.0.1'])
})

test('an answer that is not from the paired Mac is not believed', () => {
  const stranger = { answer: () => [200, { state: 'listening', line: 'made up' }] }
  const app = phone(stranger)
  app.poll()
  assert.deepEqual(app.told('Link'), [P.LINK.unreachable])
  assert.ok(!JSON.stringify(app.watch).includes('made up'))
  const other = phone(yap(() => listening, ['c'.repeat(64)]))
  assert.deepEqual(other.told('Link'), [P.LINK.unpaired])
})

test('the watch hears that it is locked only once the Mac has it', () => {
  let isReachable = false
  const app = phone(yap((route) => (route.endsWith('action') ? (isReachable ? [200, { ok: true }] : null) : listening)))
  app.command(P.COMMAND.lock)
  assert.deepEqual(app.told('LockDone'), [])
  isReachable = true
  app.command(P.COMMAND.lock)
  assert.deepEqual(app.told('LockDone'), [1])
})

test('a mark carries when it was made, and is settled by an answer alone', () => {
  let told = null
  const bodies = []
  const app = phone(yap((route, body) => (route.endsWith('action') ? (bodies.push(body), told) : listening)))
  app.command(P.COMMAND.mark, { At: 1_800_000_000 })
  assert.deepEqual(app.told('MarkDone'), [])
  told = [423, { error: 'locked' }]
  app.command(P.COMMAND.mark, { At: 1_800_000_000 })
  assert.deepEqual(app.told('MarkDone'), [])
  told = [200, { ok: false, error: 'nothing_to_mark' }]
  app.command(P.COMMAND.mark, { At: 1_800_000_000 })
  told = [200, { ok: true }]
  app.command(P.COMMAND.mark, { At: 1_800_000_001 })
  assert.deepEqual(app.told('MarkDone'), [1_800_000_000, 1_800_000_001])
  assert.deepEqual(bodies.at(-1), { action: 'mark', at: 1_800_000_001 })
})

test('Strike That drops what the phone holds as well', () => {
  const bodies = []
  const app = phone(yap((route, body) => {
    if (route.includes('start')) return [200, { id: 'x' }]
    if (route.endsWith('action')) bodies.push(body)
    return route.endsWith('action') ? [200, { ok: true }] : listening
  }))
  app.command(P.COMMAND.recordStart, { Kind: 1 })
  for (let i = 0; i < 5; i++) app.listeners.audiostream({ data: new Int16Array(1600).fill(9).buffer })
  app.command(P.COMMAND.strike)
  assert.deepEqual(bodies, [{ action: 'strike', seconds: 59.5 }])
  assert.equal(app.told('Buzz').at(-1), P.BUZZ.struck)
})

test('the microphone is permitted only once the Mac says so', () => {
  const allowed = (start) => {
    const app = phone(yap((route) => (route.includes('start') ? start : listening)))
    app.command(P.COMMAND.recordStart, { Kind: 2 })
    return app.told('Permit')
  }
  assert.deepEqual(allowed([200, { id: 'x' }]), [1])
  assert.deepEqual(allowed([423, { error: 'locked' }]), [0])
  assert.deepEqual(allowed([409, { error: 'ghost' }]), [0])
  assert.deepEqual(allowed(null), [0])
})

test('the watch, the phone and the Mac use the same words', () => {
  const swift = source('../../../../native/Sources/yap-helper/Wearables/WearableModels.swift')
  const refusals = swift.slice(swift.indexOf('enum WearableRefusal'), swift.indexOf('/// Why a recording of'))
  const names = [...refusals.matchAll(/^    case (.+)$/gm)].flatMap(([, line]) => line.split(',').map((one) => /"(.+)"/.exec(one)?.[1] ?? one.trim()))
  assert.ok(names.length > 10)
  for (const name of names) if (name !== 'out_of_order') assert.ok(P.WHY[name], name)
  const actions = /enum WearableAction[^{]*\{\s*case ([^\n]+)/.exec(swift)[1].split(', ')
  for (const action of actions) assert.ok(action in P.COMMAND, action)

  const header = source('../../c/model.h')
  const order = (name) => new RegExp(`typedef enum \\{([^}]*)\\} ${name};`).exec(header)[1].replace(/\/\/.*$/gm, '').split(',').map((one) => one.trim()).filter(Boolean)
  for (const [name, list] of [['Command', P.COMMAND], ['Link', P.LINK], ['State', P.STATE], ['Meeting', P.MEETING], ['Buzz', P.BUZZ]]) {
    const wanted = Object.entries(list).sort((a, b) => a[1] - b[1]).map(([key]) => name + key[0].toUpperCase() + key.slice(1))
    assert.deepEqual(order(name), wanted)
  }
})

test('the settings page is whole and hands over what was pasted', () => {
  const page = decodeURIComponent(link.page(false))
  assert.ok(page.includes('href="yap://pebble/pair"'))
  assert.ok(!/https?:/.test(page), 'it asks nobody for anything')
  new Function('document', 'location', 'setTimeout', /<script>(.*)<\/script>/s.exec(page)[1])
})
