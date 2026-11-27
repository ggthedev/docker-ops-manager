# Docs ↔ README ↔ Code Reconciliation — 27-11-26

**Generated:** 2026-11-27
**Question answered:** what does `docker-ops.sh` *actually* do today, and which of the 29 docs (28 in `docs/` plus `README.md`) describe that correctly?
**Inputs:**
- All 28 files in `docs/`, `README.md` and `tests/README.md`, read in full.
- The code, read against those docs.
- The live-Docker scenario run in [`brittle-areas-27-11-26.md`](brittle-areas-27-11-26.md).

**Evidence tags:**

| Tag | Meaning |
|---|---|
| **[LIVE]** | Reproduced against Docker |
| **[PARSE]** | Real `parse_arguments`, nothing executed |
| **[READ]** | Code traced end to end by me |
| **[REVIEW]** | Traced by an independent code review; the items cited in §1 were spot-checked |

Companion plan: [`DAILY_DRIVER_PLAN.md`](DAILY_DRIVER_PLAN.md) (Phase 5 executes §6 below).

---

## 0. Verdict

| Group | Docs | Current | Partly stale | Obsolete / historical-only |
|---|---:|---:|---:|---:|
| README + tests/README | 2 | 0 | 2 | 0 |
| Design / feature notes | 12 | 0 | 7 | 5 |
| Chunk logs + template | 8 | 8 as *history* | — | — |
| Planning / reports | 8 | 2 (the two 27-11-26 reports) | 4 | 2 |

- **No user-facing doc currently matches the code.**
- The **most dangerous** drift is in docs that tell you to run a command that does something destructive or different (§2, rows marked ☠).
- The **chunk logs** are accurate as a record of what was *attempted*, but about half of their "now works" claims don't hold (§4).

---

## 1. Current behaviour — the ground truth, per command

This is what the tool does today, whatever any doc says.

| Command | Actual behaviour (2026-11-27) | Evidence |
|---|---|---|
| `-h`, `--help`, `-v` | Work, including without a daemon (exit during parsing) | LIVE |
| `help [cmd]` | Needs a running daemon. `help -c` **cleans `last_container`**, `help -n` reaches the nuke prompt, `help -g` opens interactive generate (short flags are parsed as operations first) | LIVE, PARSE |
| `env` / `config` | Both print the environment page. `config` is just an alias; there's no config view. Needs the daemon | LIVE |
| `state` / `status` | Both print the `docker ps -a` overview. There's no state summary (`handle_state` is dead code) | LIVE |
| `status <name…>` | A rich panel: inspect + `docker stats` + last 10 log lines. About 3s per container. Works on any container | LIVE |
| `list [containers\|images\|projects\|volumes\|networks\|running]` | Works, table only. `--format` is rejected | LIVE |
| `logs <name…>` | Last 50 lines, buffered. No follow. `--lines` is rejected. `-f` = force. **`-n` = nuke** | LIVE, PARSE |
| `start <name…>` | Works on any container, then waits the **full 60s** unless a healthcheck reports `healthy`. Ctrl-C ignored; exit 0 even if the container died | LIVE |
| `stop <name…>` | `docker stop -t 60` inside a 60s `timeout`. A SIGTERM-ignoring container: 61s, exit 124, no message, may still be running. `--timeout N` fixes it for N < ~55 | LIVE |
| `restart <name…>` | `docker restart`. Multi-target always exits 0 | READ |
| `generate <compose.yml>` | Works only if the file has `version:` **and** a top-level `volumes:`. Slices each service into `/tmp`; relative mounts come from `/tmp`; per-service, per-day project `project-<svc>-DD-MM-YY`; names without `container_name` become unmanageable. Adds about 1.2s of sleep per progress step (×4–6) | LIVE, READ |
| `generate <file without version:>` | Misclassified as "custom". Prints success, creates nothing, sets `last_container` to the image basename | LIVE |
| `generate <yaml> <name>` | `<name>` is treated as a second YAML file | READ (args_parser.sh:200-202) |
| `generate --image IMG [--container-name N]` | `eval`s a built `docker run -d`. Not recorded in state; `--no-start` not honoured | READ |
| `install <name>` | `generate_from_yaml: command not found` (generate.sh is never sourced) | READ (install.sh:89) |
| `reinstall` / `update <name>` | **Delete the container and its state record, then crash** with `command not found` | LIVE |
| `cleanup <one-name>` | **Cleans `last_container`**, not the name given | LIVE |
| `cleanup a b …` | Removes each named container (stops it first). A missing name counts as success | REVIEW |
| `cleanup --all` | Removes every container tracked in state, no prompt | REVIEW |
| `cleanup all` | **Whole-host wipe, no prompt**: all containers, images, volumes, custom networks, then `system prune -af --volumes` | READ |
| `nuke` | Same wipe behind a `read -p` prompt; `--force`/`-f` skips it; `-n` is its short flag | PARSE, READ |
| Any command, on exit | Syncs state with substring matching; rewrites every record's timestamp; kills `-9` any of your processes whose command line contains "animation"; races with concurrent runs (state truncated to 0 bytes in 5/5 trials) | LIVE, READ |
| `--trace` | Only functions that call `trace_enter` are traced (`status`/`logs`/`list` capture almost nothing). Daily trace file; no size rotation; `%3N` prints a literal `3N` on macOS | REVIEW |
| Config file `config.json` | 5 of its 7 keys are **never read** (`docker_compose_timeout`, `container_start_timeout`, `container_stop_timeout`, `project_name_pattern`, `max_container_history`). Only `log_level` and `log_rotation_days` are | READ |
| `DOCKER_OPS_CONFIG_DIR` alone | Does **not** move state or logs; those default from `$HOME` | READ (config.sh:7-10) |

---

## 2. README, claim by claim

☠ = following the README does something destructive or different from what it says.

| README section | Claim | Actual | Evidence | Fix |
|---|---|---|---|---|
| Header | Repo `github.com/gauravgupta/docker-ops-manager` | Code and LICENSE say `github.com/ggthedev/...` | READ | Use one URL |
| Features | Generate from compose, stack or custom YAML | Compose partly (§1); custom never works; stack untested | LIVE, REVIEW | Rewrite after Phase 2 |
| Features | "Logging with rotation" | Daily files; a bare `>` truncation at logging.sh:410 | READ | Fix or drop the claim |
| Features | "Detailed method tracing" | Only `trace_enter`-instrumented functions | REVIEW | Phase 3.5 |
| Architecture | `config/default.conf` | Doesn't exist | READ | Remove |
| Installation | yq "optional" | Required for every Compose operation | READ | Mark as required |
| Operations | `generate <yaml> … [container_name]` | Name treated as YAML | READ | Phase 2.2 semantics |
| Operations | `install` / `reinstall` "install/update" | ☠ reinstall deletes, then crashes; install crashes | LIVE | Phase 0.4 |
| Operations | `cleanup [container_name]` | ☠ a single name cleans `last_container` | LIVE | Phase 0.2 |
| Operations | `cleanup all` "(DANGER)" | ☠ no prompt at all; wipes volumes too | READ | Phase 0.3 |
| Operations | `config` "Show configuration", `state` "Show state summary" | Aliases of `env` / `status` | LIVE | Fix routing or the docs |
| Options | 5 options listed | Omits `--no-start`, `--image`, `--container-name`, `--reinstall`, every short flag; `--timeout` silently also sets the stop grace (60s) | READ | Generate from help (Phase 5) |
| Examples | `list containers --format json`, `list images --format custom` | Rejected: "Unknown long option" | LIVE | Remove, or implement `--json` (Phase 3.4) |
| Examples | `generate docker-compose.yml web-server` | Fails (`web-server` read as a file) | READ | — |
| Env vars | `DOCKER_OPS_CONFIG_DIR` = config dir | Doesn't relocate state or logs | READ | Derive the defaults from it |
| Env vars | `PROJECT_NAME_PATTERN` default `{name}-{date}` | Actually `project-<service.name>-<DD-MM-YY>` | READ | Remove in Phase 2 (stable names) |
| Env vars | — | Undocumented: `DOCKER_OPS_COMPOSE_BIN`, `DOCKER_OPS_READINESS_TIMEOUT`, `DOCKER_OPS_LOG_LINES` | READ | Document |
| Config file | 7 keys incl. timeouts | 5 never read | READ | Remove or wire |
| State | JSON example | Shape matches; operation values are uppercase (`START`); status vocabulary drifts (`stopped` / `exited` / `removed`) | LIVE | Phase 0.6 / 3 |
| Logging | Log line format | Matches | LIVE | — |
| YAML Support | The README's own Compose example | Would **fail**: no top-level `volumes:` → "volumes must be a mapping" | LIVE (same shape) | Phase 2 |
| YAML Support | Custom `containers:` example | Produces `docker run … null` | REVIEW | Remove (decision D2) |
| Cleanup features | "Retry logic", "force bypasses prompts", "verification" | Retry loop exits on its first failure (`set -e`); `cleanup all` has no prompt to bypass | REVIEW, READ | Phase 3.1 |
| Listing | Output formats table / json / custom | Table only | LIVE | — |
| Error handling | "Graceful degradation", "retry", "state recovery" | yq fallbacks were removed; `set -e` skips error branches; corrupt state is never recovered | LIVE, READ | Phase 3 |
| Troubleshooting | "State inconsistencies: use `cleanup --all` to reset state" | ☠ removes every tool-managed **container** | READ | Replace with `doctor` / delete state.json |
| Troubleshooting | "Remove state.json to reset" | Works (recreated when missing) | READ | Keep |
| Debug | `--log-level DEBUG` | Works | LIVE | — |
| License | MIT with Attribution Requirement | Accurate. Contact email is a placeholder (`@example.com`) | READ | Fix the contact |

**`tests/README.md`:**
- "Smoke needs no daemon for 10 of 11": wrong, about half need it, because `help`, `env`, `list`, `status` and `logs` validate the daemon at startup [LIVE].
- The legacy suite is described as "removed 2026-05-20", but the deletion is **uncommitted**, and `CLAUDE.md` still documents `tests/test_runner.sh`.

---

## 3. Design and feature notes

| Doc | Status | What a daily user would be misled by | Recommendation |
|---|---|---|---|
| `ARG_PARSING_ALGO.md` | Partly stale | Says `start stop` errors as "multiple operations" (actually the last operation flag wins silently, which is how `logs -f -n 100 x` becomes nuke); `-g app.yml my-app` example; "generate with no args errors" (it opens the menu) | **Keep & update**: the single parsing reference |
| `Args_Parser_Refactor.md` | Historical | "Uses getopts" (it doesn't; the header comment at args_parser.sh:7 repeats this); `-cf` "tested" (now errors) | Archive |
| `Getopts_Implementation.md` | Obsolete | Its flag table is wrong almost letter by letter: `-s` is **stop** not start, `-t` is timeout not restart, and `-x -u -a -C -o` don't exist | Archive with a SUPERSEDED banner |
| `Help_System_Refactor.md` | Partly stale | `help -g` = `help generate`: ☠ actually runs generate; `help -c` cleans. `help` "works": needs the daemon | Merge into ARG_PARSING_ALGO |
| `Animation_Features.md` | Partly stale | "60fps", "checks stdout is a terminal", "no impact on timing" (each generate step sleeps 1.2s) | Merge into Signal_Based_Animation |
| `Signal_Based_Animation.md` | Partly stale | Wrong parameters, trap and timings. Doesn't mention that the exit cleanup **`kill -9`s any process matching "animation"** | Update (after the Phase 3.4 simplification, mostly delete) |
| `Single_Trace_File_Approach.md` | Partly stale, details mostly wrong | Daily file, not one file; no 10MB rotation; `DOCKER_OPS_TRACE_FILE` unused; header prints `docker-ops.sh true`; millisecond timestamps broken on macOS | **Update first**: CLAUDE.md tells developers to read it |
| `No_Start_Flag.md` | Partly stale | `generate compose.yml web-app --no-start` and `install web-app --no-start` both fail; "`start` starts them all" (starts only `last_container`) | Update |
| `State_Cleanup_Fix.md` | Historical | ☠ uses `cleanup --all` to mean the full wipe; today the full wipe is `cleanup all`, with no prompt | Archive; move the hazard into the README |
| `Error_Handling_Improvements.md` | Partly stale | The ❌/💡 messages exist, but `set -e` aborts before most of them on single-target paths | Update, or archive and record in TD |
| `IMMEDIATE_ACTIONS_IMPLEMENTED.md` | Historical | "All handlers use handle_container_operation" (restart and cleanup don't; that's where C2 lives) | Archive; move leftovers to TD |
| `CODE_DUPLICATION_ANALYSIS.md` | Historical | Phases 2–3 never built | Archive |

**Contradictions between docs:**
- `Getopts_Implementation` and `Args_Parser_Refactor` (getopts) vs `ARG_PARSING_ALGO` (hand-rolled loop). The code matches ARG_PARSING_ALGO, and **TECHNICAL_DEBT §6.1 has it backwards**.
- Short-flag letters disagree across docs (`-s` start vs stop; `-t` restart vs timeout).
- Help text says "generate … does not start it"; `No_Start_Flag` and the code start by default.
- `State_Cleanup_Fix`: `--all` = full wipe. README and help: `--all` = state-managed, `all` = full wipe.
- `Animation_Features` (inline dots) vs `Signal_Based_Animation` (background process; current).
- `IMMEDIATE_ACTIONS` ("all duplication eliminated") vs `CODE_DUPLICATION_ANALYSIS` (8 handlers in scope).

---

## 4. Chunk logs: claimed fixes vs current code

| Chunk | Claim | Status | Evidence |
|---|---|---|---|
| 0 | Smoke is the gate | Holds, but weak | 11 tests, none creates a container |
| 1 | Single EXIT/INT/TERM trap with re-entry guard | **Incomplete** | Handler never `exit`s, so Ctrl-C continues (LIVE). Chunk 1's own Phase 1 flagged it |
| 1 | Rename → `docker-ops.sh` | Holds | — |
| 2 | install/reinstall/update routed | Routing holds; **behaviour broken** | generate.sh never sourced from install.sh (LIVE) |
| 2 | `_compose_bin`, v2 first | Holds | container_ops.sh:27-41 |
| 2 | `// empty` state lookup | Holds | state.sh:400 |
| 3 | Multi-service generate | **Incomplete** | Per-service failures counted as success; `volumes: null` always appended (LIVE) |
| 3 | `generate f.yml web` generates `web` | **Claim was wrong** | args_parser.sh:202 |
| 3 | status/logs iterate all names | Holds | — |
| 3 | `DOCKER_OPS_LOG_LINES` | Partial | Multi-target only; single is hard-coded to 50 |
| 3i2 | yq required | Holds | Dead non-yq fallback remains, generate.sh:303-318 |
| 4 | Exit codes propagate | Holds **by accident** | `set -e` exits before `rc=$?`; no message, no state update |
| 4 | `--timeout` → `docker stop -t` | **Regressed** | Default 60, inside a 60s `timeout` → exit 124 (LIVE) |
| 4 | `install --force` removes + reinstalls | **Claim was wrong** | Removes the state record first, then "No information found" |
| 4 | `set_config_value` type-safe | Holds; **dead code** | No callers |
| 4i3 | 41-site SC2155 sweep | **Regressed in effect** | Under `set -e` the new form exits before `rc=$?`, so the error branches are unreachable |
| 5 | YAML `readiness_timeout` honoured | **Claim was wrong** | Looked up by container name: `db` gives 120, `docker-ops-postgres-db` gives `null` (spot-checked with yq). CLI default 60 wins anyway |
| 5 | Examples resolve from repo root | **Claim was wrong** | They resolve against `/tmp` (LIVE) |
| 5 | api-service / web-app short-form volumes | **Regressed** | Without top-level `volumes:` generate fails |
| 5i1 | `cleanup` canonical verb | Holds | — |
| 8 | All TD links resolve | Regressed | TD 1.10 → deleted `tests/test_runner.sh` |

**Deferred in chunk docs but missing from `TECHNICAL_DEBT.md`:**
- The `set -e` interaction (the plan's "set +e around inner loops" was never done).
- The INT/TERM handler never exits.
- Hermetic smoke (smoke still writes your real `~/.config`).
- The 11 visible shellcheck warnings, and the SC2034/SC2207 disables.
- End-to-end verification of install/reinstall/update.
- The compose reachability check in `validate_config`.
- The help-text overhaul.
- Docs citing stale line numbers.

---

## 5. Planning docs and reports

| Doc | Status | Notes |
|---|---|---|
| `TECHNICAL_DEBT.md` | Partly stale | Wrong diagnoses: §1.2 (api-service/web-app are compose, not custom), §1.3 (vocabulary inverted), §6.1 (direction backwards), §7.3 (mounts resolve to `/tmp`, not the repo root). §9.3 says the tool is "good enough for daily use after chunk 5", which the evidence contradicts. §1.2 was edited in place, uncommitted, despite TD's own "never edit inline" rule. Still the right *home* for deferrals |
| `FUTURE_ROADMAP.md` | Aspirational (Jan 2024) | Phases 1–3 (parallelism, depends_on ordering, rollback) are delivered by delegating to `docker compose`. Phases 4–7 (monitoring, K8s, REST, RBAC) are out of scope for a personal daily driver. Its own §1.2 "native docker-compose" is the right idea → archive with that note |
| `readiness_timeout.md` | **Wrong on the essentials** | Precedence order inverted (CLI wins, and is always 60); "no healthcheck → waits for running" is false (waits the full timeout); the YAML override is looked up by the wrong key; its CLI example's `db` is parsed as a YAML file |
| `Notes.md` | Mixed | Traefik troubleshooting: historical. "Generate vs Install" workflow: both halves fail today. Animation fix: superseded. Interactive menu: largely accurate as a description (not re-tested live) |
| `coverage-20-05-26.md` | Accurate as a snapshot | Method still valid; numbers dated |
| `brittle-areas-20-05-26.md` | Superseded | §9 and §11 diagnoses corrected in the 27-11-26 report |
| `brittle-areas-27-11-26.md`, this file | Current | — |
| `chunk_template.md` | Current as process | Add a Result column to user-run tests (plan Phase 1.2) |

---

## 6. Docs action list (input to plan Phase 5)

1. **Now (Phase 1.3):** fix the ☠ rows in the README. Add a "Known issues (pre-2.0)" box. Correct `readiness_timeout.md`. Update `CLAUDE.md` (test_runner gone; agent safety rules).
2. **Archive to `docs/archive/`** with a one-line banner each:
   - Args_Parser_Refactor
   - Getopts_Implementation
   - State_Cleanup_Fix
   - IMMEDIATE_ACTIONS_IMPLEMENTED
   - CODE_DUPLICATION_ANALYSIS
   - FUTURE_ROADMAP
   - brittle-areas-20-05-26
3. **Merge:** Help_System_Refactor → ARG_PARSING_ALGO; Animation_Features → Signal_Based_Animation.
4. **Update after the code changes:**
   - ARG_PARSING_ALGO (Phase 0.1)
   - Single_Trace_File_Approach (Phase 3.5)
   - No_Start_Flag (Phase 2)
   - Error_Handling_Improvements (Phase 3.1)
   - TECHNICAL_DEBT (close and correct entries; add the missing deferrals from §4)
5. **Replace** README sections with ones generated from `help` (doc-generator agent), and add the README claim→test map.
