#!/usr/bin/env node
import { randomInt, randomUUID } from 'node:crypto'
import { createInterface } from 'node:readline/promises'
import fs from 'node:fs'
import { readJSONIfPresent, writePrivate } from './lib/files.mjs'
import { makePaths } from './lib/paths.mjs'
import { Bridge, DEFAULT_PORT, tailscaleAddress } from './lib/server.mjs'
import { Yap, YAP_BINARY, YAP_PORT } from './lib/yap.mjs'

const USAGE = `alo bridge: lets a Pebble reach Yap on this Mac, over Tailscale only.

  node server.mjs              Run it
  node server.mjs pair         Show a code to pair the watch with (5 minutes)
  node server.mjs connect-yap  Let it bookmark and show the last line (asks for Yap's pairing code)
  node server.mjs lock         Lock the watch out
  node server.mjs unlock       Undo that. The watch itself can only lock
  node server.mjs unpair       Forget the watch
  node server.mjs alert        For a Yap event hook on ambient.alert: buzz the watch`

const paths = makePaths()
const settings = () => readJSONIfPresent(paths.settings) ?? {}
const yap = new Yap(paths, {
  binary: process.env.ALO_YAP_BIN || YAP_BINARY,
  port: Number(process.env.ALO_YAP_PORT) || YAP_PORT,
  token: () => settings().yapToken ?? null,
})
const say = (line) => console.log(`${new Date().toLocaleTimeString()}  ${line}`)

function run() {
  const port = Number(process.env.ALO_BRIDGE_PORT) || DEFAULT_PORT
  const bridge = new Bridge(paths, yap, say)
  const open = new Set()
  const listen = (host) => {
    if (host === null || open.has(host)) return
    open.add(host)
    const server = bridge.createServer()
    server.on('error', (error) => {
      open.delete(host)
      say(`cannot listen on ${host}:${port} (${error.code})`)
      if (host === '127.0.0.1') process.exit(1)
    })
    server.listen(port, host, () => say(`listening on ${host}:${port}`))
  }
  listen('127.0.0.1')
  const tailscale = () => listen(tailscaleAddress())
  tailscale()
  if (open.size === 1) say('Tailscale is off. The watch can reach this Mac once it is on.')
  // Tailscale may come up later, or with another address.
  setInterval(tailscale, 10_000)
}

async function connectYap() {
  const terminal = createInterface({ input: process.stdin, output: process.stdout })
  console.log('In Yap on this Mac: Settings → iPhone Sync → Pair Another…')
  const pin = (await terminal.question('The code it shows: ')).replace(/\s/g, '')
  terminal.close()
  const kept = settings()
  const deviceId = kept.yapDeviceId ?? randomUUID()
  const answer = await yap.remote('POST', '/v1/pair', { pin, deviceName: 'Pebble', deviceId }, null)
  if (answer?.status !== 200) return fail(answer ? 'Yap did not take that code.' : 'Yap is not running, or iPhone Sync is off.')
  writePrivate(paths.settings, JSON.stringify({ ...kept, yapDeviceId: deviceId, yapToken: answer.body.token }))
  console.log('Connected. Yap lists it as “Pebble” under iPhone Sync, where it can be removed.')
}

/** Reads what Yap hands a hook. Only what kind of alert it was is kept, never what was said. */
async function alert() {
  let text = ''
  for await (const chunk of process.stdin) text += chunk
  const kind = JSON.parse(text).data?.kind === 'name_call' ? 'name' : 'room'
  writePrivate(paths.alert, JSON.stringify({ id: randomInt(1, 2 ** 31 - 1), kind, at: Date.now() }))
}

function fail(message) {
  console.error(message)
  process.exitCode = 1
}

const commands = {
  run,
  pair() {
    const code = String(randomInt(0, 1_000_000)).padStart(6, '0')
    writePrivate(paths.pairing, JSON.stringify({ code, expiresAt: Date.now() + 5 * 60_000, guesses: 0 }))
    console.log(`Code: ${code}\nMac:  ${tailscaleAddress() ?? '(Tailscale is off)'}\nEnter both in the Pebble app → alo → Settings.`)
  },
  'connect-yap': connectYap,
  lock: () => writePrivate(paths.lock, ''),
  unlock() {
    fs.rmSync(paths.lock, { force: true })
    console.log('Unlocked. If Ambient was paused with it, resume it on the watch or in Yap.')
  },
  unpair() {
    const { tokenHash: _, ...rest } = settings()
    writePrivate(paths.settings, JSON.stringify(rest))
  },
  alert,
}

const command = commands[process.argv[2] ?? 'run']
if (command) await command()
else fail(USAGE)
