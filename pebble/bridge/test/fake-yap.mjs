import fs from 'node:fs'
import http from 'node:http'
import net from 'node:net'
import path from 'node:path'
import { makePaths } from '../lib/paths.mjs'

/** A home of its own with a stand-in for the running Yap in it: its files, its socket, its remote. */
export async function fakeYap({ line = 'the words that were said' } = {}) {
  // Short: a socket's path may be no longer than 104 bytes.
  const home = fs.mkdtempSync(path.join(fs.realpathSync('/tmp'), 'alo-'))
  const paths = makePaths({ YAP_HOME_DIR: home })
  for (const file of [paths.yapConfig, paths.yapState]) fs.mkdirSync(path.dirname(file), { recursive: true })
  const fake = { home, paths, phase: 'on (Listening quietly · Built-in)', asked: [], actions: [], marks: 0, line, vaultLocked: false, ran: [], token: 'f'.repeat(64) }
  fake.config = (value) => fs.writeFileSync(paths.yapConfig, typeof value === 'string' ? value : JSON.stringify(value))
  fake.ghost = (value) => fs.writeFileSync(paths.ghost, typeof value === 'string' ? value : JSON.stringify(value))
  fake.meeting = (phase, seconds) => fs.writeFileSync(paths.yapState, JSON.stringify({ meetingPhase: phase, meetingElapsedSeconds: seconds }))
  fake.config({ ambientEncryptWithSecureEnclave: false })
  fake.meeting('idle')

  const socket = net.createServer({ allowHalfOpen: true }, (client) => {
    let text = ''
    client.on('error', () => {})
    client.on('data', (chunk) => (text += chunk))
    client.on('end', () => {
      const { command } = JSON.parse(text)
      if (command !== 'ambient-status') fake.asked.push(command)
      if (command === 'ambient-pause') fake.phase = 'on (Privacy muted)'
      if (command === 'ambient-resume' || command === 'ambient-on') fake.phase = 'on (Listening quietly · Built-in)'
      if (command === 'start') fake.meeting('recording', 0)
      if (command === 'stop') fake.meeting('idle')
      client.end(JSON.stringify({ ok: true, message: command === 'ambient-status' ? fake.phase : 'done' }))
    })
  })
  await new Promise((resolve) => socket.listen(paths.yapSocket, resolve))
  fake.stopSocket = () => new Promise((resolve) => socket.close(resolve))

  const remote = http.createServer((request, response) => {
    const chunks = []
    request.on('data', (chunk) => chunks.push(chunk))
    request.on('end', () => {
      const send = (status, value) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(value))
      if (request.headers.authorization !== `Bearer ${fake.token}`) return send(401, { error: 'Unauthorized' })
      if (request.method === 'POST') {
        fake.actions.push(JSON.parse(Buffer.concat(chunks)).action)
        fake.marks += 1
        return send(200, { ok: true })
      }
      send(200, { markCount: fake.marks, vaultLocked: fake.vaultLocked, recentLine: fake.line, startedAt: null })
    })
  })
  await new Promise((resolve) => remote.listen(0, '127.0.0.1', resolve))
  fake.port = remote.address().port
  fake.close = async () => {
    if (socket.listening) await fake.stopSocket()
    await new Promise((resolve) => remote.close(resolve))
    fs.rmSync(home, { recursive: true, force: true })
  }
  return fake
}
