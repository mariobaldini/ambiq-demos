#!/usr/bin/env bash
# Runs the tests of the kernels on an emulated Cortex-M55 with Helium: the QEMU machine mps3-an547, which Zephyr knows as the board
# mps3/corstone300/an547. There the vector code of src/doodle/kernels.c runs, which the PC does not build.
# run.sh [size] [speed] [demo]: size is the level of a default Zephyr image (-Os), speed is -O2, and demo is what CMakeLists.txt of
# the demo sets: -O2 for the image and -O3 for the engine. Without a name, all three.
# DOODLE_KERNELS=<file> tests that file in place of src/doodle/kernels.c, to show that a wrong one fails.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
kernels=$(realpath "${DOODLE_KERNELS:-"$root/src/doodle/kernels.c"}")
# The west workspace can sit beside a standalone demo or beside ambiq-demos.
az=${AMBIQZEPHYR:-"$root/../ambiqzephyr"}
if [[ -z ${AMBIQZEPHYR:-} && ! -d "$az/.west" ]]; then
    az="$root/../../ambiqzephyr"
fi
if [[ ! -d "$az/.west" || ! -d "$az/zephyr" ]]; then
    echo "Ambiq west workspace missing at $az. Set AMBIQZEPHYR to its root." >&2
    exit 1
fi
az=$(cd "$az" && pwd)
export ZEPHYR_BASE="$az/zephyr"
export ZEPHYR_SDK_INSTALL_DIR=${ZEPHYR_SDK_INSTALL_DIR:-"$az/zephyr-sdk-0.17.4"}
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
export PATH="$az/.venv/bin:$PATH"
export CMAKE_BUILD_PARALLEL_LEVEL=${CMAKE_BUILD_PARALLEL_LEVEL:-5}
out="$root/build/qemu-kernels"
export TMPDIR="$out/tmp" XDG_CACHE_HOME="$out/cache"
export CCACHE_DISABLE=1 PYTHONDONTWRITEBYTECODE=1
mkdir -p "$TMPDIR" "$XDG_CACHE_HOME"
qemu=${QEMU:-"$ZEPHYR_SDK_INSTALL_DIR/sysroots/x86_64-pokysdk-linux/usr/bin/qemu-system-arm"}
if [[ ! -x $qemu ]]; then
    echo "run.sh: no QEMU at $qemu. Run $ZEPHYR_SDK_INSTALL_DIR/setup.sh -h, or set QEMU to a qemu-system-arm." >&2
    exit 1
fi

failed=0
levels=("$@")
if [[ ${#levels[@]} -eq 0 ]]; then
    levels=(size speed demo)
fi
for name in "${levels[@]}"; do
    case "$name" in
        size) extra=(-UDOODLE_KERNELS_LEVEL) ;;
        speed) extra=(-UDOODLE_KERNELS_LEVEL -DCONFIG_SPEED_OPTIMIZATIONS=y) ;;
        demo) extra=(-DDOODLE_KERNELS_LEVEL=-O3 -DCONFIG_SPEED_OPTIMIZATIONS=y) ;;
        *) echo "run.sh: unknown level $name. Use size, speed or demo." >&2; exit 1 ;;
    esac
    if ! (cd "$az" && west build --no-sysbuild -b mps3/corstone300/an547 -d "$out/$name" "$root/tests/qemu" -- \
        -DCMAKE_FIND_USE_PACKAGE_REGISTRY=FALSE -DUSER_CACHE_DIR="$XDG_CACHE_HOME" \
        -DDOODLE_KERNELS="$kernels" "${extra[@]}") > "$out/$name.build.log" 2>&1; then
        tail -n 30 "$out/$name.build.log" >&2
        echo "run.sh: the $name build failed. The whole output is in $out/$name.build.log." >&2
        exit 1
    fi
    elf="$out/$name/zephyr/zephyr.elf"
    # The assembler's vmladava.s8 is vmlava.s8 for this disassembler.
    "$ZEPHYR_SDK_INSTALL_DIR/arm-zephyr-eabi/bin/arm-zephyr-eabi-objdump" -d -m armv8.1-m.main "$elf" > "$out/$name.dis"
    sums=$(grep -c 'vmlava\.s8' "$out/$name.dis" || true)
    # Sums in a row mean that the compiler moved the loads of a round together, which the Cortex-M55 runs slower.
    rows=$(awk '/vmlava\.s8/ { if (last) rows++; last = 1; next } { last = 0 } END { print rows + 0 }' "$out/$name.dis")
    echo "$name: $kernels, $sums Helium sum instructions in the image, $rows of them directly after another"
    code=0
    timeout 300 "$qemu" -machine mps3-an547 -cpu cortex-m55 -display none -monitor none -serial stdio \
        -semihosting-config enable=on,target=native -kernel "$elf" < /dev/null > "$out/$name.run.log" 2>&1 || code=$?
    cat "$out/$name.run.log"
    if [[ $code -ne 0 || $sums -eq 0 ]] || ! grep -q '^kernels: all [0-9]* tests passed' "$out/$name.run.log"; then
        echo "$name: FAILED (the emulator ended with $code; 124 is the time limit of 300 s)"
        failed=1
    fi
    if [[ $rows -ne 0 ]]; then
        echo "$name: FAILED ($kernels: a sum follows a sum. Keep each load in front of its sum, see AT_SPEED in src/doodle/kernels.c)"
        failed=1
    fi
done
exit $failed
