var P = require('./protocol');
var Recorder = require('./recorder').Recorder;
var reason = require('./recorder').reason;
var link = require('./shared/mac');

var POLL_MS = 3000;
/** The watch takes the Mac for gone after 20 seconds without a word. */
var HEARTBEAT_MS = 9000;
var MAX_NOTE = 400;

var mac = new link.Mac('alo');
var lastStatus = '';
var lastSentAt = 0;
var lastAlert = null;
var misses = 0;
var isPolling = false;
var kind = null;
var stopTimer = null;
var silentSince = 0;
/** A status asked for before a lock says nothing about after it. */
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
  toWatch({ Toast: P.WHY[why] || P.WHY.declined, Buzz: buzz === undefined ? P.BUZZ.refused : buzz });
}

// MARK: The Mac

function post(target, body, done, timeout) { mac.request('POST', target, body, done, timeout); }

/** What the watch shows. Sent when it changed, and now and then so the watch knows it still holds. */
function show(state, status) {
  var message = {
    Link: state,
    State: P.STATE[status.state] || 0,
    Ghost: status.ghost ? 1 : 0,
    Meeting: P.MEETING[status.meeting] || 0,
    Marks: status.marks || 0,
    Line: status.line || '',
  };
  var key = JSON.stringify(message);
  if (key === lastStatus && Date.now() - lastSentAt < HEARTBEAT_MS) return;
  lastStatus = key;
  lastSentAt = Date.now();
  // It counts on by itself, so this alone is no reason to send.
  message.Elapsed = status.elapsed || 0;
  toWatch(message);
}

function poll() {
  if (isPolling) return;
  isPolling = true;
  var before = locks;
  mac.request('GET', '/v1/wearable/status', null, function (code, status) {
    isPolling = false;
    if (before !== locks) return poll();
    if (code === 200) {
      misses = 0;
      mac.moved(status.hosts);
      show(P.LINK.ready, status);
      if (status.state === 'locked' && kind !== null) recorder.end('locked');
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
  ended: function (why) { recordingOver(why); },
});

function recordingOver(why) {
  kind = null;
  toWatch({ Permit: 0 });
  toast(why, why === 'locked' ? P.BUZZ.locked : P.BUZZ.refused);
  poll();
}

/** The microphone is only opened once the Mac has said that it may be. */
function startRecording(which) {
  kind = P.KIND[which];
  recorder.start(kind, function (why) {
    if (why === null) toWatch({ Permit: 1 });
    else recordingOver(why);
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
    if (why) return recordingOver(why);
    kind = null;
    if (isNote) toWatch({ Permit: 0, Note: (reply.text || P.WHY.silent).slice(0, MAX_NOTE), Buzz: P.BUZZ.stopped });
    else toWatch({ Permit: 0, Toast: 'Saved to Yap', Buzz: P.BUZZ.stopped });
    poll();
  });
}

// MARK: Steering

function act(body, onDone, onRefused) {
  post('/v1/wearable/action', body, function (status, reply) {
    var why = status === 200 && reply && reply.ok ? null : status === 200 && reply ? reply.error : reason(status, reply);
    if (why === null) onDone();
    else if (onRefused) onRefused(why);
    else toast(why, why === 'locked' ? P.BUZZ.locked : P.BUZZ.refused);
    poll();
  });
}

function buzz(which, words) {
  return function () { toWatch(words ? { Toast: words, Buzz: which } : { Buzz: which }); };
}

/** The watch says it again until it hears that the Mac has it, so nothing of that is kept here. */
function lock() {
  kind = null;
  recorder.cancel();
  act({ action: 'lock' }, function () {
    locks += 1;
    toWatch({ LockDone: 1 });
  }, function () {});
}

/** Out of reach, the watch keeps a mark and sends it again. It has buzzed for it already. */
function mark(at) {
  act({ action: 'mark', at: at }, function () { toWatch({ MarkDone: at, Toast: 'Marked' }); }, function (why) {
    if (why !== 'nothing_to_mark') return;
    toWatch({ MarkDone: at });
    toast(why);
  });
}

function strike() {
  act({ action: 'strike', seconds: Math.max(0, 60 - recorder.strike()) }, buzz(P.BUZZ.struck, 'Forgotten'));
}

function onCommand(message) {
  var C = P.COMMAND;
  switch (message.Command) {
    case C.recordStart: return startRecording(message.Kind);
    case C.recordStop: return stopRecording();
    case C.recordCancel: kind = null; return recorder.cancel();
    case C.mark: return mark(message.At);
    case C.pause: return act({ action: 'pause' }, buzz(P.BUZZ.stopped));
    case C.resume: return act({ action: 'resume' }, buzz(P.BUZZ.started));
    case C.meetingStart: return act({ action: 'meetingStart' }, buzz(P.BUZZ.started));
    case C.meetingStop: return act({ action: 'meetingStop' }, buzz(P.BUZZ.stopped));
    case C.lock: return lock();
    case C.strike: return strike();
    case C.ghostOn: return act({ action: 'ghostOn' }, buzz(P.BUZZ.started, 'Ghost Mode is on'));
    case C.ghostOff: return act({ action: 'ghostOff' }, buzz(P.BUZZ.stopped, 'Ghost Mode is off'));
  }
  lastStatus = '';
  poll();
}

// MARK: Events

Pebble.addEventListener('ready', function () {
  poll();
  setInterval(poll, POLL_MS);
});

Pebble.addEventListener('appmessage', function (event) { onCommand(event.payload); });
Pebble.addEventListener('audiostream', function (event) { recorder.audio(event.data); });
Pebble.addEventListener('audiostreamstop', function () {
  silentSince = Date.now();
  finishRecording();
});

Pebble.addEventListener('showConfiguration', function () { Pebble.openURL(link.page(mac.isPaired())); });

// From the settings page, or straight from Yap on this iPhone while alo is open.
Pebble.addEventListener('webviewclosed', function (event) {
  if (!event || !event.response || event.response === 'CANCELLED') return;
  mac.pair(event.response, function (why) {
    if (why) return toast(why);
    toWatch({ Toast: 'Paired', Buzz: P.BUZZ.started });
    lastStatus = '';
    poll();
  });
});
