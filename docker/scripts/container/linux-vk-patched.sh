#!/usr/bin/env bash
# Runs INSIDE lbp1:linux-vk (Mesa lavapipe, headless).
# Configures + builds the PATCHED ps3recomp tree mounted read-only at
# /work/ps3recomp (the tree `make patch-check` builds) with the Vulkan RSX
# backend, then (MODE=full) runs its ctest suite. Logs and summary.txt go to
# $LBP_VK_PATCHED_OUT (/out/vk-patched). The build tree stays in the RAM
# (tmpfs) work tree by default (LBP_TMPFS=0: on disk under
# /work/out/vk-patched/build). MODE=compile only builds target
# ps3recomp_runtime (rsx_vulkan_backend.c, rsx_draw_engine.c, the rest of the
# Vulkan library): the fast compile gate.
set -uo pipefail

MODE=${LBP_VK_PATCHED_MODE:-full}
case "$MODE" in
  compile|full) ;;
  *) echo "ERROR: LBP_VK_PATCHED_MODE must be 'compile' or 'full' (got '$MODE')" >&2; exit 2 ;;
esac
SRC=${LBP_VK_PATCHED_SRC:-/work/ps3recomp}
OUT=${LBP_VK_PATCHED_OUT:-/out/vk-patched}
JOBS=${BUILD_JOBS:-10}
case "$JOBS" in
  ''|*[!0-9]*|0) echo "ERROR: BUILD_JOBS must be a positive integer (got '$JOBS')" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
rm -f "$OUT/build.log" "$OUT/ctest.log" "$OUT/ctest-list.txt" \
      "$OUT/summary.txt" "$OUT/vulkaninfo.txt"
export CCACHE_DISABLE=1
NICE=(nice -n 19)
command -v nice >/dev/null 2>&1 || NICE=()

summary_fail() {
  # summary_fail <phase> <message>
  {
    printf 'mode=%s\n' "$MODE"
    printf 'source=%s\n' "$SRC"
    printf 'phase=%s\n' "$1"
    printf 'result=FAIL\n'
    printf 'message=%s\n' "$2"
    printf 'log=%s/build.log\n' "$OUT"
    [ -f "$OUT/ctest.log" ] && printf 'ctest_log=%s/ctest.log\n' "$OUT"
  } > "$OUT/summary.txt"
  echo "linux-vk-patched: FAIL (MODE=$MODE; $1: $2; see $OUT/)" >&2
  exit 1
}

echo "==> Source: $SRC (PATCHED tree, read-only)"
for f in CMakeLists.txt libs/video/rsx_vulkan_backend.c libs/video/rsx_draw_engine.c; do
  [ -f "$SRC/$f" ] || summary_fail source "$SRC/$f not found (is the patched tree mounted at $SRC?)"
done
# Prove the mounted tree really carries the patch stack (sentinels from
# patchstack-lib.sh), so an unpatched submodule can never be tested here.
if ! grep -q 'PS3RECOMP_VK_BATCH' "$SRC/libs/video/rsx_vulkan_backend.c"; then
  summary_fail source "PS3RECOMP_VK_BATCH missing from $SRC/libs/video/rsx_vulkan_backend.c: not the patched tree (run make patch-check)"
fi
if ! grep -q 'PS3RECOMP_VK_BATCH_FAST' "$SRC/libs/video/rsx_vulkan_backend.c"; then
  summary_fail source "PS3RECOMP_VK_BATCH_FAST missing from $SRC/libs/video/rsx_vulkan_backend.c: not the patched tree (run make patch-check)"
fi
if ! grep -q 'rsx_bisect_on' "$SRC/libs/video/rsx_draw_engine.c"; then
  summary_fail source "rsx_bisect_on missing from $SRC/libs/video/rsx_draw_engine.c: not the patched tree (run make patch-check)"
fi
SHA_VK=$(sha256sum "$SRC/libs/video/rsx_vulkan_backend.c" | awk '{print $1}')
SHA_ENG=$(sha256sum "$SRC/libs/video/rsx_draw_engine.c" | awk '{print $1}')
echo "    rsx_vulkan_backend.c sha256=$SHA_VK"
echo "    rsx_draw_engine.c    sha256=$SHA_ENG"

if command -v vulkaninfo >/dev/null 2>&1; then
  vulkaninfo --summary > "$OUT/vulkaninfo.txt" 2>&1 || true
  dev="$(grep -m1 -E 'deviceName' "$OUT/vulkaninfo.txt" 2>/dev/null | sed 's/^[[:space:]]*//' || true)"
  [ -n "$dev" ] && echo "==> Vulkan device: $dev"
fi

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
  BUILD_DIR="$BUILD_ROOT/build-vk-patched"
  echo "==> Build tree on tmpfs: $BUILD_DIR"
else
  BUILD_DIR=/work/out/vk-patched/build
  echo "==> Build tree on disk (LBP_TMPFS=0): $BUILD_DIR"
fi
mkdir -p "$BUILD_DIR"

echo "==> Configuring PATCHED ps3recomp (Vulkan backend ON, tests ON)"
if ! "${NICE[@]}" cmake -S "$SRC" -B "$BUILD_DIR" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DPS3RECOMP_RSX_VULKAN=ON \
    -DPS3RECOMP_BUILD_TESTS=ON > "$OUT/build.log" 2>&1; then
  echo "FAIL: cmake configure (log: $OUT/build.log)" >&2
  tail -30 "$OUT/build.log" >&2
  summary_fail configure "cmake configure failed"
fi
if ! grep -qE 'Vulkan:.*RSX backend enabled' "$OUT/build.log"; then
  tail -30 "$OUT/build.log" >&2
  summary_fail configure "CMake did not enable the Vulkan RSX backend"
fi
grep -E 'Vulkan:|Shaders:|Shader ABI:|SDL2:' "$OUT/build.log" | sed 's/^/    /' || true

if [ "$MODE" = "compile" ]; then
  echo "==> Building patched runtime ONLY: target ps3recomp_runtime (-j $JOBS, nice -n 19)"
  BUILD_TARGET_ARGS=(--target ps3recomp_runtime)
else
  echo "==> Building patched tree: all targets (-j $JOBS, nice -n 19)"
  BUILD_TARGET_ARGS=()
fi
if ! "${NICE[@]}" cmake --build "$BUILD_DIR" "${BUILD_TARGET_ARGS[@]}" --parallel "$JOBS" >> "$OUT/build.log" 2>&1; then
  echo "FAIL: build (log: $OUT/build.log)" >&2
  tail -40 "$OUT/build.log" >&2
  summary_fail build "compile failed"
fi

# The two files the gate exists for must really have been compiled, not just
# present in the source tree.
obj_vk="$(find "$BUILD_DIR" -type f -name 'rsx_vulkan_backend.c.o' 2>/dev/null | head -1)"
obj_eng="$(find "$BUILD_DIR" -type f -name 'rsx_draw_engine.c.o' 2>/dev/null | head -1)"
if [ -z "$obj_vk" ]; then
  summary_fail objects "rsx_vulkan_backend.c was not compiled (no rsx_vulkan_backend.c.o in $BUILD_DIR)"
fi
if [ -z "$obj_eng" ]; then
  summary_fail objects "rsx_draw_engine.c was not compiled (no rsx_draw_engine.c.o in $BUILD_DIR)"
fi
echo "    compiled: ${obj_vk#$BUILD_DIR/}"
echo "    compiled: ${obj_eng#$BUILD_DIR/}"

if [ "$MODE" = "compile" ]; then
  {
    printf 'mode=compile\n'
    printf 'source=%s\n' "$SRC"
    printf 'source_sha256_rsx_vulkan_backend=%s\n' "$SHA_VK"
    printf 'source_sha256_rsx_draw_engine=%s\n' "$SHA_ENG"
    printf 'object_rsx_vulkan_backend=ok\n'
    printf 'object_rsx_draw_engine=ok\n'
    printf 'result=PASS\n'
    printf 'log=%s/build.log\n' "$OUT"
  } > "$OUT/summary.txt"
  echo "linux-vk-patched: PASS (MODE=compile: ps3recomp_runtime built from the patched tree; 2/2 required objects compiled: rsx_vulkan_backend.c + rsx_draw_engine.c; log: $OUT/build.log)"
  exit 0
fi

echo "==> Running ctest on the patched tree (lavapipe headless)"
ctest_rc=0
"${NICE[@]}" ctest --test-dir "$BUILD_DIR" --output-on-failure > "$OUT/ctest.log" 2>&1 || ctest_rc=$?
tail -12 "$OUT/ctest.log"

ctest_failed="$(sed -nE 's/.*tests passed, ([0-9]+) tests failed out of ([0-9]+).*/\1/p' "$OUT/ctest.log" | tail -1)"
ctest_total="$(sed -nE 's/.*tests passed, ([0-9]+) tests failed out of ([0-9]+).*/\2/p' "$OUT/ctest.log" | tail -1)"
if [ -z "$ctest_total" ] || [ -z "$ctest_failed" ]; then
  summary_fail ctest "could not parse the ctest summary (see $OUT/ctest.log)"
fi
ctest_passed=$((ctest_total - ctest_failed))
# The existing Vulkan host tests must be among the tests that ran.
for t in shader_cache rsx_bisect vk_batch_stream vk_batch_stress vk_snap_stream vk_snap_workload vk_snap_cert vk_rsxbind vk_depth_edge vk_host_depthsnap vk_host_colorsnap; do
  if ! grep -qE "(Test #[0-9]+: $t|Start +[0-9]+: $t)" "$OUT/ctest.log"; then
    summary_fail ctest "expected test '$t' did not run (see $OUT/ctest.log)"
  fi
done

ctest_result=PASS
if [ "$ctest_rc" -ne 0 ] || [ "$ctest_failed" -ne 0 ]; then
  ctest_result=FAIL
fi
{
  printf 'mode=full\n'
  printf 'source=%s\n' "$SRC"
  printf 'source_sha256_rsx_vulkan_backend=%s\n' "$SHA_VK"
  printf 'source_sha256_rsx_draw_engine=%s\n' "$SHA_ENG"
  printf 'object_rsx_vulkan_backend=ok\n'
  printf 'object_rsx_draw_engine=ok\n'
  printf 'ctest_total=%s\n' "$ctest_total"
  printf 'ctest_passed=%s\n' "$ctest_passed"
  printf 'ctest_failed=%s\n' "$ctest_failed"
  printf 'result=%s\n' "$ctest_result"
  printf 'log=%s/build.log\n' "$OUT"
  printf 'ctest_log=%s/ctest.log\n' "$OUT"
} > "$OUT/summary.txt"

if [ "$ctest_result" = "PASS" ]; then
  echo "linux-vk-patched: PASS (MODE=full: patched tree built; ctest $ctest_passed/$ctest_total passed, 0 failed; logs: $OUT/build.log, $OUT/ctest.log)"
  exit 0
fi
echo "linux-vk-patched: FAIL (MODE=full: ctest $ctest_passed/$ctest_total passed, $ctest_failed failed, rc=$ctest_rc; see $OUT/ctest.log)" >&2
exit 1
