# Vulkan RSX backend on Windows (LBP1 / ps3recomp lbp snapshot)

Status: **M1 complete; M2–M4 pending** (milestones are reviewed/committed by the
orchestrator between steps).

This document is the deliverable describing the Windows port of ps3recomp's
Vulkan RSX backend, the runtime backend selection, the `lbp1:win-builder-vk`
image variant (glslang with SPIRV-Tools), the LBP launcher opt-in, verification
evidence, known limitations, and the path to the later deko3d/Switch backend.

## Deliverables (produced incrementally)

| File | Purpose | Status |
|---|---|---|
| `ps3recomp-lbp-vkwin.patch` | Incremental patch on top of `origin/lbp` + `docker/patches/ps3recomp-lbp-win.patch` | M1 part 1 written |
| `win-builder-glslang.patch` | Patch against `docker/win-builder/` for a glslang-with-SPIRV-Tools image variant | pending (M2) |
| `littlebigrecomp-vkwin.patch` | If needed, build-glue changes for the LBP exe | pending (M3/M4) |
| `dist-win-vulkan.patch` | `LBP_VULKAN=1` support in `docker/scripts/container/dist-win.sh` + `Makefile` | pending (M4) |
| launcher patch | commented backend env lines in `docker/dist-win/LittleBigRecomp.bat` (CRLF) | pending (M4) |
| `docs/VULKAN_WINDOWS.md` | this document | updated each milestone |

No game data is included in any deliverable. All source changes stay as patches
under `docker/patches/` applied by the `dist-win` pipeline; the ps3recomp
submodule checkout is never edited.

## M1 — Windows port compiles (done)

### Changes in `ps3recomp-lbp-vkwin.patch` (part 1)

`libs/video/rsx_vulkan_backend.c` (removed the whole-file `#ifndef _WIN32`):

- **Loader**: `LoadLibraryA("vulkan-1.dll")` + `GetProcAddress(..., "vkGetInstanceProcAddr")`
  on `_WIN32`; `dlopen("libvulkan.so.1"/"libvulkan.so")` + `dlsym` kept on POSIX.
  `FreeLibrary` vs `dlclose` on shutdown. Failure logs the `GetLastError()` code.
  `VK_USE_PLATFORM_WIN32_KHR` is defined before `<vulkan/vulkan.h>`;
  `<vulkan/vulkan_win32.h>` is included on Windows. `VK_NO_PROTOTYPES` stays, so
  the backend still links only Vulkan headers and loads every entry point
  through `vkGetInstanceProcAddr` / `vkGetDeviceProcAddr` (Vulkan 1.0 core).
- **Win32 surface/window**: native Win32 window (`RegisterClassExW` /
  `CreateWindowExW` / `DefWindowProcW`) with `VK_KHR_surface` +
  `VK_KHR_win32_surface` and `vkCreateWin32SurfaceKHR` (added to the WSI
  function table via `VK_WSI_PLATFORM_FNS`). No SDL2 dependency on Windows.
  - UTF-8 game title (`PARAM.SFO`/`PS3_TITLE`/`boot_main` `_title`) is converted
    with `MultiByteToWideChar(CP_UTF8)` (falls back to `CP_ACP`) and passed to
    `CreateWindowExW`.
  - Close behaviour mirrors the D3D12 backend: `WM_CLOSE`/`WM_DESTROY`/Esc set
    `window_closed`, `PostQuitMessage`, pump returns `-1`; shutdown tears the
    window down cleanly. `WM_SIZE` is accepted; a resize surfaces as
    `VK_ERROR_OUT_OF_DATE_KHR` and recreates the swapchain from `GetClientRect`
    (clamped to surface caps).
  - Titlebar stats: `FPS`/`draws`/resolution updated once a second via
    `SetWindowTextW`, like the D3D12 backend (`GetTickCount64` timing).
  - `PS3RECOMP_VK_FULLSCREEN=1` uses a borderless top-level window on the
    primary monitor; `PS3RECOMP_VK_HOLD=<sec>` uses `GetTickCount64`.
  - Window default on Windows: **on** (a Windows game expects a visible window
    like D3D12); `PS3RECOMP_VK_WINDOW=0` keeps it headless. Off Windows the
    existing opt-in semantics (`PS3RECOMP_VK_WINDOW=1`) are unchanged, so the
    Linux `ps3recomp_host` tests stay headless by default and the SDL2/Xvfb
    window test stays opt-in.
- **Platform-neutral nit**: no POSIX calls, no `long`/`size_t` size assumptions
  were introduced; all Win32 calls are guarded; the SDL2 block is `#ifndef _WIN32`.
- `libs/video/rsx_vulkan_backend.h`: comments updated for Windows loader/window
  defaults (no API change).

`CMakeLists.txt`:

- `PS3RECOMP_RSX_VULKAN` is allowed on `WIN32`; `APPLE` remains a
  `FATAL_ERROR` (message updated). `find_path(PS3RECOMP_VULKAN_INCLUDE_DIR
  vulkan/vulkan.h)` finds `/opt/winsdk/include` under the Windows cross
  toolchain's `CMAKE_FIND_ROOT_PATH`.
- `find_package(glslang CONFIG QUIET)` now also runs when `PS3RECOMP_RSX_VULKAN`
  is enabled on Windows (it was inside `if(UNIX)`), so the guest-program
  translator (`rsx_shader_spirv.cpp` with `PS3RECOMP_HAVE_SPIRV_TRANSLATION=1`)
  is discovered/linked on the Windows cross build too.
- Under `WIN32`, the runtime links `user32` publicly for the native window API
  (the Vulkan loader is still runtime-loaded; no `vulkan-1.lib` import).

### M1 verification

- `git apply --check` of `ps3recomp-lbp-vkwin.patch` on a fresh
  `git archive origin/lbp` + `docker/patches/ps3recomp-lbp-win.patch`: **OK**.
- clang-cl (in `lbp1:win-builder`, xwin + clang-cl 20) CMake configure with
  `-DPS3RECOMP_RSX_VULKAN=ON`: **OK**
  (`Vulkan: RSX backend enabled (..., headers in /opt/winsdk/include)`,
  `Vulkan: guest programs available (glslang 16.7.0)`), and full
  `ps3recomp_runtime` static library cross-build: **OK**
  (`ps3recomp_runtime.lib`, 158/158 targets). Note: the existing
  `lbp1:win-builder` glslang is built `ENABLE_OPT=OFF`; that is only enough for
  the M1 compile check. M2 adds a variant built **with** SPIRV-Tools.
- Linux regression in `lbp1:linux-vk` (existing image smoke script, source
  mounted read-only): **SMOKE OK** — configure/build, `ctest` **8/8**,
  `test_shader_msl`, all headless Vulkan host modes (fixed-function and
  `PS3RECOMP_VK_GUEST_PROGRAMS=1`), and the SDL2 `PS3RECOMP_VK_WINDOW=1`
  window path under Xvfb + lavapipe.

## M2–M4 (pending)

- **M2**: `lbp1:win-builder-vk` image variant with glslang + SPIRV-Tools
  (`ENABLE_OPT=ON`, pinned/checksummed), `win-builder-glslang.patch`, smoke
  proving HLSL -> SPIR-V legalization works.
- **M3**: `PS3RECOMP_RSX_BACKEND=vulkan|d3d12` runtime selection + automatic
  fallback to D3D12 on Vulkan init failure, both backends in one exe, minimal
  `vk_win_smoke.exe` run under `lbp1:wine-runner` (Wine + lavapipe) with a
  correct frame dump.
- **M4**: real LBP exe cross-built with both backends, best-effort Wine/lavapipe
  run with `PS3RECOMP_RSX_BACKEND=vulkan PS3RECOMP_VK_GUEST_PROGRAMS=1`, frame
  dumps converted to PNG and compared to the D3D12 screenshot, launcher env
  opt-in lines + `dist-win-vulkan.patch`.
