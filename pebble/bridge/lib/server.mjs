import http from 'node:http'
import os from 'node:os'
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import { Captures, Refused } from './captures.mjs'
import { readJSONIfPresent, writePrivate } from './files.mjs'
import { pcmOf } from './wav.mjs'

export const DEFAULT_PORT = 48_397
const MAX_JSON = 4 * 1024
/** Four seconds. The phone sends one at a time, once the last was taken. */
const MAX_AUDIO = 128 * 1024
const MAX_GUESSES = 5
const ALERT_MS = 60_000
const LINE_CHARACTERS = 160

const sha256 = (text) => createHash('sha256').update(text).digest()

/** This Mac's Tailscale address, `100.64.0.0/10`, or null while Tailscale is off. */
export function tailscaleAddress(interfaces = os.networkInterfaces()) {
  for (const { family, address } of Object.values(interfaces).flat()) {
    const [a, b] = address.split('.').map(Number)
    if (family === 'IPv4' && a === 100 && b >= 64 && b < 128) return address
  }
  return null
}

function body(request, limit) {
  return new Promise((resolve, reject) => {
    const chunks = []
    let size = 0
    request.on('data', (chunk) => {
      size += chunk.length
      if (size > limit) {
        reject(Object.assign(new Error('too large'), { status: 413 }))
        request.destroy()
      } else chunks.push(chunk)
    })
    request.on('end', () => resolve(Buffer.concat(chunks)))
    request.on('error', reject)
  })
}

async function json(request) {
  try {
    const value = JSON.parse((await body(request, MAX_JSON)).toString('utf8'))
    if (value && typeof value === 'object') return value
  } catch (error) {
    if (error.status) throw error
  }
  throw Object.assign(new Error('invalid JSON'), { status: 400 })
}

export class Bridge {
  constructor(paths, yap, log = () => {}) {
    Object.assign(this, { paths, yap, log })
    this.captures = new Captures(paths, yap, log)
    this.sweeper = setInterval(() => this.captures.sweep(), 15_000)
    this.sweeper.unref()
  }

  close() {
    clearInterval(this.sweeper)
  }

  createServer() {
    return http.createServer({ requestTimeout: 30_000 }, (request, response) => {
      this.#answer(request).then(
        ([status, value]) => {
          const data = Buffer.from(JSON.stringify(value))
          response.writeHead(status, { 'content-type': 'application/json', 'content-length': data.length, 'cache-control': 'no-store' })
          response.end(data)
        },
        (error) => {
          if (!error.status) this.log(`request failed: ${error.message}`)
          if (!response.headersSent) response.writeHead(error.status ?? 500, { 'content-type': 'application/json' })
          response.end(JSON.stringify({ error: error.status ? error.message : 'failed' }))
        },
      )
    })
  }

  #authorized(request) {
    const token = /^Bearer ([0-9a-f]{64})$/.exec(request.headers.authorization ?? '')?.[1]
    const kept = readJSONIfPresent(this.paths.settings)?.tokenHash
    return Boolean(token && kept) && timingSafeEqual(sha256(token), Buffer.from(kept, 'hex'))
  }

  async #answer(request) {
    // A web page sends `Origin`. The watch's phone side does not.
    if (request.headers.origin !== undefined) return [403, { error: 'forbidden' }]
    const url = new URL(request.url, 'http://bridge')
    const route = `${request.method} ${url.pathname}`
    if (route === 'GET /v1/ping') return [200, { service: 'alo-bridge' }]
    if (route === 'POST /v1/pair') return this.#pair(await json(request))
    if (!this.#authorized(request)) return [401, { error: 'unpaired' }]
    try {
      if (route === 'GET /v1/status') return [200, await this.status()]
      if (route === 'POST /v1/action') return [200, await this.act((await json(request)).action)]
      if (route === 'POST /v1/audio/start') return [200, { id: await this.captures.start((await json(request)).kind) }]
      const audio = /^POST \/v1\/audio\/([0-9a-f-]{36})\/(chunk|finish|cancel)$/.exec(route)
      if (!audio) return [404, { error: 'not found' }]
      if (audio[2] === 'finish') return [200, await this.captures.finish(audio[1])]
      if (audio[2] === 'cancel') return [200, this.captures.cancel(audio[1]) ?? {}]
      const sequence = Number(url.searchParams.get('seq') ?? NaN)
      const pcm = pcmOf(await body(request, MAX_AUDIO))
      if (!Number.isSafeInteger(sequence) || sequence < 0 || !pcm) return [400, { error: 'bad audio' }]
      await this.captures.append(audio[1], sequence, pcm)
      return [200, {}]
    } catch (error) {
      if (!(error instanceof Refused)) throw error
      return [error.reason === 'locked' ? 423 : 409, { error: error.reason }]
    }
  }

  #pair({ code }) {
    const refused = [403, { error: 'bad_code' }]
    const live = readJSONIfPresent(this.paths.pairing)
    if (!live || Date.now() > live.expiresAt || live.guesses >= MAX_GUESSES) return refused
    if (typeof code !== 'string' || !timingSafeEqual(sha256(code), sha256(live.code))) {
      writePrivate(this.paths.pairing, JSON.stringify({ ...live, guesses: live.guesses + 1 }))
      return refused
    }
    writePrivate(this.paths.pairing, 'null')
    const token = randomBytes(32).toString('hex')
    const settings = readJSONIfPresent(this.paths.settings) ?? {}
    writePrivate(this.paths.settings, JSON.stringify({ ...settings, tokenHash: sha256(token).toString('hex') }))
    this.log('a watch was paired')
    return [200, { token }]
  }

  /** What the watch shows. Locked, that is all it is told. */
  async status() {
    let facts = await this.yap.facts()
    if (facts.locked !== false) {
      this.captures.purge()
      return { state: 'locked' }
    }
    const remote = await this.yap.remote('GET', '/v1/remote/status')
    const session = remote?.status === 200 ? remote.body : null
    // Asked again, now that there is something to give away.
    facts = await this.yap.facts()
    if (facts.locked !== false || session?.vaultLocked === true) {
      this.captures.purge()
      return { state: 'locked' }
    }
    const status = {
      state: facts.ambient === 'unknown' ? 'yap_off' : facts.ambient,
      ghost: facts.ghost,
      meeting: facts.meeting,
      elapsed: Math.floor(facts.elapsed),
      marks: (session?.markCount ?? 0) + (this.captures.active?.moments.length ?? 0),
      canMark: session !== null,
      line: '',
    }
    if (facts.meeting === 'recording' && Number.isFinite(session?.startedAt)) {
      status.elapsed = Math.max(0, Math.floor(Date.now() / 1000 - session.startedAt))
    }
    const open = ['listening', 'meeting', 'off'].includes(facts.ambient) && facts.ghost === false && facts.meeting !== 'paused'
    if (open) {
      status.line = String(session?.recentLine ?? '').replace(/\s+/g, ' ').trim().slice(0, LINE_CHARACTERS)
      const alert = readJSONIfPresent(this.paths.alert)
      if (alert && Date.now() - alert.at < ALERT_MS) status.alert = { id: alert.id, kind: alert.kind }
    }
    return status
  }

  async act(action) {
    const facts = await this.yap.facts()
    if (action === 'lock') {
      writePrivate(this.paths.lock, '')
      this.captures.purge()
      // The Mac stops listening with it. The lock holds even if Yap is not there to hear this.
      await this.yap.ask('ambient-pause')
      return { ok: true }
    }
    if (facts.locked !== false) throw new Refused('locked')
    if (action === 'mark') {
      if (this.captures.mark()) return { ok: true }
      const answer = await this.yap.remote('POST', '/v1/remote/action', { action: 'markMoment' })
      if (answer === null) return { ok: false, error: 'needs_yap' }
      return { ok: answer.body?.ok === true, error: answer.status === 401 ? 'needs_yap' : 'nothing_to_mark' }
    }
    const commands = {
      pause: ['ambient-pause'],
      resume: [facts.ambient === 'off' ? 'ambient-on' : 'ambient-resume'],
      meetingStart: ['start'],
      meetingStop: ['stop'],
    }
    if (!Object.hasOwn(commands, action)) throw new Refused('bad_action')
    const answer = await this.yap.ask(...commands[action])
    return { ok: answer?.ok === true, error: answer === null ? 'yap_off' : 'declined' }
  }
}
