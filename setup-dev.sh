#!/bin/bash
# Install what a development checkout needs to build, test and run Ferestre.
#
#   ./setup-dev.sh [--no-rust] [--no-runtime-libs] [--yes]
#
# - system packages for the launcher (GTK 4, libadwaita) and for the Xbox
#   client in third_party/xodus-cli (GTK 3, WebKitGTK 4.1, OpenSSL, D-Bus,
#   protobuf, cmake);
# - the tools the test suites use (python3 + PyYAML, shellcheck, minisign,
#   and Xvfb + AT-SPI for the GUI tests);
# - the 32-bit libraries Wine needs at run time (docs/DEPENDENCIES.md);
# - a stable Rust toolchain through rustup, when cargo is missing or older
#   than the rust-version in Cargo.toml;
# - the third_party/xodus-cli submodule, if it was never initialised. An
#   existing checkout is left exactly as it is.
#
# Supports Fedora (dnf), Debian/Ubuntu (apt) and Arch (pacman), and their
# derivatives through ID_LIKE. Package installs go through sudo.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
RUST=1
RUNTIME_LIBS=1
YES=0

usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case $1 in
        --no-rust) RUST=0 ;;
        --no-runtime-libs) RUNTIME_LIBS=0 ;;
        -y|--yes) YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "!! unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

say() { printf '\033[1m:: %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }

SUDO=
[ "$(id -u)" -eq 0 ] || SUDO=sudo

# --- distribution -----------------------------------------------------------
[ -r /etc/os-release ] || { warn "/etc/os-release is missing; cannot tell the distribution"; exit 1; }
# shellcheck disable=SC1091
. /etc/os-release
FAMILY=
for id in ${ID:-} ${ID_LIKE:-}; do
    case $id in
        fedora|rhel|centos) FAMILY=fedora; break ;;
        debian|ubuntu)      FAMILY=debian; break ;;
        arch)               FAMILY=arch;   break ;;
    esac
done
[ -n "$FAMILY" ] || { warn "unsupported distribution: ${PRETTY_NAME:-$ID}. Install the packages from docs/DEPENDENCIES.md by hand."; exit 1; }

if [ -e /run/ostree-booted ]; then
    warn "this is an rpm-ostree image: layer the packages with rpm-ostree, or run this inside a toolbox/distrobox"
    exit 1
fi

say "${PRETTY_NAME:-$ID} ($FAMILY)"

# --- system packages ----------------------------------------------------------
case $FAMILY in
    fedora)
        PKGS=(git gcc gcc-c++ make cmake perl pkgconf-pkg-config
              gtk4-devel libadwaita-devel
              gtk3-devel webkit2gtk4.1-devel openssl-devel dbus-devel protobuf-compiler
              python3 python3-pyyaml shellcheck minisign
              xorg-x11-server-Xvfb dbus-daemon python3-gobject python3-pyatspi at-spi2-core
              curl unzip util-linux vulkan-tools)
        [ "$RUNTIME_LIBS" -eq 1 ] && PKGS+=(glibc.i686 libstdc++.i686 sdl2-compat)
        [ "$YES" -eq 1 ] && Y=(-y) || Y=()
        $SUDO dnf install "${Y[@]}" "${PKGS[@]}"
        ;;
    debian)
        PKGS=(git build-essential cmake perl pkg-config
              libgtk-4-dev libadwaita-1-dev
              libgtk-3-dev libwebkit2gtk-4.1-dev libssl-dev libdbus-1-dev protobuf-compiler
              python3 python3-yaml shellcheck minisign
              xvfb dbus python3-gi python3-pyatspi gir1.2-atspi-2.0 at-spi2-core
              curl unzip util-linux vulkan-tools)
        if [ "$RUNTIME_LIBS" -eq 1 ]; then
            dpkg --print-foreign-architectures | grep -qx i386 || $SUDO dpkg --add-architecture i386
            PKGS+=(libc6:i386 libstdc++6:i386 libsdl2-2.0-0)
        fi
        [ "$YES" -eq 1 ] && Y=(-y) || Y=()
        $SUDO apt-get update
        $SUDO apt-get install "${Y[@]}" "${PKGS[@]}"
        ;;
    arch)
        PKGS=(git base-devel cmake perl pkgconf
              gtk4 libadwaita
              gtk3 webkit2gtk-4.1 openssl dbus protobuf
              python python-yaml shellcheck minisign
              xorg-server-xvfb xorg-xauth dbus python-gobject python-atspi at-spi2-core
              curl unzip util-linux vulkan-tools)
        if [ "$RUNTIME_LIBS" -eq 1 ]; then
            if grep -q '^\[multilib\]' /etc/pacman.conf; then
                PKGS+=(lib32-glibc lib32-gcc-libs sdl2-compat)
            else
                warn "[multilib] is not enabled in /etc/pacman.conf; skipping the 32-bit libraries"
            fi
        fi
        [ "$YES" -eq 1 ] && Y=(--noconfirm) || Y=()
        $SUDO pacman -S --needed "${Y[@]}" "${PKGS[@]}"
        ;;
esac

# --- Rust -------------------------------------------------------------------
# rust-version in Cargo.toml is the floor; CI builds with stable.
MSRV=$(sed -n 's/^rust-version *= *"\([^"]*\)".*/\1/p' "$REPO_DIR/Cargo.toml" | head -1)
MSRV=${MSRV:-1.88}

rust_ok() {
    command -v cargo >/dev/null || return 1
    local have
    have=$(cargo --version | awk '{print $2}')
    [ "$(printf '%s\n%s\n' "$MSRV" "$have" | sort -V | head -1)" = "$MSRV" ]
}

if [ "$RUST" -eq 1 ]; then
    # rustup puts cargo here; make it visible to the checks below.
    [ -d "$HOME/.cargo/bin" ] && PATH=$HOME/.cargo/bin:$PATH
    if rust_ok; then
        say "Rust: $(cargo --version) (>= $MSRV)"
    elif command -v rustup >/dev/null; then
        say "Rust: installing the stable toolchain with rustup"
        rustup toolchain install stable --profile default
        rustup default stable
    else
        say "Rust: installing rustup"
        case $FAMILY in
            fedora) $SUDO dnf install "${Y[@]}" rustup && rustup-init -y --default-toolchain stable ;;
            arch)   $SUDO pacman -S --needed "${Y[@]}" rustup && rustup default stable ;;
            debian) curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable ;;
        esac
        PATH=$HOME/.cargo/bin:$PATH
    fi
    rust_ok || { warn "cargo $MSRV or newer is still not on PATH"; exit 1; }
    say "Rust: $(cargo --version)"
fi

# --- submodules ---------------------------------------------------------------
# Only the client is needed to build. third_party/xodus-proton is the runtime
# source tree (Wine, Proton): large, and only for scripts/build-runtime.sh.
if [ -e "$REPO_DIR/third_party/xodus-cli/.git" ]; then
    say "third_party/xodus-cli already checked out; left as it is"
else
    say "fetching third_party/xodus-cli"
    git -C "$REPO_DIR" submodule update --init third_party/xodus-cli
fi

echo
say "done"
echo "   Build:            ./build-release.sh"
echo "   Build + install:  ./build-install.sh"
echo "   Tests:            ./run-tests.sh   (--lint, --gui, --all; see docs/TESTING.md)"
case ":$PATH:" in
    *":$HOME/.cargo/bin:"*) ;;
    *) [ -d "$HOME/.cargo/bin" ] && echo "   Open a new shell (or source ~/.cargo/env) so cargo is on your PATH." ;;
esac
