#!/usr/bin/env bash
# Runs INSIDE lbp1:linux-vk: configure/build ps3recomp with the Vulkan RSX
# backend and tests, then run ctest and report Vulkan visibility.
set -euo pipefail

for cand in \
  "${LBP_LINUX_VK_TEST_SCRIPT:-}" \
  /work/docker/scripts/build-ps3recomp-linux-vk.sh \
  /usr/local/bin/build-ps3recomp-linux-vk.sh; do
  if [ -n "$cand" ] && [ -f "$cand" ]; then
    echo "==> Running generic Linux-Vulkan script: $cand"
    exec bash "$cand" "$@"
  fi
done

BUILD_DIR="${LBP_LINUX_VK_BUILD_DIR:-/work/out/build-linux-vk}"

echo "==> Configuring ps3recomp (Vulkan backend ON, tests ON) in $BUILD_DIR"
cmake -S /work/ps3recomp -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DPS3RECOMP_RSX_VULKAN=ON \
  -DPS3RECOMP_BUILD_TESTS=ON

echo "==> Building"
cmake --build "$BUILD_DIR"

echo "==> Running tests (ctest)"
ctest --test-dir "$BUILD_DIR" --output-on-failure

echo "==> Vulkan device report (informational; lavapipe is expected headless)"
if command -v vulkaninfo >/dev/null 2>&1; then
  vulkaninfo --summary 2>&1 | sed -n '1,60p' || true
else
  echo "vulkaninfo not installed; skipping device report."
fi
