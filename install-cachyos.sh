#!/bin/bash
# Install Ferestre from this checkout on CachyOS, in one step.
#
#   ./install-cachyos.sh [--prefix DIR] [--no-deps] [--no-client] [--yes]
#
# 1. installs with pacman what the build and the games need: the launcher's
#    GTK 4 and libadwaita, the Xbox client's GTK 3, WebKitGTK 4.1, OpenSSL,
#    D-Bus and protobuf, Rust, and at run time the 32-bit loader for Wine,
#    sdl2-compat for PlayStation pads and ffmpeg4.4 for cutscenes
#    (docs/DEPENDENCIES.md);
# 2. fetches third_party/xodus-cli if it was never checked out;
# 3. builds and installs with ./build-install.sh, into ~/.local by default,
#    with a menu entry that does not depend on PATH.
#
# --no-deps skips step 1. --prefix and --no-client go to ./build-install.sh.
# --yes answers pacman's questions. Package installs go through sudo.
#
# The patched Proton runtime is separate: `ferestre install-runtime`.
# On other distributions, use ./setup-dev.sh and ./build-install.sh.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
DEPS=1
YES=0
INSTALL_ARGS=()

usage() { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case $1 in
        --prefix) [ $# -ge 2 ] || { echo "!! --prefix needs a directory" >&2; exit 2; }
                  INSTALL_ARGS+=(--prefix "$2"); shift ;;
        --no-client) INSTALL_ARGS+=(--no-client) ;;
        --no-deps) DEPS=0 ;;
        -y|--yes) YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "!! unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

say() { printf '\033[1m:: %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }

# --- distribution -------------------------------------------------------------
[ -r /etc/os-release ] || { warn "/etc/os-release is missing; cannot tell the distribution"; exit 1; }
# shellcheck disable=SC1091
ID=$(. /etc/os-release && echo "${ID:-}")
if [ "$ID" != cachyos ]; then
    warn "this script is for CachyOS (this is '${ID:-unknown}')."
    warn "use ./setup-dev.sh, then ./build-install.sh"
    exit 1
fi
[ "$(uname -m)" = x86_64 ] || { warn "Ferestre needs x86_64"; exit 1; }

SUDO=
[ "$(id -u)" -eq 0 ] || SUDO=sudo
[ "$YES" -eq 1 ] && Y=(--noconfirm) || Y=()

# --- packages -----------------------------------------------------------------
if [ "$DEPS" -eq 1 ]; then
    PKGS=(git base-devel cmake perl pkgconf
          gtk4 libadwaita
          gtk3 webkit2gtk-4.1 openssl dbus protobuf
          python sdl2-compat ffmpeg4.4 vulkan-tools)
    # CachyOS's own rust package is current; keep rustup if that is what the
    # user has, since the two conflict.
    if ! command -v cargo >/dev/null && ! pacman -Qq rustup >/dev/null 2>&1; then
        PKGS+=(rust)
    fi
    if grep -q '^\[multilib\]' /etc/pacman.conf; then
        PKGS+=(lib32-glibc lib32-gcc-libs)
    else
        warn "[multilib] is not enabled in /etc/pacman.conf; Wine's 32-bit helpers will not start."
        warn "enable it, then: sudo pacman -Syu lib32-glibc lib32-gcc-libs"
    fi
    say "installing packages with pacman"
    $SUDO pacman -S --needed "${Y[@]}" "${PKGS[@]}"
fi

# --- Rust ---------------------------------------------------------------------
[ -d "$HOME/.cargo/bin" ] && PATH=$HOME/.cargo/bin:$PATH
MSRV=$(sed -n 's/^rust-version *= *"\([^"]*\)".*/\1/p' "$REPO_DIR/Cargo.toml" | head -1)
MSRV=${MSRV:-1.88}
command -v cargo >/dev/null || { warn "cargo is not installed (run without --no-deps, or: sudo pacman -S rust)"; exit 1; }
HAVE=$(cargo --version | awk '{print $2}')
if [ "$(printf '%s\n%s\n' "$MSRV" "$HAVE" | sort -V | head -1)" != "$MSRV" ]; then
    warn "cargo $HAVE is older than $MSRV: sudo pacman -Syu rust (or rustup update stable)"
    exit 1
fi
say "Rust: $(cargo --version)"

# --- client sources -----------------------------------------------------------
if [[ " ${INSTALL_ARGS[*]-} " != *" --no-client "* ]] && [ ! -e "$REPO_DIR/third_party/xodus-cli/.git" ]; then
    say "fetching third_party/xodus-cli"
    git -C "$REPO_DIR" submodule update --init third_party/xodus-cli
fi

# --- build and install --------------------------------------------------------
# build-release.sh builds AWS-LC from source (AWS_LC_SYS_USE_SYSTEM=0), so
# CachyOS's libcrypto-awslc package does not break the client's link.
"$REPO_DIR/build-install.sh" "${INSTALL_ARGS[@]}"

# --- PATH in fish ---------------------------------------------------------------
# CachyOS's default shell. The menu entry no longer needs it; the terminal does.
BIN=$HOME/.local/bin
for ((i = 0; i < ${#INSTALL_ARGS[@]}; i++)); do
    [ "${INSTALL_ARGS[i]}" = --prefix ] && BIN=${INSTALL_ARGS[i+1]%/}/bin
done
# shellcheck disable=SC2016 # $argv and $PATH are fish's, not ours
if command -v fish >/dev/null && ! fish -c 'contains -- $argv[1] $PATH' "$BIN" 2>/dev/null; then
    echo "   To run ferestre from fish:  fish_add_path $BIN"
fi
echo "   Patched Proton runtime: ferestre install-runtime"
