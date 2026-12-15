# Vulkan RSX backend on Windows (LBP1 / ps3recomp lbp snapshot)

> **DECISION (2026-12-15, project owner): the project builds Vulkan only.**
> `make dist-win` now builds the Vulkan package into `./dist/win/` (image
> `lbp1:win-builder-vk`, run `make image-win-builder-vk` first; the default of
> `LBP_RSX_BACKEND` is `vulkan`). The legacy D3D12 package is opt-in
> (`make dist-win-d3d12` -> `./dist/win-d3d12/`) and unmaintained; its known
> unfixed bug (texture unit 4 not supported by the root signature, causing the
> white loading-screen square) has a parked, unreviewed patch in
> `docker/patches/parked/` and analysis in `PSO_FAIL_ANALYSIS.md`. Everything
> below that calls D3D12 "the default" is historical and superseded by this
> block. The Vulkan backend itself is still unvalidated on real Windows GPUs
> (RTX 4070 SUPER): Wine/lavapipe is the only evidence so far.

Status: **M1–M4 complete** (M3 was revised to a compile-time backend design;
the earlier run-time selector / fallback design is superseded and removed).

This document describes the Windows port of ps3recomp's Vulkan RSX backend,
the **compile-time** backend selection, the `lbp1:win-builder-vk` image variant
(glslang + SPIRV-Tools, static CRT), the Windows distribution patches
(`dist-win-vulkan.patch`), verification evidence, known limitations, and the
path to the later deko3d/Switch backend.

## Deliverables

| File | Purpose | Status |
|---|---|---|
| `ps3recomp-lbp-vkwin.patch` | Incremental patch on `origin/lbp` after `docker/patches/ps3recomp-lbp-win.patch`: Windows loader/Win32 window port + CMake plumbing | M1/M2 committed (unchanged); sha256 `fe0157a2…80b` |
| `ps3recomp-lbp-vkwin-m3.patch` | **Full replacement** of the committed M3 patch, after `vkwin`: compile-time backend selection, Vulkan-only build exclusions, minimize-retry, double-init guard, `vk_win_smoke` | M3-revised; sha256 `65f59e31…cf15`, 523 lines |
| `littlebigrecomp-win-vkcond.patch` | New incremental patch after `littlebigrecomp-win.patch` + `littlebigrecomp-win-paths.patch`: link `d3d12 dxgi d3dcompiler` only for the D3D12 backend | sha256 `7b96cceb…e189` |
| `win-builder-glslang.patch` | **Updated replacement** of the committed M2 patch: glslang 16.7.0 + SPIRV-Tools/Headers (ENABLE_OPT=ON), built with the static CRT (/MT), smoke probe validates HLSL→SPIR-V and uses /MT | sha256 `48de6c4f…b10f` |
| `dist-win-vulkan.patch` | Opt-in `LBP_RSX_BACKEND=vulkan` distribution pipeline (`lbp1:win-builder-vk`, `make dist-win-vulkan`, `dist/win-vulkan`), `win-builder-vk` compose service/image target, Vulkan launcher block, `d3d12` default unchanged | sha256 `0474ce86…97d2` |
| `launcher-vulkan.diff` | Reference diff of the generated Vulkan-package launcher vs the common launcher (`docker/dist-win/LittleBigRecomp.bat` itself is unchanged) | reference only |
| `docs/VULKAN_WINDOWS.md` | This document | updated each milestone |

No game data is included in any deliverable. All ps3recomp changes stay as
patches under `docker/patches/` (applied by the dist-win pipeline to a
`git archive origin/lbp` snapshot); the ps3recomp submodule checkout is never
edited. `littlebigrecomp-vkwin.patch` is not needed: the PS3RECOMP compile
definitions/link dependencies propagate to `LittleBigRecomp` through
`ps3recomp_runtime`.

## Design: one renderer per executable (compile-time selection)

There is **no run-time backend selector, no `PS3RECOMP_RSX_BACKEND`
environment variable, no fallback, and no executable containing both
backends.** Each Windows exe contains exactly one RSX renderer:

- `ps3recomp/CMakeLists.txt` gets a CMake cache string
  `PS3RECOMP_RSX_BACKEND` (default `d3d12` on `WIN32`, values `d3d12` or
  `vulkan`; anything else is a configure-time `FATAL_ERROR`).
  - `PS3RECOMP_RSX_BACKEND=d3d12`: exactly the previous Windows build —
    `rsx_d3d12_backend.c` and the D3D12 live-draw engine compile, no Vulkan
    sources, no glslang/SPIRV-Tools lookup or link.
  - `PS3RECOMP_RSX_BACKEND=vulkan`: `rsx_vulkan_backend.c` +
    `rsx_shader_spirv.cpp` (+ glslang/SPIRV-Tools) compile and
    `rsx_d3d12_backend.c` is excluded from `HLE_SOURCES`; `rsx_live_draw.c`
    takes its existing no-D3D12 stub branch because `PS3RECOMP_RSX_VULKAN` is
    defined; the runtime links `user32` and uses the static CRT (`/MT`) to
    match the cross-built glslang/SPIRV-Tools libs. The resulting PE has no
    `d3d12.dll`/`dxgi.dll` imports; `vulkan-1.dll` is still loaded at run time
    with `LoadLibraryA` (no `vulkan-1.dll` import, no `vulkan-1.lib` link).
  - `-DPS3RECOMP_RSX_VULKAN=ON` on Windows is rejected with a message pointing
    at `PS3RECOMP_RSX_BACKEND=vulkan` (the check is hoisted outside the
    non-empty `PS3RECOMP_RSX_BACKEND` branch, so an empty
    `-DPS3RECOMP_RSX_BACKEND=` with `-DPS3RECOMP_RSX_VULKAN=ON` is fatal too).
  - Linux keeps the existing `-DPS3RECOMP_RSX_VULKAN=ON` option (used by the
    `lbp1:linux-vk` smoke/ctest); `PS3RECOMP_RSX_BACKEND` is a Windows-facing
    switch that also works on Linux if explicitly set (`vulkan` enables the
    same Vulkan build there).
  - On Windows, the `find_package(glslang)` result must expose
    the `SPIRV-Tools-opt` target (glslang built with `ENABLE_OPT=ON`), otherwise
    configure fails with a message to apply `win-builder-glslang.patch` —
    preventing a silently non-legalized HLSL→SPIR-V build.
- `runtime/ppu/tests/boot_main.cpp` selects the backend at compile time:
  `#if defined(_WIN32) && defined(PS3RECOMP_RSX_VULKAN)` calls
  `rsx_vulkan_backend_*`, else `rsx_d3d12_backend_*`. **Vulkan init failure is
  fatal**: the Vulkan backend logs the specific reason, `boot_main` logs
  `[rsx] FATAL: Vulkan backend init failed; no renderer to continue with`,
  shows a Win32 `MessageBoxA` error and calls `exit(1)`. There is no silent
  fallback because a Vulkan-only exe contains no D3D12 renderer to fall back
  to; users who need D3D12 run the D3D12 package (`dist/win-d3d12`).
- `vk_win_smoke.exe` (built only when `PS3RECOMP_BUILD_TESTS=ON`, `WIN32`,
  Vulkan backend selected) drives the Vulkan backend directly through the same
  `cellGcm` → RSX → backend calls as `ps3recomp_host --draw`
  (`cellGcmSetupContext`, `cellGcmSetDisplayBuffer`, big-endian NV4097 clear +
  red triangle, FIFO process, flip ticks, present, centre-pixel readback).
  Arguments are parsed strictly (`--frames=N` via `strtol` with full-string /
  range check, `--clear`, `--help`); unknown arguments fail closed (exit 2).
  It also verifies that a second `rsx_vulkan_backend_init` returns `-1`
  without disturbing the live backend.
- `libs/video/rsx_vulkan_backend.[ch]` keeps the M1/M2 Win32 work (native
  Win32 window, UTF-8→UTF-16 title, UTF-8 titlebar FPS/draws update,
  `LoadLibraryA("vulkan-1.dll")`, `VK_KHR_win32_surface`, voided loader
  pointers after `FreeLibrary`, class ownership, `_countof`) plus M3's
  minimize-retry: a lost swapchain is recreated lazily on a later present when
  `GetClientRect` is non-empty (still-minimized presents are skipped quietly).

## M1 — Windows backend port (done, unchanged)

`libs/video/rsx_vulkan_backend.c` (whole-file `#ifndef _WIN32` removed):

- **Loader**: `LoadLibraryA("vulkan-1.dll")` + `GetProcAddress` on `_WIN32`;
  `dlopen("libvulkan.so.1"/"libvulkan.so")` + `dlsym` on POSIX; `FreeLibrary` /
  `dlclose` on shutdown. `VK_USE_PLATFORM_WIN32_KHR` is defined before
  `<vulkan/vulkan.h>`; `<vulkan/vulkan_win32.h>` included; `VK_NO_PROTOTYPES`
  stays so Vulkan 1.0 entry points are loaded at run time.
- **Win32 surface/window**: `RegisterClassExW` / `CreateWindowExW` /
  `DefWindowProcW`, `VK_KHR_surface` + `VK_KHR_win32_surface`,
  `vkCreateWin32SurfaceKHR`. Title converted UTF-8→UTF-16 with
  `MultiByteToWideChar(CP_UTF8)` (fallback `CP_ACP`) and copied with
  `lstrcpynW(..., _countof(s_vk.win_title))`. `WM_CLOSE`/`WM_DESTROY`/Esc close
  cleanly; `WM_SIZE` breaks to `DefWindowProcW`; resize is handled via
  `VK_ERROR_OUT_OF_DATE_KHR` and `GetClientRect`. Class unregistered only if
  this module registered it. `PS3RECOMP_VK_FULLSCREEN=1` borderless on the
  primary monitor; `PS3RECOMP_VK_HOLD=<sec>` uses `GetTickCount64`; titlebar
  FPS/draws/resolution refreshed once a second with `SetWindowTextW`; default
  window on for Windows (`PS3RECOMP_VK_WINDOW=0` keeps headless); POSIX SDL2
  window stays opt-in (`PS3RECOMP_VK_WINDOW=1`) and is compiled out on Windows.
- **Shutdown**: loader function pointers (including `pvkGetInstanceProcAddr`)
  are nulled after `FreeLibrary`/`dlclose`.
- `libs/video/rsx_vulkan_backend.h`: comments updated; no API change.
- `CMakeLists.txt` (M1 part): Vulkan option allowed on `WIN32` (APPLE still
  blocked); Vulkan headers found via the cross sysroot
  (`/opt/winsdk/include`); `find_package(glslang CONFIG QUIET)` also runs on
  Windows when the Vulkan backend is enabled; `user32` linked privately (a
  static library's PRIVATE dependency still propagates as `$<LINK_ONLY:...>`).

## M2 — `lbp1:win-builder-vk` image with glslang + SPIRV-Tools (done, updated in M4)

`win-builder-glslang.patch` (against `docker/win-builder/Dockerfile` and
`smoke.sh`, both xwin and mingw stages):

- New pinned args (commits from glslang 16.7.0's `known_good.json`):
  - `SPIRV_TOOLS_COMMIT=bae21b0eccf2959ae63addd37723403a30eb1070`,
    SHA-256 `a8dc95612d2d8f75b3b5a71030043f3bfb72e5038c446d6ca49a997b50482521`
  - `SPIRV_HEADERS_COMMIT=fb1379425b16e58dcbdda7be0f8604a7f5cdce78`,
    SHA-256 `392a1bdee677e72186fa1bebca50231bc66a3c266ea3288a8aec5f2ff61e0074`
  - glslang stays 16.7.0 (`68b6beb0…c04e`).
- glslang builds with `-DBUILD_EXTERNAL=ON -DENABLE_OPT=ON
  -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON`, with SPIRV-Tools/Headers
  unpacked under `External/spirv-tools` (+ `external/spirv-headers`); installs
  SPIRV-Tools/SPIRV-Tools-opt libs + CMake configs to `/opt/winsdk` (glslang's
  config now emits `find_dependency(SPIRV-Tools-opt)`).
- **M4 addition (static CRT)**: xwin glslang is configured with
  `-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded`. LittleBigRecomp links `/MT`
  (`littlebigrecomp-win.patch`); glslang built `/MD` failed lld-link with
  `/failifmismatch: RuntimeLibrary` (MT vs MD). The `smoke.sh` probe CMake
  sets the same `/MT` so its link check stays valid. `VERSION.txt` records
  SPIRV pins and `ENABLE_OPT=ON with SPIRV-Tools`.
- `smoke.sh` probe requires `find_package(SPIRV-Tools-opt CONFIG REQUIRED)` and
  links it; compiles HLSL vertex + textured fragment shaders through the same
  glslang API sequence as `rsx_shader_spirv.cpp` (`EShSourceHlsl`, Vulkan 1.0
  / SPIR-V 1.0, auto-map bindings/locations, `disableOptimizer=false`,
  `validate=true`) and validates both modules with
  `spvtools::SpirvTools::Validate(SPV_ENV_VULKAN_1_0)`.

Verification (M2 + M4 rebuild):

- `lbp1:win-builder-vk` built with `--build-arg ACCEPT_MSVC_LICENSE=yes
  --build-arg TOOLCHAIN=xwin`: current image `7f4b9d5e3b7f`, 2.28 GB
  (`sha256:7f4b9d5e3b7f81e01d22515658c8d2f1bce58013d0c7c69867e6288df96741fa`).
  The M2 image `5bb0e32b…` lacked `/MT` and is superseded.
- mingw stage: patched, **not rebuilt or tested** (xwin only); rebuild with
  `--build-arg TOOLCHAIN=mingw` plus the smoke script before claiming
  symmetric coverage.
- `smoke.sh` in `lbp1:win-builder-vk`: **smoke test PASSED** (probe /MT link
  against glslang + SPIRV-Tools-opt; ps3recomp runtime cross-build; 4 test
  exes).
- Probe executed under `lbp1:wine-runner` (with `SDL2.dll` alongside):
  `HLSL -> SPIR-V OK: vertex 143 words, fragment 172 words; SPIRV-Tools
  validation OK`, exit 0.
- `git apply --check` of both `win-builder-glslang.patch` and
  `ps3recomp-lbp-vkwin.patch` against fresh base copies: **OK**.

## M3 (revised) — compile-time backend selection + `vk_win_smoke` (done)

`ps3recomp-lbp-vkwin-m3.patch` (full replacement for the committed version,
incremental after `ps3recomp-lbp-vkwin.patch`; 523 lines):

- `CMakeLists.txt`:
  - `PS3RECOMP_RSX_BACKEND` cache string (`d3d12` default on Windows,
    `d3d12|vulkan`, invalid values fatal), mapping to
    `PS3RECOMP_RSX_VULKAN_ENABLED`; Linux `PS3RECOMP_RSX_VULKAN` preserved;
    Windows `PS3RECOMP_RSX_VULKAN=ON` rejected with a pointer to
    `PS3RECOMP_RSX_BACKEND=vulkan`.
  - Vulkan sources (`rsx_vulkan_backend.c`, `rsx_shader_spirv.cpp`) selected
    only for the Vulkan backend; on Windows Vulkan builds
    `rsx_d3d12_backend.c` is filtered out of `HLE_SOURCES`.
  - `find_package(glslang)` runs when Vulkan is enabled; Windows Vulkan builds
    require the `SPIRV-Tools-opt` target, failing configure with guidance if
    the image's glslang lacks legalization.
  - Vulkan builds link `user32` (`PRIVATE`) and set `MSVC_RUNTIME_LIBRARY` to
    `MultiThreaded` on `ps3recomp_runtime` and `vk_win_smoke` to match the
    `/MT` glslang/SPIRV-Tools libs (and the LBP exe).
  - New `vk_win_smoke` executable target under tests when `WIN32` + Vulkan
    backend selected (sources `runtime/host/vk_win_smoke.c`,
    `runtime/host/host_stubs.c`).
- `libs/video/rsx_live_draw.c`: `#if !defined(_WIN32) ||
  defined(PS3RECOMP_RSX_VULKAN)` selects the existing no-D3D12 stub branch on
  a Vulkan-only Windows build, so `cellGcmSys.c`/`rsx_null_backend.c`'s live
  draw references resolve without pulling any D3D12 object.
- `libs/video/rsx_vulkan_backend.c`: minimize-retry (see Design) and a
  double-init guard in `rsx_vulkan_backend_init` (`if (s_vk.device ||
  s_vk.instance || s_vk.lib) { VK_LOG("backend already initialised\n");
  return -1; }`).
- `runtime/ppu/tests/boot_main.cpp`: compile-time `#if` between
  `rsx_vulkan_backend_*` (`PS3RECOMP_RSX_VULKAN` defined) and
  `rsx_d3d12_backend_*`; Vulkan init failure logs `[rsx] FATAL: Vulkan backend
  init failed...`, shows `MessageBoxA` and exits 1; D3D12 path untouched.
- `CMake` Windows option check: `if(WIN32 AND PS3RECOMP_RSX_VULKAN)` fatal is
  hoisted after the backend-value if/else, so it fires even with an empty
  `PS3RECOMP_RSX_BACKEND`; verified via `-DPS3RECOMP_RSX_BACKEND=
  -DPS3RECOMP_RSX_VULKAN=ON` (FATAL), `-DPS3RECOMP_RSX_BACKEND=bogus` (FATAL)
  and default `d3d12` + `PS3RECOMP_RSX_VULKAN=ON` (FATAL).
- `runtime/host/vk_win_smoke.c` (new) + target: strict argument parsing,
  direct Vulkan backend calls, clear+triangle pixel assertion, double-init
  check, frame dump through the backend's `PS3RECOMP_VK_DUMP`/`_EVERY` knobs.

### M3 verification (re-run against the compile-time design)

- Fresh `git archive origin/lbp` in the required order
  `ps3recomp-lbp-win.patch` -> `ps3recomp-lbp-gfxfix.patch` ->
  `ps3recomp-lbp-paths.patch` -> `ps3recomp-lbp-vkwin.patch` ->
  replacement `ps3recomp-lbp-vkwin-m3.patch`: `git apply --check` **OK**.
  Also applies cleanly without the gfxfix/paths patches; a standalone Vulkan
  `vk_win_smoke` build with all of them applied succeeds. New
  `littlebigrecomp-win-vkcond.patch` applies after
  `littlebigrecomp-win.patch` + `littlebigrecomp-win-paths.patch`.
- Vulkan-only configure/build in `lbp1:win-builder-vk`
  (`-DPS3RECOMP_RSX_BACKEND=vulkan -DPS3RECOMP_BUILD_TESTS=ON`): compile object
  list contains `rsx_vulkan_backend.c.o`, `rsx_shader_spirv.cpp.o`, and **no**
  `rsx_d3d12_backend.c.o`; `vk_win_smoke.exe` (7,855,616 bytes, static CRT,
  sha256 `30beb58e…5ab7`) imports only `KERNEL32.dll` and `USER32.dll` — no
  `d3d12.dll`, no `dxgi.dll`, no `vulkan-1.dll`.
- D3D12-only configure (default `PS3RECOMP_RSX_BACKEND=d3d12`): no
  `rsx_vulkan_backend.c`, no `rsx_shader_spirv.cpp`, no `vk_win_smoke` target;
  `strings` on the linked test exe has zero `vulkan`/`glslang`/`SPIRV` hits.
  Invalid value (`metal`) and `-DPS3RECOMP_RSX_VULKAN=ON` on Windows both fail
  configure with clear messages. `boot_main.cpp` compiles with and without
  `/DPS3RECOMP_RSX_VULKAN` (clang-cl).
- `vk_win_smoke.exe` under `lbp1:wine-runner` (Wine 11 + lavapipe):
  windowed (`PS3RECOMP_VK_DUMP=frame.ppm`, `--frames=2`): **PASS** — Win32 HWND
  + 2 surface extensions, `window swapchain 1280x698, 4 images, format 44`,
  clear `0xFF101830 OK`, `presented pixel 0xFFFF0000 OK`, frame PPM centre
  `(255,0,0)`; headless (`PS3RECOMP_VK_WINDOW=0`): **PASS**; double init logged
  `backend already initialised` and returned -1 (smoke continued and passed).
  Argument checks: `--frames=bogus`, `--frames=12x`, `--bogus` and the removed
  `--expect=fallback` all fail closed with exit 2.
- Linux regression (`lbp1:linux-vk` smoke): **SMOKE OK**, ctest **8/8**,
  `test_shader_msl`, all headless Vulkan host modes and the Xvfb window test.
- **Superseded**: the earlier M3 commit's run-time `PS3RECOMP_RSX_BACKEND`
  env selector, `rsx_backend_select.[ch]`, D3D12 fallback and its Wine tests
  (`--expect=fallback`, `PS3RECOMP_VK_DEVICE=999`) are gone; the replacement
  patch contains no selector and no fallback.

## M4 — LBP Vulkan/D3D12 packages, Wine/lavapipe run, pipeline patch (done)

### Two separate real LBP builds

Built with the real `docker/scripts/container/dist-win.sh` flow from the
committed snapshot + the current committed patch set (`win`, `gfxfix`, `paths`,
`littlebigrecomp-win`, `littlebigrecomp-win-paths`) plus our patches
(`vkwin`, replacement `vkwin-m3`, and — Vulkan only —
`littlebigrecomp-win-vkcond`). Both builds reused the same lift tree: the lift
cache key `PATCH_HASH` is the base patch list for **both** backends
(`a94da4b6620fb7514a885651eab1ad4ba7f2239a1f24c83637c1b025a2958699`, identical
to the committed D3D12 pipeline formula), and both pipeline logs say
`Reusing lifted tree ... (marker matches EBOOT/ps3recomp/patches)`. The
Vulkan-only patches are recorded separately in `vk_patch_sha256`
(`b659d4bb3d0e8540c2aa8b525fbd2af3123c6f6af5aae5e9ea6ab1bc3b75489a`) and
build-info.txt, so `make dist-win` marker semantics are unchanged.

| Variant | Pipeline / image | Output (tmp) | Exe SHA-256 | Size | Static imports |
|---|---|---|---|---|---|
| D3D12 (default) | `LBP_RSX_BACKEND=d3d12`, `lbp1:win-builder` | `dist/win/` and `dist/win-d3d12/` | `c3d90d89f52eb93339dbe49faa30f5d39baa8e699397350e6fd409c12b039515` | 148,631,552 B | `D3DCOMPILER_47 GDI32 KERNEL32 USER32 WINMM WS2_32 XINPUT1_4 bcrypt d3d12 dxgi ole32` |
| Vulkan | `LBP_RSX_BACKEND=vulkan`, `lbp1:win-builder-vk` | `dist/win-vulkan/` | `52e3a547d383754bfdbd0213f2c79199628541728adbda1f2189518c35266504` | 155,833,856 B | `GDI32 KERNEL32 USER32 WINMM WS2_32 XINPUT1_4 bcrypt ole32` |

`strings`/`llvm-objdump` evidence (final exes):

- **Vulkan exe**: `vulkan-1.dll` string present (run-time `LoadLibraryA`, no
  static import), `d3d12.dll` string **0** hits, `D3D12CreateDevice` **0**
  hits, glslang/SPIRV strings present (guest programs built in); no
  `vulkan-1.dll` in the PE import table (the pipeline explicitly rejects a
  static `vulkan-1.dll` import). `littlebigrecomp-win-vkcond.patch` makes the
  LittleBigRecomp CMake `d3d12 dxgi d3dcompiler` link libraries conditional on
  `PS3RECOMP_RSX_BACKEND` (passed from the pipeline as
  `-DPS3RECOMP_RSX_BACKEND=vulkan` for the Vulkan build, applied after
  `littlebigrecomp-win.patch` and `littlebigrecomp-win-paths.patch`).
- **D3D12 exe**: imports are the same set as before (`d3d12`, `dxgi`,
  `d3dcompiler_47`, etc.); `vulkan-1.dll` string **0** hits, glslang/SPIRV
  **0** hits.

The D3D12 build applies exactly the unmodified D3D12 patch list/CMake flags
(the patched container script selects Vulkan only when
`LBP_RSX_BACKEND=vulkan`) and the existing `dist/win` output path stays valid;
the new D3D12 output is also copied to `dist/win-d3d12`.

### `dist-win-vulkan.patch` (against `Makefile`, `docker/compose.yml`,
`docker/scripts/{_common,build-images,dist-win}.sh`,
`docker/scripts/container/dist-win.sh`)

- `Makefile`: adds `win-builder-vk` to `IMAGES` and applies the xwin/MSVC
  licence build args to `image-win-builder-vk` too; adds
  `dist-win-vulkan: LBP_RSX_BACKEND=vulkan bash docker/scripts/dist-win.sh`;
  `dist-win` stays the D3D12 default.
- `docker/compose.yml`: new `win-builder-vk` service (image
  `lbp1:win-builder-vk`, profile `windows`, same `./win-builder` build context
  and `TOOLCHAIN=xwin`/`ACCEPT_MSVC_LICENSE=yes` args, same mounts).
- `docker/scripts/_common.sh` / `build-images.sh`: `win-builder-vk` known,
  profile `windows`, build context resolved to `docker/win-builder` with the
  same build args, included in `all`.
- `docker/scripts/dist-win.sh` (host): accepts `LBP_RSX_BACKEND=d3d12|vulkan`
  (default `d3d12`; `LBP_VULKAN=1` shorthand); chooses `win-builder` /
  `win-builder-vk` and `out/dist-win` / `out/dist-win-vulkan`; forwards
  `LBP_RSX_BACKEND` and `LBP_DIST_PKG`; copies D3D12 output to `dist/win` and
  `dist/win-d3d12`, Vulkan output to `dist/win-vulkan`.
- `docker/scripts/container/dist-win.sh`:
  - validates the backend; requires the Vulkan-only patches
    (`ps3recomp-lbp-vkwin.patch`, `ps3recomp-lbp-vkwin-m3.patch`,
    `littlebigrecomp-win-vkcond.patch`) when `vulkan`.
  - `PATCH_HASH` is the base five-patch list for **both** backends (lift cache
    semantics unchanged; Vulkan reuses the D3D12 lift tree). `VK_PATCH_HASH`
    hashes the three Vulkan-only patches for build-info.
  - applies `ps3recomp-lbp-win`, `gfxfix`, `paths` then (Vulkan only)
    `ps3recomp-lbp-vkwin`, `ps3recomp-lbp-vkwin-m3`; LittleBigRecomp gets
    `littlebigrecomp-win`, `littlebigrecomp-win-paths` then (Vulkan only)
    `littlebigrecomp-win-vkcond`.
  - passes `-DPS3RECOMP_RSX_BACKEND=vulkan` (empty-array expansion guarded with
    `${RSX_CMAKE_ARGS[@]+"${RSX_CMAKE_ARGS[@]}"}`) and checks configure output
    for the Vulkan backend and `guest programs available`.
  - appends a `rem --- 6c. Vulkan RSX backend ...` block to the Vulkan package
    launcher; neutralises the D3D12-only frame-dump knob lines and the
    `:dumps_ready` stanza (all annotated
    `rem [vulkan-package: D3D12-only, inert]`, CRLF preserved); asserts the
    apostrophe-safe PowerShell launch line is byte-identical to the committed
    launcher and fails closed if anchors drift. The D3D12 package launcher is
    byte-identical to `docker/dist-win/LittleBigRecomp.bat`.
  - rejects a static `vulkan-1.dll` import; adds `rsx_backend` and
    `vk_patch_sha256` to build-info.txt.
- **Image prerequisite / recommendation**: `win-builder-vk` builds from
  `docker/win-builder`, so `win-builder-glslang.patch` must be applied to
  `docker/win-builder` in the repo. **Recommended: apply it for everyone**
  (switch `docker/win-builder` itself to the glslang+SPIRV-Tools static-CRT
  build); the D3D12-only exe is unaffected (it does not link glslang), and
  then both `make image-win-builder` and `make image-win-builder-vk` work from
  a clean checkout. Until then, `make dist-win-vulkan` needs a prebuilt
  `lbp1:win-builder-vk` image.

### Best-effort Wine/lavapipe run of the real Vulkan LBP exe

Staged game root (short path inside the container): `/g/LittleBigRecomp.exe`,
`/g/PS3_GAME -> /disc/PS3_GAME` (symlink to `lbp1disc/PS3_GAME`, mounted
read-only at `/disc`), `/g/hdd/PS3_GAME -> /disc/PS3_GAME`, `/g/logs`; frames
mounted at `/f`. Env: `PS3_VFS_ROOT=Z:\g\hdd`, `SPU_INTERP_UNLIFTED=1`,
`PS3_NET_SOCKETS=1`, `PS3RECOMP_VK_GUEST_PROGRAMS=1`,
`PS3RECOMP_VK_DUMP=Z:\f\frame.ppm`, `PS3RECOMP_VK_DUMP_EVERY=30`; exe argument
`Z:\g\PS3_GAME\USRDIR\EBOOT.elf`; `timeout -k 5 115 run-win ...` under
`lbp1:wine-runner` (Wine 11 + lavapipe). The dump path is a single overwritten
PPM, snapshotted by the host every 2 s.

Results (final exe `52e3a5…6504`, current committed patches + ours):

- Log (`lbp-vulkan-wine.log` in the subtask tmp dir): `[boot] VFS root:
  Z:\g\hdd`; `PARAM.SFO` title `BCES00611`;
  `[RSX vulkan] window: Win32 HWND ... 2 surface extension(s)`,
  device `llvmpipe (LLVM 20.1.2, 256 bits)`,
  `[RSX vulkan] guest programs: on (HLSL -> SPIR-V through glslang)`,
  `window swapchain 1280x698, 4 images, format 44`,
  `register-file draw engine path`,
  `offscreen target 1280x720 ready, depth format 130 (LittleBigPlanet™)`,
  `[rsx] backend init OK -- window open`.
- **Rendering**: with the current committed path/save patches the first-boot
  flow settles on the **"Important Information"** startup screen (sunburst
  `!?` icon, "Don't switch off your system when you see this symbol or when
  the HDD access indicator is flashing." and pad glyph), rendered through the
  Vulkan draw engine with guest programs. Words are correct and legible, with
  residual blur/ghosting from the non-native font scaling (not pixel-perfect).
  This is better than the D3D12 missing-glyph/block failure observed in the
  historical `logs/screenshot1.png` ("Profile is Corrupt" dialog); that
  screenshot **predates** the later D3D12 ddx/ddy font-vertex fix now committed
  as `ps3recomp-lbp-gfxfix.patch`, so the A/B against `screenshot1.png` is
  historical, not a current D3D12 comparison. An earlier M4 build (before the
  other agents' committed patch set, exe `639e8e…2773`) reached the "Profile
  is Corrupt" dialog with the same legible-text/residual-blur characteristics;
  the current build pauses on the Important Information screen because no pad
  input is scripted. Representative PNGs (relative to the subtask tmp dir, not
  committed):
  - `frames/snap-022.png` (final run, "Important Information", 1280x720;
    `frames/snap-003.png` … `frames/snap-022.png` are the 19 complete frames
    converted from 22 content-changing dumps; 3 mid-write PPM copies skipped).
- **Errors / shader translation**: no `PSO FAIL`, no `translation failed`, no
  `decompile failed`, no `vk... failed` for the whole run. 6 unique guest
  pipelines created, all `-> ok` (`guest vp 31, fp 48/23/72 ...`). Only
  expected missing optional saves/logs.
- The process stayed alive until the 115 s timeout on the Information screen
  (expected; no input scripted). Content-changing dumps spanned ~45 s
  (~22 dumps × 30 presents ≈ 14 fps under lavapipe while the screen animated;
  the earlier dialog run logged ~15 fps over ~113 s / 57 dumps).
- **D3D12 Wine A/B**: performed earlier with the D3D12 package
  (`CELLMARK_DUMP=12`, `CELLMARK_DUMP_DIR=Z:\f`, 50 s) — Wine+vkd3d starts and
  creates the device, but the baseline D3D12 backend logs 15 × `[FP] PSO FAIL
  (fp=0x0559BE81, 0x80070057)` plus `vkd3d-proton ... dxil-spirv: Failed to
  remap SRV 0:4 / Failed to convert function`, and all dumped frames are the
  clear colour `(0,0,26)` (`frames/d3d12/frame_011.png`). The D3D12
  diagnostics patch is another agent's work and was not part of the A/B; the
  current D3D12 build's imports were re-checked unchanged.
- **Unverified**: real Windows GPU driver (the user's RTX 4070 SUPER remains
  the validation authority), interactive window resize/minimize behaviour,
  gameplay beyond the startup screens, input and audio, and full-playthrough
  vertex-texture/depth-only paths.

## Known limitations

From `ps3recomp/docs/BUILDING.md` and this port:

- Not handled yet on the Vulkan draw-engine path (logged once when reached):
  vertex-texture units, colour targets other than RGBA8 and RGBA16F (FP16 HDR
  target), depth-only passes, stencil on the vtable path, and depth snapshots
  on devices whose depth format is neither `D32_SFLOAT` nor
  `D32_SFLOAT_S8_UINT`.
- Fixed-function (vtable) Vulkan path supports only unit 0 nearest/ wrap
  sampling, no blend/stencil depth-bounds, and no surfaces; the Vulkan package
  launcher enables `PS3RECOMP_VK_GUEST_PROGRAMS=1` so LBP uses the draw
  engine. Cube maps/vertex textures on the vtable guest path fall back to the
  fixed-function path.
- Every clear/draw/present is submitted synchronously and waited on (correct
  first, fast later); lavapipe measured ~15 fps on the static dialog frame and
  is not a performance reference.
- `RSX_LIVE_DRAW=1` (D3D12-only live engine) is not available in the Vulkan
  exe; `rsx_live_draw.c` compiles to no-op stubs.
- Vulkan init failure is fatal in the Vulkan exe (message box + log + exit 1);
  there is no fallback to the D3D12 renderer in the same exe by design. Use
  the D3D12 package if Vulkan is unavailable.
- Minimize→headless was replaced by lazy swapchain retry on Windows; the retry
  path is implemented/reviewed but not exercised interactively under Wine.
- Only Vulkan 1.0 core entry points; BC texture support requires the device
  feature; macOS Metal is unchanged; Linux keeps its opt-in
  `PS3RECOMP_RSX_VULKAN=ON` SDL2/null-host behavior.
- The mingw `win-builder` variant was not rebuilt/tested with the updated
  glslang patch.
- Non-pipeline D3D12 callers are not adapted to the compile-time Vulkan
  build: e.g. `runtime/host/host_main.c` (and any standalone test/template
  that calls `rsx_d3d12_backend_*` directly) still assumes the D3D12 backend
  unconditionally. They are not built or linked by the LBP dist-win pipeline;
  the D3D12 build is unaffected.

## How to try the Vulkan build on Windows (RTX 4070 SUPER)

1. Repo setup (once): have `win-builder-glslang.patch` applied to
   `docker/win-builder` (recommended for both images), have the updated
   `ps3recomp-lbp-vkwin-m3.patch` and `littlebigrecomp-win-vkcond.patch` in
   `docker/patches/`, and apply `dist-win-vulkan.patch` to the
   Makefile/compose/scripts. The API contract
   is compile-time: there is no backend environment variable to set.
2. Build the image: `make image-win-builder-vk` (requires Docker, xwin MSVC
   licence consent already recorded; image ≈ 2.3 GB).
3. Build the packages (once, on the Linux host):
   - D3D12 default: `make dist-win` → `dist/win/` (and `dist/win-d3d12/`).
   - Vulkan: `make dist-win-vulkan` → `dist/win-vulkan/`.
4. Put the contents of `dist/win-vulkan/` (`LittleBigRecomp.exe`,
   `LittleBigRecomp.bat`, `README-WIN.txt`, `EBOOT.elf.sha256`) directly in
   your game root next to `PS3_GAME\`, `PS3_UPDATE\` and `PS3_DISC.SFB`
   (same layout as the D3D12 package; keep the extracted disc files as-is).
   The launcher creates `hdd\PS3_GAME` as a junction and the `logs\` folder.
5. Double-click `LittleBigRecomp.bat`. The Vulkan package launcher sets
   `PS3RECOMP_VK_GUEST_PROGRAMS=1` for you; optional diagnostics are commented
   in the launcher (`PS3RECOMP_VK_WINDOW=0`, `PS3RECOMP_VK_DEVICE=0`,
   `PS3RECOMP_VK_DUMP=logs\frame.ppm`, `PS3RECOMP_VK_DUMP_EVERY=30`) —
   uncomment to capture frames or pick a device. The window title embeds the
   game title and FPS/draws like the D3D12 build.
6. Confirm the log (`logs\run-*.log`) shows `[RSX vulkan] guest programs: on
   (HLSL -> SPIR-V through glslang)`, `register-file draw engine path`, and
   `[rsx] backend init OK -- window open`. If Vulkan cannot start, the log
   shows the specific `[RSX vulkan]` reason followed by
   `[rsx] FATAL: Vulkan backend init failed; no renderer to continue with`
   and an error message box, then exits (use `dist/win-d3d12/` in that case).
7. What to send back after trying it: the `logs\run-*.log` file, your GPU and
   driver version (`dxdiag` or `nvidia-smi`), whether the dialog/logo/intro
   renders and any text/graphical corruption, approximate FPS (window title),
   and optionally PPMs captured with `PS3RECOMP_VK_DUMP` /
   `PS3RECOMP_VK_DUMP_EVERY=30` (say which frame numbers). Quit with Esc or
   close the window; if it hangs, note the last lines of the log.

**Recommended default**: keep `d3d12` as the default (`make dist-win`,
`dist/win`, `PS3RECOMP_RSX_BACKEND` default) until the Vulkan package has been
validated on real Windows GPU drivers. Offer `dist/win-vulkan` as the opt-in
Vulkan package now; if the RTX 4070 SUPER run is clean, Vulkan can be made the
default Windows backend in a follow-up by flipping the default
`PS3RECOMP_RSX_BACKEND` value (the pipeline then needs `win-builder-vk` by
default).

## Mapping to the later deko3d/Switch backend

The Vulkan path is the stepping stone to deko3d: the shared draw engine
(`rsx_draw_engine.*`) interprets the guest register file once; guest shaders
are decompiled to HLSL and translated to SPIR-V through glslang
(`rsx_shader_spirv.cpp`), with SPIRV-Tools legalization (verified in
`lbp1:win-builder-vk`). A future offline Switch step can dump every distinct
SPIR-V module encountered, run spirv-cross SPIR-V → GLSL offline, and compile
with devkitPro `uam` to `.dksh`; deko3d then becomes a fourth `rsx_backend`
behind the same `rsx_commands.h` backend callback interface, using the same
explicit command-buffer/ownership model as the Vulkan backend (synchronous
submission, explicit images/pipelines, Win32 bits confined to the Windows
window seam). The compile-time one-backend-per-exe rule also matches the
Switch target (no D3D12/Vulkan loader in the NRO).
