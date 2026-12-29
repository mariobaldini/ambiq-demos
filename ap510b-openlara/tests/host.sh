#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CCACHE_DISABLE=1 TMPDIR="$PWD/build"
up=${OPENLARA:-build/upstream}/components/openlara/src
test -f build/board/board_core.h || { echo 'Run bash build.sh board first' >&2; exit 1; }
flags=(-O1 -g1 "-fsanitize=address,undefined" -fno-sanitize-recover=all -Isrc)
g++ -std=c++11 "${flags[@]}" -Wall -Wextra -Werror tests/gestures.cpp -o build/gestures
# Some sandboxed hosts cannot enumerate task threads for leak detection.
export ASAN_OPTIONS=${ASAN_OPTIONS:-detect_leaks=0}
build/gestures
gcc -std=c11 "${flags[@]}" -c "$up/libs/tinf/tinflate.c" -o build/tinf.o
gcc -std=c11 "${flags[@]}" -c tests/m55.c -o build/m55-host.o
g++ -std=gnu++11 "${flags[@]}" -isystem build/board -isystem "$up" -D__SDL12__ -DNO_SOUND \
    -fno-exceptions -fno-rtti -fno-strict-aliasing -fno-threadsafe-statics \
    -ffunction-sections -fdata-sections -Wl,--gc-sections \
    src/engine.cpp build/tinf.o build/m55-host.o -o build/m55-host
build/m55-host
