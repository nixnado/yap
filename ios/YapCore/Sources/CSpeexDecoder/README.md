# CSpeexDecoder

What a Pebble with `alo os` records is Speex, wideband: 16 kHz, mono, 320 samples (20 ms) a frame, about 10 kbit/s.
This turns it into sound, and can do nothing else: there is no encoder in it.

`libspeex/`, `speex/` and `COPYING` are from [Speex](https://github.com/xiph/speex) 1.2.1, commit
`05895229896dc942d453446eba6f9f5ddcf95422`, the one `alo os` encodes with. They are under the 3-clause BSD license in
`COPYING`. `scripts/vendor-speex-decoder.sh` made them: it takes the files the decoder needs and, with `unifdef`, leaves
out the encoder, the fixed-point code and the assembly. No line was changed. Do not edit them: run the script again.

`include/CSpeexDecoder.h` and `CSpeexDecoder.c` are ours, and all that Swift sees.

There are two copies, `ios/YapCore/Sources/CSpeexDecoder` and `native/Sources/CSpeexDecoder`, and a test compares them.
Only the Yap app links it, through `YapWatch`. No extension does.
