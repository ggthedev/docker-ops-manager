# Chunk 8 — TECHNICAL_DEBT.md

**Started:**   2026-05-20 (entry)
**Completed:** YYYY-MM-DD HH:MM   <!-- update once Phase 4 is written -->

---

## Phase 1: Problem & Planned Actions

### Problem

The MVP plan deferred a long list of items: some captured as "Out of scope (deferred → TECHNICAL_DEBT.md)" up-front, others discovered mid-flight during chunks 0-5 ("Out-of-MVP items captured during execution"), and three phase-2 architecture options the user wants documented but not decided. All of them currently live scattered across the plan file and the various `chunk_<N>_edit.md` notes. After the chunk-sequence shuffle (chunk 6 deferred to chunk 9), nothing else holds these together.

Chunk 8 produces `docker-ops-manager/docs/TECHNICAL_DEBT.md` as the single source of truth for "everything we intentionally did not do, and why." This:

- Gives chunk 7 (CI) a stable reference for what the CI workflow does **not** need to cover.
- Gives chunk 9 (Doxygen) a stable reference for what tag-conventions to skip/stub.
- Gives any future contributor (or future-you) a single file to grep when wondering "did anyone notice X?"
- Closes the audit-trail loop: every deferral now has a permanent home with rationale + recommended next step.

This is a writing chunk — no code touched. The only deliverable is the Markdown file plus the per-chunk doc itself.

### Planned actions

Single file: `docker-ops-manager/docs/TECHNICAL_DEBT.md`. Structure (~10 sections):

1. **Header / context** — one paragraph explaining what this file is, how items got here, and the MVP-chunk audit trail it closes.
2. **Captured during execution (chunks 2-5)** — the highest-value section. ~12 entries, each: short description, file:line where the issue lives, why it was deferred, recommended next step. Items already known:
   - `install_container` → no fallback to `install_container_from_image` when state has no `yaml_source` (chunk 2)
   - `--lines` flag for `logs` (today only the env var; chunk 3)
   - Help text for `--reinstall` not added to `print_command_help` (chunk 2)
   - `_compose_bin` re-probes on every call (memoize candidate)
   - `cleanup_unused_networks` misname — lists all custom networks
   - `force_stop_container` state vocabulary `"stopped"` vs normal stop's `"exited"` (chunk 4 iter 2)
   - 435 cosmetic SC2155 occurrences silenced in `.shellcheckrc` (chunk 4 iter 3) — mechanical sweep candidate
   - `route_operation` implicit exit-code contract not test-covered for all ops (chunk 4)
   - Legacy `tests/{unit,integration,functional,security,performance}/` reference non-existent functions (chunk 0 discovery)
   - **`cleanup` was missing from `valid_operations`** — chunk 5 iter 1 *fixed*, recorded as discovery
   - **Per-service `readiness_timeout` wiring gap at `operations/generate.sh` call site** — chunk 5 iter 1 *not fixed*; function returns 120 correctly but caller drops the yaml_file arg
   - No trailing newline on `examples/api-service.yml` + `examples/web-app.yml` (chunk 5 cosmetic)
3. **Portability** — stock-bash 3.2, BSD `date`/`xargs`/`awk`/`timeout`, Linux-only metrics in `utils.sh` (`free`/`top`/`netstat`).
4. **Refactoring** — `lib/utils.sh` (2170 lines) split, `build_docker_run_command` vs `build_docker_run_preview` dedup, JSON state atomicity (flock), unify status vocabulary (running/stopped/exited/created/unknown — ties to the chunk-4 iter-2 caveat).
5. **Security hardening** — shell quoting in `container_ops.sh` (`bash -c "$cmd"` with unquoted names), state-sync substring matching.
6. **Tests** — full rewrite of category suite under `tests/{unit,integration,functional,security,performance}/` against current CLI; today they target a non-existent binary and old YAML schemas.
7. **Docs reconcile** — `docs/ARG_PARSING_ALGO.md` vs `docs/Getopts_Implementation.md` contradict each other (both predate the args-parser refactor); README refresh after chunk-5 / iter-1 (mention `clean|delete|remove` are legacy aliases); script-name mentions in older `docs/*.md` may still say `docker-manager.sh`.
8. **Examples** — Traefik 404 health endpoint, network defaulting, dashboard/API exposure. Plus the "examples must be run from repo root" note that chunk 5 created.
9. **Roadmap (deferred phases)** — phase 1 (parallel generate, `xargs -P`), phase 2 (`depends_on`/topo ordering), phase 3 (rollback), phases 4-7 (monitoring, k8s, REST, RBAC).
10. **Phase-2 architecture options (per user request)** — three options with pros/cons, **no decision**:
    1. Stay bash — keep current model, accept the maintainability ceiling. Lowest cost.
    2. Go + bubbletea hybrid — Go binary for interactive menus (`utils.sh` ~800 lines) and state I/O; bash stays as orchestrator. Medium cost, high TUI quality, single-binary brew distribution.
    3. Full Go rewrite — retire bash entirely. Highest cost, cleanest end state, longest break-even.
11. **Cross-references / pending chunks** — explicit pointer to chunk 9 (Doxygen) and chunk 7 (CI) so this doc anchors the remaining plan.
12. (Optional footer) — last-updated date, links back to plan + each `chunk_<N>_edit.md` for audit-trail continuity.

Each entry under sections 2-10 follows a uniform template:

```markdown
### <Short title>

- **What:** one-sentence description of the gap.
- **Where:** `path/to/file.sh:line` or section reference.
- **Why deferred:** which chunk it was discovered in / why it wasn't fixed there.
- **Recommended next step:** concrete proposed fix or design direction.
- **Audit trail:** link back to plan section and `chunk_<N>_edit.md` if applicable.
```

The "Recommended next step" field is the load-bearing one — it converts a debt entry from "we noticed something" into "here is what to do." Without it the file is a graveyard.

### Why this scope (optional)

Resisting the temptation to redesign or expand any item here. This chunk is **documentation only** — every entry summarizes what's already known, what's already been decided about deferral, and what a future contributor would need to start work. No new analysis. No new fixes. No "while we're at it" creep.

Three things explicitly NOT in chunk 8:

- Any code change (those go in their own chunks).
- Fix proposals beyond a one-line "Recommended next step" — full design specs belong in follow-up chunks.
- Reviewing or revising the chunks-already-done audit trail (`chunk_<N>_edit.md` files) — they stay frozen as historical record.

---

## Phase 2: Execution

> Steps filled in incrementally as content lands.

### Step 1 — <pending> (HH:MM)

- (to be filled)

---

## Phase 3: Testing

### Agent-run verification (non-destructive)

| # | Test                  | Command                                                                | Expected               | Result    | Time  |
|---|-----------------------|------------------------------------------------------------------------|------------------------|-----------|-------|
| 1 | bash -n unaffected    | `bash -n docker-ops.sh lib/*.sh operations/*.sh tests/smoke.sh`        | exit 0 each (no code change) | (pending) | HH:MM |
| 2 | shellcheck unchanged  | `shellcheck -x --severity=warning docker-ops.sh lib/*.sh operations/*.sh tests/smoke.sh` | 11 visible (chunk-5 baseline) | (pending) | HH:MM |
| 3 | Markdown internal links | grep for broken `[`...`](`...`)` references in TECHNICAL_DEBT.md     | all targets resolve to real files / anchors | (pending) | HH:MM |
| 4 | Doc structure check   | count `###` subsection headers per top-level `##` section              | matches Phase 1 outline (10 sections, ~12 captured entries) | (pending) | HH:MM |

### User-run tests (please execute and report back)

| # | Test                       | Command                                                                                                                                                              | Expected outcome                                                                                                                                  |
|---|----------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------|
| 1 | smoke regression (sanity)  | `bash docker-ops-manager/tests/smoke.sh`                                                                                                                             | All 11 tests pass; exit 0 — confirms doc-only chunk didn't introduce a stray edit                                                                  |
| 2 | Read TECHNICAL_DEBT.md     | open `docker-ops-manager/docs/TECHNICAL_DEBT.md` and scan section headers + each "Recommended next step" field                                                       | Every section reads as actionable. Anything that looks vague / un-actionable / wrong gets flagged via `iterate <feedback>`.                       |
| 3 | Spot-check 2 entries       | pick any 2 "Captured during execution" entries and trace the **Audit trail** link back to its `chunk_<N>_edit.md` source                                            | Links resolve; the originating context matches what the TECHNICAL_DEBT entry summarizes                                                          |

---

## Phase 4: Handoff

**Completed:** YYYY-MM-DD HH:MM

### Files touched

| Path                                                           | Change                                                                                          |
|----------------------------------------------------------------|-------------------------------------------------------------------------------------------------|
| `docker-ops-manager/docs/chunk_8_edit.md`                      | NEW — this doc                                                                                  |
| `docker-ops-manager/docs/TECHNICAL_DEBT.md`                    | NEW — consolidated tech-debt file (~10 sections, ~12 captured-during-execution entries)         |
| `.cursor/plans/finalize_docker-ops_mvp_928ad32d.plan.md`       | Plan-first: chunk 8 row → in progress; YAML todo `chunk8TechDebt` → in_progress                 |

### Before moving to chunk 7, please:

1. Read TECHNICAL_DEBT.md — focus on Section 2 (Captured during execution) and Section 10 (Phase-2 architecture options). Those are where chunk 8 adds the most signal.
2. Run user-run test 1 (smoke regression).
3. Commit if satisfied. Suggested commit message:

   ```
   docs: add TECHNICAL_DEBT.md consolidating MVP deferrals

   Single source of truth for everything chunks 0-5 intentionally did not
   do. Captures ~12 mid-flight discoveries from chunks 2-5 plus the
   original out-of-scope items (portability, refactoring, security
   hardening, tests rewrite, docs reconcile, examples, roadmap phases
   1-7, three phase-2 architecture options).

   Each entry follows a uniform What/Where/Why-deferred/Recommended-
   next-step/Audit-trail format so any future contributor can start
   work without having to grep across plan + chunk_*_edit.md files.

   Anchors chunk 7 (CI) and chunk 9 (Doxygen) by giving them a stable
   reference for what's deferred and what's not.

   No code touched. Smoke regression 11/0/11.
   ```

4. Reply **`next`** to start chunk 7 (CI), **`iterate <feedback>`** to adjust this chunk in place, or **`pause`** to stop.

### Caveats / known issues

- TECHNICAL_DEBT.md is a snapshot of state at chunk 8 entry. Items fixed in chunks 7 + 9 should get their entries struck through or moved to a "Resolved" section in those chunks' handoffs — not re-edited inline here, to preserve the audit trail.
- The "Recommended next step" field for each entry is a one-liner — not a design spec. If any item turns into actual work later, it gets its own chunk with its own `chunk_<N>_edit.md`.
- Phase-2 architecture options remain **undecided** — chunk 8 documents three options with pros/cons but does not advocate for one. Picking one is a separate strategic decision outside the MVP's 12h budget.
