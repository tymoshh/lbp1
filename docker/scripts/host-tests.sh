#!/usr/bin/env bash
# Host wrapper for `make host-tests`: build ps3recomp with the Vulkan RSX
# backend in lbp1:linux-vk (lavapipe), run ctest, then run the 14 ps3recomp_host
# Vulkan modes with PS3RECOMP_VK_GUEST_PROGRAMS=1. The build tree lives in the
# RAM (tmpfs) work tree by default (LBP_TMPFS=0: on disk under out/).
#
# Usage: make host-tests [BUILD_JOBS=10]
# LBP_DRY_RUN=1 prints the exact docker command and runs nothing.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

rc=0
build_container_run linux-vk \
  -e "BUILD_JOBS=$BUILD_JOBS" \
  -e "LBP_TMPFS=$LBP_TMPFS" \
  -e "LBP_TMPFS_SIZE=$LBP_TMPFS_SIZE" \
  -e "LBP_HOST_TESTS_OUT=/out/host-tests" \
  -- bash /work/docker/scripts/container/host-tests.sh || rc=$?

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  exit 0
fi

TABLE="$ROOT_DIR/out/host-tests/modes.txt"
if [ "$rc" -eq 0 ] && [ ! -f "$TABLE" ]; then
  echo "host-tests: FAIL: the container finished but produced no results table (out/host-tests/modes.txt): nothing verifiably ran." >&2
  rc=1
fi
if [ -f "$TABLE" ]; then
  echo "==> Host-mode results (${TABLE#$ROOT_DIR/}):"
  cat "$TABLE"
fi
echo "Run 'make host-tests' verdict: see out/host-tests/ (build log, ctest log, modes.txt)."
exit "$rc"
