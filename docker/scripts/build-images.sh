#!/usr/bin/env bash
# Build one lbp1 image, or all Phase A images (`all`).
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

usage() {
  cat <<EOF
Usage: $(basename "$0") <service|all> [extra docker compose build args...]

Services: $(known_services | tr '\n' ' ')
  all   builds every Phase A image (everything except Phase B switch-dev)
EOF
}

build_one() {
  local service="$1"
  shift
  local profile
  profile="$(service_profile "$service")" || {
    echo "ERROR: unknown image '$service'." >&2
    usage >&2
    exit 2
  }

  if [ "$service" = "switch-dev" ]; then
    echo "NOTE: lbp1:switch-dev is PHASE B; building it explicitly is allowed but it is not part of 'make images'." >&2
  fi

  local args=("$@")
  if { [ "$service" = "win-builder" ] || [ "$service" = "win-builder-vk" ]; } && [ ${#args[@]} -eq 0 ]; then
    # user accepted the Microsoft CRT/SDK licence (consent recorded in PROJECT.md)
    # Kept in sync with docker/compose.yml (win-builder build.args).
    args=(--build-arg ACCEPT_MSVC_LICENSE=yes --build-arg TOOLCHAIN=xwin)
  fi

  local ctx="$service"
  case "$service" in
    win-builder|win-builder-vk|win-builder-mingw) ctx=win-builder ;;
  esac
  # Always a fresh image build: no layer cache, no ccache. Predictable images
  # matter more than rebuild speed here (see docker/README.md).
  echo "==> Building lbp1:$service (profile: $profile, context: docker/$ctx; --no-cache)"
  if [ ${#args[@]} -gt 0 ]; then
    compose_p "$profile" build --no-cache "${args[@]}" "$service"
  else
    compose_p "$profile" build --no-cache "$service"
  fi
}

if [ $# -lt 1 ]; then
  usage >&2
  exit 2
fi

name="$1"
shift

if [ "$name" = "all" ]; then
  # All Phase A images; switch-dev (profile phaseB) is deliberately excluded.
  for svc in tools ghidra win-builder win-builder-vk win-builder-mingw linux-vk wine-runner rpcs3; do
    build_one "$svc"
  done
else
  build_one "$name" "$@"
fi
