#!/usr/bin/env bash
# Remove generated build/lift artefacts from the host. Never touches game data
# (lbp1.iso, lbp1disc/, game/, disc/, dev_flash/) or tracked files.
# hdd/ and vfs/ under the host repo root and LittleBigRecomp/ are generated
# runtime roots and are intentionally cleaned (guest install/cache/save data).
# Optional: CLEAN_VOLUMES=1 removes lbp1-rpcs3-config and the LEGACY
#           lbp1-ccache volume (ccache is no longer used by builds; the volume
#           may still exist from older images and is removed if present);
#           CLEAN_IMAGES=1 removes lbp1:* images.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

paths=(
  "$ROOT_DIR/out"
  "$ROOT_DIR/analysis"
  "$ROOT_DIR/build"
  "$ROOT_DIR"/build-*
  "$ROOT_DIR/LittleBigRecomp/build"
  "$ROOT_DIR"/LittleBigRecomp/build-*
  "$ROOT_DIR/LittleBigRecomp/analysis"
  "$ROOT_DIR/LittleBigRecomp/src/recomp"
  "$ROOT_DIR/LittleBigRecomp/src/gen"
  "$ROOT_DIR/LittleBigRecomp/src/spu_gen"
  "$ROOT_DIR/LittleBigRecomp/hdd"
  "$ROOT_DIR/LittleBigRecomp/vfs"
  "$ROOT_DIR/LittleBigRecomp/spu_miss"
  "$ROOT_DIR/hdd"
  "$ROOT_DIR/vfs"
)

removed=0
for p in "${paths[@]}"; do
  if [ -e "$p" ]; then
    rm -rf -- "$p"
    removed=$((removed + 1))
  fi
done

for d in "$ROOT_DIR" "$ROOT_DIR/docker" "$ROOT_DIR/LittleBigRecomp" "$ROOT_DIR/ps3recomp"; do
  [ -d "$d" ] || continue
  while IFS= read -r -d '' pc; do
    rm -rf -- "$pc"
    removed=$((removed + 1))
  done < <(find "$d" -maxdepth 3 -type d -name __pycache__ -print0 2>/dev/null)
done

if [ "${CLEAN_VOLUMES:-0}" = "1" ]; then
  docker volume rm -f lbp1-ccache lbp1-rpcs3-config >/dev/null 2>&1 || true
  echo "clean: removed named volumes lbp1-rpcs3-config and legacy lbp1-ccache (if present)."
fi
if [ "${CLEAN_IMAGES:-0}" = "1" ]; then
  while IFS= read -r svc; do
    docker image rm -f "lbp1:$svc" >/dev/null 2>&1 || true
  done < <(known_services)
  echo "clean: removed lbp1:* images (if present)."
fi

echo "clean: removed $removed generated path(s) (out/, lifted trees, build dirs)."
echo "Game data (lbp1.iso, lbp1disc/, game/, disc/, dev_flash/) was left untouched."
