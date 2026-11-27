# Baselines

Recorded facts that `scripts/check.sh` compares the repo against. They exist so that quality can only move one way.

| File | What it records | Free to change when | Otherwise |
|---|---|---|---|
| `xfail.txt` | Every known rule violation and known-failing contract test | Removing a line (you fixed it) | Adding a line is a protected change |
| `shellcheck-warnings.count` | Shellcheck warnings in the tool's own scripts | Lowering it | Raising it is a protected change |
| `test-count` | Smoke tests + contract tests + scenario tests | Raising it | Lowering it is a protected change |
| `shellcheck.version` | The shellcheck version the warning count was taken with | Never | Protected; also update the checksums in `.github/scripts/install-shellcheck.sh` and re-record the count |
| `shellcheckrc.sha256` | Checksum of `.shellcheckrc` (rule I8) | Never | Protected; changes together with `.shellcheckrc` |
| `policy-base` | The commit after which every commit must follow the commit policy | Never | Protected |

A protected change needs a `Protected-Change: <reason>` trailer on the commit. CI lists every such commit for the repository owner to review.

## How the numbers are produced

```bash
# shellcheck-warnings.count (one file at a time, findings added up)
for f in docker-ops.sh lib/*.sh operations/*.sh tests/*.sh; do
    shellcheck --severity=warning -f gcc "$f"
done | grep -c .

# test-count
grep -cE '^[[:space:]]*run_test_(exit|grep) ' tests/smoke.sh   # smoke
tests/contract/run.sh --list | grep -c .                         # contract
# plus tests/scenarios.sh --list once it exists

# xfail.txt rule entries
scripts/invariants.sh | cut -f1,2
```

Recorded on 2026-11-27 at commit `974d8e6`: 12 shellcheck warnings (0 errors), 21 tests (11 smoke, 10 contract), 27 rule violations and 5 known-failing contract tests.
