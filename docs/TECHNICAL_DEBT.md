# Technical Debt

This file is the single source of truth for everything the MVP-finalization chunks 0-5 (and ongoing chunks 7 + 9) **intentionally did not do**, plus everything captured mid-flight during execution. Each entry follows a uniform shape:

- **What:** one-sentence description of the gap.
- **Where:** `path/to/file.sh:line` or section reference.
- **Why deferred:** which chunk surfaced it and why it wasn't fixed there.
- **Next step:** concrete recommended fix or design direction (one-liner — not a full design spec).
- **Audit:** link back to plan section and `chunk_<N>_edit.md` if applicable.

When an item is later resolved, the entry gets struck through or moved to "Resolved during execution" at the bottom of its section — never deleted inline, so the audit trail stays intact.

**Cross-references:**

- Plan: [`.cursor/plans/finalize_docker-ops_mvp_928ad32d.plan.md`](../../.cursor/plans/finalize_docker-ops_mvp_928ad32d.plan.md)
- Chunk audit trail: [`docs/chunk_0_edit.md`](chunk_0_edit.md) through [`docs/chunk_5_edit.md`](chunk_5_edit.md) (+ this chunk: [`docs/chunk_8_edit.md`](chunk_8_edit.md))
- Pending chunks: **chunk 7** (GitHub Actions CI) and **chunk 9** (Doxygen sweep, deferred from chunk 6 slot)

---

## 1. Captured during execution (chunks 0-5)

### Correctness / wiring gaps

#### 1.1 `install_container` does not fall back to `install_container_from_image`

- **What:** `install_container` aborts when the state record for a container has no `yaml_source`. There's an `install_container_from_image` path that could take over but is never invoked from the unified install flow.
- **Where:** [`operations/install.sh`](../operations/install.sh) — `install_container` and `install_container_from_image`.
- **Why deferred:** discovered during chunk 2's routing fix when the dispatch suddenly started reaching `install_container` for state-only entries; out of scope for the routing chunk.
- **Next step:** in `install_container`, if state record lacks `yaml_source`, look up `image` in the state record and delegate to `install_container_from_image`. Add a smoke assertion for the image-only install path.
- **Audit:** [`chunk_2_edit.md`](chunk_2_edit.md) caveats; plan "Out-of-MVP items captured during execution".

#### 1.2 Custom-YAML generate path never waits for container readiness

- **What:** `wait_for_container_ready` honors the per-service `x-docker-ops.readiness_timeout` annotation when it's passed `yaml_file` as its third arg. There are **two** generate code paths and they differ:
  - **Docker Compose path** (`operations/generate.sh:364`): correctly invokes `wait_for_container_ready "$container_name" "${TIMEOUT:-}" "$yaml_file"` — the override flows through, this is fine.
  - **Custom-YAML / docker-run path** (`operations/generate.sh:480-502`): calls `create_container`, updates state to `"running"`, prints success, and returns — **never invokes `wait_for_container_ready` at all**. The user gets a "success" line the instant `docker run` exits, regardless of whether the app inside has finished initializing or is already crash-looping.
  - Effect: for compose YAMLs the per-service timeout works; for custom-YAML examples (`examples/api-service.yml`, `examples/web-app.yml` and similar) there is no readiness wait whatsoever, and the state file lies until `docker ps -a` is consulted.
- **Where:** [`operations/generate.sh:480-502`](../operations/generate.sh) — after `create_container` success, before `return 0`. Add the missing `wait_for_container_ready "$container_name" "${TIMEOUT:-}" "$yaml_file"` call mirroring line 364.
- **Why deferred:** discovered at chunk 5 iter 1 (initial framing wrong — assumed both paths shared the gap; verified 2026-05-20 daily-driver check that only the custom-YAML path is affected). One-line fix at the call site but materially changes runtime behaviour, so it warrants its own chunk with a smoke assertion.
- **Next step:** add the `wait_for_container_ready` call after the custom-YAML state update. Add a smoke test that times an annotated service and asserts wait exceeds 60s.
- **Audit:** [`chunk_5_edit.md`](chunk_5_edit.md) iter 1; verified [`brittle-areas-20-05-26.md`](brittle-areas-20-05-26.md) §2.

#### 1.3 `force_stop_container` and normal `stop_container` use different state vocabulary

- **What:** After a successful force-stop, `force_stop_container` writes state status `"stopped"`. After a normal stop, `stop_container_operation` writes `"exited"`. These are functionally the same end state but read differently from `./docker-ops.sh status`.
- **Where:** [`operations/stop.sh`](../operations/stop.sh) — both functions; state writes via `update_container_status`.
- **Why deferred:** chunk 4 iter 2 fix focused on the SC2155 correctness bug; vocabulary normalization was out of scope. Chunk 5 explicitly excluded it.
- **Next step:** pick one ("exited" matches Docker's own status vocabulary; preferred). Update `force_stop_container` to write `"exited"`. Audit all `update_container_status` call sites in stop/cleanup paths for the same drift.
- **Audit:** [`chunk_4_edit.md`](chunk_4_edit.md) iteration 2 caveats; plan "Chunk-5 tactical decisions" defers this.

#### 1.4 `route_operation` exit-code propagation contract has no full-coverage test

- **What:** Chunk 4 made `handle_container_operation` capture inner-function exit codes and made `main` exit with `route_operation`'s rc. The contract works because each case arm's last statement is the actual operation call. If a future arm adds trailing statements (logging, cleanup, etc.) and the last is not the operation, `route_operation` silently starts returning 0 for failed ops.
- **Where:** [`docker-ops.sh`](../docker-ops.sh) — `route_operation` dispatch. Today only `install_fake_returns_nonzero` (smoke) covers this for the install path.
- **Why deferred:** chunk 4 prioritized landing the propagation; covering every dispatch arm with a smoke assertion would have doubled the chunk.
- **Next step:** in chunk 7 CI (or a follow-up), extend smoke with parameterized "operation X with a definitely-failing arg returns non-zero" assertions for stop, start, generate, cleanup. Three lines each.
- **Audit:** [`chunk_4_edit.md`](chunk_4_edit.md) caveats.

### UX gaps

#### 1.5 `--lines` flag for `logs` not wired

- **What:** `show_multiple_containers_logs` reads `$DOCKER_OPS_LOG_LINES` (default 50). No matching CLI flag — users have to export an env var to override.
- **Where:** [`operations/logs.sh`](../operations/logs.sh); [`lib/args_parser.sh`](../lib/args_parser.sh) (where the flag would be added).
- **Why deferred:** chunk 3 fixed the multi-container dispatch bug (was popping the last positional arg as a line count). Adding a flag was scope-creep.
- **Next step:** add `-L|--lines N` to the args parser; thread it into `DOCKER_OPS_LOG_LINES` so the existing reader continues to work.
- **Audit:** [`chunk_3_edit.md`](chunk_3_edit.md) caveats.

#### 1.6 `--reinstall` long flag missing from per-command help

- **What:** Chunk 2 added `--reinstall` as a long flag and added `reinstall` to `valid_operations`, but didn't update `print_command_help` to mention the new flag.
- **Where:** [`lib/args_parser.sh`](../lib/args_parser.sh) — `print_command_help` case arm for `install|reinstall`.
- **Why deferred:** chunk 2 was a routing fix; help-text update was deferred to keep scope tight.
- **Next step:** one-line edit to the `install|reinstall|i` help block listing `--reinstall` alongside `reinstall` as the operation name.
- **Audit:** [`chunk_2_edit.md`](chunk_2_edit.md) caveats.

### Naming / lint cosmetics

#### 1.7 435 cosmetic SC2155 occurrences silenced via `.shellcheckrc`

- **What:** Chunk 4 iter 3 audited the **dangerous** SC2155 variant — `local x=$(cmd); local rc=$?` where `$?` was tested — and swept 41 sites. The **safe** variant (value-consumed only, exit code never checked) remains at 435 occurrences and is silenced in `.shellcheckrc`.
- **Where:** Mostly `lib/container_ops.sh`, `lib/state.sh`, `lib/yaml_parser.sh`, `lib/utils.sh`. Run `shellcheck -x docker-ops.sh lib/*.sh operations/*.sh tests/smoke.sh 2>&1 | grep SC2155 | wc -l` to surface the count (after removing the `disable=SC2155` line in `.shellcheckrc`).
- **Why deferred:** mechanical at scale (~435 sites), but each requires manual judgment to avoid breaking pipes-with-exit-codes patterns. Pre-existing pattern, not chunk-4-caused.
- **Next step:** standalone sweep chunk. Mechanical transform `local x=$(cmd)` → `local x; x=$(cmd)`. Run shellcheck SC2155-only after each file to confirm zero remain. Update `.shellcheckrc` to remove the disable.
- **Audit:** [`.shellcheckrc`](../.shellcheckrc) inline docs; [`chunk_4_edit.md`](chunk_4_edit.md) iteration 3.

#### 1.8 `cleanup_unused_networks` misname

- **What:** Function name implies it lists unused networks, but it lists **all custom networks** (not just unused). Likely the same drift exists for related cleanup helpers.
- **Where:** [`operations/cleanup.sh`](../operations/cleanup.sh) — `cleanup_unused_networks` and nearby functions.
- **Why deferred:** chunk 3 was multi-container fixes; cleanup module naming audit was out of scope.
- **Next step:** rename to `list_custom_networks` (passive) or fix the function to actually filter on `--filter "dangling=true"`. Audit `cleanup_unused_volumes` for the same.
- **Audit:** plan "Out-of-MVP items captured during execution".

#### 1.9 `_compose_bin` re-probes Docker on every call

- **What:** Resolves `docker compose version >/dev/null 2>&1` each invocation — small but unnecessary overhead for batch operations that call it dozens of times.
- **Where:** [`lib/container_ops.sh`](../lib/container_ops.sh) — `_compose_bin`.
- **Why deferred:** chunk 2's job was to fix Compose v1/v2 detection, not optimize it.
- **Next step:** memoize via a file-scope variable. `_COMPOSE_BIN_CACHED=""; if [[ -z $_COMPOSE_BIN_CACHED ]]; then ... fi; printf '%s' "$_COMPOSE_BIN_CACHED"`.
- **Audit:** [`chunk_2_edit.md`](chunk_2_edit.md) caveats.

### Legacy debt

#### 1.10 `tests/{unit,integration,functional,security,performance}/` are stale

- **What:** The category test directories under `tests/` reference function names that no longer exist, target a non-existent binary (`docker-ops-manager` instead of `docker-ops.sh`), and assume YAML schemas the tool no longer supports.
- **Where:** [`tests/unit/`](../tests/unit/), [`tests/integration/`](../tests/integration/), [`tests/functional/`](../tests/functional/), [`tests/security/`](../tests/security/), [`tests/performance/`](../tests/performance/), [`tests/test_runner.sh`](../tests/test_runner.sh).
- **Why deferred:** chunk 0 chose to build `tests/smoke.sh` from scratch as the gate rather than rehabilitate the legacy suite. The legacy suite still exists for archaeological reasons.
- **Next step:** either (a) rewrite each category against the current CLI surface, or (b) move them to `tests/_legacy/` with a README explaining the archive status. Option (b) is the 5-minute path; (a) is the multi-chunk path.
- **Audit:** [`chunk_0_edit.md`](chunk_0_edit.md); [`tests/README.md`](../tests/README.md) still describes the legacy structure as canonical.

### Cosmetic items (merged)

#### 1.11 Trailing-newline absent on chunk-5-edited YAMLs

- **What:** `examples/api-service.yml` and `examples/web-app.yml` end mid-line after `restart: unless-stopped` (no trailing newline) following chunk 5's long-form → short-form `volumes:` collapse. yq, docker-compose, and most editors handle this fine; cosmetic only.
- **Where:** [`examples/api-service.yml`](../examples/api-service.yml), [`examples/web-app.yml`](../examples/web-app.yml).
- **Why deferred:** would have required a separate `printf '\n' >>` edit per file; not worth interrupting chunk-5 flow for.
- **Next step:** any editor save with "ensure final newline" enabled fixes it. Or batch fix: `for f in examples/api-service.yml examples/web-app.yml; do [[ -n "$(tail -c1 "$f")" ]] && printf '\n' >> "$f"; done`.
- **Audit:** [`chunk_5_edit.md`](chunk_5_edit.md) caveats.

### Resolved during execution (audit trail only)

The following item was discovered mid-flight and fixed in the same chunk. Kept here for traceability — do not act on it; it is closed.

#### 1.12 ~~`cleanup` was missing from `valid_operations`~~ — resolved chunk 5 iter 1

- **What was:** Args parser accepted `clean|delete|remove|nuke` but not `cleanup`. README, plan, chunk docs, the `operations/cleanup.sh` module, all `cleanup_*` function names, and every `print_section` log string used `cleanup` — so the documented examples like `./docker-ops.sh cleanup --all` failed with `Invalid operation: cleanup`.
- **Resolution:** 5 edits in [`lib/args_parser.sh`](../lib/args_parser.sh) + 1 edit in [`docker-ops.sh:144`](../docker-ops.sh) added `cleanup` as the canonical verb. `clean|delete|remove` remain accepted aliases.
- **Audit:** [`chunk_5_edit.md`](chunk_5_edit.md) iteration 1.

---

## 2. Portability

#### 2.1 Stock-bash 3.2 not supported

- **What:** Codebase uses bash 4+ features: associative arrays in places, `${var^^}` upper-casing (chunk 4 `--log-level` normalization), `mapfile`/`readarray`. macOS ships bash 3.2 by default (`/bin/bash`); users without homebrew bash hit unobvious failures.
- **Where:** `lib/args_parser.sh` (`${_lvl^^}`); `lib/state.sh`; assorted `local -A` usage.
- **Why deferred:** plan explicitly excludes "stock-bash 3.2 portability work".
- **Next step:** either (a) declare bash-4-or-die at script entry with a friendly check and Homebrew install hint, or (b) refactor to bash-3-compatible constructs (significant work; deletes a category of clarity).

#### 2.2 BSD coreutils assumptions

- **What:** Some commands assume GNU `date` / `xargs` / `awk` / `timeout` behaviour (GNU long flags, `date -d`, `timeout` exists). On macOS without coreutils these fall through or error.
- **Where:** Sprinkled across `lib/utils.sh`, `lib/state.sh`, `operations/cleanup.sh`.
- **Why deferred:** plan excludes BSD-coreutils porting.
- **Next step:** dependency check at startup that warns when BSD variants are detected; document `brew install coreutils` for macOS users.

#### 2.3 Linux-only system metrics in `utils.sh`

- **What:** `get_system_load_info` and related helpers call `free`, `top`, `netstat` in Linux-specific forms. On macOS these output nothing or error.
- **Where:** [`lib/utils.sh`](../lib/utils.sh) — system-info section.
- **Next step:** OS-detect (`uname -s`) and branch to `vm_stat` / `top -l 1` / `netstat -an` on Darwin, or hide the section entirely on non-Linux.

---

## 3. Refactoring

#### 3.1 Split `lib/utils.sh` (2170 lines)

- **What:** `utils.sh` is a kitchen-sink module holding output helpers, system probes, animation routines, interactive menus, and command-builders. 81 functions — by far the biggest file in the repo.
- **Where:** [`lib/utils.sh`](../lib/utils.sh).
- **Next step:** split into `lib/output.sh` (print_*, animation), `lib/sysinfo.sh` (system probes), `lib/menu.sh` (interactive menus), keep `utils.sh` as a thin facade with `source` lines for back-compat during the split.

#### 3.2 Dedup `build_docker_run_command` vs `build_docker_run_preview`

- **What:** Two functions build a `docker run` command-line — one for execution, one for preview. Diverged over time; the preview form may not match exactly what gets run.
- **Where:** [`lib/container_ops.sh`](../lib/container_ops.sh) — `build_docker_run_command` and `build_docker_run_preview`.
- **Next step:** unify behind a single builder that returns the array; both consumers join/print it differently.

#### 3.3 JSON state atomicity (flock)

- **What:** `lib/state.sh` reads, mutates, and writes `state.json` without locking. Concurrent invocations (rare today; common once CI uses the tool) race.
- **Where:** [`lib/state.sh`](../lib/state.sh).
- **Next step:** wrap state mutations in `flock` on a lock file at `~/.config/docker-ops-manager/state.lock`. Document the lock file.

#### 3.4 Unify status vocabulary (running / stopped / exited / created / unknown)

- **What:** Different code paths write different status strings for the same container state. Caller comparisons (`[[ "$status" == "running" ]]`) are brittle.
- **Where:** Cross-cutting — [`lib/state.sh`](../lib/state.sh), [`operations/stop.sh`](../operations/stop.sh) (see entry 1.3), [`operations/status.sh`](../operations/status.sh).
- **Next step:** define a canonical enum in `lib/state.sh`; replace string literals at all call sites; add a smoke assertion that the post-stop status equals the canonical "exited" value.

---

## 4. Security hardening

#### 4.1 Shell quoting in `container_ops.sh` command builders

- **What:** `bash -c "$cmd"` is used where `$cmd` is built from container names and user-supplied args without quoting. A container name containing `; rm -rf ...` would inject. Low practical risk because container names come from user-edited YAML, but a real injection vector.
- **Where:** [`lib/container_ops.sh`](../lib/container_ops.sh) — `execute_docker_command` and surrounding builders.
- **Next step:** stop using `bash -c "$cmd"`. Build commands as arrays and invoke via `"${cmd[@]}"`. No string interpolation.

#### 4.2 State-sync substring matching

- **What:** `sync_state_from_docker` (or similar) compares container names with substring matches in places, so a state entry for `web` could accidentally match `web-staging` and vice versa.
- **Where:** [`lib/state.sh`](../lib/state.sh).
- **Next step:** anchor all name comparisons (`^name$` in grep, `[[ "$a" == "$b" ]]` in bash). Add a smoke assertion using two containers whose names share a prefix.

---

## 5. Tests

#### 5.1 Full rewrite of category suite

- **What:** See entry 1.10. The `tests/{unit,integration,functional,security,performance}/` directories reference a non-existent binary and obsolete YAML schemas. None of them currently run via the test_runner.
- **Where:** [`tests/`](../tests/) (everything outside `tests/smoke.sh` and the `test_*.sh` ad-hoc scripts).
- **Next step:** decision required. Either (a) rewrite against current CLI as a multi-chunk effort, or (b) archive to `tests/_legacy/` with a README. Plan currently leans toward (b) as the 5-minute path.

#### 5.2 Smoke covers happy paths only

- **What:** `tests/smoke.sh` (11 tests) exercises help/version/env/list/status/logs/arg-validation/install-fake. Real round-trips (generate → status → stop → start → cleanup) are not covered.
- **Where:** [`tests/smoke.sh`](../tests/smoke.sh).
- **Next step:** add a "full lifecycle" smoke block guarded by a `DOCKER_OPS_FULL_SMOKE=1` env var so it stays opt-in (Docker-using, slow).

---

## 6. Docs reconcile

#### 6.1 `ARG_PARSING_ALGO.md` vs `Getopts_Implementation.md` contradict each other

- **What:** Both files describe argument parsing; they predate the args-parser refactor and disagree about how flags are parsed, ordering, validation.
- **Where:** [`docs/ARG_PARSING_ALGO.md`](ARG_PARSING_ALGO.md), [`docs/Getopts_Implementation.md`](Getopts_Implementation.md).
- **Next step:** pick the current truth (`Getopts_Implementation.md` is closer to today's code after chunk 4's `--timeout` and `--log-level` validation landed); update it to match; mark the other deprecated or merge.

#### 6.2 README does not mention legacy aliases

- **What:** After chunk 5 iter 1, `cleanup` is canonical and `clean|delete|remove` are legacy aliases. README only mentions `cleanup`. Users of `clean` (from shell history) won't know it still works.
- **Where:** [`README.md`](../README.md) — operations table at line 81-82 region.
- **Next step:** add a one-liner: "Aliases: `clean`, `delete`, `remove` accepted for back-compat."

#### 6.3 Older docs may still mention `docker-manager.sh`

- **What:** Chunk 1 swept 392 references across 28 files renaming `docker-manager.sh` → `docker-ops.sh`. 14 historical references were intentionally kept (in chunk_0_edit.md and tests/smoke.sh) for audit-trail accuracy. Other older `docs/*.md` files may still have leftovers.
- **Where:** [`docs/`](.) — assorted older files (`Animation_Features.md`, `No_Start_Flag.md`, `Help_System_Refactor.md`, etc.).
- **Next step:** `grep -rn 'docker-manager.sh' docs/` and update each non-historical occurrence.

---

## 7. Examples

#### 7.1 Traefik 404 health endpoint

- **What:** `examples/traefik-app.yml` healthcheck probes `http://localhost:8082/` which returns 404 on a default Traefik install. Healthcheck reports unhealthy even when the proxy is up.
- **Where:** [`examples/traefik-app.yml`](../examples/traefik-app.yml).
- **Next step:** change probe to `/api/version` or `/ping` (Traefik exposes these on the dashboard port).

#### 7.2 Network defaulting and dashboard/API exposure

- **What:** `examples/traefik-app.yml` sets `TRAEFIK_API_INSECURE=true` and exposes the dashboard. Fine for examples, but reads as a security misdemeanor without a comment explaining the example-only intent.
- **Where:** [`examples/traefik-app.yml`](../examples/traefik-app.yml).
- **Next step:** add an inline `# example-only — do not use in production` comment near the API/dashboard env vars.

#### 7.3 "Run examples from repo root" is implicit

- **What:** After chunk 5 the `examples/*.yml` files use `./examples/<svc>/...` relative bind-mounts. The implicit contract is "invoke `docker-ops.sh` from `docker-ops-manager/`." Today this is not documented in README or in the examples themselves.
- **Where:** [`README.md`](../README.md); [`examples/`](../examples/) (top-level — no README).
- **Next step:** add a one-line note to the README "Usage" section, and optionally drop an `examples/README.md` that says the same thing.

---

## 8. Roadmap (deferred phases)

The original plan deferred a multi-phase roadmap. Listed here for completeness — none of these are MVP-blocking, but a future maintainer should know they exist as design pointers.

| Phase | Scope                                                                                  | Status |
|-------|----------------------------------------------------------------------------------------|--------|
| 1     | Parallel `generate` via `xargs -P` (multi-service Compose files run sequentially today)| Deferred |
| 2     | `depends_on` / topological ordering (today: arbitrary YAML order)                      | Deferred |
| 3     | Rollback on partial failure (today: partial state is left as-is)                       | Deferred |
| 4     | Monitoring / metrics collection                                                        | Deferred |
| 5     | Kubernetes adapter (translate Compose → K8s manifests)                                 | Deferred |
| 6     | REST API surface                                                                       | Deferred |
| 7     | RBAC / multi-user permissions                                                          | Deferred |

Phases 1-3 are the only ones plausibly worth picking up in the next 6 months. 4-7 are aspirational.

---

## 9. Phase-2 architecture options

Per user request: three options are documented with pros/cons. **No decision has been made** — this section is for future discussion.

### 9.1 Stay bash

- **Pros:**
  - Zero migration cost; codebase already exists and is mostly working.
  - No new language for contributors to learn.
  - Single-file install via `brew install` (existing tap).
  - Bash is universally present in the target environments (macOS dev, Linux CI).
- **Cons:**
  - Maintainability ceiling hit: `lib/utils.sh` at 2170 lines; ~280 functions; cross-file dependencies non-obvious; testing is painful.
  - Interactive menus and TUI features are awkward in pure bash.
  - Error handling, exit-code propagation, and JSON state mutation are all fragile (see chunks 4 + the SC2155 chunk-4 iter 3 saga).
  - Future features (parallel generate, depends_on ordering, rollback) compound the complexity.

### 9.2 Go + bubbletea hybrid

- **What:** Replace interactive menus (`utils.sh` ~800 lines) and state I/O (`state.sh` ~600 lines) with a small Go binary built on bubbletea (TUI) and the standard `encoding/json` library. Bash stays as the orchestrator and shell-out layer.
- **Pros:**
  - Single Go binary distributable via the existing brew tap.
  - High-quality TUI experience (real terminal handling vs ANSI escapes by hand).
  - Type-safe state I/O eliminates a class of bugs (the chunk-2 `"null"` literal, chunk-4 jq quoting).
  - Most of the bash codebase stays untouched.
- **Cons:**
  - Build pipeline gets more complex (Go + bash + brew formula).
  - Two languages to maintain. Contributor onboarding cost increases.
  - Boundary between Go and bash needs careful design — state writes must happen from one place only to avoid races.

### 9.3 Full Go rewrite

- **What:** Retire bash entirely. Reimplement the CLI, state, YAML parsing, Docker operations, and lifecycle in Go.
- **Pros:**
  - Clean slate; no SC2155, no exit-code propagation gymnastics, no `local x=$(cmd); rc=$?` traps.
  - Real test framework (`go test`).
  - Single binary; trivial distribution; trivial cross-platform.
  - Type safety throughout. Refactoring is sane.
- **Cons:**
  - Highest upfront cost — months not weeks.
  - Long break-even point (the current bash tool is good enough for daily use after chunk 5).
  - Risk of feature drift between old and new during transition; or risk of "rewriting it because rewriting is fun" trap.

---

## 10. Out-of-scope (intentional)

Plan-level exclusions kept here for transparency:

- **`homebrew-docker-ops-manager` tap updates** — the sibling repo's formula still points at `docker-manager.sh`-era naming and won't pick up post-rename changes until republished.
- **Full unit-test coverage** — smoke covers happy paths only (see 5.2).
- **Doxygen documentation** — was originally chunk 6; deferred to chunk 9 because the 280-function sweep over-runs the chunk-6 budget. [`chunk_8_edit.md`](chunk_8_edit.md) Phase 1 documents the deferral.

---

## 11. Cross-references / pending chunks

- **Chunk 7 (pending)** — `.github/workflows/ci.yml` lint + smoke + audit-trail. **Docs job deferred to chunk 9.** Will reference this file in the audit report so PR reviewers see the deferral inventory.
- **Chunk 9 (pending)** — Doxygen sweep across all ~280 functions. Mechanical convert-only of existing `# Purpose / # Inputs / # Outputs / # Side Effects` headers into `@brief / @description / @param / @return / @sideeffects` tags. Will also wire the docs job into chunk-7's CI workflow.

When chunks 7 + 9 land, update this file's `## 10. Out-of-scope` section to remove "Doxygen documentation" (it'll be done) and append the docs job to the chunk-7 CI cross-reference.

---

**Last updated:** 2026-05-20 — chunk 8 entry.
**Authoring chunk:** [`chunk_8_edit.md`](chunk_8_edit.md).
