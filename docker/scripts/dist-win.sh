#!/usr/bin/env bash
# Host wrapper: cross-build the drop-in Windows package into ./dist/win/.
# Reproduces the lift (if missing or its marker is stale), Windows build and
# package inside lbp1:win-builder using the lbp snapshot of ps3recomp archived
# from $LBP_PS3RECOMP_REF (default origin/lbp); submodules are never modified.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image win-builder
prepare_out
ensure_ccache_volume win-builder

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

run_args=(run --rm -T --pull never)
for var in \
    LBP_PS3RECOMP_REF LBP_DIST_REUSE LBP_FORCE_LIFT BUILD_JOBS \
    LBP_CODE_END LBP_CHUNKS LBP_PM_WWS_VA LBP_PM_WWS_LEN LBP_PM_WWS_LS \
    LBP_VOICE_JOBS \
    LBP_WIN_TOOLCHAIN LBP_PATCHES LBP_DIST_SRC LBP_DIST_STAGE LBP_DIST_PKG \
    LBP_WORK LBP_OUT PS3_DISC PYTHON PS3RECOMP_SRC; do
  if [ -n "${!var:-}" ]; then
    run_args+=(-e "$var=${!var}")
  fi
done

mkdir -p "$ROOT_DIR/out"
compose_p windows "${run_args[@]}" win-builder bash /work/docker/scripts/container/dist-win.sh

if [ ! -f "$ROOT_DIR/out/dist-win/LittleBigRecomp.exe" ]; then
  echo "ERROR: container did not produce out/dist-win/LittleBigRecomp.exe" >&2
  exit 1
fi
safe_rm_rf_under "$ROOT_DIR/dist" "$ROOT_DIR/dist/win"
mkdir -p "$ROOT_DIR/dist"
cp -a "$ROOT_DIR/out/dist-win" "$ROOT_DIR/dist/win"
echo "==> Windows package ready in $ROOT_DIR/dist/win"
ls -l "$ROOT_DIR/dist/win"
