#!/usr/bin/env bash
#
# Repo rules for docker-ops-manager (rules I1 to I8).
#
# Prints one line per violation and nothing else:
#
#   <rule><TAB><subject><TAB><detail>
#
# <rule> and <subject> together identify a violation. scripts/check.sh
# compares them with tests/baseline/xfail.txt, so the subject must stay the
# same from run to run: it is a file, or a file plus the offending line with
# surrounding whitespace trimmed, never a line number.
#
# This script only reports. It always exits 0 unless it cannot run (exit 2).
# The reason behind each rule is in AGENTS.md.

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT" || exit 2

shopt -s nullglob
CODE_FILES=(docker-ops.sh lib/*.sh operations/*.sh)
TEST_FILES=(tests/*.sh)
shopt -u nullglob

if [[ ! -f docker-ops.sh ]]; then
    echo "invariants.sh: docker-ops.sh not found under $ROOT" >&2
    exit 2
fi

violation() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3"
}

# ---------------------------------------------------------------------------
# I1  Exactly one EXIT trap in docker-ops.sh, registered after
#     cleanup_on_exit is defined.
# ---------------------------------------------------------------------------
rule_i1() {
    local count trap_line def_line
    count=$(grep -cE '^[[:space:]]*trap[[:space:]].*EXIT' docker-ops.sh)
    trap_line=$(grep -nE '^[[:space:]]*trap[[:space:]].*EXIT' docker-ops.sh | head -1 | cut -d: -f1)
    def_line=$(grep -nE '^cleanup_on_exit\(\)' docker-ops.sh | head -1 | cut -d: -f1)

    if [[ "$count" != "1" ]]; then
        violation I1 "docker-ops.sh trap-count" "expected exactly one EXIT trap, found $count"
    fi
    if [[ -z "$def_line" ]]; then
        violation I1 "docker-ops.sh trap-order" "cleanup_on_exit() is not defined"
    elif [[ -n "$trap_line" && "$trap_line" -lt "$def_line" ]]; then
        violation I1 "docker-ops.sh trap-order" "EXIT trap (line $trap_line) comes before cleanup_on_exit (line $def_line)"
    fi
}

# ---------------------------------------------------------------------------
# I2  No `docker compose` / `docker-compose` command outside _compose_bin.
#     Message text such as "Generating from docker-compose YAML" is fine:
#     only the name followed by a Compose subcommand or flag counts.
# ---------------------------------------------------------------------------
rule_i2() {
    local file
    for file in "${CODE_FILES[@]}"; do
        awk -v file="$file" '
            /^_compose_bin\(\)/ { inside = 1 }
            inside && /^}/      { inside = 0; next }
            inside              { next }
            /^[ \t]*#/          { next }
            {
                if ($0 ~ /docker[ -]compose[ \t]+(-f|--file|-p|--project-name|--project-directory|up|down|ps|logs|pull|push|config|ls|restart|stop|start|rm|exec|build|create|run|kill|top|images|events|pause|unpause|port|cp|wait|watch|version)([ \t"\047$)]|$)/) {
                    line = $0
                    gsub(/^[ \t]+|[ \t]+$/, "", line)
                    printf "I2\t%s: %s\tcalls Compose directly; use $(_compose_bin)\n", file, line
                }
            }
        ' "$file"
    done
}

# ---------------------------------------------------------------------------
# I3  No `local x=$(cmd)` whose exit status is then read through $?.
#     `local` succeeds regardless, so $? is always 0 there.
# ---------------------------------------------------------------------------
rule_i3() {
    local file
    for file in "${CODE_FILES[@]}"; do
        awk -v file="$file" '
            function is_decl(s) {
                return s ~ /^[ \t]*(local|declare|typeset|readonly|export)[ \t]+(-[A-Za-z]+[ \t]+)*[A-Za-z_][A-Za-z0-9_]*="?\$\(/
            }
            /^[ \t]*#/    { next }
            /^[ \t]*$/    { next }
            {
                same_line = is_decl($0) && $0 ~ /;.*\$\?/
                next_line = prev_decl && $0 ~ /\$\?/
                if (same_line || next_line) {
                    line = same_line ? $0 : prev
                    gsub(/^[ \t]+|[ \t]+$/, "", line)
                    printf "I3\t%s: %s\texit status read through $? after a declaration; declare first, assign on its own line\n", file, line
                }
                prev = $0
                prev_decl = is_decl($0)
            }
        ' "$file"
    done
}

# ---------------------------------------------------------------------------
# I4  No killing processes selected by a name pattern.
# ---------------------------------------------------------------------------
rule_i4() {
    local file
    for file in "${CODE_FILES[@]}"; do
        awk -v file="$file" '
            /^[ \t]*#/ { next }
            {
                if ($0 ~ /(^|[^A-Za-z0-9_])(pkill|killall)([^A-Za-z0-9_]|$)/ || $0 ~ /xargs[^|;&]*[^A-Za-z0-9_]kill([^A-Za-z0-9_]|$)/) {
                    line = $0
                    gsub(/^[ \t]+|[ \t]+$/, "", line)
                    printf "I4\t%s: %s\tkills processes chosen by pattern; kill only a PID this script started\n", file, line
                }
            }
        ' "$file"
    done
}

# ---------------------------------------------------------------------------
# I5  Tests isolate their own state and never run a destructive verb against
#     a real daemon. Files under tests/contract/ run against a stub and are
#     checked by their own harness instead.
# ---------------------------------------------------------------------------
rule_i5() {
    local file missing var
    for file in "${TEST_FILES[@]}"; do
        grep -qE 'docker-ops\.sh|MAIN_SCRIPT|DOCKER_OPS_BIN' "$file" || continue

        missing=""
        for var in DOCKER_OPS_CONFIG_DIR DOCKER_OPS_LOG_DIR DOCKER_OPS_STATE_FILE DOCKER_OPS_CONFIG_FILE; do
            grep -qE "^[[:space:]]*(export[[:space:]]+)?${var}=" "$file" || missing="$missing $var"
        done
        if [[ -n "$missing" ]]; then
            violation I5 "$file state-isolation" "runs the tool without setting:$missing"
        fi

        awk -v file="$file" '
            /^[ \t]*#/ { next }
            /docker-ops\.sh|MAIN_SCRIPT/ {
                if ($0 ~ /[ \t"]nuke([ \t"]|$)/ || $0 ~ /(cleanup|clean)[ \t]+(--)?all([ \t"]|$)/ || $0 ~ /[ \t]-n([ \t"]|$)/) {
                    line = $0
                    gsub(/^[ \t]+|[ \t]+$/, "", line)
                    printf "I5\t%s destructive: %s\truns a destructive verb against whatever daemon is reachable\n", file, line
                }
            }
        ' "$file"
    done
}

# ---------------------------------------------------------------------------
# I6  Every verb module has help text and at least one test that exercises
#     it against a real daemon. A scenario test declares what it covers with
#     a line `# covers: <verb>` in tests/scenarios.sh or tests/scenarios/*.sh.
# ---------------------------------------------------------------------------
rule_i6() {
    local module verb help_body
    help_body=$(sed -n '/^print_command_help()/,/^}/p' lib/args_parser.sh)

    shopt -s nullglob
    local scenario_files=(tests/scenarios.sh tests/scenarios/*.sh)
    shopt -u nullglob

    for module in operations/*.sh; do
        verb=$(basename "$module" .sh)

        if ! grep -qE "^[[:space:]]*([a-z|]*\|)?${verb}(\|[a-z|]*)?\)" <<< "$help_body"; then
            violation I6 "$module help" "no entry for '$verb' in print_command_help"
        fi

        local covered=false file
        for file in "${scenario_files[@]}"; do
            [[ -f "$file" ]] || continue
            if grep -qE "^[[:space:]]*#[[:space:]]*covers:.*(^|[[:space:],])${verb}([[:space:],]|\$)" "$file"; then
                covered=true
                break
            fi
        done
        if ! $covered; then
            violation I6 "$module test" "no scenario test declares '# covers: $verb'"
        fi
    done
}

# ---------------------------------------------------------------------------
# I7  The print_* helpers write to stderr, so stdout carries only data.
# ---------------------------------------------------------------------------
rule_i7() {
    local helper out
    for helper in print_info print_success print_warning print_error print_header print_section; do
        out=$(bash -c "source lib/utils.sh >/dev/null 2>&1; $helper probe" 2>/dev/null)
        if [[ -n "$out" ]]; then
            violation I7 "lib/utils.sh $helper" "writes to stdout"
        fi
    done
}

# ---------------------------------------------------------------------------
# I8  .shellcheckrc matches the recorded checksum, so nobody lowers the lint
#     count by silencing a warning class.
# ---------------------------------------------------------------------------
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

rule_i8() {
    local recorded actual
    if [[ ! -f tests/baseline/shellcheckrc.sha256 ]]; then
        violation I8 ".shellcheckrc" "tests/baseline/shellcheckrc.sha256 is missing"
        return
    fi
    recorded=$(tr -d '[:space:]' < tests/baseline/shellcheckrc.sha256)
    actual=$(sha256_of .shellcheckrc)
    if [[ "$recorded" != "$actual" ]]; then
        violation I8 ".shellcheckrc" "content differs from the recorded checksum"
    fi
}

rule_i1
rule_i2
rule_i3
rule_i4
rule_i5
rule_i6
rule_i7
rule_i8
exit 0
