# lbp1:win-builder

Linux container that cross-compiles x86-64 Windows executables (C17 / C++20,
including large generated sources) for the ps3recomp / LittleBigRecomp project.

Two variants are built from the same `Dockerfile`:

| Image | Build args | Toolchain |
|---|---|---|
| `lbp1:win-builder` (default) | `TOOLCHAIN=xwin`, `ACCEPT_MSVC_LICENSE=yes` | `xwin`-splatted Microsoft CRT + Windows SDK, **clang-cl + lld-link**, Ninja. Matches upstream ps3recomp Windows CI. |
| `lbp1:win-builder-mingw` (fallback) | `TOOLCHAIN=mingw` | **llvm-mingw** 20261202 (UCRT, `x86_64-w64-mingw32`, clang + lld + libc++/libunwind). No Microsoft licence required. |

## Licence gate (xwin)

The xwin variant downloads Microsoft CRT/SDK files. The build refuses to run
unless the user explicitly accepts Microsoft's licence terms:

```sh
docker build -t lbp1:win-builder \
    --build-arg ACCEPT_MSVC_LICENSE=yes docker/win-builder
```

The project owner has explicitly accepted those terms for this repo (recorded
in the root `AGENTS.md`); the compose/Makefile layer passes the build arg with
that comment. Without it the xwin stage fails with a clear error. The mingw
fallback needs no licence acceptance:

```sh
docker build -t lbp1:win-builder-mingw \
    --build-arg TOOLCHAIN=mingw docker/win-builder
```

Build context is `docker/win-builder/` only (never the repo root).

## What is inside

- Ubuntu 24.04, non-root user `dev` (build args `UID`/`GID`, default 1000),
  `WORKDIR /work`.
- CMake 3.28.3, Ninja 1.11.1, Python 3.12 + the packages in
  `ps3recomp/requirements.txt`, git, ccache (`CCACHE_DIR=/ccache`, intended as
  the shared docker volume `lbp1-ccache`), pkg-config, nasm.
- xwin variant: Ubuntu `clang-20` / `llvm-20` / `lld-20` (symlinked as
  `clang-cl`, `lld-link`, `llvm-lib`, `llvm-rc`, `llvm-mt`), because the
  current MSVC STL requires Clang 19+. The xwin splat includes the debug CRT
  libraries (`--include-debug-libs`), so both Debug and Release configurations
  link.
- Cross-built Windows dependencies in `/opt/winsdk`:
  - SDL2 2.32.10 (`SDL2-devel-2.32.10-mingw.tar.gz` for mingw,
    `SDL2-devel-2.32.10-VC.zip` for xwin), x86-64.
  - Vulkan-Headers `vulkan-sdk-1.4.363.0` (headers only; the loader is loaded
    at run time).
  - glslang 16.7.0 (static, HLSL front end on, `ENABLE_OPT=OFF`; CMake config
    installed, so `find_package(glslang CONFIG)` exposes `glslang::glslang`,
    `glslang::SPIRV`, `glslang::glslang-default-resource-limits`).
- Toolchain files in `/opt/toolchains`:
  - `win64-clangcl.cmake` (xwin + clang-cl + lld-link; sysroot `/opt/xwin`,
    dependency root `/opt/winsdk`, compilers `/usr/local/bin/clang-cl` etc.)
  - `win64-mingw.cmake` (llvm-mingw wrappers in `/opt/llvm-mingw/bin`)
  - `VERSION.txt` (exact versions fetched)
- `LBP_WIN_TOOLCHAIN` points at the active toolchain file.
- `/usr/local/bin/build-ps3recomp-win.sh <src> <builddir>` cross-configures and
  builds ps3recomp with Ninja, Release, `PS3RECOMP_BUILD_TESTS=ON`.
- `/usr/local/bin/smoke.sh` verifies the toolchain end to end.

## Usage

```sh
# Build the runtime + CMake test targets for Windows x64
docker run --rm \
    -v "$PWD/ps3recomp:/work" \
    -v lbp1-ccache:/ccache \
    lbp1:win-builder \
    /usr/local/bin/build-ps3recomp-win.sh /work /work/build-win

# Smoke test (mounting a ps3recomp source tree at /work)
docker run --rm -v "$PWD/ps3recomp:/work" lbp1:win-builder
docker run --rm -v "$PWD/ps3recomp:/work" lbp1:win-builder-mingw
```

`smoke.sh` exits 0 only if:

1. the Python dependencies import;
2. a probe executable compiles and links against SDL2, Vulkan headers,
   glslang and the D3D12/DXGI/D3DCompiler import libraries;
3. ps3recomp configures and builds `ps3recomp_runtime`, `sync_stress`,
   `test_cond_semantics`, `fiber_switch` and `test_vdec_stub` as PE files.

The test executables are never run inside the Linux container (no Wine); the
smoke test only checks that they built.

## Notes

- Microsoft CRT/SDK files are only present in the xwin variant; mingw uses the
  open-source llvm-mingw UCRT runtime. Never bake game data/firmware into this
  image: mount sources at `/work` and the disc at `/disc` (ro).
- glslang is built with `ENABLE_OPT=OFF` because the tarball does not include
  the SPIRV-Tools submodule; HLSL parsing and SPIR-V generation work, but the
  optional spirv-opt legalization/optimizer is not linked.
- The xwin path pins CRT `14.44.17.14` and SDK `10.0.26100` via xwin flags; the
  exact versions fetched are recorded in `/opt/toolchains/VERSION.txt`.
- The llvm-mingw toolchain file sets `_WIN32_WINNT=0x0A00` / `WINVER=0x0A00`
  (llvm-mingw defaults to Windows 7 headers, which hide
  `GetCurrentThreadStackLimits`). With that, unmodified ps3recomp builds the
  runtime under mingw; its `sync_stress` target additionally needs the
  `runtime/platform/msvc_compat.h` MinGW passthrough fix (kept outside this
  image as `patches/ps3recomp-mingw.patch`). The xwin (default) variant builds
  unmodified ps3recomp cleanly.
- D3D12 headers and import libraries (`d3d12`, `dxgi`, `d3dcompiler`, plus
  `d3d12sdklayers.h`) are present in both toolchains' Windows SDK/sysroots;
  the smoke probe links against them in both variants.

## Known gap (fallback toolchain)

rsx_d3d12_backend.c pulls d3d12/dxgi/d3dcompiler via `#pragma comment(lib)`, which lld-link honours (xwin default) but the llvm-mingw GNU-style link ignores: a final game link under lbp1:win-builder-mingw needs explicit `d3d12 dxgi d3dcompiler`.

Note: bare `-ffp-contract=off` is ignored by clang-cl; use `/clang:-ffp-contract=off`.
