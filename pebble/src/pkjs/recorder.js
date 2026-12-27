// What the watch hears, on its way to the Mac: a second at a time, in order, the next once the last
// was taken. Nothing is kept on the phone beyond what the Mac has yet to take.

var wav = require('./wav');

/** How far the Mac may fall behind, or be out of reach, before the recording is ended. */
var MAX_WAITING = 30 * wav.BYTES_PER_SECOND;
var RETRY_MS = 1500;
var AUDIO = '/v1/wearable/audio/';
/** The end of a voice note is answered once it is transcribed. */
var FINISH_MS = 60000;

/**
 * post(target, body, done, timeout): done(status, reply), with status 0 when the Mac was not reached.
 * on.heard(): the Mac took some audio. on.ended(reason): the recording is over, and not because
 * finish() was called.
 */
function Recorder(post, on) {
  this.post = post;
  this.on = on;
  this.reset();
}

Recorder.prototype.reset = function () {
  this.id = null;
  this.pieces = [];
  this.bytes = 0;
  this.sequence = 0;
  this.sending = null;
  this.finishing = null;
  // Answers to an earlier recording are told by it.
  this.run = (this.run || 0) + 1;
};

Recorder.prototype.start = function (kind, done) {
  var self = this;
  this.reset();
  var run = this.run;
  this.post(AUDIO + 'start?kind=' + kind, null, function (status, reply) {
    if (run !== self.run) {
      // Given up before the Mac answered.
      if (status === 200) self.post(AUDIO + 'cancel?id=' + reply.id, null, function () {});
      return;
    }
    if (status === 200) self.id = reply.id;
    done(status === 200 ? null : reason(status, reply));
  });
};

Recorder.prototype.audio = function (data) {
  if (this.id === null) return;
  this.pieces.push(data);
  this.bytes += data.byteLength;
  if (this.bytes > MAX_WAITING) return this.end('unreachable');
  if (this.bytes >= wav.BYTES_PER_SECOND) this.pump();
};

/** Sends what is left, then ends it. done(reason, reply). */
Recorder.prototype.finish = function (done) {
  if (this.id === null) return done('gone');
  this.finishing = done;
  this.pump();
};

/** Drops what has not been sent, for Strike That. Returns how many seconds that was. */
Recorder.prototype.strike = function () {
  var seconds = this.bytes / wav.BYTES_PER_SECOND;
  this.pieces = [];
  this.bytes = 0;
  return seconds;
};

Recorder.prototype.cancel = function () {
  var id = this.id;
  this.reset();
  if (id !== null) this.post(AUDIO + 'cancel?id=' + id, null, function () {});
};

Recorder.prototype.end = function (why) {
  var finishing = this.finishing;
  this.reset();
  if (finishing) finishing(why);
  else this.on.ended(why);
};

Recorder.prototype.pump = function () {
  if (this.id === null || this.sending) return;
  if (this.pieces.length === 0) {
    if (this.finishing) this.complete();
    return;
  }
  this.sending = wav.wav(this.pieces);
  this.pieces = [];
  this.bytes = 0;
  this.send(0);
};

Recorder.prototype.send = function (tries) {
  var self = this;
  var run = this.run;
  this.post(AUDIO + 'chunk?id=' + this.id + '&seq=' + this.sequence, this.sending, function (status, reply) {
    if (run !== self.run) return;
    if (status === 200) {
      self.sending = null;
      self.sequence += 1;
      self.on.heard();
      if (self.finishing || self.bytes >= wav.BYTES_PER_SECOND) self.pump();
      return;
    }
    // Out of reach, it is tried again, for as long as there is room for what is heard meanwhile.
    if (status !== 0 || tries >= 15) return self.end(reason(status, reply));
    setTimeout(function () {
      if (run === self.run) self.send(tries + 1);
    }, RETRY_MS);
  });
};

Recorder.prototype.complete = function () {
  var self = this;
  var run = this.run;
  this.post(AUDIO + 'finish?id=' + this.id, null, function (status, reply) {
    if (run !== self.run) return;
    var finishing = self.finishing;
    self.reset();
    finishing(status === 200 ? null : reason(status, reply), reply);
  }, FINISH_MS);
};

function reason(status, reply) {
  if (status === 0) return 'unreachable';
  if (status === 401) return 'unpaired';
  if (status === 423) return 'locked';
  return (reply && reply.error) || 'failed';
}

module.exports = { Recorder: Recorder, reason: reason };
