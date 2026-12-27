import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { test } from 'node:test'

const require = createRequire(import.meta.url)
const { wav } = require('../wav.js')
const { Recorder } = require('../recorder.js')

/** The samples in a WAV, when its header is exactly the one Yap reads. */
function pcmOf(wav) {
  const pcm = wav.subarray(44), fields = [wav.readUInt32LE(4) - 36, wav.readUInt32LE(24), wav.readUInt32LE(28), wav.readUInt32LE(40)]
  assert.deepEqual(fields, [pcm.length, 16_000, 32_000, pcm.length])
  assert.equal(wav.toString('latin1', 0, 4) + wav.toString('latin1', 8, 16) + wav.toString('latin1', 36, 40), 'RIFFWAVEfmt data')
  return pcm
}

const piece = (value) => new Int16Array(1600).fill(value).buffer
const second = (recorder, value = 1) => { for (let i = 0; i < 10; i++) recorder.audio(piece(value)) }

/** A Mac that answers when told to. */
function mac() {
  const calls = []
  return { calls, post: (path, body, done) => calls.push({ path, body, done }) }
}

function recording(ended = []) {
  const { calls, post } = mac()
  const recorder = new Recorder(post, { heard() {}, ended: (why) => ended.push(why) })
  recorder.start('note', () => {})
  calls.shift().done(200, { id: 'x' })
  return { calls, recorder, ended }
}

test('the phone frames what the bridge takes', () => {
  const pcm = pcmOf(Buffer.from(wav([piece(1), piece(-2)])))
  assert.equal(pcm.length, 6400)
  assert.equal(pcm.readInt16LE(0), 1)
  assert.equal(pcm.readInt16LE(3200), -2)
})

test('audio goes a second at a time, in order, one at a time', () => {
  const { calls, recorder } = recording()
  second(recorder)
  second(recorder)
  assert.equal(calls.length, 1)
  assert.equal(calls[0].path, '/v1/wearable/audio/chunk?id=x&seq=0')
  calls.shift().done(200, {})
  assert.equal(calls[0].path, '/v1/wearable/audio/chunk?id=x&seq=1')
  recorder.audio(piece(3))
  let answer
  recorder.finish((why, reply) => (answer = [why, reply]))
  calls.shift().done(200, {})
  assert.equal(pcmOf(Buffer.from(calls[0].body)).length, 3200, 'the rest goes before the end')
  calls.shift().done(200, {})
  assert.equal(calls[0].path, '/v1/wearable/audio/finish?id=x')
  calls.shift().done(200, { text: 'hi' })
  assert.deepEqual(answer, [null, { text: 'hi' }])
})

test('a lock drops what the phone holds', () => {
  const { calls, recorder, ended } = recording()
  second(recorder)
  second(recorder)
  calls.shift().done(423, { error: 'locked' })
  assert.deepEqual(ended, ['locked'])
  second(recorder)
  assert.deepEqual([calls.length, recorder.pieces.length, recorder.sending], [0, 0, null])
})

test('a Mac out of reach is sent the same second again, and not waited for forever', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const { calls, recorder, ended } = recording()
  second(recorder)
  calls.shift().done(0, null)
  t.mock.timers.tick(1500)
  assert.equal(calls[0].path, '/v1/wearable/audio/chunk?id=x&seq=0')
  for (let i = 0; i < 31; i++) second(recorder)
  assert.deepEqual(ended, ['unreachable'])
})

test('one given up before the Mac answered is cancelled there', () => {
  const { calls, post } = mac()
  const recorder = new Recorder(post, { heard() {}, ended() {} })
  recorder.start('note', () => assert.fail('it was given up'))
  recorder.cancel()
  calls.shift().done(200, { id: 'y' })
  assert.equal(calls[0].path, '/v1/wearable/audio/cancel?id=y')
})
