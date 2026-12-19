@echo off
rem LittleBigRecomp-FAST.bat - recommended launcher: baseline + opt-in fast paths.
rem Run this instead of LittleBigRecomp.bat. It only sets environment variables
rem (each guarded by "if not defined", so anything you set before launching
rem wins), prints the effective knobs, then calls LittleBigRecomp.bat in the
rem same folder and returns its exit code. See README-WIN.txt "WHICH LAUNCHER
rem TO USE" and docs\PATCH_STACK.md.
setlocal EnableExtensions DisableDelayedExpansion

rem --- verified-safe-by-design opt-ins --------------------------------------
rem PS3_FMOD_LIFT / PS3_FMOD_LIFT_VERIFY / PS3_FMOD_LIFT_DUMP (patches 34/39):
rem opt-in FMOD DSP plugin lift with self-checking verify (the first 64 calls
rem of each lifted entry are compared against the interpreter on a side-effect
rem isolated copy; any mismatch permanently disables that plugin and logs
rem [FMODLIFT] MISMATCH, so a failing plugin degrades safely to the
rem interpreter) plus a 16-byte mismatch dump for the log. Ships OFF in the
rem baseline launcher.
rem 2026-12-19: default here switched 1 -> 0 (owner win-v24 EXPERIMENTAL logs:
rem FMOD SPU task image 4 exited at LS 0xA74 after 60-78 s with lift ON ->
rem mixer thread stuck in EventFlagWait holding FMOD lwmutexes -> main stuck
rem in sys_lwmutex_lock -> window frozen; baseline lift OFF ran 187 s alive).
rem Set PS3_FMOD_LIFT=1 before launching to opt back in for the A/B.
if not defined PS3_FMOD_LIFT set "PS3_FMOD_LIFT=0"
if not defined PS3_FMOD_LIFT_VERIFY set "PS3_FMOD_LIFT_VERIFY=64"
if not defined PS3_FMOD_LIFT_DUMP set "PS3_FMOD_LIFT_DUMP=16"
rem PS3RECOMP_VK_BATCH_FAST (patch 44): Vulkan batched-draw fast path
rem (dynamic UBO bindings, descriptor-set cache, persistent render pass, bind
rem elision). Runtime default OFF; requires the default-ON submit batching.
if not defined PS3RECOMP_VK_BATCH_FAST set "PS3RECOMP_VK_BATCH_FAST=1"

rem Effective knob list shown in the banner and written by LittleBigRecomp.bat
rem as the first line of logs\errors-*.log in the default quiet mode.
set "LBP_LAUNCHER_KNOBS=PS3_FMOD_LIFT=%PS3_FMOD_LIFT% PS3_FMOD_LIFT_VERIFY=%PS3_FMOD_LIFT_VERIFY% PS3_FMOD_LIFT_DUMP=%PS3_FMOD_LIFT_DUMP% PS3RECOMP_VK_BATCH_FAST=%PS3RECOMP_VK_BATCH_FAST%"

echo [launcher] LittleBigRecomp-FAST (recommended): fast-path opt-ins
echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"
echo.

call "%~dp0LittleBigRecomp.bat" %*
set "RC=%ERRORLEVEL%"
exit /b %RC%
