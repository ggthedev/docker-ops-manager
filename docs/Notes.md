# Traefik & Web-App Troubleshooting Notes

## 1. Problem Statement
- Traefik container repeatedly unhealthy; health check timeouts.
- Web-app service returns 504 Gateway Timeout or 404 when accessed via Traefik.
- API service routing works, but web-app does not.

## 2. Troubleshooting Steps & Findings

### Health Check Issues
- Traefik's health check was configured to check endpoints that return 404 (not 200), causing the container to remain unhealthy.
- Health check endpoints tried: `/`, `/api/overview`, `/api/rawdata`, `/api`, all returned 404.
- Solution: Health check should target a valid endpoint that returns 200, or be disabled for Traefik if not needed.

### Web-App Routing Issues
- Web-app container was running and healthy, but Traefik returned 504 Gateway Timeout or 404.
- Traefik logs showed: `Defaulting to first available network ... for container "/web-app".`
- Root cause: Traefik could not reach the web-app on the correct network due to Docker Compose limitations with external networks.
- Manual fix: Start web-app with only the `traefik` network attached using:
  ```sh
  docker run -d --name web-app --network traefik -v /path/to/html:/usr/share/nginx/html nginx:alpine
  ```
- After this, Traefik could reach the container, but still returned 404 for `/`.

### Traefik Dashboard & API
- Dashboard and API endpoints (e.g., `/dashboard/`, `/api/rawdata`) returned 404.
- Traefik config had `api.dashboard: true` and `api.insecure: true`, but dashboard was not accessible.
- Possible cause: Traefik v2.x dashboard path or config mismatch.

## 3. Next Actions
- Inspect Traefik's discovered routers and services to confirm if the web-app router is created and matches the expected rule.
- Double-check web-app container labels for correct router rule and entrypoint.
- Consider disabling or relaxing the health check for Traefik if not strictly needed.
- Review Traefik documentation for dashboard/API exposure in v2.x.

---

**Summary:**
- API service routing works, web-app routing does not (returns 404).
- Traefik is running and can reach containers on the `traefik` network.
- Health check failures are due to invalid endpoint selection.
- Dashboard/API not accessible, likely due to config or version specifics.

---

# Generate vs Install Operations

## Overview
Understanding the key differences between `generate` and `install` operations in Docker Ops Manager.

## Generate Operation

**Purpose**: Creates containers from YAML files for the first time

**What it does**:
1. **Reads YAML files** (docker-compose.yml, custom YAML, etc.)
2. **Extracts container configuration** from the YAML
3. **Creates containers** using Docker commands
4. **Stores metadata** in the state file for future reference

**Usage**:
```bash
./docker-ops.sh generate docker-compose.yml
./docker-ops.sh generate app.yml my-container
```

**Key characteristics**:
- **Source**: YAML files
- **First-time creation**: Creates containers that don't exist yet
- **Configuration**: Uses the YAML file as the source of truth
- **State tracking**: Records the YAML file path and container info in state

## Install Operation

**Purpose**: Recreates containers from previously stored configurations

**What it does**:
1. **Retrieves stored information** from the state file
2. **Finds the original YAML file** that was used to create the container
3. **Recreates the container** using the same YAML configuration
4. **Updates state** with new container information

**Usage**:
```bash
./docker-ops.sh install my-container
./docker-ops.sh install nginx-app web-app
```

**Key characteristics**:
- **Source**: State file (which references the original YAML)
- **Recreation**: Recreates containers that were previously generated
- **Dependency**: Requires the container to have been generated before
- **State lookup**: Uses stored metadata to find the original configuration

## Key Differences Summary

| Aspect | Generate | Install |
|--------|----------|---------|
| **Input** | YAML file | Container name |
| **Purpose** | First-time creation | Recreation from state |
| **Dependency** | None (creates new) | Requires previous generation |
| **State** | Creates state entry | Reads existing state |
| **Use case** | New container setup | Container recovery/rebuild |

## Workflow Example

```bash
# Step 1: Generate container from YAML (first time)
./docker-ops.sh generate docker-compose.yml web-app

# Step 2: Later, if you need to recreate the container
./docker-ops.sh install web-app

# Step 3: Or if you want to update/reinstall
./docker-ops.sh update web-app
```

## With --no-start Flag

Both operations now support the `--no-start` flag:

```bash
# Generate without starting
./docker-ops.sh generate docker-compose.yml --no-start

# Install without starting  
./docker-ops.sh install web-app --no-start
```

## Error Scenarios

**Generate fails when**:
- YAML file doesn't exist
- YAML syntax is invalid
- Container already exists (unless --force is used)

**Install fails when**:
- Container was never generated before
- State file is missing or corrupted
- Original YAML file no longer exists

## Implementation Notes

- **Generate**: Uses `generate_from_yaml()` function that processes YAML files directly
- **Install**: Uses `install_container()` function that calls `generate_from_yaml()` with stored YAML path
- **State Management**: Both operations update the state file with container metadata
- **--no-start Flag**: Both operations respect the flag to create containers without starting them

---

# Animation Display Issue Fix

## Problem Statement
During container generation, extraneous characters (specifically "i") were appearing in the output after progress animations. The issue manifested as:

```
...ℹ Waiting for container 'nginx-app-container' to be ready (timeout: 60s)
```

Where the dots (`...`) from the animation were not being properly cleared before the next message was printed, causing visual artifacts.

## Root Cause Analysis
The issue was caused by race conditions in the animation system:

1. **Line Clearing Logic**: The `printf "\r%*s\r"` commands were using dynamic width calculations that weren't working correctly
2. **Timing Issues**: There was insufficient delay between stopping animations and printing the next message
3. **Animation State**: The signal-based animation system wasn't properly clearing the terminal line before new content was displayed

## Solution Approach

### 1. Fixed Line Clearing Logic
**Problem**: Dynamic width calculations in `printf "\r%*s\r" $((dots_count + 1)) ""` were unreliable
**Solution**: Changed to fixed width of 80 characters: `printf "\r%*s\r" 80 ""`

**Files Modified**:
- `lib/utils.sh`: Updated all animation functions to use consistent line clearing

### 2. Added Explicit Line Clearing
**Problem**: Race conditions between animation stopping and next message printing
**Solution**: Added explicit line clearing before showing waiting messages

**Files Modified**:
- `lib/container_ops.sh`: Added `printf "\r%*s\r" 80 ""` before `print_info` calls

### 3. Added Timing Delays
**Problem**: Insufficient time for animations to fully clear
**Solution**: Added small delays (`sleep 0.1`) after stopping animations

**Files Modified**:
- `lib/container_ops.sh`: Added delays after `stop_signal_animation` calls
- `lib/utils.sh`: Enhanced `stop_signal_animation` with additional line clearing

### 4. Enhanced Animation Cleanup
**Problem**: Animation processes weren't properly cleaning up terminal state
**Solution**: Added explicit line clearing in animation cleanup functions

## Implementation Details

### Key Changes Made

1. **Consistent Line Clearing**:
   ```bash
   # Before (problematic)
   printf "\r%*s\r" $((dots_count + 1)) ""
   
   # After (fixed)
   printf "\r%*s\r" 80 ""
   ```

2. **Explicit Pre-Message Clearing**:
   ```bash
   # Ensure any previous animation is fully cleared
   printf "\r%*s\r" 80 ""
   print_info "Waiting for container '$container_name' to be ready..."
   ```

3. **Animation Stop Delays**:
   ```bash
   stop_signal_animation
   # Small delay to ensure animation is fully cleared
   sleep 0.1
   ```

4. **Enhanced Cleanup**:
   ```bash
   # Ensure line is cleared after animation stops
   printf "\r%*s\r" 80 ""
   ```

## Testing Results

**Before Fix**:
```
...ℹ Waiting for container 'nginx-app-container' to be ready (timeout: 60s)
```

**After Fix**:
```
ℹ Waiting for container 'nginx-app-container' to be ready (timeout: 60s)
```

## Lessons Learned

1. **Terminal Animation Timing**: Even small race conditions can cause visual artifacts
2. **Line Clearing Consistency**: Using fixed widths is more reliable than dynamic calculations
3. **Animation State Management**: Proper cleanup is essential for multi-step processes
4. **User Experience**: Clean output is crucial for professional tool appearance

## Future Considerations

- Consider implementing a more robust animation system with better state management
- Add animation debugging capabilities for troubleshooting similar issues
- Consider using a dedicated terminal library for complex animations
- Implement animation queuing to prevent overlapping animations

---

# Interactive Menu System for Generate Command

## Problem Statement
The generate command was limited to only working with YAML files, requiring users to have pre-existing YAML configurations. Users wanted the ability to:
1. Generate containers directly from existing Docker images
2. Use an interactive menu system for easier configuration
3. Preview docker run commands before execution
4. Configure various container options (ports, volumes, environment variables, etc.)

## Solution Approach

### 1. Interactive Menu System
Implemented a comprehensive menu-driven interface that guides users through container generation:

**Main Menu Options:**
- Select YAML file
- Select Docker image
- Build from Dockerfile
- Configure port mapping
- Configure volume mounting
- Configure environment variables
- Configure custom network
- Configure resource limits
- Build only (no run) - Show docker build command
- Generate container with current configuration
- Cancel

**Key Features:**
- **Multi-step Configuration**: Users can configure multiple options in any order
- **Clean Menu Interface**: Simple, uncluttered menu without real-time status display
- **Flexible Workflow**: Configure options first, then generate when ready
- **Final Summary**: Shows all selected parameters at the final build stage

### 2. Command-Line Interface Enhancement
Added new command-line flags to support direct image generation:
- `--image IMAGE_NAME`: Specify Docker image to use
- `--container-name NAME`: Specify container name

### 3. Configuration Options
Each submenu provides specific configuration options:

**Port Mapping Menu:**
- Web server (80:80)
- HTTPS (443:443)
- Database (3306:3306)
- Monitoring (8080:8080)
- Custom port mapping
- No port mapping

**Volume Mapping Menu:**
- No volume mapping
- Custom volume mapping

**Environment Variables Menu:**
- No environment variables
- Custom environment variables (KEY=value,KEY2=value2)

**Network Menu:**
- Use default bridge network
- Select from existing custom networks
- Create new network

**Resource Limits Menu:**
- No resource limits
- Memory limit only
- CPU limit only
- Both memory and CPU limits

### 4. Docker Command Preview
Implemented a preview system that shows the exact `docker run` command that will be executed:

```bash
docker run --name my-container -p 80:80 -v /host/path:/container/path -e KEY=value --network my-network --memory 512m --cpus 0.5 -d nginx:latest
```

### 5. Build-Only Mode
Added option to build Docker images without creating containers (emulates `--no-start` for both Dockerfile builds and existing images):

**Features:**
- **Dockerfile Build**: Shows `docker build` command preview and builds image without container creation
- **Image Preview**: Shows `docker run` command preview for existing images without container creation
- Provides helpful instructions for running the built/previewed image later
- Validates Dockerfile existence and build context
- Validates existing image availability

**Examples:**
```bash
# Dockerfile Build-Only:
# Select option 3 (Build from Dockerfile)
# Select option 9 (Build only - no run)
# Shows: docker build -f ./Dockerfile -t app-image:latest .
# Builds image and provides: docker run app-image:latest

# Image Preview-Only:
# Select option 2 (Select Docker image)
# Select option 9 (Build only - no run)
# Shows: docker run --name my-container -p 80:80 -d nginx:latest
# Provides command without creating container
```

## Implementation Details

### New Functions Added

1. **Menu System Functions** (in `lib/utils.sh`):
   - `show_generate_menu()`: Main menu display
   - `show_yaml_generation_menu()`: YAML file selection
   - `show_image_generation_menu()`: Docker image selection
   - `show_dockerfile_build_menu()`: Dockerfile selection
   - `show_port_mapping_menu()`: Port configuration
   - `show_volume_mapping_menu()`: Volume configuration
   - `show_environment_menu()`: Environment variables
   - `show_network_menu()`: Network configuration
   - `show_resource_menu()`: Resource limits
   - `get_container_name()`: Container name input
   - `build_docker_run_preview()`: Command preview generation
   - `build_docker_build_preview()`: Build command preview generation
   - `show_generation_confirmation()`: Final confirmation with preview
   - `show_build_confirmation()`: Dockerfile build-only confirmation with preview
   - `show_image_build_confirmation()`: Image build-only confirmation with preview

2. **Handler Functions** (in `docker-ops.sh`):
   - `handle_interactive_generate()`: Main interactive menu handler
   - `handle_image_generation()`: Image-based container generation
   - `handle_dockerfile_generation()`: Dockerfile-based container generation
   - `handle_build_only()`: Dockerfile build-only operation (no container creation)
   - `handle_image_build_only()`: Image build-only operation (no container creation)

3. **Helper Functions**:
   - `generate_container_name_from_image()`: Auto-generate container names

### Global Variables Added
```bash
IMAGE_NAME=""
CONTAINER_NAME_FROM_FLAG=""
PORT_MAPPING=""
VOLUME_MAPPING=""
ENV_VARS=""
NETWORK_NAME=""
RESOURCE_LIMITS=""
DOCKERFILE_PATH=""
BUILD_CONTEXT=""
BUILD_IMAGE_NAME=""
```

### Argument Parsing Updates
Added support for new command-line flags:
- `--image`: Specifies Docker image
- `--container-name`: Specifies container name

## Usage Examples

### Interactive Menu
```bash
./docker-ops.sh generate
./docker-ops.sh -g
```

**Multi-step Configuration Example:**
1. Select option 2 (Select Docker image)
2. Select option 4 (Configure port mapping) → Choose 80:80
3. Select option 5 (Configure volume mounting) → Set /tmp:/data
4. Select option 10 (Generate container with current configuration)
5. Enter container name and confirm

**Result**: Container generated with image, port mapping, and volume mounting

**Build-Only Examples:**
1. **Dockerfile Build**: Select option 3 (Build from Dockerfile) → Select option 9 (Build only - no run) → Confirm build
2. **Image Preview**: Select option 2 (Select Docker image) → Select option 9 (Build only - no run) → Confirm preview

**Results**: 
- Dockerfile: Image built without container creation
- Existing Image: Command preview shown without container creation

### Command-Line Usage
```bash
# Generate from existing image
./docker-ops.sh generate --image nginx:latest
./docker-ops.sh generate --image nginx:latest --container-name my-nginx

# Generate from YAML (existing functionality preserved)
./docker-ops.sh generate docker-compose.yml
./docker-ops.sh -g docker-compose.yml
```

## Testing Results

### Interactive Menu
- ✅ Main menu displays correctly (clean interface)
- ✅ All submenus work as expected
- ✅ Multi-step configuration works (configure options, then generate)
- ✅ Final summary shows all selected parameters clearly
- ✅ Option 8 (Generate container) is now functional
- ✅ User input validation works
- ✅ Configuration options are properly stored

### Command-Line Interface
- ✅ `--image` flag works correctly
- ✅ `--container-name` flag works correctly
- ✅ Image validation works (shows available images if image doesn't exist)
- ✅ Container generation from image works
- ✅ Existing YAML functionality preserved

### Preview System
- ✅ Docker run command preview shows correctly
- ✅ All configuration options are included in preview
- ✅ Confirmation prompt works

## Benefits

1. **User-Friendly**: Interactive menu makes container generation accessible to all users
2. **Flexible**: Supports both YAML and direct image generation with multi-step configuration
3. **Transparent**: Shows exact docker run command before execution
4. **Comprehensive**: Covers all major container configuration options
5. **Backward Compatible**: Existing YAML functionality unchanged
6. **Extensible**: Easy to add new configuration options
7. **Clean Interface**: Simple, uncluttered menu without distracting status displays
8. **Final Summary**: Clear display of all selected parameters at build time

## Future Enhancements

1. **Advanced Configuration**: Add more complex configuration options
2. **Template System**: Save and reuse common configurations
3. **Validation**: Enhanced input validation for all options
4. **Multi-Container**: Support for generating multiple containers at once
5. **Import/Export**: Save and load configuration profiles 

---

# Daily-Driver Readiness: Live Audit, Docs Reconciliation & Plan of Action (2026-11-27)

## Problem Statement

The goal is for `docker-ops.sh` to be the go-to tool for day-to-day Docker work (Homebrew distribution is secondary). After the May 2026 MVP-finalization chunks (0–5, 8), the smoke test was 11/11 green and the docs described a capable tool. The question was whether it is actually safe and usable every day, and what it would take to get there.

## Approach

1. **Live-Docker scenario testing, not just static checks.**
   - Every scenario ran against a real daemon, using throwaway `dopsx-*` containers and an isolated state directory (all four `DOCKER_OPS_*` paths redirected), so real state and containers were never touched.
   - Destructive commands (`nuke`, `cleanup all`, `cleanup --all`) were never executed. Their behaviour was established by running the real argument parser with nothing routed, and by reading the code.
   - The daemon was returned to its original empty state afterwards.
2. **Independent code reviews** of the YAML/generate/install path and of the lifecycle/cleanup path. Their claims were then reproduced live or spot-checked.
3. **Docs reconciliation:** all 28 docs, the README and the tests README were read and every behavioural claim checked against the code and the live results.
4. **Measured, not estimated:** start/stop/Ctrl-C timings, parallel-run state integrity, and per-command latency.

## Key Findings

The skeleton is sound (dispatch, logging, status panel, multi-target loops), but the core flows are not safe yet. 25 issues: 12 critical/high, 8 medium, 5 low.

**Wrong target or data loss:**
- `logs -f -n 100 web` parses as **nuke --force** (`-n` = nuke, `-f` = force, last operation wins): a whole-host wipe, volumes included, with no prompt.
- `cleanup <name>` removes the *last-used* container instead of the one named.
- `help -c` does the same, because short flags are parsed as operations before `help` sees them.
- `cleanup all` wipes the whole host with no confirmation.
- `reinstall` / `update` delete the container, then crash (`generate_from_yaml: command not found`). `install.sh` never loads `generate.sh`.
- Concurrent runs truncate `state.json` to **0 bytes** (5/5 trials), and the tool never recovers.
- The exit handler `kill -9`s any of your processes whose command line contains "animation".

**Core flows broken:**
- **Compose.** The Compose path re-implements Compose by slicing each service into `/tmp`:
  - Files without `version:` report success and create nothing.
  - Files without a top-level `volumes:` fail.
  - Relative bind mounts resolve to `/tmp`.
  - Services without `container_name` become unmanageable.
  - Every service gets its own per-day project, so services can't reach each other by name and named volumes are orphaned daily.
- **Lifecycle (measured).**
  - `start` blocks **65s** on a container that was up in under a second (no healthcheck means waiting out the full timeout).
  - Ctrl-C is ignored: it ran 59s more and exited 0.
  - `stop` on a SIGTERM-ignoring container took **61s**, exited 124, printed nothing, and left the container running.

**Root causes (five):**
1. Re-implementing Compose instead of delegating to it.
2. Identifying containers by guessed names.
3. `set -e` making the error-handling branches unreachable.
4. A racy JSON state file treated as the source of truth.
5. An argument parser that accepts conflicting operations.

**Why it went unnoticed:** smoke never creates a container, and the May review method (smoke + shellcheck + reading) can't see runtime behaviour.

## Current Behaviour vs Docs

- No user-facing doc currently matches the code. Of the 12 design notes, 7 are partly stale and 5 are historical or obsolete.
- **Harmful README advice:** "use `cleanup --all` to reset state" removes every tool-managed container. The README's own Compose example fails.
- **Wrong in readiness_timeout.md:** the precedence order. The CLI default (60) always wins, and the YAML value is looked up by the wrong key.
- **Getopts_Implementation.md:** its flag table is wrong letter by letter.
- **Undocumented hazard:** `help -c` deletes a container.
- **Chunk logs:** accurate as history, but about half the "now works" claims don't hold (install routing, multi-service generate, `--timeout`, readiness override, example paths).
- **Config file:** 5 of the 7 `config.json` keys are never read.

## Plan of Action (summary)

Make the tool a **thin, safe convenience layer over `docker` / `docker compose`**. Stay in Bash; delete more than you write. 7 phases, about 8–11 focused days, each gated by measurable acceptance criteria and a live-Docker scenario suite:

| Phase | Goal |
|---|---|
| 0 | Safety patch: nothing can destroy what you didn't name; Ctrl-C exits; atomic state; stop the stray `kill -9`; record baseline metrics |
| 1 | `tests/scenarios.sh` (live-Docker, isolated, label-scoped teardown), hermetic smoke, fix the harmful docs now |
| 2 | Re-core Compose at project level (`docker compose -f <abs> --project-directory <dir> -p <stable> up -d --wait`); identify containers by labels |
| 3 | Reliability: drop `set -e`, split stop vs wait timeouts, fail fast on crashed containers, TTY-aware output, daemon-free help |
| 4 | Daily ergonomics: `logs -f/-n/--since`, `exec`/`sh`, compact `ps`, `down`, label-scoped `prune`, `doctor`, completion |
| 5 | Docs consolidation: archive or merge stale docs; README generated from `help`; design docs |
| 6 | CI: shellcheck + smoke + scenarios on every PR |

## Where It Fits in an Organisation

| Environment | Fit |
|---|---|
| Local development | Good fit after phases 0–4 (one vocabulary across projects, quick status, onboarding, demos) |
| Shared dev hosts | Conditional: nuke disabled, bulk operations limited to tool-labelled resources |
| CI/CD | Conditional, thin use only (stack up / wait / down for dev–CI parity); plain `docker compose up --wait` is the dependency-free alternative |
| Production | Not recommended: no rolling updates or rollback, no secrets, RBAC or audit, local state, single host |
| Training | Good fit (interactive menu, readable status) |

**Pros:** zero-compile and readable; uniform verbs; a one-shot status panel; safety rails after Phase 0; low supply-chain surface.

**Cons:**
- Duplicates the Compose CLI for Compose-fluent teams.
- Bash at this size is hard to test.
- Per-user state isn't shareable.
- macOS dependencies (bash 4+, coreutils).
- The **non-standard "MIT with Attribution Requirement" license** needs legal review before any org rollout.

## Reusability

These are estimates over the ~12.5k code lines:

| Share | What happens to it |
|---|---|
| ~25% | Kept almost unchanged (logging, config, list/status/logs, print helpers, help text) |
| ~33% | Kept but reworked (routing, parser, container primitives, start/stop/cleanup, state getters) |
| ~30% | Replaced by roughly 720 new lines (generate/install/yaml_parser/tracing/animation/state I/O → Compose delegation, atomic state, `PS4` tracing) |
| ~11% | Frozen or deleted (interactive menu pending a decision; Linux-only sysinfo) |

The result is about 30% less code that does more. Reused outright: smoke, `ensure-docker.sh`, the chunk process, all 8 examples (6 need fixes), and the audit's isolated-state harness as the seed of the scenario suite.

## Helper Agents (designed, not yet created)

| Agent | Job |
|---|---|
| **comlog** | Commit/change log: Conventional Commits message (never commits), CHANGELOG entry, progress row; refuses to log a step whose test gate wasn't run |
| **doc-generator** | Design-first docs (draft before coding, as-built after), CLI reference generated from `help`, README claim→test map; replaces the Doxygen chunk |
| **notes-taker** | Single filing point for decisions, discoveries and deferrals (notes log, TECHNICAL_DEBT, ADRs); refreshes the resume highlights below at each phase exit, from measured results only |
| **qna-handler** | Answers grounded in code and docs with `file:line` evidence; separates documented from actual behaviour; flags drift; maintains a FAQ |

## Lessons Learned

1. **A green smoke test that never creates a container says nothing about a container tool.** Gate on scenarios that exercise the real daemon.
2. **Wrapping a mature CLI is cheaper and safer than re-implementing it.** Most of the Compose bugs disappear once the whole file goes to `docker compose`.
3. **`set -e` and "capture, then check `$?`" don't mix.** Pick one error model deliberately.
4. **Short flags that select operations are a foot-gun when they collide with the wrapped tool's idioms** (`-f`, `-n`).
5. **Docs drift fastest where a fact is copied.** File each deferral once and link to it everywhere else.
6. **Record user-run results in the chunk docs.** Every past iteration was triggered by a hands-on run, never by an automated check.

## Resume-ready Highlights

> Wording assumes you built the tool and directed this audit and plan; adjust it to how the work was actually split. Only completed work is stated as done. Planned outcomes are listed separately with blanks to fill from measured runs (plan §8.1). notes-taker refreshes this block at each phase exit.

### Direct (paste-ready bullets)

- **Built** `docker-ops-manager`, a modular Bash CLI (~15.5k lines, ~280 functions, 8 library + 8 operation modules) that wraps Docker and Docker Compose v2 with JSON state tracking (jq), YAML parsing (yq), structured logging and execution tracing.
- **Ran** a chunked MVP-hardening programme (6 audited work packages with per-chunk change logs). It eliminated 41 instances of a shell pattern that silently masked command failures, and cut visible static-analysis findings from 533 to 11 through targeted fixes plus a documented suppression policy.
- **Led** a live-Docker reliability audit that uncovered 25 defects, including 6 critical data-loss or wrong-target bugs, that a fully green smoke suite had missed. Each was quantified with reproducible scenarios: 65s start-up stalls, 61s silent stop failures, and state-file corruption in 5/5 concurrency trials.
- **Reconciled** 29 project documents against code and runtime behaviour, identified harmful or contradictory guidance, and produced a consolidation map (keep / update / merge / archive).
- **Authored** a 7-phase remediation plan with 11 measurable acceptance criteria, a code-reuse analysis (~58% retained, ~30% net size reduction targeted by delegating to Docker Compose), and an adoption assessment for development, CI/CD and production, including licensing risk.
- **Designed** an AI-assisted engineering workflow of four Claude Code subagents (change-log, design-doc generator, decision/notes logger, grounded Q&A), with guardrails: no git writes, no destructive Docker operations, evidence-only claims.

### Plain-language version

I built a command-line tool that makes everyday Docker work quicker: starting, stopping, inspecting and cleaning up the containers that run software projects. Before relying on it daily, I put it through realistic, hands-on tests instead of trusting its green test results. Those tests showed that a few ordinary-looking commands could delete the wrong things, that some operations stalled for a minute, and that much of its documentation no longer matched what it did. I measured each problem, traced it to five root causes, and wrote a phased plan to make the tool a small, safe layer over Docker's own tooling. That plan keeps over half the existing code and aims to shrink it by about a third. I also set out where such a tool belongs in an organisation (local development: yes; production: no), and designed a set of AI assistants to keep its change log, design docs, decision notes and Q&A accurate as the work proceeds.

### To fill in as phases land (from plan §8.1 "Achieved" only)

- Eliminated all __ commands able to remove unnamed resources without typed confirmation (from 4).
- Cut container start-up wait from 65s to __s, and worst-case stop from 61s to __s.
- Made concurrent runs safe: state corruption from 5/5 to __/5 trials.
- Re-cored Compose handling on `docker compose` project semantics: __/8 examples and __/6 Compose scenarios passing from any directory.
- Reduced code size from ~12.5k to __k lines while adding `logs -f`, `exec`, `ps`, `down`, `doctor` and shell completion.
- Added __ live-Docker scenario tests gating every PR in CI (from 0).

## References

- [`brittle-areas-27-11-26.md`](brittle-areas-27-11-26.md): the full live-audit report (25 issues, evidence, fixes).
- [`docs-reconciliation-27-11-26.md`](docs-reconciliation-27-11-26.md): per-command ground truth; README and every doc checked against it.
- [`DAILY_DRIVER_PLAN.md`](DAILY_DRIVER_PLAN.md): phases, acceptance criteria, metrics, organisational fit, reuse, agent definitions.

---

# How docker-ops.sh Works Today — Architecture & Runtime Walkthrough (2026-11-27)

## Problem Statement
A precise picture of how the tool behaves *as it stands* (before the DAILY_DRIVER_PLAN changes), so that later fixes, docs, and resume claims start from the real mechanics rather than from older design notes.

## Mental model
`docker-ops.sh` is a single Bash entry point that sources 8 library modules, parses arguments into a handful of globals, validates the environment (including a live Docker daemon), routes to a lazily-loaded operation module, and — on every exit — runs a cleanup handler that syncs a JSON state file with Docker. It talks to Docker by building command **strings** and running them through `timeout N bash -c "<cmd>"`. The whole script runs under `set -euo pipefail`.

## Lifecycle of one invocation

```
docker-ops.sh <args>
 │ set -euo pipefail
 │ source lib/{config,logging,state,yaml_parser,container_ops,utils,tracing,args_parser}.sh
 │ declare globals: OPERATION, CONTAINER_NAMES[], YAML_FILES[], FORCE=false, TIMEOUT=60, NO_START, ...
 │ trap cleanup_on_exit EXIT INT TERM
 ▼
main
 ├─ parse_arguments        one left-to-right while/case loop
 │    -h / -v → print & exit 0 (before anything else; the only daemon-free paths)
 │    operation flags (-g -i -U -r -R -s -S -c -l -n -e -L + long forms) → OPERATION = <op>  (last one wins)
 │    modifiers: -f, --no-start, --image, --container-name, -t N (validated), -y FILE, -d LEVEL (validated), -T, --all
 │    first bare word → OPERATION (if unset); then: generate → YAML_FILES, help → command name, else → CONTAINER_NAMES
 │    unknown -x / --xyz → error, exit 1
 ├─ initialize_system
 │    load_config: DOCKER_OPS_* env vars or defaults under $HOME/.config/docker-ops-manager; mkdir dirs
 │    init_config_file (config.json, mostly unread) · init_logging (daily log file) · init_tracing (if -T)
 │    init_state_file (state.json skeleton if missing)
 │    validate_config: docker CLI, `docker info` (daemon!), jq; yq → warning only; dirs writable → else exit 1
 ├─ validate_operation     whitelist of 23 verbs/aliases
 ├─ route_operation        case on OPERATION (below)
 └─ exit $?
      ▼
cleanup_on_exit (once, guarded)
   cleanup_animation   stop own dots process; ps|grep "animation" sweep with kill -9; rm /tmp signal files
   log "completed" · sync_state_with_docker · cleanup_temp_files (/tmp/docker_ops_* > 1 day) · cleanup_tracing
   NOTE: on INT/TERM this same handler runs and *returns*, so the script carries on.
```

## Routing
Most per-container verbs go through `handle_container_operation(op, module, single_fn, multi_fn)`:
1. `get_target_containers` → `CONTAINER_NAMES`, or `state.last_container` if none given; printed as words and word-split by the caller.
2. `source operations/<module>.sh` (lazy load).
3. One target → `single_fn name`; several → `multi_fn names…` (loops, counts successes, returns 1 on any failure).

| Verb (aliases) | Handler → module / function |
|---|---|
| `start` (`run`, `up`, `-r`) | start.sh `start_container_operation` |
| `stop` (`down`, `-s`) | stop.sh `stop_container_operation` (`--force` → `docker kill`) |
| `install` (`-i`), `reinstall`, `update` (`refresh`, `-U`) | install.sh `install_container` / `reinstall_container` / `update_container` |
| `status` (`state`, `-S`) | no names → `docker ps -a` table; names → status.sh `show_container_status` |
| `logs` (`-L`) | no names → last container; logs.sh `show_container_logs` |
| `restart` (`-R`) | own loop in docker-ops.sh → `restart_container` (no module) |
| `cleanup` (`clean`, `delete`, `remove`, `-c`) | own branching: `--all` → state-managed; `all` → full wipe; ≥2 names → each; **otherwise → last_container** |
| `nuke` (`-n`) | cleanup.sh `nuke_docker_system` (prompt unless `--force`) → full wipe |
| `list` (`-l`) | list.sh by resource type (containers/images/projects/volumes/networks/running/all), table only |
| `env` / `config` (`-e`) | `handle_env` (paths, env vars, existence checks) |
| `generate` (`-g`) | `handle_generate` (next section) |
| `help [cmd]` | `print_help` / `print_command_help` |

## The Docker layer (`lib/container_ops.sh`)
- **`execute_docker_command op name "cmd" [timeout=60]`** — logs the command, runs `timeout $t bash -c "$cmd"` capturing stdout+stderr, logs the result, echoes output, returns the exit code. Every lifecycle primitive goes through it.
- **Existence / state probes:** `container_exists` (exact match on `docker ps -a` names, then an *untyped* `docker inspect` fallback), `container_is_running` (`docker ps` names), `get_container_id`/`get_container_image` (`docker ps` table + awk).
- **Primitives:** `start_container`, `stop_container` (`docker stop -t $TIMEOUT`), `remove_container` (stop, `docker rm [-f]`, drop state), `restart_container`, `create_container` (`docker pull` then the given `docker run`). Each updates state on success (`update_container_status`, `set_last_container`, `set_last_operation`).
- **`wait_for_container_ready name timeout yaml`** — starts a background dots animation, then once a second runs `docker inspect -f '{{.State.Health.Status}}'`; returns 0 only on `healthy`. At timeout: running+no healthcheck → "ready, but no provision for health check" (0); running+unhealthy → warning (1); not running → error (1).
- **`_compose_bin`** — `$DOCKER_OPS_COMPOSE_BIN`, else `docker compose`, else `docker-compose`.

## Verb walkthroughs
- **start** — exists? (no → error) · already running? (→ show status panel, done) · `docker start` · `wait_for_container_ready "$TIMEOUT"` · show status panel.
- **stop** — exists? · not running → "already stopped" · `--force` → `docker kill` · else `docker stop -t $TIMEOUT` (60 by default) inside the 60s `timeout` wrapper · state status `stopped`.
- **status** — panel: name/ID/image/status/created/ports (inspect), `docker stats --no-stream`, health, the state record (status, last op, time), last 10 log lines.
- **logs** — `docker logs --tail 50` through `execute_docker_command` (buffered, merged streams); multi-target reads `DOCKER_OPS_LOG_LINES`.
- **cleanup `<names>`** — per name: exists? (missing counts as success) · stop if running · `docker rm` with retries · remove from state. **`--all`**: same for every key in `state.operations`. **`all` / nuke**: stop all → `rm -f` all containers → `rmi -f` all images → `volume rm -f` all volumes → remove custom networks → `system prune -af --volumes` → clear state.
- **generate** —
  - *no args* → 11-option interactive menu (YAML / image / Dockerfile, ports, volumes, env, network, limits, build-only, preview + confirm).
  - *`--image`* → build a `docker run -d …` string and `eval` it (not recorded in state).
  - *YAML* → check files exist → `detect_yaml_type` (`version:`+`services:` or a docker-compose filename → compose; stack heuristics; else "custom") → `extract_container_names` (compose: service keys via yq; custom: image basenames via grep) → one service → `generate_from_yaml`, several → `generate_all_from_yaml` loop.
  - *`generate_from_yaml` (compose)* → resolve the container name (`container_name:` or the service key) · existing container? (`--force` → remove, 3 tries; else error) · write `/tmp/compose_*.yml` = `version` + `name: project-<svc>-DD-MM-YY` + that one service (yq slice) + top-level `volumes` · `<compose> -f <tmp> up -d` (or `create` with `--no-start`) · record state (`GENERATE`, yaml path as typed, container id, status) · `wait_for_container_ready` · 4 progress steps that each sleep ~1.2s.
  - *custom* → assemble `docker run` from extracted image/ports/env/volumes → `create_container`.
- **install / reinstall / update** — read the state record → `yaml_source` → call `generate_from_yaml` (reinstall removes the container first; update removes container then tries `docker rmi`). `install.sh` never sources `generate.sh`, so this call currently fails with "command not found".

## State model (`~/.config/docker-ops-manager/state.json`)
```json
{ "config": {"log_level": "...", "log_rotation_days": 7, "max_container_history": 10},
  "state":  { "last_container": "...", "last_operation": "START", "last_yaml_file": "...",
              "container_history": ["most-recent", "..."],
              "operations": { "<name>": { "last_operation": "GENERATE", "last_operation_time": "ISO-8601",
                                          "yaml_source": "<as typed>", "container_id": "...", "status": "running|stopped|exited|created|removed|unknown" } } } }
```
- Every write = a `jq` filter with values interpolated into it → `state.json.tmp` → `mv` (fixed tmp name, no lock).
- `last_container` is the default target for start/stop/status/logs/restart/cleanup and is updated by start/stop/restart/create — including on containers the tool did not create.
- The exit-time sync walks `operations`, substring-greps `docker ps -a`, and rewrites status/id/timestamp for every record on every invocation.

## Logging, tracing, output
- **Log file:** `logs/docker_ops_YYYY-MM-DD.log`, format `[ts] [LEVEL] [OP] [container] - message`; ERROR/WARN lines are also echoed to stderr.
- **Tracing (`-T`):** `logs/docker_ops_trace_YYYY-MM-DD.log`, only for functions that call `trace_enter`/`trace_exit`; durations via `date +%s.%N` + `bc` (a literal `N` on macOS).
- **Console:** `print_*` helpers write coloured text to **stdout**; colours and animation are emitted even when output is piped.

## Error / exit-code model
- Global `set -euo pipefail`. In a plain call chain, the first failing `x=$(cmd)` ends the script immediately (exit code preserved, but the following error-message branch never runs — the user sees only the stderr log line).
- Inside `if` / `&&` / `||` (e.g., the multi-target loops) errexit is suspended, so the same failure prints the friendly message and the loop continues. Single-target and multi-target runs therefore report the same failure differently.
- `main` exits with `route_operation`'s status.

## Five mechanics that explain most surprising behaviour
1. **Last operation flag wins** in the parser — `-f`/`-n` are force/nuke, and `help -c` becomes `clean`.
2. **`TIMEOUT=60` is always set** — it is both the readiness wait and the `docker stop` grace, inside a 60s `timeout` wrapper.
3. **Readiness only short-circuits on `healthy`** — anything without a healthcheck waits the full timeout.
4. **Compose is re-implemented per service in `/tmp`** — relative paths, project names, networks, and container names all follow from that.
5. **State is a racy, name-keyed JSON file treated as truth**, rewritten on every exit; `last_container` silently becomes the default target.
