import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import { test } from 'node:test'

const require = createRequire(import.meta.url)
const source = fs.readFileSync(new URL('../index.js', import.meta.url), 'utf8')
const P = require('../protocol.js')

/** The phone's side, started as the Pebble app starts it, with a Mac that answers through `mac`. */
function phone(mac, kept = {}) {
  const listeners = {}, watch = [], timers = []
  const localStorage = {
    getItem: (key) => kept[key] ?? null, setItem: (key, value) => (kept[key] = value), removeItem: (key) => delete kept[key],
  }
  const Pebble = {
    addEventListener: (name, listener) => (listeners[name] = listener),
    sendAppMessage: (message, sent) => { watch.push(message); sent() },
  }
  class XMLHttpRequest {
    open(method, url) { this.route = `${method} ${new URL(url).pathname}` }
    setRequestHeader() {}
    send(body) {
      const [status, reply] = mac(this.route, typeof body === 'string' ? JSON.parse(body) : body) ?? [0]
      if (status === 0) return this.onerror()
      Object.assign(this, { status, responseText: JSON.stringify(reply) })
      this.onload()
    }
  }
  const load = (name) => (name === './defaults.json' ? { host: '100.64.0.1', port: 1 } : require(`../${name}`))
  new Function('require', 'Pebble', 'localStorage', 'XMLHttpRequest', 'setInterval', 'setTimeout', 'clearTimeout', source)(
    load, Pebble, localStorage, XMLHttpRequest, (tick) => timers.push(tick), (run) => run(), () => {})
  listeners.ready()
  return { watch, kept, poll: () => timers[0](), command: (Command, Kind = 0) => listeners.appmessage({ payload: { Command, Kind } }), listeners }
}

const states = (watch) => watch.filter((message) => 'State' in message).map((message) => message.State)

test('a lock the Mac did not hear holds, and is told again until it does', () => {
  let reachable = false, locked = false
  const mac = (route, body) => {
    if (!reachable) return route === 'GET /v1/status' ? [200, { state: 'listening', line: 'secret' }] : [0]
    if (body?.action === 'lock') { locked = true; return [200, { ok: true }] }
    return [200, { state: locked ? 'locked' : 'listening' }]
  }
  const first = phone(mac, { token: 't' })
  first.watch.length = 0
  first.command(P.COMMAND.lock)
  first.poll()
  assert.deepEqual(states(first.watch), [P.STATE.locked])
  assert.ok(!JSON.stringify(first.watch).includes('secret'))
  // The app was closed and opened again.
  const second = phone(mac, first.kept)
  assert.deepEqual(states(second.watch), [P.STATE.locked])
  reachable = true
  second.poll()
  assert.equal(locked, true)
  assert.equal(second.kept.owesLock, undefined)
  assert.ok(states(second.watch).every((state) => state === P.STATE.locked))
})

test('the microphone is permitted only once the Mac says so', () => {
  const allowed = (start) => {
    const app = phone((route) => (route === 'POST /v1/audio/start' ? start : [200, { state: 'listening' }]), { token: 't' })
    app.command(P.COMMAND.recordStart, 2)
    return app.watch.filter((message) => 'Permit' in message).map((message) => message.Permit)
  }
  assert.deepEqual(allowed([200, { id: 'x' }]), [1])
  assert.deepEqual(allowed([423, { error: 'locked' }]), [0])
  assert.deepEqual(allowed([409, { error: 'ghost' }]), [0])
  assert.deepEqual(allowed([0]), [0])
})

test('every reason the bridge gives has words for it', () => {
  const lib = new URL('../../../bridge/lib/', import.meta.url)
  const given = fs.readdirSync(lib).flatMap((name) =>
    [...fs.readFileSync(new URL(name, lib), 'utf8').matchAll(/(?:Refused\(|return |error: | [?:] )'([a-z_]+)'/g)].map((match) => match[1]))
  const internal = new Set(['bad_kind', 'bad_action', 'out_of_order', 'failed', 'forbidden', 'unpaired', 'off', 'unknown', 'listening', 'meeting'])
  for (const reason of given) if (!internal.has(reason)) assert.ok(P.WHY[reason], reason)
})
