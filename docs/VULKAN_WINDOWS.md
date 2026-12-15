# Vulkan RSX backend on Windows (LBP1 / ps3recomp lbp snapshot)

Status: **M1 complete; M2 complete; M3 complete; M4 pending** (milestones are
reviewed/committed by the orchestrator between steps).

This document is the deliverable describing the Windows port of ps3recomp's
Vulkan RSX backend, the runtime backend selection, the `lbp1:win-builder-vk`
image variant (glslang with SPIRV-Tools), the LBP launcher opt-in, verification
evidence, known limitations, and the path to the later deko3d/Switch backend.

## Deliverables (produced incrementally)

| File | Purpose | Status |
|---|---|---|
| `ps3recomp-lbp-vkwin.patch` | Incremental patch on top of `origin/lbp` + `docker/patches/ps3recomp-lbp-win.patch` | M1 + M2 review follow-ups (unchanged) |
| `ps3recomp-lbp-vkwin-m3.patch` | Incremental patch after `ps3recomp-lbp-vkwin.patch`: backend selection, `vk_win_smoke`, minimize retry | M3 written |
| `win-builder-glslang.patch` | Patch against `docker/win-builder/` for the glslang-with-SPIRV-Tools image variant | M2 written |
| `littlebigrecomp-vkwin.patch` | If needed, build-glue changes for the LBP exe | pending (M4; not needed so far) |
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
  - The window class is unregistered only if this module registered it
    (`class_registered`); `WM_SIZE` falls through to `DefWindowProcW`.
  - UTF-8 game title (`PARAM.SFO`/`PS3_TITLE`/`boot_main` `_title`) is converted
    with `MultiByteToWideChar(CP_UTF8)` (falls back to `CP_ACP`) and copied into
    `win_title` with `lstrcpynW(..., _countof(s_vk.win_title))` before
    `CreateWindowExW`.
  - Close behaviour mirrors the D3D12 backend: `WM_CLOSE`/`WM_DESTROY`/Esc set
    `window_closed`, `PostQuitMessage`, pump returns `-1`; shutdown tears the
    window down cleanly. `WM_SIZE` is accepted; a resize surfaces as
    `VK_ERROR_OUT_OF_DATE_KHR` and recreates the swapchain from `GetClientRect`
    (clamped to surface caps).
  - On shutdown the loader function pointers (`pvkGetInstanceProcAddr` and every
    loaded entry point) are nulled after `FreeLibrary`/`dlclose` so nothing can
    call into an unloaded module.
  - **Known limitation (minimize)**: minimizing the Win32 window makes the
    swapchain recreation fail (`window has no drawable area`), which logs and
    drops the run to headless permanently. Retrying the swapchain on a later
    present was deferred to M3 (implemented there, see below).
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
- Under `WIN32`, the runtime links `user32` privately for the native window API
  (the Vulkan loader is still runtime-loaded; no `vulkan-1.lib` import). A
  static library's PRIVATE link dependency still propagates as `$<LINK_ONLY:user32>`
  to executables; verified by linking a test exe with `PS3RECOMP_RSX_VULKAN=ON`.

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

## M2 — `lbp1:win-builder-vk` image with SPIRV-Tools legalization (done)

### `win-builder-glslang.patch`

Patches `docker/win-builder/Dockerfile` and `docker/win-builder/smoke.sh` in
place (both xwin and mingw stages):

- New pinned build args (SPIRV-Tools and SPIRV-Headers revisions taken from
  glslang 16.7.0's `known_good.json`):
  - `SPIRV_TOOLS_COMMIT=bae21b0eccf2959ae63addd37723403a30eb1070`,
    SHA-256 `a8dc95612d2d8f75b3b5a71030043f3bfb72e5038c446d6ca49a997b50482521`
    (`KhronosGroup/SPIRV-Tools` tarball)
  - `SPIRV_HEADERS_COMMIT=fb1379425b16e58dcbdda7be0f8604a7f5cdce78`,
    SHA-256 `392a1bdee677e72186fa1bebca50231bc66a3c266ea3288a8aec5f2ff61e0074`
    (`KhronosGroup/SPIRV-Headers` tarball)
  - glslang remains 16.7.0 (SHA-256 unchanged).
- Both glslang builds now fetch/verify SPIRV-Tools + SPIRV-Headers, unpack them
  into `External/spirv-tools` and `External/spirv-tools/external/spirv-headers`,
  and configure with `-DBUILD_EXTERNAL=ON -DENABLE_OPT=ON
  -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON` instead of
  `ENABLE_OPT=OFF`. Installs SPIRV-Tools/SPIRV-Tools-opt libs + CMake configs
  into `/opt/winsdk` alongside glslang (glslang's config now emits
  `find_dependency(SPIRV-Tools-opt)`).
- `VERSION.txt` adds `SPIRV-Tools=...`, `SPIRV-Headers=...` and records
  `ENABLE_OPT=ON with SPIRV-Tools`.
- `smoke.sh` probe:
  - CMake requires `find_package(SPIRV-Tools-opt CONFIG REQUIRED)` and fails if
    the `SPIRV-Tools-opt` target is absent, and links it.
  - `main.cpp` compiles HLSL vertex + textured fragment shaders through the
    same glslang API sequence as `libs/video/rsx_shader_spirv.cpp`
    (`EShSourceHlsl`, Vulkan 1.0/SPIR-V 1.0, auto-map bindings/locations,
    `SpvOptions.disableOptimizer=false` to run HLSL legalization,
    `opts.validate=true`), then validates both SPIR-V modules directly with
    `spvtools::SpirvTools::Validate(SPV_ENV_VULKAN_1_0)`.
  - The probe prints `HLSL -> SPIR-V OK: vertex N words, fragment N words;
    SPIRV-Tools validation OK` when executed; in the compiler-only image it is
    cross-built and linked, and execution was verified under `lbp1:wine-runner`
    (see below).

### M2 verification

- `lbp1:win-builder-vk` built from the patched context with
  `--build-arg ACCEPT_MSVC_LICENSE=yes --build-arg TOOLCHAIN=xwin`:
  **OK**, tag `lbp1:win-builder-vk` (image 2.27 GB, id
  `sha256:5bb0e32b2228c0685d31145b9b29a529460aad2d0dbbd2ee03023e418a6794b7`).
  `VERSION.txt`: xwin, glslang 16.7.0 `ENABLE_OPT=ON with SPIRV-Tools`,
  SPIRV-Tools `bae21b0…`, SPIRV-Headers `fb13794…`.
- mingw stage: patched but NOT rebuilt or tested in M2 (xwin only); rebuild with `--build-arg TOOLCHAIN=mingw` plus the smoke script before claiming symmetric coverage.
- `smoke.sh` inside `lbp1:win-builder-vk` on the M1+M2 snapshot (read-only):
  **smoke test PASSED** (probe links glslang + SPIRV-Tools-opt; ps3recomp
  runtime cross-build; 4 test exes built).
- Probe executed under `lbp1:wine-runner` (with `SDL2.dll` beside the exe):
  `HLSL -> SPIR-V OK: vertex 143 words, fragment 172 words; SPIRV-Tools
  validation OK`, exit 0.
- `find_package(glslang CONFIG REQUIRED)` with the new config + a
  `PS3RECOMP_RSX_VULKAN=ON` cross build: CMake reports
  `Vulkan: guest programs available (glslang 16.7.0)`; `ps3recomp_runtime.lib`
  and `sync_stress.exe` link (proves PRIVATE `user32` propagation).
- `git apply --check` of `win-builder-glslang.patch` against a fresh copy of
  `docker/win-builder` from the real repo: **OK**.
- `git apply --check` of the regenerated `ps3recomp-lbp-vkwin.patch` against a
  fresh `git archive origin/lbp` + `ps3recomp-lbp-win.patch`: **OK**.

### M2 review follow-ups folded into `ps3recomp-lbp-vkwin.patch`

- `WM_SIZE` now `break`s to `DefWindowProcW`.
- `class_registered` tracks whether this module registered the window class;
  `UnregisterClassW` only runs in that case.
- `lstrcpynW(..., _countof(s_vk.win_title))`.
- Loader entry points (and `pvkGetInstanceProcAddr`) nulled after
  `FreeLibrary`/`dlclose`.
- Stale `PS3RECOMP_VK_WINDOW=1` comments corrected (Windows default-on,
  `=0` headless; POSIX opt-in).
- `target_link_libraries(ps3recomp_runtime PRIVATE user32)` (was PUBLIC);
  verified by linking `sync_stress.exe` with `PS3RECOMP_RSX_VULKAN=ON`.
- Minimize→headless fallback kept and documented above as a known limitation
  (retry-on-next-present is an M3 candidate).

## M3 — run-time backend selection, fallback and `vk_win_smoke` (done)

Changes in `ps3recomp-lbp-vkwin-m3.patch` (incremental after
`ps3recomp-lbp-vkwin.patch`):

- **`libs/video/rsx_backend_select.[ch]`** (new): shared Windows backend
  selector used by both `runtime/ppu/tests/boot_main.cpp` (the LBP exe) and
  `vk_win_smoke`:
  - `PS3RECOMP_RSX_BACKEND=d3d12` (default, and used when unset) → D3D12.
  - `PS3RECOMP_RSX_BACKEND=vulkan` (also accepts `vk`) → Vulkan. If
    `rsx_vulkan_backend_init` fails (missing `vulkan-1.dll`, no usable device,
    window/surface/instance failure), logs
    `[rsx] Vulkan backend init failed; falling back to D3D12` once and
    initialises D3D12 instead; the Vulkan backend's own log lines name the
    specific cause.
  - Unknown values log a warning and use D3D12. If the build has no Vulkan
    backend compiled in, `vulkan` is ignored with a message.
  - `rsx_backend_select_present/pump_messages/shutdown` forwards to the active
    backend; `rsx_backend_select_is_vulkan()` reports which won. Off Windows
    the file compiles to inert stubs (no behaviour change for POSIX hosts).
- **`runtime/ppu/tests/boot_main.cpp`**: Windows RSX init now calls
  `rsx_backend_select_init/present/pump_messages` instead of hard-wiring
  `rsx_d3d12_backend_*`. With `PS3RECOMP_RSX_VULKAN=ON` both renderers are
  compiled into the same executable.
- **`libs/video/rsx_vulkan_backend.c`**: minimize-retry. A lost swapchain on
  Windows is no longer a permanent jump to headless: the window and surface
  survive, `vk_swapchain_lost` logs once that it will retry, and
  `vk_present_window` recreates the swapchain when `GetClientRect` reports a
  non-empty client area again (still minimized presents are skipped quietly).
- **`runtime/host/vk_win_smoke.c`** (new) + CMake target `vk_win_smoke`
  (built when `PS3RECOMP_BUILD_TESTS=ON`, `WIN32` and
  `PS3RECOMP_RSX_VULKAN=ON`): minimal Windows test exe with no POSIX/SDL
  dependencies that drives the same `cellGcm` → RSX → backend path as
  `ps3recomp_host --draw`: `cellGcmSetupContext`, `cellGcmSetDisplayBuffer`, a
  big-endian NV4097 command stream (clear `0xFF101830` + full-viewport red
  triangle), `cellGcm_rsx_process_fifo`, `cellGcmSetFlipCommand`,
  `cellGcmTickVBlank`/`TickFlip`, `cellGcm_take_flip_pending_synced`, present,
  and centre-pixel readback. Options: `--frames=N`, `--clear`,
  `--expect=vulkan|d3d12|fallback`.

### M3 verification

Built in `lbp1:win-builder-vk` with
`-DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-clangcl.cmake
-DPS3RECOMP_RSX_VULKAN=ON -DPS3RECOMP_BUILD_TESTS=ON`, target `vk_win_smoke`
(clang-cl, lld-link; 7,669,760-byte PE). `boot_main.cpp` also compiles cleanly
with clang-cl `/DPS3RECOMP_RSX_VULKAN` against a generated `ppu_recomp.h`.

Under `lbp1:wine-runner` (Wine 11 + lavapipe, fresh container per run):

| Case | Env / args | Result |
|---|---|---|
| Vulkan windowed + frame dump | `PS3RECOMP_RSX_BACKEND=vulkan PS3RECOMP_VK_DUMP=frame.ppm PS3RECOMP_VK_DUMP_EVERY=1`, `--frames=2` | **PASS**, exit 0: `window: Win32 HWND ... 2 surface extension(s)`, device `llvmpipe`, `window swapchain 1280x698, 4 images, format 44`, `clear colour ... 0xFF101830 OK`, `presented 1 frame(s)`, `presented pixel: 0xFFFF0000 (expected 0xFFFF0000) OK`, `[vk-smoke] PASS` |
| Frame dump contents | `frame.ppm` (1280x720 P6) | centre `(640,360)` = `(255,0,0)`, all 921,600 pixels `#FF0000` (triangle covers the viewport; converted to `frame.png`; dump code path + pixel readback agree) |
| Vulkan headless | `PS3RECOMP_VK_WINDOW=0`, `--frames=2`, dump `headless.ppm` | **PASS**, exit 0, centre `(255,0,0)` |
| Vulkan forced-device failure → D3D12 fallback | `PS3RECOMP_RSX_BACKEND=vulkan PS3RECOMP_VK_DEVICE=999 --expect=fallback` | **PASS**, exit 0: logs `PS3RECOMP_VK_DEVICE=999 is not a usable device`, `[rsx] Vulkan backend init failed; falling back to D3D12`, `[D3D12] Backend ready: 1280x720`, `fallback check: OK (Vulkan failed, D3D12 selected)` |
| Missing ICD failure path | `VK_ICD_FILENAMES=/nonexistent/icd.json VK_DRIVER_FILES=/nonexistent/icd.json`, `--expect=fallback` | Vulkan fails (`vkCreateInstance failed (VkResult -9)`), logs fallback; D3D12 then also fails (`CreateDXGIFactory1 failed`) because vkd3d-proton needs the same Vulkan ICD under Wine — fallback path fires, no renderer available in that configuration |
| Default selection (unset) | `--expect=d3d12` | **PASS**, exit 0, `selected backend: d3d12` |
| Unknown value | `PS3RECOMP_RSX_BACKEND=bogus --expect=d3d12` | **PASS**, exit 0, warning + D3D12 selected |

Not exercised under Wine: actual window minimize/restore (retry code is
present and reviewed; requires window-manager interaction), and real Windows
GPU drivers (user's RTX 4070 SUPER remains the authority).

Linux regression: `lbp1:linux-vk` smoke on the patched snapshot — **SMOKE OK**,
ctest **8/8**, `test_shader_msl`, all headless Vulkan modes and the SDL2/Xvfb
window test pass (`rsx_backend_select.c` compiles to stubs off Windows).

## M4 (pending)

- **M4**: real LBP exe cross-built with both backends, best-effort Wine/lavapipe
  run with `PS3RECOMP_RSX_BACKEND=vulkan PS3RECOMP_VK_GUEST_PROGRAMS=1`, frame
  dumps converted to PNG and compared to the D3D12 screenshot, launcher env
  opt-in lines + `dist-win-vulkan.patch`.
