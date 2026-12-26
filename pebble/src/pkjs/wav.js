// 16 kHz mono 16-bit samples as a WAV with the plain 44-byte header, the only one Yap reads.

var SAMPLE_RATE = 16000;
var HEADER_BYTES = 44;

function wav(pieces) {
  var length = pieces.reduce(function (sum, piece) { return sum + piece.byteLength; }, 0);
  var bytes = new Uint8Array(HEADER_BYTES + length);
  var view = new DataView(bytes.buffer);
  function ascii(at, text) {
    for (var i = 0; i < text.length; i++) bytes[at + i] = text.charCodeAt(i);
  }
  ascii(0, 'RIFF');
  view.setUint32(4, 36 + length, true);
  ascii(8, 'WAVEfmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, SAMPLE_RATE, true);
  view.setUint32(28, SAMPLE_RATE * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  ascii(36, 'data');
  view.setUint32(40, length, true);
  var at = HEADER_BYTES;
  pieces.forEach(function (piece) {
    bytes.set(new Uint8Array(piece), at);
    at += piece.byteLength;
  });
  return bytes.buffer;
}

module.exports = { wav: wav, BYTES_PER_SECOND: SAMPLE_RATE * 2 };
