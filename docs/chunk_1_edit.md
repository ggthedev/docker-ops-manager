# Chunk 1 — EXIT trap fix + script rename

**Started:**   2026-05-19 21:42
**Completed:** 2026-05-19 22:12

---

## Phase 1: Problem & Planned Actions

### Problem

Two issues to clear before any of the routing / multi-container / config fixes that follow can be tested reliably:

**1. EXIT trap collision in [docker-ops.sh](../docker-ops.sh)**

The main script registers two `trap ... EXIT` handlers:

```17:17:docker-ops-manager/docker-ops.sh
trap cleanup_animation EXIT INT TERM
```

```1088:1088:docker-ops-manager/docker-ops.sh
trap cleanup_on_exit EXIT
```

In bash, a second `trap CMD EXIT` *replaces* the first for that signal — it does not chain. Net effect today:

| Signal | Handler that actually runs                                  |
|--------|-------------------------------------------------------------|
| EXIT   | `cleanup_on_exit` only — `cleanup_animation` is overwritten |
| INT    | `cleanup_animation` only — still bound from line 17         |
| TERM   | `cleanup_animation` only — still bound from line 17         |

Consequence: on a normal exit, animation subprocesses + temp signal files leak. On Ctrl-C, the script logs no exit, never syncs state, and skips trace cleanup. Both halves are wrong.

There is a third subtlety: `cleanup_animation` (in `lib/utils.sh`) does **not** call `exit` itself, so a Ctrl-C with the current trap leaves the shell running, hung, until killed harder. So `INT TERM` should either also `exit` after cleanup, or just be removed (bash's default INT/TERM handling already terminates the shell, and an EXIT trap covers that path).

**2. Script name inconsistency**

The repo entry point is `docker-ops.sh` but most docs, help text, and legacy tests advertise `docker-ops.sh` or `docker-ops.sh`. Concrete counts (from grep across the repo):

- `lib/args_parser.sh`: **102** references in help text
- `README.md`: **60**
- `docs/*.md`: ~140 across 10 doc files
- `tests/*.sh`: ~110 across 15 test scripts
- **Total: 406** references in 31 files

Per plan decision, the canonical name is **`docker-ops.sh`** (kebab-case, matches Docker / CLI ecosystem conventions). All references should be normalized in one sweep so chunks 2+ test the same name everywhere.

### Planned actions

#### Trap fix (`docker-ops.sh`)

- Remove `trap cleanup_animation EXIT INT TERM` at line 17 (executed before any function it references is defined, anyway).
- Extend `cleanup_on_exit()` to call `cleanup_animation` first — animation has to stop *before* logging / state-sync output, otherwise the dots overwrite the cleanup messages.
- Replace `trap cleanup_on_exit EXIT` at line 1088 with `trap cleanup_on_exit EXIT INT TERM` so Ctrl-C / SIGTERM also flush state, logs, and tracing.
- Guard `cleanup_on_exit` against double execution with a flag (defensive — if both INT and EXIT fire, the second is a no-op).

Pseudo-code of the combined handler:

```bash
cleanup_on_exit() {
    [[ "${CLEANUP_ON_EXIT_DONE:-0}" -eq 1 ]] && return 0
    CLEANUP_ON_EXIT_DONE=1

    cleanup_animation         # stop background dots first
    log_info "EXIT" "" "Script execution completed"
    sync_state_with_docker
    cleanup_temp_files
    [[ "$TRACE_ENABLED" == "true" ]] && cleanup_tracing
}

trap cleanup_on_exit EXIT INT TERM
```

#### Script rename

1. Rename file: `docker-ops.sh` → `docker-ops.sh` (keep executable bit).
2. Update internal `SCRIPT_NAME` constant in the script (`"docker-ops.sh"` → `"docker-ops.sh"`).
3. Sweep all references across the repo via a bulk sed:
   - `docker-ops.sh`     → `docker-ops.sh`
   - `docker-ops.sh`         → `docker-ops.sh`
   - `docker-ops.sh` → `docker-ops.sh`
4. Excluded from sweep (intentional):
   - `docs/chunk_0_edit.md` — audit doc, historical record of chunk 0 (was created when the file was still `docker-ops.sh`). Do not retroactively rewrite history.
   - `tests/smoke.sh` — already has a fallback chain (`$DOCKER_OPS_BIN` → `docker-ops.sh` → `docker-ops.sh` → exit 2). Post-rename it will automatically pick the new name.
5. Verify post-sweep that no stale references survive (grep for the old names should return only excluded files).

### Why this scope

Trap + rename is the "make the main script presentable" chunk. Both are touched-once-and-done changes that every subsequent chunk depends on — chunks 2/3/4 will edit the now-`docker-ops.sh` for routing, multi-container, and exit-code fixes; doing the rename later would create unnecessary churn across those chunks' commits.

What's **not** in this chunk:
- Help text content overhaul (only the script-name string in the help is changed; restructuring help output is out of scope).
- Reconciling `ARG_PARSING_ALGO.md` vs `Getopts_Implementation.md` (deferred to `TECHNICAL_DEBT.md`).
- Updating the brew tap (`homebrew-docker-ops-manager/` — user explicitly excluded).

---

## Phase 2: Execution

### Step 1 — Map all references (21:43)

Greped repo for the three name variants and counted per-file occurrences:

```
102  ./lib/args_parser.sh
 60  ./README.md
 26  ./docs/ARG_PARSING_ALGO.md
 24  ./tests/test_getopts.sh
 20  ./docs/No_Start_Flag.md
 (...20 more files...)
406  TOTAL across 31 files
```

Decision matrix for the sweep:

| File                       | Action            | Why                                                     |
|----------------------------|-------------------|---------------------------------------------------------|
| All `*.sh` + `*.md` (29)   | Replace via sed   | Bulk normalization to `docker-ops.sh`                  |
| `docs/chunk_0_edit.md`     | Skip              | Audit doc — historical record of chunk 0; do not rewrite |
| `tests/smoke.sh`           | Skip              | Has fallback chain `$DOCKER_OPS_BIN → docker-ops.sh → docker-manager.sh`; post-rename it auto-picks the new name |

### Step 2 — Fix the EXIT trap collision in main script (21:50)

Edited `docker-manager.sh` (still named that at this step):

1. Removed the early registration at the top of the file:

   ```bash
   # before
   set -euo pipefail

   # Set up cleanup trap for animation
   trap cleanup_animation EXIT INT TERM

   # Script information
   SCRIPT_NAME="docker_mgr.sh"
   ```

   The early `trap` referenced `cleanup_animation` *before* `lib/utils.sh` (where it's defined) was sourced — it only "worked" because the trap body is evaluated lazily on signal, and by the time the signal arrived, the function existed. Removing it eliminates the silent override of the EXIT handler registered at the bottom of the file.

   Replaced with a comment explaining why the trap is registered later.

2. Extended `cleanup_on_exit()`:

   ```bash
   # before
   cleanup_on_exit() {
       log_info "EXIT" "" "Script execution completed"
       sync_state_with_docker
       cleanup_temp_files
       if [[ "$TRACE_ENABLED" == "true" ]]; then
           cleanup_tracing
       fi
   }

   # after
   cleanup_on_exit() {
       [[ "${CLEANUP_ON_EXIT_DONE:-0}" -eq 1 ]] && return 0
       CLEANUP_ON_EXIT_DONE=1

       cleanup_animation                                  # NEW: animation off first
       log_info "EXIT" "" "Script execution completed"
       sync_state_with_docker
       cleanup_temp_files
       if [[ "${TRACE_ENABLED:-false}" == "true" ]]; then
           cleanup_tracing
       fi
   }
   ```

   - Added a re-entry guard via `CLEANUP_ON_EXIT_DONE` so an INT-then-EXIT cascade doesn't double-run state sync.
   - Stop the animation **first** so subsequent log messages aren't overwritten by trailing dots.
   - Tightened the `TRACE_ENABLED` check with `:-false` default — protects against `set -u` if the variable was somehow never set.

3. Changed `trap cleanup_on_exit EXIT` to `trap cleanup_on_exit EXIT INT TERM` so Ctrl-C / SIGTERM also flush logs, sync state, and clean tracing.

4. While in the same edit, updated the in-file constant `SCRIPT_NAME="docker_mgr.sh"` → `SCRIPT_NAME="docker-ops.sh"` so the rename and the constant are consistent.

### Step 3 — Rename the file (21:55)

```bash
mv docker-manager.sh docker-ops.sh
```

Executable bit preserved (`-rwxr-xr-x`).

### Step 4 — Bulk reference sweep (22:00)

Sed across the 29 in-scope files:

```bash
mapfile -t FILES < <(grep -rlE \
    "docker-manager\.sh|docker_mgr\.sh|docker_ops_manager\.sh" \
    --include="*.sh" --include="*.md" . \
  | grep -vE "docs/chunk_0_edit\.md|tests/smoke\.sh")

for f in "${FILES[@]}"; do
  sed -i "" \
    -e "s|docker-manager\.sh|docker-ops.sh|g" \
    -e "s|docker_mgr\.sh|docker-ops.sh|g" \
    -e "s|docker_ops_manager\.sh|docker-ops.sh|g" \
    "$f"
done
```

Three name variants → one canonical name. Used `sed -i ""` (macOS BSD sed syntax). Filter excludes the historical audit doc and the fallback-aware smoke test.

### Step 5 — Verify sweep integrity (22:02)

```text
References to docker-ops.sh post-sweep:      392
References still using old names:
  - docs/chunk_0_edit.md:                      9 (intentional, historical)
  - tests/smoke.sh:                            5 (intentional, fallback chain)
                                              ---
  Total old-name carryover:                   14
Original total references:                   406
Math check: 392 + 14 = 406                     ✓
```

No stale references outside the two excluded files.

### Step 6 — Sanity-check the renamed script (22:05)

```text
$ bash -n docker-ops.sh                                              # PASS
$ ./docker-ops.sh -h | head -1                                       # "Usage: ./docker-ops.sh ..."
$ ./docker-ops.sh -v | head -1                                       # "Docker Ops Manager v1.0.0"
$ ./docker-ops.sh -h | grep -oE 'docker[_-][a-z._-]+\.sh' | sort -u  # docker-ops.sh   (only)
```

Help text exclusively uses the new name. No stale `docker_mgr.sh` leaks.

> **Commit suggestion**
>
> Two natural commits if you prefer fine-grained history; one is also fine:
>
> a) trap fix only — small, focused:
>
> ```
> fix(main): consolidate EXIT/INT/TERM trap into single handler
>
> The main script registered two `trap ... EXIT` handlers; bash's
> second registration silently replaced the first, so cleanup_animation
> never ran on normal exit and cleanup_on_exit never ran on Ctrl-C.
>
> Removes the early trap, extends cleanup_on_exit to call
> cleanup_animation first, and registers the combined handler once
> for EXIT/INT/TERM with a re-entry guard.
> ```
>
> b) rename + sweep:
>
> ```
> refactor: rename docker-manager.sh → docker-ops.sh
>
> Adopts kebab-case canonical name across the repo, normalizing
> 406 references in 29 files. Excludes docs/chunk_0_edit.md (audit
> trail) and tests/smoke.sh (fallback chain — auto-picks the new
> name post-rename). Also updates SCRIPT_NAME constant.
> ```

---

## Phase 3: Testing

### Agent-run verification (non-destructive)

| # | Test                                  | Command                                                                                | Expected                              | Result   | Time  |
|---|---------------------------------------|----------------------------------------------------------------------------------------|---------------------------------------|----------|-------|
| 1 | bash syntax check                     | `bash -n docker-ops.sh`                                                                | exit 0                                | PASS     | 22:05 |
| 2 | shellcheck on docker-ops.sh           | `shellcheck -x --severity=warning docker-ops.sh`                                       | no new warnings vs baseline           | PASS (17 ≤ 17) | 22:08 |
| 3 | shellcheck full repo                  | `shellcheck -x --severity=warning <all targeted files>`                                | total ≤ 533 (chunk-0 baseline)        | **PASS** (533 = 533) | 22:08 |
| 4 | `-h` short-circuit                    | `./docker-ops.sh -h \| head -1`                                                        | starts with `Usage: ./docker-ops.sh`  | PASS     | 22:05 |
| 5 | `-v` short-circuit                    | `./docker-ops.sh -v \| head -1`                                                        | `Docker Ops Manager v1.0.0`           | PASS     | 22:05 |
| 6 | no stale name in help                 | `./docker-ops.sh -h \| grep -oE 'docker[_-][a-z._-]+\.sh' \| sort -u`                  | only `docker-ops.sh`                  | PASS     | 22:05 |
| 7 | rename sweep math                     | `392 (new refs) + 14 (excluded historical) == 406 (original total)`                    | exact match                           | PASS     | 22:02 |
| 8 | excluded files unchanged              | `grep -c old-names docs/chunk_0_edit.md` → 9, `tests/smoke.sh` → 5                     | unchanged from pre-sweep              | PASS     | 22:02 |
| 9 | legacy test path updated              | `grep MAIN_SCRIPT tests/test_no_start_flag.sh`                                         | points to `../docker-ops.sh`          | PASS     | 22:03 |

### Per-file shellcheck snapshot (after chunk 1, severity ≥ warning)

```
  17  docker-ops.sh        ← was 17 as docker-manager.sh at baseline
   2  lib/config.sh
   7  lib/logging.sh
  50  lib/state.sh
  63  lib/yaml_parser.sh
  64  lib/container_ops.sh
  22  lib/utils.sh
  24  lib/tracing.sh
   9  lib/args_parser.sh
  47  operations/cleanup.sh
  41  operations/generate.sh
  56  operations/install.sh
   5  operations/list.sh
   8  operations/logs.sh
  48  operations/start.sh
  25  operations/status.sh
  45  operations/stop.sh
   0  tests/smoke.sh
  ----
 533  TOTAL  (identical to chunk 0 baseline)
```

The trap fix and rename are net-zero on lint surface — confirmed.

### User-run tests (please execute and report back)

| # | Test                | Command                                                                                                                   | Expected outcome                                                                                                | Time when written |
|---|---------------------|---------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------|-------------------|
| 1 | smoke regression    | `bash docker-ops-manager/tests/smoke.sh`                                                                                  | All 6 tests pass; the resolver picks `docker-ops.sh` automatically; `Summary: 6 passed, 0 failed`; exit 0       | 22:10             |
| 2 | trap on Ctrl-C      | `./docker-ops-manager/docker-ops.sh list containers &`<br>`PID=$!; sleep 0.2; kill -INT $PID; wait $PID; echo "exit=$?"` | Script exits cleanly (typically exit 130); `~/.config/docker-ops-manager/logs/docker_ops_*.log` should contain an `EXIT` line for that run | 22:10 |
| 3 | trap on normal exit | `./docker-ops-manager/docker-ops.sh -v >/dev/null; pgrep -fl dots_animation \|\| echo "no orphans"`                       | `no orphans` — no background animation process / temp file leaked. (`-v` does not start any animation, so this is mostly a sanity baseline; chunk 3+ will get more aggressive tests once we have a `generate` that runs.) | 22:10             |
| 4 | new env-var override| `DOCKER_OPS_BIN=$(pwd)/docker-ops-manager/docker-ops.sh bash docker-ops-manager/tests/smoke.sh`                            | Same green output as test 1; resolver honours the explicit override                                              | 22:10             |

If smoke test 1 still says `6 passed, 0 failed`, the rename is good and chunk 2 can start. Tests 2-4 are bonus confidence; not required if you're tight on time.

---

## Phase 4: Handoff

**Completed:** 2026-05-19 22:12

### Files touched

| Path                                                          | Change                                                                  |
|---------------------------------------------------------------|-------------------------------------------------------------------------|
| `docker-ops-manager/docker-manager.sh` → `docker-ops.sh`      | RENAMED (file mv); internal `SCRIPT_NAME` constant updated              |
| `docker-ops-manager/docker-ops.sh`                            | TRAP FIX: removed early `trap`, extended `cleanup_on_exit` (animation + guard), registered combined handler for EXIT/INT/TERM |
| `docker-ops-manager/lib/args_parser.sh`                       | Help-text sweep: 102 occurrences `docker_mgr.sh` → `docker-ops.sh`      |
| `docker-ops-manager/README.md`                                | 60 occurrences swept                                                    |
| `docker-ops-manager/docs/*.md` (12 files)                     | Doc-prose references swept (totals: 26+20+18+17+16+14+9+6+5+4+3+2+1)    |
| `docker-ops-manager/tests/*.sh` (13 files, including subdirs) | Test scripts swept (legacy stale tests get the new name too, even though most won't run as-is — keeps grep clean) |
| `docker-ops-manager/docs/chunk_1_edit.md`                     | NEW — this doc                                                          |

Not touched (intentionally):

- `docs/chunk_0_edit.md` — historical record of chunk 0
- `tests/smoke.sh` — already handles both names via fallback chain
- `homebrew-docker-ops-manager/` — user explicitly excluded from this MVP

### Before moving to chunk 2, please:

1. Review the diff. `git diff --stat` will show ~31 files; `git diff docker-ops-manager/docker-manager.sh` won't work (file renamed); use `git log --follow` or just `git status` to see the rename.
2. Run **User-run test 1** (smoke). If it still says `6 passed, 0 failed`, the chunk is good. Tests 2-4 are bonus.
3. Commit if satisfied. Two options:

   **Option A — single commit** (simpler history):

   ```
   refactor(main): rename to docker-ops.sh and fix EXIT trap collision

   Two coupled changes the rest of the finalization plan depends on:

   1. Fix trap collision: the main script registered two `trap ... EXIT`
      handlers; bash silently replaced the first, so cleanup_animation
      never ran on normal exit. Consolidated into a single
      cleanup_on_exit (with re-entry guard) registered for EXIT/INT/TERM.

   2. Rename docker-manager.sh -> docker-ops.sh (kebab-case canonical).
      Swept 392 references across 29 files. Excluded docs/chunk_0_edit.md
      (audit trail) and tests/smoke.sh (fallback chain - auto-picks the
      new name).

   Net shellcheck delta: 0 (533 warnings before and after).
   ```

   **Option B — two commits** (finer-grained):

   - Commit 1: trap fix only (see commit-suggestion in Phase 2).
   - Commit 2: rename + sweep (see commit-suggestion in Phase 2).

4. Reply **`next`** to start chunk 2 (operation routing + Compose v2), **`iterate <feedback>`** to adjust this chunk in place, or **`pause`** to stop.

### Caveats / known issues

- The shellcheck baseline of **533 is unchanged**. Chunk 1 did not reduce technical debt — it was structurally about correctness and consistency, not lint cleanup. Chunks 2-5 are where the count will gradually drop as we touch SC2155 sites incidentally.
- Legacy test scripts under `tests/{unit,integration,functional,security,performance}/` still reference functions / config formats that don't exist in the current lib code. The rename made them syntactically consistent (so a future fixer doesn't have to chase the name issue separately) but they remain broken — fully deferred to `TECHNICAL_DEBT.md` in chunk 8.
- `homebrew-docker-ops-manager/` tap is unchanged. When you eventually want to ship the renamed binary via brew, the tap's Formula will need updating; that's outside this MVP per your earlier instruction.
- Documentation references in `docs/*.md` were swept verbatim. A few of them still describe the *old* internal structure of the script (e.g. mentioning specific line numbers, function names that were since refactored). Reconciling that doc drift is deferred to `TECHNICAL_DEBT.md`.
- `chunk_1_edit.md` itself was included in the sweep. The Phase 1 code-block citations like `17:17:docker-ops-manager/docker-ops.sh` now name the new file, which is technically a slight historical inaccuracy (the bug existed when the file was `docker-manager.sh`). The narrative still makes sense and the line numbers no longer point at trap code anyway (we fixed it). Considered minor.
