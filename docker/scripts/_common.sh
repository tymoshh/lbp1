#!/usr/bin/env bash
# Shared helpers for the lbp1 Docker orchestration scripts.
# Source this file after `set -euo pipefail`.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCKER_DIR="$(cd "$_SCRIPT_DIR/.." && pwd)"
ROOT_DIR="$(cd "$DOCKER_DIR/.." && pwd)"
COMPOSE_FILE="$DOCKER_DIR/compose.yml"

# Compose interpolates ${UID:-1000}:${GID:-1000}. In bash UID is a readonly
# shell variable; `export UID` exports the real value without assigning.
export UID
export GID="$(id -g)"

known_services() {
  printf '%s\n' tools ghidra win-builder win-builder-vk win-builder-mingw linux-vk wine-runner rpcs3 switch-dev
}

service_profile() {
  case "${1:-}" in
    tools|ghidra)              echo static ;;
    win-builder|win-builder-vk|wine-runner) echo windows ;;
    win-builder-mingw)         echo windows-fallback ;;
    linux-vk)                  echo linux ;;
    rpcs3)                     echo oracle ;;
    switch-dev)                echo phaseB ;;
    *) return 1 ;;
  esac
}

# compose_p PROFILE ARGS...  -> docker compose with this repo's compose file.
compose_p() {
  local profile="$1"
  shift
  docker compose -f "$COMPOSE_FILE" --profile "$profile" "$@"
}

require_image() {
  local service="$1"
  local image="lbp1:$service"
  if docker image inspect "$image" >/dev/null 2>&1; then
    return 0
  fi
  local profile
  if profile="$(service_profile "$service" 2>/dev/null)"; then
    cat >&2 <<EOF
ERROR: Docker image $image is missing.
Build it first:
  make image-$service
  # or:
  docker compose -f docker/compose.yml --profile $profile build $service
EOF
  else
    cat >&2 <<EOF
ERROR: unknown image/service '$service'.
Known services: $(known_services | tr '\n' ' ')
Run 'make help' for targets.
EOF
  fi
  exit 1
}

# Bind-mount source ../out must exist and be owned by the host user before the
# container starts; otherwise Docker creates it as root on the host.
prepare_out() {
  mkdir -p "$ROOT_DIR/out"
}

# Named volume lbp1-ccache starts root-owned. Make its top-level directory
# writable by the host UID (only the directory itself, not recursively, so
# repeated calls are cheap). Best-effort: images that pre-create /ccache
# writable already work without this.
ensure_ccache_volume() {
  local service="$1"
  local profile
  profile="$(service_profile "$service")"
  prepare_out
  compose_p "$profile" run --rm -T --pull never --no-deps --user 0:0 \
    --entrypoint /bin/sh "$service" \
    -c 'mkdir -p /ccache && chown "$1:$2" /ccache' _ "$UID" "$GID" \
    >/dev/null 2>&1 || true
}

