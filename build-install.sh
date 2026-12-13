#!/bin/bash
# Build Ferestre in release mode and install it.
#
#   ./build-install.sh [--prefix DIR] [--no-build] [--no-client] [--strict]
#   ./build-install.sh --uninstall [--prefix DIR]
#
# Installs into ~/.local by default (no root), with the same layout as the
# packages and the AppImage, so the launcher finds its files beside itself:
#
#   PREFIX/bin/ferestre, ferestre-gui, xodus-cli, xodus-service
#   PREFIX/lib/ferestre/{scripts,titles,sources.lock.json,VERSION}
#   PREFIX/share/applications, icons, metainfo   (desktop entry and icon)
#
# A prefix you cannot write to (e.g. --prefix /usr/local) is installed with
# sudo. --no-build installs what ./build-release.sh last built. --no-client,
# --strict are passed to ./build-release.sh.
#
# This does not install the patched Proton runtime: use `ferestre
# install-runtime`, or the ferestre-runtime-bin package.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
PREFIX=$HOME/.local
BUILD=1
UNINSTALL=0
BUILD_ARGS=()
ID=io.github.amr0th.ferestre

usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case $1 in
        --prefix) [ $# -ge 2 ] || { echo "!! --prefix needs a directory" >&2; exit 2; }; PREFIX=$2; shift ;;
        --no-build) BUILD=0 ;;
        --no-client|--strict) BUILD_ARGS+=("$1") ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "!! unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

say() { printf '\033[1m:: %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }

case $PREFIX in
    /*) ;;
    *) PREFIX=$(pwd)/$PREFIX ;;
esac
PREFIX=${PREFIX%/}
[ -n "$PREFIX" ] && [ "$PREFIX" != / ] || { warn "refusing to install into /"; exit 2; }

BIN=$PREFIX/bin
LIB=$PREFIX/lib/ferestre
SHARE=$PREFIX/share

# Use sudo only when the prefix is not ours to write.
SUDO=
probe=$PREFIX
while [ ! -e "$probe" ]; do probe=$(dirname "$probe"); done
if [ ! -w "$probe" ] && [ "$(id -u)" -ne 0 ]; then
    SUDO=sudo
    say "$PREFIX is not writable; installing with sudo"
fi

refresh_desktop() {
    # Best-effort, like scripts/install-desktop.sh.
    command -v update-desktop-database >/dev/null \
        && $SUDO update-desktop-database "$SHARE/applications" 2>/dev/null || true
    command -v gtk-update-icon-cache >/dev/null \
        && $SUDO gtk-update-icon-cache -qtf "$SHARE/icons/hicolor" 2>/dev/null || true
}

if [ "$UNINSTALL" -eq 1 ]; then
    say "removing Ferestre from $PREFIX"
    $SUDO rm -fv "$BIN/ferestre" "$BIN/ferestre-gui" "$BIN/xodus-cli" "$BIN/xodus-service"
    [ -d "$LIB" ] && $SUDO rm -rf "$LIB" && echo "removed '$LIB'"
    $SUDO rm -fv "$SHARE/applications/$ID.desktop" \
        "$SHARE/icons/hicolor/scalable/apps/$ID.svg" \
        "$SHARE/icons/hicolor/256x256/apps/$ID.png" \
        "$SHARE/metainfo/$ID.metainfo.xml"
    refresh_desktop
    echo "   Your settings, games and runtime under ~/.config, ~/.local/state and"
    echo "   the games directory are not touched."
    exit 0
fi

if [ "$BUILD" -eq 1 ]; then
    "$REPO_DIR/build-release.sh" "${BUILD_ARGS[@]}"
fi

cd "$REPO_DIR"

for f in target/release/ferestre target/release/ferestre-gui; do
    [ -x "$f" ] || { warn "$f is missing; run ./build-release.sh"; exit 1; }
done
CLIENT_BIN=third_party/xodus-cli/target/release
CLIENT=1
case " ${BUILD_ARGS[*]-} " in *" --no-client "*) CLIENT=0 ;; esac
if [ "$CLIENT" -eq 1 ] && [ ! -x "$CLIENT_BIN/xodus-cli" ]; then
    warn "$CLIENT_BIN/xodus-cli is missing; installing without the Xbox client"
    CLIENT=0
fi

# Same version string as the AUR -git package: crate version, commit count, hash.
VERSION=$(sed -n 's/^version *= *"\([^"]*\)".*/\1/p' Cargo.toml | head -1)
VERSION=$(printf '%s.r%s.g%s' "${VERSION:-0.0.0}" \
    "$(git rev-list --count HEAD 2>/dev/null || echo 0)" \
    "$(git rev-parse --short HEAD 2>/dev/null || echo unknown)")

say "installing Ferestre $VERSION into $PREFIX"

$SUDO install -Dm755 target/release/ferestre     "$BIN/ferestre"
$SUDO install -Dm755 target/release/ferestre-gui "$BIN/ferestre-gui"
if [ "$CLIENT" -eq 1 ]; then
    $SUDO install -Dm755 "$CLIENT_BIN/xodus-cli"     "$BIN/xodus-cli"
    $SUDO install -Dm755 "$CLIENT_BIN/xodus-service" "$BIN/xodus-service"
fi

# Replace the data tree as a whole, so recipes or scripts removed from the
# checkout do not linger in the install.
$SUDO rm -rf "$LIB"
$SUDO install -d "$LIB"
$SUDO cp -a scripts titles "$LIB/"
$SUDO rm -rf "$LIB/scripts/__pycache__"
$SUDO find "$LIB/scripts" -name '*.sh' -exec chmod 0755 {} +
$SUDO install -Dm644 sources.lock.json "$LIB/sources.lock.json"
printf '%s\n' "$VERSION" | $SUDO tee "$LIB/VERSION" >/dev/null

# Point Exec and TryExec at the installed binary. The graphical session's PATH
# often lacks PREFIX/bin (~/.local/bin is added by the login shell, if at all),
# and a TryExec the menu cannot resolve hides the entry altogether.
$SUDO install -d "$SHARE/applications"
sed -e "s|^Exec=ferestre-gui|Exec=\"$BIN/ferestre-gui\"|" \
    -e "s|^TryExec=ferestre-gui|TryExec=$BIN/ferestre-gui|" \
    "packaging/appimage/$ID.desktop" \
    | $SUDO tee "$SHARE/applications/$ID.desktop" >/dev/null
$SUDO chmod 0644 "$SHARE/applications/$ID.desktop"
$SUDO install -Dm644 "packaging/icons/hicolor/scalable/apps/$ID.svg" \
    "$SHARE/icons/hicolor/scalable/apps/$ID.svg"
$SUDO install -Dm644 "packaging/appimage/$ID.png" "$SHARE/icons/hicolor/256x256/apps/$ID.png"
$SUDO install -Dm644 "packaging/appimage/$ID.metainfo.xml" "$SHARE/metainfo/$ID.metainfo.xml"
refresh_desktop

echo
say "installed"
echo "   $BIN/ferestre"
echo "   $BIN/ferestre-gui"
[ "$CLIENT" -eq 1 ] && echo "   $BIN/xodus-cli, xodus-service"
echo "   $LIB"
case ":$PATH:" in
    *":$BIN:"*) ;;
    *) warn "$BIN is not on your PATH; add it to run ferestre from a terminal" ;;
esac
echo "   Next: ferestre doctor"
