// Yap's sealed sync (E2EE v2) for PebbleKit JS, which has no cryptography of its own. The same wire
// format as PhoneSyncE2EE.swift: HKDF-SHA256 keys, an HMAC over the header, ChaCha20-Poly1305 over
// the rest. Checked against Node's and against Yap's golden vectors in the tests.

var DOMAIN = 'yap.phone-sync.e2ee.v2';
var HEADER_BYTES = 104, FIELD_BYTES = 72, TAG_BYTES = 16;
var TO_MAC = 1, TO_PHONE = 2;

// MARK: Bytes

function utf8(text) {
  var encoded = unescape(encodeURIComponent(text)), out = new Uint8Array(encoded.length);
  for (var i = 0; i < encoded.length; i++) out[i] = encoded.charCodeAt(i);
  return out;
}

function fromUTF8(bytes) {
  var text = '';
  for (var i = 0; i < bytes.length; i++) text += String.fromCharCode(bytes[i]);
  return decodeURIComponent(escape(text));
}

function concat(parts) {
  var length = parts.reduce(function (sum, part) { return sum + part.length; }, 0);
  var out = new Uint8Array(length), at = 0;
  parts.forEach(function (part) { out.set(part, at); at += part.length; });
  return out;
}

function bigEndian(number, count) {
  var out = new Uint8Array(count);
  for (var i = count - 1; i >= 0; i--) { out[i] = number % 256; number = Math.floor(number / 256); }
  return out;
}

function readBigEndian(bytes) {
  var number = 0;
  for (var i = 0; i < bytes.length; i++) number = number * 256 + bytes[i];
  return number;
}

function equal(a, b) {
  var difference = a.length ^ b.length;
  for (var i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

var ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function base64(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i += 3) {
    var n = bytes[i] << 16 | (bytes[i + 1] || 0) << 8 | (bytes[i + 2] || 0);
    out += ALPHABET[n >> 18] + ALPHABET[n >> 12 & 63]
      + (i + 1 < bytes.length ? ALPHABET[n >> 6 & 63] : '=') + (i + 2 < bytes.length ? ALPHABET[n & 63] : '=');
  }
  return out;
}

/** Takes the URL alphabet as well, and leaves out what is in neither. */
function fromBase64(text) {
  var out = [], buffer = 0, bits = 0;
  for (var i = 0; i < text.length; i++) {
    var value = ALPHABET.indexOf(text[i] === '-' ? '+' : text[i] === '_' ? '/' : text[i]);
    if (value < 0) continue;
    buffer = (buffer << 6 | value) & 0xffff;
    bits += 6;
    if (bits >= 8) { bits -= 8; out.push(buffer >> bits & 255); }
  }
  return new Uint8Array(out);
}

// MARK: SHA-256

var K = (function () {
  var out = [], n = 2;
  while (out.length < 64) {
    var isPrime = true;
    for (var d = 2; d * d <= n; d++) if (n % d === 0) { isPrime = false; break; }
    if (isPrime) out.push((Math.pow(n, 1 / 3) % 1) * 4294967296 | 0);
    n++;
  }
  return out;
})();

function sha256(message) {
  var h = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
  var padded = new Uint8Array((message.length + 72) >> 6 << 6);
  padded.set(message);
  padded[message.length] = 0x80;
  padded.set(bigEndian(message.length * 8, 8), padded.length - 8);
  var w = new Int32Array(64);
  for (var at = 0; at < padded.length; at += 64) {
    for (var i = 0; i < 64; i++) {
      if (i < 16) {
        w[i] = padded[at + i * 4] << 24 | padded[at + i * 4 + 1] << 16 | padded[at + i * 4 + 2] << 8 | padded[at + i * 4 + 3];
      } else {
        var x = w[i - 15], y = w[i - 2];
        w[i] = w[i - 16] + ((x >>> 7 | x << 25) ^ (x >>> 18 | x << 14) ^ x >>> 3) + w[i - 7]
          + ((y >>> 17 | y << 15) ^ (y >>> 19 | y << 13) ^ y >>> 10) | 0;
      }
    }
    var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], l = h[7];
    for (i = 0; i < 64; i++) {
      var t = l + ((e >>> 6 | e << 26) ^ (e >>> 11 | e << 21) ^ (e >>> 25 | e << 7)) + (e & f ^ ~e & g) + K[i] + w[i] | 0;
      var u = ((a >>> 2 | a << 30) ^ (a >>> 13 | a << 19) ^ (a >>> 22 | a << 10)) + (a & b ^ a & c ^ b & c) | 0;
      l = g; g = f; f = e; e = d + t | 0; d = c; c = b; b = a; a = t + u | 0;
    }
    h = [h[0] + a | 0, h[1] + b | 0, h[2] + c | 0, h[3] + d | 0, h[4] + e | 0, h[5] + f | 0, h[6] + g | 0, h[7] + l | 0];
  }
  return concat(h.map(function (word) { return bigEndian(word >>> 0, 4); }));
}

function hmac(key, message) {
  if (key.length > 64) key = sha256(key);
  var inner = new Uint8Array(64), outer = new Uint8Array(64);
  for (var i = 0; i < 64; i++) { inner[i] = (key[i] || 0) ^ 0x36; outer[i] = (key[i] || 0) ^ 0x5c; }
  return sha256(concat([outer, sha256(concat([inner, message]))]));
}

function hkdf(key, salt, info, count) {
  // Never more than one block is asked for.
  return hmac(hmac(salt, key), concat([info, new Uint8Array([1])])).subarray(0, count);
}

// MARK: ChaCha20-Poly1305

function words(bytes) {
  var out = [];
  for (var i = 0; i < bytes.length; i += 4) out.push(bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16 | bytes[i + 3] << 24);
  return out;
}

function quarter(x, a, b, c, d) {
  var n;
  x[a] = x[a] + x[b] | 0; n = x[d] ^ x[a]; x[d] = n << 16 | n >>> 16;
  x[c] = x[c] + x[d] | 0; n = x[b] ^ x[c]; x[b] = n << 12 | n >>> 20;
  x[a] = x[a] + x[b] | 0; n = x[d] ^ x[a]; x[d] = n << 8 | n >>> 24;
  x[c] = x[c] + x[d] | 0; n = x[b] ^ x[c]; x[b] = n << 7 | n >>> 25;
}

/** `data` with the key stream from block `counter` on. */
function chacha20(key, nonce, counter, data) {
  var state = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574].concat(words(key), [counter], words(nonce));
  var out = new Uint8Array(data.length), x = new Int32Array(16);
  for (var at = 0; at < data.length; at += 64) {
    for (var i = 0; i < 16; i++) x[i] = state[i];
    for (i = 0; i < 10; i++) {
      quarter(x, 0, 4, 8, 12); quarter(x, 1, 5, 9, 13); quarter(x, 2, 6, 10, 14); quarter(x, 3, 7, 11, 15);
      quarter(x, 0, 5, 10, 15); quarter(x, 1, 6, 11, 12); quarter(x, 2, 7, 8, 13); quarter(x, 3, 4, 9, 14);
    }
    var end = Math.min(64, data.length - at);
    for (i = 0; i < end; i++) out[at + i] = data[at + i] ^ (x[i >> 2] + state[i >> 2] | 0) >>> (i & 3) * 8;
    state[12] = state[12] + 1 | 0;
  }
  return out;
}

/** Sixteen bytes and a top bit as ten digits of 13 bits. */
function digits(bytes, at, top) {
  var out = [], buffer = 0, bits = 0, i = 0;
  while (out.length < 10) {
    while (bits < 13) { buffer |= (i < 16 ? bytes[at + i] : i === 16 ? top : 0) << bits; bits += 8; i++; }
    out.push(buffer & 8191);
    buffer >>>= 13;
    bits -= 13;
  }
  return out;
}

function poly1305(key, message) {
  var clamped = new Uint8Array(key.subarray(0, 16));
  [3, 7, 11, 15].forEach(function (i) { clamped[i] &= 15; });
  [4, 8, 12].forEach(function (i) { clamped[i] &= 252; });
  var r = digits(clamped, 0, 0), h = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], sum = [];
  var i, j, carry, total;
  // Twenty digits, so the ones that wrap around (times five) are found without asking.
  var wrapped = r.map(function (digit) { return digit * 5; }).concat(r);
  for (var at = 0; at < message.length; at += 16) {
    var block = message, from = at, top = 1;
    if (at + 16 > message.length) {
      block = new Uint8Array(16);
      block.set(message.subarray(at));
      block[message.length - at] = 1;
      from = top = 0;
    }
    var m = digits(block, from, top);
    for (i = 0; i < 10; i++) h[i] += m[i];
    carry = 0;
    for (i = 0; i < 10; i++) {
      total = carry;
      for (j = 0; j < 10; j++) total += h[j] * wrapped[10 + i - j];
      carry = Math.floor(total / 8192);
      sum[i] = total - carry * 8192;
    }
    carry = carry * 5 + sum[0];
    h = sum.slice();
    h[0] = carry % 8192;
    h[1] += Math.floor(carry / 8192);
  }
  for (j = 0; j < 2; j++) {
    for (i = 0, carry = 0; i < 10; i++) { h[i] += carry; carry = h[i] >> 13; h[i] &= 8191; }
    h[0] += carry * 5;
  }
  // Less the prime, when it is not smaller than that.
  var less = [];
  for (i = 0, carry = 5; i < 10; i++) { less[i] = h[i] + carry; carry = less[i] >> 13; less[i] &= 8191; }
  if (carry) h = less;
  var out = new Uint8Array(16), pad = key.subarray(16, 32), buffer = 0, bits = 0, digit = 0;
  for (i = 0, carry = 0; i < 16; i++) {
    if (bits < 8) { buffer |= h[digit++] << bits; bits += 13; }
    carry += (buffer & 255) + pad[i];
    out[i] = carry;
    carry >>= 8;
    buffer >>= 8;
    bits -= 8;
  }
  return out;
}

function tagOf(key, nonce, extra, sealed) {
  function padding(length) { return new Uint8Array((16 - length % 16) % 16); }
  function littleEndian(number) { return new Uint8Array(Array.prototype.reverse.call(bigEndian(number, 8))); }
  return poly1305(chacha20(key, nonce, 0, new Uint8Array(32)), concat([
    extra, padding(extra.length), sealed, padding(sealed.length), littleEndian(extra.length), littleEndian(sealed.length)]));
}

// MARK: Messages

function frame(headers, body) {
  var names = Object.keys(headers).sort();
  return concat([bigEndian(0, 2), bigEndian(names.length, 2)].concat(names.map(function (name) {
    var value = utf8(headers[name]);
    return concat([bigEndian(name.length, 2), utf8(name), bigEndian(value.length, 2), value]);
  }), [body]));
}

function unframe(bytes) {
  var at = 4, count = readBigEndian(bytes.subarray(2, 4));
  for (var i = 0; i < count * 2; i++) at += 2 + readBigEndian(bytes.subarray(at, at + 2));
  return { status: readBigEndian(bytes.subarray(0, 2)), body: bytes.subarray(at) };
}

function Keys(token) {
  var root = sha256(utf8(token));
  function derive(purpose, count) {
    return hkdf(root, utf8(DOMAIN), concat([utf8(DOMAIN + '/' + purpose), bigEndian(1, 4)]), count);
  }
  this.id = derive('key-id', 16);
  this.header = [null, derive('header/to-mac', 32), derive('header/to-phone', 32)];
  this.body = [null, derive('body/to-mac', 32), derive('body/to-phone', 32)];
}

Keys.prototype.record = function (direction, salt) {
  return hkdf(this.body[direction], salt, utf8(DOMAIN + '/record'), 32);
};

function contextOf(fields, method, target, requestSalt) {
  return concat([utf8(DOMAIN), fields].concat([utf8(method), utf8(target), requestSalt].map(function (part) {
    return concat([bigEndian(part.length, 4), part]);
  })));
}

/** `message`: {direction, kind, salt, instance, sequence, timestamp, method, target, requestSalt, frame}. */
function seal(keys, message) {
  var fields = concat([
    new Uint8Array([2, message.direction, message.kind || 0, 0]), bigEndian(1, 4), keys.id, message.salt, message.instance,
    bigEndian(message.sequence, 8), bigEndian(message.timestamp, 8)]);
  var context = contextOf(fields, message.method, message.target, message.requestSalt || new Uint8Array(0));
  var key = keys.record(message.direction, message.salt), nonce = concat([new Uint8Array(4), bigEndian(message.sequence, 8)]);
  var sealed = chacha20(key, nonce, 1, message.frame);
  return {
    header: concat([fields, hmac(keys.header[message.direction], context)]),
    body: concat([sealed, tagOf(key, nonce, context, sealed)]),
  };
}

/** What the Mac answered to the request with `requestSalt`, or null when it is not from it. */
function open(keys, bytes, method, target, requestSalt) {
  if (bytes.length < HEADER_BYTES + TAG_BYTES) return null;
  var fields = bytes.subarray(0, FIELD_BYTES), sealed = bytes.subarray(HEADER_BYTES, bytes.length - TAG_BYTES);
  if (fields[0] !== 2 || fields[1] !== TO_PHONE || !equal(fields.subarray(8, 24), keys.id)) return null;
  var context = contextOf(fields, method, target, requestSalt);
  if (!equal(bytes.subarray(FIELD_BYTES, HEADER_BYTES), hmac(keys.header[TO_PHONE], context))) return null;
  var key = keys.record(TO_PHONE, fields.subarray(24, 40)), nonce = concat([new Uint8Array(4), fields.subarray(56, 64)]);
  if (!equal(bytes.subarray(bytes.length - TAG_BYTES), tagOf(key, nonce, context, sealed))) return null;
  var plain = unframe(chacha20(key, nonce, 1, sealed));
  return {
    isResync: fields[2] === 1, instance: new Uint8Array(fields.subarray(40, 56)), timestamp: readBigEndian(fields.subarray(64, 72)),
    status: plain.status, body: plain.body,
  };
}

/** One pairing. Its key never goes out: it seals what does, and opens what comes back. */
function Sealer(token) {
  this.keys = new Keys(token);
  this.instance = new Uint8Array(16);
  this.offset = 0;
  // Nothing but the time and chance to begin from, and they need only never be the same twice.
  this.sequence = 0;
  this.seed = String(Math.random()) + Date.now() + Math.random();
}

Sealer.prototype.seal = function (method, target, headers, body) {
  var now = Date.now(), sequence = ++this.sequence;
  var salt = hmac(this.keys.body[TO_MAC], utf8(['salt', this.seed, now, sequence, Math.random()].join('/'))).subarray(0, 16);
  var sealed = seal(this.keys, {
    direction: TO_MAC, salt: salt, instance: this.instance, sequence: sequence, timestamp: now + this.offset,
    method: method, target: target, frame: frame(headers, body),
  });
  return { salt: salt, authorization: 'Yap-E2EE ' + base64(sealed.header), body: sealed.body };
};

/** {status, body}, 'again' when the request is to be sealed anew, or null when this is not the Mac. */
Sealer.prototype.open = function (bytes, method, target, salt) {
  var answer = open(this.keys, bytes, method, target, salt);
  if (!answer || !answer.isResync) return answer;
  this.instance = answer.instance;
  this.offset = answer.timestamp - Date.now();
  return 'again';
};

module.exports = {
  Sealer: Sealer, Keys: Keys, seal: seal, open: open, frame: frame, utf8: utf8, fromUTF8: fromUTF8, base64: base64,
  fromBase64: fromBase64, sha256: sha256, hmac: hmac, chacha20: chacha20, tagOf: tagOf,
};
