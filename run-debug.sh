#!/bin/bash
# Build the debug version of Ferestre and run it from this checkout.
#
#   ./run-debug.sh                     build, then open the window (ferestre-gui)
#   ./run-debug.sh cli doctor          build, then run `ferestre doctor`
#   ./run-debug.sh cli run <id> ...    any ferestre command and its arguments
#   ./run-debug.sh --no-build ...      skip the build, run what is in target/debug
#   ./run-debug.sh --same-id ...       use the real application id (see below)
#
# Runs target/debug/ferestre(-gui) with RUST_BACKTRACE=1. Run from a checkout,
# the launcher finds scripts/ and titles/ here, and the Xbox client in
# third_party/xodus-cli/target/release (./build-release.sh builds it). `cli env`
# shows every path it resolved.
#
# The window runs as io.github.amr0th.ferestre.Debug, so it opens beside an
# installed Ferestre instead of raising that one's window (GTK lets one
# instance own an application id). Settings, library and games are the same
# ones the installed version uses. --same-id keeps the real id.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
BUILD=1
SAME_ID=0

usage() { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case $1 in
        --no-build) BUILD=0; shift ;;
        --same-id) SAME_ID=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) break ;;
    esac
done

MODE=gui
if [ "${1:-}" = cli ]; then
    MODE=cli
    shift
    [ $# -gt 0 ] || set -- --help
fi

say() { printf '\033[1m:: %s\033[0m\n' "$*" >&2; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }

[ -d "$HOME/.cargo/bin" ] && PATH=$HOME/.cargo/bin:$PATH
cd "$REPO_DIR"

if [ "$BUILD" -eq 1 ]; then
    command -v cargo >/dev/null || { warn "cargo is not on PATH; run ./setup-dev.sh"; exit 1; }
    say "cargo build (debug)"
    cargo build --locked -p ferestre-cli -p ferestre-gui
fi

export RUST_BACKTRACE=${RUST_BACKTRACE:-1}

if [ "$MODE" = cli ]; then
    BIN=target/debug/ferestre
    [ -x "$BIN" ] || { warn "$BIN is missing; run without --no-build"; exit 1; }
    exec "$BIN" "$@"
fi

BIN=target/debug/ferestre-gui
[ -x "$BIN" ] || { warn "$BIN is missing; run without --no-build"; exit 1; }
if [ "$SAME_ID" -eq 0 ]; then
    export FERESTRE_APPLICATION_ID=${FERESTRE_APPLICATION_ID:-io.github.amr0th.ferestre.Debug}
fi
[ -x third_party/xodus-cli/target/release/xodus-cli ] || command -v xodus-cli >/dev/null \
    || warn "no Xbox client found: sign-in and downloads need ./build-release.sh (or XODUS_CLI_DIR)"
say "ferestre-gui (debug${FERESTRE_APPLICATION_ID:+, $FERESTRE_APPLICATION_ID})"
exec "$BIN" "$@"
