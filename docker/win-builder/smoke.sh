#!/usr/bin/env bash
# Smoke test for the lbp1:win-builder images.
#
# Exits 0 only if the Windows cross-toolchain really compiles and links:
#   1. Python deps used by the ps3recomp tooling are importable.
#   2. A probe executable compiles and links against SDL2, the Vulkan headers,
#      glslang (HLSL -> SPIR-V) and the D3D12/DXGI/D3DCompiler import libs.
#   3. ps3recomp cross-configures and builds ps3recomp_runtime plus every
#      CMake test target the Windows configuration offers (Release, Ninja).
#      The PE files are only inspected, never executed (no Wine here).
#
# Usage inside the container:
#   docker run --rm -v <ps3recomp-copy>:/work lbp1:win-builder
#   docker run --rm -v <ps3recomp-copy>:/work lbp1:win-builder-mingw
#
# Environment:
#   SRC        source root (default /work; also accepts /work/ps3recomp)
#   BUILD_DIR  ps3recomp build dir (default /tmp/win-builder-smoke-build)
set -euo pipefail

SRC=${SRC:-/work}
if [ ! -f "$SRC/CMakeLists.txt" ] && [ -f "$SRC/ps3recomp/CMakeLists.txt" ]; then
    SRC="$SRC/ps3recomp"
fi
BUILD_DIR=${BUILD_DIR:-/tmp/win-builder-smoke-build}
PROBE_DIR=${PROBE_DIR:-/tmp/win-builder-smoke-probe}

echo "== versions =="
cat /opt/toolchains/VERSION.txt
echo "LBP_WIN_TOOLCHAIN=${LBP_WIN_TOOLCHAIN:?LBP_WIN_TOOLCHAIN is not set}"
cmake --version | head -1
ninja --version
python3 --version
case "$LBP_WIN_TOOLCHAIN" in
    *clangcl*)
        clang-cl --version | head -1
        lld-link --version
        ;;
    *mingw*)
        x86_64-w64-mingw32-clang --version | head -1
        x86_64-w64-mingw32-clang++ --version | head -1
        ;;
    *)
        echo "unknown toolchain: $LBP_WIN_TOOLCHAIN" >&2
        exit 1
        ;;
esac

echo "== python deps =="
python3 - <<'PY'
import Crypto, capstone, construct, tabulate, tqdm
print("Crypto", Crypto.__version__)
print("capstone", capstone.__version__)
print("construct", construct.__version__)
print("tabulate", tabulate.__version__)
print("tqdm", tqdm.__version__)
PY

echo "== toolchain probe: SDL2 + Vulkan headers + glslang + D3D12 libs =="
rm -rf "$PROBE_DIR"
mkdir -p "$PROBE_DIR/src"
cat > "$PROBE_DIR/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.20)
project(win_builder_probe LANGUAGES C CXX)
set(CMAKE_C_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# The mingw SDL2 config otherwise forces -mwindows, which expects WinMain
# instead of the probe's plain main().
set(SDL2_NO_MWINDOWS ON)
find_package(SDL2 CONFIG REQUIRED)
find_package(glslang CONFIG REQUIRED)

add_executable(win_builder_probe main.cpp)
target_include_directories(win_builder_probe PRIVATE /opt/winsdk/include)
target_link_libraries(win_builder_probe PRIVATE
    SDL2::SDL2
    glslang::glslang
    glslang::SPIRV
    d3d12
    dxgi
    d3dcompiler
    ws2_32
    xinput
    ole32
    bcrypt
)
if(TARGET glslang::glslang-default-resource-limits)
    target_link_libraries(win_builder_probe PRIVATE
        glslang::glslang-default-resource-limits)
endif()
CMAKE

cat > "$PROBE_DIR/src/main.cpp" <<'CPP'
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <d3d12.h>
#include <d3d12sdklayers.h>
#include <dxgi1_6.h>
#include <d3dcompiler.h>
#include <vulkan/vulkan.h>
#define SDL_MAIN_HANDLED 1
#include <SDL.h>
#include <glslang/Public/ShaderLang.h>
#include <glslang/SPIRV/GlslangToSpv.h>

int main()
{
    /* Force the D3D12/DXGI/D3DCompiler import libraries to be linked. */
    auto d3d12_create = &D3D12CreateDevice;
    auto dxgi_create = &CreateDXGIFactory1;
    auto d3d_compile = &D3DCompile;
    (void)d3d12_create;
    (void)dxgi_create;
    (void)d3d_compile;

    /* Vulkan headers are present (the loader is loaded at run time). */
    VkInstanceCreateInfo ci{};
    (void)ci;

    /* SDL2 import library links. */
    SDL_version v{};
    SDL_GetVersion(&v);

    /* glslang C++ library + SPIRV backend link. */
    if (!glslang::InitializeProcess())
        return 1;
    glslang::TShader shader(EShLangVertex);
    (void)shader;
    glslang::FinalizeProcess();
    return 0;
}
CPP

cmake -S "$PROBE_DIR/src" -B "$PROBE_DIR/build" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$LBP_WIN_TOOLCHAIN" \
    -DCMAKE_BUILD_TYPE=Release
cmake --build "$PROBE_DIR/build"
test -s "$PROBE_DIR/build/win_builder_probe.exe"
[ "$(head -c2 "$PROBE_DIR/build/win_builder_probe.exe")" = "MZ" ]
echo "probe built: $PROBE_DIR/build/win_builder_probe.exe"

echo "== ps3recomp runtime cross-build =="
if [ ! -f "$SRC/CMakeLists.txt" ]; then
    echo "error: ps3recomp source not found at $SRC" >&2
    exit 1
fi
rm -rf "$BUILD_DIR"
start=$(date +%s)
/usr/local/bin/build-ps3recomp-win.sh "$SRC" "$BUILD_DIR"
end=$(date +%s)
echo "configure+build time: $((end - start))s"

echo "== verify artifacts =="
lib=""
for cand in "$BUILD_DIR/ps3recomp_runtime.lib" "$BUILD_DIR/libps3recomp_runtime.a"; do
    if [ -s "$cand" ]; then lib="$cand"; fi
done
if [ -z "$lib" ]; then
    echo "error: ps3recomp_runtime library not found in $BUILD_DIR" >&2
    find "$BUILD_DIR" -maxdepth 3 -type f | sort >&2
    exit 1
fi
echo "runtime library: $lib ($(stat -c%s "$lib") bytes)"

for t in sync_stress test_cond_semantics fiber_switch test_vdec_stub; do
    exe=$(find "$BUILD_DIR" -type f -name "$t.exe" | head -1)
    if [ -z "$exe" ] || [ ! -s "$exe" ]; then
        echo "error: expected test executable $t.exe was not built" >&2
        find "$BUILD_DIR" -name '*.exe' -type f | sort >&2
        exit 1
    fi
    if [ "$(head -c2 "$exe")" != "MZ" ]; then
        echo "error: $exe is not a PE executable" >&2
        exit 1
    fi
    echo "test exe: $exe ($(stat -c%s "$exe") bytes)"
done

if find "$BUILD_DIR" -type f -name 'ps3recomp_host*' | grep -q .; then
    echo "error: POSIX-only ps3recomp_host was built for Windows" >&2
    exit 1
fi

echo "== smoke test PASSED =="
