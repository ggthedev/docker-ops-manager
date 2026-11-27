#!/usr/bin/env bash
#
# ensure-docker.sh — make sure Docker is up and ready before running tests.
#
# Usage:
#   bash tests/ensure-docker.sh             # default: API liveness only
#   bash tests/ensure-docker.sh --strict    # also runs `docker run --rm hello-world`
#   source tests/ensure-docker.sh           # exposes ensure_docker() function
#
# Environment overrides:
#   DOCKER_WAIT_TIMEOUT   Seconds to wait for daemon (default 60).
#   DOCKER_WAIT_INTERVAL  Seconds between probes (default 2).
#   DOCKER_OPS_SKIP_WAKE  If "1", do not attempt to launch Docker — only probe.
#
# Exit codes:
#   0   Docker is ready (or was already).
#   1   Docker is not reachable after timeout.
#   2   Docker CLI not installed.

set -uo pipefail

_ed_log()  { printf '[ensure-docker] %s\n' "$*" >&2; }
_ed_warn() { printf '[ensure-docker] WARN: %s\n' "$*" >&2; }
_ed_err()  { printf '[ensure-docker] ERROR: %s\n' "$*" >&2; }

_ed_have_docker() { command -v docker >/dev/null 2>&1; }

# Engine reachable?
_ed_engine_ready() { docker info >/dev/null 2>&1; }

_ed_launch_engine() {
    if [[ "${DOCKER_OPS_SKIP_WAKE:-0}" == "1" ]]; then
        return 1
    fi
    case "$(uname -s)" in
        Darwin)
            if pgrep -x Docker >/dev/null 2>&1; then
                _ed_log "Docker.app is already running; waiting for engine to come up."
            else
                _ed_log "Launching Docker Desktop."
                open -a Docker >/dev/null 2>&1 || {
                    _ed_err "Failed to launch Docker Desktop via 'open -a Docker'."
                    return 1
                }
            fi
            ;;
        Linux)
            if command -v systemctl >/dev/null 2>&1; then
                _ed_log "Starting docker via systemctl."
                sudo systemctl start docker 2>/dev/null || {
                    _ed_warn "Could not start docker via sudo systemctl; daemon may need manual start."
                }
            else
                _ed_warn "No systemctl; cannot auto-start docker. Probing anyway."
            fi
            ;;
        *)
            _ed_warn "Unsupported platform $(uname -s); probing without launch."
            ;;
    esac
    return 0
}

_ed_wait_for_engine() {
    local timeout=${DOCKER_WAIT_TIMEOUT:-60}
    local interval=${DOCKER_WAIT_INTERVAL:-2}
    local elapsed=0

    while (( elapsed < timeout )); do
        if _ed_engine_ready; then
            return 0
        fi
        sleep "$interval"
        elapsed=$(( elapsed + interval ))
    done
    return 1
}

_ed_strict_probe() {
    _ed_log "Strict mode: running 'docker run --rm hello-world'."
    if docker run --rm hello-world >/dev/null 2>&1; then
        _ed_log "hello-world ran successfully."
        return 0
    fi
    _ed_err "hello-world failed to run — daemon API responds but cannot execute containers."
    return 1
}

ensure_docker() {
    local strict=0
    [[ "${1:-}" == "--strict" ]] && strict=1

    if ! _ed_have_docker; then
        _ed_err "'docker' CLI not found in PATH."
        return 2
    fi

    if _ed_engine_ready; then
        _ed_log "Docker engine already reachable."
    else
        _ed_log "Docker engine not reachable — attempting wake-up."
        _ed_launch_engine || true
        if ! _ed_wait_for_engine; then
            _ed_err "Docker engine did not become ready within ${DOCKER_WAIT_TIMEOUT:-60}s."
            return 1
        fi
        _ed_log "Docker engine is now reachable."
    fi

    if (( strict )); then
        _ed_strict_probe || return 1
    fi

    return 0
}

# When invoked as a script (not sourced), run ensure_docker with passed flag.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    ensure_docker "$@"
    exit $?
fi
