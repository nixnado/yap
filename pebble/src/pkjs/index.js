var P = require('./protocol');
var Recorder = require('./recorder').Recorder;
var reason = require('./recorder').reason;
var settings = require('./settings');
var defaults = require('./defaults.json');

var POLL_MS = 3000;
/** The watch takes the Mac for gone after 20 seconds without a word. */
var HEARTBEAT_MS = 9000;
var MAX_NOTE = 400;

var host = localStorage.getItem('host') || defaults.host;
var token = localStorage.getItem('token');
var lastStatus = '';
var lastSentAt = 0;
var lastAlert = null;
var misses = 0;
var polling = false;
var kind = null;
var stopTimer = null;
var silentSince = 0;
/** Locked on the watch, and the Mac has yet to hear of it. Kept, so closing the app does not undo it. */
var owesLock = localStorage.getItem('owesLock') === '1';
/** A status asked for before the lock says nothing about after it. */
var locks = 0;

// MARK: The watch

var outbox = [];
var isSending = false;

function toWatch(message) {
  outbox.push({ message: message, tries: 0 });
  flush();
}

function flush() {
  if (isSending || outbox.length === 0) return;
  isSending = true;
  var next = outbox[0];
  function settled(ok) {
    isSending = false;
    next.tries += 1;
    if (ok || next.tries >= 3) outbox.shift();
    setTimeout(flush, ok ? 0 : 300);
  }
  Pebble.sendAppMessage(next.message, function () { settled(true); }, function () { settled(false); });
}

function toast(why, buzz) {
  toWatch({ Toast: P.WHY[why] || 'That didn’t work', Buzz: buzz === undefined ? P.BUZZ.refused : buzz });
}

// MARK: The Mac

function request(method, path, body, done) {
  if (!token && path !== '/v1/pair') return done(401, { error: 'unpaired' });
  if (!settings.isAllowedHost(host)) return done(0, null);
  var xhr = new XMLHttpRequest();
  var settled = false;
  function settle(status) {
    if (settled) return;
    settled = true;
    var reply = null;
    try { reply = JSON.parse(xhr.responseText); } catch (error) { /* Not from the bridge. */ }
    done(reply === null ? 0 : status, reply);
  }
  xhr.open(method, 'http://' + host + ':' + defaults.port + path, true);
  // The end of a voice note is answered once it is transcribed.
  xhr.timeout = /finish$/.test(path) ? 120000 : 8000;
  if (token) xhr.setRequestHeader('Authorization', 'Bearer ' + token);
  xhr.onload = function () { settle(xhr.status); };
  xhr.onerror = xhr.ontimeout = xhr.onabort = function () { settle(0); };
  if (body instanceof ArrayBuffer) {
    xhr.setRequestHeader('Content-Type', 'audio/wav');
    xhr.send(body);
  } else if (body) {
    xhr.setRequestHeader('Content-Type', 'application/json');
    xhr.send(JSON.stringify(body));
  } else {
    xhr.send();
  }
}

function post(path, body, done) { request('POST', path, body, done); }

/** What the watch shows. Sent when it changed, and now and then so the watch knows it still holds. */
function show(link, status) {
  var message = {
    Link: link,
    State: P.STATE[status.state] || 0,
    Ghost: status.ghost ? 1 : 0,
    Meeting: P.MEETING[status.meeting] || 0,
    Marks: status.marks || 0,
    Line: status.line || '',
  };
  var key = JSON.stringify(message);
  var isDue = Date.now() - lastSentAt >= HEARTBEAT_MS;
  if (key === lastStatus && !isDue) return;
  lastStatus = key;
  lastSentAt = Date.now();
  // It counts on by itself, so this alone is no reason to send.
  message.Elapsed = status.elapsed || 0;
  toWatch(message);
}

function poll() {
  if (polling) return;
  polling = true;
  if (owesLock) sendLock();
  var before = locks;
  request('GET', '/v1/status', null, function (code, status) {
    polling = false;
    if (owesLock) return show(P.LINK.ready, { state: 'locked' });
    if (before !== locks) return poll();
    if (code === 200) {
      misses = 0;
      show(P.LINK.ready, status);
      if (status.state === 'locked') dropRecording('locked');
      if (status.alert && status.alert.id !== lastAlert) {
        lastAlert = status.alert.id;
        var isName = status.alert.kind === 'name';
        toWatch({ Toast: isName ? 'Someone said your name' : 'Yap heard something', Buzz: isName ? P.BUZZ.name : P.BUZZ.room });
      }
    } else if (code === 401) {
      show(P.LINK.unpaired, {});
    } else {
      misses += 1;
      // What was last heard of the Mac may no longer be so.
      if (misses >= 2) show(P.LINK.unreachable, {});
    }
  });
}

// MARK: Recording

var recorder = new Recorder(post, {
  heard: function () { toWatch({ Heard: 1 }); },
  ended: function (why) {
    kind = null;
    toWatch({ Permit: 0 });
    toast(why, why === 'locked' ? P.BUZZ.locked : P.BUZZ.refused);
    poll();
  },
});

function dropRecording(why) {
  if (kind !== null) recorder.end(why);
}

/** The microphone is only opened once the Mac has said that it may be. */
function startRecording(which) {
  kind = P.KIND[which];
  recorder.start(kind, function (why) {
    if (why === null) return toWatch({ Permit: 1 });
    kind = null;
    toWatch({ Permit: 0 });
    toast(why, why === 'locked' ? P.BUZZ.locked : P.BUZZ.refused);
    poll();
  });
}

/** The last of the audio arrives before `audiostreamstop`, which may come after the command. */
function stopRecording() {
  clearTimeout(stopTimer);
  stopTimer = setTimeout(finishRecording, Date.now() - silentSince < 1500 ? 0 : 1500);
}

function finishRecording() {
  if (stopTimer === null) return;
  clearTimeout(stopTimer);
  stopTimer = null;
  var isNote = kind === 'note';
  recorder.finish(function (why, reply) {
    kind = null;
    if (why) {
      toWatch({ Permit: 0 });
      toast(why, why === 'locked' ? P.BUZZ.locked : P.BUZZ.refused);
    } else if (isNote) {
      toWatch({ Permit: 0, Note: (reply.text || P.WHY.silent).slice(0, MAX_NOTE), Buzz: P.BUZZ.stopped });
    } else {
      toWatch({ Permit: 0, Toast: 'Saved to Yap', Buzz: P.BUZZ.stopped });
    }
    poll();
  });
}

// MARK: Steering

function act(action, onDone) {
  post('/v1/action', { action: action }, function (status, reply) {
    if (status === 200 && reply.ok) onDone();
    else if (status === 423) toast('locked', P.BUZZ.locked);
    else toast(status === 200 ? reply.error : reason(status, reply));
    poll();
  });
}

/** Holds from this moment, whether or not the Mac can be reached, and is told to it until it has heard. */
function lock() {
  kind = null;
  recorder.cancel();
  owesLock = true;
  localStorage.setItem('owesLock', '1');
  sendLock();
}

function sendLock() {
  post('/v1/action', { action: 'lock' }, function (status, reply) {
    if (status !== 200 || !reply.ok || !owesLock) return;
    owesLock = false;
    locks += 1;
    localStorage.removeItem('owesLock');
  });
}

function buzz(which, words) {
  return function () { toWatch(words ? { Toast: words, Buzz: which } : { Buzz: which }); };
}

function onCommand(command, which) {
  var C = P.COMMAND;
  if (command === C.recordStart) return startRecording(which);
  if (command === C.recordStop) return stopRecording();
  if (command === C.recordCancel) { kind = null; return recorder.cancel(); }
  if (command === C.mark) return act('mark', buzz(P.BUZZ.marked, 'Marked'));
  if (command === C.pause) return act('pause', buzz(P.BUZZ.stopped));
  if (command === C.resume) return act('resume', buzz(P.BUZZ.started));
  if (command === C.meetingStart) return act('meetingStart', buzz(P.BUZZ.started));
  if (command === C.meetingStop) return act('meetingStop', buzz(P.BUZZ.stopped));
  if (command === C.lock) return lock();
  lastStatus = '';
  poll();
}

// MARK: Events

Pebble.addEventListener('ready', function () {
  poll();
  setInterval(poll, POLL_MS);
});

Pebble.addEventListener('appmessage', function (event) {
  onCommand(event.payload.Command, event.payload.Kind);
});

Pebble.addEventListener('audiostream', function (event) { recorder.audio(event.data); });
Pebble.addEventListener('audiostreamstop', function () {
  silentSince = Date.now();
  finishRecording();
});

Pebble.addEventListener('showConfiguration', function () {
  Pebble.openURL(settings.page(host, Boolean(token)));
});

Pebble.addEventListener('webviewclosed', function (event) {
  var entered = settings.parse(event && event.response);
  if (!entered) return;
  host = entered.host;
  post('/v1/pair', { code: entered.code }, function (status, reply) {
    if (status !== 200) return toast(reason(status, reply));
    token = reply.token;
    localStorage.setItem('host', host);
    localStorage.setItem('token', token);
    toWatch({ Toast: 'Paired', Buzz: P.BUZZ.started });
    poll();
  });
});
