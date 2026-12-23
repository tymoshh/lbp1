@echo off
rem LittleBigRecomp-EXPERIMENTAL.bat - tester launcher: FAST + not-yet-hardware-
rem validated opt-ins + extra monitoring lines. Run this instead of
rem LittleBigRecomp.bat. Every variable is guarded by "if not defined", so
rem anything you set before launching wins. Calls LittleBigRecomp.bat in the
rem same folder and returns its exit code. See README-WIN.txt "WHICH LAUNCHER
rem TO USE" and docs\PATCH_STACK.md.
setlocal EnableExtensions DisableDelayedExpansion

rem --- same verified-safe-by-design opt-ins as LittleBigRecomp-FAST.bat ------
rem PS3_FMOD_LIFT / PS3_FMOD_LIFT_VERIFY / PS3_FMOD_LIFT_DUMP (patches 34/39)
rem and PS3_FMOD_LIFT_REVERIFY (patch 56): FMOD DSP plugin lift ON by default
rem with self-checking verify (the first 64 calls of each lifted entry are
rem compared against the interpreter on a side-effect isolated copy; any
rem mismatch permanently disables that plugin and logs [FMODLIFT] MISMATCH,
rem so a failing plugin degrades safely to the interpreter) plus a 16-byte
rem mismatch dump for the log, and periodic re-verification of every 4096th
rem call after the initial 64 calls.
rem History: win-v24 froze at 60-78 s because the self-check's reference pass
rem escaped the plugin segment; fixed in patch 56. Set PS3_FMOD_LIFT=0 before
rem launching to opt out.
if not defined PS3_FMOD_LIFT set "PS3_FMOD_LIFT=1"
if not defined PS3_FMOD_LIFT_VERIFY set "PS3_FMOD_LIFT_VERIFY=64"
if not defined PS3_FMOD_LIFT_DUMP set "PS3_FMOD_LIFT_DUMP=16"
if not defined PS3_FMOD_LIFT_REVERIFY set "PS3_FMOD_LIFT_REVERIFY=4096"
rem PS3RECOMP_VK_BATCH_FAST (patch 44): Vulkan batched-draw fast path.
if not defined PS3RECOMP_VK_BATCH_FAST set "PS3RECOMP_VK_BATCH_FAST=1"

rem --- not yet hardware-validated on Windows (testers; see README-WIN.txt) --
rem PS3_SPURS_WK_ARG9 (patch 41): read the real SPURS workload maxContention
rem arg9 instead of the legacy hardcoded 1 (more SPU lanes can run LBP's job
rem queues in parallel).
if not defined PS3_SPURS_WK_ARG9 set "PS3_SPURS_WK_ARG9=1"
rem PS3_USLEEP_PRECISE (patch 45): precise high-resolution timed usleep for
rem sleeps >= 1 ms (adaptive <= 100 us tail spin).
if not defined PS3_USLEEP_PRECISE set "PS3_USLEEP_PRECISE=1"
rem PS3_VK_GPU_TIME (patch 43): GPU frame time from Vulkan timestamp queries,
rem added as gpu(...) to the [FRAMETIME] lines (requires PS3_FRAMETIME=1,
rem baseline default).
if not defined PS3_VK_GPU_TIME set "PS3_VK_GPU_TIME=1"
rem PS3RECOMP_VK_STATS (patch 10): per-second [RSX vulkan][STATS] lines (also a
rem baseline default; set here so the wrapper is self-contained).
if not defined PS3RECOMP_VK_STATS set "PS3RECOMP_VK_STATS=1"
rem PS3_VK_DRAW_PHASES (patch 43): extra per-draw phase timing lines
rem ([RSX vulkan][DRAW]) for the owner's logs (requires PS3RECOMP_VK_STATS=1).
if not defined PS3_VK_DRAW_PHASES set "PS3_VK_DRAW_PHASES=1"
rem PS3_PM_NATIVE / PS3_PM_NATIVE_VERIFY (patch 51; verify fix patch 55):
rem native SPU policy-module kernels for the hot lifted job-module functions
rem with a 64-call shadow verify. Patch 55 fixes the lld-link ICF fold of the
rem verify wrappers (the game crashed ~19 s in before). Set PS3_PM_NATIVE=0
rem before launching to opt out.
if not defined PS3_PM_NATIVE set "PS3_PM_NATIVE=1"
if not defined PS3_PM_NATIVE_VERIFY set "PS3_PM_NATIVE_VERIFY=64"
rem PS3_FMOD_KERNELS (patch 59): native audio kernels for the FMOD plugin
rem lowpass loop and IMA-ADPCM loops (a7 >= 4; smaller blocks stay lifted;
rem compressor and the image-4 16-byte copy loop are opt-in via
rem PS3_FMOD_KERNEL_COMPRESSOR=1 / PS3_FMOD_KERNEL_COPY=1, default OFF and
rem not enabled here), shadow-verified via PS3_FMOD_LIFT_VERIFY=64 and
rem self-disabled per kernel on a mismatch. Set PS3_FMOD_KERNELS=0 to opt out.
if not defined PS3_FMOD_KERNELS set "PS3_FMOD_KERNELS=1"
rem PS3RECOMP_VK_TEX_DEFER / PS3RECOMP_VK_ASYNC_PRESENT (patch 60): fewer GPU
rem waits on the RSX thread (texture create/release join the open batch; the
rem present does not block on its own submission). If you see flicker, wrong
rem textures or a device-lost message, set both to 0 before launching.
if not defined PS3RECOMP_VK_TEX_DEFER set "PS3RECOMP_VK_TEX_DEFER=1"
if not defined PS3RECOMP_VK_ASYNC_PRESENT set "PS3RECOMP_VK_ASYNC_PRESENT=1"
rem PS3_AUDIO_STRETCH (patch 69): when the game's audio mixer is late (heavy
rem scenes) the output slows down slightly at the same pitch instead of playing
rem 5 ms holes, and no finished audio is thrown away. Unchanged output while the
rem mixer keeps up. Set PS3_AUDIO_STRETCH=0 before launching to opt out.
if not defined PS3_AUDIO_STRETCH set "PS3_AUDIO_STRETCH=1"
rem PS3_FMOD_GATE_COPY (patch 70): cheaper check of the sound effect plugins the
rem audio mixer keeps loading: compares with a verified copy instead of hashing
rem every byte again. Same decisions. Set PS3_FMOD_GATE_COPY=0 to opt out.
if not defined PS3_FMOD_GATE_COPY set "PS3_FMOD_GATE_COPY=1"
rem PS3RECOMP_RSX_SAMPLE_MASK (patch 77): draws see-through layers through the
rem game's sample mask. OFF for now: suspected of hiding objects and overlays in
rem the level. Set PS3RECOMP_RSX_SAMPLE_MASK=1 before launching to turn it on.
if not defined PS3RECOMP_RSX_SAMPLE_MASK set "PS3RECOMP_RSX_SAMPLE_MASK=0"
rem PS3_FPS_CAP (patch 78): hold the game at 30 fps; its physics advance once a
rem frame, so more fps means a faster game. PS3_VBLANK_HZ=60 makes it exactly 30.
rem Set PS3_FPS_CAP=0 before launching to opt out.
if not defined PS3_FPS_CAP set "PS3_FPS_CAP=30"
if not defined PS3_VBLANK_HZ set "PS3_VBLANK_HZ=60"
rem PS3_PRESENT_ONCE (patch 79): show each game frame once, so FPS counters give
rem the real rate. Set PS3_PRESENT_ONCE=0 before launching to opt out.
if not defined PS3_PRESENT_ONCE set "PS3_PRESENT_ONCE=1"
rem PS3RECOMP_VK_OVERLAY (patch 81): display-only ImGui FPS/draws overlay on
rem the game frame. On by default; set PS3RECOMP_VK_OVERLAY=0 before launching
rem to disable it.
if not defined PS3RECOMP_VK_OVERLAY set "PS3RECOMP_VK_OVERLAY=1"
rem PS3_GPROF_TOP (patch 42/59): print 64 [GPROF2] PC buckets per row
rem instead of 8 so the scattered lifted mixer PCs are named; the top-N
rem selection is single-pass now. Symbolise with tools/gprof_symbolize.py.
if not defined PS3_GPROF_TOP set "PS3_GPROF_TOP=64"

rem Effective knob list shown in the banner and written by LittleBigRecomp.bat
rem as the first line of logs\errors-*.log in the default quiet mode.
set "LBP_LAUNCHER_KNOBS=PS3_FMOD_LIFT=%PS3_FMOD_LIFT% PS3_FMOD_LIFT_VERIFY=%PS3_FMOD_LIFT_VERIFY% PS3_FMOD_LIFT_DUMP=%PS3_FMOD_LIFT_DUMP% PS3_FMOD_LIFT_REVERIFY=%PS3_FMOD_LIFT_REVERIFY% PS3RECOMP_VK_BATCH_FAST=%PS3RECOMP_VK_BATCH_FAST% PS3_SPURS_WK_ARG9=%PS3_SPURS_WK_ARG9% PS3_USLEEP_PRECISE=%PS3_USLEEP_PRECISE% PS3_VK_GPU_TIME=%PS3_VK_GPU_TIME% PS3RECOMP_VK_STATS=%PS3RECOMP_VK_STATS% PS3_VK_DRAW_PHASES=%PS3_VK_DRAW_PHASES% PS3_PM_NATIVE=%PS3_PM_NATIVE% PS3_PM_NATIVE_VERIFY=%PS3_PM_NATIVE_VERIFY% PS3_FMOD_KERNELS=%PS3_FMOD_KERNELS% PS3RECOMP_VK_TEX_DEFER=%PS3RECOMP_VK_TEX_DEFER% PS3RECOMP_VK_ASYNC_PRESENT=%PS3RECOMP_VK_ASYNC_PRESENT% PS3_AUDIO_STRETCH=%PS3_AUDIO_STRETCH% PS3_FMOD_GATE_COPY=%PS3_FMOD_GATE_COPY% PS3RECOMP_RSX_SAMPLE_MASK=%PS3RECOMP_RSX_SAMPLE_MASK% PS3_FPS_CAP=%PS3_FPS_CAP% PS3_VBLANK_HZ=%PS3_VBLANK_HZ% PS3_PRESENT_ONCE=%PS3_PRESENT_ONCE% PS3RECOMP_VK_OVERLAY=%PS3RECOMP_VK_OVERLAY% PS3_GPROF_TOP=%PS3_GPROF_TOP%"

echo [launcher] LittleBigRecomp-EXPERIMENTAL (testers): FAST opt-ins + not-yet-validated knobs + extra monitoring
echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"
echo.

call "%~dp0LittleBigRecomp.bat" %*
set "RC=%ERRORLEVEL%"
exit /b %RC%
