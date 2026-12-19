@echo off
rem LittleBigRecomp-FAST.bat - recommended launcher: baseline + opt-in fast paths.
rem Run this instead of LittleBigRecomp.bat. It only sets environment variables
rem (each guarded by "if not defined", so anything you set before launching
rem wins), prints the effective knobs, then calls LittleBigRecomp.bat in the
rem same folder and returns its exit code. See README-WIN.txt "WHICH LAUNCHER
rem TO USE" and docs\PATCH_STACK.md.
setlocal EnableExtensions DisableDelayedExpansion

rem --- verified-safe-by-design opt-ins --------------------------------------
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
rem PS3RECOMP_VK_BATCH_FAST (patch 44): Vulkan batched-draw fast path
rem (dynamic UBO bindings, descriptor-set cache, persistent render pass, bind
rem elision). Runtime default OFF; requires the default-ON submit batching.
if not defined PS3RECOMP_VK_BATCH_FAST set "PS3RECOMP_VK_BATCH_FAST=1"

rem Effective knob list shown in the banner and written by LittleBigRecomp.bat
rem as the first line of logs\errors-*.log in the default quiet mode.
set "LBP_LAUNCHER_KNOBS=PS3_FMOD_LIFT=%PS3_FMOD_LIFT% PS3_FMOD_LIFT_VERIFY=%PS3_FMOD_LIFT_VERIFY% PS3_FMOD_LIFT_DUMP=%PS3_FMOD_LIFT_DUMP% PS3_FMOD_LIFT_REVERIFY=%PS3_FMOD_LIFT_REVERIFY% PS3RECOMP_VK_BATCH_FAST=%PS3RECOMP_VK_BATCH_FAST%"

echo [launcher] LittleBigRecomp-FAST (recommended): fast-path opt-ins
echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"
echo.

call "%~dp0LittleBigRecomp.bat" %*
set "RC=%ERRORLEVEL%"
exit /b %RC%
