#!/bin/bash
# Build the Ferestre RPM from a release tarball, in a Fedora container.
#
#   packaging/rpm/build-rpm.sh <ferestre-VERSION-x86_64.tar.zst> [out dir]
#
# Needs podman (or docker) and the network, for the container's rpm-build.
# Nothing is installed on the host. The RPM lands in the out dir (default:
# the tarball's folder), with rpmlint's report printed but not fatal.
# FEDORA sets the image release (default: latest).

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

spec_dir=$(cd "$(dirname "$0")" && pwd)
image=registry.fedoraproject.org/fedora:${FEDORA:-latest}

echo ":: building ferestre $version RPM in $image"
"$engine" run --rm \
    -v "$spec_dir/ferestre.spec:/work/ferestre.spec:ro,Z" \
    -v "$tarball:/work/$name:ro,Z" \
    -v "$out:/out:Z" \
    -e VERSION="$version" -e NAME="$name" \
    "$image" bash -euo pipefail -c '
        dnf -y -q install rpm-build rpmlint zstd >/dev/null
        top=$(mktemp -d)
        mkdir -p "$top"/{SOURCES,SPECS,RPMS,BUILD,BUILDROOT,SRPMS}
        cp "/work/$NAME" "$top/SOURCES/"
        rpmbuild -bb --define "_topdir $top" --define "ferestre_version $VERSION" \
            /work/ferestre.spec
        rpm=$(find "$top/RPMS" -name "*.rpm")
        rpmlint "$rpm" || true
        cp $rpm /out/
        chown "$(stat -c %u:%g /out)" /out/*.rpm
    '
ls -l "$out"/ferestre-"$version"-*.rpm
