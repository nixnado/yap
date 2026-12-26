import os from 'node:os'
import path from 'node:path'

/**
 * Where Yap and this bridge keep things. `YAP_HOME_DIR` moves both, as it does for Yap itself, so a
 * test never sees the real ones.
 */
export function makePaths(env = process.env) {
  const home = env.YAP_HOME_DIR?.startsWith('/') ? env.YAP_HOME_DIR : os.homedir()
  const support = path.join(home, 'Library/Application Support/yap')
  const bridge = path.join(home, 'Library/Application Support/yap-pebble')
  return {
    home,
    yapConfig: path.join(home, '.config/yap/config.json'),
    yapState: path.join(support, 'state.json'),
    yapSocket: path.join(support, 'meeting.sock'),
    ghost: path.join(support, 'ghost.json'),
    meetings: path.join(support, 'Meetings'),
    bridge,
    settings: path.join(bridge, 'bridge.json'),
    pairing: path.join(bridge, 'pairing.json'),
    alert: path.join(bridge, 'alert.json'),
    lock: path.join(bridge, 'locked'),
    captures: path.join(bridge, 'captures'),
  }
}
