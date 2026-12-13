#!/bin/bash
# Sign a release's pacman package and publish it in the [ferestre] repository.
#
#   packaging/pacman/publish-repo.sh <version> <ferestre-pacman checkout> <package>
#
# <package> is ferestre-<version>-<rel>-x86_64.pkg.tar.zst from
# packaging/pacman/build-pkg.sh. It is signed and put in archlinux/x86_64 of
# the checkout of amr0th/ferestre-pacman, in place of the previous release's,
# with a fresh signed database beside it and the public key, ferestre.asc,
# at the top. Commit and push the checkout afterwards. Unlike dnf, pacman
# fetches packages from the same place as the database, so the package itself
# lives in that repository.
#
# The signing key is the one the dnf repository uses, in
# FERESTRE_RPM_GNUPGHOME (default ~/.local/share/ferestre/rpm-signing). It
# never leaves it except into the container, which is removed. gpg and
# repo-add run in an Arch container, so the host needs only podman (or
# docker) and gpg. ARCH_IMAGE sets the image.

set -euo pipefail

usage="usage: $0 <version> <ferestre-pacman checkout> <package>"
version=${1:?$usage}
repo=${2:?$usage}
pkg=${3:?$usage}
case $version in
    ''|*[!0-9A-Za-z._]*) echo "!! not a version: $version" >&2; exit 1 ;;
esac
[ -d "$repo/.git" ] || { echo "!! not a git checkout: $repo" >&2; exit 1; }
repo=$(cd "$repo" && pwd)
[ -f "$pkg" ] || { echo "!! no such file: $pkg" >&2; exit 1; }
pkg=$(cd "$(dirname "$pkg")" && pwd)/$(basename "$pkg")
case $(basename "$pkg") in
    ferestre-"$version"-*-x86_64.pkg.tar.zst) ;;
    *) echo "!! $(basename "$pkg") is not ferestre $version for x86_64" >&2; exit 1 ;;
esac

gnupg=${FERESTRE_RPM_GNUPGHOME:-$HOME/.local/share/ferestre/rpm-signing}
[ -d "$gnupg" ] || { echo "!! no signing key in $gnupg" >&2; exit 1; }
fpr=$(gpg --homedir "$gnupg" --list-secret-keys --with-colons | awk -F: '/^fpr/{print $10; exit}')
[ -n "$fpr" ] || { echo "!! no secret key in $gnupg" >&2; exit 1; }
# The container copies the key; an agent the host left running for this
# homedir would otherwise answer through the mounted socket.
gpgconf --homedir "$gnupg" --kill gpg-agent 2>/dev/null || true

engine=$(command -v podman || command -v docker || true)
[ -n "$engine" ] || { echo "!! podman or docker is needed" >&2; exit 1; }
image=${ARCH_IMAGE:-docker.io/library/archlinux:latest}

out=$repo/archlinux/x86_64
mkdir -p "$out"
gpg --homedir "$gnupg" --armor --export "$fpr" > "$repo/ferestre.asc"

echo ":: signing $(basename "$pkg") and building the database in $image"
# shellcheck disable=SC2016  # expanded inside the container
"$engine" run --rm \
    -v "$gnupg:/gnupg:ro,Z" \
    -v "$pkg:/in/$(basename "$pkg"):ro,Z" \
    -v "$out:/out:Z" \
    -e FPR="$fpr" -e PKG="$(basename "$pkg")" \
    "$image" bash -euo pipefail -c '
        export GNUPGHOME=$(mktemp -d)
        cp -a /gnupg/. "$GNUPGHOME"/
        rm -f "$GNUPGHOME"/S.*
        chmod 700 "$GNUPGHOME"
        # Only this release: the previous package and database go.
        rm -f /out/ferestre-*.pkg.tar.zst /out/ferestre-*.pkg.tar.zst.sig \
              /out/ferestre.db* /out/ferestre.files*
        cp "/in/$PKG" /out/
        gpg --batch --yes --local-user "$FPR" --detach-sign --no-armor "/out/$PKG"
        gpg --batch --verify "/out/$PKG.sig" "/out/$PKG"
        repo-add --quiet --sign --key "$FPR" /out/ferestre.db.tar.gz "/out/$PKG"
        gpg --batch --verify /out/ferestre.db.tar.gz.sig /out/ferestre.db.tar.gz
        # pacman asks for ferestre.db; repo-add makes it a symlink, which a
        # web host serves as a file holding the target name. Use copies.
        for f in ferestre.db ferestre.db.sig ferestre.files ferestre.files.sig; do
            rm -f "/out/$f"
            cp "/out/${f/.db/.db.tar.gz}" "/out/$f" 2>/dev/null ||
                cp "/out/${f/.files/.files.tar.gz}" "/out/$f"
        done
        chown -R "$(stat -c %u:%g /out)" /out
    '

echo ":: $(basename "$pkg") is signed and in $out"
echo "   sha256: $(sha256sum "$out/$(basename "$pkg")" | cut -d' ' -f1)"
echo ":: now commit and push $repo"
