#!/bin/bash
# Sign a release's RPM and point the dnf repository at it.
#
#   packaging/rpm/publish-repo.sh <version> <ferestre-rpm checkout>
#
# The RPM is taken from the amr0th/ferestre release v<version>, signed, and
# uploaded back in place of the unsigned one. The checkout of
# amr0th/ferestre-rpm then gets fresh repodata in fedora/x86_64, whose
# packages are fetched from that release (xml:base), with repomd.xml signed
# beside it, and RPM-GPG-KEY-ferestre at its top. Commit and push the
# checkout afterwards.
#
# The signing key lives in FERESTRE_RPM_GNUPGHOME (default
# ~/.local/share/ferestre/rpm-signing) and never leaves it except into the
# container, which is removed. rpm-sign and createrepo_c run in a Fedora
# container, so the host needs only podman (or docker), gh and gpg.
# FEDORA sets the image release (default: latest).

set -euo pipefail

version=${1:?usage: $0 <version> <ferestre-rpm checkout>}
repo=${2:?usage: $0 <version> <ferestre-rpm checkout>}
case $version in
    ''|*[!0-9A-Za-z._]*) echo "!! not a version: $version" >&2; exit 1 ;;
esac
[ -d "$repo/.git" ] || { echo "!! not a git checkout: $repo" >&2; exit 1; }
repo=$(cd "$repo" && pwd)

gnupg=${FERESTRE_RPM_GNUPGHOME:-$HOME/.local/share/ferestre/rpm-signing}
[ -d "$gnupg" ] || { echo "!! no signing key in $gnupg" >&2; exit 1; }
fpr=$(gpg --homedir "$gnupg" --list-secret-keys --with-colons | awk -F: '/^fpr/{print $10; exit}')
[ -n "$fpr" ] || { echo "!! no secret key in $gnupg" >&2; exit 1; }
# The container copies the key; an agent the host left running for this
# homedir would otherwise answer through the mounted socket.
gpgconf --homedir "$gnupg" --kill gpg-agent 2>/dev/null || true

engine=$(command -v podman || command -v docker || true)
[ -n "$engine" ] || { echo "!! podman or docker is needed" >&2; exit 1; }
image=registry.fedoraproject.org/fedora:${FEDORA:-latest}

tag=v$version
work=$(mktemp -d /var/tmp/ferestre-repo.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir "$work/pkg"
gh release download "$tag" -R amr0th/ferestre -p "ferestre-$version-*.rpm" -D "$work/pkg"
rpm_file=$(cd "$work/pkg" && ls ferestre-"$version"-*.rpm)
[ "$(printf '%s\n' "$rpm_file" | wc -l)" = 1 ] || { echo "!! expected one RPM in $tag" >&2; exit 1; }

out=$repo/fedora/x86_64
mkdir -p "$out"
gpg --homedir "$gnupg" --armor --export "$fpr" > "$repo/RPM-GPG-KEY-ferestre"

echo ":: signing $rpm_file and building the repodata in $image"
"$engine" run --rm \
    -v "$gnupg:/gnupg:ro,Z" \
    -v "$work/pkg:/pkg:Z" \
    -v "$out:/out:Z" \
    -v "$repo/RPM-GPG-KEY-ferestre:/key:ro,Z" \
    -e FPR="$fpr" -e BASE="https://github.com/amr0th/ferestre/releases/download/$tag/" \
    "$image" bash -euo pipefail -c '
        dnf -y -q install rpm-sign createrepo_c gnupg2 >/dev/null
        export GNUPGHOME=$(mktemp -d)
        cp -a /gnupg/. "$GNUPGHOME"/
        rm -f "$GNUPGHOME"/S.*
        chmod 700 "$GNUPGHOME"
        rpmsign --addsign \
            --define "_openpgp_sign_id $FPR" --define "_gpg_name $FPR" \
            /pkg/*.rpm >/dev/null
        rpmkeys --import /key
        rpmkeys --checksig /pkg/*.rpm
        rm -rf /out/repodata
        createrepo_c -q --baseurl "$BASE" --outputdir /out /pkg
        gpg --batch --yes --local-user "$FPR" --detach-sign --armor /out/repodata/repomd.xml
        gpg --batch --verify /out/repodata/repomd.xml.asc /out/repodata/repomd.xml
        chown -R "$(stat -c %u:%g /out)" /out /pkg
    '

gh release upload "$tag" -R amr0th/ferestre --clobber "$work/pkg/$rpm_file"
echo ":: $rpm_file is signed and uploaded to $tag"
echo "   sha256: $(sha256sum "$work/pkg/$rpm_file" | cut -d' ' -f1)"
echo ":: now commit and push $repo"
