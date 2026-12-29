#!/usr/bin/env bash
# Acquire only source files and license text from the tested revision.
set -euo pipefail
cd "$(dirname "$0")"
rev=7372f72b33647887839ac685f8fedf994c233cfd
dest=${OPENLARA:-"$PWD/build/upstream"}
if [[ ! -e "$dest" && -z "${OPENLARA:-}" ]]; then
    mkdir -p build
    tmp=$(mktemp -d "$PWD/build/fetch.XXXXXXXX")
    git init -q "$tmp"
    git -C "$tmp" remote add origin https://github.com/alexkid77/openlara_esp32p4.git
    git -C "$tmp" config remote.origin.promisor true
    git -C "$tmp" config remote.origin.partialclonefilter blob:none
    git -C "$tmp" fetch --filter=blob:none --depth=1 --no-tags origin "$rev"
    git -C "$tmp" restore --source="$rev" --staged --worktree -- LICENSE README.md \
        components/openlara/CMakeLists.txt 'components/openlara/src/*.h' \
        'components/openlara/src/*.c' 'components/openlara/src/*.cpp'
    mv -T "$tmp" "$dest"
fi
cd "$dest"
digest=$(find components/openlara/src -type f \( -name '*.h' -o -name '*.c' -o -name '*.cpp' \) \
    -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum)
if [[ "${digest%% *}" != 004669d542f0397f8f2cc76c6af8960da87f53d8c3489f7a8657086c67f67ae9 ]]; then
    echo "Source mismatch in $dest. Set OPENLARA to a clean checkout of $rev." >&2
    exit 1
fi
echo "PASS OpenLara source $rev"
