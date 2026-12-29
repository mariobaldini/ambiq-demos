#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p ambiq

# The container and a standalone copy have no access to a parent Git checkout.
# Publish each dependency only after the pinned commit has been checked out.
fetch_vendor() (
    dest=ambiq/$1
    url=https://github.com/$2.git
    rev=$3
    if test -e "$dest/.git"; then
        if test "$(git -C "$dest" rev-parse HEAD)" = "$rev"; then
            exit 0
        fi
        echo "$dest is not at $rev. Move it aside and retry the build." >&2
        exit 1
    fi
    if test -e "$dest" && test -n "$(ls -A "$dest")"; then
        echo "$dest is occupied. Move it aside and retry the build." >&2
        exit 1
    fi
    tmp=$(mktemp -d "ambiq/.$1.XXXXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    git init -q "$tmp"
    git -C "$tmp" remote add origin "$url"
    git -C "$tmp" fetch --depth 1 --no-tags origin "$rev"
    git -C "$tmp" checkout --quiet --detach "$rev"
    mv -T "$tmp" "$dest"
    trap - EXIT
)

fetch_vendor hal_ambiq zephyrproject-rtos/hal_ambiq 61b293a49db34030c545f99101f7ebf6a3050314
fetch_vendor ambiqhal_ambiq AmbiqMicro/ambiqhal_ambiq d3278ec49a534728384537557dd44b205ec72129
fetch_vendor cmsis zephyrproject-rtos/cmsis 512cc7e895e8491696b61f7ba8066b4a182569b8
