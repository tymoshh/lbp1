#!/usr/bin/env bash
# Runs INSIDE lbp1:linux-vk (lavapipe, headless). Builds ps3recomp with the
# Vulkan RSX backend + tests in the RAM (tmpfs) work tree, runs ctest, then
# runs the 14 ps3recomp_host Vulkan modes with PS3RECOMP_VK_GUEST_PROGRAMS=1
# and writes a compact table to $LBP_HOST_TESTS_OUT/modes.txt.
# The build tree itself stays in RAM; only logs go back to /out.
set -uo pipefail

OUT=${LBP_HOST_TESTS_OUT:-/out/host-tests}
JOBS=${BUILD_JOBS:-10}
MODE_TIMEOUT=${LBP_HOST_MODE_TIMEOUT:-120}
mkdir -p "$OUT"

# ---- RAM work tree (same detection as container/dist-win.sh) ---------------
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
  *) echo "ERROR: LBP_TMPFS must be 1 or 0 (got '$TMPFS_MODE')" >&2; exit 2 ;;
esac
if [ -n "$BUILD_ROOT" ]; then
  mkdir -p "$BUILD_ROOT"
  BUILD_DIR="$BUILD_ROOT/build-host-tests"
  echo "==> Build tree on tmpfs: $BUILD_DIR"
else
  BUILD_DIR=/work/out/host-tests/build
  echo "==> Build tree on disk (LBP_TMPFS=0): $BUILD_DIR"
fi

rc=0

echo "==> Configuring ps3recomp (Vulkan backend ON, tests ON)"
if ! cmake -S /work/ps3recomp -B "$BUILD_DIR" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DPS3RECOMP_RSX_VULKAN=ON \
    -DPS3RECOMP_BUILD_TESTS=ON > "$OUT/build.log" 2>&1; then
  echo "FAIL: cmake configure (see $OUT/build.log)"; tail -30 "$OUT/build.log"; exit 1
fi

echo "==> Building (-j $JOBS)"
if ! cmake --build "$BUILD_DIR" --parallel "$JOBS" >> "$OUT/build.log" 2>&1; then
  echo "FAIL: build (see $OUT/build.log)"; tail -30 "$OUT/build.log"; exit 1
fi

echo "==> ctest"
if command -v ctest >/dev/null 2>&1; then
  (cd "$BUILD_DIR" && ctest --output-on-failure) > "$OUT/ctest.log" 2>&1 || rc=$?
  tail -5 "$OUT/ctest.log"
else
  echo "WARN: ctest not found; skipping" | tee -a "$OUT/ctest.log"
fi
[ "$rc" -eq 0 ] || echo "FAIL: ctest returned $rc (see $OUT/ctest.log)" >&2

# ---- 14 host Vulkan modes ----------------------------------------------------
HOST_BIN="$BUILD_DIR/ps3recomp_host"
if [ ! -x "$HOST_BIN" ]; then
  # Fall back to a search (target name/location can move).
  HOST_BIN="$(find "$BUILD_DIR" -type f -name 'ps3recomp_host' -perm -u+x 2>/dev/null | head -1)"
fi
if [ -z "$HOST_BIN" ] || [ ! -x "$HOST_BIN" ]; then
  echo "FAIL: ps3recomp_host not found in $BUILD_DIR" >&2
  exit 1
fi

MODES="${LBP_HOST_MODES:---draw --tex --shader --mip --rtt --depthtex --mrt --mrt-a --cube --depthsnap --colorsnap --depthbounds --depth --quads}"
# shellcheck disable=SC2086
set -- $MODES
if [ "$#" -eq 0 ]; then
  echo "host-tests: FAIL: no modes to run (LBP_HOST_MODES is empty): the mode list is wrong." >&2
  exit 1
fi
TABLE="$OUT/modes.txt"
printf '%-14s %4s  %s\n' "MODE" "RC" "SUMMARY" > "$TABLE"
fail=0
for m in $MODES; do
  log="$OUT/mode-${m#--}.log"
  mrc=0
  PS3RECOMP_VK_GUEST_PROGRAMS=1 timeout "$MODE_TIMEOUT" "$HOST_BIN" "$m" > "$log" 2>&1 || mrc=$?
  summary="$(grep -m1 -E 'CRASH|FATAL|VALID|PASS|^\[host\]|error' "$log" 2>/dev/null | cut -c1-90)"
  [ -n "$summary" ] || summary="(no verdict line; see $(basename "$log"))"
  printf '%-14s %4s  %s\n' "${m#--}" "$mrc" "$summary" | tee -a "$TABLE"
  if [ "$mrc" -ne 0 ]; then
    echo "FAIL: mode $m returned $mrc (see $log)" >&2
    fail=1
  fi
done

if [ "$fail" -ne 0 ] || [ "$rc" -ne 0 ]; then
  echo "host-tests: FAIL" >&2
  exit 1
fi
echo "host-tests: PASS (build + ctest + 14 modes; table: ${OUT})"
