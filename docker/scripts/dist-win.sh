#!/usr/bin/env bash
# Host wrapper: cross-build the drop-in Windows package into ./dist/win/
# (D3D12 default), ./dist/win-d3d12/ (same build) or ./dist/win-vulkan/
# (LBP_RSX_BACKEND=vulkan, built in lbp1:win-builder-vk). Reproduces the lift
# (if missing or its marker is stale), Windows build and package inside the
# selected win-builder image using the lbp snapshot of ps3recomp archived from
# $LBP_PS3RECOMP_REF (default origin/lbp); submodules are never modified.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

RSX_BACKEND=${LBP_RSX_BACKEND:-d3d12}
if [ -z "${LBP_RSX_BACKEND:-}" ] && [ "${LBP_VULKAN:-0}" = "1" ]; then
  RSX_BACKEND=vulkan
fi
case "$RSX_BACKEND" in
  d3d12)
    WIN_SERVICE=win-builder
    OUT_PKG_NAME=dist-win
    DIST_SUBDIR=win
    ;;
  vulkan)
    WIN_SERVICE=win-builder-vk
    OUT_PKG_NAME=dist-win-vulkan
    DIST_SUBDIR=win-vulkan
    ;;
  *)
    echo "ERROR: LBP_RSX_BACKEND must be d3d12 or vulkan (got '$RSX_BACKEND')" >&2
    exit 1
    ;;
esac

require_image "$WIN_SERVICE"
prepare_out
ensure_ccache_volume "$WIN_SERVICE"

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

OUT_PKG="${LBP_DIST_PKG:-$ROOT_DIR/out/$OUT_PKG_NAME}"

run_args=(run --rm -T --pull never)
run_args+=(-e "LBP_RSX_BACKEND=$RSX_BACKEND")
run_args+=(-e "LBP_DIST_PKG=$OUT_PKG")
for var in \
    LBP_PS3RECOMP_REF LBP_DIST_REUSE LBP_FORCE_LIFT BUILD_JOBS \
    LBP_CODE_END LBP_CHUNKS LBP_PM_WWS_VA LBP_PM_WWS_LEN LBP_PM_WWS_LS \
    LBP_VOICE_JOBS \
    LBP_WIN_TOOLCHAIN LBP_PATCHES LBP_DIST_SRC LBP_DIST_STAGE \
    LBP_WORK LBP_OUT PS3_DISC PYTHON PS3RECOMP_SRC; do
  if [ -n "${!var:-}" ]; then
    run_args+=(-e "$var=${!var}")
  fi
done

mkdir -p "$ROOT_DIR/out"
compose_p windows "${run_args[@]}" "$WIN_SERVICE" bash /work/docker/scripts/container/dist-win.sh

if [ ! -f "$OUT_PKG/LittleBigRecomp.exe" ]; then
  echo "ERROR: container did not produce ${OUT_PKG#$ROOT_DIR/}/LittleBigRecomp.exe" >&2
  exit 1
fi
if [ "$RSX_BACKEND" = "vulkan" ]; then
  safe_rm_rf_under "$ROOT_DIR/dist" "$ROOT_DIR/dist/$DIST_SUBDIR"
  mkdir -p "$ROOT_DIR/dist"
  cp -a "$OUT_PKG" "$ROOT_DIR/dist/$DIST_SUBDIR"
  echo "==> Windows Vulkan package ready in $ROOT_DIR/dist/$DIST_SUBDIR"
  ls -l "$ROOT_DIR/dist/$DIST_SUBDIR"
else
  safe_rm_rf_under "$ROOT_DIR/dist" "$ROOT_DIR/dist/$DIST_SUBDIR"
  safe_rm_rf_under "$ROOT_DIR/dist" "$ROOT_DIR/dist/win-d3d12"
  mkdir -p "$ROOT_DIR/dist"
  cp -a "$OUT_PKG" "$ROOT_DIR/dist/$DIST_SUBDIR"
  cp -a "$OUT_PKG" "$ROOT_DIR/dist/win-d3d12"
  echo "==> Windows D3D12 package ready in $ROOT_DIR/dist/$DIST_SUBDIR (also dist/win-d3d12)"
  ls -l "$ROOT_DIR/dist/$DIST_SUBDIR"
fi
