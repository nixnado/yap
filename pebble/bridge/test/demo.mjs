// The bridge on made-up data in a home of its own, for the emulator. Yap's own binary does the
// transcribing when it is installed. Nothing here touches the Yap that is running.
//
//   node bridge/test/demo.mjs                    pairing code 123456, on 127.0.0.1
//   (ALO_BRIDGE_PORT moves it, and is to be set when the app is built as well)
//   curl -d '{"phase":"on (Privacy muted)"}' 127.0.0.1:48398
//   keys: phase, line, vaultLocked, ghost, config, meeting: [phase, seconds], alert, unlock
import { randomInt } from 'node:crypto'
import fs from 'node:fs'
import http from 'node:http'
import { writePrivate } from '../lib/files.mjs'
import { Bridge, DEFAULT_PORT } from '../lib/server.mjs'
import { Yap, YAP_BINARY } from '../lib/yap.mjs'
import { fakeYap } from './fake-yap.mjs'

const port = Number(process.env.ALO_BRIDGE_PORT) || DEFAULT_PORT
const fake = await fakeYap({ line: 'Let’s move the launch to Thursday, then.' })
const yap = new Yap(fake.paths, { port: fake.port, env: { ...process.env, YAP_HOME_DIR: fake.home }, token: () => fake.token })
// ALO_DEMO_LIGHT leaves the models alone.
if (process.env.ALO_DEMO_LIGHT || !fs.existsSync(YAP_BINARY))
  yap.run = async () => ({ text: 'Remember to book the train to Pune on Friday.' })
const log = (line) => console.log(line)
new Bridge(fake.paths, yap, log).createServer().listen(port, '127.0.0.1')
const allowPairing = () => writePrivate(fake.paths.pairing, JSON.stringify({ code: '123456', expiresAt: Date.now() + 864e5, guesses: 0 }))
allowPairing()

http.createServer((request, response) => {
  let text = ''
  request.on('data', (chunk) => (text += chunk))
  request.on('end', () => {
    for (const [key, value] of Object.entries(text ? JSON.parse(text) : {})) {
      if (key === 'ghost' || key === 'config') fake[key](value)
      else if (key === 'meeting') fake.meeting(...value)
      else if (key === 'alert') writePrivate(fake.paths.alert, JSON.stringify({ id: randomInt(1, 2 ** 31 - 1), kind: value, at: Date.now() }))
      else if (key === 'unlock') fs.rmSync(fake.paths.lock, { force: true })
      else fake[key] = value
    }
    allowPairing()
    const sessions = fs.existsSync(fake.paths.meetings) ? fs.readdirSync(fake.paths.meetings) : []
    const spooled = fs.readdirSync(fake.paths.captures)
    response.end(`${JSON.stringify({ home: fake.home, asked: fake.asked, actions: fake.actions, sessions, spooled })}\n`)
  })
}).listen(port + 1, '127.0.0.1')

for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => fake.close().finally(() => process.exit(0)))
log(`demo in ${fake.home}`)
