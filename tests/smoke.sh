#!/usr/bin/env bash
#
# smoke.sh — Docker Ops Manager smoke test.
#
# Purpose:
#   Thin, dependency-free regression gate. Exercises a handful of the most
#   basic operations against the main script. Designed to be extended as
#   later chunks land bug fixes (multi-container, exit codes, etc.).
#
# Usage:
#   bash docker-ops-manager/tests/smoke.sh
#
# Environment overrides:
#   DOCKER_OPS_BIN   Path to the main script. Defaults to the sibling
#                    `docker-manager.sh` (chunk 0). After chunk 1 renames
#                    to docker-ops.sh, this fallback flips automatically
#                    if the new file exists.
#
# Exit codes:
#   0   All tests passed.
#   1   At least one test failed.
#   2   Pre-flight failure (main script missing/not executable).

set -uo pipefail

# -----------------------------------------------------------------------------
# Paths & target resolution
# -----------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Resolve target script: explicit override → docker-ops.sh (post chunk 1) →
# docker-manager.sh (pre chunk 1).
if [[ -n "${DOCKER_OPS_BIN:-}" ]]; then
    MAIN_SCRIPT="$DOCKER_OPS_BIN"
elif [[ -x "$REPO_DIR/docker-ops.sh" ]]; then
    MAIN_SCRIPT="$REPO_DIR/docker-ops.sh"
elif [[ -x "$REPO_DIR/docker-manager.sh" ]]; then
    MAIN_SCRIPT="$REPO_DIR/docker-manager.sh"
else
    echo "ERROR: cannot locate main script (looked for docker-ops.sh, docker-manager.sh)"
    echo "       set DOCKER_OPS_BIN to override"
    exit 2
fi

# -----------------------------------------------------------------------------
# Docker liveness check
#
# Set SMOKE_SKIP_DOCKER_CHECK=1 to skip (e.g. in CI where Docker is guaranteed
# present, or for parser-only smoke runs on a machine without Docker).
# Set SMOKE_DOCKER_STRICT=1 to additionally verify with `docker run hello-world`.
# -----------------------------------------------------------------------------
if [[ "${SMOKE_SKIP_DOCKER_CHECK:-0}" != "1" ]]; then
    if [[ -f "$SCRIPT_DIR/ensure-docker.sh" ]]; then
        # shellcheck disable=SC1090,SC1091
        source "$SCRIPT_DIR/ensure-docker.sh"
        if [[ "${SMOKE_DOCKER_STRICT:-0}" == "1" ]]; then
            ensure_docker --strict || {
                echo "WARN: Docker not ready (strict). Some tests may misbehave; continuing."
            }
        else
            ensure_docker || {
                echo "WARN: Docker not ready. Some tests may misbehave; continuing."
            }
        fi
    fi
fi

# -----------------------------------------------------------------------------
# Output helpers
# -----------------------------------------------------------------------------
if [[ -t 1 ]]; then
    RED=$'\033[0;31m'
    GREEN=$'\033[0;32m'
    BLUE=$'\033[0;34m'
    NC=$'\033[0m'
else
    RED='' ; GREEN='' ; BLUE='' ; NC=''
fi

PASSED=0
FAILED=0
RESULTS=()

# -----------------------------------------------------------------------------
# run_test_exit
#   Run a command, assert exit code only.
#   Args: name expected_exit cmd...
# -----------------------------------------------------------------------------
run_test_exit() {
    local name=$1 expected_exit=$2
    shift 2
    local out exit_code

    echo
    echo "${BLUE}=== ${name} ===${NC}"
    echo "  cmd: $*"

    out=$("$@" 2>&1)
    exit_code=$?

    if [[ "$exit_code" -eq "$expected_exit" ]]; then
        echo "${GREEN}  PASS${NC}  exit=${exit_code}"
        PASSED=$((PASSED + 1))
        RESULTS+=("PASS  ${name}")
    else
        echo "${RED}  FAIL${NC}  expected_exit=${expected_exit}  got=${exit_code}"
        echo "$out" | head -10 | sed 's/^/    /'
        FAILED=$((FAILED + 1))
        RESULTS+=("FAIL  ${name}  (exit=${exit_code})")
    fi
}

# -----------------------------------------------------------------------------
# run_test_grep
#   Run a command, assert exit code AND stdout/stderr contains pattern.
#   Args: name expected_exit grep_extended_pattern cmd...
#
#   expected_exit semantics:
#     N >= 0  → exit code must equal N
#     -1      → wildcard, any exit code is acceptable (use when the inner
#               command is expected to fail and you only care about output)
# -----------------------------------------------------------------------------
run_test_grep() {
    local name=$1 expected_exit=$2 pattern=$3
    shift 3
    local out exit_code matched=no exit_ok=no

    echo
    echo "${BLUE}=== ${name} ===${NC}"
    echo "  cmd:     $*"
    echo "  pattern: ${pattern}"

    out=$("$@" 2>&1)
    exit_code=$?

    # Collapse newlines into spaces for the match check so patterns like
    # "a.*b" can span across multiple output lines. The original $out is
    # preserved for the failure diagnostic below — we only flatten for
    # matching, not for display.
    if printf '%s' "$out" | tr '\n' ' ' | grep -qE "$pattern"; then
        matched=yes
    fi

    if [[ "$expected_exit" -lt 0 || "$exit_code" -eq "$expected_exit" ]]; then
        exit_ok=yes
    fi

    if [[ "$exit_ok" == "yes" && "$matched" == "yes" ]]; then
        echo "${GREEN}  PASS${NC}  exit=${exit_code}  pattern matched"
        PASSED=$((PASSED + 1))
        RESULTS+=("PASS  ${name}")
    else
        echo "${RED}  FAIL${NC}  expected_exit=${expected_exit} got=${exit_code}  pattern_match=${matched}"
        echo "$out" | head -10 | sed 's/^/    /'
        FAILED=$((FAILED + 1))
        RESULTS+=("FAIL  ${name}  (exit=${exit_code}, match=${matched})")
    fi
}

# -----------------------------------------------------------------------------
# Pre-flight
# -----------------------------------------------------------------------------
echo "Smoke target : ${MAIN_SCRIPT}"
echo "Repo root    : ${REPO_DIR}"
echo "Bash version : ${BASH_VERSION}"
echo "Docker found : $(command -v docker >/dev/null 2>&1 && docker --version 2>/dev/null || echo NO)"

if [[ ! -x "$MAIN_SCRIPT" ]]; then
    echo "${RED}Main script not executable: ${MAIN_SCRIPT}${NC}"
    exit 2
fi

# -----------------------------------------------------------------------------
# Baseline tests (Chunk 0)
#
# Later chunks extend this section with multi-container, exit-code, and
# generate-then-cleanup roundtrip assertions.
# -----------------------------------------------------------------------------

run_test_grep "help_short_flag"  0 "Usage|USAGE|usage"                       "$MAIN_SCRIPT" -h
run_test_grep "help_operation"   0 "Usage|USAGE|usage"                       "$MAIN_SCRIPT" help
run_test_grep "version_flag"     0 "([0-9]+\\.[0-9]+\\.[0-9]+|[Vv]ersion)"   "$MAIN_SCRIPT" --version
run_test_grep "version_short"    0 "([0-9]+\\.[0-9]+\\.[0-9]+|[Vv]ersion)"   "$MAIN_SCRIPT" -v
run_test_grep "env_operation"    0 "Configuration Directory|Environment Variables" "$MAIN_SCRIPT" env
run_test_exit "list_containers"  0                                            "$MAIN_SCRIPT" list containers

# -----------------------------------------------------------------------------
# Multi-container dispatch (Chunk 3)
#
# These names are intentionally bogus — we don't need real containers to assert
# that the dispatcher iterates over every passed name. Pre-chunk-3:
#   - `status xxxxnope-a xxxxnope-b` would have ignored both names and listed
#     every container on the host instead, so xxxxnope-* names would not
#     appear in output.
#   - `logs xxxxnope-a xxxxnope-b` would have popped xxxxnope-b as a line
#     count, then errored on lines=xxxxnope-b regex, then shown only logs for
#     xxxxnope-a — xxxxnope-b would not appear in output.
# Post-chunk-3, both names must appear in output (regardless of exit code).
# -----------------------------------------------------------------------------

run_test_grep "status_multi_iterates"  0 "xxxxnope-a.*xxxxnope-b|xxxxnope-b.*xxxxnope-a" \
    "$MAIN_SCRIPT" status xxxxnope-a xxxxnope-b
# logs against missing containers returns non-zero from inner show_container_logs;
# the dispatcher itself still completes the loop — we only assert that both
# names appear in output.
run_test_grep "logs_multi_iterates"    -1 "xxxxnope-a.*xxxxnope-b|xxxxnope-b.*xxxxnope-a" \
    "$MAIN_SCRIPT" logs xxxxnope-a xxxxnope-b
# Note: run_test_grep above passes expected_exit=-1 as a sentinel meaning
# "any exit code is fine"; run_test_grep treats negative values as wildcards
# (see helper definition).

# -----------------------------------------------------------------------------
# Argument validation + exit-code propagation (Chunk 4)
# -----------------------------------------------------------------------------

run_test_grep "arg_validation_log_level_rejected"  1  "Invalid value for --log-level" \
    "$MAIN_SCRIPT" --log-level FOO env
run_test_grep "arg_validation_timeout_rejected"    1  "Invalid value for --timeout" \
    "$MAIN_SCRIPT" --timeout abc env
# Exit-code propagation: install against a name with no state record must
# now return non-zero through handle_container_operation -> route_operation
# -> main. Pre-chunk-4 this returned 0 regardless of the inner failure.
run_test_exit "install_fake_returns_nonzero"       1 \
    "$MAIN_SCRIPT" install completely-new-name-that-cannot-possibly-exist

# -----------------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------------
echo
echo "---"
echo "Summary: ${GREEN}${PASSED} passed${NC}, ${RED}${FAILED} failed${NC}, total $((PASSED + FAILED))"
for r in "${RESULTS[@]}"; do echo "  $r"; done

if [[ "$FAILED" -eq 0 ]]; then
    exit 0
else
    exit 1
fi
