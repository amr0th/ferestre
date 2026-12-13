#!/bin/bash
# Build Ferestre in release mode, the way the release workflow does.
#
#   ./build-release.sh [--no-client] [--strict]
#
# - the launcher workspace: target/release/ferestre, target/release/ferestre-gui
# - the Xbox client from third_party/xodus-cli:
#   third_party/xodus-cli/target/release/{xodus-cli,xodus-service}
#
# The client is checked against its pin in sources.lock.json first. A checkout
# that differs (another commit, or local changes) is still built, with a
# warning, because that is what a development checkout is for; --strict makes
# it an error instead, as in CI.
#
# Run ./setup-dev.sh first on a new machine.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
CLIENT=1
STRICT=0

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case $1 in
        --no-client) CLIENT=0 ;;
        --strict) STRICT=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "!! unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

say() { printf '\033[1m:: %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }

[ -d "$HOME/.cargo/bin" ] && PATH=$HOME/.cargo/bin:$PATH
command -v cargo >/dev/null || { warn "cargo is not on PATH; run ./setup-dev.sh"; exit 1; }

cd "$REPO_DIR"

say "launcher: cargo build --release ($(cargo --version))"
cargo build --locked --release --workspace

if [ "$CLIENT" -eq 1 ]; then
    CLIENT_DIR=third_party/xodus-cli
    if [ ! -e "$CLIENT_DIR/.git" ]; then
        say "fetching $CLIENT_DIR"
        git submodule update --init "$CLIENT_DIR"
    fi
    if ! why=$(python3 scripts/source-pins.py verify xodus --directory "$CLIENT_DIR" 2>&1); then
        # The verifier reports by raising; its last line is the reason.
        why=$(printf '%s\n' "$why" | tail -1)
        why=${why#ValueError: }
        if [ "$STRICT" -eq 1 ]; then
            warn "$CLIENT_DIR does not match sources.lock.json: $why"
            exit 1
        fi
        warn "$CLIENT_DIR does not match its pin ($why); building the checkout as it is"
    fi
    say "client: xodus-cli, xodus-service"
    # A system AWS-LC (libcrypto-awslc, in /usr/lib/aws-lc) is adopted by
    # aws-lc-sys, whose link path then shadows OpenSSL's libcrypto for
    # openssl-sys and the link fails. Build AWS-LC from source; same reason as
    # in packaging/aur/ferestre-client/PKGBUILD.
    AWS_LC_SYS_USE_SYSTEM=0 \
    cargo build --locked --release --manifest-path "$CLIENT_DIR/Cargo.toml" \
        -p xodus-cli -p xodus-service
fi

echo
say "built"
for f in target/release/ferestre target/release/ferestre-gui; do
    echo "   $REPO_DIR/$f"
done
if [ "$CLIENT" -eq 1 ]; then
    for f in xodus-cli xodus-service; do
        echo "   $REPO_DIR/third_party/xodus-cli/target/release/$f"
    done
fi
