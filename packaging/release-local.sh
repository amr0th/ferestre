#!/bin/bash
# Build and publish a Ferestre release from this machine, without GitHub Actions.
#
#   packaging/release-local.sh <version> [--no-publish] [--verify] [--keep]
#
# For when the release workflow cannot run. From the tag v<version>, which
# must already be pushed and on main:
#
#   1. builds the launcher and the pinned Xodus client in release mode
#      (build-release.sh --strict), in a worktree of the tag;
#   2. stages ferestre-<version>-x86_64.tar.zst with the release workflow's
#      own "Stage the tree" step, so it has the layout CI gives it, and
#      writes SHA256SUMS;
#   3. builds the RPM (packaging/rpm/build-rpm.sh) and the pacman package
#      (packaging/pacman/build-pkg.sh), each in a container;
#   4. creates the GitHub release v<version> with the release notes, the
#      tarball and SHA256SUMS, or adds them to it if it exists;
#   5. signs the RPM and publishes amr0th/ferestre-rpm
#      (packaging/rpm/publish-repo.sh), and signs the pacman package and
#      publishes amr0th/ferestre-pacman (packaging/pacman/publish-repo.sh),
#      attaching the signed pacman package to the release too.
#
# --no-publish stops after step 3 and leaves everything in the work folder.
# --verify runs packaging/verify-repos.sh afterwards. --keep keeps the work
# folder, FERESTRE_RELEASE_WORK (default /var/tmp/ferestre-release-<version>).
#
# Unlike a CI release, nothing is signed with minisign: that key lives only in
# the repository's release environment. The packages are signed with the
# "Ferestre packages" key in FERESTRE_RPM_GNUPGHOME
# (default ~/.local/share/ferestre/rpm-signing).
#
# Needs git, gh (logged in), podman or docker, gpg, python3 with PyYAML, and
# the build dependencies of ./build-release.sh. The client checkout,
# third_party/xodus-cli, must be initialised.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
GH_REPO=${FERESTRE_GH_REPO:-amr0th/ferestre}
RPM_REPO=${FERESTRE_RPM_REPO:-git@github.com:amr0th/ferestre-rpm.git}
PACMAN_REPO=${FERESTRE_PACMAN_REPO:-git@github.com:amr0th/ferestre-pacman.git}
GNUPG=${FERESTRE_RPM_GNUPGHOME:-$HOME/.local/share/ferestre/rpm-signing}

usage() { sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//'; }

VERSION=
PUBLISH=1
VERIFY=0
KEEP=0
while [ $# -gt 0 ]; do
    case $1 in
        --no-publish) PUBLISH=0 ;;
        --verify) VERIFY=1 ;;
        --keep) KEEP=1 ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "!! unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) [ -z "$VERSION" ] || { echo "!! one version only" >&2; exit 2; }; VERSION=$1 ;;
    esac
    shift
done
[ -n "$VERSION" ] || { usage >&2; exit 2; }
case $VERSION in
    ''|*[!0-9A-Za-z._]*) echo "!! not a version: $VERSION" >&2; exit 2 ;;
esac
TAG=v$VERSION

say() { printf '\033[1m:: %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }
die() { warn "$*"; exit 1; }

# --- checks -------------------------------------------------------------------
say "checking $TAG"
for tool in git gpg python3; do
    command -v "$tool" >/dev/null || die "$tool is needed"
done
command -v podman >/dev/null || command -v docker >/dev/null || die "podman or docker is needed"
python3 -c 'import yaml' 2>/dev/null || die "python3 needs PyYAML (python-yaml)"
if [ "$PUBLISH" -eq 1 ]; then
    command -v gh >/dev/null || die "gh is needed to publish (or use --no-publish)"
    gh auth status >/dev/null 2>&1 || die "gh is not logged in: gh auth login"
    [ -d "$GNUPG" ] || die "no signing key in $GNUPG (packaging/backup-signing-key.sh --restore)"
    grep -q '^sec' <<<"$(gpg --homedir "$GNUPG" --list-secret-keys --with-colons 2>/dev/null)" \
        || die "no secret key in $GNUPG"
fi

cd "$REPO_DIR"
git fetch --quiet --no-recurse-submodules origin main "refs/tags/$TAG:refs/tags/$TAG" 2>/dev/null \
    || git fetch --quiet --no-recurse-submodules origin main
git rev-parse --quiet --verify "$TAG^{commit}" >/dev/null || die "no tag $TAG (tag and push it first)"
git merge-base --is-ancestor "$TAG" origin/main || die "$TAG is not on origin/main: merge to main and tag there"
cargo_version=$(git show "$TAG:Cargo.toml" | sed -n 's/^version *= *"\([^"]*\)".*/\1/p' | head -1)
[ "$cargo_version" = "$VERSION" ] || die "Cargo.toml at $TAG says $cargo_version, not $VERSION"
git cat-file -e "$TAG:docs/RELEASE-$VERSION.md" 2>/dev/null || die "docs/RELEASE-$VERSION.md is missing at $TAG"

CLIENT_REPO=$REPO_DIR/third_party/xodus-cli
if [ ! -e "$CLIENT_REPO/.git" ]; then
    # A linked worktree has no submodules of its own: use the main checkout's.
    main_checkout=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
    CLIENT_REPO=$main_checkout/third_party/xodus-cli
fi
[ -e "$CLIENT_REPO/.git" ] || die "third_party/xodus-cli is not checked out: git submodule update --init third_party/xodus-cli"
PIN=$(git ls-tree "$TAG" third_party/xodus-cli | awk '{print $3}')
[ -n "$PIN" ] || die "no client pin at $TAG"
git -C "$CLIENT_REPO" cat-file -e "$PIN^{commit}" 2>/dev/null || git -C "$CLIENT_REPO" fetch --quiet origin
git -C "$CLIENT_REPO" cat-file -e "$PIN^{commit}" 2>/dev/null \
    || die "the client commit $PIN pinned at $TAG is not in amr0th/xodus: push it first"

# --- work folder ----------------------------------------------------------------
WORK=${FERESTRE_RELEASE_WORK:-/var/tmp/ferestre-release-$VERSION}
SRC=$WORK/src
OUT=$WORK/out
cleanup() {
    git -C "$CLIENT_REPO" worktree remove --force "$SRC/third_party/xodus-cli" 2>/dev/null || true
    git -C "$REPO_DIR" worktree remove --force "$SRC" 2>/dev/null || true
    git -C "$CLIENT_REPO" worktree prune 2>/dev/null || true
    git -C "$REPO_DIR" worktree prune 2>/dev/null || true
    if [ "$KEEP" -eq 1 ] || [ "$PUBLISH" -eq 0 ]; then
        echo "   work folder kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
if [ -e "$WORK" ]; then
    warn "$WORK exists from an earlier run; starting it again"
    git -C "$CLIENT_REPO" worktree remove --force "$SRC/third_party/xodus-cli" 2>/dev/null || true
    git -C "$REPO_DIR" worktree remove --force "$SRC" 2>/dev/null || true
    rm -rf "$WORK"
fi
mkdir -p "$OUT"
trap cleanup EXIT

say "checking out $TAG and the client at ${PIN:0:7} in $SRC"
git -C "$REPO_DIR" worktree add --quiet --detach "$SRC" "$TAG"
rmdir "$SRC/third_party/xodus-cli"
git -C "$CLIENT_REPO" worktree add --quiet --detach "$SRC/third_party/xodus-cli" "$PIN"

# --- build ----------------------------------------------------------------------
say "building the launcher and the client"
(cd "$SRC" && ./build-release.sh --strict)

say "staging ferestre-$VERSION-x86_64.tar.zst"
stage=$WORK/stage-step.sh
python3 - "$SRC/.github/workflows/release.yml" > "$stage" <<'EOF'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
steps = [s['run'] for job in wf['jobs'].values() for s in job.get('steps', [])
         if s.get('name') == 'Stage the tree']
if len(steps) != 1:
    sys.exit('release.yml: expected one "Stage the tree" step, found %d' % len(steps))
print(steps[0])
EOF
(cd "$SRC" && rm -rf stage out && mkdir out \
    && VERSION=$VERSION GITHUB_OUTPUT=/dev/null bash -euo pipefail "$stage")
TARBALL=$OUT/ferestre-$VERSION-x86_64.tar.zst
mv "$SRC/out/ferestre-$VERSION-x86_64.tar.zst" "$TARBALL"
reported=$(tar -I zstd -xOf "$TARBALL" "ferestre-$VERSION/usr/lib/ferestre/VERSION")
[ "$reported" = "$VERSION" ] || die "the tarball says it is $reported"
(cd "$OUT" && sha256sum "$(basename "$TARBALL")" > SHA256SUMS)

say "building the RPM and the pacman package"
# The spec and its changelog are the tag's. The pacman tooling may postdate
# the tag; it is the same for every version.
"$SRC/packaging/rpm/build-rpm.sh" "$TARBALL" "$OUT"
pacman_tools=$SRC/packaging/pacman
[ -x "$pacman_tools/build-pkg.sh" ] || pacman_tools=$REPO_DIR/packaging/pacman
"$pacman_tools/build-pkg.sh" "$TARBALL" "$OUT"
RPM=$(ls "$OUT"/ferestre-"$VERSION"-*.x86_64.rpm)
PKG=$(ls "$OUT"/ferestre-"$VERSION"-*-x86_64.pkg.tar.zst)

if [ "$PUBLISH" -eq 0 ]; then
    say "built, not published (--no-publish)"
    ls -l "$OUT"
    exit 0
fi

# --- publish --------------------------------------------------------------------
if gh release view "$TAG" -R "$GH_REPO" >/dev/null 2>&1; then
    say "adding the tarball and SHA256SUMS to the existing release $TAG"
    gh release upload "$TAG" -R "$GH_REPO" --clobber "$TARBALL" "$OUT/SHA256SUMS"
else
    say "creating the release $TAG"
    gh release create "$TAG" -R "$GH_REPO" --verify-tag --latest \
        --title "Ferestre $VERSION" --notes-file "$SRC/docs/RELEASE-$VERSION.md" \
        "$TARBALL" "$OUT/SHA256SUMS"
fi

publish_checkout() {   # <url> <dir> <message>
    git clone --quiet "$1" "$2"
    git -C "$2" checkout --quiet -B main 2>/dev/null || true
}
commit_and_push() {    # <dir> <message>
    git -C "$1" add -A
    if git -C "$1" diff --cached --quiet; then
        echo "   $(basename "$1"): nothing changed"
        return
    fi
    git -C "$1" commit --quiet -m "$2"
    git -C "$1" push --quiet origin main
    echo "   $(basename "$1"): pushed $(git -C "$1" rev-parse --short HEAD)"
}

say "signing the RPM and publishing the dnf repository"
gh release upload "$TAG" -R "$GH_REPO" --clobber "$RPM"
publish_checkout "$RPM_REPO" "$WORK/ferestre-rpm"
FERESTRE_RPM_GNUPGHOME=$GNUPG "$SRC/packaging/rpm/publish-repo.sh" "$VERSION" "$WORK/ferestre-rpm"
commit_and_push "$WORK/ferestre-rpm" "Ferestre $VERSION"

say "signing the pacman package and publishing the pacman repository"
publish_checkout "$PACMAN_REPO" "$WORK/ferestre-pacman"
FERESTRE_RPM_GNUPGHOME=$GNUPG "$pacman_tools/publish-repo.sh" "$VERSION" "$WORK/ferestre-pacman" "$PKG"
signed=$WORK/ferestre-pacman/archlinux/x86_64/$(basename "$PKG")
gh release upload "$TAG" -R "$GH_REPO" --clobber "$signed" "$signed.sig"
commit_and_push "$WORK/ferestre-pacman" "Ferestre $VERSION"

echo
say "Ferestre $VERSION is released"
echo "   https://github.com/$GH_REPO/releases/tag/$TAG"
gh release view "$TAG" -R "$GH_REPO" --json assets --jq '.assets[].name' | sed 's/^/   /'
echo "   Not signed with minisign: the launcher's self-update needs a CI release."

if [ "$VERIFY" -eq 1 ]; then
    "$REPO_DIR/packaging/verify-repos.sh" "$VERSION"
fi
