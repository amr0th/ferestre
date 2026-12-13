#!/bin/bash
# Remove a Ferestre installed from source, and optionally everything it keeps.
#
#   ./uninstall.sh [--prefix DIR] [--purge] [--package] [--dry-run] [--yes]
#
# By default this removes what ./build-install.sh (or ./install-cachyos.sh)
# installed into the prefix (default ~/.local): the binaries, the bundled
# client, scripts and titles, the menu entry, icons and metainfo, and the
# caches. A source install's menu entry hides a package's, so remove it when
# switching to the pacman or dnf package.
#
#   --purge     also remove the settings, accounts and sign-ins, game records,
#               installed runtimes and Xodus state:
#                 ~/.config/ferestre  ~/.local/state/ferestre
#                 ~/.local/state/xodus  ~/.local/share/xodus
#                 ~/.local/share/ferestre (except rpm-signing)
#               Games' own files and Wine prefixes outside these are kept.
#   --package   also remove the ferestre package (pacman or dnf, with sudo).
#   --dry-run   list what would be removed, and remove nothing.
#   --yes       do not ask for confirmation.
#
# The package signing key, ~/.local/share/ferestre/rpm-signing, is never
# removed.

set -euo pipefail

PREFIX=$HOME/.local
PURGE=0
PACKAGE=0
DRY=0
YES=0
ID=io.github.amr0th.ferestre

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
    case $1 in
        --prefix) PREFIX=${2:?--prefix needs a folder}; shift ;;
        --prefix=*) PREFIX=${1#--prefix=} ;;
        --purge) PURGE=1 ;;
        --package) PACKAGE=1 ;;
        --dry-run) DRY=1 ;;
        --yes|-y) YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "!! unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done
PREFIX=${PREFIX%/}
[ -n "$PREFIX" ] && [ "$PREFIX" != /usr ] || {
    echo "!! $PREFIX/ belongs to the package manager: use --package" >&2; exit 2; }

CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}
STATE=${XDG_STATE_HOME:-$HOME/.local/state}
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
KEY=$DATA/ferestre/rpm-signing

targets=(
    "$PREFIX/bin/ferestre" "$PREFIX/bin/ferestre-gui"
    "$PREFIX/bin/xodus-cli" "$PREFIX/bin/xodus-service"
    "$PREFIX/lib/ferestre"
    "$PREFIX/share/applications/$ID.desktop"
    "$PREFIX/share/icons/hicolor/scalable/apps/$ID.svg"
    "$PREFIX/share/icons/hicolor/256x256/apps/$ID.png"
    "$PREFIX/share/metainfo/$ID.metainfo.xml"
    "$CACHE/ferestre" "$CACHE/ferestre-appimage" "$CACHE/xodus"
)
if [ "$PURGE" -eq 1 ]; then
    targets+=("$CONFIG/ferestre" "$STATE/ferestre" "$STATE/xodus" "$DATA/xodus")
    if [ -d "$DATA/ferestre" ]; then
        for entry in "$DATA/ferestre"/* "$DATA/ferestre"/.[!.]*; do
            [ -e "$entry" ] && [ "$entry" != "$KEY" ] && targets+=("$entry")
        done
    fi
fi

present=()
for t in "${targets[@]}"; do
    [ -e "$t" ] || [ -L "$t" ] && present+=("$t")
done

package=
if [ "$PACKAGE" -eq 1 ]; then
    if command -v pacman >/dev/null && pacman -Q ferestre >/dev/null 2>&1; then
        package=pacman
    elif command -v rpm >/dev/null && rpm -q ferestre >/dev/null 2>&1; then
        package=dnf
    fi
fi

if [ ${#present[@]} -eq 0 ] && [ -z "$package" ]; then
    echo ":: nothing to remove"
    exit 0
fi
echo ":: to remove:"
for t in "${present[@]}"; do
    printf '   %s  (%s)\n' "$t" "$(du -sh "$t" 2>/dev/null | cut -f1)"
done
[ -n "$package" ] && echo "   the ferestre package ($package, with sudo)"
[ -d "$KEY" ] && echo "   kept: $KEY (the package signing key)"
[ "$DRY" -eq 1 ] && exit 0

if [ "$YES" -eq 0 ]; then
    [ -t 0 ] || { echo "!! not a terminal: pass --yes to confirm" >&2; exit 1; }
    read -r -p ":: remove these? [y/N] " answer
    case $answer in y|Y|yes|s|S|sim) ;; *) echo "   nothing removed"; exit 1 ;; esac
fi

# A window or client still running from the prefix would keep files open.
for program in ferestre-gui xodus-service ferestre; do
    pkill -x -f "$PREFIX/bin/$program.*" 2>/dev/null || true
done

for t in "${present[@]}"; do
    rm -rf -- "$t"
    echo "   removed $t"
done
command -v update-desktop-database >/dev/null \
    && update-desktop-database "$PREFIX/share/applications" 2>/dev/null || true
command -v gtk-update-icon-cache >/dev/null && [ -d "$PREFIX/share/icons/hicolor" ] \
    && gtk-update-icon-cache -qtf "$PREFIX/share/icons/hicolor" 2>/dev/null || true

case $package in
    pacman) sudo pacman -Rns ferestre ;;
    dnf) sudo dnf remove ferestre ;;
esac

echo ":: done"
if [ -z "$package" ] && command -v ferestre >/dev/null; then
    echo "   still installed: $(command -v ferestre) ($(ferestre --version 2>/dev/null))"
fi
