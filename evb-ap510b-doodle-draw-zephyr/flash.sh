#!/usr/bin/env bash
# Writes an image of this folder to the Apollo510B EVB with J-Link Commander and starts it.
# usage: flash.sh [image], by default build/app/zephyr/zephyr.bin
# JLINK names the J-Link Commander program. JLINK_SERIAL names the probe when the PC has several.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
image=${1:-"$root/build/app/zephyr/zephyr.bin"}
if [[ ! -f "$image" ]]; then
    echo "flash.sh: $image is missing. Run: bash build.sh app" >&2
    exit 1
fi
image=$(realpath "$image")
# A Zephyr image that starts the radio may rewrite the radio's firmware, so only an image that passed the checks of build.sh goes on.
if ! (cd "$(dirname "$image")" && sha256sum --check --status checked.sha256 2> /dev/null); then
    echo "flash.sh: $image did not pass the checks of build.sh. Build it again: bash build.sh" >&2
    exit 1
fi
jlink=${JLINK:-JLinkExe}
if ! command -v "$jlink" > /dev/null; then
    echo "flash.sh: $jlink not found. Install the J-Link software of SEGGER, or set JLINK to its JLinkExe." >&2
    exit 1
fi
work="$root/build/flash"
mkdir -p "$work"
probe=()
if [[ -n ${JLINK_SERIAL:-} ]]; then
    probe=(-USB "$JLINK_SERIAL")
fi

# 0x40024000: the watchdog counts while the processor is halted, so a program that started it would reset the board in the middle.
# 0xe000edfc: after a reset that timed out, the debug unit still stops each reset at its first instruction. This value ends that.
cat > "$work/write.jlink" << COMMANDS
connect
exec SetRestartOnClose = 0
halt
w4 0x40024000 0x0
w4 0xe000edfc 0x1000000
loadbin "$image" 0x00410000
halt
w4 0x40024000 0x0
verifybin "$image" 0x00410000
exit
COMMANDS
cat > "$work/reset.jlink" << COMMANDS
connect
exec SetRestartOnClose = 0
halt
w4 0xe000edfc 0x1000000
r
halt
exit
COMMANDS
# The halt is released by its register and not with the command g: after g, J-Link turns the trace unit off when it leaves.
cat > "$work/go.jlink" << COMMANDS
connect
exec SetRestartOnClose = 0
halt
w4 0xe000edf0 0xa05f0000
exit
COMMANDS

run() {
    "$jlink" -NoGui 1 -ExitOnError 1 -Device AP510BFA-CBR -If SWD -Speed 1000 "${probe[@]}" -AutoConnect 0 \
        -CommandFile "$work/$1.jlink" > "$work/$1.log" 2>&1
}

# The reset of J-Link times out now and then when the PC is busy, and the write after it fails. A second try passes.
step() {
    if run "$1"; then
        return
    fi
    if ! grep -qi "timed out\|timeout" "$work/$1.log"; then
        tail -n 8 "$work/$1.log" >&2
        echo "flash.sh: $1 failed. The whole output is in $work/$1.log" >&2
        exit 1
    fi
    echo "flash.sh: $1 timed out, second try"
    sleep 2
    if ! run "$1"; then
        tail -n 8 "$work/$1.log" >&2
        echo "flash.sh: $1 failed twice. Close other programs that load the PC, or power the board off and on, and run again." >&2
        exit 1
    fi
}

step write
if ! grep -q "Verify successful" "$work/write.log"; then
    tail -n 8 "$work/write.log" >&2
    echo "flash.sh: the board does not hold $image. The whole output is in $work/write.log" >&2
    exit 1
fi
step reset
step go
echo "flash.sh: $image is on the board and runs"
