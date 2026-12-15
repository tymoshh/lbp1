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
grep -q "ENABLE_OPT=ON with SPIRV-Tools" /opt/toolchains/VERSION.txt || {
    echo "error: glslang in this image was built without SPIRV-Tools (ENABLE_OPT=OFF)" >&2
    exit 1
}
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

# glslang/SPIRV-Tools in this image are static-CRT (/MT) so they link into
# the static-CRT LittleBigRecomp exe; build the probe the same way.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")

# The mingw SDL2 config otherwise forces -mwindows, which expects WinMain
# instead of the probe's plain main().
set(SDL2_NO_MWINDOWS ON)
find_package(SDL2 CONFIG REQUIRED)
find_package(glslang CONFIG REQUIRED)
# glslang 16.7.0 with ENABLE_OPT=ON installs a config that requires
# SPIRV-Tools-opt; require it explicitly so the probe proves legalization is
# linked, not merely that the HLSL front end compiles.
find_package(SPIRV-Tools-opt CONFIG REQUIRED)
if(NOT TARGET SPIRV-Tools-opt)
    message(FATAL_ERROR "SPIRV-Tools-opt target missing; glslang was built without SPIRV-Tools legalization")
endif()

add_executable(win_builder_probe main.cpp)
target_include_directories(win_builder_probe PRIVATE /opt/winsdk/include)
target_link_libraries(win_builder_probe PRIVATE
    SDL2::SDL2
    glslang::glslang
    glslang::SPIRV
    SPIRV-Tools-opt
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
#include <glslang/Public/ResourceLimits.h>
#include <glslang/SPIRV/GlslangToSpv.h>
#include <spirv-tools/libspirv.hpp>

#include <cstdio>
#include <string>
#include <vector>

static bool compile_hlsl(EShLanguage lang, const char* src, std::vector<unsigned int>& spirv)
{
    const EShMessages msgs =
        (EShMessages)(EShMsgSpvRules | EShMsgVulkanRules | EShMsgReadHlsl);
    glslang::TShader shader(lang);
    const char* strings[1] = { src };
    shader.setStrings(strings, 1);
    shader.setEnvInput(glslang::EShSourceHlsl, lang, glslang::EShClientVulkan, 100);
    shader.setEnvClient(glslang::EShClientVulkan, glslang::EShTargetVulkan_1_0);
    shader.setEnvTarget(glslang::EShTargetSpv, glslang::EShTargetSpv_1_0);
    shader.setEntryPoint("main");
    shader.setAutoMapBindings(true);
    shader.setAutoMapLocations(true);
    shader.setShiftBinding(glslang::EResTexture, 8);
    shader.setShiftBinding(glslang::EResSampler, 8);
    if (!shader.parse(GetDefaultResources(), 100, false, msgs)) {
        std::fprintf(stderr, "HLSL parse failed: %s\n", shader.getInfoLog());
        return false;
    }
    glslang::TProgram program;
    program.addShader(&shader);
    if (!program.link(msgs)) {
        std::fprintf(stderr, "HLSL link failed: %s\n", program.getInfoLog());
        return false;
    }
    if (!program.mapIO()) {
        std::fprintf(stderr, "HLSL mapIO failed: %s\n", program.getInfoLog());
        return false;
    }
    spv::SpvBuildLogger logger;
    glslang::SpvOptions opts;
    opts.disableOptimizer = false;   /* run the HLSL legalization passes */
    opts.validate = true;            /* SPIRV-Tools validator inside glslang */
    glslang::GlslangToSpv(*program.getIntermediate(lang), spirv, &logger, &opts);
    if (spirv.empty()) {
        std::fprintf(stderr, "GlslangToSpv produced no SPIR-V: %s\n",
                     logger.getAllMessages().c_str());
        return false;
    }
    if (!logger.getAllMessages().empty())
        std::fprintf(stderr, "glslang/SPIRV-Tools messages: %s\n",
                     logger.getAllMessages().c_str());
    return true;
}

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

    /* glslang + SPIRV-Tools: compile HLSL to legalized SPIR-V exactly as
     * libs/video/rsx_shader_spirv.cpp drives it, then validate the output
     * with the SPIRV-Tools API directly. */
    if (!glslang::InitializeProcess())
        return 1;

    const char* vs_src =
        "struct VSIn { float4 pos : POSITION; float2 uv : TEXCOORD0; };\n"
        "struct VSOut { float4 pos : SV_Position; float2 uv : TEXCOORD0; };\n"
        "VSOut main(VSIn i) { VSOut o; o.pos = i.pos; o.uv = i.uv; return o; }\n";
    const char* fs_src =
        "Texture2D tex0 : register(t0);\n"
        "SamplerState samp0 : register(s0);\n"
        "struct FSIn { float4 pos : SV_Position; float2 uv : TEXCOORD0; };\n"
        "float4 main(FSIn i) : SV_Target { return tex0.Sample(samp0, i.uv); }\n";

    std::vector<unsigned int> vs, fs;
    if (!compile_hlsl(EShLangVertex, vs_src, vs)) return 2;
    if (!compile_hlsl(EShLangFragment, fs_src, fs)) return 3;

    spvtools::SpirvTools tools(SPV_ENV_VULKAN_1_0);
    if (!tools.IsValid()) return 4;
    std::string errs;
    tools.SetMessageConsumer([&errs](spv_message_level_t, const char*,
                                     const spv_position_t&, const char* m) {
        errs += m;
    });
    if (!tools.Validate(vs)) {
        std::fprintf(stderr, "SPIRV-Tools rejected vertex SPIR-V: %s\n", errs.c_str());
        return 5;
    }
    if (!tools.Validate(fs)) {
        std::fprintf(stderr, "SPIRV-Tools rejected fragment SPIR-V: %s\n", errs.c_str());
        return 6;
    }
    std::printf("HLSL -> SPIR-V OK: vertex %zu words, fragment %zu words; "
                "SPIRV-Tools validation OK\n", vs.size(), fs.size());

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
