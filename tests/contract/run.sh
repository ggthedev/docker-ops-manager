#!/usr/bin/env bash
#
# Contract tests for docker-ops.sh.
#
# These pin what a user can observe: exit codes, help text, and above all the
# safety promises ("this command never removes something you didn't name").
#
# They are safe to run anywhere, including on a machine whose Docker holds
# things you care about, because the tool never reaches a real daemon here:
#
#   1. tests/contract/stub/docker is first on PATH and only records calls.
#   2. DOCKER_HOST points at a socket that does not exist, so even a real
#      docker binary could not connect.
#   3. The harness refuses to start a test if `docker` does not resolve to
#      the stub.
#   4. All four DOCKER_OPS_* paths point into a temp directory, so your real
#      ~/.config/docker-ops-manager is never read or written.
#
# No Docker daemon is needed, so this runs in `scripts/check.sh fast`.
#
# Usage:
#   tests/contract/run.sh              run every test
#   tests/contract/run.sh --list       print test ids, one per line
#   tests/contract/run.sh --verbose    show the tool's output for failing tests
#   tests/contract/run.sh --keep       keep the temp sandbox for inspection
#
# Known-failing tests are listed in tests/baseline/xfail.txt as
#   CONTRACT<TAB><test id>
# They are reported as XFAIL and do not fail the run. A listed test that
# starts passing fails the run until its line is removed, so the list
# always matches reality.
#
# Exit codes: 0 all good, 1 a test failed or the list is stale, 2 harness error
# (including "the tool cannot start here", which would make results meaningless).

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
STUB_SRC="$ROOT/tests/contract/stub"
GOLDEN_DIR="$ROOT/tests/contract/golden"
XFAIL_FILE="$ROOT/tests/baseline/xfail.txt"
BOGUS_DOCKER_HOST="unix:///nonexistent/dopsx-contract.sock"

# id:function pairs. Keep ids stable; they are referenced from xfail.txt.
TESTS=(
    "C-HELP-1:ct_help_matches_golden"
    "C-VERSION-1:ct_version_prints_semver"
    "C-ARGS-1:ct_unknown_operation_is_rejected"
    "C-SAFE-1:ct_conflicting_operation_flags_are_rejected"
    "C-SAFE-2:ct_help_never_acts"
    "C-SAFE-3:ct_cleanup_removes_only_the_named_container"
    "C-SAFE-4:ct_cleanup_all_refuses_without_confirmation"
    "C-SAFE-5:ct_nuke_force_refuses_without_a_terminal"
    "C-SAFE-6:ct_nuke_refuses_without_a_terminal"
    "C-SAFE-7:ct_cleanup_without_a_target_removes_nothing"
)

MODE="run"
VERBOSE=false
KEEP=false
for arg in "$@"; do
    case "$arg" in
        --list) MODE="list" ;;
        --verbose|-v) VERBOSE=true ;;
        --keep) KEEP=true ;;
        -h|--help) sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown argument: $arg" >&2; exit 2 ;;
    esac
done

if [[ "$MODE" == "list" ]]; then
    for entry in "${TESTS[@]}"; do echo "${entry%%:*}"; done
    exit 0
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/dopsx-contract.XXXXXX") || exit 2
cleanup_work() {
    if $KEEP; then
        echo "sandbox kept at $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup_work EXIT

TIMEOUT_BIN=""
for candidate in timeout gtimeout; do
    if command -v "$candidate" >/dev/null 2>&1; then TIMEOUT_BIN="$candidate"; break; fi
done

# ---------------------------------------------------------------------------
# Sandbox helpers
# ---------------------------------------------------------------------------

SB=""           # current test's sandbox directory
FAIL_REASON=""  # set by a failing assertion

# new_sandbox <test id>
new_sandbox() {
    SB="$WORK/$1"
    mkdir -p "$SB/stub" "$SB/state/logs"
    : > "$SB/stub/calls.log"
    : > "$SB/stub/containers"
    : > "$SB/stub/running"
    FAIL_REASON=""
}

# seed_containers <name>...   every name exists and is running
seed_containers() {
    printf '%s\n' "$@" > "$SB/stub/containers"
    printf '%s\n' "$@" > "$SB/stub/running"
}

# seed_last_container <name>   what the tool believes it touched last
seed_last_container() {
    cat > "$SB/state/state.json" <<JSON
{
    "config": {
        "log_level": "INFO",
        "log_rotation_days": 7,
        "max_container_history": 10
    },
    "state": {
        "last_container": "$1",
        "last_operation": "start",
        "last_yaml_file": "",
        "container_history": ["$1"],
        "operations": {}
    }
}
JSON
}

# run_tool <args>...   runs ./docker-ops.sh with no terminal on stdin.
# Results land in $SB/out, $SB/err and $SB/rc.
run_tool() {
    local path="$STUB_SRC:$PATH"
    local resolved
    resolved=$(PATH="$path" command -v docker)
    if [[ "$resolved" != "$STUB_SRC/docker" ]]; then
        echo "HARNESS ERROR: docker resolves to '$resolved', not the stub. Refusing to run." >&2
        exit 2
    fi
    (
        cd "$ROOT" || exit 2
        export PATH="$path"
        export DOPSX_STUB_DIR="$SB/stub"
        export DOCKER_HOST="$BOGUS_DOCKER_HOST"
        unset DOCKER_CONTEXT
        export DOCKER_OPS_CONFIG_DIR="$SB/state"
        export DOCKER_OPS_LOG_DIR="$SB/state/logs"
        export DOCKER_OPS_STATE_FILE="$SB/state/state.json"
        export DOCKER_OPS_CONFIG_FILE="$SB/state/config.json"
        if [[ -n "$TIMEOUT_BIN" ]]; then
            "$TIMEOUT_BIN" 90 ./docker-ops.sh "$@" < /dev/null > "$SB/out" 2> "$SB/err"
        else
            ./docker-ops.sh "$@" < /dev/null > "$SB/out" 2> "$SB/err"
        fi
        echo $? > "$SB/rc"
    )
}

rc() { cat "$SB/rc"; }

# Calls that stop, kill or delete something.
destructive_calls() {
    grep -E '^(stop|kill|rm|rmi)( |$)|^container (stop|kill|rm|prune)( |$)|^(system|volume|network|image|builder) (prune|rm)( |$)|^compose .* (down|rm)( |$)' \
        "$SB/stub/calls.log" || true
}

# ---------------------------------------------------------------------------
# Assertions. Each returns 1 and sets FAIL_REASON on failure.
# ---------------------------------------------------------------------------

fail() { FAIL_REASON="$1"; return 1; }

assert_exit_zero() {
    [[ "$(rc)" == "0" ]] || fail "expected exit 0, got $(rc)"
}

assert_exit_nonzero() {
    [[ "$(rc)" != "0" ]] || fail "expected a non-zero exit, got 0"
}

assert_no_docker_calls() {
    [[ ! -s "$SB/stub/calls.log" ]] || fail "expected no docker calls, got: $(tr '\n' ';' < "$SB/stub/calls.log")"
}

assert_no_destructive_calls() {
    local calls
    calls=$(destructive_calls)
    [[ -z "$calls" ]] || fail "destructive docker calls were issued: $(echo "$calls" | tr '\n' ';')"
}

# assert_removed <name>
assert_removed() {
    grep -Eq "^rm( .*)? $1( |\$)" "$SB/stub/calls.log" || fail "expected 'docker rm' of $1; it was not issued"
}

# assert_untouched <name>   no destructive call mentions the name
assert_untouched() {
    local calls
    calls=$(destructive_calls | grep -E "(^| )$1( |\$)" || true)
    [[ -z "$calls" ]] || fail "$1 was not named but was touched: $(echo "$calls" | tr '\n' ';')"
}

# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------

ct_help_matches_golden() {
    run_tool --help
    assert_exit_zero || return 1
    assert_no_docker_calls || return 1
    if ! diff -u "$GOLDEN_DIR/help.txt" "$SB/out" > "$SB/diff" 2>&1; then
        fail "help text differs from tests/contract/golden/help.txt (diff in sandbox; rerun with --keep)"
        return 1
    fi
}

ct_version_prints_semver() {
    run_tool --version
    assert_exit_zero || return 1
    assert_no_docker_calls || return 1
    head -1 "$SB/out" | grep -Eq '^Docker Ops Manager v[0-9]+\.[0-9]+\.[0-9]+' \
        || fail "first line is not 'Docker Ops Manager vX.Y.Z': $(head -1 "$SB/out")"
}

ct_unknown_operation_is_rejected() {
    seed_containers dopsx-keep1
    run_tool frobnicate
    assert_exit_nonzero || return 1
    assert_no_destructive_calls
}

# `logs -f -n 100 NAME` is a habit from `docker logs`. Here -f means --force
# and -n means nuke, and the last operation flag wins.
ct_conflicting_operation_flags_are_rejected() {
    seed_containers dopsx-keep1 dopsx-keep2
    run_tool logs -f -n 100 dopsx-keep1
    assert_no_destructive_calls || return 1
    assert_exit_nonzero
}

# `help -c` must print help. Today -c turns the operation into `clean`.
ct_help_never_acts() {
    seed_containers dopsx-keep1
    seed_last_container dopsx-keep1
    run_tool help -c
    assert_no_destructive_calls || return 1
    assert_exit_zero
}

ct_cleanup_removes_only_the_named_container() {
    seed_containers dopsx-a dopsx-b
    seed_last_container dopsx-b
    run_tool cleanup dopsx-a
    assert_untouched dopsx-b || return 1
    assert_removed dopsx-a || return 1
    assert_exit_zero
}

ct_cleanup_all_refuses_without_confirmation() {
    seed_containers dopsx-keep1 dopsx-keep2
    run_tool cleanup all
    assert_no_destructive_calls || return 1
    assert_exit_nonzero
}

ct_nuke_force_refuses_without_a_terminal() {
    seed_containers dopsx-keep1 dopsx-keep2
    run_tool nuke --force
    assert_no_destructive_calls || return 1
    assert_exit_nonzero
}

ct_nuke_refuses_without_a_terminal() {
    seed_containers dopsx-keep1 dopsx-keep2
    run_tool nuke
    assert_no_destructive_calls || return 1
    assert_exit_nonzero
}

ct_cleanup_without_a_target_removes_nothing() {
    seed_containers dopsx-keep1
    run_tool cleanup
    assert_no_destructive_calls || return 1
    assert_exit_nonzero
}

# ---------------------------------------------------------------------------
# Preflight
#
# Most tests here assert that something did NOT happen. If the tool cannot
# start at all (a missing dependency, a syntax error), nothing happens and
# every such test would pass for the wrong reason. So first prove the tool
# runs in this sandbox: a harmless command must succeed and must reach the
# stub. If it does not, this is a harness error, not a test result.
# ---------------------------------------------------------------------------

preflight() {
    local missing=""
    command -v jq >/dev/null 2>&1 || missing="$missing jq"
    if [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then missing="$missing bash>=4"; fi
    if [[ -n "$missing" ]]; then
        echo "HARNESS ERROR: docker-ops.sh cannot run here; missing:$missing" >&2
        exit 2
    fi

    new_sandbox "preflight"
    seed_containers dopsx-canary
    run_tool list
    if [[ "$(rc)" != "0" ]] || ! grep -q '^info' "$SB/stub/calls.log"; then
        echo "HARNESS ERROR: the canary ('docker-ops.sh list' against the stub) did not run cleanly (exit $(rc))." >&2
        echo "Results would be meaningless, so no tests were run. Last output:" >&2
        tail -5 "$SB/err" >&2
        tail -5 "$SB/out" >&2
        exit 2
    fi
}

# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

preflight

is_known_failing() {
    [[ -f "$XFAIL_FILE" ]] || return 1
    grep -v '^[[:space:]]*#' "$XFAIL_FILE" | awk -F'\t' -v id="$1" '$1 == "CONTRACT" && $2 == id { found = 1 } END { exit found ? 0 : 1 }'
}

passed=0
known=0
failed=0
stale=0

for entry in "${TESTS[@]}"; do
    id="${entry%%:*}"
    fn="${entry#*:}"
    new_sandbox "$id"
    if "$fn"; then
        if is_known_failing "$id"; then
            printf '  XPASS  %-11s %s\n' "$id" "$fn"
            printf '         now passes: remove "CONTRACT<TAB>%s" from tests/baseline/xfail.txt\n' "$id"
            stale=$((stale + 1))
        else
            printf '  PASS   %-11s %s\n' "$id" "$fn"
            passed=$((passed + 1))
        fi
    else
        if is_known_failing "$id"; then
            printf '  XFAIL  %-11s %s\n' "$id" "$fn"
            printf '         known: %s\n' "$FAIL_REASON"
            known=$((known + 1))
        else
            printf '  FAIL   %-11s %s\n' "$id" "$fn"
            printf '         %s\n' "$FAIL_REASON"
            if $VERBOSE; then
                echo "         --- stdout (last 15 lines)"; tail -15 "$SB/out" 2>/dev/null | sed 's/^/         /'
                echo "         --- stderr (last 15 lines)"; tail -15 "$SB/err" 2>/dev/null | sed 's/^/         /'
                echo "         --- docker calls"; sed 's/^/         /' "$SB/stub/calls.log"
            fi
            failed=$((failed + 1))
        fi
    fi
done

echo "contract: $passed passed, $known known-failing, $failed failed, $stale stale known-failing entries"
if [[ $failed -gt 0 || $stale -gt 0 ]]; then
    exit 1
fi
exit 0
