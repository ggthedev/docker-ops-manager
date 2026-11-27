# Brittle Areas Report — 27-11-26

**Generated:** 2026-11-27
**Source task:** `Tasks.md` § Recurring item 3
**Perspective:** can `docker-ops.sh` be the owner's go-to daily Docker tool? What bites, what destroys data, and what would need to change. Homebrew packaging is out of scope.

## How this was produced (and why it differs from the 20-05-26 report)

The May report relied on smoke (11/11), shellcheck and reading the code. **Smoke never creates a container**, so it cannot see the paths a daily driver actually uses. This run executed real scenarios against a live Docker daemon:

- **Throwaway containers:** all named `dopsx-*`. The daemon was empty beforehand and was returned to empty afterwards. The two pre-existing May networks were left untouched.
- **Isolated state:** a wrapper set all four `DOCKER_OPS_*` paths to a scratch directory, so the real `~/.config/docker-ops-manager` was never touched.
- **Destructive commands:** none of `nuke`, `cleanup all` or `cleanup --all` was executed. Their behaviour was established by running the real parser with nothing routed, and by reading the code.
- **Code review:** two independent reviews of `operations/*` and `lib/yaml_parser.sh`. Their claims were spot-checked against the code and, where feasible, reproduced live.

Evidence tags: **[LIVE]** reproduced against Docker in this run, **[PARSE]** reproduced with the real `parse_arguments` with nothing executed, **[READ]** traced through the code end to end, **[SUSPECT]** plausible but not confirmed.

Environment: macOS 13, bash 5.3.9, Docker Desktop (Compose v2.39.4), yq v4.53.2, jq, GNU `timeout` from Homebrew coreutils.

---

## Verdict

**Not safe as a daily driver yet.** These problems are not polish; they sit in the core flows:

- **Wrong target or the whole host:** two ordinary-looking commands can destroy the wrong container or wipe the entire host (§C1, §C2).
- **Data loss on reinstall:** `reinstall` and `update` delete the container and then crash before recreating it (§C3).
- **Compose path:** it fails, or reports false success, on most real-world Compose files (§H1).
- **Lifecycle:** `start` and `generate` block for 60s, Ctrl-C is ignored, and `stop` can fail silently (§H2–H4).
- **State:** concurrent runs truncate the state file to zero bytes, and it never recovers (§C5).

The remaining MVP plan (chunk 7 CI, chunk 9 Doxygen over ~280 functions) touches none of these. See [Recommended path](#recommended-path).

## TL;DR

| # | Area | Severity | Evidence | Symptom |
|---|---|---|---|---|
| C1 | `-f`/`-n` are op flags: `logs -f -n 100 web` = **nuke --force** | 🔴 critical | PARSE+READ | Deletes every container, image, volume and network on the host. No prompt. |
| C2 | `cleanup <one-name>` ignores the name | 🔴 critical | LIVE | Removes `last_container` instead and exits 0 |
| C3 | `install` / `reinstall` / `update` never load `generate.sh` | 🔴 critical | LIVE | reinstall: container deleted, then `generate_from_yaml: command not found` (exit 127) |
| C4 | `cleanup all` = whole-host wipe with no confirmation | 🔴 critical | READ | One token away from the scoped `cleanup --all` |
| C5 | `state.json` races under concurrent runs | 🔴 critical | LIVE | Truncated to 0 bytes in 5/5 trials; history and yaml sources lost permanently |
| C6 | `help -c` / `help -n` / `help -g` run the operation instead of documenting it | 🔴 critical | PARSE | `help -c` cleans `last_container` with no prompt; `help -n` reaches the nuke prompt (addendum) |
| H6 | Exit cleanup runs `kill -9` on any of your processes matching "animation" | 🔴 high (latent) | READ | Unrelated processes SIGKILLed on every invocation (addendum) |
| H1 | Compose path is broken for common files | 🔴 high | LIVE | False success, `volumes must be a mapping`, mounts from `/tmp`, unmanageable names |
| H2 | Readiness wait blocks the full timeout | 🔴 high | LIVE | `start` on an nginx with no healthcheck: **65s** |
| H3 | Ctrl-C is swallowed | 🔴 high | LIVE | SIGINT at 5s, ran 59s more, exited **0** |
| H4 | `stop` on a SIGTERM-ignoring container | 🔴 high | LIVE | 61s, exit 124, no error shown, container **still running** |
| H5 | `set -e` makes the error branches unreachable | 🟡 medium | LIVE+READ | Failures exit with only a raw log line, no message |
| M1 | `container_exists` matches images, networks, volumes and ID prefixes | 🟡 medium | LIVE | `start <image-name>` treated as existing; hex names can hit unrelated containers |
| M2 | The exit-trap state sync is wrong and slow | 🟡 medium | LIVE | Running container recorded as `removed`; timestamps rewritten on every call |
| M3 | Empty state: the error text becomes container names | 🟡 medium | READ | `start` with no target tries 21 "containers" named `No`, `container`, … |
| M4 | No log follow; fixed 50 lines | 🟡 medium | PARSE+READ | `logs -f` sets FORCE; there's no way to tail |
| M5 | `help` / `env` need the daemon; `config` / `state` misrouted | 🟡 medium | LIVE+READ | Can't read help when Docker is down |
| M6 | Exit codes lie in several multi-target paths | 🟡 medium | READ | restart (multi), `cleanup --all`, multi-file generate → 0 on failure |
| M7 | Output not TTY-aware; temp files leak | 🟢 low | LIVE | ANSI and hundreds of animation frames in pipes; `/tmp/compose_XXXXXX.yml` left behind |
| L1 | Latency | 🟢 low | LIVE | 0.3–0.7s for trivial commands; `status <one>` about 3s |
| L2 | Config and docs drift | 🟢 low | READ | `DOCKER_OPS_CONFIG_DIR` alone doesn't move state or logs; README and CLAUDE.md out of date |

---

## 🔴 Critical — data loss or wrong target

### C1. `logs -f -n 100 web` runs `nuke --force`

**Where:** `lib/args_parser.sh:83` (`-n` → `OPERATION=nuke`), `:95` (`-f` → `FORCE=true`). Any operation flag silently overrides the positional operation, and the last one wins.

**Reproduced with the real parser [PARSE]:**

```
logs -f -n 100 web  -> OPERATION=nuke  FORCE=true   NAMES=(100 web)
logs -n 50 web      -> OPERATION=nuke  FORCE=false  NAMES=(50 web)    # reaches the nuke prompt
logs -f web         -> OPERATION=logs  FORCE=true   NAMES=(web)       # -f is NOT follow
status -c web       -> OPERATION=clean FORCE=false  NAMES=(web)
```

**What runs [READ]:**
- `nuke_docker_system` skips its prompt when `force=true` (`operations/cleanup.sh`, nuke ~L28).
- It then calls `full_system_cleanup`, which runs, in order:
  - `docker ps -a -q | xargs docker rm -f`
  - `docker images -q | xargs docker rmi -f`
  - `docker volume ls -q | xargs docker volume rm -f`
  - removal of all custom networks
  - `docker system prune -af --volumes`
- This hits **everything on the host**, not just what the tool created, including database volumes.

`-f` and `-n` are muscle memory from `docker logs -f -n 100` and `tail -f -n`. That makes this the single most dangerous line in the codebase.

**Fix (minutes):**
- Reject a second operation once one is set ("conflicting operations: logs, nuke").
- Remove the short aliases for destructive operations (`-n`, `-c`).
- Give `logs` its own `-f/--follow` and `-n/--tail` (see M4).

### C2. `cleanup <one-name>` cleans the last-used container instead

**Where:** `docker-ops.sh:144-173`. The branches are: exactly one arg equal to `--all`, exactly one equal to `all`, more than one, **else**. A single real name falls into `else`, which calls `get_last_container`.

**[LIVE]** With `last_container=nginx`, `cleanup dopsx-a` printed `Cleaning up container: nginx` and exited 0. `dopsx-a` was never considered.

- **Daily-driver trigger:** `stop db`, then `cleanup web`. The stop made `db` the last container, so `db` is stopped and removed with no prompt and exit 0, and `web` is untouched.
- **Scope:** this works on containers the tool never created. Any `start`, `stop` or `status` makes a container the default target (`set_last_container`).

**Fix:** add `elif [[ ${#CONTAINER_NAMES[@]} -eq 1 ]]; then cleanup_container "${CONTAINER_NAMES[0]}" "$FORCE"`. Better still, route cleanup through `handle_container_operation` like every other verb.

### C3. `install`, `reinstall` and `update` are broken; `reinstall` and `update` destroy first

**Where:** `operations/install.sh` never `source`s `operations/generate.sh`. `docker-ops.sh` only sources it inside `handle_generate`. The calls to `generate_from_yaml` are at `install.sh:89` (install), `:182` (reinstall) and `:618` (update).

**[LIVE]** `generate compose-c.yml` → `reinstall dopsx-c`:
```
ℹ Removing existing container...
ℹ Reinstalling container from: compose-c.yml
operations/install.sh: line 182: generate_from_yaml: command not found      [exit=127]
```
The container is gone and its state record is gone (`remove_container` → `remove_container_from_state`), so a retry says "does not exist".

**Why smoke is green:** its only install test is `install_fake_returns_nonzero`, which fails *before* reaching line 89.

**Further problems behind the missing source [READ]:**
- **reinstall/update pass the wrong name.** They pass the *Docker container name* to `generate_from_yaml`, which expects a *service key* (`generate.sh:296`: `yq ".services.$container_name"`). Six of the eight bundled examples have `container_name` ≠ service key, so even with the source fixed they would still delete and then fail.
- **update never updates.** It reads the image (`:609`) *after* removing the container (`:606`), so `current_image` is empty, nothing is removed or pulled, and it reports success.
- **`install --force <name>` is also destructive.** It removes the container (and its record) and then reports "No information found".

### C4. `cleanup all` is a whole-host wipe with no confirmation

**Where:** `docker-ops.sh:150-154` → `full_system_cleanup` (same command list as C1). It contains no `read` or confirm. The `force` argument is accepted and ignored [READ].

`cleanup --all` (state-managed only) and `cleanup all` (everything on the host, volumes included) differ by two characters. A container literally named `all` can never be cleaned up.

**Fix:**
- Move the full wipe to an explicit verb (`nuke` already exists) and delete the `all` positional.
- Require a typed confirmation that can't come from a pipe: check `[[ -t 0 ]]`, then require the user to type the word `nuke`.

### C5. Concurrent invocations truncate `state.json` to 0 bytes, permanently

**Where:**
- Every state write is `jq … state.json > state.json.tmp && mv …` with a **fixed** tmp name and no lock (`lib/state.sh:153-161, 312, 371, 423, 429`).
- The EXIT trap (`docker-ops.sh:1136` → `sync_state_with_docker`) rewrites the file several times per tracked container on **every** invocation, including `status` and `list`.

**[LIVE]**
- 8 parallel `list` runs: survived.
- 6 parallel `status` runs × 5 rounds: **corrupt 5/5**.
- The file was 0 bytes.
- The next command ran "successfully" with empty state, and the file stayed invalid. `init_state_file` only creates the file when it is *missing*, not when it is empty or invalid.

**Impact:** two terminals, a shell prompt hook, or a watch loop alongside interactive use is enough. You lose `last_container`, history, and every container's `yaml_source`, so install, reinstall and update can no longer find their YAML.

**Fix:**
- Write via `mktemp "$DOCKER_OPS_STATE_FILE.XXXXXX"` in the same directory, then `mv`.
- Serialise writes with a lock. `mkdir`-based locks work without `flock` on macOS.
- Validate the file on load and quarantine it if it's corrupt.
- Stop syncing on exit (M2).

---

## 🔴 High — core flows broken

### H1. The Compose path fails on most real-world files

The design re-implements Compose. `generate_from_yaml` slices **one service at a time** into a temp file in `/tmp` with a synthetic project name, then runs `docker compose -f /tmp/compose_*.yml up -d` (`operations/generate.sh:288-304`). Most of the issues below come from that one decision.

| Sub-issue | Evidence | Result |
|---|---|---|
| **No `version:` key** (the modern, recommended format) → classified as "custom" (`lib/yaml_parser.sh:113` requires `version:` + `services:`) | LIVE | `generate` printed a failure hint, then **"✓ All 2 containers generated successfully"**, exit 0. **Nothing was created.** `last_container` was set to `nginx` (the image basename). |
| **No top-level `volumes:`** → `generate.sh:298` checks `yq '.volumes' > /dev/null`, which succeeds when the key is absent, so it appends `volumes: null` | LIVE | `validating /tmp/compose_XXXXXX.yml: volumes must be a mapping`, and nothing was created. Most small compose files have no top-level volumes. |
| **Relative bind mounts** resolve against the temp file's directory (no `--project-directory`) | LIVE | `./html` was mounted from **`/tmp/html`** (empty), whatever the cwd. The healthcheck failed and generate waited 60s, then exited 1 on a running container. The May report's §9 ("works from repo root") is wrong: it never works. `build: .`, `env_file` and `.env` interpolation are affected the same way [READ]. |
| **No `container_name`** → Docker names it `project-<svc>-DD-MM-YY-<svc>-1`, but state and every later command use `<svc>` (`yaml_parser.sh:603-630`) | LIVE | Generate polled a non-existent name and reported "not running" (exit 1) on a running container. `stop dopsxd` then said "does not exist". **The tool can't manage what it created.** |
| **Per-service, per-day project** (`project-<svc>-$(date +%d-%m-%y)`, `yaml_parser.sh:676`) | LIVE (networks) / READ | Each service gets its own network, so **`web` can't reach `db` by name**. Named volumes become `<project>_<vol>`, so running `generate --force` on a later day attaches a **fresh, empty database volume**. One `_default` network per service per day accumulates. Two from May 20 are still on this host. |
| Cross-references dropped | READ | `depends_on`, `links`, `network_mode: service:`, top-level `networks`/`secrets`/`configs`, YAML anchors (`<<: *x`) and `profiles` either error or are silently ignored. |
| Stored `yaml_source` is the path as typed (relative) | LIVE | `"yaml_source":"compose-d.yml"`, so install/reinstall from another cwd can't find it. |
| macOS `mktemp` with a suffix doesn't substitute | LIVE | A literal `/tmp/compose_XXXXXX.yml` is reused or collides. Temp files are left behind on failure (two had to be removed after this run). |
| "Custom" YAML format (README's `containers:` example) | READ | The name comes from the image basename, `.image` resolves to the literal `null`, and the result is `docker run … null`. Map-form env becomes `-e <value>` with no key. |

**Fix direction:** stop slicing. Run the **whole file** with Compose:
```
docker compose -f "$abs_yaml" --project-directory "$(dirname "$abs_yaml")" -p "$stable_name" up -d --wait --wait-timeout N
```
Find containers by labels (`com.docker.compose.project` / `.service`) instead of guessing names, and store the absolute YAML path and project name. Compose's `--wait` handles readiness properly (healthchecks and exits), which also retires most of H2.

### H2. Readiness wait blocks the full timeout and ignores crashes

**Where:** `lib/container_ops.sh:964-997`. The loop only exits early on `healthy`. For a container with no healthcheck, the `{{.State.Health.Status}}` template errors on every poll. Callers always pass `$TIMEOUT`, which is globally `60` (`docker-ops.sh:41`, `operations/start.sh:67`), so the YAML `x-docker-ops.readiness_timeout` and `DOCKER_OPS_READINESS_TIMEOUT` **can never apply**.

**[LIVE]**
- `start dopsx-ext` (nginx, up in under 1s, no healthcheck): **65.3s**, then "ready, but no provision for health check!!!".
- `start a b c` costs three minutes.
- A container that exits immediately also waits the full 60s.
- On `start` the result is only a warning, exit 0. Multi-service generate counts it as a success.

**Fix:**
- If `.State.Health` is nil, return as soon as `.State.Running` is true.
- If `.State.Status` is `exited` or `dead`, fail at once and show the last 20 log lines.
- Give readiness its own `--wait` / `--wait-timeout` flag, separate from `--timeout`.

### H3. Ctrl-C doesn't stop the tool and reports success

**Where:** `docker-ops.sh:1136`: `trap cleanup_on_exit EXIT INT TERM`. On INT the handler runs and *returns*, so bash carries on with the script.

**[LIVE]** SIGINT sent to the process group 5s into a `start` wait. The tool ran **59.2s more** and exited **0**.

The lifecycle review reproduced the same pattern in a multi-target `cleanup a b c` loop in isolation: the interrupted `docker stop` fails unchecked, `docker rm` still runs, and every remaining item is still processed [READ, snippet-confirmed].

**Fix:** register INT/TERM separately: `trap 'cleanup_on_exit; exit 130' INT; trap 'cleanup_on_exit; exit 143' TERM`. Keep the EXIT trap. The NOTE at `docker-ops.sh:16-19` about trap ordering stays valid.

### H4. `stop` on a SIGTERM-ignoring container: a minute, exit 124, no message, still running

**Where:**
- `container_ops.sh:412-413` runs `docker stop -t ${TIMEOUT:-10}`, which is effectively `-t 60`, not Docker's 10s.
- That runs inside `execute_docker_command`'s `timeout 60 bash -c …` (`:275, :290`).
- The wrapper kills the CLI at the exact moment Docker would have sent SIGKILL.

**[LIVE]** `alpine sleep 3600`, which is very common because `sh -c` or a Node process as PID 1 doesn't forward SIGTERM:
```
stop dopsx-sleep              → 61.1s, exit 124, only "[ERROR] … Command failed with exit code: 124"
                                docker state immediately after: running
stop --timeout 2 dopsx-sleep2 → 4.2s, "✓ stopped successfully"
```
Because of `set -e` (H5), the "✗ Failed to stop" branch never runs and state isn't updated. `--timeout 120` can never get its 120s grace, because the outer wrapper still cuts it off at 60s.

**Fix:**
- Default the stop grace to 10s.
- Pass `stop_timeout + 15` as the `execute_docker_command` timeout.
- Separate `--stop-timeout` from readiness (H2).

### H5. `set -euo pipefail` makes most error handling unreachable

**Pattern:** `output=$(execute_docker_command …); local exit_code=$?; if [[ $exit_code -ne 0 ]]; then print_error …`

As a plain statement, a failing `$(...)` exits the script **before** `exit_code=$?` runs. These branches only work when the caller happens to be inside an `if` or `||` (the multi-target loops). So a single-target failure and a multi-target failure of the same command produce different output.

- **Seen live:** H4 (stop), `reinstall` (C3), and the compose failures in H1, all of which showed only a raw `[ERROR] … Command failed` line.
- **Read-verified sites:** `stop.sh:54,57`, `cleanup.sh:62,68`, `logs.sh:38`, `list.sh:69,147,224,284,344`, `generate.sh:131,337`, `create_container`'s pull.

**Interaction with chunk 4 iter 3:** the SC2155 sweep rewrote `local x=$(cmd); rc=$?` as `local x; x=$(cmd); rc=$?`. Under `set -e` that turns "always success" into "exit immediately". It is more correct, but the error branches it was meant to enable still never run.

**Fix (choose one deliberately):**
- (a) Drop `-e` and keep `-uo pipefail`. The code is already written in check-`$?` style.
- (b) Keep `-e` and use `if ! output=$(…); then …` at every site.

(a) is the smaller change and fits how the codebase is written.

---

## 🟡 Medium

### M1. `container_exists` says yes for images, networks, volumes and ID prefixes

**Where:** `container_ops.sh:73`: the fallback `docker inspect "$name"` has no `--type container`.

- **[LIVE]** With only an *image* tagged `dopsx-img`, `start dopsx-img` passed the existence check and reached `docker start` ("No such container").
- **[READ]** `stop nginx` with only an nginx image prints "already stopped", exit 0. `status nginx` prints a fabricated block.
- **[READ, low probability]** A name made of hex characters (for example a service `db` without `container_name`) can match the **ID prefix** of an unrelated container. `reinstall` / `generate --force` would then `docker rm -f` it.

**Fix:** `docker container inspect --format '{{.Name}}' -- "$name"` and compare exactly. Drop the `docker ps | grep ^name$` regex match too, since `.` in names is a wildcard.

### M2. The EXIT-trap state sync is wrong, slow and pointless

**Where:** `lib/state.sh:605-662`, run on every exit.

- It matches with unanchored `grep "$container_name"` over `docker ps -a --format table…`, so `db` matches `mongodb` and `web` matches `web-app` (`:627-630`).
- **[LIVE]** The state recorded `dopsxd` as **`removed`** while `project-dopsxd-…-1` was running.
- `update_container_status` → `update_container_operation` regenerates `last_operation_time` for every tracked container on every call, so "Last Operation Time" is always "now".
- `stop_container` writes `stopped` (`container_ops.sh:423`) while the sync writes `exited`, so the vocabulary mismatch from the May report §3 is still open.
- **Cost:** 1–4 `docker ps -a` calls plus about 5 jq rewrites per tracked container, added to every command, and it's the main source of the C5 race.

**Fix:** delete the exit sync. Treat Docker as the source of truth: query by ID or labels at display time. Keep state only for `last_container` and absolute YAML paths.

### M3. With no target and no last container, the error message becomes the target list

**Where:** `get_target_containers` (`args_parser.sh:251-264`) prints the error to **stdout**, inside `local containers=($(get_target_containers))` (`docker-ops.sh:772, 1047`). `exit 1` only leaves the subshell.

**[READ; reviewer confirmed in isolation]** On fresh state (or after `nuke` / `cleanup --all`), `start` with no args iterates 21 "names" (`✗`, `No`, `container`, …). `restart` then reports "Restarted 0 out of 21" and exits 0.

**Fix:** send `print_error`, `print_warning` and `print_info` to stderr globally. That one change also stops error text leaking into any other `$(…)` capture.

### M4. Logs: no follow, a fixed 50 lines, and `-f` means force

- `logs -f web` sets `FORCE=true` [PARSE].
- `--lines` is rejected as an unknown option, so the May report §11 ("silently swallowed") was wrong [READ, `args_parser.sh:177`].
- `-n` is nuke (C1).
- Single-target always shows 50 lines; `DOCKER_OPS_LOG_LINES` applies only to multi-target (`logs.sh:392`).
- `follow_container_logs` and the `_since` / `_with_timestamps` variants exist but are never reachable.
- Output is buffered through `execute_docker_command` and capped at 60s.

For a daily driver, `logs -f` is the single most-used verb after `ps`.

### M5. `help`, `env` and `config` need a running daemon; `config` / `state` are misrouted

- **[LIVE]** With Docker down, `help`, `env`, `list` and `status` all print "System validation failed: Docker daemon is not running". Only `-h` and `-v` work, because they exit during parsing.
- **[READ]** `route_operation` maps `config` → `handle_env` and `state` → `handle_status`. `handle_config` / `handle_state` (the state summary) are dead code, though the README documents both.

**Fix:** run `validate_config`'s daemon check only for operations that talk to Docker.

### M6. Exit codes that lie [READ]

- `restart a b` → always 0.
- `cleanup --all` → 0 on partial failure.
- `cleanup typo1 typo2` → "All 2 cleaned up successfully" (a missing container counts as success).
- `status` / `logs` with several names → always 0.
- `generate a.yml b.yml` → 0 even if files fail (`handle_generate` ends on `print_warning`).
- `start` → 0 when the container died immediately (H2).

### M7. Output isn't TTY-aware; temp files leak

- **[LIVE]** ANSI colour codes and the dots animation are emitted when stdout is a pipe. A single piped `start` produced hundreds of animation frames.
- ERROR log lines are printed to the console *and* duplicated ("Failed to start container (exit code: 1)" twice).
- **[LIVE]** Failed generates leave `/tmp/compose_*.yml` behind.

**Fix:** gate colour and animation on `[[ -t 1 ]]` and `NO_COLOR`. Clean up the temp file with a trap.

---

## 🟢 Low

- **L1 Latency [LIVE]:**
  - `-v` 0.31s, `help` 0.58s, `list` 0.63s, `status` 0.73s.
  - `status <one>` about 3s: around 13 docker calls, including `docker stats --no-stream` at about 2s.
  - Contributors:
    - sourcing about 15.5k lines on every call
    - `docker info` (0.25s) even for `help`
    - the exit sync
    - a `date +%s.%N` / `bc` fork pair in nearly every function, which on macOS yields `…​.N` and is always discarded
- **L2 Config and docs drift [READ]:**
  - **Config dir:** setting only `DOCKER_OPS_CONFIG_DIR` does **not** relocate state or logs. `DEFAULT_{LOG_DIR,STATE_FILE,CONFIG_FILE}` are derived from `$HOME` at source time (`lib/config.sh:7-10`).
  - **README:**
    - Advertises a `config/default.conf` that doesn't exist.
    - Calls yq "optional".
    - Documents `generate <yaml> <container_name>`, which can't work: the parser makes the name a second YAML file (`args_parser.sh:200-202`).
  - **Help text:** says generate "does not start" and cleanup "removes the container and image". Both are false.
  - **CLAUDE.md:** still documents `tests/test_runner.sh`, which is deleted in the working tree (uncommitted).
- **L3 Portability:** `execute_docker_command` needs GNU `timeout`, which stock macOS lacks. It's present here only via Homebrew coreutils.
- **L4 Orphaned networks [LIVE]:** `project-db-20-05-26_default` and `project-web-20-05-26_default` are still on this host from May. Cleanup only does `docker rm`, never `compose down`. They're safe to remove with `docker network rm` once you've confirmed they're unused.

---

## Addendum — same day, from the docs reconciliation

Found while checking every doc against the code ([`docs-reconciliation-27-11-26.md`](docs-reconciliation-27-11-26.md)), then spot-checked here.

### C6. Asking for help can delete a container — 🔴 critical

**Where:** `print_command_help` (`lib/args_parser.sh:334-346`) has a short-flag map, but it is unreachable. `parse_arguments` treats `-c`, `-n` and `-g` as operation flags before `help` ever sees them.

**[PARSE]**
```
help -c  -> OPERATION=clean     NAMES=()   # → cleanup of last_container, no prompt (C2 path)
help -n  -> OPERATION=nuke      NAMES=()   # → nuke prompt
help -g  -> OPERATION=generate  NAMES=()   # → interactive generate menu
```
`Help_System_Refactor.md` documents `help -g` as equivalent to `help generate`.

**Fix:** covered by plan Phase 0.1 (reject a second operation; `help` consumes the remaining args verbatim).

### H6. The exit handler `kill -9`s unrelated processes — 🔴 high (latent)

**Where:** `cleanup_animation` (`lib/utils.sh:875-880`), which `cleanup_on_exit` runs on **every** invocation:
```bash
ps aux | grep -E "show_waiting_dots|animation" | grep -v grep | awk '{print $2}' | xargs -r kill -9
```

**Impact:** any process you own whose command line contains lowercase `animation` is SIGKILLed whenever docker-ops exits. Examples: a dev server in a folder called `animation-lab`, a render job writing `animation.mp4`, an editor with such a file open. It also deletes every running instance's `/tmp/docker_ops_animation_*` signal files.

**Seen here:** a read-only `ps` check found no matching processes on this machine today, so nothing was harmed. The risk is latent, not hypothetical.

**Fix:** kill only the PID the tool itself started (`$_ANIMATION_PID`); delete the `ps | grep` sweep. Added to plan Phase 0.8.

### M8. Artificial sleeps in every generate — 🟡 medium

**Where:** `show_generation_progress` (`lib/utils.sh:1316-1336`) calls `show_waiting_dots 3`, which runs 4 × `sleep 0.3` = **1.2s** per step. `operations/generate.sh` calls it at 6 sites, so each generate carries about 5–7s of pure sleep. That explains why even an immediately failing generate took about 5s [LIVE].

**Fix:** plan Phase 3.4 (TTY-gated spinner that never sleeps on the critical path).

### L5. `config.json` is mostly decorative — 🟢 low

5 of its 7 keys are never read: `docker_compose_timeout`, `container_start_timeout`, `container_stop_timeout`, `project_name_pattern`, `max_container_history`. Only `log_level` and `log_rotation_days` are. `set_config_value` has no callers [READ].

**Fix:** wire the timeouts into Phase 3.2, or remove the keys.

---

## Status of the 20-05-26 findings

| May # | Item | Now |
|---|---|---|
| 1 | `*_all_in_state` scalar-vs-array guards | Still open (SC2178 ×5, SC2128 ×5), and low impact in practice. The May report rated it 🔴; it isn't. |
| 2 | Custom-YAML generate skips readiness | Still open, but moot: the custom path doesn't produce a working container at all (H1). |
| 3 | stop vocabulary mismatch | Still open, and the description was inverted: `stop_container` writes `stopped`, the sync writes `exited` (M2). |
| 4 | `install` without `yaml_source` has no image fallback | Still open. Underneath it, `install` is broken for *every* input (C3). |
| 5 | `logging.sh:410` bare `>` truncation | Still open (SC2188). |
| 6 | Legacy test suite dead | Deleted in the working tree, **uncommitted**. CLAUDE.md not updated. |
| 7 | `_compose_bin` reprobes | Still open, negligible. |
| 8 | `cleanup_unused_networks` misnamed | Still open. Networks do accumulate (L4). |
| 9 | Examples need cwd = repo root | **Wrong diagnosis.** Relative mounts resolve to `/tmp` whatever the cwd (H1). |
| 10 | ARG_PARSING_ALGO vs Getopts docs | Not re-checked. |
| 11 | `--lines` env-only, flag swallowed | **Wrong diagnosis.** `--lines` is rejected, and the real hazard is `-n` = nuke (C1/M4). |

None of the May items was fixed between 2026-05-20 and today (no commits since). The May method (smoke plus shellcheck) could not have found C1–C5 or H1–H4. That's the main argument for the test change below.

---

## Recommended path

Stop treating this as a polish problem. Chunks 7 (CI) and 9 (a Doxygen sweep over about 280 functions) are worth little until the core works. I'd put chunk 9 on hold.

### Phase 0 — Safety patch (about 1–2h, do this before any further daily use)

1. **C1:** reject conflicting operations in `parse_arguments`, and drop the `-n` / `-c` short aliases.
2. **C2:** route a single cleanup name to that name.
3. **C4:** delete the `cleanup all` positional, and make `nuke` require a TTY plus a typed confirmation, even with `--force`.
4. **C3:** `source "$SCRIPT_DIR/operations/generate.sh"` from `install.sh`. Until reinstall/update pass a *service key*, make them refuse rather than delete first: generate the new container, *then* swap.
5. **H3:** make INT/TERM exit (130/143).
6. **C5:** write state through a unique tmp file in the same directory, and recover from an empty or invalid file. Remove the exit-trap sync.
7. **M3 / M1:** send `print_*` diagnostics to stderr, and use `docker container inspect` for existence checks.

### Phase 1 — Re-core the Compose path (biggest payoff)

- Drive the whole file with `docker compose -f <abs> --project-directory <dir> -p <stable-name> up -d --wait`, plus `down`, `ps`, `logs` and `restart` at the *project* level.
- Identify containers by Compose labels. Store `{project, abs_yaml, services}` in state.
- Delete the per-service slicing, `extract_project_name`'s per-day naming, the "custom YAML" dialect and the name-guessing in `resolve_container_name`.

This removes most of H1 and H2, and the root cause of C3.

### Phase 2 — Reliability

- Decide on H5: drop `set -e` or guard every capture.
- Separate `--stop-timeout` (default 10) from `--wait-timeout`.
- TTY-gate output and colour.
- Only check the daemon for ops that need it.
- Remove the `date`/`bc` tracing forks from hot paths. Keep `--trace` via `set -x` / `PS4`.

### Phase 3 — Daily-driver ergonomics

- **Parity with Docker muscle memory:**
  - `logs -f/-n/--since`
  - `exec`/`sh <name>`
  - compact `ps` (running by default)
  - `down <project>`
  - `prune`, scoped to tool-created resources via a `docker-ops.managed=true` label
- **Shell completion** for container and project names.
- A **`doctor`** verb (deps, daemon, state integrity).

### Testing change

Add a Docker-backed scenario suite (`tests/scenarios.sh`, gated on a reachable daemon) that runs the flows in this report end to end on `dopsx-*` names with isolated state:
- generate → start → stop → reinstall → cleanup
- the version-less compose file
- the relative bind mount
- concurrency
- the SIGINT test
- the SIGTERM-ignoring stop

Make it the chunk gate next to smoke. The scripts used for this report (isolated wrapper plus scenarios) are a ready starting point.

---

## History

| Date | Total areas | 🔴 critical/high | 🟡 medium | 🟢 low | Notes |
|---|---:|---:|---:|---:|---|
| 2026-05-20 | 11 | 2 | 4 | 5 | Baseline: smoke + shellcheck + reading |
| 2026-11-27 | 25 | 12 | 8 | 5 | First live-Docker run + docs reconciliation (addendum: C6, H6, M8, L5). No fixes landed since May; 2 May diagnoses corrected (§9, §11) |
