#!/usr/bin/env bash
# lbp1:linux-vk smoke test.
#
# Expects the ps3recomp source tree mounted at /work (bind mount, rw):
#   docker run --rm -v /path/to/ps3recomp:/work -v lbp1-ccache:/ccache lbp1:linux-vk
#
# Exits 0 only if the toolchain, lavapipe Vulkan, a real ps3recomp_host build,
# the C/CTest suites, every headless Vulkan host mode (fixed-function and
# guest-program/glslang paths), the shader translator test, and the SDL2 window
# path under Xvfb all succeed.

set -euo pipefail

say() { printf '\n=== %s ===\n' "$*"; }
fail() { printf '\nSMOKE FAIL: %s\n' "$*" >&2; exit 1; }

SRC=/work
BUILD="${SMOKE_BUILD_DIR:-/tmp/ps3recomp-smoke-build}"
JOBS="${SMOKE_JOBS:-$(nproc)}"
HOST_BIN="$BUILD/ps3recomp_host"

[ -f "$SRC/CMakeLists.txt" ] || fail "ps3recomp CMakeLists.txt not found at $SRC (mount sources at /work)"
[ -d "$SRC/runtime/host" ] || fail "$SRC does not look like the ps3recomp source tree"
command -v ccache >/dev/null 2>&1 && export CCACHE_DIR="${CCACHE_DIR:-/ccache}"
[ -w "${CCACHE_DIR:-/ccache}" ] || echo "warning: ${CCACHE_DIR:-/ccache} is not writable by $(id -un); ccache disabled"

say "toolchain"
clang-18 --version | head -1
g++ --version | head -1
gcc --version | head -1
cmake --version | head -1
ninja --version
python3 --version
printf 'int main(void){return 0;}\n' | gcc -x c - -o /tmp/smoke-gcc-check && /tmp/smoke-gcc-check \
    && echo "gcc compile link: OK"
printf 'int main(){return 0;}\n' | clang++-18 -x c++ - -o /tmp/smoke-clang-check && /tmp/smoke-clang-check \
    && echo "clang++-18 compile link: OK"
python3 - <<'PY'
import Crypto, capstone, construct, tabulate, tqdm
print("python deps: pycryptodome", Crypto.__version__,
      "| capstone", capstone.__version__,
      "| construct", construct.__version__,
      "| tabulate", tabulate.__version__,
      "| tqdm", tqdm.__version__)
PY
valgrind --version
gdb --version | head -1
ccache --version | head -1
xvfb-run --help >/dev/null 2>&1 || fail "xvfb-run missing"
command -v xauth >/dev/null 2>&1 || fail "xauth missing"
echo "xvfb + xauth: present"

say "vulkan (expected: Mesa lavapipe / llvmpipe CPU device)"
echo "VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-}"
[ -f "${VK_ICD_FILENAMES:-/nonexistent}" ] || fail "lavapipe ICD json missing at ${VK_ICD_FILENAMES:-}"
vulkaninfo --summary 2>&1 | sed -n '1,120p'
vulkaninfo --summary 2>/dev/null | grep -qiE 'llvmpipe|lavapipe' \
    || fail "vulkaninfo did not enumerate lavapipe/llvmpipe"

say "cmake configure (clang-18, Vulkan backend ON, tests ON)"
rm -rf "$BUILD"
START=$SECONDS
CFG_ARGS=(
    -S "$SRC" -B "$BUILD" -G Ninja
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_C_COMPILER=clang-18
    -DCMAKE_CXX_COMPILER=clang++-18
    -DPS3RECOMP_RSX_VULKAN=ON
    -DPS3RECOMP_BUILD_TESTS=ON
)
if command -v ccache >/dev/null 2>&1 && [ -w "${CCACHE_DIR:-/ccache}" ]; then
    CFG_ARGS+=(
        -DCMAKE_C_COMPILER_LAUNCHER=ccache
        -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
    )
fi
cmake "${CFG_ARGS[@]}" 2>&1 | tee /tmp/smoke-configure.log
grep -q "Vulkan:.*RSX backend enabled" /tmp/smoke-configure.log \
    || fail "CMake did not enable the Vulkan RSX backend"
grep -q "Vulkan:.*guest programs available" /tmp/smoke-configure.log \
    || fail "CMake did not find glslang for guest programs (rsx_shader_spirv would be a stub)"
grep -q "Shaders:.*MSL" /tmp/smoke-configure.log || \
    echo "note: MSL translator (glslang + spirv-cross) not reported; test_shader_msl may be absent"
echo "configure: $((SECONDS - START))s"

say "build (ps3recomp_host + tests + shader translator)"
START=$SECONDS
cmake --build "$BUILD" -j "$JOBS" 2>&1 | tee /tmp/smoke-build.log
[ -x "$HOST_BIN" ] || fail "ps3recomp_host was not built"
echo "build: $((SECONDS - START))s"

say "ctest (ps3recomp C unit tests + python tests)"
START=$SECONDS
ctest --test-dir "$BUILD" --output-on-failure -j 4 2>&1 | tee /tmp/smoke-ctest.log
echo "ctest: $((SECONDS - START))s"

if [ -x "$BUILD/test_shader_msl" ]; then
    say "test_shader_msl (HLSL -> SPIR-V -> MSL via glslang + spirv-cross)"
    START=$SECONDS
    "$BUILD/test_shader_msl"
    echo "test_shader_msl: $((SECONDS - START))s"
else
    fail "test_shader_msl was not built (glslang/spirv-cross CMake discovery failed)"
fi

# run_host <label> <expected-token> <args...>
# Runs ps3recomp_host with the default image environment (VK_ICD_FILENAMES
# points at lavapipe, headless) and checks that it exits 0 and prints the
# expected verdict tokens.
run_host() {
    local label="$1"; shift
    local expect="$1"; shift
    local log="/tmp/smoke-${label}.log"
    local t0=$SECONDS
    echo "--- $label: ps3recomp_host $*"
    if ! "$HOST_BIN" "$@" >"$log" 2>&1; then
        cat "$log"
        fail "$label exited non-zero"
    fi
    cat "$log"
    if [ -n "$expect" ]; then
        printf '%s\n' "$expect" | while IFS= read -r line; do
            [ -n "$line" ] || continue
            grep -qE -- "$line" "$log" || { echo "missing expected output: $line" >&2; exit 1; }
        done || fail "$label missing expected output"
    fi
    if grep -qE 'MISMATCH|FAILED|failed to create|no Vulkan loader' "$log" && \
       ! grep -qE 'skipped, no depth bounds test' "$log"; then
        fail "$label reported a failure"
    fi
    echo "  passed in $((SECONDS - t0))s"
}

PIXEL_OK='presented pixel: 0x[0-9A-Fa-f]+ \(expected 0x[0-9A-Fa-f]+\) OK'
say "headless Vulkan modes (fixed-function path)"
run_host draw-clear "$PIXEL_OK" --draw
run_host draw-clear-2f "$PIXEL_OK" --draw --frames=2
run_host tex "$PIXEL_OK" --tex
run_host tex-io "$PIXEL_OK" --tex-io
run_host depth "$PIXEL_OK" --depth
run_host quads "$PIXEL_OK" --quads

say "non-graphics host checks (lv2 thread path, SDL2 audio/pad backends)"
run_host threads "guest thread host stack:" --threads
SDL_AUDIODRIVER=dummy SDL_VIDEODRIVER=dummy run_host audio-pad "audio and pad backends came up and down twice OK" --audio-pad

say "guest-program modes without PS3RECOMP_VK_GUEST_PROGRAMS (expected skip for translator modes)"
run_host shader-off "runs no guest programs; nothing to check" --shader
run_host mrt-off "runs no guest programs; nothing to check" --mrt
run_host rtt-off "runs no guest programs; nothing to check" --rtt

say "guest-program modes WITH PS3RECOMP_VK_GUEST_PROGRAMS=1 (glslang HLSL -> SPIR-V)"
export PS3RECOMP_VK_GUEST_PROGRAMS=1
GUEST_OK='draws through guest programs: [0-9]+ OK'
run_host gp-draw "$(printf '%s\n%s\n%s' 'guest programs: on \(HLSL -> SPIR-V through glslang\)' 'register-file draw engine path' "$PIXEL_OK")" --draw
run_host gp-tex "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --tex
run_host gp-shader "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --shader
run_host gp-mip "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --mip
run_host gp-rtt "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --rtt
run_host gp-depthtex "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --depthtex
run_host gp-mrt "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --mrt
run_host gp-mrt-a "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --mrt-a
run_host gp-cube "$(printf '%s\n%s' "$GUEST_OK" "$PIXEL_OK")" --cube
run_host depthbounds 'skipped, no depth bounds test|presented pixel: 0x[0-9A-Fa-f]+ \(expected 0x[0-9A-Fa-f]+\) OK' --depthbounds
unset PS3RECOMP_VK_GUEST_PROGRAMS

say "SDL2 Vulkan window under Xvfb + lavapipe (PS3RECOMP_VK_WINDOW=1)"
WINDOW_LOG=/tmp/smoke-window.log
START=$SECONDS
if ! xvfb-run -a -s "-screen 0 1280x720x24" \
        env PS3RECOMP_VK_WINDOW=1 "$HOST_BIN" --draw --frames=2 \
        >"$WINDOW_LOG" 2>&1; then
    cat "$WINDOW_LOG"
    fail "xvfb PS3RECOMP_VK_WINDOW=1 run exited non-zero"
fi
cat "$WINDOW_LOG"
grep -qE "window: SDL video driver '(x11|wayland)'" "$WINDOW_LOG" \
    || fail "SDL2 Vulkan window did not open under Xvfb"
if grep -q "window disabled" "$WINDOW_LOG"; then
    fail "PS3RECOMP_VK_WINDOW=1 was requested but the backend dropped back to headless"
fi
grep -q "presented pixel:.*OK" "$WINDOW_LOG" \
    || fail "windowed run did not present the expected pixel"
echo "window (Xvfb + lavapipe): passed in $((SECONDS - START))s"

say "SMOKE OK"
