import fs from 'node:fs'
import { readJSONIfPresent } from './files.mjs'

/**
 * Whether anything may pass between this Mac and the watch. Read from disk every time it is asked,
 * never kept: the answer has to be the one that is true now.
 *
 * Whatever cannot be read counts as locked. That includes a settings file that is missing, which
 * Yap's own command line forgives and this does not, because it answers over a network.
 */
export function isLocked(paths, env = process.env) {
  if (['1', 'true', 'yes', 'on'].includes(env.YAP_PRIVACY_LOCK?.trim().toLowerCase())) return true
  try {
    fs.lstatSync(paths.lock)
    return true
  } catch (error) {
    if (error.code !== 'ENOENT') return true
  }
  let config
  try {
    config = readJSONIfPresent(paths.yapConfig)
  } catch {
    return true
  }
  if (config === null || typeof config !== 'object' || Array.isArray(config)) return true
  // Privacy Lock may be left out: Yap on the Mac does not write it. Present, only `false` is off.
  if ('privacyLockEnabled' in config && config.privacyLockEnabled !== false) return true
  // The Ambient Vault is always written.
  return config.ambientEncryptWithSecureEnclave !== false
}

/** Whether Ghost Mode is on. A state that cannot be read counts as on, as it does in Yap. */
export function isGhost(paths, now = Date.now()) {
  let state
  try {
    state = readJSONIfPresent(paths.ghost)
  } catch {
    return true
  }
  if (state === null) return false
  if (typeof state !== 'object' || typeof state.active !== 'boolean') return true
  if (!state.active) return false
  if (state.expiresAt === undefined || state.expiresAt === null) return true
  // Swift writes a date as seconds since 2001.
  if (typeof state.expiresAt !== 'number') return true
  return (state.expiresAt + 978_307_200) * 1000 > now
}

/**
 * Why a recording of `kind` may not be made, or null when it may.
 *
 * Privacy Mute is what Yap on the Mac has for a Privacy Lock, so it stops every kind, and so does not
 * knowing whether it is on. Ghost Mode, here or nearby, stops what takes in the room. A voice note is
 * somebody talking to their own watch and goes on.
 */
export function refusal(kind, { locked, ghost, ambient, meeting }) {
  if (locked !== false) return 'locked'
  if (ambient === 'unknown') return 'yap_off'
  if (ambient === 'paused') return 'paused'
  if (kind === 'note') return null
  if (ghost !== false) return 'ghost'
  // Yap says no more than "Paused" when somebody nearby is in Ghost Mode.
  if (ambient === 'held' || meeting === 'paused') return 'held'
  if (kind === 'ambient' && ambient === 'meeting') return 'in_meeting'
  if (kind === 'ambient' && ambient !== 'listening') return 'ambient_off'
  return null
}
