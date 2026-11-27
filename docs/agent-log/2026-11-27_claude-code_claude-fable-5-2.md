# Action log — 2026-11-27 — Claude Code

| | |
|---|---|
| **Tool** | Claude Code (CLI) |
| **Models** | Claude Opus 5.5 (`claude-opus-5-5`) for rows 1–24; Claude Fable 5.2 (`claude-fable-5-2`) from row 25. The switch was requested by the user for the rework. |
| **Effort** | High was requested for Fable 5.2. The effort setting isn't visible from inside the session, so it is recorded as requested, not verified. |
| **Branch at start** | `claude` at `8932515`, with uncommitted work from May and November |
| **Branch at end** | `rework-claude-fable-5-2` at `974d8e6` |
| **Host** | macOS 13.7.8, Docker Desktop 28.4.0, Compose 2.39.4, yq 4.53.2, jq 1.8.2, bash 5.3.9 (`/bin/bash` is 3.2.57) |

This session started as a review and ended as the kickoff of the rework. No code in `docker-ops.sh`, `lib/` or `operations/` was changed.

## Actions

Times are IST. A blank time means it wasn't recorded.

### Part 1: analysis and live audit (Opus 5.5)

| # | Time | Action | Command / files | Result |
|---|---|---|---|---|
| 1 | | Read the whole workspace | `docker-ops.sh`, all of `lib/`, `operations/`, `tests/`, `docs/`, README, LICENSE, the `.cursor` plan | Baseline understanding of the code. No changes. |
| 2 | | Started Docker Desktop | Docker Desktop was not running | Daemon came up. It was left running at the end of the session. |
| 3 | | Built an isolated test harness in the session scratchpad | A wrapper that points all four `DOCKER_OPS_*` paths at a scratch directory; scenario scripts; two Compose fixtures | The user's real `~/.config/docker-ops-manager` was never written to. Nothing was added to the repo. |
| 4 | | Ran live scenarios against the real daemon | Throwaway containers named `dopsx-*` only. Never ran `nuke`, `cleanup all` or `cleanup --all` on the host. | 25 defects found and measured: 6 critical, 6 high, 8 medium, 5 low. |
| 5 | | Retracted a wrong claim | A `grep dopsx-[ab]` result suggested three containers had been deleted | `docker events` showed no destroy events. The claim was withdrawn before it reached any document. |
| 6 | | Hit a Compose error in a fixture | "volumes must be a mapping" | Traced to `operations/generate.sh:298`, which always appends `volumes: null`. Recorded as a finding; the fixture got `volumes: {}` so testing could continue. |
| 7 | | Cleaned up Docker | Removed every `dopsx-*` container, the networks created that day, the test images, and two temp Compose files the tool had leaked into `/tmp` | Docker was left as found. Two networks from May (`project-db-20-05-26_default`, `project-web-20-05-26_default`) predate the session and were left alone. |
| 8 | 04:51 | Wrote the audit report | `docs/brittle-areas-27-11-26.md` | 25 issues with evidence and fixes. |
| 9 | 04:51 | Wrote the docs reconciliation | `docs/docs-reconciliation-27-11-26.md` | Every doc and README claim checked against code and observed behaviour. Used subagents for the reading; their key claims were spot-checked. |
| 10 | 04:52 | Wrote the plan | `docs/DAILY_DRIVER_PLAN.md` | Phases 0–6, acceptance criteria A1–A11, reuse analysis, organisational fit, four helper agents. |
| 11 | 04:53–05:29 | Appended two sections to the notes | `docs/Notes.md` | Audit summary with resume-ready highlights; "How docker-ops.sh Works Today" walkthrough. |
| 12 | | Saved two memories | Daily-driver goal; "explanations go into Notes.md, resume-ready" | Stored in the Claude Code project memory, outside the repo. |

### Part 2: git review and intent capture (Opus 5.5, read-only)

| # | Time | Action | Command / files | Result |
|---|---|---|---|---|
| 13 | | Listed branches by last commit | `git for-each-ref --sort=-committerdate` | `claude` (2026-05-20) is newest, then `cursor`, `develop`, `argument-parsing`, `main`. |
| 14 | | Found the latest code commit per branch | `git log -1 -- '*.sh' lib operations` per branch | `2855f71` (2026-05-20 03:17) on `claude` is the newest commit that touches code. |
| 15 | | Checked ancestry | `git merge-base --is-ancestor <branch> claude` | Every branch is an ancestor of `claude`: `cursor` 5 commits behind, `develop` 21, `argument-parsing` 26, `main` 34. Nothing has diverged. |
| 16 | | Checked the remote | `git ls-remote --heads origin` | origin has only `main` (`05ed1d4`) and `develop` (`199c788`). `claude` and `cursor` were never pushed. |
| 17 | | Reviewed the uncommitted work | `git status`, `git diff --stat`, the diffs of `tests/README.md` and `TECHNICAL_DEBT.md` | The legacy test-suite removal was deliberate (May, documented in `tests/README.md`). `tests/temp/` is scratch output. The repo had no `.gitignore`. |
| 18 | | Built the docs timeline | File birth and modify times; `git log --diff-filter=A`; a file-by-branch presence matrix | See "Docs timeline" below. Found a 2026-11-14 edit to `FUTURE_ROADMAP.md` that is formatting only; what made it is not recorded. |
| 19 | | Checked commit attribution | `git log --format=%(trailers)` | No commit names the tool or model that wrote it. Only the branch names `cursor` and `claude` hint at it. |
| 20 | | Checked names and installed tools | `command -v dops docker-ops`; `command -v cursor codex gemini agy` | `dops` and `docker-ops` are free. Cursor, Codex CLI, Gemini CLI and agy are installed. |
| 21 | | Asked the user 12 questions in three rounds | Workload, targeting, scope, platforms, generation, YAML format, daily ops, CLI compatibility, generator placement, command name, other LLM tools, enforcement | Answers are in "Decisions" below and in `DAILY_DRIVER_PLAN.md` §3.1. |
| 22 | | Planned this kickoff | Plan file in the Claude Code plans directory | First version rejected: the user asked whether Fable 5.2 at high effort is better and to rename the branch. Second version approved. |

### Part 3: consolidation and kickoff

| # | Time | Action | Command / files | Result |
|---|---|---|---|---|
| 23 | | Pre-commit checks | `bash -n` on 30 scripts; `tests/smoke.sh` with all four `DOCKER_OPS_*` paths in the scratchpad | 0 syntax failures. Smoke 11/11 in 5 s. The real state file's timestamp was unchanged (May 20). No containers created. |
| 24 | 08:26 | Consolidation commit on `claude` (Opus 5.5) | Added `.gitignore`; `git add -A`; `git commit` | **`974d8e6`** `chore: consolidate May audit + Nov review before rework`. 20 files, +2053 −3534. Trailer `Agent: claude-code/claude-opus-5-5`. |
| 25 | 08:26 | Model changed | — | The session reported Fable 5.2 right after the commit. Everything from here is Fable 5.2. The commit above keeps its Opus 5.5 trailer, which is what the session reported when it was made. |
| 26 | 08:26 | Created the rework branch | `git switch -c rework-claude-fable-5-2` | Branch created from `974d8e6`. Based on `claude`, not `main`, because `main` lacks 34 commits of work. All six branches verified as ancestors of the new HEAD. |
| 27 | 08:27 | Measured the proposed guardrail rules against today's code | `grep`/`awk` checks; `shellcheck -x --severity=warning` | Results are in `LLM_GUARDRAILS_PROPOSAL.md` §5. Shellcheck 0.11.0: 0 errors, 12 warnings. |
| 28 | 08:27 | Looked at agy | `agy --help`; listed `~/.gemini` | agy is a terminal agent with the usual flags. Its settings live under `~/.gemini/` next to a `GEMINI.md`. Which project file it reads is not confirmed. |
| 29 | | Wrote the log format and this log | `docs/agent-log/README.md`, this file | Uncommitted. |
| 30 | | Wrote the guardrails proposal | `docs/LLM_GUARDRAILS_PROPOSAL.md` | For review. Nothing in it is installed or enforced. Uncommitted. |
| 31 | | Recorded the intent decisions in the plan | `docs/DAILY_DRIVER_PLAN.md` (§0, §3.1, Phase G, Phase 2, Phase 4, Phase 4b, Phase 6, §8) | Uncommitted. |
| 32 | | Appended the kickoff section to the notes | `docs/Notes.md` | Uncommitted. |
| 33 | | Saved a memory | Branch and attribution convention; rework on Fable 5.2 | Stored in the Claude Code project memory, outside the repo. |

## Docs timeline

The git "first added" commit is the reliable creation date. Most older docs show a file birth time of 2026-05-19 22:06, which is when a checkout rewrote them.

| When | Branch | Work | Docs first added |
|---|---|---|---|
| 2025-07-18 | `main` | Baseline commit | Error_Handling_Improvements, Single_Trace_File_Approach, State_Cleanup_Fix, readiness_timeout, Notes |
| 2025-07-18/19 | `argument-parsing`, merged to `develop` (PR #1) | Waiting animation, argument-parser rework | Animation_Features, Signal_Based_Animation, ARG_PARSING_ALGO, Args_Parser_Refactor, Getopts_Implementation, Help_System_Refactor, No_Start_Flag |
| 2025-07-27/28 | `develop` (last two commits not pushed) | Generate from an image, de-duplication | CODE_DUPLICATION_ANALYSIS, FUTURE_ROADMAP, IMMEDIATE_ACTIONS_IMPLEMENTED |
| 2026-05-19 18:51 to 05-20 00:54 | `cursor` | MVP chunks 0–4 | chunk_template, chunk_0 to chunk_4 |
| 2026-05-20 03:04 to 19:30 | `claude` | Chunks 5 and 8, technical debt, then the uncommitted audit | chunk_5, chunk_8, TECHNICAL_DEBT; brittle-areas-20-05-26 and coverage-20-05-26 (committed today) |
| 2026-11-14 23:57 | `claude`, uncommitted | Markdown formatting of FUTURE_ROADMAP | — |
| 2026-11-27 | `claude`, then `rework-claude-fable-5-2` | This session | brittle-areas-27-11-26, docs-reconciliation-27-11-26, DAILY_DRIVER_PLAN, agent-log, LLM_GUARDRAILS_PROPOSAL |

## Decisions

| Decision | By | Why |
|---|---|---|
| Base the rework branch on `claude` | Agent, within the user's "from main or from this branch" | `claude` contains every other branch; `main` is 34 commits behind. |
| Commit the legacy test-suite removal as part of the snapshot | Agent | It was a deliberate May change with a written rationale, and it is recoverable from `8932515`. |
| Keep `tests/temp/` out of git | Agent | `tests/README.md` calls it scratch that is safe to delete. |
| Rework runs on Fable 5.2 at high effort; branch named `rework-claude-fable-5-2` | User | Asked whether Fable at high effort was better; the agent recommended it for a long multi-phase refactor. |
| Branch names carry tool and model; effort goes in commit trailers | Agent, proposed | Effort can change between sessions; a branch name can't. |
| Use intent (12 answers) | User | Recorded in `DAILY_DRIVER_PLAN.md` §3.1. |
| Nuke limited to tool-managed resources for now | Agent, derived | Follows from the user's "only its own containers for now". |
| Leave the parent repo untouched | Agent | The request was about the `claude` branch, which is this repo. The parent has its own uncommitted changes, including `.claude/settings.local.json`. |

## State at end of session

- **Branch:** `rework-claude-fable-5-2`, HEAD `974d8e6`. Not pushed.
- **Uncommitted, awaiting review:** `docs/agent-log/` (2 files), `docs/LLM_GUARDRAILS_PROPOSAL.md`, edits to `docs/DAILY_DRIVER_PLAN.md` and `docs/Notes.md`.
- **Docker:** Docker Desktop running; no containers; the two May networks remain.
- **User's real tool state** (`~/.config/docker-ops-manager`): not touched.
- **Parent repo:** not touched. It still has its own uncommitted changes.

## Handoff

- **Next step:** the user reviews `docs/LLM_GUARDRAILS_PROPOSAL.md` and answers its open questions (§9). On approval, build Phase G (guardrails) before any refactor, then Phase 0 (safety fixes).
- **Blocked on the user:**
  - approval of the guardrails proposal
  - whether to commit the kickoff docs
  - whether to push the rework branch (CI needs it)
- **Known risks:**
  - The parent `CLAUDE.md` still tells agents to run `./tests/test_runner.sh`, which no longer exists.
  - `tests/smoke.sh` is only hermetic when the caller sets the four `DOCKER_OPS_*` paths. Run on its own it writes to the real `~/.config`.
  - The six critical defects in `brittle-areas-27-11-26.md` are all still present. Do not run `cleanup <name>`, `cleanup all`, `nuke`, or `-n` on a daemon that holds anything you care about.
