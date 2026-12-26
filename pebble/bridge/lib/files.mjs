import fs from 'node:fs'
import path from 'node:path'
import { randomBytes } from 'node:crypto'

export function makePrivateDir(dir) {
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 })
}

/** Written whole or not at all, and for this user alone. */
export function writePrivate(file, data) {
  makePrivateDir(path.dirname(file))
  const temporary = `${file}.${randomBytes(6).toString('hex')}`
  fs.writeFileSync(temporary, data, { mode: 0o600, flag: 'wx' })
  fs.renameSync(temporary, file)
}

/** What is in `file`, or null when there is no such file. Anything else that is wrong is thrown. */
export function readJSONIfPresent(file) {
  let text
  try {
    text = fs.readFileSync(file, 'utf8')
  } catch (error) {
    if (error.code === 'ENOENT') return null
    throw error
  }
  return JSON.parse(text)
}
