# Docker Ops Manager — Tests

## TL;DR

```bash
cd docker-ops-manager
scripts/check.sh fast    # about 10 s, no Docker needed; before every commit
scripts/check.sh full    # adds the checks that need a Docker daemon; before every push
```

`scripts/check.sh` is the gate. The git hooks and CI run the same script. It runs the tests below and also checks syntax, lint, the repo rules and the baselines in `tests/baseline/`. Run `scripts/setup-dev.sh` once per clone to switch the hooks on.

## What's in here

| Path | Purpose | Needs Docker |
|---|---|---|
| `contract/run.sh` | Contract tests. They pin what a user can observe: exit codes, help text, and the safety promises ("never removes something you didn't name"). The tool runs against a recording stand-in for `docker` (`contract/stub/docker`), so even `nuke` can be tested without touching a daemon. | No |
| `contract/golden/` | Expected output for the contract tests. Protected: changing it needs a `Protected-Change:` trailer. | — |
| `smoke.sh` | 11 tests of CLI parsing, dispatch, multi-target fan-out, exit codes and argument validation against the real daemon. It never creates a container. `check.sh full` runs it with isolated state. | Yes |
| `baseline/` | Recorded numbers and the known-failing list (`xfail.txt`). See `baseline/README.md`. | — |
| `ensure-docker.sh` | Wakes Docker Desktop or starts the daemon and polls until ready. | — |
| `test_*.sh`, `test-*.sh` (top level) | Ad-hoc developer probes from earlier work. Not a suite and not gated. **Do not run them as they are:** none isolates its state, and `test-trace-file.sh` runs `cleanup --all` against the real daemon. They are on the known-failing list (rule I5) until plan Phase 1.2 fixes or archives them. | Yes |
| `temp/` | Scratch directory used by the probes. Ignored by git. Safe to delete. | — |

Running smoke on its own writes to your real `~/.config/docker-ops-manager` unless you set all four `DOCKER_OPS_*` paths first. Prefer `scripts/check.sh full`, which does that for you.

A live scenario suite (`tests/scenarios.sh`: real containers named `dopsx-*`, isolated state, teardown by label) is plan Phase 1. `check.sh full` picks it up automatically once it exists.

## What used to be here

`tests/{unit,integration,functional,performance,security}/` plus `test_runner.sh` were the original "comprehensive test suite". They were removed 2026-05-20 because:

- All 6 tests failed (`0/6` pass rate) for at least 6 months.
- They reference functions that no longer exist (`parse_yaml_file`), break on `set -u`, and use a pre-2026 install workflow (`install <yaml>` rather than `generate <yaml>` then `install <name>`).
- Anyone running them assumed the tool was broken; in fact the tests were the broken thing.

A real coverage suite is tracked in [`docs/TECHNICAL_DEBT.md`](../docs/TECHNICAL_DEBT.md) §5.1. The bashcov-based upgrade is in §5.2.

## Coverage right now

See [`docs/coverage-20-05-26.md`](../docs/coverage-20-05-26.md). Headline: **17.6%** of 279 functions exercised by smoke (intentionally low — smoke avoids real-Docker paths). Six operation modules sit at 0% because they need a live daemon and a real example YAML.

To raise this without rewriting the legacy suite, the right next step is a `DOCKER_AVAILABLE=1`-gated extended smoke that generates one example, statuses + logs + cleans it up. Tracked in `TECHNICAL_DEBT.md` §5.

## Adding a test

- **Something a user can observe without a real daemon** (an exit code, a message, which docker commands get issued): add a `ct_*` function to `contract/run.sh` and register it in `TESTS` with a new id.
- **Something that needs real containers:** it belongs in `tests/scenarios.sh` (plan Phase 1), with a `# covers: <verb>` line.
- Then raise `tests/baseline/test-count`. Raising it needs no special trailer; lowering it does.

Do not add new top-level `test_*.sh` probes. A test that is not run by `scripts/check.sh` protects nothing.
