# Brittle Areas Report — 20-05-26

**Generated:** 2026-05-20
**Source task:** `Tasks.md` § Recurring item 3
**Perspective:** what would frustrate or trip up a daily driver of `docker-ops.sh` *today*, ranked by user impact. Not a code review — a "what bites us" inventory.

Sources of signal: live smoke run (11/0/11), legacy `test_runner.sh` audit (0/6 — see §6), shellcheck `--severity=warning` output (11 visible bugs), `docs/TECHNICAL_DEBT.md`, `docs/coverage-20-05-26.md`, direct inspection of operation modules.

---

## TL;DR

| # | Area | Severity | User-visible symptom |
|---|---|---|---|
| 1 | `cleanup --all` / `start --all` / `stop --all` empty-state guard is broken | **🔴 high** | Silently iterates over a stale first-element string instead of all state-tracked containers, or skips legitimately non-empty state with "no containers found" |
| 2 | Custom-YAML generate path never waits for container readiness | **🔴 high** | `generate` returns success the moment `docker run` exits, even if the app is still booting / crash-looping |
| 3 | `force_stop` and `stop` write different state vocabulary | 🟡 medium | `status` shows `stopped` vs `exited` for the same logical state — downstream callers can't reliably check |
| 4 | `install` has no fallback to `install_from_image` when state lacks `yaml_source` | 🟡 medium | After cleanup, re-`install <name>` errors out instead of pulling-and-running by image |
| 5 | `logging.sh:410` "rotation" truncates the file without doing anything else | 🟡 medium | Log loss on rotation; SC2188 caught it |
| 6 | Legacy test suite (`tests/test_runner.sh`) is dead | 🟡 medium | Anyone running "tests" gets 0/6 and may think the tool is broken |
| 7 | `_compose_bin` reprobes on every call | 🟢 low | Sub-ms per call; cumulative slowdown invisible at human scale |
| 8 | `cleanup_unused_networks` lists all networks, not unused | 🟢 low | Misleading log line; harmless |
| 9 | Examples require running from repo root | 🟢 low | Cryptic "file not found" if invoked from elsewhere |
| 10 | `ARG_PARSING_ALGO.md` and `Getopts_Implementation.md` contradict each other | 🟢 low | Will mislead future debugging |
| 11 | `--lines` for logs is env-var-only | 🟢 low | `docker-ops.sh logs web --lines 200` does nothing useful |

---

## 1. `*_all_in_state` empty-state guards are broken — 🔴 high

**Where:** `operations/cleanup.sh:194-195`, `operations/start.sh:169-170`, `operations/stop.sh:218-219`, and the upstream pattern in `lib/yaml_parser.sh:540-548`.

**The bug** (shellcheck SC2178 + SC2128, all 5 visible):

```bash
local containers=$(list_containers_in_state)
if [[ -z "$containers" ]]; then
    ...
fi
```

`list_containers_in_state` returns a **newline-separated list** but is captured into a scalar. Then `[[ -z "$containers" ]]` only checks the *first element* (per SC2128). The downstream loop iterates by word-splitting — which is fine when names have no spaces but means the "empty?" check is testing the wrong thing.

**Why it bites daily drivers:** the empty-guard works *accidentally* most of the time because real state files have either zero entries (genuinely empty string) or many (first entry non-empty). The failure window is small but exists: a state file with one entry whose name is the empty string (very rare) would pass the guard, and any future code that depends on iterating `"${containers[@]}"` (array-style) instead of `$containers` (word-split) will silently process only the first.

**Daily-driver impact:** likely not biting users right now, but it's the next regression-magnet. Worth a one-shot fix:

```bash
local containers
mapfile -t containers < <(list_containers_in_state)
if (( ${#containers[@]} == 0 )); then
    ...
fi
```

**Fix complexity:** ~15 minutes, three call sites + the upstream. Won't move the visible shellcheck count to 0 unless the same fix is applied in `yaml_parser.sh`.

---

## 2. Custom-YAML `generate` path skips readiness wait — 🔴 high

**Where:** `operations/generate.sh:480-502` (custom-YAML / docker-run path).

For Docker Compose YAMLs the code does the right thing at line 364:
```bash
wait_for_container_ready "$container_name" "${TIMEOUT:-}" "$yaml_file"
```

But the custom-YAML path (lines 480-502) calls `create_container`, updates state to `"running"`, prints success, and returns — **never invokes `wait_for_container_ready`**.

**Daily-driver impact:** real and visible. `docker-ops.sh generate examples/api-service.yml` reports success the instant `docker run` returns, but the container may still be in its entrypoint init / health-check loop / crash-restart cycle. The user then runs `docker-ops.sh logs api-service` and sees nothing useful because the app hasn't logged its first line yet.

Worse: if the container crashes within the first 100ms, the state file still records `"running"` and `status` will keep claiming so until `docker ps -a` is consulted directly.

**Fix:** add the same `wait_for_container_ready` call after line 499 (mirroring the compose path). Need to pass `$yaml_file` so the `x-docker-ops.readiness_timeout` per-service override flows through. ~10 minutes.

**Related:** `TECHNICAL_DEBT.md` §1.2 originally framed this as a universal wiring gap; it's actually path-specific. That entry should be updated.

---

## 3. Stop-status vocabulary mismatch — 🟡 medium

**Where:** `lib/container_ops.sh` — `stop_container` writes state `"exited"` (matches `docker ps`); `force_stop_container` writes state `"stopped"`.

`status` then displays whichever string is in state, so the same logical "this container isn't running" condition surfaces as different words depending on *how* it was stopped. Any future check like `[[ "$state" == "exited" ]]` will miss force-stopped containers.

**Daily-driver impact:** low blast radius today (`status` is a display-only consumer). Becomes a bug as soon as a scripting consumer needs to act on the state. Originally captured in chunk-4 iter-2 caveats; lives in `TECHNICAL_DEBT.md` §1.4.

**Fix:** ~5 minutes — make both paths converge on `"exited"` (matches Docker's vocabulary).

---

## 4. `install` doesn't fall back to image-based install — 🟡 medium

**Where:** `operations/install.sh` `install_container`.

If state has no `yaml_source` for the named container, install fails with "No container information found in state". The function `install_container_from_image` exists and would work, but is never dispatched to from the main install path.

**Daily-driver impact:** the most reproducible failure in the legacy test suite (§6 below). User flow: generate → cleanup → `install <name>` — last step errors out instead of doing the obvious thing (pull image, run, register).

**Fix:** ~30 minutes — branch in `install_container` on `yaml_source` presence, route to `install_container_from_image` if missing.

---

## 5. `logging.sh:410` truncates without rotating — 🟡 medium

**Where:** `lib/logging.sh:410`. Shellcheck SC2188 caught it.

```bash
> "$log_file"
```

A bare `>` with no command before it. This **does** truncate the file (bash opens it for writing), but it doesn't echo anything, so it's effectively a destructive no-op. If the surrounding code expected this line to be a guard / header / move-old-file, that intent is lost.

**Daily-driver impact:** users who let the tool run for weeks may notice their log file occasionally empties out unexpectedly. Hard to repro because the trigger path isn't obvious.

**Fix:** ~5 minutes once the original intent is understood (likely should be `: > "$log_file"` to make the no-op explicit, or replaced with proper rotation).

---

## 6. Legacy test runner is dead — 🟡 medium

**Where:** `tests/test_runner.sh` with `tests/{unit,integration,functional,performance,security}/`.

Today's result: **0/6 pass**. Failures fall into four categories:

| Pattern | Example test | Root cause |
|---|---|---|
| References non-existent function | `test_yaml_parser.sh:194` calls `parse_yaml_file` | Tool never exposed that name |
| Breaks on `set -u` | `lib/config.sh:67` — `DOCKER_OPS_CONFIG_FILE: unbound variable` | Test loads modules out of order |
| Pre-2026 install workflow | `test_complete_workflow.sh`, `test_security_validation.sh` | Old: `install <yaml-file>` worked; new: `generate <yaml>` then `install <name>` |
| Inverted performance assertion | `test_load_performance.sh` | Compares time-under-30s but expects `true`/`1` mismatch |

**Daily-driver impact:** indirect. Anyone using "the test suite" assumes everything is broken. Smoke is the only reliable gate, but its name and location ("tests/smoke.sh") don't telegraph "this is the *only* working one".

**Fix:** either (a) rewrite the legacy suite against current CLI (~4-6h), or (b) delete `tests/{unit,integration,functional,performance,security}/` and `tests/test_runner.sh` and put a `tests/README.md` saying "use smoke". Captured in `TECHNICAL_DEBT.md` §5.1; recommend (b) until a real coverage tool lands.

---

## 7. `_compose_bin` reprobes every call — 🟢 low

**Where:** `lib/container_ops.sh` `_compose_bin()`. Captured in `TECHNICAL_DEBT.md` §1.10.

Each call shells out `docker compose version >/dev/null 2>&1`. For a single CLI invocation this happens 1-5 times depending on path; cost is sub-millisecond per probe. Not a daily-driver issue. Listed here because if we ever loop over many containers (parallel generate in roadmap phase 1), it becomes visible.

**Fix:** ~5 minutes — cache result in a global after first probe.

---

## 8. `cleanup_unused_networks` is misnamed — 🟢 low

**Where:** `operations/cleanup.sh`.

The function lists *all* custom networks, not only unused. Log output reads "Cleaning up unused networks..." then enumerates everything — confusing if a user is debugging why a network they actually want survived (it didn't).

**Fix:** ~10 minutes — either rename to `cleanup_custom_networks` or actually filter by `docker network inspect` use-count.

---

## 9. Examples assume cwd = repo root — 🟢 low

**Where:** `examples/*.yml` after the chunk-5 path-relativization.

`./examples/html:/usr/share/nginx/html` only resolves if `docker-ops.sh` is invoked with `cwd = docker-ops-manager/`. Run from anywhere else (including via brew tap or `bin/docker-ops` shim) and bind mounts break with no helpful message.

**Fix:** ~30 minutes — either document the requirement in `README.md` (cheapest), or have `docker-ops.sh` rewrite relative paths to absolute based on the YAML's own directory.

---

## 10. `ARG_PARSING_ALGO.md` vs `Getopts_Implementation.md` contradict — 🟢 low

**Where:** `docs/`.

Both files describe argument parsing strategy and disagree on whether short flags are folded (`-vR` vs `-v -R`) and on dispatcher ordering. Daily drivers don't read these — but future maintainers will, and will waste time. Captured in `TECHNICAL_DEBT.md` §6.

---

## 11. `--lines` flag for `logs` is undocumented & env-var-only — 🟢 low

**Where:** `lib/args_parser.sh` (no flag) + `operations/logs.sh` (reads `$DOCKER_OPS_LOG_LINES`).

`docker-ops.sh logs web --lines 200` accepts `--lines` because args_parser silently swallows unknowns into positional args, but `logs.sh` never reads it — it only consults the env var. So the flag does nothing.

**Fix:** ~20 minutes — add `--lines N` to args_parser, set `DOCKER_OPS_LOG_LINES` from it, document in help text. Captured in `TECHNICAL_DEBT.md` §1.5.

---

## Cross-cuts

### What smoke catches today

11 daily-driver gates (CLI parsing, multi-target dispatch, exit-code propagation, arg validation). 0% coverage of the operation modules' interesting paths — see `docs/coverage-20-05-26.md`.

### What smoke would miss if regressed

Of the 11 areas above:
- **Caught by smoke:** none directly — smoke doesn't touch any of these paths.
- **Caught by `--severity=warning` shellcheck:** §1 (3 sites) + §5. That's it.
- **Caught by nothing automated:** §2, §3, §4, §6, §7, §8, §9, §10, §11.

This is the strongest argument for a Docker-using extended smoke or a true integration test gated by `DOCKER_AVAILABLE=1`.

### Prioritized fix order (if a half-day were spent)

1. §1 (15 min) + §5 (5 min) + §3 (5 min) — clears 6 of the 11 visible shellcheck warnings and the stop-vocab inconsistency.
2. §2 (10 min) — biggest user-facing correctness win.
3. §4 (30 min) — biggest convenience win for repeat users.
4. §11 (20 min) — surface a flag that already half-exists.

Estimated total: ~85 minutes for items that materially improve daily-driver experience.

---

## History

| Date | Total areas | 🔴 high | 🟡 medium | 🟢 low | Notes |
|---|---:|---:|---:|---:|---|
| 2026-05-20 | 11 | 2 | 4 | 5 | Baseline — first report |

(Append to this table on each recurring run so we can spot whether the brittle surface is growing or shrinking.)
