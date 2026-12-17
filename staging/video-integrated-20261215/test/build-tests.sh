#!/bin/sh
# build-tests.sh: offline test tools into build/ (no GPU, no VideoToolbox session, no install).
#   gatetest       unit test of the venc + media-attach gates (mocked file system / dlopen), see test/gatetest.c
#   loadtest       dlopen of the real lib in a plain process; nothing new may be mapped while no flag exists
#   vtcheck2-default  vtcheck2 with "decode (default)" = no decoder specification instead of Enable...=false
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"; B="$HERE/build"; mkdir -p "$B"
SDK=${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}
CC="xcrun --sdk $SDK clang -isysroot $SDK -arch x86_64 -mmacosx-version-min=15.0 -ffile-prefix-map=$HERE=."
$CC -O1 -Wall -Wno-unused-function -Wno-deprecated-declarations -o "$B/gatetest" "$HERE/test/gatetest.c" \
  -framework CoreFoundation -framework CoreMedia -framework VideoToolbox -framework IOKit
$CC -O2 -Wall -o "$B/vtcheck2-default" "$HERE/test/vtcheck2-default.c" -framework CoreFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox
$CC -O2 -Wall -o "$B/loadtest" "$HERE/test/loadtest.c"
codesign -f -s - "$B/gatetest" "$B/vtcheck2-default" "$B/loadtest" 2>/dev/null
shasum -a 256 "$B/gatetest" "$B/vtcheck2-default" "$B/loadtest"
