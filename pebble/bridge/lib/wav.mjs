export const SAMPLE_RATE = 16_000
export const BYTES_PER_SECOND = SAMPLE_RATE * 2
export const HEADER_BYTES = 44

/** The 44 bytes ahead of 16 kHz mono 16-bit samples. Yap reads this layout and no other. */
export function wavHeader(pcmBytes) {
  const header = Buffer.alloc(HEADER_BYTES)
  header.write('RIFF', 0, 'latin1')
  header.writeUInt32LE(36 + pcmBytes, 4)
  header.write('WAVEfmt ', 8, 'latin1')
  header.writeUInt32LE(16, 16)
  header.writeUInt16LE(1, 20)
  header.writeUInt16LE(1, 22)
  header.writeUInt32LE(SAMPLE_RATE, 24)
  header.writeUInt32LE(BYTES_PER_SECOND, 28)
  header.writeUInt16LE(2, 32)
  header.writeUInt16LE(16, 34)
  header.write('data', 36, 'latin1')
  header.writeUInt32LE(pcmBytes, 40)
  return header
}

/** The samples of a WAV the watch's phone side framed, or null when it is anything else. */
export function pcmOf(wav) {
  if (wav.length < HEADER_BYTES + 2) return null
  const pcm = wav.subarray(HEADER_BYTES)
  if (pcm.length % 2 !== 0) return null
  return wavHeader(pcm.length).equals(wav.subarray(0, HEADER_BYTES)) ? pcm : null
}

export function peak(pcm) {
  let highest = 0
  for (let i = 0; i + 1 < pcm.length; i += 2) highest = Math.max(highest, Math.abs(pcm.readInt16LE(i)))
  return highest
}
