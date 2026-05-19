# Chunk 0 — Baseline & Smoke Test Skeleton

**Started:** 2026-05-19 18:53
**Completed:** 2026-05-19 19:32

> This is the first chunk in the docker-ops-manager finalization plan. Its structure
> is mirrored in [`chunk_template.md`](chunk_template.md) — copy that template when
> starting any new chunk and populate as you work.

---

## Phase 1: Problem & Planned Actions

### Problem

We are about to make a series of fixes across 8 subsequent chunks. We need a deterministic, fast, repeatable way to verify "did I break something that already worked?" between every chunk. Without it, regressions sneak in.

The repo already has `tests/test_runner.sh` and a category suite under `tests/{unit,integration,functional,security,performance}/`, but per the earlier audit:

- They target a non-existent `docker_mgr.sh` / `docker_ops_manager.sh` (the actual file is `docker-manager.sh`).
- They test APIs that no longer exist in `lib/config.sh` / `lib/yaml_parser.sh`.
- They are effectively stale.

Rather than fix that legacy suite right now, we add a thin, dependency-free **smoke test** that exercises the four most basic operations of today's `docker-manager.sh`. This is the **baseline gate** every subsequent chunk has to keep green.

### Planned actions

- Add `docker-ops-manager/tests/smoke.sh`:
  - Plain bash; no test framework; self-contained.
  - Targets `${DOCKER_OPS_BIN:-$REPO_DIR/docker-manager.sh}` so later chunks can flip the env var when the file is renamed in chunk 1.
  - Four baseline assertions (no Docker daemon needed for these):
    1. `-h` / `help` → exit 0, output matches `Usage|USAGE|usage`.
    2. `-v` / `--version` → exit 0, output matches `[0-9]+\.[0-9]+\.[0-9]+`.
    3. `env` → exit 0, output matches `Configuration Directory|Environment Variables`.
    4. `list containers` → exit 0 (Docker daemon must be reachable; this is the only Docker-using step in the baseline).
  - Coloured pass/fail output, summary footer, exit code 0 only if all pass.
- Make `smoke.sh` executable (`chmod +x`).
- Agent-run syntax check (`bash -n`) — shellcheck is not installed locally; that's fine for chunk 0.
- Hand off to user with command to run smoke and capture baseline behaviour.

### Why this skeleton size

Chunks 1-5 will progressively make broken things work; the smoke test will grow with them:

- **Chunk 3** extends smoke with multi-container assertions (generate multi-service compose, status N containers, logs N containers).
- **Chunk 4** extends smoke with intentional-failure assertions (verify non-zero exit codes on bad input).
- **Chunk 7** wires smoke into GitHub Actions CI.

For chunk 0 we only need just enough to detect "did the rename in chunk 1 break -h?" type regressions.

---

## Phase 2: Execution

### Step 1 — Inspect existing infrastructure (18:54)

- Read `tests/test_no_start_flag.sh` to match the colour / pass-fail-counter idiom already used in the repo.
- Confirmed via `lib/args_parser.sh` (lines 32-42) that both `--help|-h` and `--version|-v` short-circuit with `exit 0` *before* `initialize_system()` runs, so they do not touch `~/.config/docker-ops-manager/` — safe to run without side effects.
- Confirmed `env`, `help` (as a positional operation), and `list containers` *do* go through `initialize_system()` and will (re-)create the user config dir; this is expected normal use, not a side-effect to avoid.
- Confirmed `tests/test_runner.sh` only scans `tests/{unit,integration,functional,security,performance}/test_*.sh` — a top-level `tests/smoke.sh` won't accidentally collide with the legacy suite.

### Step 2 — Create chunk doc (18:55)

Created `docs/chunk_0_edit.md` with Phase 1 written first (problem + planned actions). This file is the audit trail for the chunk and grows incrementally through the remaining phases.

### Step 3 — Create the smoke test (19:00)

Created `tests/smoke.sh` (~150 lines) with the following structure:

```text
1. Resolve target script:
     $DOCKER_OPS_BIN  if set         (explicit override)
     → docker-ops.sh  if executable  (post chunk 1)
     → docker-manager.sh             (chunk 0 / pre rename)
     → exit 2 if none found
2. Output helpers:
     - ANSI colour only when stdout is a TTY (CI-friendly)
     - Pass / Fail counters
     - Per-test RESULTS array for the footer summary
3. Helpers:
     - run_test_exit  name expected_exit cmd...        (exit-code only)
     - run_test_grep  name expected_exit pattern cmd...  (exit + regex match)
4. Pre-flight banner:
     - Smoke target, repo root, bash version, docker presence
     - Exit 2 if main script missing or non-executable
5. Baseline tests (6 total):
     - help_short_flag    -h        →  exit 0  +  /Usage|USAGE|usage/
     - help_operation     help      →  exit 0  +  /Usage|USAGE|usage/
     - version_flag       --version →  exit 0  +  /[0-9]+\.[0-9]+\.[0-9]+|[Vv]ersion/
     - version_short      -v        →  exit 0  +  same
     - env_operation      env       →  exit 0  +  /Configuration Directory|Environment Variables/
     - list_containers    list containers  →  exit 0   (exit code only; Docker required)
6. Summary footer:
     - "Summary: <P> passed, <F> failed, total <P+F>"
     - Each test name on its own line with PASS / FAIL prefix
     - Exit 0 only if FAILED == 0
```

Key design choices:

- **`set -uo pipefail` (no `-e`)** so a failing test doesn't abort the suite — we want a full picture.
- **TTY-aware colour** so CI logs aren't littered with ANSI noise.
- **`DOCKER_OPS_BIN` env override + fallback chain** so chunk 1's rename is a no-op for the smoke test.
- **Truncate failure output to 10 lines** to keep the log scannable.
- **Exit 2 = pre-flight failure** distinct from exit 1 = test failure.

### Step 4 — Make executable + syntax check (19:05)

```bash
chmod +x docker-ops-manager/tests/smoke.sh
bash -n docker-ops-manager/tests/smoke.sh   # exit 0
```

Both clean.

### Step 5 — Lint cleanup (19:06)

Cursor's built-in shellcheck integration flagged `YELLOW` colour variable as unused. Dropped it from the colour block. Re-ran lint → clean. Re-ran `bash -n` → clean.

This is the first hint that even though `shellcheck` isn't on the local `PATH`, it's available in the editor's lint pipeline, so we get warnings as we go. The CI workflow (chunk 7) will still install shellcheck explicitly so the gating is reproducible outside the editor.

### Step 6 — shellcheck baseline (19:13)

User provisioned shellcheck at `/Users/experimentalist/binaries/shellchck/shellcheck` (v0.11.0). After clearing the macOS Gatekeeper quarantine, the binary ran cleanly.

Ran shellcheck across the whole codebase to capture a baseline lint snapshot. `tests/smoke.sh` is **CLEAN** (0 warnings). The legacy codebase carries 533 warnings, dominated by one mechanical pattern (SC2155). Captured in detail below in Phase 3 so we have a numeric anchor for any "did chunk N change the lint surface" question later.

### Step 7 — Extract canonical chunk template (19:30)

After user feedback that chunk 0's audit doc should serve as a "single reference" for subsequent chunks, distilled the structure into a reusable template at [`docs/chunk_template.md`](chunk_template.md). The template captures:

- Required structure: Title, Started/Completed, Phase 1 (Problem + Planned actions), Phase 2 (≥1 Step), Phase 3 (Agent-run + User-run tables), Phase 4 (Files touched + Before-moving + Caveats).
- Optional "Why this scope" subsection in Phase 1 (used in chunk 0 for the smoke-test sizing rationale).
- Commit-suggestion block as an HTML-comment template inside Phase 2.
- Iteration appendix template at the bottom for when a chunk needs adjustment after handoff (append `## Iteration <K>`, never mutate Phases 1-4 in place — preserves the audit trail).

Workflow for chunks 1-8: `cp docs/chunk_template.md docs/chunk_<N>_edit.md`, replace placeholders, populate as work progresses.

This step is a small Phase-1-style retrospective enhancement to chunk 0 — done because the cost is trivial and the value compounds across the 8 remaining chunks.

Also fixed two minor structural drifts in this very doc:
- Top `Completed:` field was still `_(filled at Phase 4)_`; now reflects the real timestamp.
- User-run tests table was missing the `Time when written` column the plan template specified; added.

---

## Phase 3: Testing

### Agent-run verification (non-destructive)

| # | Test                     | Command                                                                | Expected | Result | Time  |
|---|--------------------------|------------------------------------------------------------------------|----------|--------|-------|
| 1 | bash syntax check        | `bash -n docker-ops-manager/tests/smoke.sh`                            | exit 0   | PASS   | 19:05 |
| 2 | smoke.sh executable bit  | `[[ -x docker-ops-manager/tests/smoke.sh ]]`                           | true     | PASS   | 19:05 |
| 3 | editor lint (shellcheck) | Cursor lint pipeline                                                   | no warnings | PASS (post-Step 5 fix) | 19:06 |
| 4 | target-resolution review | code reading: `DOCKER_OPS_BIN` env → ops → manager → exit 2            | logic correct | PASS | 19:06 |
| 5 | help/version short-circuit review | `lib/args_parser.sh:32-42`: `-h` / `-v` `exit 0` before `initialize_system` | no side effects on those two tests | PASS | 19:06 |
| 6 | shellcheck CLI on smoke.sh | `shellcheck -x tests/smoke.sh`                                       | exit 0, no output | **PASS — CLEAN** | 19:13 |

### Shellcheck baseline (existing codebase, severity >= warning)

This is the "before chunk 1" snapshot. Counts are warnings only; informational/style notes are excluded. Total **533**. Chunk 7 CI will turn this into a gate; whether we ratchet it down to zero or just freeze at this number is decided when we write the CI workflow.

```
   17  docker-manager.sh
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
    0  tests/smoke.sh   ← chunk 0 deliverable, clean
   ----
  533  TOTAL
```

Top warning codes (across all 533):

| Count | Code   | Meaning                                                                    |
|-------|--------|----------------------------------------------------------------------------|
|  493  | SC2155 | Declare and assign separately to avoid masking return values (mechanical) |
|   20  | SC2034 | Variable appears unused                                                    |
|    7  | SC2207 | Prefer mapfile/read -a over word-splitting array assignment                |
|    4  | SC2178 | Variable assigned to but used as array                                     |
|    4  | SC2128 | Expanding array without index gives first element                          |
|    2  | SC1090 | ShellCheck can't follow non-const source                                   |
|    3  | misc   | SC2188 / SC2184 / SC2120                                                   |

The ~493 SC2155 occurrences are a single mechanical refactor (`local x=$(cmd)` → `local x; x=$(cmd)`). Deferred to TECHNICAL_DEBT.md unless one shows up *inside* a function we're already touching in another chunk — in which case we'll fix it inline.

### User-run tests (please execute and report back)

| # | Test                  | Command                                                  | Expected outcome | Time when written |
|---|-----------------------|----------------------------------------------------------|------------------|-------------------|
| 1 | run smoke as-is       | `bash docker-ops-manager/tests/smoke.sh`                 | All 6 tests should pass against the current `docker-manager.sh`. The 5th test (`env_operation`) will (re-)create `~/.config/docker-ops-manager/` if missing — that's normal. The 6th test (`list_containers`) requires Docker daemon to be reachable. | 19:08 |
| 2 | inspect summary footer | last lines of output                                     | `Summary: 6 passed, 0 failed, total 6` and `RESULTS:` lines all `PASS …`. Exit code 0. | 19:08 |
| 3 | env-var override sanity (optional) | `DOCKER_OPS_BIN=/nonexistent bash docker-ops-manager/tests/smoke.sh` | Pre-flight aborts with `ERROR: cannot locate main script` and exit code 2. | 19:08 |

If any of tests 1-2 fail, please share the output — that's the **baseline failure mode** we'll need to keep in mind through subsequent chunks. (It's unlikely on chunk 0, since these four operations were not affected by any of the bugs the audit found.)

---

## Phase 4: Handoff

**Completed:** 2026-05-19 19:08

### Files touched

| Path                                                      | Change                                          |
|-----------------------------------------------------------|-------------------------------------------------|
| `docker-ops-manager/docs/chunk_0_edit.md`                 | NEW — this doc (chunk audit trail)              |
| `docker-ops-manager/docs/chunk_template.md`               | NEW — reusable template for chunks 1-8          |
| `docker-ops-manager/tests/smoke.sh`                       | NEW — smoke test skeleton (executable, +x)      |

No existing files were modified.

### Before moving to chunk 1, please:

1. Run **User-run test 1** above and confirm exit code 0 with 6 passes.
2. Optionally run **User-run test 3** to confirm the env-override path.
3. Inspect both new files for anything you'd like adjusted (style, behaviour).
4. Commit if satisfied. Suggested commit message:

   ```
   test(smoke): add baseline smoke test and chunk-doc scaffolding

   Adds tests/smoke.sh as the regression gate that every subsequent
   chunk in the finalization plan must keep green. Covers the four
   side-effect-free CLI surfaces of docker-manager.sh: -h / -v / env /
   list containers. Self-contained bash; no test framework required.

   Target resolution honours $DOCKER_OPS_BIN, then docker-ops.sh
   (post chunk 1), then docker-manager.sh (chunk 0). Chunk 1 won't
   need to touch this test when it renames the main script.

   Also adds:
     - docs/chunk_0_edit.md  — per-chunk audit document for this chunk
     - docs/chunk_template.md — canonical structure to copy for chunks 1-8
   ```

5. Tell me **`next`** to start chunk 1 (Trap fix + script rename),
   **`iterate <feedback>`** to adjust this chunk in place, or
   **`pause`** to stop.

### Caveats / known issues

- `shellcheck` (v0.11.0) is now available at `/Users/experimentalist/binaries/shellchck/shellcheck` but **not on `PATH`**. For convenience across remaining chunks, consider symlinking it:
  ```bash
  ln -sf /Users/experimentalist/binaries/shellchck/shellcheck ~/.local/bin/shellcheck
  # or: mkdir -p ~/bin && ln -sf ... ~/bin/shellcheck   (whichever dir is in your PATH)
  ```
  Or `brew install shellcheck` for a fully-signed/managed install. Either way, the CI workflow in chunk 7 will install it explicitly so we don't depend on the local setup.
- The smoke test does not yet exercise `generate → status → logs → stop → start → cleanup` end-to-end. That extension lands in chunks 3-4 once the multi-container and exit-code bugs are fixed.
- The 5th test creates `~/.config/docker-ops-manager/` if it doesn't exist. If you'd prefer a hermetic temp dir, say so and I'll add a `--scratch` mode that sets `DOCKER_OPS_CONFIG_DIR` to a `mktemp -d` directory.
- The help/version tests use a broad regex (`Usage|USAGE|usage`) intentionally — chunk 1's rename will change the help text from `./docker_mgr.sh` to `./docker-ops.sh`, but the word "Usage" will remain.
- The 533-warning baseline in Phase 3 is a *reference number*, not a budget. We're not making the whole codebase shellcheck-clean in this 12h pass; the bulk (493 of 533) is one mechanical SC2155 pattern, deferred to `TECHNICAL_DEBT.md`. Chunks 1-5 will reduce this number slightly as a side effect of the targeted fixes; chunk 7 will turn the final number into either a freeze gate or a slow ratchet.

