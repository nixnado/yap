#!/usr/bin/env node
// Builds alo and alo Ink for Pebble and puts them where the Mac and iPhone apps take them from
// (native/Resources). They are committed, so nobody needs the Pebble SDK to build Yap.
//
//   node scripts/build-pebble.mjs            # needs the Pebble SDK 4.44 or later
//   PEBBLE=/path/to/pebble node scripts/build-pebble.mjs

import { execFileSync } from 'node:child_process'
import { cpSync, existsSync, rmSync } from 'node:fs'
import path from 'node:path'

const root = path.resolve(import.meta.dirname, '..')
for (const [project, name] of [['pebble', 'alo-pebble.pbw'], ['pebble-watchface', 'alo-ink-watchface.pbw']]) {
  const directory = path.join(root, project)
  rmSync(path.join(directory, 'build'), { recursive: true, force: true })
  execFileSync(process.env.PEBBLE || 'pebble', ['build'], { cwd: directory, stdio: 'inherit' })
  const built = path.join(directory, 'build', `${project}.pbw`)
  if (!existsSync(built)) throw new Error(`pebble build left no ${built}`)
  // It is for everybody: where one Mac is has no place in it.
  const script = execFileSync('unzip', ['-p', built, 'pebble-js-app.js'], { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 })
  const address = /\b(?:100|10|192\.168|172)(?:\.\d{1,3}){2,3}\b/.exec(script)
  if (address) throw new Error(`${name} has an address in it: ${address[0]}`)
  cpSync(built, path.join(root, 'native', 'Resources', name))
  console.log(`native/Resources/${name}`)
}
