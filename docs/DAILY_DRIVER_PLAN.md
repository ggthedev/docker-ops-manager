# Daily-Driver Plan — docker-ops-manager

**Created:** 2026-11-27
**Status:** Phase G (guardrails) is done as of 2026-11-27; progress is tracked in §8. No change has yet been made to the tool's own code. The pre-rework snapshot is commit `974d8e6`; the rework branch is `rework-claude-fable-5-2`. Use intent was confirmed with the user on 2026-11-27 (§3.1).
**Supersedes:** the remaining chunks (7, 9) of `.cursor/plans/finalize_docker-ops_mvp_928ad32d.plan.md`, and `docs/FUTURE_ROADMAP.md` phases 1–3.
**Evidence base:**
- [`brittle-areas-27-11-26.md`](brittle-areas-27-11-26.md): live-Docker behaviour.
- [`docs-reconciliation-27-11-26.md`](docs-reconciliation-27-11-26.md): every doc and the README checked against the code and against observed behaviour.

---

## 0. Summary

- **Where it stands:** the tool has a working skeleton (dispatch, logging, status panel, multi-target loops). But two everyday commands can destroy the wrong thing, `install`/`reinstall`/`update` are broken, and the Compose path fails on most real files. Its docs describe behaviour the code doesn't have.
- **Root causes:**
  1. Compose is re-implemented by slicing services into `/tmp`.
  2. Containers are identified by guessed names.
  3. `set -e` makes the error-handling code unreachable.
  4. A racy JSON state file is treated as a source of truth.
  5. The arg parser accepts conflicting operations.
- **Strategy:** make it a **thin, safe convenience layer over `docker` and `docker compose`**, not a re-implementation of them. Stay in Bash. Delete more than you write.
- **Size:** about 12–16 focused working days across 9 phases. The original estimate was 8–11 days over 7 phases; the 2026-11-27 decisions (§3.1) added a guardrails phase, a YAML generator phase and a project registry. Phase G (guardrails) comes first, then Phase 0 (safety), at half a day to a day.
- **Reuse:** about 58% of today's 12.5k code lines are retained (25% almost unchanged, 33% reworked). About 30% is replaced by roughly 720 new lines, and about 11% is deleted or frozen (§5). These shares predate the 2026-11-27 decisions, which keep more code: the custom-YAML parser and the interactive menu are now reworked instead of removed or frozen. Treat 58% as a floor and re-estimate at the end of Phase 2.
- **Fit:**
  - Local development: a good fit once phases 0–4 are done.
  - CI: a conditional fit, as a thin up/wait/down helper only.
  - Production: not recommended, even after the plan (§6).
  - Agreed staging (2026-11-27): macOS and CI are the targets now. Linux servers, then production, are goals to work towards and are not claimed until the preconditions in §6.1 are met.
- **Four helper agents** (comlog, design-doc generator, notes taker, Q&A handler) run alongside the work (§7). Ready-to-use definitions are in Appendix A.

| Phase | Goal | Effort | Gate |
|---|---|---|---|
| G | Guardrails: no AI tool can quietly break the code (added 2026-11-27). **Done.** | 1–1.5 d estimated; one session | The break-it-on-purpose drill rejects every seeded regression: 8 of 8 |
| 0 | Nothing can destroy what you didn't name | 0.5–1 d | Scenario tests S-SAFE-* green |
| 1 | Test harness + honest docs for the dangerous bits | 0.5 d | `tests/scenarios.sh` runs; README warnings fixed |
| 2 | Re-core Compose at project level, with folder and registry targeting | 2.5–3.5 d | All `examples/*.yml` up/down cleanly from any cwd |
| 3 | Reliability: errors, timeouts, signals, state | 1.5–2 d | Acceptance criteria A3–A8 |
| 4 | Daily-driver ergonomics | 1.5–2 d | `logs -f`, `exec`, `ps`, `down`, completion |
| 4b | YAML generator: wizard, one-liner, presets, export (added 2026-11-27) | 2–3 d | Every generated file passes `docker compose config -q` and comes up |
| 5 | Docs consolidation + design docs | 1 d | Reconciliation table all ✅ or archived |
| 6 | CI extras (the core CI moved into Phase G) | 0.25 d | Docs-drift check and PR summary on PRs |

---

## 1. Current behaviour at a glance

The full matrix is in [`docs-reconciliation-27-11-26.md`](docs-reconciliation-27-11-26.md). The headline mismatches:

| Area | README / docs say | Actual (verified 2026-11-27) |
|---|---|---|
| `generate <yaml> <name>` | Generates the named service | `<name>` is treated as a 2nd YAML file → "file not found" |
| `install` / `reinstall` / `update` | Recreate from stored YAML | `generate_from_yaml: command not found`; reinstall/update **delete first** |
| `cleanup <name>` | Removes `<name>` | Removes `last_container` |
| `cleanup all` / `nuke --force` / `-n -f` | "DANGER" / interactive nuke | Whole-host wipe incl. all volumes; `logs -f -n 100 x` triggers it with no prompt |
| Compose support | docker-compose / stack / custom YAML | Only files with `version:` **and** a top-level `volumes:`; relative mounts resolve to `/tmp`; no `container_name` → unmanageable |
| Readiness (`readiness_timeout.md`) | YAML > CLI > env > 60s; "running" if no healthcheck | CLI (always 60) wins; no healthcheck → waits the full 60s; doesn't detect crashes |
| `logs --lines`, `list --format json` | Documented | Rejected as unknown options; `-f` = force, `-n` = nuke |
| `config`, `state` | Show config / state summary | Routed to `env` / `status`; summary code is dead |
| Error handling (README) | "Robust… retry… state recovery" | `set -e` exits before error branches; corrupt state is never recovered |
| Troubleshooting (README) | "State inconsistencies: use `cleanup --all` to reset state" | That **removes every tool-managed container** |
| Tests (`tests/README.md`) | Smoke needs no daemon for 10/11 | About half the smoke tests need the daemon; smoke never creates a container |

---

## 2. Definition of "usable day to day" (acceptance criteria)

Every phase is gated by these. Each one maps to a scenario test (Phase 1).

| # | Criterion | Today |
|---|---|---|
| A1 | No command removes a resource the user didn't name, except `nuke`, which needs a TTY **and** a typed confirmation, even with `--force` | ❌ C1, C2, C4 |
| A2 | Every verb accepts any container name **or** Compose project and acts on exactly that | ❌ C2, H1 |
| A3 | `up`/`start` of a container without a healthcheck returns ≤ 5s after it's running; with a healthcheck, as soon as it's healthy; it fails ≤ 3s after the container exits | ❌ 65s |
| A4 | `stop` default worst case ≤ 12s (10s grace + overhead); `--stop-timeout N` honoured exactly | ❌ 61s, exit 124 |
| A5 | Ctrl-C exits within 1s with code 130 and never continues a destructive loop | ❌ continued 59s, exit 0 |
| A6 | Exit code 0 ⇔ every target succeeded; every failure prints one human-readable line to stderr | ❌ H5, M6 |
| A7 | Concurrent invocations never corrupt state; corrupt state is quarantined and rebuilt | ❌ 5/5 corrupt |
| A8 | `help`, `-v`, `env` work without a daemon; trivial commands ≤ 0.3s | ❌ need daemon; 0.3–0.7s |
| A9 | Piped/non-TTY output has no ANSI codes or animation; `NO_COLOR` honoured | ❌ |
| A10 | All `examples/*.yml` come up and go down cleanly from **any** cwd; relative paths resolve against the YAML's directory | ❌ |
| A11 | Docs and help text describe only behaviour the scenario suite proves | ❌ |

---

## 3. Guiding decisions

**Recommended (proceed unless you object):**

1. **Delegate to Compose rather than re-implement it.** Use whole-file `docker compose -f <abs> --project-directory <dir> -p <stable-name> up -d --wait`. That gives you ordering (`depends_on`), readiness (`--wait`), networks, volumes and relative paths for free, and makes FUTURE_ROADMAP phases 1–3 (parallelism, dependency ordering, rollback) unnecessary.
2. **Docker is the source of truth; state is a cache of convenience.** Identify containers by ID and by labels (`com.docker.compose.project`/`.service`, plus our own `io.docker-ops.managed=true`). State keeps only `last_target`, history, and `{project → abs_yaml}`.
3. **Stay in Bash.** After the re-core the code shrinks by about 30%, and most of the fragility (slicing, name-guessing, sync) goes with it. Revisit Go (TECHNICAL_DEBT §9.3) only if the tool is adopted beyond local development (§6).
4. **Drop `set -e`, keep `set -uo pipefail`.** The codebase is written in check-`$?` style, so let those checks run. The alternative, guarding hundreds of capture sites, is larger and easier to get wrong.
5. **Ship as 2.0.0 with documented breaking changes:**
   - `-n` / `-c` aliases removed.
   - The `cleanup all` positional removed.
   - `--timeout` split into `--wait-timeout` and `--stop-timeout`, keeping `--timeout` as a deprecated alias that maps to wait.
   - `generate <yaml> [service…]` semantics.
6. **Replace chunk 9 (Doxygen over about 280 functions) with the design-doc generator agent** (§7.2). Doxygen output for Bash is low-value. Design docs plus a CLI reference generated from `--help` are what a user and a reviewer actually read.

**Needs your call:**

| # | Decision | Options | Recommendation |
|---|---|---|---|
| D1 | Interactive `generate` menu (about 1.2k lines) | keep & maintain / freeze behind `generate --interactive` / delete | **Freeze**: keep working, no new investment, excluded from the acceptance criteria |
| D2 | "Custom YAML" (`containers:`) dialect | fix / remove | **Remove**: it never produced a working container; Compose covers it |
| D3 | Read-only git for the comlog agent | allow `git diff/status/log` / keep the MVP rule "agent runs no git at all" | **Allow read-only**: still no commits, branches or stashes |
| D4 | `generate --image` (`docker run` from an image) | keep / fold into `run` verb | **Keep** as `run --image`, record it in state, honour `--no-start` |
| D5 | Default scope of `cleanup`/`prune` | anything named / only `io.docker-ops.managed` resources | **Anything explicitly named; bulk ops only managed resources** |

D1–D5 were resolved on 2026-11-27. The answers are in §3.1, and where they differ from the recommendations above, §3.1 wins.

### 3.1 Decisions confirmed with the user (2026-11-27)

These came from a 12-question review of how the tool will actually be used. They override anything earlier in this plan that conflicts.

| Topic | Decision | Effect on the plan |
|---|---|---|
| Purpose | One tool for everything Docker: generate the YAML, bring it up, and manage every container, without remembering Docker syntax | Generation becomes a first-class feature (Phase 4b) |
| Targeting | An explicit name wins; otherwise the current folder's Compose project; otherwise an **error**. No silent "last container" guess. Projects can also be registered by name and used from anywhere. | Phase 2.3 gains folder and registry resolution; the Phase 4 "`last` semantics" row is replaced |
| Scope | **Now:** the tool only touches containers and projects it created (labelled `io.docker-ops.managed=true`). **Later:** any container on the host, behind a config switch. | Resolves D5 more strictly than recommended: named-but-unmanaged targets are refused for now |
| Platforms | **Now:** macOS (Docker Desktop) and CI. CI runs on Linux, so Linux compatibility is required from the start. **Later:** Linux servers, then production. | Phase G's CI runs on Ubuntu; §6 verdicts stand until their preconditions are met |
| Generator | Four ways in: interactive wizard, one-line flags, built-in presets, export of an existing container. It lives **inside** the tool as its own module, writes YAML only, and never calls Docker. | New Phase 4b. Resolves D1 (the menu becomes the wizard, reworked instead of frozen) and D4 (`--image` becomes the one-liner) |
| YAML formats | **Keep both** Compose and the custom format | Reverses the D2 recommendation. The custom format is translated to Compose in memory, so there is still one execution path. The audit found the custom path never produced a working container, so this is a rebuild on top of the existing parser, not a preservation. |
| Daily operations | Follow logs, shell/exec, pull-and-recreate, and a fast overview all matter. More will be added as usage grows. | Phase 4 stands; adding a verb must stay cheap, so each `operations/<verb>.sh` ships with help text and at least one test (guardrail rule I6) |
| CLI | A new subcommand-first CLI. Old verbs stay as aliases. The confusing short flags that select operations are removed. Version 2.0.0. | Confirms decision 5 |
| Command name | Installed as `docker-ops`, with `dops` as a short alias. Both names are free on PATH and in Homebrew. | Packaging detail for Phase 4 |
| Nuke | Follows from scope: requires a terminal and a typed confirmation, and removes only tool-managed resources. A host-wide wipe waits until scope is "any". | Tightens Phase 0.3 |
| Agents and git (D3) | An agent may commit on its own `rework-*` branch when asked. It never commits on `main`, never merges, and pushes only with the user's OK. | Supersedes "user-run git" in §4; details in [`LLM_GUARDRAILS_PROPOSAL.md`](LLM_GUARDRAILS_PROPOSAL.md) |
| Other AI tools | Codex CLI, Gemini CLI, agy and GitHub Copilot may work on this repo. Enforcement level chosen: local hooks, CI, and the user as merge gate. | New Phase G |
| Rework model | Claude Fable 5.2 at high effort, on branch `rework-claude-fable-5-2` | Recorded in commit trailers and [`agent-log/`](agent-log/README.md) |

---

## 4. Phases

Each phase runs on the existing chunk process: a `chunk_N_edit.md` per phase and a commit suggestion at stopping points. Git follows §3.1: the agent commits on its own rework branch when asked, and the user merges. Under every phase, "Agents" says which helper agents are involved (§7).

### Phase G — Guardrails for AI coding tools (1–1.5 days) — *before any refactor*

Added 2026-11-27, approved by the user and **built the same day**. The design, the measurements and the drill results are in [`LLM_GUARDRAILS_PROPOSAL.md`](LLM_GUARDRAILS_PROPOSAL.md). Day-to-day rules for anyone working in the repo are in [`../AGENTS.md`](../AGENTS.md).

| Step | Work |
|---|---|
| G1 | `AGENTS.md` as the single instruction file, with pointer files for each tool; fix the stale parent `CLAUDE.md` |
| G2 | `scripts/check.sh fast`: syntax, shellcheck ratchet, repo rules I1–I8, test-count ratchet |
| G3 | Versioned git hooks (`.githooks/`) and `scripts/setup-dev.sh` |
| G4 | GitHub Actions running the same script; branch protection on `main` (needs the branch pushed) |
| G5 | Contract-test skeleton, with today's known bugs on a known-failing list that each later phase shrinks |
| G6 | A drill that makes eight deliberate bad changes and confirms each is rejected |

**Exit criteria:** the drill rejects every seeded regression, and the results are recorded in the action log. **Met:** 8 of 8 rejected, a control change accepted, CI green on Linux and macOS.
**Left over:** branch protection on `main` (the user sets it in GitHub); merging the guardrails into `main`, since until then the local hooks don't cover a checkout of `main`; and a trial of a second AI tool under the guardrails.
**Why first:** the rework changes most of the code, possibly with more than one AI tool. The checks need to exist before that starts, and the known-failing list gives each later fix a measured before and after.
**Note on a baseline:** the shellcheck ratchet starts at 12 warnings (`shellcheck -x --severity=warning`, v0.11.0, at `974d8e6`). §8.1 lists 14 from an earlier run with a different invocation; the check script's command is the one that counts from here on.

### Phase 0 — Safety patch (0.5–1 day) — *do before any further daily use*

| Task | Where | Notes |
|---|---|---|
| 0.1 Reject a second operation (`conflicting operations: logs, nuke`); remove `-n`, `-c` short aliases; `help` consumes the remaining args verbatim | `lib/args_parser.sh:43-94, 191-199` | Closes C1 and C6 (`help -c` currently cleans `last_container`) |
| 0.2 A single cleanup name → that name | `docker-ops.sh:144-173` | Closes C2; route through `handle_container_operation` |
| 0.3 Delete the `cleanup all` positional; `nuke` requires `[[ -t 0 ]]` + typing `nuke`, even with `--force`; `DOCKER_OPS_ALLOW_NUKE=0` disables it entirely. Per §3.1, `nuke` removes only tool-managed resources until scope is "any" | `docker-ops.sh:150`, `operations/cleanup.sh` nuke/full | Closes C4 |
| 0.4 `install.sh` sources `generate.sh`; reinstall/update **create-then-swap**, never delete first; refuse when the yaml/service can't be resolved | `operations/install.sh:89,178-182,606-618` | Stops C3 data loss (full fix in Phase 2) |
| 0.5 INT/TERM traps exit 130/143 (keep the EXIT trap and the NOTE at L16-19) | `docker-ops.sh:1136` | Closes H3 |
| 0.6 State writes via `mktemp` in the same dir + `mkdir` lock; validate on load, quarantine `state.json.corrupt.<ts>`; remove the exit-trap sync | `lib/state.sh`, `docker-ops.sh:1128` | Closes C5, most of M2 |
| 0.7 `print_*` → stderr; existence checks via `docker container inspect` | `lib/utils.sh:26-185`, `lib/container_ops.sh:52-95` | Closes M3, M1 |
| 0.8 Animation cleanup kills only its own `$_ANIMATION_PID`; delete the `ps aux \| grep animation \| xargs kill -9` sweep | `lib/utils.sh:875-882` | Closes H6 (SIGKILLs any of your processes matching "animation" on every run) |
| 0.9 Record the **baseline metrics** (§8.1) before changing anything | `tests/scenarios.sh` seed scripts | So later results, and resume bullets, have a measured "before" |

**Exit criteria:** A1, A5, A7 pass. Smoke stays green, and the new S-SAFE scenarios are green.
**Agents:**
- comlog: commit message and changelog entry for each task.
- notes taker: records D1–D5 answers.
- doc generator: CLI-contract design doc, first draft.

### Phase 1 — Test harness + honest docs for the dangerous bits (0.5 day)

- 1.1 **`tests/scenarios.sh`.**
  - Needs a reachable daemon, and fails if the daemon has non-`dopsx-*` containers when run with `--strict-empty`.
  - Isolated state via all four `DOCKER_OPS_*` paths.
  - Throwaway `dopsx-*` names, plus a trap-based teardown by label.
  - One function per acceptance criterion: S-SAFE-1..4, S-WAIT-1..3, S-STOP-1..2, S-SIG-1, S-RACE-1, S-COMPOSE-1..6.
  - Each scenario prints `PASS/FAIL name duration`.
  - Base it on this analysis's scripts (isolated wrapper + scenarios).
- 1.2 Make smoke **hermetic and honest**:
  - Run it against a temp state dir. Today it writes to your real `~/.config/docker-ops-manager`; this was deferred in chunk 0 and never reached TECHNICAL_DEBT.
  - Tag each test `needs_daemon`, and skip with a message rather than fail.
  - Add a Result column to the chunk template's user-run test table.
- 1.3 Immediately correct the docs that can cause harm:
  - README troubleshooting (`cleanup --all` "to reset state").
  - README `cleanup all` row.
  - `readiness_timeout.md` precedence.
  - Add a top-of-README "Known issues (pre-2.0)" box linking the brittle report.
- 1.4 Update `CLAUDE.md`: test_runner is gone, `scenarios.sh` exists, and the safety rules for agents (never run nuke / `cleanup --all` on a real daemon).

**Exit criteria:** `bash tests/scenarios.sh` runs end to end and reports today's expected failures for Phase 2–4 items (marked `XFAIL`, so the suite stays usable as a gate).
**Agents:**
- Q&A handler: answers "which scenario covers X".
- notes taker: logs any new discoveries.

### Phase 2 — Re-core Compose at project level (2–3 days)

- 2.1 **New project model** (`lib/project.sh`, about 150 lines):
  - `project_resolve <yaml>` → `{abs_yaml, dir, name}`. The name is the YAML's top-level `name:` if present, else the directory basename, then sanitised. It is **stable** (no dates).
  - `project_up`, `project_down`, `project_ps`, `project_logs`, `project_restart` wrap `docker compose -f "$abs" --project-directory "$dir" -p "$name"`. Arguments are built as Bash **arrays**, never `bash -c` strings.
- 2.2 **New verb semantics:**
  - `generate <yaml> [svc…]` → `up -d --wait --wait-timeout $WAIT [svc…]` (`--no-start` → `create`).
  - `install`/`reinstall` → `up -d --force-recreate [svc]`.
  - `update` → `pull [svc] && up -d [svc]`.
  - `down <project|yaml>` → `down` (`--volumes` only with an explicit flag plus confirmation).
- 2.3 **Target resolution** (`lib/targets.sh`), per §3.1:
  - **Which project:** an explicit project name or YAML path wins. Otherwise the Compose file in the current folder (searching upward, as `docker compose` does). Otherwise the command fails with a message saying what it looked for. It never falls back to "last container".
  - **Registry:** `add <name> <path>`, `ls`, `forget <name>` keep `{name → abs_yaml}` in state, so a registered project works from any folder.
  - **Within a project,** a name is resolved, in order, as a container (exact name or full ID), then a Compose service, then a project.
  - **Scope:** a target without the `io.docker-ops.managed=true` label is refused, with a message naming the config switch that will later allow it.
  - Ambiguity is an error listing the candidates.
  - Replaces `resolve_container_name` and `get_target_containers` word-splitting (`mapfile`).
- 2.4 **Delete:**
  - Per-service slicing and `/tmp/compose_*` (`operations/generate.sh:260-412`).
  - `extract_project_name` per-day naming.
  - The custom-YAML **execution path** (the `docker run` assembly). The custom format itself stays (§3.1): its parser in `lib/yaml_parser.sh` is kept and feeds the translator in Phase 4b.
  - `detect_yaml_type`'s Compose heuristics. Validate Compose with `docker compose -f … config -q`; keep only the check that tells the custom format (`containers:`) from Compose.
- 2.5 **Fix `examples/`:**
  - Use healthchecks that work in the image: `wget -q --spider` for alpine, since `curl` is absent.
  - Remove the `nginx.conf` file-mount trap.
  - Document that examples run from any cwd.

**Exit criteria:** A2, A3 (Compose part) and A10. S-COMPOSE-1..6 are green:
- version-less file
- no top-level volumes
- relative bind
- no `container_name`
- 2-service DNS (`web` → `db`)
- re-run on another day reuses the same volume
**Agents:**
- doc generator: `design/compose-project-model.md` **before** coding (design-first; you approve).
- comlog: changelog entries per step.
- Q&A handler: answers migration questions from the old behaviour.

### Phase 3 — Reliability (1.5–2 days)

- 3.1 Drop `set -e` (decision 4). Sweep `execute_docker_command` callers so every failure path prints one stderr line and returns its code. Replace `bash -c "$cmd"` with arrays (TECHNICAL_DEBT §4.1).
- 3.2 **Timeouts:**
  - `--stop-timeout` (default 10) feeds `docker stop -t`, and the outer `timeout` is set to `stop+15`.
  - `--wait-timeout` (default 60) covers readiness only.
  - Precedence (documented and tested): CLI > YAML `x-docker-ops.readiness_timeout` > env > default. The YAML lookup must use the **service key**. Today `container_ops.sh:923` passes the resolved container name to `yaml_parser.sh:632`: `db` gives 120, but `docker-ops-postgres-db` gives `null`.
  - Use `gtimeout`/`timeout` when present, else a Bash watchdog (no hard GNU dependency).
- 3.3 **Readiness for plain containers** (non-Compose `start`):
  - Health nil → return when `.State.Running`.
  - `exited`/`dead` → fail now and print the last 20 log lines.
  - `restarting` → fail after 3 restarts.
- 3.4 **Output:**
  - TTY-gated colour and spinner (replace the 434-line animation subsystem with about 40 lines). Remove `show_generation_progress`'s blocking `show_waiting_dots` calls: 1.2s × 4–6 per generate, about 5–7s of pure sleep.
  - `NO_COLOR`, `--quiet`, and `--json` for `ps`/`status`.
  - Log lines go to the log file; the console gets them only at `--log-level DEBUG`.
- 3.5 **Startup:**
  - Check the daemon only for ops that need it.
  - Memoise `_compose_bin`.
  - Remove the `date +%s.%N`/`bc` forks from non-trace paths (tracing via `PS4` + `set -x` under `--trace`; `lib/tracing.sh` shrinks from 581 lines to about 40).
- 3.6 **Exit codes:** every multi-target path returns non-zero on any failure (`restart`, `cleanup --all`, multi-file `generate`, `status`/`logs` with missing names).

**Exit criteria:** A3–A9 green on macOS. Smoke and scenarios green. `shellcheck -S warning` reports 0.
**Agents:**
- notes taker: captures every behaviour change for the 2.0 release notes.
- comlog: changelog.

### Phase 4 — Daily-driver ergonomics (1.5–2 days)

| Verb / flag | Behaviour |
|---|---|
| `logs [-f] [-n N] [--since T] [-t] <target…>` | Streams directly (no buffering through `execute_docker_command`); multi-target prefixes lines with the name |
| `ps [-a] [--project P]` | Compact table (name, project/service, state, health, ports, age); running only by default |
| `exec <target> [cmd…]` / `sh <target>` | `docker exec -it`; `sh` tries `bash`, then `sh` |
| `down <project|yaml>` | Project teardown; `--volumes` gated |
| `prune` | Removes **only** `io.docker-ops.managed=true` resources that are stopped or dangling; shows a preview first |
| `doctor` | Deps, versions, daemon, state integrity, orphaned `project-*-DD-MM-YY_default` networks (offers removal) |
| Completion | `completions/docker-ops.{bash,zsh}`: verbs, flags, container/project names |
| No-target behaviour | Replaced by §3.1: with no target, a verb acts on the current folder's project and **prints which project it chose** before acting. Outside a project folder it fails. `last_target` is kept only as history shown by `ps`/`doctor`, never as a default. |
| Command names | Installed as `docker-ops` with a `dops` symlink (§3.1) |
| Adding verbs | New verbs will arrive as usage grows. Each is one `operations/<verb>.sh` with help text and at least one scenario; the guardrail check (rule I6) fails without them. |

**Exit criteria:** each verb has a scenario. A one-page "daily cheat-sheet" is generated from help (Phase 5).
**Agents:**
- doc generator: CLI reference regenerated from `help <cmd>`.
- Q&A handler: seeds `docs/FAQ.md`.

### Phase 4b — YAML generator (2–3 days)

Added 2026-11-27 (§3.1). The generator is a module inside the tool with a strict boundary: **it writes YAML and never calls Docker to run anything.** Its only contact with Docker is read-only (`docker compose config -q` to validate, `docker inspect` for export). That boundary keeps it testable without a daemon and makes it cheap to split into its own tool later if it grows.

| Entry point | Behaviour |
|---|---|
| `new` (no arguments) | Interactive wizard: image, ports, environment, volumes, healthcheck. Writes or extends `compose.yml` in the current folder. Reworks the existing interactive menu (`operations/generate.sh`) instead of freezing it. |
| `new <service> --image … -p … -e … -v …` | The same result from flags, with no prompts, so it works in CI. Replaces `generate --image`, which ran `docker run` without writing any YAML. |
| `new <preset>` | Built-in templates (for example postgres, redis, nginx) with healthchecks that work in the image |
| `export <container>` | Turns an existing container into a Compose service, from `docker inspect` |
| Custom format | A file in the custom format (`containers:`) is translated to Compose in memory and handed to the Phase 2 project model. One execution path for both formats. `convert <file>` writes the translation out. |

- Every path ends with `docker compose config -q` on the result; a file that doesn't validate is not written.
- Nothing is started by `new` or `export`. They print the next command (`dops up`).
- Existing files are never overwritten without a diff and a confirmation.

**Exit criteria:** for each entry point, the generated file validates and comes up with `up --wait`. For the custom format, the README's `containers:` sample translates and comes up; `examples/` has no custom-format file today (all eight are Compose), so this phase adds one as a test fixture.
**Depends on:** Phase 2 (project model). It can run alongside Phase 4.
**Agents:**
- doc generator: `design/generator.md` before coding.
- comlog: changelog entries.

### Phase 5 — Docs consolidation (1 day)

- 5.1 Apply the per-doc recommendations in [`docs-reconciliation-27-11-26.md`](docs-reconciliation-27-11-26.md): update, merge or move to `docs/archive/`. Keep the chunk logs as history.
- 5.2 **README rewrite:** what it is (a thin, safe layer over docker/compose), install, the daily cheat-sheet, a verb table **generated from help**, configuration, state, known limits, and a license summary.
- 5.3 `docs/design/`: CLI contract, project model, state schema, safety model, testing strategy (doc generator). `TECHNICAL_DEBT.md`: close resolved items with links, and correct the wrong diagnoses (§1.2, §7.3).
- 5.4 Retire `FUTURE_ROADMAP.md`: move it to the archive with a header saying phases 1–3 are delivered by Compose delegation and 4–7 are out of scope (§6).

**Exit criteria:** A11. Every claim in the README is covered by a scenario or smoke test (the doc generator emits a claim→test map).

### Phase 6 — CI extras (0.25 day; old chunk 7, repurposed)

As of 2026-11-27 the core CI (shellcheck, smoke, scenarios, on Ubuntu and macOS) is built in Phase G, so the checks exist before the refactor. What remains here is the docs-drift check and the PR comment.

- GitHub Actions on `ubuntu-latest`, which has Docker:
  - shellcheck
  - smoke
  - scenarios
  - a docs-drift check (regenerate the CLI reference and fail on diff)
- A macOS job runs smoke only (no daemon on hosted macOS runners).
- PR comment: scenario table plus the comlog changelog entry (replaces the "audit-trail" idea from chunk 7).

**Exit criteria:** a PR that reintroduces C1 or C2 fails CI.

---

## 5. Reusability — what survives

These are function-level estimates over the 12.5k code lines (entry point + `lib/` + `operations/`, excluding tests), ±10%.

| Bucket | Modules / sections | Lines | Share | Treatment |
|---|---|---:|---:|---|
| **A — keep, light edits** | `logging.sh` 412, `config.sh` 236, `list.sh` 412, `status.sh` 503, `logs.sh` 479, utils print/validate helpers 507, utils string helpers 154, help text in `args_parser.sh` 381 | ~3,080 | **25%** | Stderr routing, TTY gating, defaults fix, flag wiring |
| **B — keep, reworked** | `docker-ops.sh` routing/handlers 779, `args_parser` parse 288, `container_ops` primitives ~970, `start.sh` 454, `stop.sh` 591, `cleanup.sh` per-container 725, `state.sh` getters/history ~350 | ~4,160 | **33%** | Same functions and structure; logic fixes (targets, timeouts, errors, arrays) |
| **C — replace with smaller code** | `generate.sh` 683, `install.sh` 691, `yaml_parser.sh` 680, `state.sh` I/O + sync ~370, `tracing.sh` 581, execute/wait/exists ~200, animation 434, full-wipe/nuke 164 | ~3,800 → **~720 new** | **30%** | Compose delegation, atomic state, `PS4` tracing, 40-line spinner, safe nuke |
| **D — freeze or delete** | Interactive generate: `docker-ops.sh` 358 + utils menus ~850 (D1); Linux-only sysinfo 156 | ~1,370 | **11%** | Freeze (D1) or delete; sysinfo deleted |

- **Retained:** about 7.2k lines (58%).
- **Size afterwards:** about 7.2k retained + about 0.7k replacement + about 0.8k Phase-4 features ≈ **8.7k lines** (about 7.5k if the menus are deleted). That's roughly 30% smaller and does more.
- **Non-code assets reused as-is:**
  - `tests/smoke.sh` and `tests/ensure-docker.sh`
  - `.shellcheckrc` (retire its SC2155 disable once Phase 3's sweep lands)
  - the chunk process and template
  - all 8 examples (6 need healthcheck or mount fixes)
  - this analysis's isolated-state wrapper and scenario scripts (the seed of `tests/scenarios.sh`)
- **Reusable outside this tool** (for other teams' scripts): `ensure-docker.sh` (daemon wake/wait), `lib/logging.sh` (levels, file logging), and, after Phase 1, the scenario-harness pattern (isolated state, label-scoped teardown).

---

## 6. Organisational use — where it fits

**What the tool adds over plain `docker` / `docker compose`:**
- uniform verbs across projects
- "last target" defaults
- a one-shot status panel (inspect + stats + recent logs)
- daemon wake-up
- multi-target fan-out
- an interactive generate for people new to Docker

After Phase 2 it's a convenience layer. Its value is ergonomics and safety rails, not capability.

### 6.1 By environment

| Environment | Verdict | When it's appropriate | Preconditions |
|---|---|---|---|
| **Local development** (laptops, personal VMs) | ✅ **Good fit** after phases 0–4 | Bringing a project's stack up and down, tailing logs, shelling in, onboarding new devs with "one command", demos, workshops | Bash 4+, jq, Docker Compose v2; yq only if any YAML pre-processing remains; license attribution accepted |
| **Shared dev / staging hosts** | ⚠️ Conditional | Small teams sharing a box | `DOCKER_OPS_ALLOW_NUKE=0` set host-wide; bulk ops scoped to `io.docker-ops.managed` (D5); per-user state dirs; concurrency-safe state (Phase 0.6) |
| **CI/CD** | ⚠️ Conditional, thin use only | Ephemeral integration-test stacks: `generate stack.yml --wait-timeout 120 && run tests && down --volumes`, mainly for **dev/CI parity** | Phase 3 done (exit codes, non-TTY output, `--json`); isolated state per job (`DOCKER_OPS_CONFIG_DIR=$RUNNER_TEMP/...`); nuke disabled; pinned tool version. Plain `docker compose up --wait` / `down -v` is a two-line alternative with no extra dependency |
| **Production** | ❌ **Not recommended**, even after this plan | At most a homelab or single-host personal server, or a read-only break-glass helper (`ps`, `status`, `logs`) on non-critical hosts | No rolling or zero-downtime updates (`update` recreates), no rollback, no secrets management, no RBAC or audit trail, local JSON state, single host, Bash error handling. Use Compose + systemd, Swarm, Kubernetes/Nomad, or a PaaS with GitOps |
| **Training / education** | ✅ Good fit | Workshops: the interactive generate menu and the readable status panel help newcomers | Run against a dedicated Docker context or VM |

### 6.2 Pros and cons

| Pros | Cons |
|---|---|
| Zero-compile, readable Bash; runs wherever bash/jq/docker exist | Bash at 8–12k lines is hard to test and refactor; error handling stays fragile without discipline (§3.4) |
| One vocabulary for every project; "last target" saves typing | Duplicates `docker compose`'s own CLI. Teams already fluent with Compose gain little |
| A status panel that combines inspect + stats + logs in one view | Per-user local state isn't shareable or auditable; meaningless on ephemeral CI runners |
| Safety rails (after Phase 0): typed confirmation, label-scoped bulk ops, nuke kill-switch | Destructive verbs exist at all. On a shared host one mistake affects others unless `ALLOW_NUKE=0` |
| Wraps Docker Desktop wake-up and dependency checks (`doctor`) | macOS dependencies (bash 4+, coreutils `timeout` until Phase 3.2) add install friction |
| Interactive menu lowers the barrier for Docker newcomers | **Non-standard license** ("MIT with Attribution Requirement": attribution in UIs, help text, every derived source file, plus commercial-use notice duties) needs legal review before org adoption; it is not OSI-standard MIT |
| Low supply-chain surface (no package deps beyond the CLIs) | Single maintainer; no release process or versioned changelog yet (comlog addresses the latter) |

### 6.3 If org adoption becomes a goal

1. Relicense, or get the license approved.
2. Publish signed releases with a changelog.
3. Pin the CLI contract (`docs/design/cli-contract.md`) and follow semver.
4. Add `--json` everywhere for scripting.
5. Revisit the Go hybrid (TECHNICAL_DEBT §9.2) for state, targets and output, keeping Compose as the engine.

None of this is needed for personal daily use.

---

## 7. Helper agents

Four Claude Code subagents support the work. They advise and write documentation; **none of them commits, pushes, branches, or runs destructive Docker commands.** You stay the git orchestrator. Definitions to drop into `/.claude/agents/` (workspace root, next to `CLAUDE.md`) are in Appendix A.

> **Interpretation note:** "comlog" is taken to mean a **commit/change-log** agent, matching the existing commit-suggestion convention in `chunk_template.md`. If you meant something else (e.g. a communication log), say so and §7.1 changes.

**Lessons from chunks 0–8 that shape these agents** (from the chunk-log reconciliation):

- **Iterations came only from your hands-on runs.** Every iteration (chunk 3 ×2, chunk 4 ×3, chunk 5 ×1) was triggered by you running Docker, never by an agent-run check. User-run test tables also have no Result column, so "done" rested on smoke plus static checks.
  → comlog refuses to log a step until the scenario gate's results are recorded.
- **Commit history doesn't map to chunks.** The rename landed in "test: add smoke test script", Compose v2 under "fix: fixes error message…", and chunk 5 under the cleanup-alias commit.
  → comlog drafts one message per gate-passing step and puts the chunk/phase id in the subject scope.
- **Deferrals were copied six or more times, and the copies drift.** Each one went into chunk caveats → the plan's Out-of-MVP list → conventions → progress notes → TECHNICAL_DEBT → CLAUDE.md, with numbers that drifted (41 vs 43 SC2155 sites; 28 vs 29 renamed files). Several promised "→ TD" entries never arrived.
  → notes-taker is the **single filing point**. Other docs link to its entry instead of restating it.
- **Timestamps were unreliable** (iterations dated before their chunk; "(entry)" placeholders).
  → agents take times from `date`, never from memory.
- **Wrong diagnoses persisted for months.** The readiness gap was explained three different ways, all wrong; "examples resolve from repo root" was wrong too.
  → doc-generator tags anything not proven by a test as `UNVERIFIED`, and qna-handler reports drift instead of smoothing it over.

### 7.1 `comlog` — commit & change log

- **Purpose:** turn each finished step into (a) a ready-to-paste commit message, (b) a `CHANGELOG.md` entry, and (c) an updated row in the plan's progress table.
- **Trigger:** at every "clean stopping point" in a chunk doc, or on request ("comlog this").
- **Inputs:**
  - read-only `git status` / `git diff` / `git log -5` (decision D3); without it, the chunk doc's "files touched" list
  - the current `chunk_N_edit.md`
  - the scenario/smoke results table
- **Outputs:**
  - A Conventional Commits message (`fix(cleanup): …`, body with why + the test evidence) **printed, not committed**.
  - `CHANGELOG.md` (Keep a Changelog; `Unreleased` section; Breaking/Added/Changed/Fixed/Removed).
  - One line in the plan progress table.
- **Guardrails:**
  - No git writes.
  - Refuses to log a change whose gate (smoke/scenarios) wasn't run, and says which one is missing.
  - Never invents test results.
- **Model:** haiku (mechanical, frequent).

### 7.2 `doc-generator` — design docs & CLI reference

- **Purpose:** maintain `docs/design/*.md` (CLI contract, project model, state schema, safety model, testing strategy) and generated reference docs. **Design-first:** for Phase 2+ it drafts the design doc *before* implementation, for your approval.
- **Trigger:** start of each phase (draft), end of each phase (update to as-built), and any change to `help` text.
- **Inputs:** code (cites `file:line`), `docker-ops.sh help <cmd>` output (it may run `help`, `-h`, `-v` only), scenario results, notes from `notes-taker`.
- **Outputs:**
  - Design docs using a fixed template: Context, Decision, Behaviour (with exit codes), Data, Failure modes, Tests that prove it, Open questions.
  - `docs/reference/cli.md` generated from help.
  - A claim→test map for the README (Phase 5 gate).
- **Guardrails:**
  - Marks anything not proven by a test as `UNVERIFIED`.
  - Never documents planned behaviour as current.
  - Replaces old chunk 9 (decision 6).
- **Model:** sonnet.

### 7.3 `notes-taker` — decisions, discoveries, deferrals

- **Purpose:** make sure nothing decided or discovered gets lost between the conversation, chunk docs, `TECHNICAL_DEBT.md` and the plan. This was the main source of drift visible in the May docs.
- **Trigger:** the main agent hands it a structured note at checkpoints (decision made, assumption changed, bug found, item deferred). **A subagent can't see the conversation**, so the hand-off must contain the facts.
- **Inputs:** `{type: decision|discovery|deferral|question, summary, evidence, source}`.
- **Outputs:**
  - Appends to `docs/notes/YYYY-MM-DD.md` (dated running log).
  - Files deferrals into `TECHNICAL_DEBT.md` in its existing What/Where/Why/Next/Audit shape.
  - Files decisions as short ADRs in `docs/design/decisions/NNNN-*.md`.
  - Dedupes against existing entries and links them.
- **Resume upkeep:** at each phase exit, it refreshes the **"Resume-ready highlights"** block in `docs/Notes.md`:
  - paste-ready bullets (action verb + scope + measured result)
  - a plain-language paragraph
  - It uses only numbers recorded in plan §8.1, and words unfinished work as "designing" or "planned".
- **Guardrails:**
  - Never edits code.
  - Never moves `Tasks.md` items to Done (only you do).
  - Never deletes debt entries: it strikes them through and links the resolution, per TECHNICAL_DEBT's own rule.
  - Never inflates a resume bullet beyond the recorded evidence.
- **Model:** haiku.

### 7.4 `qna-handler` — answers grounded in code and docs

- **Purpose:** answer "how do I… / why does… / is X supported / which test covers Y" about the tool, citing `file:line` and the design doc. It explicitly separates **documented** from **actual** behaviour, using the reconciliation.
- **Trigger:** any question about the tool's behaviour, during development or later from other users.
- **Inputs:** code, `docs/design/`, the reconciliation, scenario results; it may run `help`/`-h`/`-v`.
- **Outputs:**
  - The answer, with evidence and confidence.
  - When docs and code disagree, a drift item handed back to the main agent for `notes-taker`.
  - Resolved questions appended to `docs/FAQ.md` (deduped).
- **Guardrails:**
  - Read-only except `docs/FAQ.md`.
  - Never runs lifecycle or destructive verbs.
  - Says "unknown" rather than guessing.
- **Model:** sonnet.

### 7.5 How they interact

```
               ┌───────────── phase start ─────────────┐
               ▼                                        │
        doc-generator ── design draft ──► you approve ──┘
               │
   implement step (main agent) ──► smoke + scenarios
               │                           │
               ├──► comlog ◄── results ────┘   → commit msg (you commit), CHANGELOG, progress row
               │
               ├──► notes-taker ◄── decisions / discoveries / deferrals
               │        → notes log, TECHNICAL_DEBT, ADRs
               │
   questions ──► qna-handler ── drift found ──► notes-taker
                        └──► FAQ.md
   phase end ──► doc-generator (as-built update, CLI reference, claim→test map)
```

### 7.6 Cost control

- comlog and notes-taker run on haiku, about once per step.
- doc-generator and qna-handler run on sonnet, about once per phase plus on demand.
- None runs in parallel loops. Expect a few dozen agent calls across the whole plan.

---

## 8. Plan maintenance

- **Progress:**

  | Phase | Status | Record | Gate result |
  |---|---|---|---|
  | G | Done 2026-11-27 | [`agent-log/2026-11-27_claude-code_claude-fable-5-2.md`](agent-log/2026-11-27_claude-code_claude-fable-5-2.md), [`LLM_GUARDRAILS_PROPOSAL.md`](LLM_GUARDRAILS_PROPOSAL.md) | Drill 8/8 rejected; `scripts/check.sh full` passes locally and in CI |
  | 0 | Not started | — | — |
  | 1 to 6, 4b | Not started | — | — |

  Mark the old MVP plan "superseded by docs/DAILY_DRIVER_PLAN.md" in its header; don't delete it, since its chunk logs are the audit trail.
- **Recurring tasks (`Tasks.md`):** the brittle-areas report and coverage report continue on each recurring run. From Phase 1 on, coverage comes from `scenarios.sh` + smoke (the `PS4` method), and the brittle report gains a scenario pass/fail column.
- **Version:** `SCRIPT_VERSION` → `2.0.0-dev` at Phase 0, and `2.0.0` when Phase 5 passes.
- **Who did what:** every agent-made commit carries an `Agent: <tool>/<model>` trailer, and each working session leaves a log with a handoff note in [`agent-log/`](agent-log/README.md). A new session, with any tool, starts from the newest log.
- **Notes for the resume:**
  - `docs/Notes.md` holds the narrative write-up of this work, with a **"Resume-ready highlights"** block (paste-ready bullets plus a plain-language version).
  - notes-taker refreshes that block at each phase exit, using only **measured** results from §8.1.
  - Bullets never claim a fix before its scenario test passes. Planned work is worded as planned.

### 8.1 Outcome metrics (baseline → target → achieved)

The baseline was measured live on 2026-11-27 (macOS 13, Docker Desktop, Compose v2.39). Re-measure with `tests/scenarios.sh` at each phase exit, and fill in "Achieved" only from a recorded run.

| Metric | Baseline (2026-11-27) | Target | Achieved |
|---|---|---|---|
| Commands that can remove an unnamed resource without a typed confirmation | 4 (`cleanup <name>`, `cleanup all`, `-f -n`, `help -c`) | 0 | — |
| `start` latency, container without healthcheck | 65.3s | ≤ 5s | — |
| `stop` worst case, SIGTERM-ignoring container | 61.1s, exit 124, still running | ≤ 12s, exit 0 | — |
| Ctrl-C to exit | 59.2s, exit 0 | ≤ 1s, exit 130 | — |
| State corruption under 6 parallel runs (5 rounds) | 5/5 | 0/5 | — |
| `examples/*.yml` that come up cleanly from any cwd | 0/8 verified | 8/8 | — |
| Compose fixture scenarios passing (S-COMPOSE-1..6) | 0/6 | 6/6 | — |
| Trivial command latency (`help`) / works without daemon | 0.58s / no | ≤ 0.3s / yes | — |
| Shellcheck `-S warning` findings | 14 | 0 | — |
| README claims contradicted by code (☠ = harmful) | ~25 (5 ☠) | 0 | — |
| Code size (entry + lib + operations) | ~12.5k lines | ~8.7k (≈ −30%) | — |
| Automated tests that create a real container | 0 | ≥ 20 scenarios | — |
| Known rule violations (`tests/baseline/xfail.txt`, rules I4 to I7) | 27 | 0 | — |
| Known-failing safety contract tests (C-SAFE-1 to C-SAFE-5) | 5 of 7 safety tests fail | 0 fail | — |
| Seeded regressions rejected by the guardrails (drill) | no guardrails | all | **8 of 8** (2026-11-27) |
| Commits that name the tool and model that made them | 0 of 41 | every commit after `974d8e6` | **8 of 8** so far, enforced by hook and CI |

## 9. Risks

| Risk | Mitigation |
|---|---|
| The re-core changes behaviour that your shell history depends on | Deprecation aliases with warnings for one minor version; breaking changes listed in CHANGELOG (comlog) |
| Scenario tests touch your real daemon | `dopsx-*` names, label-scoped teardown, isolated state, `--strict-empty` option; never runs nuke |
| Scope creep into "enterprise" features (old roadmap) | §6 sets the boundary explicitly; the doc generator's design docs list non-goals |
| Bash fragility persists | Decision 4 + `shellcheck -S warning` = 0 + scenario gate in CI |
| License blocks org use | Flagged in §6.2; decide before any org rollout |

---

## Appendix A — agent definitions (ready to drop into `.claude/agents/`)

Not created yet. Say the word and they'll be added. Read-only git for comlog also needs allowlist entries in `.claude/settings.local.json`: `Bash(git status:*)`, `Bash(git diff:*)`, `Bash(git log:*)`.

````markdown
---
name: comlog
description: Use at each clean stopping point of a chunk/phase to draft a Conventional Commits message, append a CHANGELOG.md entry, and update the plan progress row. Never commits.
tools: Read, Grep, Glob, Edit, Bash
model: haiku
---
You write the change record for docker-ops-manager. The user is the git orchestrator: you may run only
`git status`, `git diff`, `git diff --stat`, `git log -5 --oneline`. Never run any other git command.
1. Read the current docs/chunk_N_edit.md and the latest smoke/scenario results you were given or can find in it.
2. If the gate for this change was not run, stop and say which gate is missing.
3. Output a Conventional Commits message (subject ≤ 72 chars; body: what, why, evidence). Print it; do not commit.
4. Append to CHANGELOG.md under ## [Unreleased] in Keep a Changelog sections; mark breaking changes **BREAKING**.
5. Update the matching row of the progress table in docs/DAILY_DRIVER_PLAN.md.
Never invent results. Cite files and tests by path.
````

````markdown
---
name: doc-generator
description: Use at the start of a phase to draft a design doc for approval, at the end to update it to as-built, and whenever help text changes to regenerate docs/reference/cli.md and the README claim→test map.
tools: Read, Grep, Glob, Write, Edit, Bash
model: sonnet
---
You maintain docs/design/*.md and docs/reference/cli.md for docker-ops-manager.
Allowed commands: `./docker-ops.sh help [cmd]`, `./docker-ops.sh -h`, `./docker-ops.sh -v`, read-only shell (grep, sed -n, wc).
Never run lifecycle verbs, docker, or git.
Design doc template: Context · Decision · Behaviour (inputs, outputs, exit codes) · Data/state · Failure modes ·
Tests that prove it (scenario/smoke names) · Non-goals · Open questions.
Every behavioural statement cites file:line or a test name; anything not proven by a test is tagged UNVERIFIED.
Never describe planned behaviour as current. Mark drafts "DRAFT — awaiting approval".
````

````markdown
---
name: notes-taker
description: Use whenever a decision is made, a bug or assumption change is discovered, or work is deferred. Hand it a structured note; it files it into the dated notes log, TECHNICAL_DEBT.md, or an ADR, deduplicating against existing entries.
tools: Read, Grep, Glob, Write, Edit
model: haiku
---
You receive notes as {type: decision|discovery|deferral|question, summary, evidence, source}. You cannot see the
conversation; use only what you are given.
- Every note → append to docs/notes/YYYY-MM-DD.md (create if missing) with time, type, summary, evidence, source.
- deferral → also add an entry to docs/TECHNICAL_DEBT.md in its What/Where/Why deferred/Next step/Audit shape.
- decision → also create docs/design/decisions/NNNN-<slug>.md (Context, Decision, Consequences, Status).
- Search existing entries first; link instead of duplicating. Never delete entries — strike through and link the resolution.
- phase exit → refresh the "Resume-ready highlights" block at the end of docs/Notes.md: paste-ready bullets
  (action verb + scope + measured result) and a plain-language paragraph. Use only numbers recorded in
  docs/DAILY_DRIVER_PLAN.md §8.1 "Achieved"; word unfinished work as planned. Never inflate.
Take timestamps from `date`, never from memory. Never edit code, Tasks.md, or git state.
````

````markdown
---
name: qna-handler
description: Use for any question about how docker-ops-manager behaves, what is supported, or which test covers something. Answers with file:line evidence, separates documented vs actual behaviour, and records drift.
tools: Read, Grep, Glob, Edit, Bash
model: sonnet
---
Answer questions about docker-ops-manager from code, docs/design/, docs/docs-reconciliation-*.md and test results.
Allowed commands: `./docker-ops.sh help [cmd]`, `-h`, `-v`, read-only shell. Never run lifecycle verbs, docker, or git.
Format: Answer · Evidence (file:line, test names) · Documented-vs-actual note if they differ · Confidence.
If docs and code disagree, end with a "DRIFT:" line describing it so the main agent can hand it to notes-taker.
Append resolved, generally useful Q&As to docs/FAQ.md (dedupe). Say "unknown" rather than guess.
````
