import fs from 'node:fs'
import path from 'node:path'
import { randomUUID } from 'node:crypto'
import { makePrivateDir, writePrivate } from './files.mjs'
import { refusal } from './privacy.mjs'
import { BYTES_PER_SECOND, HEADER_BYTES, peak, wavHeader } from './wav.mjs'

export const KINDS = { note: 5 * 60, ambient: 30 * 60, meeting: 4 * 60 * 60 }
const TITLES = { note: 'Voice note', ambient: 'Conversation', meeting: 'Watch meeting' }
/** What Yap drops when somebody nearby turns out to be in Ghost Mode. */
const GHOST_SECONDS = 20
const SHORTEST_SECONDS = 0.5
/** Of 32768. Under it there is only the microphone's own noise. */
const SILENCE_PEAK = 250
const IDLE_MS = 3 * 60_000

export class Refused extends Error {
  constructor(reason) {
    super(reason)
    this.reason = reason
  }
}

/**
 * What the watch is recording, and what becomes of it. While it records it is one WAV in this
 * bridge's own folder. Finished, it becomes a session in Yap's library, which Yap's own finalizer
 * transcribes, so Forget, search, speakers and the vault apply to it as to any other.
 */
export class Captures {
  constructor(paths, yap, log = () => {}) {
    Object.assign(this, { paths, yap, log })
    this.active = null
    this.queue = Promise.resolve()
    makePrivateDir(paths.captures)
    this.#recover()
  }

  /** What a bridge that was stopped left behind is kept, unless this Mac is locked by now. */
  #recover() {
    for (const name of fs.readdirSync(this.paths.captures)) {
      const file = path.join(this.paths.captures, name)
      const [, kind, startedAt, id] = /^(note|ambient|meeting)\.(\d+)\.([0-9a-f-]{36})\.wav$/.exec(name) ?? []
      const bytes = Math.floor((fs.statSync(file).size - HEADER_BYTES) / 2) * 2
      if (!kind || bytes <= 0) {
        fs.rmSync(file, { force: true })
        continue
      }
      const capture = { id, kind, file, bytes, moments: [], startedAt: new Date(Number(startedAt)) }
      this.#trim(capture, 0)
      this.#keep(capture)
    }
  }

  async #permit(kind) {
    const facts = await this.yap.facts()
    const reason = refusal(kind, facts)
    if (reason === 'locked') this.purge()
    if (reason) throw new Refused(reason)
  }

  async start(kind) {
    if (!Object.hasOwn(KINDS, kind)) throw new Refused('bad_kind')
    await this.#permit(kind)
    if (this.active) this.#keep(this.#take())
    const id = randomUUID()
    const startedAt = new Date()
    const file = path.join(this.paths.captures, `${kind}.${startedAt.getTime()}.${id}.wav`)
    const descriptor = fs.openSync(file, 'wx', 0o600)
    fs.writeSync(descriptor, wavHeader(0))
    this.active = { id, kind, file, descriptor, bytes: 0, next: 0, moments: [], startedAt, heardAt: Date.now() }
    this.log(`recording ${kind}`)
    return id
  }

  #get(id) {
    if (this.active?.id !== id) throw new Refused('gone')
    return this.active
  }

  async append(id, sequence, pcm) {
    const { kind } = this.#get(id)
    try {
      await this.#permit(kind)
    } catch (error) {
      // Locked, it was purged already. For any other reason what came before is still wanted.
      if (this.active?.id === id) {
        const capture = this.#take()
        if (['held', 'ghost'].includes(error.reason)) this.#trim(capture, GHOST_SECONDS)
        this.#keep(capture)
      }
      throw error
    }
    const capture = this.#get(id)
    // Sent again because the answer to the first was lost.
    if (sequence < capture.next) return
    if (sequence > capture.next) throw new Refused('out_of_order')
    if (capture.bytes + pcm.length > KINDS[kind] * BYTES_PER_SECOND) {
      this.#keep(this.#take())
      throw new Refused('too_long')
    }
    fs.writeSync(capture.descriptor, pcm, 0, pcm.length, HEADER_BYTES + capture.bytes)
    capture.bytes += pcm.length
    capture.next += 1
    capture.heardAt = Date.now()
  }

  /** Bookmarks this second of what the watch is recording. False when it is recording nothing. */
  mark() {
    if (!this.active || this.active.kind === 'note') return false
    this.active.moments.push({ timestampSeconds: this.active.bytes / BYTES_PER_SECOND, createdAt: iso(new Date()) })
    return true
  }

  /** Ends it. A voice note is answered with its words, and anything else once it is safely kept. */
  async finish(id) {
    const { kind } = this.#get(id)
    const facts = await this.yap.facts()
    const reason = refusal(kind, facts)
    if (reason === 'locked') {
      this.purge()
      throw new Refused('locked')
    }
    this.#get(id)
    const capture = this.#take()
    if (['held', 'ghost'].includes(reason)) this.#trim(capture, GHOST_SECONDS)
    const problem = this.#problem(capture)
    if (problem) {
      fs.rmSync(capture.file, { force: true })
      throw new Refused(problem)
    }
    if (kind !== 'note') {
      this.#keep(capture)
      return { text: null }
    }
    let text
    try {
      text = String((await this.yap.run(['transcribe', capture.file])).text ?? '').trim()
    } catch (error) {
      this.#keep(capture)
      throw error
    }
    // Locked, or muted, while it was being transcribed: not a word of it goes to the watch.
    const now = refusal(kind, await this.yap.facts())
    if (now === 'locked') fs.rmSync(capture.file, { force: true })
    else this.#keep(capture)
    if (now) throw new Refused(now)
    return { text }
  }

  cancel(id) {
    this.#get(id)
    fs.rmSync(this.#take().file, { force: true })
  }

  /** Drops what is being recorded, and what has not reached Yap yet. */
  purge() {
    if (this.active) this.#take()
    for (const name of fs.readdirSync(this.paths.captures)) fs.rmSync(path.join(this.paths.captures, name), { force: true })
  }

  /** The phone went away in the middle of one: what there is of it is kept. */
  sweep(now = Date.now()) {
    if (this.active && now - this.active.heardAt > IDLE_MS) this.#keep(this.#take())
  }

  /** Takes the recording out of `active` and closes its file. */
  #take() {
    const capture = this.active
    this.active = null
    fs.writeSync(capture.descriptor, wavHeader(capture.bytes), 0, HEADER_BYTES, 0)
    fs.closeSync(capture.descriptor)
    return capture
  }

  #trim(capture, seconds) {
    capture.bytes = Math.max(0, capture.bytes - seconds * BYTES_PER_SECOND)
    fs.truncateSync(capture.file, HEADER_BYTES + capture.bytes)
    const descriptor = fs.openSync(capture.file, 'r+')
    fs.writeSync(descriptor, wavHeader(capture.bytes), 0, HEADER_BYTES, 0)
    fs.closeSync(descriptor)
    capture.moments = capture.moments.filter((moment) => moment.timestampSeconds * BYTES_PER_SECOND <= capture.bytes)
  }

  #problem(capture) {
    if (capture.bytes < SHORTEST_SECONDS * BYTES_PER_SECOND) return 'too_short'
    const descriptor = fs.openSync(capture.file, 'r')
    try {
      const piece = Buffer.alloc(1024 * 1024)
      for (let at = HEADER_BYTES; ; at += piece.length) {
        const read = fs.readSync(descriptor, piece, 0, piece.length, at)
        if (read === 0) return 'silent'
        if (peak(piece.subarray(0, read)) >= SILENCE_PEAK) return null
      }
    } finally {
      fs.closeSync(descriptor)
    }
  }

  /** One at a time: two finalizers would each load every model. */
  #keep(capture) {
    this.queue = this.queue.then(() => this.#import(capture)).catch((error) => this.log(`could not save a recording: ${error.message}`))
  }

  async #import(capture) {
    // A lock purged it meanwhile, or it holds nothing.
    if (!fs.existsSync(capture.file)) return
    const facts = await this.yap.facts()
    if (facts.locked !== false || this.#problem(capture)) return fs.rmSync(capture.file, { force: true })

    const folder = path.join(this.paths.meetings, capture.id)
    fs.mkdirSync(this.paths.meetings, { recursive: true, mode: 0o700 })
    fs.mkdirSync(folder, { mode: 0o700 })
    for (const name of ['mic', 'sys', 'final']) fs.mkdirSync(path.join(folder, name), { mode: 0o700 })
    fs.renameSync(capture.file, path.join(folder, 'mic', 'chunk-0000.wav'))
    const about = { id: capture.id, title: TITLES[capture.kind], createdAt: iso(capture.startedAt), captureMode: 'single-mic', languageMode: 'auto' }
    if (capture.moments.length > 0) writePrivate(path.join(folder, 'moments.json'), JSON.stringify(capture.moments))
    const seconds = capture.bytes / BYTES_PER_SECOND
    const transcript = path.join(folder, 'transcript.json')
    // How Yap knows an Ambient session: the finalizer carries it over from the transcript before.
    if (capture.kind === 'ambient') writePrivate(transcript, JSON.stringify({ ...about, status: 'finalizing', isAmbient: true }))
    const events = [
      { sessionStart: { ...about, startHostTime: 0 } },
      { sessionEnd: { endedAt: iso(new Date(capture.startedAt.getTime() + seconds * 1000)), durationSeconds: seconds } },
    ]
    writePrivate(path.join(folder, 'manifest.jsonl'), events.map((event) => `${JSON.stringify(event)}\n`).join(''))
    try {
      await this.yap.run(['meeting-finalize', '--session', folder])
      this.log(`saved ${capture.kind} (${Math.round(seconds)} s)`)
    } catch (error) {
      // Without a transcript, `yap meeting recover` takes it up. The audio is all there.
      fs.rmSync(transcript, { force: true })
      throw error
    } finally {
      await this.yap.ask('reload-data')
    }
  }
}

/** As Swift's ISO8601DateFormatter reads it: no fractions of a second. */
function iso(date) {
  return date.toISOString().replace(/\.\d+Z$/, 'Z')
}
