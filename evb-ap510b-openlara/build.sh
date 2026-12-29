#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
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
# Core::version embeds __DATE__. Pin it to the upstream revision for comparisons.
export SOURCE_DATE_EPOCH=1790246480
mkdir -p "$TMPDIR" "$XDG_CACHE_HOME"
source_dir=${OPENLARA:-"$root/build/upstream"}
source_dir=$(cd "$source_dir" && pwd)
case "${1:-board}" in
    board|speed)
        target=apollo510b_evb
        extra=(-DSHIELD=ap510_disp -DEXTRA_CONF_FILE="$root/ap510b.conf" -DDTC_OVERLAY_FILE="$root/ap510b.overlay")
        if [[ ${1:-board} == speed ]]; then extra+=(-DFAST_ENGINE=ON); fi
        ;;
    m55)
        target=mps3/corstone300/an547
        extra=(-DDTC_OVERLAY_FILE="$root/tests/m55.overlay")
        ;;
    *) echo "Usage: bash build.sh [board|speed|m55]" >&2; exit 2 ;;
esac
cd "$az"
west build --no-sysbuild -b "$target" -d "$root/build/${1:-board}" "$root" -- \
    -DCMAKE_FIND_USE_PACKAGE_REGISTRY=FALSE -DUSER_CACHE_DIR="$XDG_CACHE_HOME" \
    -DOPENLARA="$source_dir" "${extra[@]}"
