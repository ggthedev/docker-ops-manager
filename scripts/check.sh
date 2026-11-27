#!/usr/bin/env bash
#
# The one gate for docker-ops-manager. People, AI coding tools, git hooks and
# CI all run this same script, so "it passed" means the same thing everywhere.
#
# Usage:
#   scripts/check.sh fast    no Docker needed; run before every commit
#   scripts/check.sh full    fast, then the checks that need a Docker daemon;
#                            run before every push
#
# What `fast` checks:
#   syntax         bash -n on every shell script
#   guard-lint     shellcheck on the guardrail scripts themselves: 0 findings
#   lint-ratchet   shellcheck warnings in the tool (`shellcheck
#                  --severity=warning`, one file at a time): may not rise
#                  above tests/baseline/shellcheck-warnings.count
#   rules          scripts/invariants.sh (I1 to I8) against the known-failing
#                  list in tests/baseline/xfail.txt
#   contract       tests/contract/run.sh (runs against a docker stub)
#   test-count     number of tests may not fall below tests/baseline/test-count
#   pointers       CLAUDE.md, GEMINI.md and .github/copilot-instructions.md
#                  contain only a pointer to AGENTS.md
#   hooks          warns if this clone has not switched the git hooks on
#   agent-log      warns if a tool has commits here but no session log
#
# What `full` adds:
#   smoke          tests/smoke.sh with isolated state
#   scenarios      tests/scenarios.sh, once it exists (plan Phase 1)
#
# The known-failing list is strict in both directions: a new violation fails,
# and so does a listed violation that no longer occurs, until its line is
# removed. That keeps the list an exact record of what is still broken.
#
# Exit codes: 0 pass (warnings allowed), 1 a check failed, 2 usage or setup error.

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT" || exit 2

LEVEL="${1:-}"
case "$LEVEL" in
    fast|full) ;;
    *) echo "usage: scripts/check.sh fast|full" >&2; exit 2 ;;
esac

BASELINE_DIR="tests/baseline"
XFAIL_FILE="$BASELINE_DIR/xfail.txt"
IN_CI=false
[[ "${CI:-}" == "true" ]] && IN_CI=true

TMP=$(mktemp -d "${TMPDIR:-/tmp}/dopsx-check.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT

JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)

failures=0
warnings=0

ok()   { printf '  ok    %-13s %s\n' "$1" "$2"; }
bad()  { printf '  FAIL  %-13s %s\n' "$1" "$2"; failures=$((failures + 1)); }
warn() { printf '  warn  %-13s %s\n' "$1" "$2"; warnings=$((warnings + 1)); }
note() { printf '        %-13s %s\n' "" "$1"; }

# A missing tool is a warning on a developer machine and a failure in CI,
# where the workflow is responsible for installing it.
missing_tool() {
    if $IN_CI; then bad "$1" "$2"; else warn "$1" "$2"; fi
}

baseline() { tr -d '[:space:]' < "$BASELINE_DIR/$1"; }

# ---------------------------------------------------------------------------
# File sets
# ---------------------------------------------------------------------------
shopt -s nullglob
TOOL_FILES=(docker-ops.sh lib/*.sh operations/*.sh tests/*.sh)
GUARD_FILES=(scripts/*.sh .githooks/* .github/scripts/*.sh tests/contract/run.sh tests/contract/stub/*)
shopt -u nullglob

# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------

check_syntax() {
    local file broken=0 count=0
    for file in "${TOOL_FILES[@]}" "${GUARD_FILES[@]}"; do
        count=$((count + 1))
        if ! bash -n "$file" 2> "$TMP/syntax.err"; then
            broken=$((broken + 1))
            note "$file: $(head -1 "$TMP/syntax.err")"
        fi
    done
    if [[ $broken -eq 0 ]]; then
        ok syntax "$count scripts parse"
    else
        bad syntax "$broken of $count scripts do not parse"
    fi
}

shellcheck_version() {
    shellcheck --version | awk '/^version:/ { print $2 }'
}

count_findings() {
    shellcheck -x --severity=warning -f gcc "$@" 2>/dev/null | grep -c . || true
}

check_guard_lint() {
    if ! command -v shellcheck >/dev/null 2>&1; then
        missing_tool guard-lint "shellcheck is not installed"
        return
    fi
    local findings
    findings=$(count_findings "${GUARD_FILES[@]}")
    if [[ "$findings" == "0" ]]; then
        ok guard-lint "${#GUARD_FILES[@]} guardrail scripts, 0 findings"
    else
        bad guard-lint "$findings findings in the guardrail scripts"
        shellcheck -x --severity=warning -f gcc "${GUARD_FILES[@]}" 2>/dev/null | head -10 | while IFS= read -r line; do note "$line"; done
    fi
}

# Linting 12k lines takes about half a minute in one process, so the tool's
# files are linted one per process, in parallel, each writing its own result
# file. Started in the background by the runner; collected by
# check_lint_ratchet. The count is the same as a single run, because each
# file is analysed independently of the others.
lint_one_file() {
    shellcheck --severity=warning -f gcc "$1" > "$TMP/lint/$(printf '%s' "$1" | tr '/' '_').out" 2>/dev/null
    return 0
}

start_tool_lint() {
    command -v shellcheck >/dev/null 2>&1 || return 0
    mkdir -p "$TMP/lint"
    export TMP
    export -f lint_one_file
    printf '%s\0' "${TOOL_FILES[@]}" | xargs -0 -n 1 -P "$JOBS" bash -c 'lint_one_file "$1"' _
    return 0
}

check_lint_ratchet() {
    if ! command -v shellcheck >/dev/null 2>&1; then
        missing_tool lint-ratchet "shellcheck is not installed"
        return
    fi
    wait "$LINT_PID" 2>/dev/null
    local limit pinned actual findings
    limit=$(baseline shellcheck-warnings.count)
    pinned=$(baseline shellcheck.version)
    actual=$(shellcheck_version)
    findings=$(cat "$TMP"/lint/*.out 2>/dev/null | grep -c . || true)

    if [[ "$actual" != "$pinned" ]]; then
        # Different shellcheck versions count differently, so the number is
        # only binding on the pinned version. CI installs that version.
        if $IN_CI; then
            bad lint-ratchet "shellcheck $actual, but the baseline was taken with $pinned"
        else
            warn lint-ratchet "$findings warnings with shellcheck $actual; baseline $limit is for $pinned, not compared"
        fi
        return
    fi

    if [[ "$findings" -gt "$limit" ]]; then
        bad lint-ratchet "$findings warnings, baseline is $limit"
        note "new warnings are not allowed; fix them instead of raising the baseline"
    elif [[ "$findings" -lt "$limit" ]]; then
        ok lint-ratchet "$findings warnings, baseline is $limit"
        note "lower $BASELINE_DIR/shellcheck-warnings.count to $findings to lock the gain in"
    else
        ok lint-ratchet "$findings warnings, baseline is $limit"
    fi
}

check_rules() {
    if ! bash scripts/invariants.sh > "$TMP/violations.tsv" 2> "$TMP/invariants.err"; then
        bad rules "scripts/invariants.sh could not run: $(head -1 "$TMP/invariants.err")"
        return
    fi

    cut -f1,2 "$TMP/violations.tsv" | LC_ALL=C sort -u > "$TMP/found"
    grep -v '^[[:space:]]*#' "$XFAIL_FILE" \
        | awk -F'\t' 'NF >= 2 && $1 != "CONTRACT" { print $1 "\t" $2 }' \
        | LC_ALL=C sort -u > "$TMP/known"

    LC_ALL=C comm -23 "$TMP/found" "$TMP/known" > "$TMP/new"
    LC_ALL=C comm -13 "$TMP/found" "$TMP/known" > "$TMP/stale"

    local new_count stale_count known_count
    new_count=$(grep -c . "$TMP/new" || true)
    stale_count=$(grep -c . "$TMP/stale" || true)
    known_count=$(grep -c . "$TMP/known" || true)

    if [[ "$new_count" == "0" && "$stale_count" == "0" ]]; then
        ok rules "no new violations; $known_count known-failing entries, all still accurate"
        return
    fi
    if [[ "$new_count" != "0" ]]; then
        bad rules "$new_count new rule violations"
        while IFS=$'\t' read -r rule subject; do
            note "$rule  $subject"
            note "      $(awk -F'\t' -v r="$rule" -v s="$subject" '$1 == r && $2 == s { print $3; exit }' "$TMP/violations.tsv")"
        done < "$TMP/new"
    fi
    if [[ "$stale_count" != "0" ]]; then
        bad rules "$stale_count known-failing entries no longer occur; remove them from $XFAIL_FILE"
        while IFS=$'\t' read -r rule subject; do
            note "$rule  $subject"
        done < "$TMP/stale"
    fi
}

start_contract() {
    bash tests/contract/run.sh > "$TMP/contract.out" 2>&1
    echo $? > "$TMP/contract.rc"
}

check_contract() {
    wait "$CONTRACT_PID" 2>/dev/null
    if [[ "$(cat "$TMP/contract.rc" 2>/dev/null)" == "0" ]]; then
        ok contract "$(tail -1 "$TMP/contract.out")"
    elif [[ "$(cat "$TMP/contract.rc" 2>/dev/null)" == "2" ]]; then
        bad contract "the contract harness could not run"
        head -6 "$TMP/contract.out" | while IFS= read -r line; do note "$line"; done
    else
        bad contract "$(tail -1 "$TMP/contract.out")"
        grep -E -A2 '^  (FAIL|XPASS) ' "$TMP/contract.out" | while IFS= read -r line; do note "$line"; done
    fi
}

count_tests() {
    local smoke contract scenarios=0
    smoke=$(grep -cE '^[[:space:]]*run_test_(exit|grep) ' tests/smoke.sh || true)
    contract=$(bash tests/contract/run.sh --list | grep -c . || true)
    if [[ -f tests/scenarios.sh ]]; then
        scenarios=$(bash tests/scenarios.sh --list 2>/dev/null | grep -c . || true)
    fi
    echo "$((smoke + contract + scenarios)) $smoke $contract $scenarios"
}

check_test_count() {
    local total smoke contract scenarios minimum
    read -r total smoke contract scenarios <<< "$(count_tests)"
    minimum=$(baseline test-count)
    if [[ "$total" -lt "$minimum" ]]; then
        bad test-count "$total tests, baseline is $minimum (smoke $smoke, contract $contract, scenarios $scenarios)"
        note "tests may not be removed to make a check pass"
    elif [[ "$total" -gt "$minimum" ]]; then
        ok test-count "$total tests, baseline is $minimum"
        note "raise $BASELINE_DIR/test-count to $total to lock the gain in"
    else
        ok test-count "$total tests (smoke $smoke, contract $contract, scenarios $scenarios)"
    fi
}

# Pointer files exist so each tool finds AGENTS.md. They must contain nothing
# else, or the rules would start to differ between tools.
expected_pointer() {
    case "$1" in
        CLAUDE.md)
            printf '%s\n' \
                'All agent instructions for this repository are in AGENTS.md. Read it before doing anything.' \
                '' \
                '@AGENTS.md'
            ;;
        GEMINI.md)
            printf '%s\n' \
                'All agent instructions for this repository are in AGENTS.md. Read it before doing anything.' \
                '' \
                '@./AGENTS.md'
            ;;
        .github/copilot-instructions.md)
            printf '%s\n' \
                'All agent instructions for this repository are in AGENTS.md at the repository root. Read and follow that file before doing anything.'
            ;;
    esac
}

check_pointers() {
    local file drift=0
    if [[ ! -s AGENTS.md ]]; then
        bad pointers "AGENTS.md is missing or empty"
        return
    fi
    for file in CLAUDE.md GEMINI.md .github/copilot-instructions.md; do
        if [[ ! -f "$file" ]]; then
            drift=$((drift + 1)); note "$file is missing"
        elif ! diff -q <(expected_pointer "$file") "$file" >/dev/null 2>&1; then
            drift=$((drift + 1)); note "$file contains more than the pointer to AGENTS.md; move the content into AGENTS.md"
        fi
    done
    if [[ $drift -eq 0 ]]; then
        ok pointers "AGENTS.md present; 3 pointer files contain only the pointer"
    else
        bad pointers "$drift pointer files are missing or have drifted"
    fi
}

check_hooks() {
    $IN_CI && return
    git rev-parse --git-dir >/dev/null 2>&1 || return
    if [[ "$(git config --get core.hooksPath || true)" == ".githooks" ]]; then
        ok hooks "git hooks are switched on for this clone"
    else
        warn hooks "git hooks are off in this clone; run scripts/setup-dev.sh"
    fi
}

check_agent_log() {
    git rev-parse --git-dir >/dev/null 2>&1 || return
    local base agent tool model missing=0
    base=$(baseline policy-base)
    git cat-file -e "$base^{commit}" 2>/dev/null || return
    while IFS= read -r agent; do
        agent="${agent%% *}"
        [[ -z "$agent" || "$agent" == "human" ]] && continue
        tool="${agent%%/*}"
        model="${agent#*/}"
        if ! compgen -G "docs/agent-log/*_${tool}_${model}.md" >/dev/null; then
            missing=$((missing + 1))
            note "$agent has commits on this branch but no docs/agent-log/*_${tool}_${model}.md"
        fi
    done < <(git log --format='%(trailers:key=Agent,valueonly)' "$base..HEAD" 2>/dev/null | grep . | LC_ALL=C sort -u)
    if [[ $missing -eq 0 ]]; then
        ok agent-log "every tool with commits here has a session log"
    else
        warn agent-log "$missing tools have commits but no session log"
    fi
}

docker_reachable() {
    command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1
}

# Runs the smoke suite with its state in a temp directory, and with a `ps`
# stand-in first on PATH so the tool's process sweep (known violation I4)
# cannot see the developer's processes.
check_smoke() {
    local state="$TMP/smoke-state" shim="$TMP/shim"
    mkdir -p "$state/logs" "$shim"
    cp tests/contract/stub/ps "$shim/ps"
    if PATH="$shim:$PATH" \
        DOCKER_OPS_CONFIG_DIR="$state" \
        DOCKER_OPS_LOG_DIR="$state/logs" \
        DOCKER_OPS_STATE_FILE="$state/state.json" \
        DOCKER_OPS_CONFIG_FILE="$state/config.json" \
        SMOKE_SKIP_DOCKER_CHECK=1 \
        bash tests/smoke.sh > "$TMP/smoke.out" 2>&1; then
        ok smoke "$(grep -E '^Summary:' "$TMP/smoke.out" | tail -1)"
    else
        bad smoke "$(grep -E '^Summary:' "$TMP/smoke.out" | tail -1)"
        grep -E '^  FAIL' "$TMP/smoke.out" | head -10 | while IFS= read -r line; do note "$line"; done
    fi
}

check_scenarios() {
    if [[ ! -f tests/scenarios.sh ]]; then
        note "scenarios: tests/scenarios.sh does not exist yet (plan Phase 1)"
        return
    fi
    if bash tests/scenarios.sh > "$TMP/scenarios.out" 2>&1; then
        ok scenarios "$(tail -1 "$TMP/scenarios.out")"
    else
        bad scenarios "$(tail -1 "$TMP/scenarios.out")"
    fi
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------

echo "check ($LEVEL)"

# The two slow checks run in the background while the quick ones report.
start_tool_lint &
LINT_PID=$!
start_contract &
CONTRACT_PID=$!

check_syntax
check_guard_lint
check_lint_ratchet
check_rules
check_contract
check_test_count
check_pointers
check_hooks
check_agent_log

if [[ "$LEVEL" == "full" ]]; then
    if docker_reachable; then
        check_smoke
        check_scenarios
    elif $IN_CI && [[ "$(uname -s)" == "Linux" ]]; then
        bad docker "no Docker daemon reachable in CI"
    else
        warn docker "no Docker daemon reachable; smoke and scenarios were NOT run"
    fi
fi

if [[ $failures -gt 0 ]]; then
    echo "RESULT: FAIL ($failures failed, $warnings warnings)"
    exit 1
fi
echo "RESULT: PASS ($warnings warnings)"
exit 0
