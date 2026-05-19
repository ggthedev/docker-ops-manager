# Chunk 2 — Operation routing + Compose v2 detection

**Started:**   2026-05-19 22:10
**Completed:** 2026-05-19 23:00

---

## Phase 1: Problem & Planned Actions

### Problem

Two related issues stop the install / reinstall flows from working and block Compose-based generate on a modern Docker Desktop install:

**1. `route_operation()` aliases install → generate**

[`docker-ops.sh`](../docker-ops.sh) line 121-128:

```bash
case "$OPERATION" in
    "generate"|"install")
        handle_generate    # <-- BUG: install never reaches install.sh
        ;;
    "update"|"refresh")
        handle_update
        ;;
```

Consequences observed:

- `./docker-ops.sh install my-app` runs the generate flow with no YAML file → bails out with `"YAML file is required for generate operation"`. The install-from-state path in `[operations/install.sh](../operations/install.sh)` (which reads `yaml_source` from `state.json` and re-invokes `generate_from_yaml`) is **never called from the CLI**.
- `./docker-ops.sh reinstall my-app` is not recognized at all — `validate_operation()` in [`lib/args_parser.sh`](../lib/args_parser.sh) does not list `reinstall` in `valid_operations`, even though `handle_reinstall` and `reinstall_container` exist.

**2. `generate.sh` hardcodes Docker Compose v1**

[`operations/generate.sh`](../operations/generate.sh) line 257-273:

```bash
if ! command_exists docker-compose; then
    log_error "$operation" "$container_name" "docker-compose is not installed ..."
    print_error "❌ docker-compose is not installed"
    print_info "💡 Please install docker-compose:"
    ...
    return 1
fi
```

And lines 327, 331:

```bash
command="docker-compose -f $temp_compose_file create"
command="docker-compose -f $temp_compose_file up -d"
```

Docker Desktop (macOS + Linux + Windows) ships the **v2 plugin** (`docker compose ...`) and **does not install** the v1 standalone binary (`docker-compose`). Net effect: a clean Docker Desktop install hits this check and aborts every `generate` operation, even though `docker compose` is right there.

`[operations/list.sh](../operations/list.sh):184` already uses v2 (`docker compose ls`) — so today's state is asymmetric: list works on v2-only, generate requires v1. Want one detection helper used by both.

### Planned actions

#### Routing

- **`docker-ops.sh route_operation()`** — split cases so install / reinstall / update reach their own handlers:

  ```bash
  "generate")        handle_generate   ;;
  "install")         handle_install    ;;
  "reinstall")       handle_reinstall  ;;
  "update"|"refresh") handle_update    ;;
  ```

- **`lib/args_parser.sh validate_operation()`** — add `"reinstall"` to the `valid_operations` array.

- **`lib/args_parser.sh parse_arguments()`** — add a `--reinstall` long flag (no short flag — `-R` is already taken by `--restart`; keeping reinstall positional-only would also work, but a long flag is consistent with how every other operation is exposed):

  ```bash
  --reinstall)
      OPERATION="reinstall"
      i=$((i+1))
      ;;
  ```

#### Compose binary detection

- **`lib/container_ops.sh`** — add a new helper at the top of the file so it loads early enough for any operations module:

  ```bash
  _compose_bin() {
      # Returns the docker-compose invocation string to stdout, or returns 1
      # if neither v2 plugin nor v1 binary is available.
      if [[ -n "${DOCKER_OPS_COMPOSE_BIN:-}" ]]; then
          printf '%s' "$DOCKER_OPS_COMPOSE_BIN"
          return 0
      fi
      if docker compose version >/dev/null 2>&1; then
          printf 'docker compose'
          return 0
      fi
      if command -v docker-compose >/dev/null 2>&1; then
          printf 'docker-compose'
          return 0
      fi
      return 1
  }
  ```

  Resolution order: `$DOCKER_OPS_COMPOSE_BIN` (explicit override) → `docker compose` (v2 plugin, the common case on Docker Desktop) → `docker-compose` (v1 standalone, legacy) → failure.

- **`operations/generate.sh generate_from_docker_compose()`** — replace the hardcoded v1 check + invocations:

  ```bash
  # BEFORE
  if ! command_exists docker-compose; then
      print_error "❌ docker-compose is not installed"
      ...
      return 1
  fi
  command="docker-compose -f $temp_compose_file up -d"

  # AFTER
  local compose_bin
  if ! compose_bin=$(_compose_bin); then
      print_error "❌ No Docker Compose binary available"
      print_info "💡 Install one of:"
      print_info "   - Docker Compose V2 (built into Docker Desktop / docker engine ≥ 20.10)"
      print_info "   - Standalone v1: brew install docker-compose"
      print_info "   - Or set DOCKER_OPS_COMPOSE_BIN explicitly"
      return 1
  fi
  trace_log "compose binary: $compose_bin" "INFO"
  ...
  command="$compose_bin -f $temp_compose_file up -d"
  ```

  Trace log + error message updated to mention both v1 and v2.

- **`operations/list.sh list_projects()`** — currently hardcodes `docker compose ls`. Update to use `_compose_bin` and fall back gracefully if only v1 is available (since `ls` is v2-only):

  ```bash
  local compose_bin
  if compose_bin=$(_compose_bin); then
      if [[ "$compose_bin" == "docker-compose" ]]; then
          print_warning "Docker Compose v1 detected; 'compose ls' requires v2. Skipping project list."
          return 0
      fi
      local docker_cmd="$compose_bin ls"
      ...
  else
      print_warning "No Docker Compose available; skipping project list."
      return 0
  fi
  ```

#### Out of scope (will land in later chunks)

- `--force` propagation to `install` / `reinstall` — chunk 4
- Exit-code propagation through `*_multiple_*` helpers — chunk 4
- Adding `validate_config()` reachability check for compose — skipped: load-order would need restructuring; generate's error path is sufficient
- `set_config_value` jq-quoting bug — chunk 4

### Why this scope

Routing + compose binary detection are the two changes that turn "the tool's primary day-1 verbs are broken" into "you can actually run `install` and `generate` on a default Docker Desktop install". Everything in this chunk is a same-line / same-block edit; bundling them into one chunk keeps the commit history clean and gives the smoke test a concrete `install`-without-error gate to assert in subsequent chunks.

What's *not* here: extending the smoke test to exercise `generate examples/simple-app.yml` end-to-end. That requires the multi-service generate fix (chunk 3) — until then, generate would only create the first service of `simple-app.yml` and the smoke would be misleading. Chunk 3 will add that assertion.

---

## Phase 2: Execution

### Step 1 — Split `route_operation` cases (22:15)

Edited [`docker-ops.sh`](../docker-ops.sh) `route_operation()`:

```diff
-        "generate"|"install")
-            handle_generate
-            ;;
+        "generate")
+            handle_generate
+            ;;
+        "install")
+            handle_install
+            ;;
+        "reinstall")
+            handle_reinstall
+            ;;
         "update"|"refresh")
             handle_update
             ;;
```

The dispatch is now 1:1 between operation name and handler. `handle_install` / `handle_reinstall` were defined in lines 687 / 700 already (they delegate to `install_container` / `reinstall_container` via `handle_container_operation`); they just had no caller.

### Step 2 — Accept `reinstall` as a valid operation (22:18)

[`lib/args_parser.sh`](../lib/args_parser.sh) `validate_operation()` previously listed:

```
"generate" "install" "update" "refresh" "start" "run" "up" "stop" "down" "restart"
```

— no `reinstall`. So even when routing was fixed, `validate_operation` rejected `./docker-ops.sh reinstall ...` before it reached the router. Inserted `"reinstall"` after `"install"`.

Also added the `--reinstall` long flag in `parse_arguments` (no short flag — `-R` is already `--restart`):

```bash
--reinstall)
    OPERATION="reinstall"
    i=$((i+1))
    ;;
```

### Step 3 — Add `_compose_bin()` helper to lib/container_ops.sh (22:22)

New function inserted at the top of [`lib/container_ops.sh`](../lib/container_ops.sh) (before `container_exists`) so it's available to any module sourced later:

```bash
_compose_bin() {
    if [[ -n "${DOCKER_OPS_COMPOSE_BIN:-}" ]]; then
        printf '%s' "$DOCKER_OPS_COMPOSE_BIN"
        return 0
    fi
    if docker compose version >/dev/null 2>&1; then
        printf 'docker compose'
        return 0
    fi
    if command -v docker-compose >/dev/null 2>&1; then
        printf 'docker-compose'
        return 0
    fi
    return 1
}
```

Resolution: env override → v2 plugin → v1 standalone → fail. Self-contained — no dependency on other lib functions, so safe to call from anywhere.

### Step 4 — Wire `_compose_bin` into `generate.sh` (22:28)

Two edits in [`operations/generate.sh generate_from_docker_compose()`](../operations/generate.sh):

a) Replace the v1-only check (lines 257-273 before) with a `_compose_bin` resolution + a clearer error message:

```bash
local compose_bin
if ! compose_bin=$(_compose_bin); then
    trace_log "no compose binary found" "ERROR"
    log_error "$operation" "$container_name" "No Docker Compose binary available"
    print_error "❌ No Docker Compose binary available"
    print_info "💡 Install one of:"
    print_info "   - Docker Compose V2 (built into Docker Desktop / docker engine >= 20.10)"
    print_info "   - Standalone v1: brew install docker-compose"
    print_info "   - Or set DOCKER_OPS_COMPOSE_BIN explicitly"
    ...
    return 1
fi
trace_log "compose binary: $compose_bin" "INFO"
```

b) Replace the hardcoded `docker-compose` invocations (lines 327, 331 before):

```bash
# before
command="docker-compose -f $temp_compose_file create"
command="docker-compose -f $temp_compose_file up -d"

# after
command="$compose_bin -f $temp_compose_file create"
command="$compose_bin -f $temp_compose_file up -d"
```

`$compose_bin` is **not** quoted in the assignment because the v2 form is the literal string `docker compose` (two words). `execute_docker_command` runs the command via `eval`, which expands the two words correctly. Same shape for v1, where it's a single token.

### Step 5 — Wire `_compose_bin` into `list.sh` (22:32)

`list_projects()` previously hardcoded `docker compose ls`. Two improvements:

```bash
local compose_bin
if ! compose_bin=$(_compose_bin); then
    print_warning "No Docker Compose binary available; skipping project list."
    log_operation_success "$operation" "" "Projects listed: skipped (no compose binary)"
    return 0
fi
if [[ "$compose_bin" == "docker-compose" ]]; then
    print_warning "Docker Compose v1 detected; 'compose ls' requires v2. Skipping project list."
    log_operation_success "$operation" "" "Projects listed: skipped (v1 only)"
    return 0
fi
local docker_cmd="$compose_bin ls"
```

a) If no compose binary at all → friendly warning + return 0 (the other resource lists in the same command still run).
b) If only v1 is present → friendly warning that `ls` is v2-only + return 0. Previously this would have produced an inscrutable `Unknown command: ls` error from v1.

Otherwise (v2 or env override) → proceed as before with `$compose_bin ls`.

### Step 6 — Fix `get_container_operation_record` returning "null" string (22:50)

Surfaced during user verification of test 2. User ran `./docker-ops.sh install <name>` against names that have **no** entry in `state.json`, and consistently saw branch 3 of `install_container` (`No YAML source found`) instead of the cleaner branch 2 (`No information found for container 'X'`). Inspected state.json — `operations` object is genuinely empty, so the issue had to be in the lookup.

Root cause in [`lib/state.sh:384-396`](../lib/state.sh) `get_container_operation_record()`:

```bash
# before
jq -r ".state.operations[\"$container_name\"]" "$DOCKER_OPS_STATE_FILE" 2>/dev/null
```

When the key is missing, `jq -r` prints the literal **string `null`** to stdout (that's how `-r` renders JSON null). All 7 callers across `operations/{install,status,update}.sh` and `lib/state.sh` use `[[ -z "$operation_record" ]]` / `[[ -n "$operation_record" ]]` to detect "no record" — but `"null"` is **not** empty, so the documented empty-check is dead code everywhere. Every "container not in state" case ends up hitting whichever downstream branch parses the fake record and discovers the missing field. Misleading for users debugging the tool.

Fix: use jq's alternative operator `// empty` so a missing key produces literal no output:

```bash
# after
jq -r ".state.operations[\"$container_name\"] // empty" \
    "$DOCKER_OPS_STATE_FILE" 2>/dev/null
```

Behaviour verified directly against the live state file:

```text
BEFORE:  raw='null'    -z $raw? FALSE   ← every caller misroutes
AFTER:   raw=''        -z $raw? TRUE    ← callers now correctly hit branch 2
```

All 7 callers benefit; the fix is a one-line surgical change with no behaviour change for the case where the record **does** exist. This bug pre-dates the finalization plan but was effectively invisible while `install` was aliased to `generate`. Chunk 2's routing fix exposed it.

> **Commit suggestion**
>
> Two natural commits if you prefer fine-grained history; one is also fine:
>
> a) routing only:
>
> ```
> fix(route): wire install/reinstall to their own handlers
>
> route_operation() aliased `install` to `handle_generate`, so the
> install-from-state path in operations/install.sh was unreachable
> from the CLI. `reinstall` was also missing from validate_operation
> and parse_arguments.
>
> Splits routing 1:1 to handle_install / handle_reinstall,
> adds "reinstall" to valid_operations, and exposes --reinstall flag.
> ```
>
> b) compose v2:
>
> ```
> feat(compose): add _compose_bin helper, support v2 plugin
>
> generate.sh hardcoded `docker-compose` (v1), so a clean Docker
> Desktop install (which ships only the v2 plugin) aborted every
> generate. Introduces _compose_bin in lib/container_ops.sh with
> resolution order: $DOCKER_OPS_COMPOSE_BIN -> `docker compose`
> (v2) -> `docker-compose` (v1) -> fail.
>
> Threaded through generate.sh and list.sh. list_projects also
> gracefully degrades (warning + skip) when only v1 is available,
> since `compose ls` is a v2-only subcommand.
> ```

---

## Phase 3: Testing

### Agent-run verification (non-destructive)

| # | Test                          | Command                                                                                       | Expected                                       | Result   | Time  |
|---|-------------------------------|-----------------------------------------------------------------------------------------------|------------------------------------------------|----------|-------|
| 1 | bash -n syntax, all 5 files   | `bash -n docker-ops.sh lib/args_parser.sh lib/container_ops.sh operations/{generate,list}.sh` | exit 0 each                                    | PASS (5/5) | 22:34 |
| 2 | shellcheck per-edited file    | `shellcheck -x --severity=warning <file>`                                                     | no new warnings vs baseline                    | PASS (counts unchanged) | 22:34 |
| 3 | shellcheck full-repo total    | sum across all 18 tracked .sh files                                                           | == 533 (chunk-0 baseline)                      | **PASS** (533) | 22:34 |
| 4 | `_compose_bin` happy path     | source function, call with no env                                                             | returns `docker compose`, exit 0               | PASS     | 22:36 |
| 5 | `_compose_bin` env override   | `DOCKER_OPS_COMPOSE_BIN="custom --opt" _compose_bin`                                          | returns `custom --opt`, exit 0                 | PASS     | 22:36 |
| 6 | `_compose_bin` failure path   | `PATH=/nonexistent _compose_bin` (no compose binary anywhere)                                 | returns empty, exit 1                          | PASS     | 22:37 |
| 7 | route_operation case shape    | code reading of `docker-ops.sh:121-135`                                                       | 1:1 mapping for generate/install/reinstall/update | PASS  | 22:35 |
| 8 | validate_operation contains reinstall | grep `valid_operations` in args_parser.sh                                              | yes                                            | PASS     | 22:35 |
| 9 | --reinstall flag wired        | grep `--reinstall\)` in args_parser.sh                                                         | yes, sets OPERATION="reinstall"                | PASS     | 22:35 |
| 10 | `get_container_operation_record` returns `""` for missing key | `jq -r '.state.operations["missing"] // empty' <state> \| wc -c` against the user's live state file | exit 0, output empty (0 bytes), `[[ -z $out ]]` true | PASS | 22:52 |
| 11 | `get_container_operation_record` baseline (with fix) — state.sh syntax + lint | `bash -n lib/state.sh` + `shellcheck -x --severity=warning lib/state.sh` | exit 0; warning count unchanged at 50 | PASS | 22:53 |

### Per-file shellcheck snapshot (after chunk 2)

```
  17  docker-ops.sh                  (unchanged from chunk 1)
   2  lib/config.sh
   7  lib/logging.sh
  50  lib/state.sh
  63  lib/yaml_parser.sh
  64  lib/container_ops.sh           (unchanged, _compose_bin clean)
  22  lib/utils.sh
  24  lib/tracing.sh
   9  lib/args_parser.sh             (unchanged, +reinstall flag clean)
  47  operations/cleanup.sh
  41  operations/generate.sh         (unchanged net)
  56  operations/install.sh
   5  operations/list.sh             (unchanged net)
   8  operations/logs.sh
  48  operations/start.sh
  25  operations/status.sh
  45  operations/stop.sh
   0  tests/smoke.sh
  ----
 533  TOTAL  (identical to chunk 0/1 baseline)
```

Net-zero lint regression for the third consecutive chunk.

### User-run tests (please execute and report back)

| # | Test                              | Command                                                                                          | Expected outcome                                                                                                                                                                                  | Time when written |
|---|-----------------------------------|--------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------|
| 1 | smoke regression                  | `bash docker-ops-manager/tests/smoke.sh`                                                         | All 6 tests pass; exit 0                                                                                                                                                                          | 22:40             |
| 2 | install reaches install.sh, clean name | `./docker-ops-manager/docker-ops.sh install completely-new-name-i-just-made-up`             | Section header `--- Install container: ... ---` (proves routing), followed by **`No information found for container 'completely-new-name-i-just-made-up'`** and the hint `Use 'generate' to create a new container from YAML`. Tag in log line is `[INSTALL]`, not `[GENERATE]`. After step 6, branch 2 is reachable; pre-step-6 every clean name landed wrongly on branch 3. | 22:55             |
| 3 | reinstall accepted                | `./docker-ops-manager/docker-ops.sh reinstall completely-new-name-i-just-made-up`               | No `Invalid operation: reinstall` error. Section header followed by `No information found for container ...` from `reinstall_container`.                                                          | 22:55             |
| 4 | --reinstall long flag             | `./docker-ops-manager/docker-ops.sh --reinstall completely-new-name-i-just-made-up`             | Same as test 3                                                                                                                                                                                    | 22:55             |
| 5 | compose v2 detected               | `bash -c 'source docker-ops-manager/lib/container_ops.sh 2>/dev/null; _compose_bin; echo'`        | Prints `docker compose` on a fresh line                                                                                                                                                           | 22:40             |
| 6 | generate from existing example    | `./docker-ops-manager/docker-ops.sh generate docker-ops-manager/examples/simple-app.yml --no-start` | Should now reach the compose v2 path. Will likely create the **first** service only (multi-service fix is chunk 3); look for **no "docker-compose is not installed" error** — that bug is now gone. Container `docker-ops-nginx-web` should appear in `docker ps -a` in Created state. | 22:40 |
| 7 | env override                      | `DOCKER_OPS_COMPOSE_BIN="docker compose" ./docker-ops-manager/docker-ops.sh generate docker-ops-manager/examples/simple-app.yml --no-start` | Same as test 6                                                                                                                                                                                    | 22:40             |

If test 1 still says `6 passed, 0 failed` and tests 2-3 don't error out as "Invalid operation" / "YAML file required for generate", chunk 2 is good.

Test 6 will write to your Docker state. If you'd rather not bring up containers right now, skip 6/7 — chunk 3 will provide a more thorough generate workflow against the same example.

---

## Phase 4: Handoff

**Completed:** 2026-05-19 23:00

### Files touched

| Path                                          | Change                                                                                |
|-----------------------------------------------|---------------------------------------------------------------------------------------|
| `docker-ops-manager/docker-ops.sh`            | `route_operation()` — split `generate\|install` alias; add `reinstall` case          |
| `docker-ops-manager/lib/args_parser.sh`       | `validate_operation()` — add `reinstall` to `valid_operations`; add `--reinstall` flag |
| `docker-ops-manager/lib/container_ops.sh`     | NEW function `_compose_bin()` at top of file (env override → v2 → v1 → fail)         |
| `docker-ops-manager/lib/state.sh`             | `get_container_operation_record()` — append `// empty` to jq lookup so missing keys return `""` instead of literal `"null"`; fixes all 7 callers' empty-check logic |
| `docker-ops-manager/operations/generate.sh`   | Replaced hardcoded v1 check + invocations with `_compose_bin` resolution            |
| `docker-ops-manager/operations/list.sh`       | `list_projects()` — use `_compose_bin`; warn + skip if v1-only or absent             |
| `docker-ops-manager/docs/chunk_2_edit.md`     | NEW — this doc                                                                       |

### Before moving to chunk 3, please:

1. Review the diff. The five edited code files all touch self-contained sections; should be easy to scan.
2. Run **User-run tests 1 and 5** at minimum. Tests 2-4 give extra confidence the install/reinstall routes work. Tests 6-7 actually generate a container — optional.
3. Commit if satisfied. Three small commits give the cleanest history (one combined is fine):

   ```
   fix(route): wire install/reinstall to their own handlers

   route_operation() aliased `install` to `handle_generate`, so the
   install-from-state path in operations/install.sh was unreachable
   from the CLI. `reinstall` was also missing from validate_operation
   and parse_arguments.

   Splits routing 1:1 to handle_install / handle_reinstall,
   adds "reinstall" to valid_operations, and exposes --reinstall flag.
   ```

   ```
   feat(compose): add _compose_bin helper, support v2 plugin

   generate.sh hardcoded `docker-compose` (v1), so a clean Docker
   Desktop install (which ships only the v2 plugin) aborted every
   generate. Introduces _compose_bin in lib/container_ops.sh with
   resolution order: $DOCKER_OPS_COMPOSE_BIN -> `docker compose`
   (v2) -> `docker-compose` (v1) -> fail.

   Threaded through generate.sh and list.sh. list_projects also
   gracefully degrades (warning + skip) when only v1 is available,
   since `compose ls` is a v2-only subcommand.
   ```

   ```
   fix(state): get_container_operation_record return "" not "null"

   jq -r emits the literal string "null" for missing keys, which
   defeated every caller's [[ -z "$record" ]] check (7 call sites
   across install/reinstall/update/status flows). Appending `// empty`
   to the jq filter makes a missing key produce no output instead,
   so the documented empty-check semantics actually hold.

   Surfaced during chunk 2 verification: `install <clean-name>`
   misrouted from branch 2 (no record) to branch 3 (no yaml_source),
   showing a misleading error.
   ```

4. Reply **`next`** to start chunk 3 (multi-container fixes), **`iterate <feedback>`** to adjust, or **`pause`**.

### Caveats / known issues

- `install_container` still **fails if the container already exists** with an error suggesting `reinstall`. The plan defers wiring `--force` to install/stop to chunk 4. So today's install is "install-from-state, fails if exists"; reinstall is the destructive variant. Acceptable for chunk 2 — chunk 4 will offer `install --force` as a unified path.
- `install_container` does **not** fall back to image-based install when a state record exists but its `yaml_source` is empty/null. A separate function `install_container_from_image` exists in [`operations/install.sh`](../operations/install.sh) but isn't reached by the CLI `install` path. Discovered during chunk-2 verification — capturing for `TECHNICAL_DEBT.md` (chunk 8). The current behaviour (clean error: "No YAML source found for container 'X'") is at least honest now that the state.sh fix surfaces the right branch in the right cases.
- `install_multiple_containers` and `reinstall_multiple_containers` still return 0 on partial failure (the batch exit-code bug). Deferred to chunk 4.
- Help text in `lib/args_parser.sh` does not yet mention the new `--reinstall` long flag in its per-command help. Adding a `reinstall` block to `print_command_help` is small but scope-creeps this chunk; deferring to chunk 5 (polish) or `TECHNICAL_DEBT.md`.
- `_compose_bin` resolution probes `docker compose version` on every call. This shells out and adds a few hundred ms per invocation. In practice `_compose_bin` is called once per generate / list operation, so the cost is negligible; if it ever appears in a hot loop, memoize via a global like `__DOCKER_OPS_COMPOSE_BIN_CACHE`.
- The shellcheck total stayed flat at **533** for the third chunk in a row. We will start reducing it incidentally in chunk 4 when we touch some of the SC2155 sites for `--force`/`--timeout` wiring.
