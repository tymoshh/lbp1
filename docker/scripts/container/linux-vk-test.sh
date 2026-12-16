#!/usr/bin/env bash
# Runs INSIDE lbp1:linux-vk: configure/build ps3recomp with the Vulkan RSX
# backend and tests, then run ctest and report Vulkan visibility. The CMake
# build tree lives on the tmpfs /tmp work tree by default (LBP_TMPFS=0: on
# disk under /work/out); only the ctest log is copied back to /work/out.
set -euo pipefail

export CCACHE_DISABLE=1

# RAM work root (same detection as container/dist-win.sh).
TMPFS_MODE=${LBP_TMPFS:-auto}
BUILD_ROOT=
case "$TMPFS_MODE" in
  1) BUILD_ROOT=${LBP_BUILD_ROOT:-/tmp/lbp-build} ;;
  0) BUILD_ROOT= ;;
  auto)
    if [ -d /tmp ] && { [ "$(stat -f -c %T /tmp 2>/dev/null)" = "tmpfs" ] || \
         grep -qE ' /tmp tmpfs ' /proc/mounts 2>/dev/null; }; then
      BUILD_ROOT=${LBP_BUILD_ROOT:-/tmp/lbp-build}
    fi
    ;;
  *) echo "ERROR: LBP_TMPFS must be 1 or 0 (got '$TMPFS_MODE')" >&2; exit 1 ;;
esac
if [ -n "$BUILD_ROOT" ]; then
  mkdir -p "$BUILD_ROOT"
  DEFAULT_BUILD_DIR="$BUILD_ROOT/build-linux-vk"
  echo "==> Build tree on tmpfs: $DEFAULT_BUILD_DIR"
else
  DEFAULT_BUILD_DIR=/work/out/build-linux-vk
  echo "==> Build tree on disk (LBP_TMPFS=0): $DEFAULT_BUILD_DIR"
fi

for cand in \
  "${LBP_LINUX_VK_TEST_SCRIPT:-}" \
  /work/docker/scripts/build-ps3recomp-linux-vk.sh \
  /usr/local/bin/build-ps3recomp-linux-vk.sh; do
  if [ -n "$cand" ] && [ -f "$cand" ]; then
    echo "==> Running generic Linux-Vulkan script: $cand"
    export LBP_TMPFS BUILD_ROOT
    exec bash "$cand" "$@"
  fi
done

BUILD_DIR="${LBP_LINUX_VK_BUILD_DIR:-$DEFAULT_BUILD_DIR}"

echo "==> Configuring ps3recomp (Vulkan backend ON, tests ON) in $BUILD_DIR"
cmake -S /work/ps3recomp -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DPS3RECOMP_RSX_VULKAN=ON \
  -DPS3RECOMP_BUILD_TESTS=ON

echo "==> Building"
cmake --build "$BUILD_DIR"

echo "==> Running tests (ctest)"
rc=0
ctest --test-dir "$BUILD_DIR" --output-on-failure || rc=$?

# Copy the ctest log back to the bind mount; the build tree itself stays in RAM.
CTEST_LOG="$BUILD_DIR/Testing/Temporary/LastTest.log"
if [ -f "$CTEST_LOG" ]; then
  mkdir -p /work/out/build-linux-vk
  cp "$CTEST_LOG" /work/out/build-linux-vk/ctest.log
  echo "==> ctest log copied to /work/out/build-linux-vk/ctest.log"
fi

echo "==> Vulkan device report (informational; lavapipe is expected headless)"
if command -v vulkaninfo >/dev/null 2>&1; then
  vulkaninfo --summary 2>&1 | sed -n '1,60p' || true
else
  echo "vulkaninfo not installed; skipping device report."
fi

exit "$rc"
