// Yap on the Mac, for alo and alo Ink: pairing with it, and sealed requests to wherever it is now.

var seal = require('./seal');

var LINE = /^alo1:([\w.,-]+):(\d{1,5}):([0-9a-f]{64})$/;
var PAIR = '/v1/wearable/pair';
var NAMES = { gabbro: 'Pebble Round 2', emery: 'Pebble Time 2' };

/** `app` is 'alo' or 'face'. */
function Mac(app) {
  this.app = app;
  this.kept = read() || {};
  this.sealer = this.kept.token ? new seal.Sealer(this.kept.token) : null;
}

function read() {
  try { return JSON.parse(localStorage.getItem('mac')); } catch (error) { return null; }
}

Mac.prototype.isPaired = function () { return this.sealer !== null; };

Mac.prototype.keep = function (change) {
  for (var key in change) this.kept[key] = change[key];
  localStorage.setItem('mac', JSON.stringify(this.kept));
};

/** Where the Mac says it is now. The one that answered last stays first. */
Mac.prototype.moved = function (hosts) {
  if (!hosts || !hosts.length) return;
  var first = this.kept.hosts[0];
  if (hosts.indexOf(first) > 0) hosts = [first].concat(hosts.filter(function (host) { return host !== first; }));
  if (hosts.join() !== this.kept.hosts.join()) this.keep({ hosts: hosts });
};

/**
 * done(status, reply): status 0 when no Mac was reached, 401 when one was that does not know this watch.
 * Each address is tried once. Only what is sealed with the pairing's own key is believed.
 */
Mac.prototype.request = function (method, target, body, done, timeout) {
  if (!this.sealer) return done(401, null);
  this.exchange(this.sealer, this.kept.hosts, this.kept.port, method, target, body, timeout || 5000, done);
};

Mac.prototype.exchange = function (sealer, hosts, port, method, target, body, timeout, done) {
  var self = this, index = 0, isUnknown = false, retries = 0;
  var bytes = body instanceof ArrayBuffer ? new Uint8Array(body) : seal.utf8(body ? JSON.stringify(body) : '');

  function next() {
    index += 1;
    retries = 0;
    if (index < hosts.length) attempt();
    else done(isUnknown ? 401 : 0, null);
  }

  function attempt() {
    var sealed = sealer.seal(method, target, {}, bytes);
    send(method, 'http://' + hosts[index] + ':' + port + target, sealed.authorization, sealed.body, timeout, function (status, answer) {
      if (status === 0) return next();
      var opened = sealer.open(answer, method, target, sealed.salt);
      if (opened === 'again' && retries++ < 2) return attempt();
      if (!opened || opened === 'again') {
        if (status === 401) isUnknown = true;
        return next();
      }
      if (index > 0 && hosts === self.kept.hosts) {
        self.keep({ hosts: [hosts[index]].concat(hosts.filter(function (host, at) { return at !== index; })) });
      }
      var reply = null;
      try { reply = JSON.parse(seal.fromUTF8(opened.body)); } catch (error) { /* There is none. */ }
      done(opened.status, reply);
    });
  }
  attempt();
};

function send(method, url, authorization, body, timeout, done) {
  var xhr = new XMLHttpRequest(), isSettled = false;
  function settle(status) {
    if (isSettled) return;
    isSettled = true;
    done(status, status && xhr.response ? new Uint8Array(xhr.response) : new Uint8Array(0));
  }
  xhr.open(method, url, true);
  xhr.responseType = 'arraybuffer';
  xhr.timeout = timeout;
  if (authorization) xhr.setRequestHeader('Authorization', authorization);
  xhr.setRequestHeader('Content-Type', 'application/octet-stream');
  xhr.onload = function () { settle(xhr.status); };
  xhr.onerror = xhr.ontimeout = xhr.onabort = function () { settle(0); };
  // Sealed, there is always something: no body still has its tag.
  xhr.send(body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength));
}

// MARK: Pairing

/** What the settings page or Yap handed over: a setup line, six digits, or null for anything else. */
function parse(response) {
  if (!response || response === 'CANCELLED') return null;
  var text;
  try { text = decodeURIComponent(response).trim(); } catch (error) { return null; }
  var line = LINE.exec(text), code = text.replace(/[\s-]/g, '');
  if (line) return { hosts: line[1].split(','), port: Number(line[2]), key: line[3] };
  return /^\d{6}$/.test(code) ? { code: code } : null;
}

/** done(why): null once paired. */
Mac.prototype.pair = function (response, done) {
  var self = this, setup = parse(response), info = null;
  if (!setup) return done('bad_code');
  try { info = Pebble.getActiveWatchInfo(); } catch (error) { /* A name is all it is for. */ }
  var about = { name: NAMES[info && info.platform] || 'Pebble', app: this.app };

  function finished(status, reply) {
    if (status !== 200 || !reply || !reply.token) {
      return done(status === 0 ? 'unreachable' : status === 423 ? 'locked' : 'bad_code');
    }
    self.keep({ token: reply.token, hosts: reply.hosts && reply.hosts.length ? reply.hosts : setup.hosts || self.kept.hosts, port: reply.port });
    self.sealer = new seal.Sealer(reply.token);
    done(null);
  }

  if (setup.key) {
    return this.exchange(new seal.Sealer(setup.key), setup.hosts, setup.port, 'POST', PAIR, about, 5000, finished);
  }
  // Six digits say nothing of where. A Mac this was paired with before can be asked, over Tailscale alone.
  var hosts = (this.kept.hosts || []).filter(isTailscale);
  if (!hosts.length) return done('needs_setup');
  about.code = setup.code;
  send('POST', 'http://' + hosts[0] + ':' + this.kept.port + PAIR + '-code', null, seal.utf8(JSON.stringify(about)), 5000, function (status, answer) {
    var reply = null;
    try { reply = JSON.parse(seal.fromUTF8(answer)); } catch (error) { /* Not Yap. */ }
    finished(status, reply);
  });
};

function isTailscale(host) {
  var parts = host.split('.').map(Number);
  return parts.length === 4 && parts[0] === 100 && parts[1] >= 64 && parts[1] < 128;
}

/** The whole settings page, in its address. */
function page(isPaired) {
  return 'data:text/html;charset=utf-8,' + encodeURIComponent([
    '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>alo</title>',
    '<meta name="viewport" content="width=device-width,initial-scale=1"><style>',
    'body{margin:0;padding:32px 24px;background:#faf8f4;color:#1c1a17;font:17px/1.45 -apple-system,sans-serif}',
    'h1{font:600 30px/1.1 ui-serif,Georgia,serif;margin:0 0 8px}h1 i{display:inline-block;width:4px;height:26px;margin-left:4px;background:#ff5a1f;vertical-align:-3px}',
    'p{margin:0 0 24px;color:#5f5a52}label{display:block;margin:0 0 6px;font-weight:600}',
    'input{box-sizing:border-box;width:100%;min-height:48px;margin:0 0 12px;padding:0 14px;border:1px solid #8d867a;border-radius:10px;background:#fff;color:inherit;font:inherit}',
    'a,button{display:block;box-sizing:border-box;width:100%;min-height:50px;padding:13px;border:0;border-radius:10px;background:#1c1a17;color:#faf8f4;font:600 17px/24px -apple-system,sans-serif;text-align:center;text-decoration:none}',
    'button{background:none;color:inherit;border:1px solid #8d867a}#n{margin:12px 0 32px;min-height:50px}',
    '@media(prefers-color-scheme:dark){body{background:#1c1a17;color:#faf8f4}p{color:#b8b1a5}input{background:#2a2723}a{background:#faf8f4;color:#1c1a17}}',
    '</style></head><body><h1>alo<i></i></h1><p>', isPaired ? 'Paired with Yap. You can pair it again here.' : 'Pair this watch with Yap.', '</p>',
    '<a id="y" href="yap://pebble/pair">Connect with Yap</a>',
    '<p id="n" role="status"></p>',
    '<form id="f"><label for="c">Or paste a setup</label>',
    '<input id="c" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="From Yap’s settings" required>',
    '<button>Pair</button></form><script>',
    'document.getElementById("y").onclick=function(){setTimeout(function(){if(!document.hidden)document.getElementById("n").textContent=',
    '"If Yap didn’t open: open it yourself, go to Settings → Pebble, and tap Connect."},1200)};',
    'document.getElementById("f").onsubmit=function(e){e.preventDefault();var m=/[?&]return_to=([^&]+)/.exec(location.search);',
    'location.href=(m?decodeURIComponent(m[1]):"pebblejs://close#")+encodeURIComponent(document.getElementById("c").value.trim())}',
    '</script></body></html>',
  ].join(''));
}

module.exports = { Mac: Mac, parse: parse, page: page };
