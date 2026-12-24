@echo off
rem LittleBigRecomp (LittleBigPlanet 1 static recompilation) - Windows launcher
rem Single launcher (Launcher.bat): sets the runtime defaults (the former FAST
rem and EXPERIMENTAL knobs, each guarded by "if not defined" so a value set
rem before launching wins), checks the game files, then runs LittleBigRecomp.exe.
rem Drop this folder into the game root that contains PS3_GAME\, PS3_UPDATE\
rem and PS3_DISC.SFB. See README-WIN.txt for requirements and diagnostics.
setlocal EnableExtensions DisableDelayedExpansion

rem --- runtime defaults (all fast-path + experimental knobs ON; guarded by if not defined)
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
rem game's sample mask. Without it the Pod's side windows are plain bright light.
rem Set PS3RECOMP_RSX_SAMPLE_MASK=0 before launching to opt out.
if not defined PS3RECOMP_RSX_SAMPLE_MASK set "PS3RECOMP_RSX_SAMPLE_MASK=1"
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
rem PS3_PPU_RIP (patch 84): [PPURIP] log rows name the game functions the main
rem thread really spends time in. It stops that thread for a few microseconds, up
rem to 250 times a second. 2 = the other PPU threads as well, 0 = off. Needs
rem PS3_HOSTPROF=1. Add the rows up with tools/ppurip_top.py.
if not defined PS3_PPU_RIP set "PS3_PPU_RIP=1"
rem PS3_CORE_BUDGET (patch 86): 4 = always plan for a 4-thread CPU, on every PC:
rem wait on timers and yield sooner instead of keeping cores busy, and run at most
rem 4 SPU job lanes per workload. 1 = count the CPUs instead (no effect with 9 or
rem more threads), 0 = off.
if not defined PS3_CORE_BUDGET set "PS3_CORE_BUDGET=4"
rem PS3_PM_SLOTCACHE / PS3_PM_NOWAKE_GUARD (patch 30): skip a lock and a wake-up
rem call the SPU job workers do not need. 0 = old behaviour.
if not defined PS3_PM_SLOTCACHE set "PS3_PM_SLOTCACHE=1"
if not defined PS3_PM_NOWAKE_GUARD set "PS3_PM_NOWAKE_GUARD=1"
rem PS3_SPU_FASTJMP (patch 87): SPU jobs exit and return from interrupts without
rem the slow Windows stack unwinder. 0 = old behaviour.
if not defined PS3_SPU_FASTJMP set "PS3_SPU_FASTJMP=1"
rem PS3_GPROF_TOP (patch 42/59): print 64 [GPROF2] PC buckets per row
rem instead of 8 so the scattered lifted mixer PCs are named; the top-N
rem selection is single-pass now. Symbolise with tools/gprof_symbolize.py.
if not defined PS3_GPROF_TOP set "PS3_GPROF_TOP=64"

rem ---- 91 ----
rem ---- 92 ----
rem PS3_SPU_RIP (patch 92): [SPURIP] log rows name the code the SPU job threads
rem really run. About 250 short stops a second, shared by all of them. 0 = off.
rem Needs PS3_HOSTPROF=1. Add the rows up with tools/spurip_top.py.
if not defined PS3_SPU_RIP set "PS3_SPU_RIP=1"
rem ---- 93 ----
rem ---- 94 ----
rem ---- 95 ----
rem ---- end 91-95 ----

rem Effective knob list shown in the banner and written as the first line of
rem logs\errors-*.log in the default quiet mode.
set "LBP_LAUNCHER_KNOBS=PS3_FMOD_LIFT=%PS3_FMOD_LIFT% PS3_FMOD_LIFT_VERIFY=%PS3_FMOD_LIFT_VERIFY% PS3_FMOD_LIFT_DUMP=%PS3_FMOD_LIFT_DUMP% PS3_FMOD_LIFT_REVERIFY=%PS3_FMOD_LIFT_REVERIFY% PS3RECOMP_VK_BATCH_FAST=%PS3RECOMP_VK_BATCH_FAST% PS3_SPURS_WK_ARG9=%PS3_SPURS_WK_ARG9% PS3_USLEEP_PRECISE=%PS3_USLEEP_PRECISE% PS3_VK_GPU_TIME=%PS3_VK_GPU_TIME% PS3RECOMP_VK_STATS=%PS3RECOMP_VK_STATS% PS3_VK_DRAW_PHASES=%PS3_VK_DRAW_PHASES% PS3_PM_NATIVE=%PS3_PM_NATIVE% PS3_PM_NATIVE_VERIFY=%PS3_PM_NATIVE_VERIFY% PS3_FMOD_KERNELS=%PS3_FMOD_KERNELS% PS3RECOMP_VK_TEX_DEFER=%PS3RECOMP_VK_TEX_DEFER% PS3RECOMP_VK_ASYNC_PRESENT=%PS3RECOMP_VK_ASYNC_PRESENT% PS3_AUDIO_STRETCH=%PS3_AUDIO_STRETCH% PS3_FMOD_GATE_COPY=%PS3_FMOD_GATE_COPY% PS3RECOMP_RSX_SAMPLE_MASK=%PS3RECOMP_RSX_SAMPLE_MASK% PS3_FPS_CAP=%PS3_FPS_CAP% PS3_VBLANK_HZ=%PS3_VBLANK_HZ% PS3_PRESENT_ONCE=%PS3_PRESENT_ONCE% PS3RECOMP_VK_OVERLAY=%PS3RECOMP_VK_OVERLAY% PS3_PPU_RIP=%PS3_PPU_RIP% PS3_CORE_BUDGET=%PS3_CORE_BUDGET% PS3_PM_SLOTCACHE=%PS3_PM_SLOTCACHE% PS3_PM_NOWAKE_GUARD=%PS3_PM_NOWAKE_GUARD% PS3_SPU_FASTJMP=%PS3_SPU_FASTJMP% PS3_GPROF_TOP=%PS3_GPROF_TOP%"
rem ---- banner 91 ----
rem ---- banner 92 ----
set "LBP_LAUNCHER_KNOBS=%LBP_LAUNCHER_KNOBS% PS3_SPU_RIP=%PS3_SPU_RIP%"
rem ---- banner 93 ----
rem ---- banner 94 ----
rem ---- banner 95 ----
rem ---- end banner 91-95 ----

echo [launcher] LittleBigRecomp: all fast-path and experimental knobs are ON by default
echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"
echo.


rem --- 0. Logging switch (edit the LBP_LOG line below) ---------------------
rem LBP_LOG=0 (default): quiet. The game's stdout is discarded to NUL;
rem   stderr (crash/hang/fatal diagnostics, the per-second STATS lines, and
rem   the always-on [gprof]/[BLOCK]/[BLOCKSUM] diagnostics, see section 5c
rem   from PS3RECOMP_VK_STATS=1, enabled by default) is saved to a FRESH
rem   logs\errors-HHMMSScc-random.log per run. It is never appended across
rem   runs (~3.6k STATS lines/hour; plus [gprof]/[BLOCKSUM], see 5c; old files safe to delete),
rem   is deleted again if it is empty, and a stats-only log is reported as
rem   stats, not as an error.
rem LBP_LOG=1: full logging. stdout and stderr are echoed to this console and
rem   saved together in logs\run-*.log. This slows the game, so use it only
rem   when reporting a problem.
rem Only the exact value 1 enables full logging; any other value, including
rem empty or unset, takes the quiet path.
rem Change this single line to switch logging on or off:
set "LBP_LOG=0"

set "ROOT=%~dp0"
cd /d "%ROOT%"
title LittleBigRecomp (LittleBigPlanet 1)

rem --- 1. Check the game files are where we expect them ----------------------
if not exist "PS3_GAME\USRDIR\EBOOT.elf" goto :no_eboot
if not exist "PS3_GAME\PARAM.SFO" goto :no_disc
if not exist "LittleBigRecomp.exe" goto :no_exe

rem --- 2. Verify the decrypted EBOOT.elf matches the lift -------------------
rem Hard-coded expected SHA-256 of the decrypted EBOOT.elf this build was lifted from
set "EXPECTED=71735b56261f58d5bb38c71e44fb51191d5a8356b4c2affc75cc71e6ebb639ab"
set "ACTUAL="
for /f "delims=" %%H in ('certutil -hashfile "PS3_GAME\USRDIR\EBOOT.elf" SHA256 2^>nul ^| findstr /r /c:"^[0-9a-fA-F][0-9a-fA-F]*$"') do if not defined ACTUAL set "ACTUAL=%%H"
if not defined ACTUAL goto :hash_unknown
if /i not "%ACTUAL%"=="%EXPECTED%" goto :hash_mismatch
echo [ok] EBOOT.elf SHA-256 matches the hash built into Launcher.bat.
echo [info] Build target: LittleBigPlanet (PS3) TITLE_ID BCES00611, APP_VER 01.25, VERSION 01.01.
findstr /m /i /c:"BCES00611" "PS3_GAME\PARAM.SFO" >nul 2>&1
if errorlevel 1 echo [warn] PS3_GAME\PARAM.SFO does not mention BCES00611 - check your disc revision.

rem --- 3. Guest writes land in hdd\ next to the exe --------------------------
rem PS3_VFS_ROOT = this folder's hdd subdir. The disc tree is exposed through
rem a directory junction hdd\PS3_GAME -> ..\PS3_GAME (no admin rights needed)
rem so the extracted disc stays as-is and saves/caches go under hdd\.
set "PS3_VFS_ROOT=%ROOT%hdd"
if exist "hdd" goto :hdd_present
mkdir "hdd"
if errorlevel 1 goto :junction_failed
goto :hdd_ready
:hdd_present
if not exist "hdd\." goto :junction_failed
:hdd_ready
if exist "hdd\PS3_GAME\." goto :have_junction
pushd "hdd"
if errorlevel 1 goto :junction_failed
mklink /J "PS3_GAME" "..\PS3_GAME" >nul 2>&1
set "JUNC_RC=%ERRORLEVEL%"
popd
if not "%JUNC_RC%"=="0" goto :junction_failed
:have_junction
if not exist "hdd\PS3_GAME\USRDIR\EBOOT.elf" goto :junction_failed

rem --- 4. Optional PS3 firmware (dev_flash) ---------------------------------
rem The runtime maps guest /dev_flash/* to PS3_DEV_FLASH. LittleBigPlanet's
rem EBOOT does not appear to read /dev_flash during boot, so boot should work
rem without it, but set it if present: local dev_flash\ first, then RPCS3's.
if defined PS3_DEV_FLASH goto :devflash_done
if exist "%ROOT%dev_flash\." goto :devflash_local
if exist "%APPDATA%\rpcs3\dev_flash\." goto :devflash_rpcs3
echo [warn] dev_flash not found - continuing without it.
echo        If you want one: in RPCS3 use File ^> Install Firmware with the
echo        PS3_UPDATE\PS3UPDAT.PUP from this disc, then either copy the
echo        resulting dev_flash folder next to this .bat or leave it at
echo        %%APPDATA%%\rpcs3\dev_flash. LBP should still boot without it.
goto :devflash_done
:devflash_local
set "PS3_DEV_FLASH=%ROOT%dev_flash"
goto :devflash_done
:devflash_rpcs3
set "PS3_DEV_FLASH=%APPDATA%\rpcs3\dev_flash"
:devflash_done

rem --- 5. Runtime environment ------------------------------------------------
rem FMOD relocates its codec/DSP plugins into local store at run time; those
rem addresses have no static lift, so they run through the SPU interpreter.
rem SPU_INTERP_UNLIFTED: the runtime default is ON when unset (interpret an
rem unlifted local-store target with a nonzero first word and log
rem "... unlifted LS ...: interpreting (runtime-loaded code)"). Set it to 0
rem before launching for the old loud stop ("... ending the job
rem (SPU_INTERP_UNLIFTED=0)"). See ps3recomp-lbp-audiointerp.
if not defined SPU_INTERP_UNLIFTED set "SPU_INTERP_UNLIFTED=1"
rem PS3_SPU_INTERP_FAST: fast SPU interpreter (ps3recomp-lbp-spuinterpfast).
rem   The runtime default is OFF (the unchanged legacy loop); this launcher
rem   turns on the predecoded fast interpreter: per-LS-address decode cache
rem   (self-modifying code / DMA visible every step, 256 KiB per live fiber/
rem   thread, owned only by the Windows FLS / POSIX pthread key slot and freed by
rem   its destructor at fiber deletion / thread exit), exact per-step rejoin
rem   lookup like legacy, inlined
rem   threaded-dispatch execute switch and fast LS quadword accessors. Bit-exact
rem   with the legacy loop (same helpers, same state transitions); diagnostics/
rem   LS probes/stepcap force the legacy loop.
rem   Set to 0 (or any value starting with 0, or empty) before launching to
rem   compare against the legacy interpreter.
if not defined PS3_SPU_INTERP_FAST set "PS3_SPU_INTERP_FAST=1"
rem PS3_FMOD_LIFT / PS3_FMOD_LIFT_VERIFY / PS3_FMOD_LIFT_DUMP /
rem PS3_FMOD_LIFT_REVERIFY: FMOD DSP plugin lift with self-checking verify;
rem this launcher sets them at the top (LIFT=1, VERIFY=64, DUMP=16,
rem REVERIFY=4096). Set PS3_FMOD_LIFT=0 before launching for the old off path
rem (the runtime default is OFF). See docs\PATCH_STACK.md and README-WIN.txt.
rem LBP runs single-player as a local network session over loopback sockets.
if not defined PS3_NET_SOCKETS set "PS3_NET_SOCKETS=1"

rem --- 5b. Runtime log level (site-level gates; see docs\LOGGING.md) -------
rem Quiet by default: hot per-poll/per-wait lines are skipped before they are
rem formatted. LBP_LOG=1 turns on full tracing. Explicit PS3RECOMP_LOG wins.
if "%LBP_LOG%"=="1" (
  if not defined PS3RECOMP_LOG set "PS3RECOMP_LOG=trace"
  if not defined PS3_VERBOSE   set "PS3_VERBOSE=1"
) else (
  if not defined PS3RECOMP_LOG set "PS3RECOMP_LOG=quiet"
  if not defined PS3_VERBOSE   set "PS3_VERBOSE=0"
)
rem Vulkan shader disk cache: ON by default. Overridable: set
rem PS3RECOMP_VK_SHADER_CACHE=0 before launching to disable (any value
rem starting with 0, or empty, is off). Entries live in hdd\cache\shaders
rem (= <PS3_VFS_ROOT>\cache\shaders), bounded to 64 MiB by default
rem (PS3RECOMP_VK_SHADER_CACHE_MAX_MB); deleting that folder is safe - the
rem cache just re-fills. See README-WIN.txt and docs\SHADER_CACHE.md.
if not defined PS3RECOMP_VK_SHADER_CACHE set "PS3RECOMP_VK_SHADER_CACHE=1"
rem Per-second performance STATS lines on stderr: ON by default. They land
rem in logs\errors-*.log even in quiet mode (fresh file per run, ~3.6k
rem lines/hour; old files safe to delete - see docs\VK_STATS.md). The quiet
rem path below keeps stats-only logs but does not report them as errors.
if not defined PS3RECOMP_VK_STATS set "PS3RECOMP_VK_STATS=1"
rem PS3_FRAMETIME: per-second frame-time percentile line (ps3recomp-lbp-metrics).
rem   ON by default: the existing 1 Hz reporter thread prints one compact
rem   [FRAMETIME] line to stderr (logs\errors-*.log in quiet mode) with
rem   p50/p95/p99/max of the frame (present/flip) interval (fr=) and of the
rem   game-frame time (game=, guest flip-request cadence) over a sliding window
rem   of the last 512 samples, and one [FRAMETIME][TOTAL] whole-run line at
rem   exit. One cached branch per frame/flip when off, no new thread. Set to 0
rem   before launching to turn it off.
if not defined PS3_FRAMETIME set "PS3_FRAMETIME=1"
rem PS3_VK_GPU_TIME: GPU frame time from Vulkan timestamp queries (same
rem   patch), set to 1 at the top; requires PS3_FRAMETIME=1. Adds a gpu(n=... p50/p95/
rem   p99/max) field (ms) to the [FRAMETIME] lines. Set =0 to opt out:
rem set "PS3_VK_GPU_TIME=1"
rem PS3_VK_DRAW_PHASES: per-draw phase sub-timers in vkstats (same patch), set to 1
rem   at the top; requires PS3RECOMP_VK_STATS=1 (already on above). Prints one
rem   [RSX vulkan][DRAW] line per second: vrec/other/res/alloc/prep/upd/mem/
rem   bar/rp/bind/draw ms/s, sets/upds/rpbeg/bars counters, per-draw vrec
rem   log2-us p50/p90/p99/max, b_other and tslot_calls/tslot_iters (phases
rem   named in .tmp/n5/rsx/report.md). Diagnostic only (adds clock reads per
rem   draw); set =0 to opt out:
rem set "PS3_VK_DRAW_PHASES=1"

rem --- 5c. Always-on diagnostics (cheap; README-WIN.txt "DIAGNOSTIC LOGS") --
rem Each line is "if not defined", so set X=0 (or any value starting with 0)
rem before launching to turn one off. The guest code reads these as on unless
rem the value starts with 0.

rem PS3_GUEST_PROF: samples the guest PC every 5 ms (no thread suspension),
rem   prints the top 10 guest sites every 5 s as [gprof] lines. Cost: ~0.01%
rem   CPU (estimate), no locks, no thread suspension.
if not defined PS3_GUEST_PROF set "PS3_GUEST_PROF=1"
rem PS3_SCBLOCK_PROF: times every lv2 syscall (two tick reads each), prints
rem   [BLOCK] for syscalls blocked >=150 ms (max 40) and [BLOCKSUM] every 2 s
rem   for syscalls with >=300 ms total. Cost: a few tens of ns per syscall (estimate).
if not defined PS3_SCBLOCK_PROF set "PS3_SCBLOCK_PROF=1"
rem PS3RECOMP_LOG_ASYNC: stderr is batched (1 MiB buffer, flushed every
rem   250 ms, at exit, and before a [CRASH] report) instead of one write per
rem   line. Set to 0 for the old unbuffered stderr (debugging the sink only).
if not defined PS3RECOMP_LOG_ASYNC set "PS3RECOMP_LOG_ASYNC=1"

rem PS3_USLEEP_BACKOFF_US: adaptive backoff for the game's tight 10 us poll loop
rem   (ps3recomp-lbp-usleepbackoff). The runtime default is OFF; this launcher turns it
rem   on at 20 us. UNMEASURED on Windows: to A/B, run once with 0 (off), once with 20 and
rem   once with 50, and compare poll= in the [GUEST] lines and fr= in the STATS lines of
rem   logs\errors-*.log. Set it to 0 before launching to turn it off.
if not defined PS3_USLEEP_BACKOFF_US set "PS3_USLEEP_BACKOFF_US=20"
rem PS3_USLEEP0_YIELD: usleep(0) is a scheduler yield in real LV2 (ps3recomp-lbp-usleepyield).
rem   The runtime default is OFF (immediate return = old behaviour); this launcher turns it on:
rem   a zero-argument call hands the core to a ready sibling instead of spinning on it, and after
rem   2000 consecutive zero-argument calls on one thread it takes one 50 us nap so a loaded
rem   4-core host is not burned by a poller that has no sibling to yield to. Set to 0 for the
rem   old behaviour.
if not defined PS3_USLEEP0_YIELD set "PS3_USLEEP0_YIELD=1"

rem PS3_USLEEP_HIST: per-second usleep request histogram (same patch). One [USLEEP] line per
rem   second, per-second deltas: b0 = zero-argument calls, b1_9, b10, b11_99, b100_999, b1000p,
rem   yield0 = the calls that took the yield path. Cost is a few ns per call when on, zero when
rem   off. Set to 0 to stop the lines.
if not defined PS3_USLEEP_HIST set "PS3_USLEEP_HIST=1"

rem PS3_PACE_STATS / PS3_THREAD_PROF / PS3_SPUJOB_PROF: frame-pacing, per-thread
rem   and SPU-job diagnostics (ps3recomp-lbp-diagcounters). The runtime default is
rem   OFF; this launcher turns all three on. Each prints one line per second on
rem   stderr ([PACE], [THREADS] summary + per-thread rows, [SPUJOBS] per-image +
rem   summary). Cheap: relaxed atomics only at the hook sites, the 1 Hz reporter
rem   runs on the existing guest_prof_thread (no new thread); the [THREADS] block
rem   reads GetThreadTimes once per registered thread per second. Set any of them
rem   to 0 before launching to turn it off (e.g. set "PS3_THREAD_PROF=0").
if not defined PS3_PACE_STATS set "PS3_PACE_STATS=1"
if not defined PS3_THREAD_PROF set "PS3_THREAD_PROF=1"
if not defined PS3_SPUJOB_PROF set "PS3_SPUJOB_PROF=1"
rem PS3_THREADS_MAX / spumon (ps3recomp-lbp-spumon): [THREADS] now collects all
rem   live threads (up to 128, PS3_THREAD_PROF_MAX) and sorts them by cpu%
rem   descending instead of stopping at 32 rows; it always shows main and the
rem   top CPU threads, prints shown=/hidden= and sums cpu_total over ALL
rem   threads. PS3_THREADS_MAX caps the printed rows (default 48, clamped
rem   1..128; set 128 to show every row). spu-task threads are named
rem   "spu-task img=<id>" (e.g. spu-task img=1 for the Bink decoder). With
rem   PS3_SPUJOB_PROF / PS3_HOSTPROF on, [SPUJOBS] per-image and jobbin rows
rem   also account still-running tasks each second (wall_ms/s + cpu_ms/s,
rem   active=1, runs=0/s) so a never-returning spu-task is visible, and
rem   [GPROF2] samples the SPU LS PC at trampoline hops and every 64th channel
rem   op / channel wait (one relaxed store while on, zero when off). New
rem   [SPUTASK] lines print per persistent spu-task: img, thread cpu%, DMA
rem   get/put MB/s and count/s, channel waits/s and lockline ops/s.
rem   Thread CPU for active [SPUJOBS] runs is sampled once per second at the
rem   reporter tick (Windows GetThreadTimes: 100 ns units, ~15.6 ms kernel
rem   tick granularity; Linux thread CPU clock; 0 when no per-thread CPU clock
rem   is available, e.g. macOS).
if not defined PS3_THREADS_MAX set "PS3_THREADS_MAX=48"
rem PS3_HOSTPROF / PS3_GPROF_HZ: second-wave host profiling
rem   (ps3recomp-lbp-hostprof). The runtime defaults are OFF (PS3_HOSTPROF unset);
rem   this launcher turns PS3_HOSTPROF=1 on at PS3_GPROF_HZ=500 (samples/s).
rem   PS3_HOSTPROF implies the thread registry and trow blocked-time accounting
rem   while on (without enabling the [THREADS]/[GUEST] printers if their own
rem   knobs are 0). The existing 1 Hz reporter thread wakes at that rate with a
rem   blocking waitable-timer wait (no spinning, no new host thread) and prints
rem   once per second:
rem   [GPROF2] top-8 sampled guest/SPU function addresses per interesting thread
rem     (main tid=1, JobManagerWorker*, spurs-pm*, spu-task, FMOD*, audio-mix) with
rem     the thread's call-site lr; shares are sampled WALL-TIME occupancy at the
rem     last syscall/HLE callsite (parked-time share, not CPU; guest code between
rem     syscalls is invisible);
rem   [SPUJOBS] jobbin rows (kind=JOB/PM/THREAD, img=, bin=0xADDR+SIZE, runs/s
rem     avg_ms win_max_ms busy_ms/s split into stage/compute/wait ms/s, top 8 per
rem     second; distinct from patch 25's per-image rows by the jobbin token);
rem   [AUDIO] per-second health line (mix blocks, prod/cons frames in stereo
rem     frames, device ring fill min/max, underruns/s, overruns frames/s -- the
rem     commented-out AUDIO_UNDERRUN env knob above is NOT implemented elsewhere;
rem     this line is the underrun counter) plus top-5 SPU interpreter entry buckets
rem     (img+pc, entries/s, steps/s; FMOD DSP plugin code runs in the interpreter);
rem   [FRAMEBRK] per-frame mean ms split (main sys:141 wait, other syscall waits,
rem     sampled HLE wall-time share clamped to main CPU ms, main CPU time from
rem     GetThreadTimes, remainder clamped at 0); [HOSTINFO] one startup line
rem     (logical CPUs, priority class, timer resolution, power throttling, OS
rem     version); [SPUTASK] per persistent spu-task (img, cpu%, DMA get/put
rem     MB/s and count/s, channel waits/s, lockline ops/s; spumon).
rem     Cost when on: <1% of a core at 500 Hz; set PS3_HOSTPROF=0
rem     before launching to turn all of it off.
if not defined PS3_HOSTPROF set "PS3_HOSTPROF=1"
if not defined PS3_GPROF_HZ set "PS3_GPROF_HZ=500"
rem PS3_PMWAIT_PROF / PS3_PM_NOWAKE_GUARD / PS3_PM_SLOTCACHE /
rem PS3_LOCKLINE_BACKOFF: SPURS policy-module wait/compute split
rem   (ps3recomp-lbp-pmwait). The runtime default is OFF (PS3_PMWAIT_PROF unset);
rem   this launcher turns PS3_PMWAIT_PROF=1 on. Once per second stderr gets a
rem   [PMWAIT] block: wall-vs-thread-CPU split for PM runs and dispatches (QPC /
rem   CLOCK_MONOTONIC wall, QueryThreadCycleTime calibrated vs QPC on Windows,
rem   CLOCK_THREAD_CPUTIME_ID on POSIX; cpu_ok=0 if unavailable) and one cnt
rem   line of channel/atomic/DMA/block counts. Per-op site clocks (site= lines:
rem   lockline, atomic, linehook, dma, chanwait, polslot, polrel, smc) are OFF
rem   by default under PS3_PMWAIT_PROF=1: they cost ~43 ns per MFC_Cmd atomic
rem   (+~1 ns/channel) and are opt-in with PS3_PMWAIT_SITES=1 (ps3recomp-lbp-
rem   spufast). Cost when left as set here: wall/CPU split + relaxed counters
rem   only, one block/s, no new thread. Set PS3_PMWAIT_PROF=0 to turn it off.
rem PS3_PMWAIT_SITES: set to 1 in the cmd window to add the per-op site clocks
rem   and [PMWAIT] site= lines (diagnostic A/B only; it slows the PM hot path).
if not defined PS3_PMWAIT_PROF set "PS3_PMWAIT_PROF=1"
if not defined PS3_PMWAIT_SITES set "PS3_PMWAIT_SITES=0"
rem PS3_PM_NOWAKE_GUARD=1 (skip spu_ch_wake while channel blocking is off) and
rem PS3_PM_SLOTCACHE=1 (per-worker PmSlot cache; drops the directory SRW pairs
rem while the directory is unchanged) are set further up since patch 86.
rem PS3_LOCKLINE_BACKOFF=n (spin/pause budget before SwitchToThread in
rem spu_lockline_lock) is left unset: PS3_CORE_BUDGET picks it, 256 for 4
rem CPUs. Each prints one [PMWAIT] knob line when set.
rem PS3_WAIT_OBJ: set before launching to get the producer wait-object probe in
rem   the log. 0037E994 (and 0037E9F4) match the game's usleep poll loop and add
rem   the nested entry/obj/7-counter dump plus a ~50 ms delta (ps3recomp-lbp-
rem   diagcounters). Example: set "PS3_WAIT_OBJ=0037E994"

rem PS3_SETWAITFLIP / PS3_VBLANK_HZ / PS3_FLIP_IMMEDIATE / PS3_USLEEP0_NAP_US:
rem   frame-pacing experiment knobs (ps3recomp-lbp-paceknobs). All four stay at
rem   the legacy/off default in this launcher (nothing is set here, so defaults
rem   are unchanged); set one in the cmd window before launching to A/B it.
rem   PS3_SETWAITFLIP=legacy|pump|block: cellGcmSetWaitFlip wait strategy.
rem   legacy = today's 64 x Sleep(1) wait forcing DONE; pump = the same bounded
rem   wait but calls ppu_gcm_pump() each iteration and exits as soon as the flip
rem   is DONE; block = blocking wait on a flip-done event (100 ms safety timeout,
rem   no polling; the timeout is longer than the legacy 64 ms so another guest
rem   thread's HLE pump can deliver a pending flip before DONE is forced).
rem   PS3_VBLANK_HZ=<30..240>: vblank beat rate; legacy default is 16 ms
rem   (~62.5 Hz, the old "60 Hz"); when set the ticker schedules on QPC instead
rem   of the 15.6 ms GetTickCount64 lattice. Garbage/negative values warn once
rem   and keep the legacy beat. PS3_FLIP_IMMEDIATE=1: flip status becomes DONE
rem   at request time (experiment only; skipped when GCM_FLIPCB_ONTICK=1 so the
rem   on-tick flip callback is not lost). PS3_USLEEP0_NAP_US=<10..5000>: override
rem   the 50 us usleep(0) streak nap (only with PS3_USLEEP0_YIELD=1; default 50).
rem   PS3_VBLANK_BEAT=1 (ps3recomp-lbp-vblankbeat, runtime default OFF): move
rem   the 60 Hz vblank/flip ticks into a dedicated sleeping beat thread so a
rem   long FIFO drain no longer postpones the guest flip; the ticker keeps
rem   present + drain. A/B experiment: unset vs 1.
rem   The active settings are printed once at startup in a "[PACE] knobs ..."
rem   line only when a knob is non-default or PS3_PACE_STATS is on.
rem   Examples (one per run; remove "rem " or type them before launching):
rem set "PS3_SETWAITFLIP=pump"
rem set "PS3_VBLANK_HZ=120"
rem set "PS3_FLIP_IMMEDIATE=1"
rem set "PS3_VBLANK_BEAT=1"
rem set "PS3_USLEEP0_NAP_US=500"

rem PS3RECOMP_BISECT: pipeline-bisect cuts (ps3recomp-lbp-bisect, Vulkan builds
rem   only). Comma list, OFF when unset/empty. Tokens: skipdraw (backend counts
rem   draws but records no vkCmdDraw*), skiptex (texture uploads skipped -- expect
rem   visual corruption), skipengine (draw engine consumes RSX draws but does no
rem   translate/submit -- earliest cut; clears still run). Each cut removes one
rem   pipeline stage while the game keeps running: if fps jumps after a cut, that
rem   stage holds the time. With PS3RECOMP_VK_STATS=1 (already on above) the STATS
rem   lines also end with eng=/vrec=/drain= ms/s (engine draw+clear handling,
rem   Vulkan draw recording, whole FIFO drain; drain >= eng >= vrec). Example:
rem   set "PS3RECOMP_BISECT=skipdraw"
rem set "PS3RECOMP_BISECT="

rem --- 6. Optional diagnostics (remove "rem " to enable) --------------------
rem set "FN_TRACE_EXIT=1"
rem set "FN_TRACE_AT=30"
rem (FN_PROBE and FN_DUMP_AT need a build made with LBP_FN_PROBES=1)
rem set "FN_PROBE=0x00000000"
rem set "FN_DUMP_AT=0x00000000"
rem set "AUDIO_WAV=logs\audio.wav"
rem set "AUDIO_UNDERRUN=1"
rem set "PAD_FILE=pad.txt"
rem set "RSX_TEX_LOG=1"
rem set "RSX_TEX_DUMP=1"
rem set "RSX_ZSAMPLE_LOG=1"
rem set "PS3RECOMP_D3D12_FRAME_DUMP=%ROOT%dumps"
rem set "PS3RECOMP_D3D12_FRAME_DUMP_EVERY=30"
rem set "PS3_FSLOG=1"
rem set "SPURS_KTRACE=1"
rem set "PS3_DEBUG=logs\debug.cmd"

rem OFF by default - enable only when asked (each one changes behaviour or costs
rem real time; see README-WIN.txt "DIAGNOSTIC LOGS"):
rem set "YDKJ_PACETRACE=1"   presents every frame on a fixed clock instead of on
rem                          guest flips (changes what you see; partial frames)
rem set "PS3_SAMPLE=50"      sampling profiler: suspends every thread and takes a
rem                          process snapshot every 50 ms (~2-5%% CPU, timing
rem                          perturbation; module-level attribution only)
rem set "PS3_SCENTER=1"      flushes stderr at every syscall (very slow)

rem --- 6b. Frame-dump folder: created only when the dump knob is set ---
if not defined PS3RECOMP_D3D12_FRAME_DUMP goto :dumps_ready
if exist "%PS3RECOMP_D3D12_FRAME_DUMP%." goto :dumps_ready
mkdir "%PS3RECOMP_D3D12_FRAME_DUMP%"
if errorlevel 1 echo [warn] Could not create frame dump directory "%PS3RECOMP_D3D12_FRAME_DUMP%".
:dumps_ready

rem --- 7. Run, logging stdout+stderr to logs\run-YYYYMMDD-HHMMSS.log ---------
if exist "logs" goto :logs_present
mkdir "logs"
if errorlevel 1 goto :logs_failed
goto :logs_ready
:logs_present
if not exist "logs\." goto :logs_failed
:logs_ready

rem Only LBP_LOG=1 is full logging; any other value (including empty/unset)
rem falls through to the quiet path below.
if "%LBP_LOG%"=="1" goto :run_logged

rem --- 7a. Quiet run (LBP_LOG=0, default) ----------------------------------
rem Plain direct invocation: no PowerShell, so it adds no startup overhead.
rem stdout goes to NUL; stderr (crash/hang/fatal diagnostics plus the
rem per-second STATS lines, PS3RECOMP_VK_STATS=1 by default) goes to a
rem fresh logs\errors-HHMMSScc-random.log per run (never appended across
rem runs; ~3.6k lines/hour, old files safe to delete), which is deleted
rem again only if it is empty. A stats-only log is kept but is not an error.
rem Stamp is locale-independent: HHMMSScc from %TIME% plus %RANDOM% (no %DATE%).
set "TS=%TIME: =0%"
set "TS=%TS::=%"
set "TS=%TS:.=%"
set "TS=%TS:,=%"
set "STAMP=%TS%-%RANDOM%"
if "%TS%"=="" set "STAMP=unknown-%RANDOM%"
set "ERRLOG=%ROOT%logs\errors-%STAMP%.log"
:quiet_stamp_retry
if not exist "%ERRLOG%" goto :quiet_stamp_ready
set "STAMP=%TS%-%RANDOM%"
if "%TS%"=="" set "STAMP=unknown-%RANDOM%"
set "ERRLOG=%ROOT%logs\errors-%STAMP%.log"
goto :quiet_stamp_retry
:quiet_stamp_ready

rem LBP_LAUNCHER_KNOBS holds this launcher's effective knob list. Write it as
rem the first stderr line of this run's errors-*.log so every log records the
rem knobs the launcher set; the exe below appends (2>>) to the fresh file.
if not defined LBP_LAUNCHER_KNOBS goto :quiet_no_knobs
> "%ERRLOG%" echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"
:quiet_no_knobs

echo [info] Logging is OFF (LBP_LOG=0). Edit LBP_LOG=0 to LBP_LOG=1 near the top of this .bat for full logging.
echo [run] VFS root: %PS3_VFS_ROOT%
if defined PS3_DEV_FLASH echo [run] dev_flash: %PS3_DEV_FLASH%
echo [run] Starting LittleBigRecomp... (in-level pause menu is START on the pad)
echo.

"%ROOT%LittleBigRecomp.exe" "%ROOT%PS3_GAME\USRDIR\EBOOT.elf" > NUL 2>> "%ERRLOG%"
set "RC=%ERRORLEVEL%"
if exist "%ERRLOG%" for %%F in ("%ERRLOG%") do if "%%~zF"=="0" del "%ERRLOG%" >nul 2>&1

rem Wrapper runs: a log holding only the [launcher] header (the exe wrote
rem nothing to stderr) is treated exactly like the empty log of a plain
rem run: delete it and report no diagnostics saved. A [launcher] line plus
rem STATS lines stays and is classified stats-only below.
if not exist "%ERRLOG%" goto :quiet_after_nodiag
findstr /v /c:"[launcher]" "%ERRLOG%" >nul 2>&1
if not errorlevel 1 goto :quiet_after_nodiag
del "%ERRLOG%" >nul 2>&1
:quiet_after_nodiag

rem With PS3RECOMP_VK_STATS=1 (default) stderr holds per-second
rem "[RSX vulkan][STATS]" lines. If the log contains ONLY those lines,
rem report it as stats/diagnostics instead of an error log. findstr /v prints lines NOT
rem containing the literal prefix; errorlevel 1 = none = stats-only.
set "STATS_ONLY="
if exist "%ERRLOG%" (
  findstr /v /c:"[RSX vulkan][STATS]" /c:"[FRAMETIME]" /c:"[gprof]" /c:"[BLOCK]" /c:"[BLOCKSUM]" /c:"[GPROF2]" /c:"[PPURIP]" /c:"[AUDIO]" /c:"[FRAMEBRK]" /c:"[HOSTINFO]" /c:"[SPUJOBS]" /c:"[PMWAIT]" /c:"[SPUTASK]" /c:"[launcher]" "%ERRLOG%" >nul 2>&1
  if errorlevel 1 set "STATS_ONLY=1"
)

echo.
echo [done] LittleBigRecomp exited with code %RC%.
if not exist "%ERRLOG%" goto :quiet_nolog
if defined STATS_ONLY (
  echo [done] STATS-only stderr kept at: logs\errors-%STAMP%.log
  echo [done] ^(per-second performance lines, not errors - useful to attach
  echo [done] when reporting performance; see README-WIN.txt^)
) else (
  echo [done] Error log saved to: logs\errors-%STAMP%.log
)
goto :quiet_reported
:quiet_nolog
echo [done] No stderr diagnostics were saved.
:quiet_reported
if "%RC%"=="0" goto :quiet_exit
if exist "%ERRLOG%" echo [done] If it crashed, please send that log file plus your GPU name from dxdiag.
if not exist "%ERRLOG%" echo [done] If it crashed, rerun with LBP_LOG=1 for the full log.
pause
exit /b %RC%

:quiet_exit
rem Clean exit in quiet mode: close without pausing.
exit /b 0

:run_logged
rem --- 7b. Full logging (LBP_LOG=1): console echo + logs\run-*.log ---------
set "STAMP="
for /f "delims=" %%T in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"' 2^>nul) do set "STAMP=%%T"
if not defined STAMP goto :run_stamp_fallback
goto :run_stamp_ready
:run_stamp_fallback
set "TS=%TIME: =0%"
set "TS=%TS::=%"
set "TS=%TS:.=%"
set "TS=%TS:,=%"
:run_stamp_fallback_retry
set "STAMP=%TS%-%RANDOM%"
if "%TS%"=="" set "STAMP=unknown-%RANDOM%"
if exist "%ROOT%logs\run-%STAMP%.log" goto :run_stamp_fallback_retry
:run_stamp_ready
set "STAMP=%STAMP: =-%"
set "STAMP=%STAMP:/=-%"
set "STAMP=%STAMP:.=-%"
set "STAMP=%STAMP::=-%"
set "STAMP=%STAMP:\=-%"
if "%STAMP%"=="" set "STAMP=unknown"
set "LOG=logs\run-%STAMP%.log"
set "LBP_LAUNCH_ROOT=%ROOT%"
set "LBP_LAUNCH_LOG=%LOG%"

echo [run] VFS root: %PS3_VFS_ROOT%
if defined PS3_DEV_FLASH echo [run] dev_flash: %PS3_DEV_FLASH%
echo [run] Log file: %ROOT%%LOG%
echo [run] Starting LittleBigRecomp... (in-level pause menu is START on the pad)
echo.

where powershell >nul 2>&1
if errorlevel 1 goto :run_direct

rem PowerShell branch tees to console and writes an ASCII log. Paths are passed
rem via the environment (never interpolated into PS string literals), so folder
rem names with apostrophes or spaces are safe. 2>&1 merges stderr as text.
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { & ($env:LBP_LAUNCH_ROOT + 'LittleBigRecomp.exe') ($env:LBP_LAUNCH_ROOT + 'PS3_GAME\USRDIR\EBOOT.elf') 2>&1 | ForEach-Object { Write-Host $_; $_ } | Out-File -FilePath ($env:LBP_LAUNCH_ROOT + $env:LBP_LAUNCH_LOG) -Encoding ascii; exit $LASTEXITCODE }"
set "RC=%ERRORLEVEL%"
goto :after_run

:run_direct
"%ROOT%LittleBigRecomp.exe" "%ROOT%PS3_GAME\USRDIR\EBOOT.elf" > "%ROOT%%LOG%" 2>&1
set "RC=%ERRORLEVEL%"

:after_run
echo.
echo [done] LittleBigRecomp exited with code %RC%.
echo [done] Log saved to: %ROOT%%LOG%
echo [done] If it crashed, please send that log file plus your GPU name from dxdiag.
pause
exit /b %RC%

:no_eboot
echo [error] PS3_GAME\USRDIR\EBOOT.elf not found in this folder.
echo         Put Launcher.bat and LittleBigRecomp.exe in the extracted disc root (the folder
echo         that contains PS3_GAME\, PS3_UPDATE\ and PS3_DISC.SFB).
goto :fail
:no_disc
echo [error] PS3_GAME\PARAM.SFO not found - this does not look like the game root.
goto :fail
:no_exe
echo [error] LittleBigRecomp.exe not found next to this .bat.
goto :fail
:hash_unknown
echo [error] Could not compute the SHA-256 of PS3_GAME\USRDIR\EBOOT.elf.
echo         certutil failed or produced no hash; refusing to launch.
goto :fail
:hash_mismatch
echo [error] PS3_GAME\USRDIR\EBOOT.elf does not match this build!
echo         expected: %EXPECTED%
echo         actual:   %ACTUAL%
echo         The lifted code only matches the exact decrypted EBOOT.elf this
echo         build was lifted from. Replace the file with the matching dump.
goto :fail
:logs_failed
echo [error] Could not create/use the "logs" directory (logs exists as a file or is not writable).
goto :fail
:junction_failed
echo [error] Could not create/use the directory junction hdd\PS3_GAME -> ..\PS3_GAME.
echo         Make sure this folder is on an NTFS drive and that hdd\PS3_GAME is
echo         not an ordinary file or an unrelated directory.
goto :fail
:fail
echo.
pause
exit /b 1
