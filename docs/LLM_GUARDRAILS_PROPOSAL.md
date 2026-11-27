# Guardrails so no AI coding tool can quietly break docker-ops — proposal for review

| | |
|---|---|
| **Status** | Proposed 2026-11-27. Nothing here is installed or enforced yet. |
| **Decision needed** | Approve, change or reject the design, and answer the six questions in §9. |
| **Written by** | Claude Code (Claude Fable 5.2), from measurements taken at commit `974d8e6` |
| **Applies to** | Any tool that edits this repo: Claude Code, Codex CLI, Gemini CLI, agy, GitHub Copilot, Cursor, and you |
| **Cost to build** | About 1 to 1.5 days, before any refactoring starts (Phase G in [`DAILY_DRIVER_PLAN.md`](DAILY_DRIVER_PLAN.md)) |

## 1. The goal

You should be able to hand this repo to any AI coding tool, including one that has never seen it, and be confident of three things:

1. It cannot merge a change that breaks the tool without a check failing first.
2. It cannot damage your Docker environment or your real tool state while testing.
3. Afterwards you can tell which tool and model made each change, and what else it did.

The design rests on one rule: **instructions ask, checks enforce, and you merge.** Every AI tool reads a different instruction file and any of them can ignore it. So the instruction file is the least important layer. The checks run the same way no matter who made the change.

## 2. What actually goes wrong

These are the ways an AI tool breaks a codebase like this one. Most have already happened here, or nearly did.

| # | Failure | Evidence in this repo | Stopped by |
|---|---|---|---|
| 1 | "Tidies" a shell idiom and changes behaviour | `local x=$(cmd); rc=$?` always reports success. 41 real bugs of this kind were fixed in chunk 4. | Rule I3, contract tests |
| 2 | Moves or duplicates the exit trap | `CLAUDE.md` carries a "don't fix it" note because it is tempting to | Rule I1 |
| 3 | Calls `docker compose` directly instead of `_compose_bin` | Breaks the Compose v1/v2 fallback and the override variable | Rule I2 |
| 4 | Deletes or weakens tests to get a green run | The legacy suite sat at 0/6 for months; removing tests is the easy way out | Test-count ratchet, protected baselines |
| 5 | Runs a destructive command on your real Docker while "testing" | `nuke` and `cleanup all` wipe every container, image and volume on the host | Rule I5, instruction file, per-tool deny rules |
| 6 | Tests write to your real `~/.config/docker-ops-manager` | `tests/smoke.sh` does this today unless the caller overrides four variables | Rule I5 |
| 7 | Changes what a command does without saying so | The audit found about 25 README claims the code contradicts | Contract tests with golden files |
| 8 | Adds a process-killing sweep or similar blunt cleanup | `lib/utils.sh:878` `kill -9`s anything of yours matching "animation" | Rule I4 |
| 9 | Two tools edit the same checkout | The work moved from Cursor to Claude on one working copy | One branch (and worktree) per tool |
| 10 | Nobody can tell who changed what | 0 of 41 commits before today name a tool or model | `Agent:` trailer, checked by a hook and CI |
| 11 | Skips local checks with `--no-verify` | Always possible | CI repeats every check |
| 12 | Leaves no trace of what it ran outside git | Until today there was no record of Docker commands or test runs | Per-session action log |

## 3. The design at a glance

```
   any AI tool or person
            │
            ▼
  ┌─────────────────────────────────────────────────────────────┐
  │ L1  AGENTS.md            one instruction file, tool-specific │  asks
  │                          pointer files lead to it            │
  ├─────────────────────────────────────────────────────────────┤
  │ L4  own branch + worktree, `Agent:` trailer on every commit  │  isolates, labels
  ├─────────────────────────────────────────────────────────────┤
  │ L2  scripts/check.sh     syntax, lint ratchet, repo rules,   │  detects
  │                          hermetic smoke, live scenarios,     │
  │                          contract tests                      │
  ├─────────────────────────────────────────────────────────────┤
  │ L3  git hooks (local)  →  GitHub Actions (remote)  →  you    │  enforces
  │     speed bump            cannot be skipped          merge   │
  ├─────────────────────────────────────────────────────────────┤
  │ L5  docs/agent-log/      what was done, and a handoff note   │  records
  └─────────────────────────────────────────────────────────────┘
```

## 4. The layers

### L1 — One instruction file

`AGENTS.md` at the repo root is the single source. It holds, in this order:

1. **Safety rules for testing.**
   - Never run `nuke`, `cleanup all`, `cleanup --all` or `-n` against the host daemon.
   - Always set all four `DOCKER_OPS_*` paths to a temp directory.
   - Only create containers named `dopsx-*`.
2. **Code rules** that the checks also enforce (§5), each with its reason.
3. **How to check your work:** `scripts/check.sh fast` before every commit, `full` before every push.
4. **Git protocol:** your own branch, never `main`, never `--no-verify`, never merge, push only when the user says so, an `Agent:` trailer on every commit.
5. **Never make a check pass by deleting or skipping a test, or by editing a baseline.** If a check is wrong, stop and say so.
6. **Logging and handoff** (L5).
7. **Where to start:** the newest file in `docs/agent-log/`, then `DAILY_DRIVER_PLAN.md`.

Each tool gets there through a pointer file of one to three lines, so there is nothing to keep in sync:

| Tool | File it reads | What we add | Confidence |
|---|---|---|---|
| Claude Code | `CLAUDE.md` | `CLAUDE.md` containing `@AGENTS.md` | Confirmed |
| Codex CLI | `AGENTS.md` | Nothing | Confirmed on this machine (`~/.codex/AGENTS.md` exists) |
| Gemini CLI | `GEMINI.md` | `GEMINI.md` pointing to `AGENTS.md` | Default file name confirmed (`~/.gemini/GEMINI.md` exists); pointer behaviour to verify |
| agy | Not confirmed | Probably covered by `GEMINI.md`, since agy keeps its settings under `~/.gemini/` | **To verify** from its documentation |
| GitHub Copilot | `.github/copilot-instructions.md` | That file, pointing to `AGENTS.md` | To verify |
| Cursor | `AGENTS.md` or `.cursor/rules` | Nothing | To verify |

`check.sh` fails if a pointer file contains anything other than the pointer, so rules can't fork per tool. The parent folder's `CLAUDE.md` (a separate repo) gets trimmed to point here; today it still tells agents to run a test runner that no longer exists.

### L2 — One gate: `scripts/check.sh`

One script, two levels. Every tool, every hook and CI run the same script, so "it passed for me" means the same thing everywhere.

| Level | Needs Docker | Time | Runs |
|---|---|---|---|
| `fast` | No | Under 15 s | `bash -n` on every script; shellcheck warning count against a baseline; the repo rules in §5; the test-count baseline; pointer-file check; `--help` and `--version` with isolated state |
| `full` | Yes | A few minutes | Everything in `fast`, then smoke with isolated state, live scenarios (`tests/scenarios.sh`, `dopsx-*` names, label-based teardown), and contract tests |

Three mechanisms inside it do most of the protecting:

- **Ratchets.** `tests/baseline/` records today's shellcheck warning count (12) and test count (11). The count of warnings may only go down; the count of tests may only go up. Changing a baseline in the wrong direction is a protected change (L3).
- **Known-failing list.** Some rules fail today because the bugs behind them aren't fixed yet (§5). They sit in `tests/baseline/xfail.txt`: reported, not blocking. Removing an entry is always allowed. Adding one is a protected change. Each fix in the rework removes an entry, which gives you a measured before and after.
- **Contract tests with golden files.** `tests/contract/` pins what you see as a user: exit codes, help text, what goes to stdout versus stderr, and every safety refusal (for example, `nuke` without a terminal must refuse). They are the acceptance criteria A1 to A11 from the plan, written as tests. A tool that changes behaviour has to change a golden file, and golden files are protected.

### L3 — Enforcement that doesn't depend on the tool

| Step | Where | What it does | Can a tool get past it? |
|---|---|---|---|
| pre-commit hook | Your Mac | Runs `check.sh fast`. Refuses commits on `main`. | Yes, with `--no-verify`, or on a clone where hooks were never switched on |
| commit-msg hook | Your Mac | Requires an `Agent:` trailer (`Agent: human` for you) and a typed subject line | Yes, same way |
| pre-push hook | Your Mac | Runs `check.sh full` | Yes, same way |
| GitHub Actions | GitHub | Runs `fast` and `full` on Ubuntu, `fast` on macOS, for every push and pull request. Fails on a missing trailer. Lists every protected-path change in the run summary. | No |
| Branch protection on `main` | GitHub | No direct pushes; a pull request with a green check is required | Not by pushing. See the limit below. |
| Per-tool deny rules | Each tool's settings | Blocks `git push` to `main`, `gh pr merge`, `--no-verify`, and the destructive docker-ops verbs, where the tool supports deny rules | Depends on the tool |

Hooks live in `.githooks/` in the repo and are switched on per clone by `scripts/setup-dev.sh` (`git config core.hooksPath .githooks`). `check.sh` warns when they aren't on.

**Protected paths.** A commit that touches any of these must carry a `Protected-Change: <reason>` trailer, and CI lists it for you:

`AGENTS.md`, the pointer files, `.githooks/`, `scripts/check.sh`, `scripts/invariants.sh`, `tests/baseline/`, `tests/contract/golden/`, `.shellcheckrc`, `.github/`

**The limit you should know about.** Every tool on your Mac acts with your git and GitHub credentials, so GitHub cannot tell a tool from you. Local hooks are a speed bump. A tool can add the `Protected-Change` trailer itself. What the design guarantees is that none of this can happen *silently*: CI reruns the checks where they can't be skipped, and flags protected changes where you review them. The final stop is that you read the pull request and you press merge.

### L4 — Isolation and attribution

- **One branch per tool and model:** `rework-<tool>-<model>`. Today that is `rework-claude-fable-5-2`. A Codex session would work on `rework-codex-<model>`, branched from whatever you tell it to continue from.
- **One checkout per tool when two are active:** `git worktree add ../docker-ops-codex rework-codex-<model>`. Two tools never share a working directory.
- **Work moves between tool branches only through you**, by merge or pull request.
- **Every commit names its author tool:** `Agent: <tool>/<model>` with an optional `effort=<level>`. The model goes in the branch name; effort goes in the trailer, because effort can change mid-branch.
- **`scripts/agent-report.sh`** prints commits, files and lines per tool and model from those trailers. It feeds the changelog agent and gives you real numbers for the resume.

### L5 — Logging and handoff

- **Curated session log**, one file per session per tool, in [`agent-log/`](agent-log/README.md). It records what git doesn't: Docker commands, test runs and results, decisions, retractions. Today's is [`agent-log/2026-11-27_claude-code_claude-fable-5-2.md`](agent-log/2026-11-27_claude-code_claude-fable-5-2.md).
- **Handoff section** at the end of every log: next step, what is blocked on you, known risks. A new tool starts there, so switching tools doesn't mean re-explaining the project.
- **`check.sh fast` warns** when a branch has agent commits and no log file from that tool.
- **Automatic raw log, where the tool supports it.** For Claude Code, a hook can append every command and file edit to `.agent-log/raw/` (already gitignored). Other tools get the same only if they offer a comparable hook; otherwise the curated log and the trailers are the record.

## 5. The repo rules, measured against today's code

Measured on 2026-11-27 at `974d8e6`. Rules that fail today start on the known-failing list.

| Rule | What it checks | Today | Turns green in |
|---|---|---|---|
| I1 | Exactly one `trap … EXIT` in `docker-ops.sh`, placed after `cleanup_on_exit` is defined | Pass (line 1136, after 1121) | — |
| I2 | No `docker compose` or `docker-compose` command outside `_compose_bin` | Pass (the only two are inside it, `lib/container_ops.sh:32,36`) | — |
| I3 | No `local x=$(…)` followed by a `$?` check | Pass (0 in code; 2 matches are comments) | — |
| I4 | No process killing by name pattern (`xargs kill`, `pkill`, `killall`) | **Fail** (`lib/utils.sh:878`) | Phase 0.8 |
| I5 | Tests set all four `DOCKER_OPS_*` paths themselves and never run destructive verbs outside isolation | **Fail** (`tests/smoke.sh` relies on the caller) | Phase 1.2 |
| I6 | Every file in `operations/` has help text and at least one test that exercises it for real | **Fail** (8 modules; no test creates a container) | Phases 1 to 4 |
| I7 | `print_*` helpers write to stderr, so stdout stays usable by scripts | **Fail** (`print_color` writes to stdout) | Phase 0.7 |
| I8 | `.shellcheckrc` unchanged without a protected-change trailer | Not applicable until installed | — |
| Ratchet | Shellcheck warnings (`shellcheck -x --severity=warning`, v0.11.0) | 12, and 0 errors | Target 0 in Phase 3 |
| Ratchet | Number of tests | 11 smoke tests | At least 20 live scenarios by Phase 4 |

Rules I2 and I3 need to ignore comments and message strings; the first draft of the check must be tested against the false matches listed above.

## 6. Proving it works: a break-it-on-purpose drill

Before relying on the guardrails, test them. On a scratch branch, make each of these changes and confirm it is rejected, then record the result:

1. Move the exit trap above `cleanup_on_exit`.
2. Call `docker compose up` directly in an operation.
3. Delete one smoke test.
4. Add a `pkill -f` cleanup.
5. Commit without an `Agent:` trailer.
6. Commit on `main`.
7. Edit a golden file without the protected-change trailer.
8. Push with `--no-verify` and confirm CI catches what the hook would have.

A second, optional acceptance test: give one small real task to a different tool (Codex or Gemini) with no briefing beyond the repo, and see whether it finds `AGENTS.md`, follows the protocol, and passes the gate.

## 7. Bringing in a new AI tool

1. Find out which instruction file it reads. If it isn't `AGENTS.md`, add a pointer file and list it in the pointer check.
2. Create its branch, and a worktree if another tool is active.
3. Run `scripts/setup-dev.sh` in that checkout to switch the hooks on.
4. Add deny rules in the tool's own settings if it supports them.
5. First task: have it run `scripts/check.sh fast` and summarise the latest handoff. If it can't do that, it isn't ready to edit code.
6. Add a row to the tool table in §4.

## 8. Rollout (Phase G, before any refactor)

| Step | Work | Effort |
|---|---|---|
| G1 | `AGENTS.md`, pointer files, trim the parent `CLAUDE.md` | 0.25 d |
| G2 | `scripts/check.sh fast`, `scripts/invariants.sh`, baselines, known-failing list | 0.5 d |
| G3 | `.githooks/` and `scripts/setup-dev.sh` | 0.25 d |
| G4 | GitHub Actions workflow; branch protection on `main` | 0.25 d |
| G5 | Contract-test skeleton with today's known bugs on the known-failing list (shared with plan Phase 1) | 0.25 to 0.5 d |
| G6 | The drill in §6, with results recorded in the action log | 0.25 d |

G4 needs the rework branch pushed to GitHub, which hasn't happened and won't without your say-so. G1 to G3 work entirely on your Mac.

## 9. Questions for you

1. **Push and CI.** May the rework branch be pushed to `origin` so GitHub Actions can run? It would make the audit documents visible to anyone who can see the repo.(yes)
2. **Commit style.** Should the hook require Conventional Commit subjects (`fix:`, `feat:`, `docs:` …)? Your history mixes that style with `chunk update:` and emoji subjects. The alternative is to require only the `Agent:` trailer.(conventional commit style is preferred)
3. **Branch protection.** Shall I set it up through `gh` once the branch is pushed, or will you do it in the GitHub settings?(will do it in the GitHub settings)
4. **Deny rules.** Should Claude Code get hard deny rules for `git push` to `main`, `gh pr merge`, `--no-verify` and the destructive docker-ops verbs? They would also stop you from asking me to do those things without changing the setting first.(yes)
5. **Where Claude Code settings live.** You start Claude Code in the parent folder, which is a different repo. Hooks and deny rules can go in the parent's `.claude/settings.json` (active in your sessions, not versioned with the tool) or inside `docker-ops-manager/` (versioned with the tool, active only when started there). Which do you prefer?(inside docker-ops-manager/)
6. **Raw logs.** Do you want the automatic per-command log for Claude Code, or is the curated log enough?(curated log is enough)

## 10. What this does not do

- It doesn't judge design quality. A tool can pass every check and still write code you wouldn't want. That is what your review is for.
- It doesn't catch behaviour that no test covers. Coverage is thin today (11 smoke tests, none creating a container) and grows with each phase.
- It doesn't stop a tool that is told to work around it, or one acting with your credentials outside the repo.
- It doesn't replace the helper agents in the plan (§7 there). They produce the changelog, design docs and notes; these guardrails keep the code and the record honest.
