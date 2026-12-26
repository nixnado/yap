// The settings page, which is all in its own address, and what it hands back.

/** Tailscale's own addresses alone: it encrypts what is sent, and plain HTTP on Wi-Fi would not be. */
function isAllowedHost(host) {
  var parts = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(host);
  if (!parts || parts.slice(1).some(function (part) { return Number(part) > 255; })) return false;
  return (Number(parts[1]) === 100 && Number(parts[2]) >= 64 && Number(parts[2]) < 128) || host === '127.0.0.1';
}

function page(host, isPaired) {
  var safeHost = isAllowedHost(host) ? host : '';
  return 'data:text/html;charset=utf-8,' + encodeURIComponent([
    '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>alo</title>',
    '<meta name="viewport" content="width=device-width,initial-scale=1"><style>',
    'body{margin:0;padding:32px 24px;background:#faf8f4;color:#1c1a17;font:17px/1.45 -apple-system,sans-serif}',
    'h1{font:600 30px/1.1 ui-serif,Georgia,serif;margin:0 0 8px}h1 i{display:inline-block;width:4px;height:26px;margin-left:4px;background:#ff5a1f;vertical-align:-3px}',
    'p{margin:0 0 24px;color:#5f5a52}label{display:block;margin:0 0 6px;font-weight:600}',
    'input{box-sizing:border-box;width:100%;min-height:48px;margin:0 0 20px;padding:0 14px;border:1px solid #8d867a;border-radius:10px;background:#fff;color:inherit;font:inherit}',
    'button{width:100%;min-height:50px;border:0;border-radius:10px;background:#1c1a17;color:#faf8f4;font:600 17px -apple-system,sans-serif}',
    'code{font-size:15px}@media(prefers-color-scheme:dark){body{background:#1c1a17;color:#faf8f4}p{color:#b8b1a5}input{background:#2a2723}button{background:#faf8f4;color:#1c1a17}}',
    '</style></head><body><h1>alo<i></i></h1>',
    '<p>', isPaired ? 'Paired with your Mac. Enter a new code to pair again.' : 'Pair with Yap on your Mac.', '</p>',
    '<form id="f"><label for="h">Mac’s Tailscale address</label>',
    '<input id="h" value="', safeHost, '" placeholder="100.x.y.z" inputmode="decimal" autocomplete="off" required>',
    '<label for="c">Pairing code</label>',
    '<input id="c" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" autocomplete="one-time-code" required>',
    '<p>On the Mac, run <code>node pebble/bridge/server.mjs pair</code> to see both.</p>',
    '<button>Pair</button></form><script>',
    'document.getElementById("f").onsubmit=function(e){e.preventDefault();',
    'var m=/[?&]return_to=([^&]+)/.exec(location.search);',
    'location.href=(m?decodeURIComponent(m[1]):"pebblejs://close#")+encodeURIComponent(JSON.stringify(',
    '{host:document.getElementById("h").value.trim(),code:document.getElementById("c").value.trim()}))}',
    '</script></body></html>',
  ].join(''));
}

/** {host, code}, or null when the page was closed or holds something else. */
function parse(response) {
  if (!response || response === 'CANCELLED') return null;
  var value;
  try {
    value = JSON.parse(response.charAt(0) === '{' ? response : decodeURIComponent(response));
  } catch (error) {
    return null;
  }
  return value && isAllowedHost(value.host) && /^\d{6}$/.test(value.code) ? { host: value.host, code: value.code } : null;
}

module.exports = { page: page, parse: parse, isAllowedHost: isAllowedHost };
