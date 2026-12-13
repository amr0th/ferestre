#!/bin/bash
# Back up or restore the "Ferestre packages" signing key.
#
#   packaging/backup-signing-key.sh <file.tar.gz>             back up
#   packaging/backup-signing-key.sh --restore <file.tar.gz>   restore
#
# The key signs the RPM and pacman packages and both repositories' metadata.
# It has no passphrase and lives only in FERESTRE_RPM_GNUPGHOME (default
# ~/.local/share/ferestre/rpm-signing), with its revocation certificate. If it
# is lost, no update can be signed that installed systems accept, so keep the
# backup offline: a USB stick or a password manager, not the same disk.
#
# A restore refuses to replace a key that is already there.

set -euo pipefail

GNUPG=${FERESTRE_RPM_GNUPGHOME:-$HOME/.local/share/ferestre/rpm-signing}
usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; }

fingerprint() {
    gpg --homedir "$1" --list-secret-keys --with-colons 2>/dev/null | awk -F: '/^fpr/{print $10; exit}'
}

case ${1:-} in
    -h|--help|'') usage; [ -n "${1:-}" ]; exit ;;
    --restore)
        file=${2:?usage: $0 --restore <file.tar.gz>}
        [ -f "$file" ] || { echo "!! no such file: $file" >&2; exit 1; }
        [ ! -e "$GNUPG" ] || { echo "!! $GNUPG already exists; move it away first" >&2; exit 1; }
        parent=$(dirname "$GNUPG")
        tmp=$(mktemp -d "$parent.restore.XXXXXX" 2>/dev/null || { mkdir -p "$parent"; mktemp -d "$parent.restore.XXXXXX"; })
        trap 'rm -rf "$tmp"' EXIT
        tar -C "$tmp" -xzf "$file"
        [ -d "$tmp/rpm-signing" ] || { echo "!! $file does not hold rpm-signing/" >&2; exit 1; }
        fpr=$(fingerprint "$tmp/rpm-signing")
        [ -n "$fpr" ] || { echo "!! no secret key in $file" >&2; exit 1; }
        mkdir -p "$parent"
        mv "$tmp/rpm-signing" "$GNUPG"
        chmod 700 "$GNUPG"
        echo ":: restored $fpr into $GNUPG"
        ;;
    -*) echo "!! unknown option: $1" >&2; usage >&2; exit 2 ;;
    *)
        file=$1
        [ ! -e "$file" ] || { echo "!! $file exists; choose another name" >&2; exit 1; }
        fpr=$(fingerprint "$GNUPG")
        [ -n "$fpr" ] || { echo "!! no secret key in $GNUPG" >&2; exit 1; }
        gpgconf --homedir "$GNUPG" --kill gpg-agent 2>/dev/null || true
        (umask 077 && tar -C "$(dirname "$GNUPG")" --exclude='S.*' -czf "$file" "$(basename "$GNUPG")")
        # The archive must restore to the same key.
        check=$(mktemp -d)
        trap 'rm -rf "$check"' EXIT
        tar -C "$check" -xzf "$file"
        [ "$(fingerprint "$check/$(basename "$GNUPG")")" = "$fpr" ] \
            || { rm -f "$file"; echo "!! the backup does not restore the key" >&2; exit 1; }
        echo ":: backed up $fpr to $file"
        echo "   Move it somewhere offline (a USB stick, a password manager) and delete this copy."
        ;;
esac
