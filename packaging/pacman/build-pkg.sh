#!/bin/bash
# Build the Ferestre pacman package from a release tarball, in an Arch container.
#
#   packaging/pacman/build-pkg.sh <ferestre-VERSION-x86_64.tar.zst> [out dir]
#
# Needs podman (or docker) and the network, for the container's packages.
# Nothing is installed on the host. The package lands in the out dir
# (default: the tarball's folder), with namcap's report printed but not fatal.
# ARCH_IMAGE sets the image (default: docker.io/library/archlinux:latest),
# whose makepkg.conf targets plain x86-64, so the package runs on Arch and
# CachyOS alike.

set -euo pipefail

tarball=${1:?usage: $0 <ferestre-VERSION-x86_64.tar.zst> [out dir]}
[ -f "$tarball" ] || { echo "!! no such file: $tarball" >&2; exit 1; }
tarball=$(cd "$(dirname "$tarball")" && pwd)/$(basename "$tarball")
out=${2:-$(dirname "$tarball")}
mkdir -p "$out"
out=$(cd "$out" && pwd)

name=$(basename "$tarball")
version=${name#ferestre-}
version=${version%-x86_64.tar.zst}
case $version in
    ''|*[!0-9A-Za-z._]*|"$name") echo "!! cannot read a version from $name" >&2; exit 1 ;;
esac

engine=$(command -v podman || command -v docker || true)
[ -n "$engine" ] || { echo "!! podman or docker is needed" >&2; exit 1; }

pkg_dir=$(cd "$(dirname "$0")" && pwd)
image=${ARCH_IMAGE:-docker.io/library/archlinux:latest}

echo ":: building ferestre $version pacman package in $image"
# shellcheck disable=SC2016  # expanded inside the container
"$engine" run --rm \
    -v "$pkg_dir/PKGBUILD:/work/PKGBUILD:ro,Z" \
    -v "$tarball:/work/$name:ro,Z" \
    -v "$out:/out:Z" \
    -e VERSION="$version" -e NAME="$name" \
    "$image" bash -euo pipefail -c '
        pacman -Sy --noconfirm --needed --quiet base-devel namcap >/dev/null
        useradd -m builder
        build=/home/builder/build
        install -d -o builder "$build"
        # The given version, and the given tarball in place of the download.
        sed -e "s/^pkgver=.*/pkgver=$VERSION/" \
            -e "s/^sha256sums=.*/sha256sums=(\"$(sha256sum "/work/$NAME" | cut -d" " -f1)\")/" \
            /work/PKGBUILD > "$build/PKGBUILD"
        cp "/work/$NAME" "$build/"
        chown -R builder "$build"
        su builder -c "cd $build && makepkg --nodeps --noconfirm" >/dev/null
        pkg=$(ls "$build"/ferestre-"$VERSION"-*.pkg.tar.zst)
        namcap "$pkg" || true
        cp "$pkg" /out/
        chown "$(stat -c %u:%g /out)" /out/"$(basename "$pkg")"
    '
ls -l "$out"/ferestre-"$version"-*.pkg.tar.zst
