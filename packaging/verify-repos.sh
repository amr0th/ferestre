#!/bin/bash
# Install Ferestre from the published repositories in clean containers.
#
#   packaging/verify-repos.sh <version> [--pacman-only | --dnf-only]
#
# Follows the README's instructions exactly, as a new user would: trusts the
# signing key, adds the [ferestre] pacman repository to a clean Arch container
# and the dnf repository to a clean Fedora container, installs ferestre, and
# checks that `ferestre --version` reports <version>. pacman and dnf both
# refuse a package whose signature does not verify.
#
# Needs podman or docker and the network. Nothing is installed on the host.
# ARCH_IMAGE and FEDORA_IMAGE set the images.

set -euo pipefail

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; }

VERSION=
PACMAN=1
DNF=1
while [ $# -gt 0 ]; do
    case $1 in
        --pacman-only) DNF=0 ;;
        --dnf-only) PACMAN=0 ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "!! unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) VERSION=$1 ;;
    esac
    shift
done
[ -n "$VERSION" ] || { usage >&2; exit 2; }
case $VERSION in
    ''|*[!0-9A-Za-z._]*) echo "!! not a version: $VERSION" >&2; exit 2 ;;
esac

engine=$(command -v podman || command -v docker || true)
[ -n "$engine" ] || { echo "!! podman or docker is needed" >&2; exit 1; }
arch_image=${ARCH_IMAGE:-docker.io/library/archlinux:latest}
fedora_image=${FEDORA_IMAGE:-registry.fedoraproject.org/fedora:latest}
RAW=https://raw.githubusercontent.com/amr0th
FPR=$(curl -fsSL "$RAW/ferestre-pacman/main/ferestre.asc" | gpg --show-keys --with-colons 2>/dev/null \
    | awk -F: '/^fpr/{print $10; exit}')
[ -n "$FPR" ] || { echo "!! cannot read the key from ferestre-pacman" >&2; exit 1; }

say() { printf '\033[1m:: %s\033[0m\n' "$*"; }
failed=0

if [ "$PACMAN" -eq 1 ]; then
    say "pacman: installing ferestre $VERSION in $arch_image"
    # shellcheck disable=SC2016  # expanded inside the container
    if "$engine" run --rm -e RAW="$RAW" -e FPR="$FPR" -e VERSION="$VERSION" "$arch_image" \
        bash -euo pipefail -c '
            pacman-key --init >/dev/null 2>&1
            pacman-key --populate archlinux >/dev/null 2>&1
            curl -fsSL "$RAW/ferestre-pacman/main/ferestre.asc" | pacman-key --add - >/dev/null 2>&1
            pacman-key --lsign-key "$FPR" >/dev/null 2>&1
            printf "\n[ferestre]\nServer = %s\n" "$RAW/ferestre-pacman/main/archlinux/\$arch" >> /etc/pacman.conf
            pacman -Syu --noconfirm ferestre >/tmp/log 2>&1 || { tail -30 /tmp/log; exit 1; }
            got=$(ferestre --version)
            echo "   $(pacman -Q ferestre), $got"
            [ "$got" = "ferestre $VERSION" ]
        '; then
        say "pacman: ok"
    else
        echo "!! pacman: failed" >&2; failed=1
    fi
fi

if [ "$DNF" -eq 1 ]; then
    say "dnf: installing ferestre $VERSION in $fedora_image"
    # shellcheck disable=SC2016  # expanded inside the container
    if "$engine" run --rm -e RAW="$RAW" -e VERSION="$VERSION" "$fedora_image" \
        bash -euo pipefail -c '
            dnf -y -q install dnf-plugins-core >/dev/null 2>&1 || true
            dnf config-manager addrepo --from-repofile="$RAW/ferestre-rpm/main/ferestre.repo" >/tmp/log 2>&1 \
                && dnf -y -q install ferestre >>/tmp/log 2>&1 || { tail -30 /tmp/log; exit 1; }
            got=$(ferestre --version)
            echo "   $(rpm -q ferestre), $got"
            [ "$got" = "ferestre $VERSION" ]
        '; then
        say "dnf: ok"
    else
        echo "!! dnf: failed" >&2; failed=1
    fi
fi

exit "$failed"
