# AGENTS.md

Instructions for any AI coding tool, and any person, working in this repository. This is the only place these rules live. `CLAUDE.md`, `GEMINI.md` and `.github/copilot-instructions.md` point here and must contain nothing else.

`docker-ops-manager` is a Bash CLI (`docker-ops.sh`) that wraps Docker and Docker Compose. It is being reworked into version 2.0 so its owner can use it as a daily tool.

## Start here

1. Read the **Handoff** section at the end of the newest file in `docs/agent-log/`. It says what was done last, what is blocked, and what comes next.
2. Read `docs/DAILY_DRIVER_PLAN.md`: §3.1 for the confirmed decisions, §4 for the phases.
3. Run `scripts/setup-dev.sh` once in your checkout. It switches the git hooks on.
4. Run `scripts/check.sh fast`. If it does not pass before you change anything, stop and report that.

## Safety rules for testing

The tool has known bugs that destroy things the user did not name. Until plan Phase 0 is done these rules are absolute:

- **Never run `nuke`, `cleanup all`, `cleanup --all`, or the `-n` flag against a real Docker daemon.** They remove every container, image, volume and network on the host.
- **Never run `cleanup <name>` against a real daemon.** Today it removes the last container the tool touched, not the one you named.
- **Never let a test touch the user's real state.** Set all four of `DOCKER_OPS_CONFIG_DIR`, `DOCKER_OPS_LOG_DIR`, `DOCKER_OPS_STATE_FILE` and `DOCKER_OPS_CONFIG_FILE` to a temp directory. Setting only the first does not move the others.
- **Only create containers named `dopsx-*`** on a real daemon, and remove them when you finish.
- To test a dangerous command, use the contract tests. `tests/contract/run.sh` runs the tool against a recording stand-in for `docker`, so nothing can reach a daemon.

## Checking your work

```bash
scripts/check.sh fast    # no Docker needed; before every commit
scripts/check.sh full    # adds the checks that need a daemon; before every push
```

Git hooks and CI run the same script. A check that fails for you fails for everyone.

- **Never make a check pass by deleting, skipping or weakening a test, by editing a baseline, or by adding a line to `tests/baseline/xfail.txt`.** If you believe a check is wrong, stop and say so.
- `tests/baseline/xfail.txt` lists what is known to be broken today. When you fix one of those, the check tells you to remove its line. Do that in the same commit.
- New behaviour needs a new test. The test count may only go up.

## Git protocol

- Work on your own branch, named `rework-<tool>-<model>` (for example `rework-claude-fable-5-2`). If another tool is active in this checkout, use a separate worktree: `git worktree add ../docker-ops-<tool> <branch>`.
- **Never commit on `main`. Never merge. Never push unless the user tells you to. Never use `--no-verify`.**
- Commit only when the user asks for a commit, or has asked for work that plainly includes committing it.
- Subject lines follow Conventional Commits: `<type>(<scope>)?: <summary>`, with a type from `feat, fix, docs, test, refactor, chore, ci, build, perf, style, revert`.
- Every commit ends with a trailer naming who made it. Use the model that is actually running, and check it before each commit because it can change mid-session:

  ```
  Agent: <tool>/<model> effort=<level>
  ```

  `effort=` is optional; include it only if you can read it from the session. People use `Agent: human`.
- A commit that touches a protected path (listed below) also needs `Protected-Change: <reason>`.

## Code rules

`scripts/invariants.sh` checks these. Each exists because the mistake has been made here before.

| Rule | Do | Why |
|---|---|---|
| I1 | Keep exactly one `trap … EXIT` in `docker-ops.sh`, after `cleanup_on_exit` is defined | A trap registered earlier runs before its function exists; a second one silently replaces the first. The inline NOTE in the file explains it. Do not "fix" it. |
| I2 | Call Compose only through `_compose_bin` | It handles the v2 plugin, the v1 fallback and the `DOCKER_OPS_COMPOSE_BIN` override |
| I3 | Write `local x; x=$(cmd); rc=$?`, never `local x=$(cmd)` followed by `$?` | `local` always succeeds, so `$?` is always 0. 41 real bugs came from this. |
| I4 | Kill only a PID this script started | Killing by name pattern takes down unrelated processes |
| I5 | Tests set the four state paths themselves and never run destructive verbs on a real daemon | See the safety rules above |
| I6 | Every `operations/<verb>.sh` has help text and a scenario test marked `# covers: <verb>` | Verbs will keep being added; each must arrive documented and tested |
| I7 | `print_*` helpers write to stderr | stdout is for data that scripts and pipes consume |
| I8 | Leave `.shellcheckrc` alone | Each disabled warning class is documented there; silencing more would hide real bugs |

Read `.shellcheckrc` before "fixing" a shellcheck warning. Roughly 435 remaining SC2155 sites are the harmless value-only form and are silenced on purpose.

## How the code is laid out

- `docker-ops.sh` is the only entry point. It sources `lib/` in a fixed order, parses arguments, then routes.
- `lib/` holds shared infrastructure: config, logging, JSON state, YAML parsing, container primitives, tracing, argument parsing, utilities.
- `operations/` has one file per verb, loaded on demand with `source`. That is why `.shellcheckrc` disables SC1090. Route new multi-target verbs through `handle_container_operation` instead of writing another loop.
- State lives under `~/.config/docker-ops-manager/` unless the four `DOCKER_OPS_*` paths say otherwise.
- The tool needs bash 4 or newer (macOS ships 3.2), `jq`, GNU `timeout`, and mikefarah `yq` v4 for anything that reads YAML.
- Tracing (`--trace`) writes one consolidated trace file by design. Read `docs/Single_Trace_File_Approach.md` before changing it.

What the tool does today, including where it misbehaves, is described in `docs/Notes.md` ("How docker-ops.sh Works Today") and `docs/brittle-areas-27-11-26.md`. Do not trust the README yet; `docs/docs-reconciliation-27-11-26.md` lists where it is wrong.

## Logging and handoff

- Keep a session log in `docs/agent-log/<YYYY-MM-DD>_<tool>_<model>.md`. The format is in `docs/agent-log/README.md`.
- Record what git does not show: commands run against Docker, tests run and their results, decisions, and anything you got wrong and took back.
- End every session by updating the log's **Handoff** section.
- Explanations and analyses the user asks for also go into `docs/Notes.md`, as a new dated section in that file's existing pattern.

## Protected paths

These are the guardrails. Changing them needs a `Protected-Change:` trailer, and CI lists every such commit for the owner to review:

`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.github/`, `.githooks/`, `.shellcheckrc`, `.claude/settings.json`, `scripts/check.sh`, `scripts/invariants.sh`, `scripts/git-policy.sh`, `scripts/setup-dev.sh`, `tests/baseline/`, `tests/contract/golden/`, `tests/contract/stub/`

Three baseline changes never need the trailer, because they only record progress: removing lines from `xfail.txt`, lowering `shellcheck-warnings.count`, and raising `test-count`.
