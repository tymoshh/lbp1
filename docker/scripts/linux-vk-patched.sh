#!/usr/bin/env bash
# Host wrapper for `make linux-vk-patched`: compile (and optionally test) the
# PATCHED ps3recomp tree from `make patch-check` with the Vulkan RSX backend
# inside lbp1:linux-vk (Mesa lavapipe, headless).
#
# Usage: make linux-vk-patched [MODE=full|compile] [BUILD_JOBS=3] [LBP_TMPFS=1]
#   MODE=full     (default) build the patched tree (runtime + tests) and run
#                 its ctest suite on lavapipe.
#   MODE=compile  compile-only gate: configure + build target ps3recomp_runtime
#                 from the patched tree (rsx_vulkan_backend.c, rsx_draw_engine.c
#                 and the rest of the Vulkan library); no tests, no ctest.
# Helper-container rules (PROJECT.md): at most 3 cpus, BUILD_JOBS defaults to 3,
# builds run under `nice -n 19` inside, and the RAM guard from _common.sh
# applies. The patched tree is mounted read-only at /work/ps3recomp.
# Patched-tree overrides (same as `make patch-check`): LBP_PS3RECOMP_SRC,
# LBP_LBR_SRC, LBP_PATCH_CHECK_TREE, LBP_PATCHES, LBP_DISTWIN_SH.
# LBP_DRY_RUN=1 prints the exact docker command and runs nothing.
set -euo pipefail

# Defaults for this helper container: 3 cpus (PROJECT.md helper limit) and
# BUILD_JOBS=3. Set BEFORE _common.sh, which only defaults BUILD_JOBS to 8
# when unset.
export LINUX_VK_CPUS="${LINUX_VK_CPUS:-3}"
export BUILD_JOBS="${BUILD_JOBS:-3}"

# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"
# shellcheck source=docker/scripts/patchstack-lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/patchstack-lib.sh"

# Helper containers are limited to 3 cpus or less (PROJECT.md). Lower is fine.
case "$LINUX_VK_CPUS" in
  ''|*[!0-9]*|0)
    echo "ERROR: LINUX_VK_CPUS must be an integer between 1 and 3 (got '$LINUX_VK_CPUS')." >&2
    exit 1 ;;
esac
if [ "$LINUX_VK_CPUS" -gt 3 ]; then
  echo "ERROR: LINUX_VK_CPUS=$LINUX_VK_CPUS exceeds the helper-container limit of 3 cpus (PROJECT.md)." >&2
  echo "       Use LINUX_VK_CPUS=1..3 (default 3)." >&2
  exit 1
fi

MODE="${LBP_VK_PATCHED_MODE:-full}"
case "$MODE" in
  full|compile) ;;
  *)
    echo "ERROR: MODE must be 'full' or 'compile' (got '$MODE')." >&2
    echo "       MODE=full (default): build the patched tree + run ctest on lavapipe." >&2
    echo "       MODE=compile: compile the patched Vulkan runtime only (fast gate)." >&2
    exit 1 ;;
esac

PS3_TREE_PLAN="$PATCHSTACK_TREE/ps3recomp"
LOCAL_OUT="$ROOT_DIR/out/vk-patched"

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  echo "DRY RUN: make linux-vk-patched would:"
  echo "  1. ensure the patched tree via patchstack_build_tree (same step as make patch-check): ${PATCHSTACK_TREE#$ROOT_DIR/}/ps3recomp"
  if [ "$MODE" = "compile" ]; then
    echo "  2. configure + build target ps3recomp_runtime (rsx_vulkan_backend.c, rsx_draw_engine.c, rest of the Vulkan library); no tests, no ctest"
  else
    echo "  2. configure + build all targets + run ctest on the patched tree (MODE=full)"
  fi
  echo "  3. in lbp1:linux-vk: $LINUX_VK_CPUS cpus, BUILD_JOBS=$BUILD_JOBS, nice -n 19; logs -> ${LOCAL_OUT#$ROOT_DIR/}/"
  build_container_run linux-vk \
    -e "LBP_VK_PATCHED_MODE=$MODE" \
    -e "LBP_VK_PATCHED_SRC=/work/ps3recomp" \
    -e "LBP_VK_PATCHED_OUT=/out/vk-patched" \
    -e "BUILD_JOBS=$BUILD_JOBS" \
    -e "LBP_TMPFS=$LBP_TMPFS" \
    -e "LBP_TMPFS_SIZE=$LBP_TMPFS_SIZE" \
    -v "$PS3_TREE_PLAN:/work/ps3recomp:ro" \
    -- bash /work/docker/scripts/container/linux-vk-patched.sh
  exit 0
fi

echo "==> Ensuring the patched tree is up to date (patches applied AND verified; same step as make patch-check)"
br=0
tree_out="$(patchstack_build_tree 2>&1)" || br=$?
printf '%s\n' "$tree_out"
tree="$(printf '%s\n' "$tree_out" | sed -n 's/^TREE=//p' | tail -1)"
if [ "$br" -ne 0 ] || [ -z "$tree" ]; then
  echo "linux-vk-patched: FAIL: the patched tree could not be built/verified; refusing to compile an unpatched tree." >&2
  echo "        Run: make patch-check (in a worktree set LBP_PS3RECOMP_SRC=... LBP_LBR_SRC=...)." >&2
  exit 1
fi
PS3_TREE="$tree/ps3recomp"
for f in CMakeLists.txt libs/video/rsx_vulkan_backend.c libs/video/rsx_draw_engine.c; do
  if [ ! -f "$PS3_TREE/$f" ]; then
    echo "linux-vk-patched: FAIL: $PS3_TREE/$f is missing: the patched tree is incomplete." >&2
    exit 1
  fi
done
echo "==> Patched tree: ${PS3_TREE#$ROOT_DIR/} (mounted read-only at /work/ps3recomp)"

# Stale results must never be reported: remove the previous summary/logs first.
mkdir -p "$LOCAL_OUT"
rm -f "$LOCAL_OUT/summary.txt" "$LOCAL_OUT/build.log" "$LOCAL_OUT/ctest.log" \
      "$LOCAL_OUT/ctest-list.txt" "$LOCAL_OUT/vulkaninfo.txt"

echo "==> Running in lbp1:linux-vk (MODE=$MODE, cpus=$LINUX_VK_CPUS, BUILD_JOBS=$BUILD_JOBS, nice -n 19)"
rc=0
build_container_run linux-vk \
  -e "LBP_VK_PATCHED_MODE=$MODE" \
  -e "LBP_VK_PATCHED_SRC=/work/ps3recomp" \
  -e "LBP_VK_PATCHED_OUT=/out/vk-patched" \
  -e "BUILD_JOBS=$BUILD_JOBS" \
  -e "LBP_TMPFS=$LBP_TMPFS" \
  -e "LBP_TMPFS_SIZE=$LBP_TMPFS_SIZE" \
  -v "$PS3_TREE:/work/ps3recomp:ro" \
  -- bash /work/docker/scripts/container/linux-vk-patched.sh || rc=$?

SUMMARY="$LOCAL_OUT/summary.txt"
if [ "$rc" -eq 0 ] && [ ! -f "$SUMMARY" ]; then
  echo "linux-vk-patched: FAIL: the container finished 0 but wrote no ${SUMMARY#$ROOT_DIR/}: nothing verifiably ran." >&2
  rc=1
fi

result=""
ctest_total=""; ctest_passed=""; ctest_failed=""
if [ -f "$SUMMARY" ]; then
  echo "==> Result (${SUMMARY#$ROOT_DIR/}):"
  cat "$SUMMARY"
  result="$(sed -n 's/^result=//p' "$SUMMARY" | tail -1)"
  ctest_total="$(sed -n 's/^ctest_total=//p' "$SUMMARY" | tail -1)"
  ctest_passed="$(sed -n 's/^ctest_passed=//p' "$SUMMARY" | tail -1)"
  ctest_failed="$(sed -n 's/^ctest_failed=//p' "$SUMMARY" | tail -1)"
fi

if [ "$MODE" = "full" ]; then
  log_hint="out/vk-patched/ctest.log (build log: out/vk-patched/build.log)"
else
  log_hint="out/vk-patched/build.log"
fi

if [ "$rc" -eq 0 ] && [ "$result" = "PASS" ]; then
  if [ "$MODE" = "full" ]; then
    echo "linux-vk-patched: PASS (MODE=full; patched tree; ctest ${ctest_passed}/${ctest_total} passed, ${ctest_failed} failed; log: $log_hint)"
  else
    echo "linux-vk-patched: PASS (MODE=compile; patched tree; 2/2 required objects compiled: rsx_vulkan_backend.c + rsx_draw_engine.c; log: $log_hint)"
  fi
  exit 0
fi
echo "linux-vk-patched: FAIL (MODE=$MODE; patched tree; see $log_hint and out/vk-patched/summary.txt)" >&2
exit 1
