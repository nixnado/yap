import { execFile } from 'node:child_process'
import fs from 'node:fs'
import http from 'node:http'
import net from 'node:net'
import { readJSONIfPresent } from './files.mjs'
import { isGhost, isLocked } from './privacy.mjs'

export const YAP_BINARY = '/Applications/Yap.app/Contents/MacOS/Yap'
export const YAP_PORT = 48_391

/** What Ambient is doing, from the line `yap ambient status` prints. */
export function ambientState(message) {
  const match = /^(on|off) \((.*)\)$/s.exec(message ?? '')
  if (!match) return 'unknown'
  if (match[1] === 'off') return 'off'
  const phase = match[2].split(' · ')[0]
  if (phase === 'Listening quietly' || phase === 'Capturing speech') return 'listening'
  if (phase.startsWith('Privacy muted')) return 'paused'
  if (phase === 'Paused during meeting') return 'meeting'
  // "Paused" is all Yap says of somebody in Ghost Mode nearby. A phase this does not know is held too.
  return 'held'
}

/** This Mac's Yap, through what it already offers: its socket, its remote and its command line. */
export class Yap {
  constructor(paths, { binary = YAP_BINARY, port = YAP_PORT, env = process.env, token = () => null } = {}) {
    Object.assign(this, { paths, binary, port, env, token })
  }

  /** One command over the socket the `yap` command line uses. Null when Yap does not answer. */
  ask(command, fields = {}) {
    return new Promise((resolve) => {
      const chunks = []
      const socket = net.connect({ path: this.paths.yapSocket, allowHalfOpen: true })
      const give = (value) => {
        socket.destroy()
        resolve(value)
      }
      socket.setTimeout(5_000, () => give(null))
      socket.on('error', () => give(null))
      socket.on('connect', () => socket.end(`${JSON.stringify({ command, ...fields })}\n`))
      socket.on('data', (chunk) => chunks.push(chunk))
      socket.on('end', () => {
        try {
          give(JSON.parse(Buffer.concat(chunks).toString('utf8')))
        } catch {
          give(null)
        }
      })
    })
  }

  /** Yap's own server on this Mac, the one a paired phone talks to. Null when it cannot be had. */
  remote(method, route, body, token = this.token()) {
    if (token === null && route !== '/v1/pair') return Promise.resolve(null)
    const data = body === undefined ? null : Buffer.from(JSON.stringify(body))
    const headers = { ...(token && { authorization: `Bearer ${token}` }), ...(data && { 'content-type': 'application/json', 'content-length': data.length }) }
    return new Promise((resolve) => {
      const request = http.request({ host: '127.0.0.1', port: this.port, method, path: route, headers, timeout: 8_000 }, (response) => {
        const chunks = []
        response.on('data', (chunk) => chunks.push(chunk))
        response.on('error', () => resolve(null))
        response.on('end', () => {
          try {
            resolve({ status: response.statusCode, body: JSON.parse(Buffer.concat(chunks).toString('utf8')) })
          } catch {
            resolve(null)
          }
        })
      })
      request.on('timeout', () => request.destroy())
      request.on('error', () => resolve(null))
      request.end(data)
    })
  }

  run(args) {
    // A Yap built for measuring coverage would leave a file wherever it is run.
    const env = { ...this.env, LLVM_PROFILE_FILE: '/dev/null' }
    return new Promise((resolve, reject) => {
      execFile(this.binary, args, { env, timeout: 30 * 60_000, maxBuffer: 64 * 1024 * 1024 }, (error, stdout) => {
        // Not the error itself: it carries what was printed, and that may be what was said.
        if (error) return reject(new Error(`yap ${args[0]} failed (${error.code ?? error.signal})`))
        try {
          resolve(JSON.parse(stdout))
        } catch {
          reject(new Error(`yap ${args[0]} did not answer with JSON`))
        }
      })
    })
  }

  /** The locks and what is being recorded, all of it as it is now. */
  async facts() {
    const locked = isLocked(this.paths, this.env)
    const ghost = isGhost(this.paths)
    if (locked) return { locked, ghost, ambient: 'unknown', meeting: 'none', elapsed: 0 }
    const answer = await this.ask('ambient-status')
    const ambient = answer?.ok ? ambientState(answer.message) : 'unknown'
    const facts = { locked: isLocked(this.paths, this.env), ghost, ambient, meeting: 'none', elapsed: 0 }
    // `state.json` outlives Yap, so it says nothing while Yap does not answer.
    if (ambient === 'unknown') return facts
    try {
      const state = readJSONIfPresent(this.paths.yapState)
      if (['recording', 'paused', 'finalizing'].includes(state?.meetingPhase)) facts.meeting = state.meetingPhase
      const since = facts.meeting === 'recording' ? (Date.now() - fs.statSync(this.paths.yapState).mtimeMs) / 1000 : 0
      if (Number.isFinite(state?.meetingElapsedSeconds)) facts.elapsed = Math.max(0, state.meetingElapsedSeconds + since)
    } catch {
      // Whether the meeting is paused for somebody cannot be told, so it counts as if it were.
      facts.meeting = 'paused'
    }
    return facts
  }
}
