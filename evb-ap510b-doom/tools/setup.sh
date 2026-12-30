#!/usr/bin/env bash
# Keep the compiler, board libraries and optional J-Link tools local to this demo.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -sm) != 'Linux x86_64' ]]; then
    echo 'The pinned Arm compiler requires x86-64 Linux.' >&2
    exit 1
fi

# shellcheck source=/dev/null
. /etc/os-release
case "$ID" in
    ubuntu|debian) family=apt ;;
    fedora) family=dnf ;;
    *) echo "Automatic installation supports Ubuntu and Fedora. On $ID install the tools listed in README.md." >&2; exit 1 ;;
esac

as_root() {
    if (( EUID == 0 )); then "$@"; else sudo "$@"; fi
}

packages=()
need() {
    command -v "$1" >/dev/null && return 0
    if [[ $family == apt ]]; then packages+=("$2"); else packages+=("${3:-$2}"); fi
}

need make make
need git git
need curl curl
need sha256sum coreutils
need python3 python3
need tar tar
need xz xz-utils xz
need awk gawk
need cmp diffutils
need flock util-linux util-linux-core
need udevadm udev systemd-udev
if [[ ! -s /etc/ssl/certs/ca-certificates.crt && ! -s /etc/pki/tls/certs/ca-bundle.crt ]]; then
    packages+=(ca-certificates)
fi
if ! command -v JLinkExe >/dev/null && [[ ! -x tools/jlink/JLinkExe ]]; then
    need dpkg-deb dpkg
fi

if (( ${#packages[@]} )); then
    echo "Installing missing packages on $ID: ${packages[*]}"
    if [[ $family == apt ]]; then
        as_root apt-get update
        as_root apt-get install -y --no-install-recommends "${packages[@]}"
    else
        as_root dnf install -y "${packages[@]}"
    fi
fi

if ! command -v JLinkExe >/dev/null && [[ ! -x tools/jlink/JLinkExe ]]; then
    version=V994
    digest=260a1816af070f24b119c1898197dd4e8f6ddda11a584624a7d554196ea26479
    if [[ ${ACCEPT_SEGGER_LICENSE:-} != yes ]]; then
        echo "J-Link $version is needed for flashing. Review SEGGER's license at https://www.segger.com/downloads/jlink/."
        if ! read -r -p 'Accept the license and install J-Link under tools/jlink? [y/N] ' reply ||
           [[ ! $reply =~ ^([yY]|[yY][eE][sS])$ ]]; then
            echo 'Install J-Link separately or run make build for a firmware-only build.' >&2
            exit 1
        fi
    fi
    tmp=$(mktemp -d tools/.jlink.XXXXXXXX)
    trap 'rm -rf "$tmp"' EXIT
    curl -fSL --retry 3 --connect-timeout 30 --proto '=https' \
        -d accept_license_agreement=accepted -d submit="Download software" \
        -o "$tmp/jlink.deb" "https://www.segger.com/downloads/jlink/JLink_Linux_${version}_x86_64.deb"
    echo "$digest  $tmp/jlink.deb" | sha256sum -c -
    dpkg-deb -x "$tmp/jlink.deb" "$tmp/unpacked"
    folder="$tmp/unpacked/opt/SEGGER/JLink_$version"
    [[ -x "$folder/JLinkExe" && -x "$folder/JLinkSWOViewerCLExe" ]] || {
        echo 'Unexpected J-Link package layout. Install the official package and retry.' >&2
        exit 1
    }
    mv -T "$folder" tools/jlink
fi

# Limit USB access to a local desktop user and the onboard SEGGER probe.
if ! grep -qs '1366' /etc/udev/rules.d/*[jJ][lL]ink*.rules /usr/lib/udev/rules.d/*[jJ][lL]ink*.rules; then
    rule=/etc/udev/rules.d/70-ambiq-jlink.rules
    if [[ -e $rule ]]; then
        echo "$rule already exists. Check its J-Link permissions and retry." >&2
        exit 1
    fi
    printf '%s\n' 'SUBSYSTEM=="usb", ATTR{idVendor}=="1366", ATTR{idProduct}=="1024", TAG+="uaccess"' |
        as_root install -m 0644 /dev/stdin "$rule"
    as_root udevadm control --reload-rules
    echo 'Reconnect the EVB so its new USB access rule takes effect.'
fi
echo "Host tools ready on $PRETTY_NAME"
