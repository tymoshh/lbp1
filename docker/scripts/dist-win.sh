#!/usr/bin/env bash
# Host wrapper: cross-build the drop-in Windows package into ./dist/win/.
# The project builds VULKAN ONLY (default, lbp1:win-builder-vk); the legacy
# D3D12 package is opt-in (LBP_RSX_BACKEND=d3d12 -> ./dist/win-d3d12/). Reproduces the lift
# (always fresh unless LBP_DIST_REUSE=1), Windows build and package inside the
# selected win-builder image using the lbp snapshot of ps3recomp archived from
# $LBP_PS3RECOMP_REF (default origin/lbp); submodules are never modified.
#
# Builds run in a RAM work tree (tmpfs /tmp inside the container); the host
# checks free RAM first and aborts rather than falling back to disk. Knobs:
# LBP_TMPFS (default 1, 0 = on disk), LBP_TMPFS_SIZE (default 4g),
# BUILD_JOBS (default 10), LBP_DIST_REUSE (default 0; 1 reuses a previous lift,
# not reproducible), LBP_SPU_PROBES (default 0 = compile the per-LS-access SPU
# diagnostic probes out of the lifted SPU TUs; 1 = keep them in lifted code).
# Images are built with --no-cache and ccache is disabled.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

RSX_BACKEND=${LBP_RSX_BACKEND:-vulkan}
case "$RSX_BACKEND" in
  d3d12)   # legacy/parked: opt-in only (LBP_RSX_BACKEND=d3d12)
    WIN_SERVICE=win-builder
    OUT_PKG_NAME=dist-win-d3d12
    DIST_SUBDIR=win-d3d12
    ;;
  vulkan)  # the default and only supported package: ./dist/win
    WIN_SERVICE=win-builder-vk
    OUT_PKG_NAME=dist-win
    DIST_SUBDIR=win
    ;;
  *)
    echo "ERROR: LBP_RSX_BACKEND must be d3d12 or vulkan (got '$RSX_BACKEND')" >&2
    exit 1
    ;;
esac

require_image "$WIN_SERVICE"
prepare_out

# Guarded rm -rf: only paths strictly inside an allowed root.
safe_rm_rf_under() {
  local base="$1" target="$2" rb rt
  [ -n "$base" ] || { echo "ERROR: refusing rm -rf: empty allowed root" >&2; exit 1; }
  [ -n "$target" ] || { echo "ERROR: refusing rm -rf: empty path" >&2; exit 1; }
  rb=$(readlink -m -- "$base")
  rt=$(readlink -m -- "$target")
  case "$rb" in ""|"/"|"."|"..") echo "ERROR: refusing rm -rf: unsafe allowed root '$base'" >&2; exit 1;; esac
  case "$rt" in ""|"/"|"."|"..") echo "ERROR: refusing rm -rf: unsafe path '$target'" >&2; exit 1;; esac
  [ "$rt" != "$rb" ] || { echo "ERROR: refusing rm -rf '$rt': equals allowed root '$rb'" >&2; exit 1; }
  case "$rt" in
    "$rb"/*) ;;
    *) echo "ERROR: refusing rm -rf '$rt': not under allowed root '$rb'" >&2; exit 1;;
  esac
  rm -rf -- "$rt"
}

# LBP_DIST_PKG is a CONTAINER path (must be under /out, the bind mount of ./out).
CONT_PKG="${LBP_DIST_PKG:-/out/$OUT_PKG_NAME}"
case "$CONT_PKG" in
  /out/?*) OUT_PKG="$ROOT_DIR/out/${CONT_PKG#/out/}" ;;
  *) echo "ERROR: LBP_DIST_PKG must be a container path under /out (got '$CONT_PKG')" >&2; exit 1 ;;
esac

run_args=()
run_args+=(-e "LBP_RSX_BACKEND=$RSX_BACKEND")
run_args+=(-e "LBP_DIST_PKG=$CONT_PKG")
for var in \
    LBP_PS3RECOMP_REF LBP_DIST_REUSE LBP_FORCE_LIFT BUILD_JOBS \
    LBP_SPU_PROBES LBP_FN_PROBES LBP_JOBMOD_INLINE_HOPS LBP_FMOD_INLINE_HOPS \
    LBP_SPU_BLOCK_REGS LBP_AVX2 \
    LBP_PM_INLINE_HOPS \
    LBP_SPU_FAST_LOOPS \
    LBP_CODE_END LBP_CHUNKS LBP_PM_WWS_VA LBP_PM_WWS_LEN LBP_PM_WWS_LS \
    LBP_VOICE_JOBS \
    LBP_SPU_FP_RZ \
    LBP_WIN_TOOLCHAIN LBP_PATCHES LBP_DIST_SRC LBP_DIST_STAGE \
    LBP_WORK LBP_OUT PS3_DISC PYTHON PS3RECOMP_SRC; do
  if [ -n "${!var:-}" ]; then
    run_args+=(-e "$var=${!var}")
  fi
done

mkdir -p "$ROOT_DIR/out"
build_container_run "$WIN_SERVICE" "${run_args[@]}" -- \
  bash /work/docker/scripts/container/dist-win.sh
[ "${LBP_DRY_RUN:-0}" = "1" ] && exit 0

if [ ! -f "$OUT_PKG/LittleBigRecomp.exe" ]; then
  echo "ERROR: container did not produce ${OUT_PKG#$ROOT_DIR/}/LittleBigRecomp.exe" >&2
  exit 1
fi
safe_rm_rf_under "$ROOT_DIR/dist" "$ROOT_DIR/dist/$DIST_SUBDIR"
mkdir -p "$ROOT_DIR/dist"
cp -a "$OUT_PKG" "$ROOT_DIR/dist/$DIST_SUBDIR"
echo "==> Windows $RSX_BACKEND package ready in $ROOT_DIR/dist/$DIST_SUBDIR"
ls -l "$ROOT_DIR/dist/$DIST_SUBDIR"
