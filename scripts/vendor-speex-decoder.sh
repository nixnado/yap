#!/bin/bash
# Makes CSpeexDecoder, the part of Speex that turns a watch's audio into sound, from a checkout of
# https://github.com/xiph/speex: the files the decoder needs, without the encoder, the fixed-point
# code and the assembly for other processors. No line is changed. What is ours in CSpeexDecoder
# (include/CSpeexDecoder.h, CSpeexDecoder.c, README.md) is left alone.
#
#   scripts/vendor-speex-decoder.sh ~/src/speex
#
# Writes the iOS and the Mac copy, which have to be the same (WatchDeskTests).
set -euo pipefail

upstream=${1:?"usage: $0 <checkout of xiph/speex>"}
commit=05895229896dc942d453446eba6f9f5ddcf95422
root=$(cd "$(dirname "$0")/.." && pwd)

if [ "$(git -C "$upstream" rev-parse HEAD)" != "$commit" ] || [ -n "$(git -C "$upstream" status --porcelain)" ]; then
  echo "$upstream is not a clean checkout of $commit" >&2
  exit 1
fi

sources="bits cb_search exc_10_16_table exc_10_32_table exc_20_32_table exc_5_256_table exc_5_64_table exc_8_128_table
  filters gain_table gain_table_lbr hexc_10_32_table hexc_table high_lsp_tables lsp lsp_tables_nb ltp modes modes_wb
  nb_celp quant_lsp sb_celp speex speex_callbacks"
headers="arch cb_search filters lpc lsp ltp math_approx modes nb_celp os_support quant_lsp sb_celp stack_alloc vbr vq"
public="speex speex_bits speex_callbacks speex_types"

# These also have to be in the package manifests, as far as the code still asks for them.
on="DISABLE_ENCODER DISABLE_VBR FLOATING_POINT VAR_ARRAYS DISABLE_WARNINGS DISABLE_NOTIFICATIONS RELEASE __APPLE__ __MACH__"
off="FIXED_POINT FIXED_DEBUG FIXED_POINT_DEBUG DISABLE_DECODER DISABLE_WIDEBAND DISABLE_FLOAT_API VORBIS_PSYCHO ENABLE_VALGRIND
  _USE_SSE ARM4_ASM ARM5E_ASM BFIN_ASM USE_ALLOCA HAVE_CONFIG_H OS_SUPPORT_CUSTOM CONFIG_TI_C54X CONFIG_TI_C55X CONFIG_TI_C6X
  WIN32 _WIN32 __MACOS__"
flags=()
for name in $on; do flags+=("-D$name"); done
for name in $off; do flags+=("-U$name"); done

# unifdef answers 1 when it took something away. The empty lines that this leaves at the end go too.
strip_file() {
  unifdef "${flags[@]}" "$1" >"$2" || [ $? -eq 1 ]
  perl -0pi -e 's/\n+\z/\n/' "$2"
}

for target in ios/YapCore/Sources/CSpeexDecoder native/Sources/CSpeexDecoder; do
  to="$root/$target"
  rm -rf "$to/libspeex" "$to/speex"
  mkdir -p "$to/libspeex" "$to/speex"
  for name in $sources; do strip_file "$upstream/libspeex/$name.c" "$to/libspeex/$name.c"; done
  for name in $headers; do strip_file "$upstream/libspeex/$name.h" "$to/libspeex/$name.h"; done
  for name in $public; do strip_file "$upstream/include/speex/$name.h" "$to/speex/$name.h"; done
  cp "$upstream/COPYING" "$to/COPYING"
done
