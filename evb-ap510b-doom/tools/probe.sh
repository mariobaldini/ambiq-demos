#!/usr/bin/env bash
# Check the part before the first write. GPIO63 is a radio line on the B board.
set -euo pipefail

script=$1
serial=${2:-}
read -r directive device < "$script"
case "$directive $device" in
    'device AP510NFA-CBR') expected=103312a0 ;;
    'device AP510BFA-CBR') expected=10331220 ;;
    *) echo "Unknown J-Link target in $script" >&2; exit 1 ;;
esac
if ! command -v JLinkExe >/dev/null; then
    echo 'JLinkExe is missing. Run make setup.' >&2
    exit 1
fi
if [[ -z $serial ]]; then
    for probe in /sys/bus/usb/devices/*; do
        [[ -r $probe/idVendor && -r $probe/product && -r $probe/serial ]] || continue
        [[ $(<"$probe/idVendor") == 1366 && $(<"$probe/product") == *J-Link* ]] || continue
        if [[ -n $serial ]]; then
            echo 'Multiple J-Links connected. Select one with JLINK_SN=<serial>.' >&2
            exit 1
        fi
        serial=$(<"$probe/serial")
    done
fi
if [[ ! $serial =~ ^[0-9]{1,12}$ || $serial =~ ^0+$ ]]; then
    echo 'No valid J-Link serial. Connect the debug USB port or set JLINK_SN=<serial>.' >&2
    exit 1
fi

state=${XDG_STATE_HOME:-"$HOME/.local/state"}
locks="$state/ambiq-demos/probes/jlink"
# Share the existing bench lock when the host has a haltk probe registry.
if [[ -d $state/haltk/probes/jlink ]]; then locks="$state/haltk/probes/jlink"; fi
mkdir -p "$locks"
exec 9>>"$locks/$((10#$serial)).lock"
flock -n 9 || { echo "J-Link $serial is busy." >&2; exit 1; }

tmp=$(mktemp -d "build/probe.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
cmd=(JLinkExe -NoGui 1 -ExitOnError 1 -Device "$device" -If SWD -Speed 4000 -USB "$serial" -AutoConnect 0)
printf 'connect\nexec SetRestartOnClose = 0\nSaveBin %s/part.bin 0x40020000 4\nexit\n' "$tmp" > "$tmp/part.jlink"
if ! "${cmd[@]}" -CommandFile "$tmp/part.jlink" > "$tmp/probe.log" 2>&1 || [[ ! -s $tmp/part.bin ]]; then
    cat "$tmp/probe.log" >&2
    echo "Could not identify J-Link $serial. Check the cable and USB permissions." >&2
    exit 1
fi
part=$(od -An -tx4 "$tmp/part.bin" | tr -d '[:space:]')
if [[ $part != "$expected" ]]; then
    echo "Wrong EVB on J-Link $serial. $device expects CHIPPN $expected, got $part. No flash write attempted." >&2
    exit 1
fi
echo "Verified $device on J-Link $serial"
"${cmd[@]}" -CommandFile "$script"
