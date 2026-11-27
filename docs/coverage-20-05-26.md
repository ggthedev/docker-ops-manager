# Code Coverage Report — 20-05-26

**Generated:** 2026-05-20
**Source task:** `Tasks.md` § Recurring item 2
**Method:** `bash -x` with `PS4='+:${FUNCNAME[0]}: '`, parsed for unique function names across all 10 smoke commands. No bashcov/kcov installed; pure-bash approach. See [Methodology](#methodology) below.

## Summary

| Metric | Value |
|---|---|
| Total function definitions | **279** (across `docker-ops.sh` + `lib/` + `operations/`) |
| Functions exercised by smoke | **49** |
| Coverage | **17.6%** |
| Functions never hit | **230** |

The headline number is low **by design**. Smoke is the daily-driver entry-point gate (CLI parsing, dispatch, multi-target fan-out, exit-code propagation) and intentionally avoids spinning up real containers, which is where the bulk of `operations/*` and `lib/container_ops.sh` live. The number to watch is whether coverage *drops* week-over-week, not whether it climbs to 80%.

## Per-module breakdown

| Module | Hit / Total | % | Read |
|---|---:|---:|---|
| `docker-ops.sh` | 10 / 23 | 43% | Dispatcher + most route handlers reached |
| `lib/args_parser.sh` | 3 / 6 | 50% | Parser entry + validators covered |
| `lib/config.sh` | 3 / 7 | 43% | Init + load covered; `validate_config`, `set_config_value` not |
| `lib/container_ops.sh` | 1 / 22 | 5% | Only `container_exists` reached — rest is real-Docker territory |
| `lib/logging.sh` | 11 / 19 | 58% | Most log_* + initializer covered |
| `lib/state.sh` | 2 / 23 | 9% | Init + `get_container_operation_record` only |
| `lib/tracing.sh` | 3 / 14 | 21% | Enable + writer touched |
| `lib/utils.sh` | 12 / 81 | 15% | Lots of dead-feeling helpers (`print_white`, `generate_random_string`, …) |
| `lib/yaml_parser.sh` | 0 / 18 | **0%** | Compose-parsing path never triggered by smoke |
| `operations/cleanup.sh` | 0 / 12 | **0%** | No `cleanup` invocation in smoke |
| `operations/generate.sh` | 0 / 6 | **0%** | No `generate` invocation in smoke |
| `operations/install.sh` | 1 / 8 | 13% | `install_fake_returns_nonzero` reaches dispatcher only |
| `operations/list.sh` | 1 / 6 | 17% | `list_containers` covered |
| `operations/logs.sh` | 2 / 9 | 22% | Multi-target stub covered |
| `operations/start.sh` | 0 / 8 | **0%** | — |
| `operations/status.sh` | 1 / 8 | 13% | Multi-target stub covered |
| `operations/stop.sh` | 0 / 10 | **0%** | — |

### Where the zero columns hurt

Six modules at 0% coverage: `yaml_parser`, `cleanup`, `generate`, `start`, `stop`, and (effectively) install internals. These are the operation modules that need a live Docker daemon and a real example YAML to exercise. Any future regression here will not be caught by smoke — only by the user's manual daily runs.

This is the single biggest argument for a Docker-using integration test (probably an extended smoke variant gated by `DOCKER_AVAILABLE=1`) — captured in `TECHNICAL_DEBT.md` §5.2.

## Coverage trajectory (history starts here)

| Date | Smoke functions hit | Total | % | Notes |
|---|---:|---:|---:|---|
| 2026-05-20 | 49 | 279 | 17.6% | Baseline — first measurement |

(Future runs of this report should append a row here so we can spot regressions.)

## Methodology

```bash
# Trace each smoke command into its own log, tagging every command line
# with the enclosing function name via PS4.
for op in '-h' '-v' 'help' 'env' 'list containers' \
          'status xxxxnope-a xxxxnope-b' 'logs xxxxnope-a xxxxnope-b' \
          '--log-level FOO env' '--timeout abc env' \
          'install completely-new-name-that-cannot-possibly-exist'; do
    PS4='+:${FUNCNAME[0]:-MAIN}: ' \
      bash -x docker-ops.sh $op >/dev/null 2>/tmp/cov_<label>.log
done

# Extract unique function names from PS4 prefix
cat /tmp/cov_*.log \
  | grep -oE '^\+:[a-zA-Z_][a-zA-Z0-9_]*:' \
  | sed 's/^+://; s/:$//' \
  | sort -u > /tmp/cov_hit.txt
```

### Why not the built-in `--trace`

`docker-ops.sh --trace` only instruments functions that explicitly call `trace_enter` / `trace_exit` (from `lib/tracing.sh`). Today exactly **one** function in the codebase is wrapped (`init_state_file`). Reaching meaningful coverage would require manually adding ~280 wrap calls. The PS4 approach is non-invasive and catches all function entries with zero source changes.

### Limitations

- **Per-function granularity, not per-line.** A function with 80 LOC and 5 branches still counts as one hit if any line ran.
- **PS4 picks up dispatcher entries even when the inner work was skipped** (e.g., `install_container` is "hit" for `install_fake` even though it returned early at the no-container-found guard). Read this report as a *reachability* measure, not a *correctness* measure.
- **No subshell capture.** Functions invoked in `$(...)` subshells may not appear unless they perform xtrace output before the subshell collapses; verified empirically that most do.
- **macOS bash 3.2 caveat does not apply here**; we ran under the bash 4+ already required by the tool.

## Upgrade path

When time allows, swap this method for **`bashcov`** (`gem install bashcov`) — produces per-line HTML reports compatible with SimpleCov, captures branch coverage, and integrates cleanly into the chunk-7 CI workflow. Tracked in `TECHNICAL_DEBT.md` §5.

## Reproduce

```bash
cd docker-ops-manager
export PATH="/Users/experimentalist/binaries:$PATH"   # for yq
# Re-run the methodology block above, or extract to a helper script
```

The full uncovered-function list is regenerable on demand via:

```bash
grep -hE "^[a-zA-Z_][a-zA-Z0-9_]*\(\)" docker-ops.sh lib/*.sh operations/*.sh \
  | sed -E 's/\(\)\s*\{?.*$//' | sort -u > /tmp/all.txt
comm -23 /tmp/all.txt /tmp/cov_hit.txt
```
