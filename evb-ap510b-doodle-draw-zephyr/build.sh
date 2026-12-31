#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
# app: the demo. panel: colour bars and touch through Zephyr's drivers of the display module, without LVGL.
# After app: check guesses the stored drawings and paints every picture at each start, ink prints each drawing on the console,
# script draws the files of data/fingers before a person may draw, screen prints the pixels of the panel after each of them.
app=${1:-app}
name=$app
settings=()
for option in "${@:2}"; do
    case "$app $option" in
        "app check") settings+=(-DCONFIG_DOODLE_SELF_CHECK=y) ;;
        "app ink") settings+=(-DCONFIG_DOODLE_PRINT_INK=y) ;;
        "app script") settings+=(-DCONFIG_DOODLE_SCRIPT=y) ;;
        "app screen") settings+=(-DCONFIG_DOODLE_SCRIPT=y -DCONFIG_DOODLE_SCREEN=y) ;;
        *) echo "build.sh: unknown option $option for $app. Use: build.sh app [check] [ink] [script] [screen]" >&2; exit 1 ;;
    esac
    name=$name-$option
done
case "$app" in
    panel | app) ;;
    *) echo "build.sh: unknown image $app. Use app or panel." >&2; exit 1 ;;
esac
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
export TMPDIR="$root/build/tmp" XDG_CACHE_HOME="$root/build/cache"
export CCACHE_DISABLE=1 PYTHONDONTWRITEBYTECODE=1
mkdir -p "$TMPDIR" "$XDG_CACHE_HOME"

rm -f "$root/build/$name/zephyr/checked.sha256"
cd "$az"
west build --no-sysbuild -b apollo510b_evb -d "$root/build/$name" "$root" -- \
    -DCMAKE_FIND_USE_PACKAGE_REGISTRY=FALSE -DUSER_CACHE_DIR="$XDG_CACHE_HOME" \
    -DSHIELD=ap510_disp "-DDTC_OVERLAY_FILE=$root/ap510b.overlay;$root/panel.overlay" -DDOODLE_APP="$app" "${settings[@]}"

# A default Zephyr image for this board starts the radio over SPI and may update the radio's firmware.
config="$root/build/$name/zephyr/.config"
elf="$root/build/$name/zephyr/zephyr.elf"
for option in BT SOC_APOLLO510B_EM9305_EXTREF_INIT SPI SDHC MSPI WATCHDOG; do
    if grep -q "^CONFIG_$option=y" "$config"; then
        echo "build.sh: CONFIG_$option is on. Turn it off in prj.conf before this image goes to a board." >&2
        exit 1
    fi
done
if "$ZEPHYR_SDK_INSTALL_DIR/arm-zephyr-eabi/bin/arm-zephyr-eabi-nm" "$elf" | grep -qi em9305; then
    echo "build.sh: the image links radio code (em9305). Do not write it to a board." >&2
    exit 1
fi
# flash.sh writes only an image with this mark of the passed checks.
(cd "$root/build/$name/zephyr" && sha256sum zephyr.bin > checked.sha256)
sha256sum "$root/build/$name/zephyr/zephyr.bin"
