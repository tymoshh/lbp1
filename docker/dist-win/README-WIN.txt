LittleBigRecomp - LittleBigPlanet (PS3) static recompilation, Windows x64 build
==============================================================================

IMPORTANT - FIRST WINDOWS RUN
------------------------------
This is the first Windows x86-64 build of this port (the port was developed and
validated on macOS arm64/Metal). It may crash, hang, render incorrectly, or fail
to get past boot. The D3D12 rendering backend is older than the Metal path.
Please run it and send back the log (see "If it crashes" below) - that is the
whole point of this drop.

This package contains NO game data. It only contains the recompiled executable
and launcher; the PS3 disc files stay on your machine.

WHAT YOU NEED
-------------
* Windows 10 or 11, 64-bit (x86-64).
* A GPU/driver with Direct3D 12 Feature Level 11_0 support (D3D12 backend).
* An extracted copy of your own LittleBigPlanet PS3 disc, including a
  *decrypted* EBOOT.elf at PS3_GAME\USRDIR\EBOOT.elf.
* No Visual C++ Redistributable is required: the exe is linked with the static
  CRT (/MT). It uses only built-in Windows DLLs (d3d12.dll, dxgi.dll,
  d3dcompiler_47.dll, xinput, kernel32/user32/gdi32/winmm/ws2_32/ole32/bcrypt).
* An XInput-compatible gamepad (Xbox 360/One/Series controller or similar).
* NTFS filesystem for the game folder (the launcher creates a directory
  junction; FAT/exFAT cannot).

FOLDER LAYOUT (drop this package into the game root)
-----------------------------------------------------
Put LittleBigRecomp.exe and Launcher.bat directly in the folder that
already contains PS3_GAME\, PS3_UPDATE\ and PS3_DISC.SFB:

  <game root>\
    PS3_DISC.SFB
    PS3_UPDATE\PS3UPDAT.PUP
    PS3_GAME\
      PARAM.SFO
      USRDIR\
        EBOOT.BIN
        EBOOT.elf              <- must be DECRYPTED and match Launcher.bat's hash
        data.farc
        data.sdat
        output\blurayguids.map
        gamedata\...
    LittleBigRecomp.exe        <- this build (game-derived, do not redistribute)
    Launcher.bat               <- the launcher (double-click this; all knobs on by default)
    hdd\                       <- created by the launcher on first run
      PS3_GAME\  (junction -> ..\PS3_GAME)
      home\00000001\savedata\  <- game saves land here
      game\<TITLEID>\          <- game install/cache data lands here
      cache\shaders\           <- Vulkan disk shader cache (on by default;
                                  see "VULKAN SHADER CACHE AND STATS" below)
    logs\
      errors-<HHMMSScc>-<random>.log <- LBP_LOG=0 (default): stderr only;
                                    fresh file per run, deleted if empty. With
                                    the per-second STATS lines on by default a
                                    clean run keeps a STATS-only file there
                                    (kept, not an error)
      run-YYYYMMDD-HHMMSS.log  <- LBP_LOG=1 only: full stdout+stderr log
                                 (fallback: run-<HHMMSScc>-<random>.log)
    dev_flash\                 <- OPTIONAL, see below

KEEP THE GAME FOLDER PATH SHORT (IMPORTANT ON WINDOWS)
------------------------------------------------------
Install the game at a short path such as C:\LBP1. Do not put it deep under
C:\Users\<your name>\Desktop\... .
The runtime supports host paths up to 4096 characters and this exe embeds a
longPathAware manifest, but Windows only allows paths longer than 260
characters when BOTH of these are true:
  * the exe has the longPathAware manifest (this build does), AND
  * HKLM\SYSTEM\CurrentControlSet\Control\FileSystem\LongPathsEnabled is 1
    (DWORD; off by default, and needs a reboot).
The game's own hdd\game\<TITLEID>\... and hdd\home\00000001\savedata\...
paths add roughly 80 characters below the game root, so a deeply nested game
folder can still hit the 260-character limit and fail to load or save even
with the manifest. C:\LBP1 avoids all of this.
With LBP_LOG=1 the log prints "[cellGame] WARNING: content root is N
characters; Windows paths over 260 need LongPathsEnabled=1 ..." when the host
path gets close (that message is written to stdout, so it is not kept in the
default quiet mode).

If the game shows that your profile is corrupt after an earlier failed run,
quit the game and delete hdd\home\00000001\savedata\ while it is closed,
then start again: an old long-path truncation bug could leave a half-created
profile there. Also delete hdd\PS3_GAME\USRDIR\data.sdat.dec (that is inside
your disc folder) if an older build left one: the decrypted data.sdat cache
now lives in hdd\cache\sdat\ and is never written into PS3_GAME\.

FIRST RUN
---------
1. Make sure PS3_GAME\USRDIR\EBOOT.elf is the decrypted ELF (not EBOOT.BIN)
   and that its SHA-256 matches the hash built into Launcher.bat (the launcher
   checks this with certutil and refuses to start on a mismatch, because the
   lifted code only matches that exact binary).
2. Double-click Launcher.bat (see "WHICH LAUNCHER TO USE" below). Do not run
   the exe directly without the launcher: it sets the required environment
   variables.
3. The launcher creates hdd\ and the junction hdd\PS3_GAME -> ..\PS3_GAME (no
   administrator rights required), then starts:
       LittleBigRecomp.exe PS3_GAME\USRDIR\EBOOT.elf
   By default logging is OFF (LBP_LOG=0): stdout is discarded and stderr
   (crash/hang/fatal diagnostics, plus the per-second [RSX vulkan][STATS]
   performance lines that are on by default) is written to
   logs\errors-<HHMMSScc>-<random>.log. That file is deleted again when
   empty; when it holds only STATS lines the launcher keeps it and reports it
   as stats, not as an error. The window closes on a clean exit and pauses on
   a non-zero exit code. See "LOGS AND LBP_LOG" below.
4. In a level, START on the pad opens the in-level pause menu.

WHICH LAUNCHER TO USE
---------------------
One launcher is shipped: Launcher.bat. It runs LittleBigRecomp.exe and sets all
runtime defaults below (the former FAST and EXPERIMENTAL knobs are now the
defaults). Every variable is set only with "if not defined", so a value you set
in cmd before launching overrides it, e.g. set "PS3_FPS_CAP=0".

  PS3_FMOD_LIFT=1               FMOD DSP plugin lift ON by default with
                                self-checking verify (see the note below);
                                set PS3_FMOD_LIFT=0 before launching to opt out
  PS3_FMOD_LIFT_VERIFY=64       self-checking verify: the first 64 calls of
                                every lifted entry are compared with the
                                interpreter; a mismatching plugin is disabled
                                permanently and logged ([FMODLIFT] MISMATCH)
  PS3_FMOD_LIFT_DUMP=16         print first differing bytes on a mismatch
  PS3_FMOD_LIFT_REVERIFY=4096   periodic re-verification: every 4096th call of
                                each lifted entry after the first 64 calls is
                                re-checked against the interpreter (patch 56)
  PS3RECOMP_VK_BATCH_FAST=1     Vulkan batched-draw fast path (patch 44:
                                descriptor-set cache, persistent render pass,
                                bind elision)
  PS3_SPURS_WK_ARG9=1           SPURS maxContention fix (more SPU lanes)
  PS3_USLEEP_PRECISE=1          precise timed usleep for sleeps >= 1 ms
  PS3_VK_GPU_TIME=1             GPU ms on the [FRAMETIME] lines
  PS3RECOMP_VK_STATS=1          per-second [RSX vulkan][STATS] lines
  PS3_VK_DRAW_PHASES=1          per-draw phase timing lines ([RSX vulkan][DRAW];
                                needs PS3RECOMP_VK_STATS=1)
  PS3_PM_NATIVE=1               native SPU policy-module kernels for the hot
                                lifted job-module functions (patches 51/55);
                                set PS3_PM_NATIVE=0 before launching to opt out
  PS3_PM_NATIVE_VERIFY=64       shadow-verify the first 64 calls of each
                                native kernel entry against the lifted code
  PS3_FMOD_KERNELS=1            native audio kernels (patch 59): FMOD plugin
                                lowpass and IMA-ADPCM loops (ADPCM only for
                                a7 >= 4; smaller blocks stay lifted; compressor
                                and image-4 copy need opt-in
                                PS3_FMOD_KERNEL_COMPRESSOR=1 /
                                PS3_FMOD_KERNEL_COPY=1, default OFF);
                                shadow-verified by PS3_FMOD_LIFT_VERIFY=64;
                                set PS3_FMOD_KERNELS=0 to opt out
  PS3RECOMP_VK_TEX_DEFER=1      texture create/release join the open GPU batch
                                instead of waiting (patch 60)
  PS3RECOMP_VK_ASYNC_PRESENT=1  presenting a frame does not block on the GPU
                                (patch 60); set both to 0 to opt out
  PS3_AUDIO_STRETCH=1           no holes in the sound when the game's audio
                                mixer is late (patch 69); playback slows
                                slightly at the same pitch; 0 opts out
  PS3_FMOD_GATE_COPY=1          less work per audio effect plugin load (patch
                                70); see the [FMODGATE] log lines; 0 opts out
  PS3RECOMP_RSX_SAMPLE_MASK=1   sample mask for see-through layers (patch 77);
                                0 opts out
  PS3_FPS_CAP=30                hold the game at the 30 fps its physics expect
                                (patch 78); 0 opts out
  PS3_VBLANK_HZ=60              exact 60 Hz beat, so the cap is exactly 30
  PS3_PRESENT_ONCE=1            show each game frame once, so FPS counters give
                                the real rate (patch 79); 0 opts out
  PS3RECOMP_VK_OVERLAY=1        display-only FPS/draws overlay on the game frame
                                (patch 81); default on, 0 disables
  PS3_PPU_RIP=1                 [PPURIP] rows: which game functions the main
                                thread really spends time in (patch 84);
                                2 = other PPU threads too, 0 = off
  PS3_SPU_RIP=1                 [SPURIP] rows: which code the SPU job threads
                                really run (patch 92); 0 = off
  PS3_CORE_BUDGET=4             always plan for a 4-thread CPU: wait without
                                keeping cores busy, 4 SPU job lanes (86, 88);
                                1 = go by the real CPU count, 0 = off
  PS3_PM_SLOTCACHE=1            SPU job workers skip a shared lock (patch 30);
                                0 = off
  PS3_PM_NOWAKE_GUARD=1         SPU job workers skip needless wake-up calls
                                (patch 30); 0 = off
  PS3_SPU_FASTJMP=1             SPU jobs exit and return from interrupts
                                without the slow Windows stack unwinder
                                (patch 87); 0 = off
  PS3_GPROF_TOP=64              print 64 PC buckets per [GPROF2] row instead of
                                8 (patch 42/59; symbolise with
                                tools/gprof_symbolize.py)
  PS3_SPU_INTERP_FAST=1         fast SPU interpreter (bit-exact; 0 restores the
                                legacy loop)
  PS3_FRAMETIME=1               per-second [FRAMETIME] percentile line
  PS3_GUEST_PROF=1              guest hot-spot sampler ([gprof] lines)
  PS3_SCBLOCK_PROF=1            syscall blocking report ([BLOCK]/[BLOCKSUM])
  PS3RECOMP_LOG_ASYNC=1         batched stderr (0 = old unbuffered stderr)
  PS3_USLEEP_BACKOFF_US=20      adaptive backoff for the 10 us poll loop
  PS3_USLEEP0_YIELD=1           usleep(0) yields to a ready sibling
  PS3_USLEEP_HIST=1             per-second usleep histogram ([USLEEP] lines)
  PS3_PACE_STATS=1              per-second [PACE] frame-pacing line
  PS3_THREAD_PROF=1             per-second [THREADS] report
  PS3_SPUJOB_PROF=1             per-second [SPUJOBS] report
  PS3_THREADS_MAX=48            printed [THREADS] row cap (1..128)
  PS3_HOSTPROF=1                second-wave host profiling ([GPROF2], etc.)
  PS3_GPROF_HZ=500              host-profiling sampling rate
  PS3_PMWAIT_PROF=1             [PMWAIT] SPURS wait/compute split
  PS3_PMWAIT_SITES=0            per-op site clocks (diagnostic A/B only)
  PS3_NET_SOCKETS=1             loopback sockets for the single-player session
  PS3RECOMP_VK_SHADER_CACHE=1   Vulkan disk shader cache
  PS3RECOMP_VK_GUEST_PROGRAMS=1 Vulkan guest shader programs (set by the
                                Vulkan package's launcher)

The FMOD DSP plugin lift (PS3_FMOD_LIFT) is ON by default with the self-check
(PS3_FMOD_LIFT_VERIFY=64) and periodic re-verification
(PS3_FMOD_LIFT_REVERIFY=4096). History: the win-v24 package froze at 60-78 s
because the self-check's reference pass escaped the plugin segment; fixed in
patch 56. To opt out for an A/B run, run `set "PS3_FMOD_LIFT=0"` in cmd before
launching. The native policy-module kernels are opt-out the same way with
`set "PS3_PM_NATIVE=0"`. The native audio kernels are opt-out the same way with
`set "PS3_FMOD_KERNELS=0"`; compressor and image-4 copy kernels additionally
need `set "PS3_FMOD_KERNEL_COMPRESSOR=1"` / `set "PS3_FMOD_KERNEL_COPY=1"`
(both default OFF). The 64-bucket [GPROF2] output is opt-out with
`set "PS3_GPROF_TOP=8"` (or any value 1..64). The [GPROF2] PCs can be
symbolised with `tools/gprof_symbolize.py LOG --lifted <lifted-tree>` (see
docs/PATCH_STACK.md).

The launcher is a single .bat: it prints a short "[launcher] knobs: ..." banner
and writes that line as the first line of logs\errors-<HHMMSScc>-<random>.log
in the default quiet mode, so a log always records which knobs produced it (a
log holding only the [launcher] line is deleted and reported as no
diagnostics, exactly like an empty log).

LOGS AND LBP_LOG
----------------
The launcher has a single switch near the top of Launcher.bat:

    set "LBP_LOG=0"

Only the exact value 1 enables full logging; any other value (including an
empty or unset LBP_LOG) uses the quiet path.

  0 (default, quiet): LittleBigRecomp.exe runs directly with stdout sent to
    NUL and stderr redirected to a FRESH logs\errors-<HHMMSScc>-<random>.log
    (local time HHMMSScc plus %RANDOM%; if that name already exists a new
    %RANDOM% is drawn), so logs never grow unbounded across runs. The crash
    and hang diagnostics ([CRASH], [HANG], fatal startup errors) are written
    to stderr, so they are captured even in quiet mode. With STATS enabled by
    default (see "VULKAN SHADER CACHE AND STATS" below) stderr also holds
    per-second "[RSX vulkan][STATS]" lines; a log that holds ONLY those lines
    is kept and reported as stats, not as an error. If the game exits cleanly
    and nothing at all was written to stderr, the empty errors log is deleted.
    The console window pauses only when the exit code is non-zero.
  1 (full logging): stdout and stderr are echoed to the console and saved
    together in logs\run-YYYYMMDD-HHMMSS.log (PowerShell tee, with a direct
    redirect fallback; if PowerShell is unavailable the fallback name is
    logs\run-<HHMMSScc>-<random>.log). The window always pauses with "pause".
    Full logging slows the game noticeably (every line is written and
    echoed); use it only when you need a complete log for a bug report.

Edit the single set "LBP_LOG=0" line to set "LBP_LOG=1" to enable full
logging, then run Launcher.bat again. Crash minidumps, when written,
go to crash\crash-<pid>-<tick>.dmp next to the exe (PS3RECOMP_MINIDUMP=0
disables them; PS3RECOMP_MINIDUMP=<dir> redirects them).

DIAGNOSTIC LOGS (on by default; what to send us)
------------------------------------------------
The launcher turns on a few cheap diagnostics by default. All of them write
to stderr, so they land in logs\errors-*.log in the quiet mode (LBP_LOG=0).

  PS3_GUEST_PROF=1       [gprof] lines every 5 s: the guest code addresses
                         where the game spends its time (top 10, with % of
                         samples and thread name). Sampled every 5 ms; negligible
                         CPU (estimate, no locks).
  PS3_SCBLOCK_PROF=1     [BLOCK] lines (a system call blocked for >= 150 ms,
                         at most 40 per run) and [BLOCKSUM] every 2 s (system
                         calls with >= 300 ms total). Shows where a thread
                         waits. A few tens of nanoseconds per system call (estimate).
  PS3RECOMP_VK_STATS=1   [RSX vulkan][STATS] every second (see below).
  PS3RECOMP_LOG_ASYNC=1  stderr is written in batches, not one write per line,
                         so logging does not stall the game. Lines reach the
                         file within 250 ms, and everything is flushed at exit
                         and before a [CRASH] report. Set it to 0 to go back
                         to unbuffered stderr (only useful to compare).

Volume (Wine soak, 300 s, all of the above plus YDKJ_PACETRACE): about 2.7 MB
per hour of stderr: [BLOCKSUM] ~1.1 MB, [gprof] ~0.5 MB, the rest STATS and boot
lines. A typical quiet run is smaller (no PACETRACE). Old files are safe to delete.

To turn one of them off, set it to 0 before launching (for example
"set PS3_GUEST_PROF=0") or edit its "if not defined" line in the .bat.

OFF by default (ask before turning on; each one changes behaviour):
  set "YDKJ_PACETRACE=1"  presents every frame on a fixed clock instead of on
                          guest flips. Partial frames may flash; it changes the
                          picture, so do not use it for a visual comparison.
  set "PS3_SAMPLE=50"     sampling profiler: suspends every game thread and
                          takes a process snapshot every 50 ms. Several percent
                          CPU (estimate) and it distorts the timing it measures.
  set "PS3_SCENTER=1"     writes and flushes a line for every system call. Very
                          slow; only for a hang inside a system call.

WHAT TO SEND WITH A PERFORMANCE OR CRASH REPORT
  1. the newest logs\errors-*.log file (complete; do not trim it)
  2. your GPU name (dxdiag) and a one-line description of what you were doing
  3. the time you started the game and the time of the problem
A file with only [RSX vulkan][STATS], [gprof] and [BLOCK]/[BLOCKSUM] lines is a
normal performance log; the launcher says so. Crash minidumps are in crash\.

VULKAN SHADER CACHE AND STATS (on by default)
---------------------------------------------
The launcher sets two Vulkan knobs by default (both overridable - set them
before running the .bat, or edit the "if not defined" lines in it):

  PS3RECOMP_VK_SHADER_CACHE=1   disk shader cache
  PS3RECOMP_VK_STATS=1          per-second performance lines on stderr

Shader cache: compiled Vulkan shaders (SPIR-V plus the VkPipelineCache file)
are saved under <game root>\hdd\cache\shaders\ (PS3_VFS_ROOT\cache\shaders;
PS3RECOMP_VK_SHADER_CACHE_DIR or RSX_SHADER_CACHE_DIR override that). After a
level has been run once, later runs skip recompiling the same shaders, so
startup and first level loads get faster. The folder is bounded (64 MiB by
default, PS3RECOMP_VK_SHADER_CACHE_MAX_MB) and deleting it is always safe -
it simply refills on the next run. To turn the cache off set
PS3RECOMP_VK_SHADER_CACHE=0 before launching (PS3RECOMP_VK_NO_SHADER_CACHE=1
is an alternative kill switch).

STATS lines: with PS3RECOMP_VK_STATS=1 the Vulkan backend writes one
"[RSX vulkan][STATS] t=... fps=..." line to stderr per second, plus one
"[RSX vulkan][STATS][WORST]" worst-frame line every 10 s - about 3.6k lines
per hour of play. In the default quiet mode they land in
logs\errors-*.log; a file holding nothing but STATS lines is kept by the
launcher and reported as stats, not as an error (old STATS logs are safe to
delete). They are useful when reporting performance: attach the errors log,
or extract just the stats lines with
findstr /c:"[RSX vulkan][STATS]" logs\errors-*.log. To disable, set
PS3RECOMP_VK_STATS=0 (or empty) before launching.

ENVIRONMENT THE LAUNCHER SETS (and how guest paths map)
-------------------------------------------------------
  PS3_VFS_ROOT=<game root>\hdd
  SPU_INTERP_UNLIFTED=1   (FMOD's runtime-relocated DSP plugins run in the SPU
                           interpreter; no static lift exists for those addresses.
                           The runtime default is interpret when unset; set =0
                           before launching for the old loud stop, logged as
                           "... ending the job (SPU_INTERP_UNLIFTED=0)")
  PS3_NET_SOCKETS=1       (LBP runs single-player as a local network session
                           over loopback sockets)
  PS3RECOMP_VK_SHADER_CACHE=1  (Vulkan disk shader cache, on by default; set
                           =0 to disable - see "VULKAN SHADER CACHE AND STATS")
  PS3_GUEST_PROF=1             (guest hot-spot sampler, [gprof] lines)
  PS3_SCBLOCK_PROF=1           (system-call blocking report, [BLOCK]/[BLOCKSUM])
  PS3RECOMP_LOG_ASYNC=1        (batched stderr; =0 for the old unbuffered stderr)
  PS3RECOMP_VK_STATS=1         (per-second Vulkan performance lines on stderr,
                           on by default; set =0 to disable)
  PS3_DEV_FLASH=<game root>\dev_flash if that folder exists, else
                %APPDATA%\rpcs3\dev_flash if it exists, else unset with a warning

Guest path mapping (runtime/ppu/ppu_fs.cpp and runtime/syscalls/sys_fs.c):
  /dev_bdvd/*   -> <root>\hdd\*        (disc reads resolve through the
                                        hdd\PS3_GAME junction to PS3_GAME\)
  /app_home/*   -> <root>\hdd\*
  /dev_hdd0/*   -> <root>\hdd\*        (saves: hdd\home\00000001\savedata\...;
                                        install/cache: hdd\game\<TITLEID>\...)
  /dev_hdd1/*   -> <root>\hdd\*
  /dev_flash/*  -> <PS3_DEV_FLASH>\*
  /host_root/*, /dev_usb000/*, /dev_usb/* -> <root>\hdd\*
The disc tree itself is not modified by the launcher; guest writes go to hdd\.
The runtime also reads PS3_GAME\PARAM.SFO through the junction to get the title
ID (used by cellGame/cellSaveData paths).

OPTIONAL: PS3 firmware (dev_flash)
----------------------------------
The runtime's file layer maps /dev_flash/* to PS3_DEV_FLASH. LittleBigPlanet's
EBOOT contains no /dev_flash path strings (it uses /app_home, /dev_hdd0 and
/dev_hdd1), so boot should work WITHOUT dev_flash. If a firmware file is ever
requested, serve it from your own firmware dump:
  1. In RPCS3: File > Install Firmware, choose PS3_UPDATE\PS3UPDAT.PUP from
     your own disc (next to PS3_GAME\).
  2. Either copy RPCS3's dev_flash folder next to this .bat (as .\dev_flash\),
     or leave it in %APPDATA%\rpcs3\dev_flash (the launcher finds both).
Never redistribute dev_flash; it is Sony firmware, not part of this package.

IF IT CRASHES / WHAT TO SEND BACK
---------------------------------
Please send:
  * The log file from this folder: logs\errors-<HHMMSScc>-<random>.log in the
    default quiet mode (stderr only), or logs\run-YYYYMMDD-HHMMSS.log (or its
    run-<HHMMSScc>-<random>.log fallback) if you ran with LBP_LOG=1 (complete
    stdout+stderr). If logs\ is empty, rerun with LBP_LOG=1 and reproduce the
    problem.
  * Your GPU name and driver version from dxdiag (Win+R -> dxdiag -> Display).
  * Windows version, and whether a window/logo/level appeared before the crash.
  * Any message shown in the console window.
The runtime prints a [CRASH] block with RIP/RVA, last HLE NID and a host
backtrace to stderr (and [HANG] when no frame is presented for 60 s), so quiet
mode captures those in logs\errors-*.log. A crash minidump, if created, is in
crash\ next to the exe. Note that some non-fatal diagnostic messages are
printed to stdout only and therefore appear only with LBP_LOG=1. An errors log
that contains only "[RSX vulkan][STATS]" lines is not an error: it is the
per-second performance output (on by default) kept from a run that otherwise
exited cleanly.

KNOWN LIMITS (from the macOS port, may differ on Windows/D3D12)
---------------------------------------------------------------
* An occasional frame flashes a bright wedge.
* Depth/stencil clears ignore the scissor rectangle.
* FMOD's runtime-relocated DSP plugins (and any unlifted SPU code) run through
  the SPU interpreter; audio timing/performance may differ.
* Build target: LittleBigPlanet (PS3) TITLE_ID BCES00611, APP_VER 01.25,
  VERSION 01.01, PS3_SYSTEM_VER 03.1500 (from PS3_GAME\PARAM.SFO). This build
  was lifted from the decrypted EBOOT.elf with SHA-256
  71735b56261f58d5bb38c71e44fb51191d5a8356b4c2affc75cc71e6ebb639ab.
  The upstream port README describes BCES00141 v02.00; the repo's lift scripts
  had 00141-specific offsets (CODE_END, WWS policy/voice blob addresses,
  data.sdat layout). The lift scripts were made data-driven for CODE_END and
  data.sdat, and the 46 WWS job modules were lifted, but the WWS policy module
  and raw voice-codec job addresses in this EBOOT do not match the 00141
  constants (bytes sit in zero-initialised BSS, not file data) and are not
  pre-lifted; those run (if at all) through the SPU interpreter, so loading
  into a level may fail, stall or run very slowly. See lift-report.md.
* The Windows port has not been runtime-tested on real Windows hardware yet
  (only cross-compiled and statically inspected).

OPTIONAL DIAGNOSTIC KNOBS
-------------------------
Uncomment lines in Launcher.bat (or set them before running); full
diagnostic output needs LBP_LOG=1:
  FN_TRACE_EXIT=1            dump each thread's function trace at exit
  FN_TRACE_AT=<sec>          dump traces after N seconds
  (the next three need a build made with LBP_FN_PROBES=1)
  FN_PROBE=<hexaddr,...>     log entry/return of guest functions
  FN_PROBE_REGS=1            add all GPRs to FN_PROBE lines
  FN_DUMP_AT=<fn>[:n]        dump guest memory at function entry
  FN_DUMP_SEC=<sec>          dump guest memory after N seconds
  AUDIO_WAV=<file>           write raw f32le stereo 48 kHz mix
  AUDIO_UNDERRUN=1           log audio queue underruns
  PAD_FILE=<file>            drive the pad from a file (0x4000 = CROSS, 0x0008 = START)
  PS3RECOMP_VK_SHADER_CACHE=0  disable the disk shader cache (on by default)
  PS3RECOMP_VK_STATS=0         disable the per-second STATS lines (on by default)
  RSX_TEX_LOG=1 / RSX_TEX_DUMP=1 / RSX_ZSAMPLE_LOG=1
  PS3_FSLOG=1                log cellFs open/mkdir failures
  SPURS_KTRACE=1             SPURS kernel trace
  PS3_DEBUG=logs\debug.cmd   file-based debug console (help/threads/stat/mem)
Full knob list: ps3recomp/docs/DIAGNOSTICS.md.
