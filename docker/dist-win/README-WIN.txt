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
Put LittleBigRecomp.exe, LittleBigRecomp.bat, README-WIN.txt and
EBOOT.elf.sha256 directly in the folder that already contains PS3_GAME\,
PS3_UPDATE\ and PS3_DISC.SFB:

  <game root>\
    PS3_DISC.SFB
    PS3_UPDATE\PS3UPDAT.PUP
    PS3_GAME\
      PARAM.SFO
      USRDIR\
        EBOOT.BIN
        EBOOT.elf              <- must be DECRYPTED and match EBOOT.elf.sha256
        data.farc
        data.sdat
        output\blurayguids.map
        gamedata\...
    LittleBigRecomp.exe        <- this build (game-derived, do not redistribute)
    LittleBigRecomp.bat        <- launcher (double-click this)
    README-WIN.txt
    EBOOT.elf.sha256           <- SHA-256 of the EBOOT.elf this build was lifted from
    hdd\                       <- created by the launcher on first run
      PS3_GAME\  (junction -> ..\PS3_GAME)
      home\00000001\savedata\  <- game saves land here
      game\<TITLEID>\          <- game install/cache data lands here
    logs\
      run-YYYYMMDD-HHMMSS.log  <- created on each run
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
The log prints "[cellGame] WARNING: content root is N characters; Windows
paths over 260 need LongPathsEnabled=1 ..." when the host path gets close.

If the game shows that your profile is corrupt after an earlier failed run,
quit the game and delete hdd\home\00000001\savedata\ while it is closed,
then start again: an old long-path truncation bug could leave a half-created
profile there. Also delete hdd\PS3_GAME\USRDIR\data.sdat.dec (that is inside
your disc folder) if an older build left one: the decrypted data.sdat cache
now lives in hdd\cache\sdat\ and is never written into PS3_GAME\.

FIRST RUN
---------
1. Make sure PS3_GAME\USRDIR\EBOOT.elf is the decrypted ELF (not EBOOT.BIN) and
   that its SHA-256 matches EBOOT.elf.sha256 (the launcher checks this with
   certutil and refuses to start on a mismatch, because the lifted code only
   matches that exact binary).
2. Double-click LittleBigRecomp.bat. Do not run the exe directly without the
   launcher: it sets the required environment variables below.
3. The launcher creates hdd\ and the junction hdd\PS3_GAME -> ..\PS3_GAME (no
   administrator rights required), then starts:
       LittleBigRecomp.exe PS3_GAME\USRDIR\EBOOT.elf
   stdout+stderr are written to logs\run-YYYYMMDD-HHMMSS.log (and echoed to the
   console window). The window stays open with "pause" when the game exits.
4. In a level, START on the pad opens the in-level pause menu.

ENVIRONMENT THE LAUNCHER SETS (and how guest paths map)
-------------------------------------------------------
  PS3_VFS_ROOT=<game root>\hdd
  SPU_INTERP_UNLIFTED=1   (FMOD's runtime-relocated DSP plugins run in the SPU
                           interpreter; no static lift exists for those addresses)
  PS3_NET_SOCKETS=1       (LBP runs single-player as a local network session
                           over loopback sockets)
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
  * logs\run-YYYYMMDD-HHMMSS.log from this folder (the complete file).
  * Your GPU name and driver version from dxdiag (Win+R -> dxdiag -> Display).
  * Windows version, and whether a window/logo/level appeared before the crash.
  * Any message shown in the console window.
The runtime prints a [CRASH] block with RIP/RVA and last HLE NID; the log file
captures it.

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
Uncomment lines in LittleBigRecomp.bat (or set them before running):
  FN_TRACE_EXIT=1            dump each thread's function trace at exit
  FN_TRACE_AT=<sec>          dump traces after N seconds
  FN_PROBE=<hexaddr,...>     log entry/return of guest functions
  FN_PROBE_REGS=1            add all GPRs to FN_PROBE lines
  FN_DUMP_AT=<fn>[:n]        dump guest memory at function entry
  FN_DUMP_SEC=<sec>          dump guest memory after N seconds
  AUDIO_WAV=<file>           write raw f32le stereo 48 kHz mix
  AUDIO_UNDERRUN=1           log audio queue underruns
  PAD_FILE=<file>            drive the pad from a file (0x4000 = CROSS, 0x0008 = START)
  RSX_TEX_LOG=1 / RSX_TEX_DUMP=1 / RSX_ZSAMPLE_LOG=1
  PS3_FSLOG=1                log cellFs open/mkdir failures
  SPURS_KTRACE=1             SPURS kernel trace
  PS3_DEBUG=logs\debug.cmd   file-based debug console (help/threads/stat/mem)
Full knob list: ps3recomp/docs/DIAGNOSTICS.md.
