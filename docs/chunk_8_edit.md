# Chunk 8 — TECHNICAL_DEBT.md

**Started:**   2026-05-20 (entry)
**Completed:** 2026-05-20 (handoff)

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

### Step 1 — Generate `docs/TECHNICAL_DEBT.md` from outline

- Wrote 344 lines covering 11 top-level sections matching the Phase 1 outline.
- **Trim applied (per user direction)**: cosmetic items merged from three separate entries (`_compose_bin` memoization + trailing-newline YAMLs + help-text `--reinstall`) — kept `--reinstall` and `_compose_bin` as their own small entries (one-liner Next step each); merged only the truly-no-action-needed trailing-newline item into a "Cosmetic items (merged)" subsection. Net: 12 captured entries as planned, no compaction at the cost of actionability.
- **Phase-2 architecture options**: three options each with Pros/Cons bullet lists. **No recommendation** in the doc per user direction.
- Entry template tightened from "What / Where / Why deferred / Recommended next step / Audit trail" to "What / Where / Why deferred / Next step / Audit" for compactness — five fields, same shape.
- Resolved-in-flight items get a strikethrough heading and a "Resolved during execution (audit trail only)" subsection at the end of Section 1, so the cleanup-alias fix (chunk 5 iter 1) is recorded but not actionable. This keeps the audit trail intact without bloating the actionable inventory.

### Step 2 — Validate every relative link

Programmatic check: extracted all `](path)` link targets from the doc, verified each resolves to an existing file or directory.

- 36 unique link targets total (27 to repo files/dirs via `../`, 6 to sibling `chunk_*_edit.md`, 1 to the plan via `../../`, 1 to `.shellcheckrc`, 1 to `.` aka the `docs/` directory itself).
- **All 36 resolve.** Both `ARG_PARSING_ALGO.md` and `Getopts_Implementation.md` exist in `docs/` (referenced in Section 6.1 as files-that-contradict-each-other).
- `[`docs/`](.)` in Section 6.3 uses `.` to anchor at the doc's own directory — semantically correct and renders to the parent directory in markdown viewers.

### Step 3 — Verify no code regression

Doc-only chunk; verifications are reproducibility sanity checks:

- `bash -n` on all 18 tracked `.sh` files → all PASS.
- shellcheck visible (severity=warning) → **11 total, matches chunk-5 baseline exactly**.
- Smoke regression → **11 passed, 0 failed, total 11.**

No code touched, no regression possible — these confirm the working tree wasn't accidentally perturbed during the writing pass.

<!--
> **Commit suggestion**
>
> Single commit for this chunk; suggested message in Phase 4 below.
-->


---

## Phase 3: Testing

### Agent-run verification (non-destructive)

| # | Test                  | Command                                                                                  | Expected                                       | Result   | Time   |
|---|-----------------------|------------------------------------------------------------------------------------------|------------------------------------------------|----------|--------|
| 1 | bash -n unaffected    | `bash -n` per file (18 files)                                                            | exit 0 each (doc-only chunk)                    | PASS (18/18) | entry |
| 2 | shellcheck unchanged  | `shellcheck -x --severity=warning ...` across 18 files                                   | 11 visible (matches chunk-5 baseline)          | **PASS — 11 (unchanged)** | entry |
| 3 | Smoke regression      | `bash tests/smoke.sh`                                                                    | 11/0/11                                         | **PASS** | entry |
| 4 | Markdown link sanity  | extract `](path)` from TECHNICAL_DEBT.md; assert each target exists                      | 36 unique link targets, all resolve            | PASS (36/36) | entry |
| 5 | Doc structure check   | grep `^## ` and per-section `^#### ` counts                                              | 11 top-level sections; 12 captured-entries in Section 1 | PASS (matches Phase 1 outline) | entry |
| 6 | Doc length sanity     | `wc -l docs/TECHNICAL_DEBT.md`                                                           | 300-700 lines (target range)                   | PASS (344 lines) | entry |

### User-run tests (please execute and report back)

| # | Test                       | Command                                                                                                                                                              | Expected outcome                                                                                                                                  |
|---|----------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------|
| 1 | Read TECHNICAL_DEBT.md end-to-end | open `docker-ops-manager/docs/TECHNICAL_DEBT.md` and scan section headers + each "Next step" field                                                            | Every entry reads as actionable. Anything vague, wrong, or missing gets flagged via `iterate <feedback>`.                                          |
| 2 | Spot-check 2 entries       | pick any 2 "Captured during execution" entries (e.g. 1.2 readiness_timeout wiring, 1.7 SC2155 cosmetic) and follow the **Audit** link back to its source            | Links resolve; the originating context in `chunk_*_edit.md` matches what TECHNICAL_DEBT.md summarizes.                                            |
| 3 | Architecture options review | read Section 9 (Phase-2 architecture options); confirm pros/cons feel balanced and no recommendation is implicitly editorialized                                  | Three options read as genuine alternatives. No "obviously the right choice" framing in either direction.                                          |

---

## Phase 4: Handoff

**Completed:** 2026-05-20 (handoff)

### Files touched

| Path                                                           | Change                                                                                                                                |
|----------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------|
| `docker-ops-manager/docs/chunk_8_edit.md`                      | NEW — this doc                                                                                                                        |
| `docker-ops-manager/docs/TECHNICAL_DEBT.md`                    | NEW — 344-line consolidated tech-debt file (11 top-level sections; 12 captured-during-execution entries; 3 phase-2 architecture options) |
| `.cursor/plans/finalize_docker-ops_mvp_928ad32d.plan.md`       | Plan-first: chunk 8 row → 🔄 in progress; YAML todo `chunk8TechDebt` → in_progress                                                    |

### Before moving to chunk 7, please:

1. Read TECHNICAL_DEBT.md — focus on Section 1 (Captured during execution, especially 1.1-1.4 correctness items) and Section 9 (Phase-2 architecture options). Those are where chunk 8 adds the most signal.
2. Run user-run test 1 (read-through) and test 2 (spot-check 2 entries' audit-trail links). Test 3 is the architecture-balance check.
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

- **TECHNICAL_DEBT.md is a snapshot of state at chunk 8 entry.** Items fixed in chunks 7 + 9 should get their entries struck through or moved to a "Resolved during execution" subsection in those chunks' handoffs — never re-edited inline here, so the audit trail stays intact.
- **The "Next step" field for each entry is a one-liner.** Not a design spec. If any item turns into actual work later, it gets its own chunk with its own `chunk_<N>_edit.md`.
- **Phase-2 architecture options remain undecided.** Section 9 documents three options with Pros/Cons but does not advocate for one. Picking one is a separate strategic decision outside the MVP's 12h budget.
- **Section 6 (Docs reconcile) flags `ARG_PARSING_ALGO.md` vs `Getopts_Implementation.md` as contradicting each other** but does not pick a winner here. The reconciliation is its own potential chunk; chunk 8 only flags the gap.
- **Section 11 (Cross-references) will need an edit when chunks 7 + 9 land** — specifically the "Out-of-scope" Doxygen entry in Section 10 should move to "done" status, and the CI cross-reference should swap from "pending" to a stable file pointer. Not chunk 8's job to pre-edit.
- **One link uses `.` to anchor at the docs/ directory itself** (Section 6.3's `[`docs/`](.)`). Renders correctly in GitHub / VSCode / most markdown viewers. If your tool of choice doesn't follow it, the link can be made explicit as `[`docs/`](../docs/)` instead.
