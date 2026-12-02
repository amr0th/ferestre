#!/bin/bash
# Run Ferestre's test suites, as described in docs/TESTING.md.
#
#   ./run-tests.sh                 rust, recipes, python, tools
#   ./run-tests.sh --lint          also cargo fmt --check and clippy -D warnings
#   ./run-tests.sh --gui           also the GUI tests (Xvfb + private D-Bus)
#   ./run-tests.sh --all           everything above
#   ./run-tests.sh --only python,recipes
#   ./run-tests.sh -k test_source_pins      one Python test file (tests/<name>.py)
#
# Stages: fmt, clippy, rust, recipes, python, tools, gui.
#
# Nothing here touches a game, the network, the real keyring or your desktop:
# the Python tests use stand-ins and throwaway homes, and the GUI tests run on
# their own Xvfb display and session bus (tests/run_gui_ci.py). Everything runs
# under nice/ionice so the machine stays usable. Every stage runs even after
# one fails; the summary at the end lists what failed and the exit code is
# non-zero if anything did.

set -uo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
STAGES=(rust recipes python tools)
ONLY_PY=

usage() { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case $1 in
        --lint) STAGES=(fmt clippy "${STAGES[@]}") ;;
        --gui) STAGES+=(gui) ;;
        --all) STAGES=(fmt clippy rust recipes python tools gui) ;;
        --only)
            [ $# -ge 2 ] || { echo "!! --only needs a list" >&2; exit 2; }
            IFS=, read -r -a STAGES <<< "$2"; shift ;;
        -k)
            [ $# -ge 2 ] || { echo "!! -k needs a test name" >&2; exit 2; }
            ONLY_PY=${2%.py}; STAGES=(python); shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "!! unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

for s in "${STAGES[@]}"; do
    case $s in
        fmt|clippy|rust|recipes|python|tools|gui) ;;
        *) echo "!! unknown stage: $s (fmt, clippy, rust, recipes, python, tools, gui)" >&2; exit 2 ;;
    esac
done

say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*" >&2; }

[ -d "$HOME/.cargo/bin" ] && PATH=$HOME/.cargo/bin:$PATH
cd "$REPO_DIR" || exit 1

# Low priority for everything this starts.
renice -n 10 $$ >/dev/null 2>&1 || true
command -v ionice >/dev/null && ionice -c 3 -p $$ >/dev/null 2>&1 || true

PASSED=()
FAILED=()
SKIPPED=()

run() {
    local name=$1; shift
    say "$name"
    if "$@"; then PASSED+=("$name"); else FAILED+=("$name"); fi
}

need() {
    local stage=$1; shift
    for tool in "$@"; do
        if ! command -v "$tool" >/dev/null; then
            warn "$stage: $tool is not installed; skipped (./setup-dev.sh)"
            SKIPPED+=("$stage")
            return 1
        fi
    done
}

has() { local s; for s in "${STAGES[@]}"; do [ "$s" = "$1" ] && return 0; done; return 1; }

# The Python and GUI tests drive the built debug binaries.
build_debug() {
    cargo build --locked -p ferestre-cli -p ferestre-gui
}

# shellcheck disable=SC2329  # called through run
python_tests() {
    local status=0 t
    local files=()
    if [ -n "$ONLY_PY" ]; then
        files=("tests/$ONLY_PY.py")
        [ -f "${files[0]}" ] || { warn "tests/$ONLY_PY.py does not exist"; return 1; }
    else
        files=(tests/test_*.py)
    fi
    for t in "${files[@]}"; do
        printf '\033[2m-- %s\033[0m\n' "$t"
        python3 "$t" || { status=1; FAILED_PY+=("$t"); }
    done
    return "$status"
}

# shellcheck disable=SC2329  # called through run
recipe_tests() {
    local status=0
    python3 titles/validate.py || status=1
    python3 titles/test_validate.py || status=1
    python3 .github/scripts/gen-compatibility.py --check || status=1
    scripts/check-sources.sh || status=1
    return "$status"
}

FAILED_PY=()

if has fmt && need fmt cargo; then
    run fmt cargo fmt --all --check
fi
if has clippy && need clippy cargo; then
    run clippy cargo clippy --locked --workspace --all-targets -- -D warnings
fi
if has rust && need rust cargo; then
    run rust cargo test --locked --workspace
fi
if has recipes && need recipes python3; then
    run recipes recipe_tests
fi
if has python && need python cargo python3; then
    if build_debug; then
        run python python_tests
    else
        warn "debug build failed; python tests not run"
        FAILED+=(python)
    fi
fi
if has tools && need tools python3; then
    run tools python3 -m unittest discover -s tools -p 'test_*.py'
fi
if has gui && need gui cargo python3 xvfb-run dbus-run-session; then
    if build_debug; then
        run gui python3 tests/run_gui_ci.py
    else
        warn "debug build failed; GUI tests not run"
        FAILED+=(gui)
    fi
fi

say "summary"
[ ${#PASSED[@]} -gt 0 ] && printf '\033[32m   passed:  %s\033[0m\n' "${PASSED[*]}"
[ ${#SKIPPED[@]} -gt 0 ] && printf '\033[33m   skipped: %s\033[0m\n' "${SKIPPED[*]}"
if [ ${#FAILED[@]} -gt 0 ]; then
    printf '\033[31m   failed:  %s\033[0m\n' "${FAILED[*]}"
    for t in "${FAILED_PY[@]}"; do printf '\033[31m            %s\033[0m\n' "$t"; done
    exit 1
fi
[ ${#SKIPPED[@]} -gt 0 ] && exit 1
exit 0
