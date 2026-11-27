# Docker Ops Manager — Tests

## TL;DR

```bash
cd docker-ops-manager
bash tests/smoke.sh
```

`smoke.sh` is the **only authoritative test gate** for daily-driver health. 11 tests covering CLI parsing, dispatch, multi-target fan-out, exit-code propagation, and arg validation. Runs in ~30s, no Docker daemon required for 10 of 11 tests.

If you want to make sure the daemon is up first (recommended for the `install_fake_returns_nonzero` test):

```bash
bash tests/ensure-docker.sh && bash tests/smoke.sh
```

## What's in here

| File | Purpose |
|---|---|
| `smoke.sh` | The gate. Run this. |
| `ensure-docker.sh` | Wakes Docker Desktop / starts the daemon, polls until ready. Sourceable from smoke.sh and CI. |
| `test_*.sh` (top-level, except smoke) | Ad-hoc developer probes for specific features (animation, getopts, signal handling, etc.). Not a suite. Not gated. Useful when actively debugging the area they cover, ignorable otherwise. |
| `temp/` | Scratch directory used by ad-hoc probes. Safe to delete. |

## What used to be here

`tests/{unit,integration,functional,performance,security}/` plus `test_runner.sh` were the original "comprehensive test suite". They were removed 2026-05-20 because:

- All 6 tests failed (`0/6` pass rate) for at least 6 months.
- They reference functions that no longer exist (`parse_yaml_file`), break on `set -u`, and use a pre-2026 install workflow (`install <yaml>` rather than `generate <yaml>` then `install <name>`).
- Anyone running them assumed the tool was broken; in fact the tests were the broken thing.

A real coverage suite is tracked in [`docs/TECHNICAL_DEBT.md`](../docs/TECHNICAL_DEBT.md) §5.1. The bashcov-based upgrade is in §5.2.

## Coverage right now

See [`docs/coverage-20-05-26.md`](../docs/coverage-20-05-26.md). Headline: **17.6%** of 279 functions exercised by smoke (intentionally low — smoke avoids real-Docker paths). Six operation modules sit at 0% because they need a live daemon and a real example YAML.

To raise this without rewriting the legacy suite, the right next step is a `DOCKER_AVAILABLE=1`-gated extended smoke that generates one example, statuses + logs + cleans it up. Tracked in `TECHNICAL_DEBT.md` §5.

## Adding a new probe

Drop a `tests/test_<thing>.sh` next to the existing ad-hoc probes. Self-contained, no test framework, just bash. Make it executable and document its purpose at the top.

For a real test that should gate daily-driver health, extend `smoke.sh` directly — add a new test function and call it from `main()`. Keep the runtime budget under ~60s total.
