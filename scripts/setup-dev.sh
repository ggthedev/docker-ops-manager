#!/usr/bin/env bash
#
# One-time setup for a clone (or worktree) of docker-ops-manager.
#
# Switches on the versioned git hooks in .githooks/ and reports which of the
# tools the checks need are installed. Safe to run again at any time.
#
# Usage: scripts/setup-dev.sh

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT" || exit 1

if ! git rev-parse --git-dir >/dev/null 2>&1; then
    echo "setup-dev: not a git checkout; nothing to do" >&2
    exit 1
fi

git config core.hooksPath .githooks
chmod +x .githooks/* scripts/*.sh tests/contract/run.sh tests/contract/stub/* 2>/dev/null || true
echo "git hooks: on (core.hooksPath=.githooks)"

missing=0
report() {
    local name="$1" why="$2" version
    if command -v "$name" >/dev/null 2>&1; then
        if [[ "$name" == "shellcheck" ]]; then
            version=$(shellcheck --version | awk '/^version:/ { print $2 }')
        else
            version=$("$name" --version 2>/dev/null | head -1)
        fi
        printf '  ok       %-11s %s\n' "$name" "$version"
    else
        printf '  MISSING  %-11s %s\n' "$name" "$why"
        missing=$((missing + 1))
    fi
}

echo "tools:"
if [[ "${BASH_VERSINFO[0]}" -ge 4 ]]; then
    printf '  ok       %-11s %s\n' bash "$BASH_VERSION"
else
    printf '  MISSING  %-11s %s\n' bash "found $BASH_VERSION; docker-ops.sh needs bash 4 or newer (macOS: brew install bash)"
    missing=$((missing + 1))
fi
report jq         "needed by docker-ops.sh for its state file"
report yq         "needed by docker-ops.sh to read Compose files (mikefarah yq v4)"
report shellcheck "needed by scripts/check.sh; the baseline is for version $(tr -d '[:space:]' < tests/baseline/shellcheck.version)"
report docker     "needed by scripts/check.sh full"
if command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1; then
    printf '  ok       %-11s %s\n' timeout "found"
else
    printf '  MISSING  %-11s %s\n' timeout "needed by docker-ops.sh (macOS: brew install coreutils)"
    missing=$((missing + 1))
fi

echo
if [[ $missing -eq 0 ]]; then
    echo "Ready. Run scripts/check.sh fast before each commit; the pre-commit hook does it for you."
else
    echo "$missing tools missing. scripts/check.sh will warn or fail until they are installed."
fi
