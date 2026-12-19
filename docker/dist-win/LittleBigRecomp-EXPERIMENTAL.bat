@echo off
rem LittleBigRecomp-EXPERIMENTAL.bat - tester launcher: FAST + not-yet-hardware-
rem validated opt-ins + extra monitoring lines. Run this instead of
rem LittleBigRecomp.bat. Every variable is guarded by "if not defined", so
rem anything you set before launching wins. Calls LittleBigRecomp.bat in the
rem same folder and returns its exit code. See README-WIN.txt "WHICH LAUNCHER
rem TO USE" and docs\PATCH_STACK.md.
setlocal EnableExtensions DisableDelayedExpansion

rem --- same verified-safe-by-design opt-ins as LittleBigRecomp-FAST.bat ------
rem PS3_FMOD_LIFT / PS3_FMOD_LIFT_VERIFY / PS3_FMOD_LIFT_DUMP (patches 34/39):
rem opt-in FMOD DSP plugin lift with self-checking verify (the first 64 calls
rem of each lifted entry are compared against the interpreter on a side-effect
rem isolated copy; any mismatch permanently disables that plugin and logs
rem [FMODLIFT] MISMATCH, so a failing plugin degrades safely to the
rem interpreter) plus a 16-byte mismatch dump for the log.
rem 2026-12-19: default here switched 1 -> 0. Owner win-v24 EXPERIMENTAL logs
rem (16290609, 16304102): the FMOD SPU task (image 4) returned/exited at
rem LS 0xA74 after 60-78 s with lift ON (baseline lift OFF ran 187 s alive),
rem leaving the mixer thread in cellSpursEventFlagWait holding two FMOD
rem lwmutexes; main then blocked in sys_lwmutex_lock and the window froze.
rem Set PS3_FMOD_LIFT=1 before launching to opt back in for the A/B.
if not defined PS3_FMOD_LIFT set "PS3_FMOD_LIFT=0"
if not defined PS3_FMOD_LIFT_VERIFY set "PS3_FMOD_LIFT_VERIFY=64"
if not defined PS3_FMOD_LIFT_DUMP set "PS3_FMOD_LIFT_DUMP=16"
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
rem PS3_PM_NATIVE / PS3_PM_NATIVE_VERIFY (patch 51): disabled until the
rem early-exit bug under investigation is fixed (patch 51); the native
rem policy-module kernels are not enabled by this wrapper for now.

rem Effective knob list shown in the banner and written by LittleBigRecomp.bat
rem as the first line of logs\errors-*.log in the default quiet mode.
set "LBP_LAUNCHER_KNOBS=PS3_FMOD_LIFT=%PS3_FMOD_LIFT% PS3_FMOD_LIFT_VERIFY=%PS3_FMOD_LIFT_VERIFY% PS3_FMOD_LIFT_DUMP=%PS3_FMOD_LIFT_DUMP% PS3RECOMP_VK_BATCH_FAST=%PS3RECOMP_VK_BATCH_FAST% PS3_SPURS_WK_ARG9=%PS3_SPURS_WK_ARG9% PS3_USLEEP_PRECISE=%PS3_USLEEP_PRECISE% PS3_VK_GPU_TIME=%PS3_VK_GPU_TIME% PS3RECOMP_VK_STATS=%PS3RECOMP_VK_STATS% PS3_VK_DRAW_PHASES=%PS3_VK_DRAW_PHASES%"

echo [launcher] LittleBigRecomp-EXPERIMENTAL (testers): FAST opt-ins + not-yet-validated knobs + extra monitoring
echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"
echo.

call "%~dp0LittleBigRecomp.bat" %*
set "RC=%ERRORLEVEL%"
exit /b %RC%
