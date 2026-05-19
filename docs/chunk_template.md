# Chunk Template

> **How to use this file**
>
> 0. **Before copying, update the plan first.** Open `.cursor/plans/finalize_docker-ops_mvp_*.plan.md` and:
>    - Mark the previous chunk as `done` in the Progress table.
>    - Update the lint trajectory line.
>    - Add any new tactical decisions / deferrals captured late in the previous chunk.
>    - Bump the current chunk's row to `in progress`.
>    This keeps the plan as the always-current single source of truth and avoids retroactive cleanup.
> 1. Copy this file: `cp docker-ops-manager/docs/chunk_template.md docker-ops-manager/docs/chunk_<N>_edit.md`.
> 2. Replace every `<...>` placeholder.
> 3. Fill phases **in order** as work progresses — Phase 1 before any code edits, Phase 2 incrementally, Phase 3 after edits, Phase 4 at handoff.
> 4. Delete this blockquote (the "How to use this file" section) from your copy before sharing.
>
> The canonical example this template was extracted from is [`chunk_0_edit.md`](chunk_0_edit.md).
>
> Optional sections are explicitly marked. Required structure: Title, Started/Completed, Phase 1 (Problem + Planned actions), Phase 2 (≥1 Step), Phase 3 (both tables), Phase 4 (Files touched + Before moving + Caveats).

---

# Chunk \<N\> — \<Short Title\>

**Started:**   YYYY-MM-DD HH:MM
**Completed:** YYYY-MM-DD HH:MM   <!-- update once Phase 4 is written -->

---

## Phase 1: Problem & Planned Actions

### Problem

- What is broken, missing, or fragile in the current state.
- Be concrete: cite files / line numbers / observed symptoms where possible.
- One short paragraph or a bulleted list — whichever reads more clearly.

### Planned actions

- \<file:path\> — what changes and why.
- \<file:path\> — ...
- Continue for every file you intend to touch.

### Why this scope (optional)

- Why this slice is the right size for this chunk.
- What was intentionally left out and where it goes (next chunk, or `TECHNICAL_DEBT.md`).
- Useful for chunks where scope is non-obvious.

---

## Phase 2: Execution

> Add one `### Step N — <title> (HH:MM)` subsection per logical step.
> Use prose, bullets, or short pseudo-code/snippets so a reviewer who didn't
> watch the work happen can still understand what changed and why.

### Step 1 — \<short title\> (HH:MM)

- What was done in this step.
- Which files were touched.
- Short snippet or pseudo-code when the diff isn't self-explanatory:

  ```bash
  # Before
  local x=$(some_cmd)
  # After
  local x
  x=$(some_cmd)
  ```

- Reasoning when the choice is not obvious (alternatives considered, trade-offs).

### Step 2 — \<short title\> (HH:MM)

- ...

<!--
COMMIT SUGGESTION BLOCK — agent may insert at natural stopping points.

> **Commit suggestion**
>
> This is a clean stopping point. Suggested message:
>
> ```
> <type>(<scope>): <subject>
>
> <body explaining what changed and why, wrapped at ~72 chars>
> ```
>
> Agent does not commit; user decides.
-->

---

## Phase 3: Testing

### Agent-run verification (non-destructive)

Verifications the agent runs locally — syntax checks, lint, code review, doxygen build. **Must not** touch the user's Docker state, config dir, or any external service.

| # | Test                | Command                                                  | Expected              | Result    | Time  |
|---|---------------------|----------------------------------------------------------|-----------------------|-----------|-------|
| 1 | bash -n syntax      | `bash -n <file>`                                         | exit 0                | PASS/FAIL | HH:MM |
| 2 | shellcheck          | `shellcheck -x <files...>`                               | exit 0, no warnings   | PASS/FAIL | HH:MM |
| 3 | editor lint         | Cursor lint pipeline                                     | no warnings           | PASS/FAIL | HH:MM |
| 4 | \<chunk-specific\>  | ...                                                      | ...                   | ...       | ...   |

### User-run tests (please execute and report back)

Anything that requires the Docker daemon, modifies user state, or is interactive.

| # | Test               | Command                                                | Expected outcome                                              | Time when written |
|---|--------------------|--------------------------------------------------------|---------------------------------------------------------------|-------------------|
| 1 | smoke regression   | `bash docker-ops-manager/tests/smoke.sh`               | All N tests pass; exit 0; `Summary: N passed, 0 failed`       | HH:MM             |
| 2 | \<chunk-specific\> | `...`                                                  | Concrete expected outcome (exit code, output pattern, state). | HH:MM             |

---

## Phase 4: Handoff

**Completed:** YYYY-MM-DD HH:MM

### Files touched

| Path                                          | Change                                |
|-----------------------------------------------|---------------------------------------|
| `docker-ops-manager/docs/chunk_<N>_edit.md`   | NEW — this doc                        |
| `docker-ops-manager/path/to/file.sh`          | \<one-line change description\>       |
| ...                                           | ...                                   |

### Before moving to chunk \<N+1\>, please:

1. Review the diff for files touched (Phase 4 table above).
2. Run the user-run tests in Phase 3 and confirm expected outcomes.
3. Commit if satisfied. Suggested commit message:

   ```
   <type>(<scope>): <subject>

   <body explaining what changed and why, wrapped at ~72 chars>
   ```

4. Reply **`next`** to start chunk \<N+1\>, **`iterate <feedback>`** to adjust this chunk in place, or **`pause`** to stop.

### Caveats / known issues

- Anything the user should know: side effects, follow-ups deferred to later chunks, things that look odd but are intentional, OS / tool prerequisites, surprising behaviour we accepted.

---

<!--
ITERATION APPENDIX — uncomment and append if user asks for changes after handoff.
Add a new `## Iteration <K>` section *below* the existing Phase 4. Do not edit
the original Phases 1-4 in place; this preserves the audit trail.

## Iteration <K> — YYYY-MM-DD HH:MM

### Feedback received
- Verbatim or paraphrased.

### Changes made
- Files re-touched (path → what changed).
- Pseudo-code if helpful.

### Re-verification

| # | Test | Command | Expected | Result | Time |
|---|------|---------|----------|--------|------|
| 1 | ... | ... | ... | ... | ... |

### Re-handoff
- Updated commit-message suggestion if applicable.
- Reply **`next`** / **`iterate`** / **`pause`** as before.
-->
