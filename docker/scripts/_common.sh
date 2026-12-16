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

# ---------------------------------------------------------------------------
# Build knobs (documented in docker/README.md)
# ---------------------------------------------------------------------------
# LBP_TMPFS=1 (default): builds stage their work trees (ps3recomp snapshot,
#   LittleBigRecomp copy, lifted tree, CMake build dir + objects) on a tmpfs
#   mounted at /tmp inside the container and copy only the package and logs
#   back to /out. LBP_TMPFS=0 is the explicit opt-out (old on-disk behaviour);
#   there is no silent fallback.
# LBP_TMPFS_SIZE: size of that tmpfs (default 10g). Must hold the work tree;
#   BUILD_JOBS compilers run inside it.
# BUILD_JOBS: parallel compile jobs (default 8, unchanged). The RAM guard
#   below reserves 2.2 GB per job on top of the tmpfs size.
# LBP_DIST_REUSE=1: opt-in reuse of a previous lift (not reproducible; see
#   docker/scripts/container/dist-win.sh). Off by default: every build lifts
#   fresh in its own work tree.
export LBP_TMPFS="${LBP_TMPFS:-1}"
export LBP_TMPFS_SIZE="${LBP_TMPFS_SIZE:-10g}"
export BUILD_JOBS="${BUILD_JOBS:-8}"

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
  docker compose -f docker/compose.yml --profile $profile build --no-cache $service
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

# ---------------------------------------------------------------------------
# RAM (tmpfs) build support
# ---------------------------------------------------------------------------
# No ccache anywhere: builds are reproducible and must not be served from a
# cache. Images may still contain a ccache binary (built before this policy),
# so every build container gets CCACHE_DISABLE=1 as well.
export CCACHE_DISABLE=1

# size_to_bytes "10g" -> 10737418240 (also accepts k/m/g, plain bytes).
size_to_bytes() {
  local s="${1:-}" n unit
  case "$s" in
    *[kK]) n="${s%?}"; unit=1024 ;;
    *[mM]) n="${s%?}"; unit=$((1024 * 1024)) ;;
    *[gG]) n="${s%?}"; unit=$((1024 * 1024 * 1024)) ;;
    '') return 1 ;;
    *[!0-9]*) return 1 ;;
    *) n="$s"; unit=1 ;;
  esac
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  echo $((n * unit))
}

# mem_available_bytes -> MemAvailable in bytes, or non-zero when the host has
# no /proc/meminfo (macOS/Windows Docker Desktop): the guard is then skipped
# with a notice, never silently replaced by a guess.
mem_available_bytes() {
  local f="${LBP_MEMINFO_FILE:-/proc/meminfo}" avail
  [ -r "$f" ] || return 1
  avail="$(awk '/^MemAvailable:/ { printf "%.0f\n", $2 * 1024; exit }' "$f")"
  case "$avail" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$avail"
}

# Bytes a tmpfs build needs: the RAM work tree plus a generous per-job
# allowance for the compilers (lifted C++ is heavy: ~2.2 GB/job).
build_memory_limit_bytes() {
  local tmpfs jobs
  tmpfs="$(size_to_bytes "$LBP_TMPFS_SIZE")" || tmpfs=$((10 * 1024 * 1024 * 1024))
  jobs="${BUILD_JOBS:-8}"
  case "$jobs" in ''|*[!0-9]*) jobs=8 ;; esac
  echo $((tmpfs + jobs * 2200 * 1024 * 1024))
}

# check_build_memory SERVICE: refuse to start a RAM build that cannot fit in
# the host's free RAM. Aborts with instructions; NEVER falls back to disk.
check_build_memory() {
  local service="${1:-build}" avail need need_mb avail_mb jobs
  if [ "${LBP_DRY_RUN:-0}" = "1" ]; then return 0; fi
  [ "$LBP_TMPFS" = "1" ] || return 0
  jobs="${BUILD_JOBS:-8}"
  case "$jobs" in ''|*[!0-9]*) jobs=8 ;; esac
  if ! avail="$(mem_available_bytes)"; then
    printf 'NOTE: %s not readable; skipping the RAM guard for the %s tmpfs build. Make sure this host has free RAM for a %s tmpfs plus %s compile job(s).\n' \
      "${LBP_MEMINFO_FILE:-/proc/meminfo}" "$LBP_TMPFS_SIZE" "$LBP_TMPFS_SIZE" "$jobs" >&2
    return 0
  fi
  need="$(build_memory_limit_bytes)"
  case "$avail" in ''|*[!0-9]*) avail=0 ;; esac
  if [ "$avail" -lt "$need" ]; then
    avail_mb=$((avail / 1048576))
    need_mb=$((need / 1048576))
    cat >&2 <<EOF
ERROR: not enough free RAM to start the $service RAM build (refusing to run;
       there is no automatic fallback to disk).
  host MemAvailable: ${avail_mb} MB
  needed:            ${need_mb} MB = tmpfs ${LBP_TMPFS_SIZE} + ${jobs} job(s) x 2200 MB
Lower the job count (e.g. BUILD_JOBS=4), lower the RAM work tree
(e.g. LBP_TMPFS_SIZE=6g), or opt out explicitly with LBP_TMPFS=0 (build on
disk, slower). See docker/README.md.
EOF
    exit 1
  fi
}

# Per-service cpus/memory defaults, mirroring docker/compose.yml.
service_limits() {
  case "${1:-}" in
    tools)             printf '%s %s\n' "${TOOLS_CPUS:-4}" "${TOOLS_MEM:-8g}" ;;
    win-builder)       printf '%s %s\n' "${WIN_BUILDER_CPUS:-8}" "${WIN_BUILDER_MEM:-16g}" ;;
    win-builder-vk)    printf '%s %s\n' "${WIN_BUILDER_VK_CPUS:-8}" "${WIN_BUILDER_VK_MEM:-16g}" ;;
    win-builder-mingw) printf '%s %s\n' "${WIN_BUILDER_MINGW_CPUS:-8}" "${WIN_BUILDER_MINGW_MEM:-16g}" ;;
    linux-vk)          printf '%s %s\n' "${LINUX_VK_CPUS:-4}" "${LINUX_VK_MEM:-8g}" ;;
    wine-runner)       printf '%s %s\n' "${WINE_RUNNER_CPUS:-4}" "${WINE_RUNNER_MEM:-8g}" ;;
    *) return 1 ;;
  esac
}

# build_container_run SERVICE [docker run flags...] -- COMMAND...
#
# Runs a BUILD container as an explicit `docker run` instead of
# `docker compose run`, because compose run has no --tmpfs flag and the RAM
# build must be opt-out-able (LBP_TMPFS=0). The user, mounts, environment and
# resource limits mirror the service in docker/compose.yml; keep them in sync.
# LBP_DRY_RUN=1 prints the exact command line instead of running it.
build_container_run() {
  local service="${1:-}" a
  shift || true
  local extra=() cmd=() sep=0
  for a in "$@"; do
    if [ "$sep" = "0" ] && [ "$a" = "--" ]; then sep=1; continue; fi
    if [ "$sep" = "1" ]; then cmd+=("$a"); else extra+=("$a"); fi
  done
  if [ -z "$service" ] || [ ${#cmd[@]} -eq 0 ]; then
    echo "ERROR: usage: build_container_run <service> [docker run flags...] -- <command...>" >&2
    exit 2
  fi

  require_image "$service"
  prepare_out
  check_build_memory "$service"

  local cpus mem
  read -r cpus mem <<< "$(service_limits "$service")"

  # NOTE: no -T here: `docker run` has no --no-tty flag (that is `docker
  # compose run`); docker run simply does not allocate a TTY without -t.
  local args=(run --rm --pull never)
  args+=(--user "$UID:$GID" --workdir /work)
  args+=(--security-opt label=disable --init)
  args+=(--cpus "$cpus")
  if [ "$LBP_TMPFS" = "1" ]; then
    args+=(--tmpfs "/tmp:exec,mode=1777,size=$LBP_TMPFS_SIZE")
    # tmpfs pages are charged to the container cgroup, so the memory limit
    # must fit the whole RAM work tree plus the compilers (same formula as
    # the host guard).
    args+=(--memory "$(build_memory_limit_bytes)")
    args+=(-e "LBP_TMPFS=1" -e "LBP_TMPFS_SIZE=$LBP_TMPFS_SIZE")
  else
    args+=(--memory "$mem")
    args+=(-e "LBP_TMPFS=0")
  fi
  args+=(-e HOME=/tmp -e PYTHONUNBUFFERED=1 -e CCACHE_DISABLE=1)
  args+=(-e "PS3_DISC=/disc" -e "PS3RECOMP_DIR=/work/ps3recomp")
  args+=(-v "$ROOT_DIR:/work"
         -v "$ROOT_DIR/lbp1disc:/disc:ro"
         -v "$ROOT_DIR/lbp1.iso:/iso/lbp1.iso:ro"
         -v "$ROOT_DIR/out:/out")
  if [ "$service" = "linux-vk" ]; then
    args+=(-e "PS3_ISO=/iso/lbp1.iso" -e "PS3_VFS_ROOT=/work/out/hdd"
           -e "PS3_DEV_FLASH=/config/rpcs3/dev_flash" -e "SPU_INTERP_UNLIFTED=1"
           -e "PS3_NET_SOCKETS=1" -e "XDG_CONFIG_HOME=/config")
    args+=(-v "lbp1-rpcs3-config:/config")
  fi
  args+=("${extra[@]}")

  if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
    printf 'DRY RUN:'
    printf ' %q' docker "${args[@]}" "lbp1:$service" "${cmd[@]}"
    printf '\n'
    return 0
  fi
  docker "${args[@]}" "lbp1:$service" "${cmd[@]}"
}

# Validate the build knobs up front (fail loudly, never guess).
case "$LBP_TMPFS" in
  1|0) ;;
  *) echo "ERROR: LBP_TMPFS must be 1 or 0 (got '$LBP_TMPFS')" >&2; exit 1 ;;
esac
size_to_bytes "$LBP_TMPFS_SIZE" >/dev/null || {
  echo "ERROR: LBP_TMPFS_SIZE '$LBP_TMPFS_SIZE' is not a size (use e.g. 6g, 5120m)" >&2
  exit 1
}
case "$BUILD_JOBS" in
  ''|*[!0-9]*|0) echo "ERROR: BUILD_JOBS must be a positive integer (got '$BUILD_JOBS')" >&2; exit 1 ;;
esac
