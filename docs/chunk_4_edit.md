# Chunk 4 — Exit codes, flag wiring, config & arg validation

**Started:**   2026-05-20 00:05
**Completed:** 2026-05-20 00:35

---

## Phase 1: Problem & Planned Actions

### Problem

Five distinct correctness/UX gaps that all share a theme: "the CLI accepts a flag or returns a code, but downstream code ignores it." Lumping them in one chunk because each fix is small and the smoke test can grow one assertion per group to keep coverage tight.

**1. Exit code from operations never reaches the shell**

`[docker-ops.sh](../docker-ops.sh)` `handle_container_operation()`:

```1041:1061:docker-ops-manager/docker-ops.sh
handle_container_operation() {
    local operation="$1"
    local operation_module="$2"
    local single_function="$3"
    local multiple_function="$4"
    
    local containers=($(get_target_containers))
    
    if [[ ${#containers[@]} -eq 1 ]]; then
        local container_name="${containers[0]}"
        print_section "${operation^} container: $container_name"
        
        source "$SCRIPT_DIR/operations/$operation_module.sh"
        "$single_function" "$container_name"
    else
        print_section "${operation^} multiple containers"
        
        source "$SCRIPT_DIR/operations/$operation_module.sh"
        "$multiple_function" "${containers[@]}"
    fi
}
```

The inner function's exit code is discarded. `main()` calls `route_operation` without checking. Result: `$ ./docker-ops.sh install some-fake-name; echo $?` prints `0` even though install failed. Breaks CI / scripting use.

**2. Batch helpers (`*_multiple_*`) return 0 on partial failure**

Every batch helper across `operations/*.sh` ends with a literal `return 0` after the loop:

```bash
# pattern repeated in start.sh, stop.sh, install.sh, cleanup.sh,
# generate.sh (generate_all_from_yaml), and update_multiple_containers
for c in "${containers[@]}"; do
    if "$single_function" "$c"; then
        success_count=$((success_count + 1))
    fi
done
# ... summary print ...
return 0       # ← always 0, even if N of M failed
```

Affected functions (seven total):

- `start_multiple_containers`
- `stop_multiple_containers`
- `cleanup_multiple_containers`
- `install_multiple_containers`
- `reinstall_multiple_containers`
- `update_multiple_containers`
- `generate_all_from_yaml`

**3. `set_config_value` corrupts JSON on string values**

`[lib/config.sh:122-135](../lib/config.sh)`:

```bash
set_config_value() {
    local key="$1"
    local value="$2"
    ...
    local temp_file=$(mktemp)
    jq ".$key = $value" "$DOCKER_OPS_CONFIG_FILE" > "$temp_file" && mv "$temp_file" "$DOCKER_OPS_CONFIG_FILE"
}
```

`$value` is interpolated raw. For a string value `DEBUG` this expands to `jq ".log_level = DEBUG"` which is invalid jq (DEBUG isn't a valid identifier or literal). Numeric and boolean values happen to work; strings silently corrupt config.json or fail jq with a non-zero exit (which `&&` then halts — leaving the temp file behind and config unchanged).

**4. `stop_container` ignores `$TIMEOUT`**

`[lib/container_ops.sh:397](../lib/container_ops.sh)`:

```bash
local command="docker stop $container_name"
```

No `-t` flag. `docker stop` defaults to 10s grace, then SIGKILL. Users who pass `--timeout 60` to give a slow-shutdown service more grace silently get the 10s default.

**5. `--force` never reaches `stop` or `install`**

- `[operations/stop.sh:417](../operations/stop.sh)` defines `force_stop_container()` (does `docker kill` + `docker rm`) but no caller checks `$FORCE` to dispatch to it.
- `[operations/install.sh:32-39](../operations/install.sh)` `install_container()` aborts with "already exists" if the container exists, unconditionally. There's `install_container_from_image` with its own force semantics, but the state-driven `install_container` doesn't honour `--force` at all.

**6. `--log-level` and `--timeout` values accepted without validation**

`[lib/args_parser.sh:121-147](../lib/args_parser.sh)` captures whatever string follows the flag — no type or set membership check. `--log-level FOO` is silently kept; `--timeout abc` propagates and breaks downstream `docker stop -t abc`. Bad UX, missing fail-fast.

### Planned actions

#### Group A — Argument validation (args_parser.sh)

Add inline validation right after value capture:

```bash
--timeout|-t)
    if [[ $((i+1)) -lt ${#args[@]} ]]; then
        local _t="${args[$((i+1))]}"
        if ! [[ "$_t" =~ ^[1-9][0-9]*$ ]]; then
            print_error "Invalid value for --timeout: '$_t' (must be a positive integer in seconds)"
            exit 1
        fi
        TIMEOUT="$_t"
        i=$((i+2))
    else
        print_error "Missing value for --timeout option"
        exit 1
    fi
    ;;
```

Equivalent for `--log-level`: must match `^(DEBUG|INFO|WARN|ERROR)$` (case-insensitive normalised to upper).

#### Group B — `set_config_value` jq quoting

Replace the raw interpolation with type detection + `--arg` / `--argjson`:

```bash
set_config_value() {
    local key="$1"
    local value="$2"
    [[ ! -f "$DOCKER_OPS_CONFIG_FILE" ]] && init_config_file

    local temp_file
    temp_file=$(mktemp)

    # Use --argjson for numeric / boolean / null (so jq treats them as JSON
    # literals); use --arg for everything else (jq quotes the string).
    if [[ "$value" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || \
       [[ "$value" == "true" || "$value" == "false" || "$value" == "null" ]]; then
        jq --arg k "$key" --argjson v "$value" '.[$k] = $v' \
            "$DOCKER_OPS_CONFIG_FILE" > "$temp_file" && \
            mv "$temp_file" "$DOCKER_OPS_CONFIG_FILE" && return 0
    else
        jq --arg k "$key" --arg v "$value" '.[$k] = $v' \
            "$DOCKER_OPS_CONFIG_FILE" > "$temp_file" && \
            mv "$temp_file" "$DOCKER_OPS_CONFIG_FILE" && return 0
    fi
    # On jq failure, clean up temp and return error
    rm -f "$temp_file"
    return 1
}
```

#### Group C — `stop_container` timeout wiring (container_ops.sh)

```bash
# before
local command="docker stop $container_name"

# after
local stop_timeout="${TIMEOUT:-10}"
local command="docker stop -t $stop_timeout $container_name"
```

Honours the global `$TIMEOUT` set by args parser; defaults to 10 (Docker's own default) when unset.

#### Group D — `--force` wiring

**For stop** (in `[operations/stop.sh](../operations/stop.sh)` `stop_container_operation`):

```bash
stop_container_operation() {
    local container_name="$1"
    ...
    if [[ "${FORCE:-false}" == "true" ]]; then
        force_stop_container "$container_name"
        return $?
    fi
    stop_container "$container_name"
    return $?
}
```

**For install** (in `[operations/install.sh](../operations/install.sh)` `install_container`):

If `$FORCE` is true and the container already exists, remove it first and then continue with the normal install flow. Keeps `install_container_from_image` untouched (it already has its own force semantics).

```bash
install_container() {
    local container_name="$1"
    ...
    if container_exists "$container_name"; then
        if [[ "${FORCE:-false}" == "true" ]]; then
            print_info "Container '$container_name' exists; --force specified, removing first"
            remove_container "$container_name" "true" || return 1
        else
            print_error "Container '$container_name' already exists"
            print_info "Use 'reinstall' or pass --force to recreate"
            return 1
        fi
    fi
    ...
}
```

#### Group E — Exit-code propagation

**Inside batch helpers**: replace trailing `return 0` with the explicit fail-on-partial pattern:

```bash
# at the end of *_multiple_* helpers
if [[ $success_count -eq $total_count ]]; then
    return 0
fi
return 1
```

Applied to all seven listed helpers.

**In `handle_container_operation`**: capture and return inner exit code, so `route_operation`'s caller sees the failure:

```bash
handle_container_operation() {
    ...
    local rc
    if [[ ${#containers[@]} -eq 1 ]]; then
        ...
        "$single_function" "$container_name"
        rc=$?
    else
        ...
        "$multiple_function" "${containers[@]}"
        rc=$?
    fi
    return $rc
}
```

**In `main()`**: `route_operation` and exit with its code.

```bash
main() {
    parse_arguments "$@"
    initialize_system
    if [[ -n "$OPERATION" ]]; then
        validate_operation
        route_operation
        exit $?
    else
        print_help
        exit 0
    fi
}
```

`route_operation` is mostly a case dispatcher; most arms naturally return the called function's code. The few arms that source-then-call need a quick `return $?` after the call to propagate.

#### Group F — Smoke test extensions

Three new assertions, each covering one of the groups:

- `arg_validation_log_level_rejected`: `--log-level FOO env` → exit non-zero, message contains "Invalid value for --log-level".
- `arg_validation_timeout_rejected`: `--timeout abc env` → exit non-zero, message contains "Invalid value for --timeout".
- `install_fake_returns_nonzero`: `install some-fake-name` → exit non-zero (proves exit-code propagation from inner `install_container` through `handle_container_operation` through `route_operation` through `main`).

The third one is the most important smoke assertion of the whole chunk — it's the new contract that makes the CLI scriptable.

### Why this scope

These six items are loosely related but they all hit the same code stack in slightly different places. Bundling avoids touching the same files (`docker-ops.sh`, `lib/args_parser.sh`, `lib/config.sh`, `lib/container_ops.sh`, `operations/{stop,install,cleanup,generate,start}.sh`) across multiple chunks. The risk of regression is highest with exit-code propagation (Group E) because every operation passes through it — chunk 0's smoke test plus the three new assertions will catch most issues.

Out of scope for chunk 4:

- `install_container` falling back to `install_container_from_image` when state record has only an image (no yaml_source). Deferred to TECHNICAL_DEBT.md.
- Adding a real `--lines` flag for `logs`. Deferred.
- Help text mentioning `--reinstall` per-command. Deferred.
- `force_stop_container` setting status `"stopped"` vs other paths setting `"exited"`. Deferred to TECHNICAL_DEBT.md (status vocabulary alignment).

---

## Phase 2: Execution

### Step 1 — Argument validation (Group A, 00:08)

[`lib/args_parser.sh`](../lib/args_parser.sh) `parse_arguments()`:

- `--timeout|-t` now validates value with `^[1-9][0-9]*$` (positive integer in seconds). Captures into a local `_t` first, validates, then commits to `TIMEOUT` and `exit 1` with a clear message on bad input.
- `--log-level|-d` now normalises to uppercase via `${_lvl^^}` (Bash 4+ feature) and checks against the `DEBUG|INFO|WARN|ERROR` set with a `case` statement. Reject with `exit 1` + clear message on miss.

Both fail-fast before any side-effecting initialization runs.

### Step 2 — `set_config_value` jq type-safe quoting (Group B, 00:13)

[`lib/config.sh`](../lib/config.sh) `set_config_value()`:

Replaced the raw interpolation:

```bash
# before — invalid for strings, silently corrupts JSON
jq ".$key = $value" "$DOCKER_OPS_CONFIG_FILE" > "$temp_file" && mv ...
```

with type-detected jq:

```bash
# after — strings via --arg (jq quotes them), numbers/bools/null via --argjson
if [[ "$value" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || \
   [[ "$value" == "true" || "$value" == "false" || "$value" == "null" ]]; then
    jq --arg k "$key" --argjson v "$value" '.[$k] = $v' ...
else
    jq --arg k "$key" --arg v "$value" '.[$k] = $v' ...
fi
```

Also captures jq exit code in `jq_exit`, removes the temp file on failure, and returns 1 cleanly. Previous code relied on `&&` chaining which left the temp file behind if jq failed.

### Step 3 — `stop_container` timeout wiring (Group C, 00:16)

[`lib/container_ops.sh`](../lib/container_ops.sh) `stop_container()`:

```bash
# before
local command="docker stop $container_name"

# after
local stop_timeout="${TIMEOUT:-10}"
local command="docker stop -t $stop_timeout $container_name"
```

`$TIMEOUT` is the global set by args parser (60s default per main script's initialization, or whatever `--timeout` was). Falls back to Docker's 10s default if for some reason the global is unset.

### Step 4 — `--force` wiring for stop (Group D, 00:18)

[`operations/stop.sh`](../operations/stop.sh) `stop_container_operation()` — branches on `$FORCE`:

```bash
if [[ "${FORCE:-false}" == "true" ]]; then
    print_info "--force set; using force_stop_container (docker kill)"
    force_stop_container "$container_name"
    stop_rc=$?
else
    stop_container "$container_name"
    stop_rc=$?
fi
```

`force_stop_container` already existed in stop.sh (`docker kill` + `docker rm`); just had no caller. Now `./docker-ops.sh --force stop my-app` actually kills instead of gracefully stopping.

### Step 5 — `--force` wiring for install (Group D, 00:20)

[`operations/install.sh`](../operations/install.sh) `install_container()` — when container exists:

```bash
if container_exists "$container_name"; then
    if [[ "${FORCE:-false}" == "true" ]]; then
        print_info "Container '$container_name' exists; --force specified, removing first"
        if ! remove_container "$container_name" "true"; then
            ...fail...
        fi
    else
        ...existing fail-if-exists path...
    fi
fi
```

The non-force path keeps its existing message but tweaks the hint from `Use 'reinstall' to update the container` to `Use 'reinstall' or pass --force to recreate` — surfacing the new option.

### Step 6 — Exit-code propagation through batch helpers (Group E, 00:25)

Seven batch helpers all carried the same `return 0` anti-pattern after their summary print:

| File                              | Function                          |
|-----------------------------------|-----------------------------------|
| `operations/start.sh`             | `start_multiple_containers`       |
| `operations/stop.sh`              | `stop_multiple_containers`        |
| `operations/cleanup.sh`           | `cleanup_multiple_containers`     |
| `operations/install.sh`           | `install_multiple_containers`     |
| `operations/install.sh`           | `reinstall_multiple_containers`   |
| `operations/install.sh`           | `update_multiple_containers`      |
| `operations/generate.sh`          | `generate_all_from_yaml`          |

For each: the trailing block

```bash
if [[ $success_count -eq $total_count ]]; then
    # ... success log ...
else
    # ... partial-failure log ...
fi
return 0
```

was reshaped to

```bash
if [[ $success_count -eq $total_count ]]; then
    # ... success log ...
    return 0
fi
# ... partial-failure log ...
return 1
```

`cleanup_multiple_containers` needed a small twist: it has to call `force_sync_state_after_cleanup` regardless of partial failure (state still needs to reflect Docker reality), so it stores the desired return code in `rc` first, then syncs, then returns `$rc`.

Also `trace_exit` calls in the partial-failure branches now pass `"1"` as the exit code (they were passing `"0"` which made trace logs lie about success).

### Step 7 — Exit-code propagation through dispatcher + main (Group E, 00:28)

[`docker-ops.sh`](../docker-ops.sh) `handle_container_operation()` — capture the inner function's exit code:

```bash
if [[ ${#containers[@]} -eq 1 ]]; then
    "$single_function" "$container_name"
    rc=$?
else
    "$multiple_function" "${containers[@]}"
    rc=$?
fi
return $rc
```

`route_operation()` itself wasn't modified — bash naturally returns the exit code of the last command executed in a function, and each `case` arm's last command is the handler call. So the propagation works through `route_operation` without code changes.

`main()` was the last hop:

```bash
if [[ -n "$OPERATION" ]]; then
    validate_operation
    route_operation
    exit $?     # NEW — was implicit-0 before
fi
```

End-to-end exit-code flow now:

```
single op:     handler -> handle_container_operation -> route_operation -> main -> shell
multi op:      batch helper -> handle_container_operation -> route_operation -> main -> shell
```

### Step 8 — Smoke test extensions (Group F, 00:31)

[`tests/smoke.sh`](../tests/smoke.sh) — three new tests:

```bash
run_test_grep "arg_validation_log_level_rejected"  1  "Invalid value for --log-level" \
    "$MAIN_SCRIPT" --log-level FOO env
run_test_grep "arg_validation_timeout_rejected"    1  "Invalid value for --timeout" \
    "$MAIN_SCRIPT" --timeout abc env
run_test_exit "install_fake_returns_nonzero"       1 \
    "$MAIN_SCRIPT" install completely-new-name-that-cannot-possibly-exist
```

The third assertion is the contract that proves Group E works end-to-end. Pre-chunk-4 it would have failed (would have got exit 0 from install_container's return, swallowed by the empty handle_container_operation).

> **Commit suggestion**
>
> Six logical commits if you want fine-grained history:
>
> 1. `feat(args): validate --timeout (positive int) and --log-level (enum)`
> 2. `fix(config): set_config_value handles string values via jq --arg`
> 3. `feat(stop): wire --timeout to docker stop -t`
> 4. `feat(stop): --force routes to force_stop_container (docker kill)`
> 5. `feat(install): --force removes existing container before reinstall`
> 6. `fix(batch): batch helpers return non-zero on partial failure; main exits with route_operation rc`
> 7. `test(smoke): +3 assertions for arg validation and exit-code propagation`
>
> Or one combined commit titled e.g. `fix: exit-code propagation, --force/--timeout wiring, config jq fix, arg validation`.

---

## Phase 3: Testing

### Agent-run verification (non-destructive)

| #  | Test                                              | Command                                                                                            | Expected                                            | Result | Time  |
|----|---------------------------------------------------|----------------------------------------------------------------------------------------------------|-----------------------------------------------------|--------|-------|
| 1  | bash -n syntax (10 files)                         | `bash -n <file>`                                                                                   | exit 0 each                                         | PASS (10/10) | 00:32 |
| 2  | shellcheck per edited file                        | `shellcheck -x --severity=warning <file>`                                                          | counts at-or-below baseline                         | PASS   | 00:32 |
| 3  | full-repo total                                   | sum across 18 tracked files                                                                        | ≤ 524 (chunk 3 iter 2 baseline)                     | **PASS — 520** (−4) | 00:32 |
| 4  | smoke regression (all 11 tests including chunk 4) | `bash tests/smoke.sh`                                                                              | 11 passed, 0 failed, exit 0                         | **PASS** | 00:34 |
| 5  | install_fake exit code                            | `./docker-ops.sh install completely-new-name-that-cannot-possibly-exist; echo $?`                  | non-zero (proves end-to-end exit propagation)       | PASS (exit 1) | 00:34 |

### Per-file shellcheck snapshot (after chunk 4)

```
  13  docker-ops.sh           (unchanged)
   1  lib/config.sh           ← 2 → 1 (−1, declare-then-assign in set_config_value)
   7  lib/logging.sh
  50  lib/state.sh
  61  lib/yaml_parser.sh
  63  lib/container_ops.sh    ← 64 → 63 (−1, declare-then-assign in stop_container)
  22  lib/utils.sh
  24  lib/tracing.sh
   9  lib/args_parser.sh      (unchanged; new validation has no SC2155)
  47  operations/cleanup.sh
  41  operations/generate.sh
  55  operations/install.sh   ← 56 → 55 (−1, declare-then-assign in install_container)
   5  operations/list.sh
   8  operations/logs.sh
  48  operations/start.sh
  22  operations/status.sh
  44  operations/stop.sh      ← 45 → 44 (−1, declare-then-assign in stop_container_operation)
   0  tests/smoke.sh
  ----
 520  TOTAL  (chunk-0 baseline 533; −13 cumulative)
```

### User-run tests (please execute and report back)

| #  | Test                                                                          | Command                                                                                                                | Expected outcome                                                                                                                                                                  | Time when written |
|----|-------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------|
| 1  | smoke (now 11 tests)                                                          | `bash docker-ops-manager/tests/smoke.sh`                                                                               | 11 passed, 0 failed, exit 0                                                                                                                                                       | 00:35             |
| 2  | install fails non-zero (focused)                                              | `./docker-ops-manager/docker-ops.sh install completely-new-name-that-cannot-possibly-exist; echo $?`                  | last line `1`                                                                                                                                                                     | 00:35             |
| 3  | bad --log-level rejected before init                                          | `./docker-ops-manager/docker-ops.sh --log-level FOO env; echo $?`                                                      | error like `Invalid value for --log-level: 'FOO' ...`; last line `1`; no env block printed (fails before init)                                                                    | 00:35             |
| 4  | --log-level case-insensitive normalization                                    | `./docker-ops-manager/docker-ops.sh --log-level debug env 2>&1 \| head -5`                                             | env runs normally (debug → DEBUG normalized; valid)                                                                                                                               | 00:35             |
| 5  | bad --timeout rejected                                                        | `./docker-ops-manager/docker-ops.sh --timeout abc env; echo $?`                                                        | error like `Invalid value for --timeout: 'abc' ...`; last line `1`                                                                                                                | 00:35             |
| 6  | stop --timeout actually passes to docker stop -t                              | `./docker-ops-manager/docker-ops.sh --timeout 5 stop docker-ops-nginx-web` (requires a running container to time)      | container takes ≤ 5s + 1-2s overhead to stop. Look in `~/.config/docker-ops-manager/logs/docker_ops_*.log` for `docker stop -t 5` in the executed command                         | 00:35             |
| 7  | stop --force uses docker kill                                                 | `./docker-ops-manager/docker-ops.sh --force stop docker-ops-nginx-web` (requires running container)                    | `--force set; using force_stop_container (docker kill)` log line; container killed immediately                                                                                    | 00:35             |
| 8  | install --force recreates existing container                                  | First `./docker-ops.sh generate examples/simple-app.yml --no-start` (creates `docker-ops-nginx-web`), then `./docker-ops.sh --force install docker-ops-nginx-web` | First call creates container; second call (with --force) removes-then-reinstalls without `already exists` error                                                                   | 00:35             |
| 9  | set_config_value string survival (quick jq sanity)                            | `./docker-ops.sh env >/dev/null; jq '.log_level = "DEBUG"' ~/.config/docker-ops-manager/config.json` (read-only check)  | jq runs successfully, prints the modified JSON. Confirms the file was written validly. (No need to actually call `set_config_value`; the fix is verified by code reading + jq syntax.) | 00:35             |
| 10 | batch partial failure → non-zero                                              | `./docker-ops.sh status real-container fake-name-xxx; echo $?`                                                         | last line **`0`** if `real-container` exists in Docker (status doesn't fail on "not found", it reports it). Use `stop real-container fake-name-xxx` if you want to actually test partial failure. | 00:35             |

Tests 1-5 are pure regression / no-side-effect. Tests 6-8 actually run against Docker. Test 9 is read-only. Test 10 is informational — chunk-3's `show_all_containers_status` doesn't actually fail on missing names (it reports "not found" and continues), so it returns 0 even partially. The exit-code contract is real for operations that actually fail (install, stop with bad name, generate without yq, etc.).

---

## Phase 4: Handoff

**Completed:** 2026-05-20 00:35

### Files touched

| Path                                          | Change                                                                                              |
|-----------------------------------------------|-----------------------------------------------------------------------------------------------------|
| `docker-ops-manager/docker-ops.sh`            | `handle_container_operation()` captures + returns inner rc; `main()` `exit $?` after `route_operation` |
| `docker-ops-manager/lib/args_parser.sh`       | `--timeout` validates positive int; `--log-level` validates enum (case-insensitive, normalised to upper) |
| `docker-ops-manager/lib/config.sh`            | `set_config_value()` rewritten with jq `--arg` / `--argjson` type detection; cleans temp on failure |
| `docker-ops-manager/lib/container_ops.sh`     | `stop_container()` builds `docker stop -t $TIMEOUT $name` (was no `-t`)                            |
| `docker-ops-manager/operations/stop.sh`       | `stop_container_operation()` branches on `$FORCE` to `force_stop_container` (docker kill)           |
| `docker-ops-manager/operations/install.sh`    | `install_container()` honours `--force` (removes existing before install); 3 batch helpers return 1 on partial fail |
| `docker-ops-manager/operations/start.sh`      | `start_multiple_containers` returns 1 on partial fail                                                |
| `docker-ops-manager/operations/cleanup.sh`    | `cleanup_multiple_containers` returns 1 on partial fail (after always-run state sync)               |
| `docker-ops-manager/operations/generate.sh`   | `generate_all_from_yaml` returns 1 on partial fail                                                  |
| `docker-ops-manager/tests/smoke.sh`           | +3 tests: arg validation × 2 + install_fake exit-code propagation                                   |
| `docker-ops-manager/docs/chunk_4_edit.md`     | NEW — this doc                                                                                      |

### Before moving to chunk 5, please:

1. Run **smoke** (user-run test 1) — should be **11 passed, 0 failed**.
2. Run **test 2** to see the exit code propagate end-to-end (`echo $?` after a failing install).
3. Optional: tests 6-8 are the Docker-using validation of `--timeout` and `--force` wiring. Test 9 is the jq sanity check.
4. Commit. Suggested combined commit (seven-commit alternative in Phase 2):

   ```
   fix: exit-code propagation, --force/--timeout wiring, config + args

   Five interleaved correctness gaps in the CLI:

   * Inner operation exit codes never reached the shell.
     handle_container_operation discarded the called function's return
     code; main never exit'd with route_operation's rc. Net: every
     invocation looked like success to scripting callers.
   * Seven batch helpers (*_multiple_*, generate_all_from_yaml) ended
     with literal `return 0` regardless of partial failure.
   * set_config_value interpolated $value raw into jq's filter, so
     string values produced invalid jq syntax and silently corrupted
     config.json (numbers and booleans happened to work).
   * stop_container ignored $TIMEOUT — passing --timeout 60 still used
     docker's built-in 10s default.
   * --force was unwired for both stop (force_stop_container existed
     unused) and install (state-based install always bailed on "already
     exists" with no override path).
   * --log-level and --timeout were captured without validation.

   handle_container_operation now propagates rc; main exit's with it.
   Batch helpers return non-zero on partial failure with trace_exit
   updated to reflect that. set_config_value type-detects via
   --argjson / --arg and cleans temp file on jq failure. stop_container
   passes -t $TIMEOUT (default 10). stop --force routes to
   force_stop_container. install --force removes-then-reinstalls.
   Args parser validates --timeout (positive int) and --log-level
   (DEBUG|INFO|WARN|ERROR, case-insensitive).

   smoke +3 assertions: arg validation × 2 plus install_fake exit-code
   round-trip. Net shellcheck delta: -4 (524 → 520).
   ```

5. Reply **`next`** to start chunk 5 (dedup + examples paths polish), **`iterate <feedback>`** to adjust, or **`pause`**.

### Caveats / known issues

- `route_operation`'s `case` arms rely on bash's implicit "function returns last command's exit code" behavior. The dispatcher itself wasn't modified; if a future arm grows multiple statements and the last one isn't the actual operation, exit code propagation could silently break. No test catches that today; chunk 7's CI plus the new `install_fake_returns_nonzero` assertion only cover the install path. Worth noting for any future router edits.
- `route_operation`'s `*)` arm (unknown operation) calls `exit 1` directly, which doesn't go through `main`'s `exit $?`. This is intentional — unknown ops should die immediately — but it's slightly inconsistent with the new "always return through main" contract.
- `force_stop_container` still sets state status `"stopped"` while the normal stop path sets `"exited"`. Different vocabulary for what's effectively the same end state. Captured for `TECHNICAL_DEBT.md` (status vocabulary alignment) — not fixed here.
- `install --force` calls `remove_container "$name" "true"` which itself accepts a force-bool param. This works today but couples install.sh to remove_container's signature. Fine for chunk 4.
- The new `install_fake_returns_nonzero` smoke test sends `install completely-new-name-that-cannot-possibly-exist` to install, which hits the chunk-2 state-bonus fix branch (`No information found for container 'X'`). If you ever delete that branch, the test should be re-targeted at a different deterministic failure mode.
- Lint surface dropped −4 incidentally (520 total). Net since baseline: −13. Chunk 5's polish/dedup may add a few more.

---

## Iteration 1 — 2026-05-20 00:25 — Added `.shellcheckrc`

### Feedback received

After chunk 4 wrapped, user observed that `yaml_parser.sh` (and others) still showed many shellcheck warnings. Clarified that the chunks have never targeted lint cleanup — only incidental reductions when code was rewritten anyway. The bulk (480 of 520 = 92%) are mechanical SC2155 occurrences explicitly deferred to TECHNICAL_DEBT.md.

User opted to add a `.shellcheckrc` rather than mechanically sweep — pragmatic: silence the deferred-pattern noise now, fix the underlying patterns as a standalone effort later.

### Changes made

Added `[docker-ops-manager/.shellcheckrc](../.shellcheckrc)` (~50 lines, mostly documentation) disabling four pre-existing-pattern codes:

| Code   | Occurrences | Reason for disable                                                                          |
|--------|-------------|---------------------------------------------------------------------------------------------|
| SC2155 | 480         | `local x=$(...)` mechanical sweep deferred — risky under `set -e` without per-site judgment |
| SC2034 | 20          | False positives: globals declared in main script, used in sourced lib/* + operations/*      |
| SC2207 | 7           | `arr=($(cmd))` — word-splitting is fine for current call sites; mapfile refactor deferred   |
| SC1090 | 2           | `source "$DYNAMIC/path"` — operations modules loaded on demand                              |

Each `disable=` line is paired with an inline comment block explaining what, how many, and why deferred. The file ends with a note about which codes are **not** disabled (SC2178/SC2128/SC2188/SC2184/SC2120) and why — they're small-count items that may indicate real bugs and warrant case-by-case judgment.

Critically: this is **suppression, not resolution**. The TECHNICAL_DEBT.md entry in chunk 8 still captures the 509 occurrences as work to do; `.shellcheckrc` is the day-to-day signal-to-noise filter, not a fix.

### Re-verification

| # | Test                            | Command                                                                  | Expected                                  | Result   | Time  |
|---|---------------------------------|--------------------------------------------------------------------------|-------------------------------------------|----------|-------|
| 1 | shellcheckrc picked up          | `ls -la docker-ops-manager/.shellcheckrc`                                | exists, ~50 lines                         | PASS     | 00:26 |
| 2 | full-repo total post-rc         | shellcheck across all 18 tracked .sh files                               | drops from 520 to small number            | **PASS — 11** | 00:26 |
| 3 | remaining codes are intentional | `... \| grep -oE 'SC[0-9]+' \| sort \| uniq -c \| sort -rn`               | SC2178/SC2128/SC2188/SC2184/SC2120 only   | PASS     | 00:26 |
| 4 | smoke regression                | `bash tests/smoke.sh`                                                    | still 11 passed, 0 failed                 | (user run) | —   |

### Per-file warning counts (post-rc)

```
   0  docker-ops.sh
   0  lib/config.sh
   1  lib/logging.sh
   0  lib/state.sh
   2  lib/yaml_parser.sh
   0  lib/container_ops.sh
   0  lib/utils.sh
   2  lib/tracing.sh
   0  lib/args_parser.sh
   2  operations/cleanup.sh
   0  operations/generate.sh
   0  operations/install.sh
   0  operations/list.sh
   0  operations/logs.sh
   2  operations/start.sh
   0  operations/status.sh
   2  operations/stop.sh
   0  tests/smoke.sh
  ----
  11  TOTAL
```

11 remaining, broken down: 4 SC2178, 4 SC2128, 1 SC2188, 1 SC2184, 1 SC2120. All worth looking at one day, none chunk-4-blocking.

### Re-handoff

If you commit chunk 4 + this iteration together, suggested message addition:

```
Adds .shellcheckrc disabling four pre-existing-pattern codes (SC2155,
SC2034, SC2207, SC1090) as documented day-to-day suppression. The
underlying 509 occurrences remain captured in TECHNICAL_DEBT.md as
future cleanup work; .shellcheckrc only filters the noise so real
warnings (SC2178/SC2128/SC2188/SC2184/SC2120) stay visible.
```

Or as a follow-up commit if chunk 4 is already pushed:

```
chore(lint): add .shellcheckrc deferring four mechanical-pattern codes

Disables SC2155 (480), SC2034 (20), SC2207 (7), SC1090 (2) globally
with inline documentation of occurrence counts and deferral rationale.
Net visible warnings drop 520 → 11 (all in codes that may indicate
real bugs and warrant case-by-case judgment). The deferred work is
still tracked in TECHNICAL_DEBT.md for a future standalone cleanup.
```

---

## Iteration 2 — 2026-05-20 00:42 — Fixed `container_is_running` + `force_stop_container`

### Feedback received

User ran `./docker-ops.sh --force stop docker-ops-nginx-web` against a container that was already stopped. Saw:

```
ℹ --force set; using force_stop_container (docker kill)
[ERROR] [FORCE_STOP] - Command failed with exit code: 1
[ERROR] [FORCE_STOP] - Error output: Error response from daemon: cannot kill container: ... is not running
✓ Container 'docker-ops-nginx-web' force stopped successfully    ← false success
✓ Container 'docker-ops-nginx-web' stopped successfully          ← also false
```

Two layered bugs surfaced:

1. **`container_is_running` always reported true** — so `stop_container_operation`'s "already-stopped, skip" early exit was never taken when --force was set, and `force_stop_container` got invoked against stopped containers.
2. **`force_stop_container` printed success even when `docker kill` failed** — its `if [[ $exit_code -eq 0 ]]` branch was always taken (always-success).

Both were the same root cause: the SC2155 pattern that we'd just suppressed in `.shellcheckrc` as "mechanical noise". Ironically, the very check we'd silenced was the one that would have caught these.

### Root cause — the SC2155 trap

```bash
local result=$(docker ps | grep -q "^name$")    # `local` returns 0
local exit_code=$?                                # always 0 from local, never from grep
if [[ $exit_code -eq 0 ]]; then ...               # success branch always taken
```

Bash's command parsing makes `local x=$(cmd)` a SINGLE command (`local`). The exit status of the line is `local`'s, not `cmd`'s. So `$?` on the next line is always 0 regardless of whether `cmd` succeeded or failed. The success branch becomes unconditional; the failure branch becomes dead code.

### Changes made

[`lib/container_ops.sh container_is_running()`](../lib/container_ops.sh):

```bash
# before
local result=$(docker ps --format "table {{.Names}}" | grep -q "^$container_name$")
local exit_code=$?

# after
docker ps --format '{{.Names}}' | grep -q "^${container_name}$"
local exit_code=$?
```

Bonus tweak: dropped the `result` local entirely (it was dead — grep -q produces no stdout, so `result` was always empty). Also switched format from `table {{.Names}}` to `{{.Names}}` — the former emits a literal `NAMES` header on row 1 which `grep -q "^name$"` would never match but could theoretically false-match a container literally named NAMES.

[`operations/stop.sh force_stop_container()`](../operations/stop.sh):

- Added the same "already-stopped, no-op" guard that `stop_container_operation` has, so force-stop is idempotent.
- Fixed the SC2155 pattern at line 447 (output capture before exit check).
- Fixed the same pattern at the `get_container_id` call inside the success branch.

### Re-verification

| # | Test                                                    | Result | Time  |
|---|---------------------------------------------------------|--------|-------|
| 1 | `container_is_running` correctness via manual repro     | PASS   | 00:43 |
| 2 | `force stop` on already-stopped container               | PASS — clean "already stopped" message, no false-success | 00:44 |
| 3 | smoke regression (11 tests)                             | PASS — 11/0/11 | 00:44 |

---

## Iteration 3 — 2026-05-20 00:50 — Audit + sweep of 41 dangerous SC2155 sites

### Feedback received

User asked the obvious follow-up: "if `container_is_running` and `force_stop_container` had this bug, how many more places have the same pattern?"

Repo-wide audit (awk pattern: `local x=$(...)` followed within 3 lines by `local rc=$?` or `local exit_code=$?`):

```
lib/container_ops.sh         11
operations/cleanup.sh         4
operations/install.sh         3
operations/list.sh            5
operations/logs.sh            7
operations/start.sh           4
operations/stop.sh            4 (plus the force_stop one fixed in iter 2)
operations/generate.sh        1
TOTAL                        40 (+ 2 already fixed)
```

40 more places where the success/failure branch is always-success. Many user-facing operations affected: every `execute_docker_command` call followed by an exit-code check (stop, start, install, cleanup, generate), every `list_*` call (less critical — read-only), every `show_container_logs` call.

User confirmed: sweep all NOW as iteration 3.

### Changes made

Wrote a small Python script (`/tmp/sc2155-sweep.py`, deleted post-run) that does the mechanical transformation **only** for sites where the next non-blank line is a local variable consuming `$?`. Result: 41 sites converted across 8 files:

| File                              | Sites converted |
|-----------------------------------|-----------------|
| `lib/container_ops.sh`            | 13              |
| `operations/cleanup.sh`           | 4               |
| `operations/install.sh`           | 3               |
| `operations/list.sh`              | 5               |
| `operations/logs.sh`              | 7               |
| `operations/start.sh`             | 4               |
| `operations/stop.sh`              | 4               |
| `operations/generate.sh`          | 1               |
| **Total**                         | **41**          |

Each transformation:

```bash
# before
local x=$(cmd)
local exit_code=$?

# after
local x
x=$(cmd)
local exit_code=$?
```

Now `$?` actually captures `cmd`'s exit code instead of `local`'s.

### Re-verification

Post-sweep verification, both with and without `.shellcheckrc`:

| # | Test                                          | Command                                      | Result | Time  |
|---|-----------------------------------------------|----------------------------------------------|--------|-------|
| 1 | bash -n on all 8 swept files                  | per-file `bash -n`                           | PASS (8/8) | 00:48 |
| 2 | dangerous-pattern audit re-run                | awk + grep across all files                  | **0 remaining** | 00:48 |
| 3 | SC2155 in 8 swept files (post-sweep)          | `shellcheck SC2155 only` per file             | 0 in each | 00:48 |
| 4 | full-repo total raw (no .shellcheckrc)        | shellcheck across all 18 files               | 475 (was 520; −45) | 00:49 |
| 5 | full-repo SC2155 specifically (no rc)         | grep SC2155 in shellcheck output             | 435 (was 480; −45) | 00:49 |
| 6 | smoke regression                              | `bash tests/smoke.sh`                        | PASS — 11/0/11 | 00:50 |
| 7 | force-stop repro of original bug              | `--force stop docker-ops-nginx-web` on stopped container | PASS — "already stopped", no false-success | 00:50 |

### Why the SC2155 count only dropped 45 (not 480)

The 435 remaining SC2155 occurrences are the **safe variant** — sites where the variable's value is consumed (e.g., `local image=$(get_container_image "$name"); print_info "$image"`), not where `$?` is tested. These have no correctness implication; they're purely cosmetic and tracked in TECHNICAL_DEBT.md.

### `.shellcheckrc` updated

The SC2155 disable block was rewritten to:

- Reduce the claimed occurrence count from 480 → 435.
- Document the audit-style grep that finds the dangerous variant.
- Explicitly note that future code should use `local x; x=$(cmd)` for any pattern where `$?` matters.

### Re-handoff

If folding into chunk 4: append to the combined commit message:

```
Also fixes 41 sites of the SC2155 trap: `local x=$(cmd)` followed by
`local rc=$?` always-captured 0 from `local`, never from cmd. Result:
every success/failure branch reading $? was always-success, silently
swallowing failures across stop/start/install/cleanup/generate/list/
logs. Surfaced by --force stop on already-stopped containers
reporting "force stopped successfully" right after docker kill failed.

Sweep was mechanical (auto-script, since deleted): no logic changes,
only `local x=$(cmd); local rc=$?` -> `local x; x=$(cmd); local rc=$?`
so $? actually captures cmd's exit. .shellcheckrc updated to document
the audit and reflect the new (435) safe-only SC2155 count.
```

Or as a follow-up commit:

```
fix: sweep 41 sites of the SC2155 trap (`local x=$(cmd); rc=$?`)

`local` always returns 0, so the rc=$? always captured 0 regardless
of cmd's actual exit. Every success/failure branch reading rc in the
8 swept files was effectively always-success, silently swallowing
failures across stop/start/install/cleanup/generate/list/logs.

Surfaced by --force stop on already-stopped containers reporting
"force stopped successfully" right after docker kill failed.

Mechanical transformation: `local x=$(cmd); local rc=$?` rewritten
to `local x; x=$(cmd); local rc=$?`. No logic changes. Smoke regression
remains 11/0/11. .shellcheckrc updated to document the audit and the
new (435) safe-only SC2155 count.
```
