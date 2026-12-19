# Loading-screen stall: root cause, fix and crash diagnostics

Base: `ps3recomp` `origin/lbp` (`d15591b4bdbad8e4adf573e61904a47566d43039`) + the
existing committed patches (`ps3recomp-lbp-win.patch`,
`ps3recomp-lbp-gfxfix.patch`, `ps3recomp-lbp-paths.patch`), BCES00611 disc
(`EBOOT.elf` SHA-256 `71735b56...39ab`).

## Result in one paragraph

The stall is **not** in SPURS/WWS policy scheduling, FMOD, Bink, `cellAudio` or
`cellMic`.  The game's main PPU thread is trapped inside its per-frame keyboard
poll (`func_001D20D8`, EBOOT `0x001D20D8..0x001D25E4`): it calls
`cellKbRead` (import stub `0x00743374`, NID `0xFF0A21B7`) and then loops over
the `CellKbData.len` events calling `cellKey2CharGetChar` (stub `0x00743494`,
NID `0x56776C0D`).  Both imports were unresolved in our HLE.  The unresolved
path returns `CELL_OK` without writing out-parameters, so `len` is read from
uninitialised guest stack memory and the inner event loop never terminates;
`cellKey2CharGetChar` also leaves `processed == 0`.  The main thread never
returns to the frame loop, so RSX flips freeze (observed at 239 in the pre-fix
Wine reproduction), the last loading-screen frame stays on screen, and the
game withholds `cellAudioPortStart(2)` simply because it never reaches the
call.  The same check also uncovered a wrong
`cellKey2char` HLE ABI (the real `cellKey2CharOpen/Close/SetMode` take a
128-byte guest handle pointer, not an integer handle; error codes use the
`0x801213xx` base), and a missing `cellKbGetConfiguration`
(NID `0x1F71ECBE`).  `ps3recomp-lbp-inputfix.patch` implements the real
`sys_io` keyboard ABI and `cellKey2char` ABI; after it, the same Wine run
executes `[cellKb] SetCodeType(port=0, codetype=0)`,
`[cellKb] SetReadMode(port=0, rmode=0)`, calls
`cellAudioPortStart(port=2)` at the same point as RPCS3, plays through the
intro movie/port-2 open/stop/close sequence, and reaches the save/profile
milestone (`DataCheck(BCES00141_USER1)`, `ICON0.PNG`, `littlefart1`) that the
RPCS3 oracle reaches at `0:02:13`.

`ps3recomp-lbp-crashdiag.patch` adds the requested Windows crash diagnostics
(VEH/UEF with exception code/address/module+RVA, guest function
`func_XXXXXXXX+off`, host + guest thread id/name, last HLE breadcrumb, guest
registers, host backtrace, `dbghelp` `MiniDumpWriteDump` to `crash\`, stdout/
stderr flush) and an RSX-progress hang watchdog (`PS3RECOMP_HANG_SECS`, default
12 s) which prints per-thread guest stacks once using the `PS3_DEBUG threads`
path.  It fired in the post-fix Wine run when RSX activity later stopped,
proving it distinguishes a hang from a crash.

## 1. Evidence in the user's real-Windows log

Log: `logs/run-20262-02-175901.log`, 28,894 lines after stripping NUL bytes
(PowerShell `2>&1` capture; CRLF).

- No `[CRASH]` or `[ABORT]` line exists anywhere; the log ends mid-activity
  with the repeated steady-state loops.  That is consistent with a hang that
  was terminated externally (user closed/killed the window) or a fast-fail
  path that bypassed the old filter; it is not evidence of a normal exit.
  `LittleBigRecomp.bat` would write `[done] exited with code ...` after exit;
  the raw captured log stops before that.
- Boot reaches the audio/mic stage:
  - `12796 [cellMic] Init()`
  - `12797 ERROR: Runtime configuration of SPU encoders and decoders is not
    currently implemented`
  - `12799/12821 ... CreateJobChainWithAttribute(... "SPEEXJobChain")`
  - `13025 Bink Audio Thread`, `13031 Bink IO Thread`, `13128 FMOD thread
    for FMOD_NONBLOCKING`, `13542 FMOD file thread`.
- `cellAudio` port 2 is opened, stopped, closed, reopened, but **never
  started**:
  - `12947 PortOpen(2)`, `12962 PortStop(2)`, `12963 PortClose(2)`,
    `13066 PortOpen(2)`; only `PortStart(port=0)` (12075) and
    `PortStart(port=1)` (12354) appear.
  - `24000 [cellAudio] port 2 HAS DATA but never started -- game withheld
    PortStart` (a symptom, emitted once by the mixer thread).
- Unresolved imports actually called by the game:
  - `12921 unresolved NID 0x7903400E` = `cellMicSetNotifyEventQueue`
    (RPCS3 also logs this as TODO and returns `CELL_OK`).
  - `13173 unresolved NID 0xFF0A21B7` = **`cellKbRead`**.
  - 36 x `unresolved NID 0x56776C0D` (lines `13175..~137xx`, capped
    logging) = **`cellKey2CharGetChar`**.
  - `cellMusicInitialize2` (`0xBE50B11E`) / `cellSearchInitialize`
    (`0xC81CCF8A`) also unresolved (not the first stall).
- `[cellKey2char] Open(arrangement=9535480)` (line 13105) shows the old HLE
  was called with the guest handle pointer as its `arrangement` argument
  (`9535480 = 0x009183?` guest EA) — the old signature was wrong.
- Steady-state loops visible afterwards: 9,305 `[cellSpurs] EventFlagSet
  0x0094EF00 satisfies SPU task slot 0 (taskset=0x45C3BA00 task=0)`, 218
  sampled `[spu_workload] WAIT_SIGNAL#N` prints (the logger prints the first
  200 and every 500th; implies tens of thousands of waits), 2,035
  `[spurs-pm] poll #1`, repeated `[WAIT] event_queue_receive(q=1
  timeout=33000) tid=15` (Pad thread) and `q=3 timeout=32000 tid=22` (mic
  thread).  These are downstream noise: FMOD's SPURS mixer tasks (taskset
  `0x45C3BA00`) and WWS policy work keep running because the PPU/FMOD
  threads are alive, while the main thread is stuck.

The 33 ms `event_queue_receive(q=1)` wait is the Pad/vblank thread
(`entry=0x00863A30`); it is a normal frame poll, not the stall.  The error
string at 12797 is the game's own `sys_tty_write` from EBOOT VA `0x795F08`
(file offset `0x785F08`), not an HLE/runtime error — RPCS3 logs the same
`sys_tty_write` at `0:00:57.039164`.

## 2. Wine reproduction before the fix

Run: `lbp1:wine-runner`, `LittleBigRecomp.exe` from the pre-fix `out/dist-win`
build, `PS3_VFS_ROOT=Z:\g\hdd` (fresh writable hdd + symlink to read-only
`/disc/PS3_GAME`), `SPU_INTERP_UNLIFTED=1`, `PS3_NET_SOCKETS=1`,
`PS3_VERBOSE=0`, `PS3_DEBUG=Z:\g\dbg.txt`, `PAD_SCRIPT` / `PAD_AUTOPRESS=1`,
timeout 420 s.  Log: local `wine-stall2.log` (task work dir); snapshots in
`stall2_threads1/2.txt`, `stall2_stat1/2.txt`.

- Exactly the same stage was reached: `[cellKb] Init(max_connect=2)`,
  `[cellMic] Init()`, `[cellKey2char] Open(arrangement=9535480)`,
  `PortOpen(2)`/`PortStop(2)`/`PortClose(2)`/`PortOpen(2)` and no
  `PortStart(2)`; `[cellAudio] port 2 HAS DATA but never started` at line
  9945.
- `PS3_DEBUG stat` showed flips advancing during boot (`214` at 134.7 s,
  `239` at 183.9 s) and then **frozen at 239** at 219.9 s and 232.3 s.
  `last HLE` stayed `0x56776C0D ((unimplemented))`.
- `PS3_DEBUG threads` at the stall (`guest threads, by guest lr`):
  - `guest-tid 1` (main) **`lr=0x001D23CC`** — that is the direct-call site
    in `func_001D20D8` immediately after `ctx->lr = 0x001D23CC;
    func_00743494(ctx)` (lift `ppu_recomp_003.cpp:70189`), where
    `func_00743494` is the `cellKey2CharGetChar` import stub (NID
    `0x56776C0D`).
  - `guest-tid 25` Bink IO `lr=0x0072D29C`, `guest-tid 2` Bink Audio
    `lr=0`, `guest-tid 19/20` FMOD waiting in `cellSpursEventFlagWait`, etc.
    `guest-tid 1` never moves.
- After the fix, the same snapshot shows main at
  `lr=0x0040AF54` (normal frame loop) during boot and later
  `lr=0x00379EE0` in a different wait (see section 6).

### Why unresolved `cellKbRead` hangs the main loop

`func_001D20D8` (lift of `ppu_recomp_003.cpp:69971`) is the game's keyboard
input update, called from the frame path (`ppu_recomp_000.cpp:7954`, call
site `0x14CF8`).  Its flow around `0x1D22F0..0x1D23CC`:

1. `cellKbRead(port, &CellKbData_on_stack)` (`sp+0x8C`; `led` +0x00,
   `mkey` +0x04, `len` +0x08 = `sp+0x94`, `keycode[]` +0x0C).
2. `r8 = [sp+0x94]` is loaded as the event count.
3. Inner loop over `r31 < r8`: reads `keycode[r31]` and calls
   `cellKey2CharGetChar(handle + r31*128, &kdata, &charCode, &charNum,
   &processed)` at `0x1D23CC`.
4. It only exits the inner loop when `processed == 0` or `r31 >= len`, and
   outer loop over `now_connect` keyboard ports.

Before the fix both imports resolved to the "unimplemented" path: it returns
`CELL_OK` **without writing the guest out-struct**.  `CellKbData` on the
stack was not cleared, so `len` was stack garbage (large), the loop ran a huge
number of iterations calling `cellKey2CharGetChar` (whose `processed` stack
byte stayed 0, so every iteration was skipped and the count was never
consumed), and the main thread never returned to the frame loop.  The game
therefore never called `cellAudioPortStart(2)`.

The old `cellKey2char` HLE also made the setup path fail before the read loop:
`cellKey2CharOpen` was declared `(u32 arrangement, CellKey2CharHandle*
handle)` and treated the guest handle pointer as `arrangement`, then returned
old invented error codes (`0x801216xx` instead of real `0x801213xx`), so the
game's connected-keyboard setup skipped `cellKey2CharSetMode`,
`cellKbSetCodeType(port, RAW)`, `cellKbSetReadMode(port, INPUTCHAR)` and
`cellKbGetConfiguration` (stub `0x007431B4`, NID `0x1F71ECBE`, also missing
from the HLE).  This is why the log's only keyboard line was the bogus
`[cellKey2char] Open(arrangement=9535480)`.

## 3. RPCS3 ground truth comparison

Oracle: `lbp1:rpcs3` 0.0.44 (pinned build `33afa21f`) headless run on the same
BCES00611 disc.  Our own 100 s headless run (`rpcs3-out/RPCS3.log`, copied
from `/config/rpcs3/RPCS3.log` on the shared firmware volume) plus the longer
`warmup2-headless/RPCS3.log` run from the concurrent oracle task:

- `0:00:07.987` (our run) `cellKb: cellKbInit(max_connect=2)` — same call
  ours makes at boot.
- `0:00:12.860` `cellMicInit()`; `0:00:12.867` `sys_tty_write` prints the
  exact same "ERROR: Runtime configuration of SPU encoders and decoders..."
  message; `cellMicSetNotifyEventQueue(key=0xdeadffff)` is TODO in RPCS3 too.
  SPEEXThread and the SPEEX job chain are created identically.  So `cellMic`
  and that error are not a divergence.
- `0:00:12.906` main_thread `cellAudioPortClose(portNum=2)`, then
  **`0:00:12.947` main_thread `cellAudioPortStart(portNum=2)` with LR
  `0x00726FFC`** (`cellAudioPortStart` from `func_00726F48`); the longer
  oracle run shows the same at `0:00:57.174958` after the initial
  open/stop-fail/close and creates the Bink Audio/IO threads; later
  `PortStop(2)`/`PortStart(2)` toggles follow during the movie, and
  `0:02:12.952` main closes port 2 and `lbpintro.bik`.  This matches our
  corrected run: `[cellKb] SetCodeType`, `[cellKb] SetReadMode`,
  `[cellAudio] PortStart(port=2)`, toggles, then `PortStop/Close(2)`.
- RPCS3's `cellKey2CharGetChar` is also marked TODO, but its
  `cellKbRead`/keyboard handler is implemented and returns `len=0` when no
  keys are pressed; the game's loop therefore exits normally.  Our old HLE
  left `len` untouched instead.
- At `0:02:13.66` the longer oracle run opens
  `BCES00141_USER1/ICON0.PNG` / `littlefart1` (save enumeration).  Our fixed
  Wine run reaches the same milestone (`wine-fixed.log` lines `8783..8796`
  for `DataCheck`, `ICON0.PNG`/`littlefart1`, after `PortStop/Close(2)` at
  6297/6298).

The `[cellAudio] port 2 HAS DATA...` warning is thus a **symptom** of the
main thread not reaching `cellAudioPortStart(2)`, not a `cellAudio` bug.

## 4. Fix: `ps3recomp-lbp-inputfix.patch`

Files: `libs/input/cellKb.c/.h`, `libs/misc/cellKey2char.c/.h`.

- `cellKb.c/.h`: implement the real PS3 API name **`cellKbRead`** (computed
  NID `0xFF0A21B7`, matching the EBOOT import) and **`cellKbGetConfiguration`**
  (NID `0x1F71ECBE`), keeping `cellKbGetData` as a compatibility alias for
  callers of the old name.  `cellKbInit` keeps the default port 0 connected;
  the game then calls `cellKbSetCodeType(0, RAW)`, `cellKbSetReadMode(0,
  INPUTCHAR)` and reads `len=0` (writes all out-fields deterministically).
  - `CELL_KB_ERROR_*` now use the SDK values (`FATAL 0x80121001`,
    `INVALID_PARAMETER 0x80121002`, `ALREADY_INITIALIZED 0x80121003`,
    `UNINITIALIZED 0x80121004`, `RESOURCE_ALLOCATION_FAILED 0x80121005`,
    `READ_FAILED 0x80121006`, `NO_DEVICE 0x80121007`,
    `SYS_SETTING_FAILED 0x80121008`) instead of the wrong
    `CELL_ERROR_BASE_KB (0x80121200)` OR values; `error_codes.h` was not
    changed, and no other tree file/tests/golden used the old numeric values.
  - `cellKbGetConfiguration` order matches PS3/RPCS3: uninit -> port range
    (`>= CELL_KB_MAX_KEYBOARDS`) -> connected check returning `NO_DEVICE`
    with **no** out-param writes -> null check -> three config writes ->
    `CELL_OK`.
  - `cellKbRead` order: uninit -> `port_no >= CELL_KB_MAX_KEYBOARDS ||
    !data` -> `INVALID_PARAMETER`; then `port_no >= s_kb_max_connect ||
    !kb->connected` zeroes `led`/`mkey`/`len` and returns `NO_DEVICE`.
    Zeroing before `NO_DEVICE` is an **intentional divergence** from RPCS3
    (which returns `NO_DEVICE` without writing): it guarantees `len=0` in the
    guest out-struct so LBP's poll loop can never read stale stack `len` even
    if a path ignores the error code.  For the path the game actually
    exercises, `cellKbInit` marks port 0 connected, `cellKbGetInfo` reports
    `now_connect=1`, so the outer loop in `func_001D20D8` only calls
    `cellKbRead(0)`, which returns `CELL_OK` with `led=mkey=len=0` (the same
    observable success behaviour as the earlier fix).  The lifted function
    also tests the return value against 0 right after the call and jumps to
    the epilogue on non-zero, so a `NO_DEVICE` result would still terminate
    the poll rather than loop.
- `cellKey2char.c/.h`: correct SDK ABI and error codes:
  - `CellKey2CharHandle` is a 128-byte guest struct addressed by EA;
    `cellKey2CharOpen(CellKey2CharHandle*)`, `Close(handle)` and
    `SetMode(handle, mode)` take that pointer (matching the game's
    `handle + port*128` layout).  Error base fixed `0x801216xx -> 0x801213xx`.
  - `cellKey2CharGetChar(handle, kdata, charCode, charNum, processed)` reads
    big-endian `CellKey2CharKeyData {led, mkey, keycode}` from guest memory,
    maps the raw HID usage + modifiers to a UTF-16 char, stores the char in
    the handle's 128-byte scratch area (`handle+16`), writes the guest pointer
    to `*charCode`, writes `*charNum` and `*processed` (big-endian, all via
    `vm_read*/vm_write*`), and handles zero/unmapped keys with
    `processed=1, charNum=0`.
  - Adds `cellKey2CharSetArrangement` (NID `0x0DFBADFA`).
  - Header comment documents accepted divergences: keycode 0 ->
    `CELL_OK` + `processed=1` with empty outputs (RPCS3 returns
    `INVALID_PARAMETER` and writes nothing); `Open` uses a host handle table
    + writes/clears the SDK marker at handle+8 and returns
    `ALREADY_INITIALIZED` on reopen without rejecting pre-existing guest
    bytes at handle+8; `SetMode` rejects negative modes as well as >2
    (RPCS3 only checks >2).
- **Lift/NID-table requirement:** `src/gen/ppu_hle_nids.cpp` is generated at
  lift time by `ps3recomp/tools/gen_hle_nids.py --all` from the function
  names in the HLE sources.  The regenerated table (verified) changes only:
  adds `cellKbRead` `0xFF0A21B7`, `cellKbGetConfiguration` `0x1F71ECBE`,
  `cellKey2CharGetChar` `0x56776C0D`, `cellKey2CharSetArrangement`
  `0x0DFBADFA`; removes the two non-PS3 helpers `cellKey2CharKeyCodeToChar` /
  `cellKey2CharGetMode`.  A build that reuses an old lifted tree must either
  re-run `python3 tools/gen_hle_nids.py --all --out src/gen/ppu_hle_nids.cpp`
  against the patched `ps3recomp`, or include the new patch files in the
  dist-win patch-set hash so the lift is refreshed.  No PPU/SPU lifter code
  changes are involved.

### Integration note for `dist-win.sh`

Apply `ps3recomp-lbp-crashdiag.patch` and `ps3recomp-lbp-inputfix.patch` to the
staged `ps3recomp/` after the three existing patches, in that order, and add
both files to `PATCH_HASH` in `docker/scripts/container/dist-win.sh` (or force
a lift) so `LBP_DIST_REUSE` does not reuse a lifted tree whose generated
`ppu_hle_nids.cpp` lacks the new `cellKbRead`/`cellKey2CharGetChar`
registrations.  The only generated artifact that changes with the input fix is
`src/gen/ppu_hle_nids.cpp`; PPU/SPU lifted code is unchanged.

## 5. Fix: `ps3recomp-lbp-crashdiag.patch`

Files: `runtime/ppu/tests/boot_main.cpp`, `runtime/ppu/ppu_loader.cpp`,
`runtime/syscalls/sys_ppu_thread.c/.h`.

- Windows crash reporter (`ps3_crash_report`, installed as VEH last +
  `SetUnhandledExceptionFilter`, plus the stack-overflow VEH and SIGABRT
  handler):
  - prints `[CRASH] reason=... code=0x... host_tid=... guest_tid=...
    guest_name="..."` (name from the PPU thread table; lock-free lookup
    helpers added to `sys_ppu_thread.c` and used by `ppu_report_guest_lrs`),
  - `rip=... module=<name>+0x<off> rva=0x<off>` and
    `faulting guest function func_XXXXXXXX+0x...` when the RIP maps into the
    lifted function table (highest lifted function's extent unknown, refused
    rather than guessed),
  - access violation read/write/execute fault address,
  - `last HLE call = NID (name)` (same breadcrumb as PS3_DEBUG `hle`) plus
    in-flight HLE for the guest tid,
  - guest registers (`cia/ctr/lr/r1/r3/r4`) from `g_active_ctx`,
  - host backtrace with module+offset and guest function resolution,
  - writes a minidump via `dbghelp.dll!MiniDumpWriteDump` loaded dynamically
    (no new import; the `dist-win` import allowlist is unchanged), type
    `MiniDumpNormal`, to `<exe_dir>\crash\crash-<pid>-<tick>.dmp`.  Env
    `PS3RECOMP_MINIDUMP=0|off|false|no` disables; `<dir>` overrides the
    directory; a path ending `.dmp` is used exactly.  Success prints the path
    and byte count; failure prints the errno/last-error.
  - output uses raw `WriteFile(stderr)` so a corrupt CRT/heap cannot suppress
    it, and explicitly calls `fflush(stdout)`, `fflush(stderr)`, `_flushall()`
    and `FlushFileBuffers` before termination.
  - `PS3RECOMP_CRASH_TEST=1` self-test hook (env-gated, never set in normal
    runs) crashes a host worker 2 s after init so the reporter can be tested.
- Hang watchdog (`hang_progress_watchdog`): monitors both
  `cellGcm_flip_request_count()` and a new total-present counter
  (`g_any_present`, incremented in `rsx_present_frame` and the pre-first-flip
  backend present path); `PS3RECOMP_HANG_SECS` (default 12, 0 disables)
  prints one `[HANG]` header and calls the existing `dump_threads` (with a
  `HANG` tag, and `ppu_report_guest_lrs_tag` now appends guest thread names),
  then re-arms if activity resumes.  It is separate from the two fixed
  `WATCHDOG_AT` boot samples.
- Buffering assessment: `boot_main.cpp` already sets
  `setvbuf(stdout, NULL, _IONBF, 0)` (and now also stderr `_IONBF`), so the
  executable itself does not buffer failed tail lines.  The abrupt end of the
  user's log is therefore consistent with (a) an external kill of a hung
  process, or (b) a fail-fast/CRT termination path that bypasses the old
  filter, plus PowerShell's own `ForEach-Object | Out-File` pipeline buffer if
  its host is terminated.  The new crash handler flushes explicitly; the
  watchdog makes a hang visible in the log before it is killed.
- Wine verification of diagnostics: `PS3RECOMP_CRASH_TEST=1` produced
  `[CRASH] reason=fatal-exception code=0xC0000005 ... read fault address
  0x1234`, host RVAs, and
  `crash\crash-32-795806244.dmp` (421,538 bytes, `file` says
  `Mini DuMP crash report, 8 streams ... 0 type`).  The watchdog fired in the
  post-fix run when flips froze at 248 for 60 s, printing `[HANG] no RSX
  flip/present activity for 60 s ...` and the full per-thread stacks
  (`guest-tid 1 lr=0x00379EE0 ... name="main"`, Bink/FMOD/SPURS threads).
  (The `uptime` field in that earlier log was host-uptime from Wine's
  `GetTickCount64`; final patch computes elapsed from watchdog start.)

## 6. Verification after the fix

- Build: `lbp1:win-builder` cross-build with staged patched ps3recomp,
  regenerated `src/gen/ppu_hle_nids.cpp` (1,209 handlers), Release, Ninja,
  -j6.  `RC=0`.
- Crash self-test: as above.
- Full Wine run (`wine-fixed.log`, same setup as section 2, timeout 420 s):
  - `5978 [cellKb] SetCodeType(port=0, codetype=0)`,
    `5979 [cellKb] SetReadMode(port=0, rmode=0)` — the setup missed before.
  - `6004 [cellAudio] PortStart(port=2)`; `6281/6282 PortStop/Start(2)`;
    `6297/6298 PortStop/Close(2)` — matches RPCS3's Bink movie sequence.
  - Zero occurrences of `unresolved NID 0x56776C0D` or `0xFF0A21B7`
    (previously 36 + 1 in the user log; also present in the pre-fix Wine
    run).
  - Flips advance 102 (29 s) -> 209 (109 s) -> 232 (134 s) -> 248 (177 s);
    the run reaches `DataCheck(type=3, dir='BCES00141_USER1')` (8783),
    `ICON0.PNG`/`littlefart1` (8792-8796), D3D12 offscreen RT creation and
    FP pipeline setup — well past the old stall (same 2:13 milestone as
    RPCS3).  It then hits a separate later flip-wait stall (section 6 bullet
    below), not the keyboard loop.
  - Review-fix verification run (`wine-fixed2.log`, new exe after SDK error
    codes/order fixes): see section 6b below.
  - Post-fix the `port 2 HAS DATA` warning no longer appears.
- Remaining observation in that Wine run (out of this task's fix scope):
  after reaching the profile/save milestone, activity stops at flip 248 and
  the main thread waits in `func_00379EB8` at `lr=0x00379EE0` calling
  `cellGcmGetFlipStatus` (`0x72A577CE`); `[FP] PSO FAIL ...` lines appear and
  a host thread is parked inside `wined3d.dll` under Wine.  The concurrent
  D3D12 PSO agent owns `rsx_d3d12_backend.c`; this may be the Wine/vkd3d
  present/PSO path rather than game logic (Wine is best-effort only; real
  Windows validates).  The new hang watchdog now reports this state
  unambiguously instead of ending the log silently.

### 6b. Review-round verification

- Patch-chain check on a fresh `git archive origin/lbp`: applying
  `ps3recomp-lbp-win -> gfxfix -> paths -> vkwin -> vkwin-m3 -> crashdiag ->
  inputfix` succeeds, and applying `win -> gfxfix -> paths -> crashdiag ->
  inputfix` (without vkwin) also succeeds (`git apply --check` + apply both
  clean).
- `gen_hle_nids.py --all` regenerated table has 1,209 handlers including the
  four expected NIDs (`0xFF0A21B7 cellKbRead`, `0x1F71ECBE
  cellKbGetConfiguration`, `0x56776C0D cellKey2CharGetChar`, `0x0DFBADFA
  cellKey2CharSetArrangement`).
- Windows exe rebuilt in the container pipeline (`lbp1:win-builder`, staged
  patched tree, Release/Ninja): `RC=0`.
- Wine loading repro (`wine-fixed2.log`, new exe, same setup as section 2):
  - `[cellAudio] PortStop/Close(2)` at 5899/5900, `[cellKb] SetCodeType(port=0,
    codetype=0)` 5977, `[cellKb] SetReadMode(port=0, rmode=0)` 5978,
    `[cellAudio] PortStart(port=2)` 6006, movie toggles 6263/6264,
    `PortStop/Close(2)` 6279/6280 — the keyboard poll now terminates and the
    main thread reaches RPCS3's same milestone.
  - Zero `unresolved NID 0x56776C0D` or `0xFF0A21B7` (previously 36 + 1).
  - Flips advance and the run reaches `DataCheck(type=3, dir=
    'BCES00141_USER1')` (7337) and `ICON0.PNG`/`littlefart1`
    (7343-7353); `PS3_DEBUG stat` at 289.7 s and 320.4 s shows `flips 277`,
    `last HLE 0x72A577CE (cellGcmGetFlipStatus)`.
  - As in the previous run, a **separate later** stall then occurs: the
    watchdog prints `[HANG] no RSX flip/present activity for 60 s ... flips=277
    presents=681 last HLE=0x72A577CE cellGcmGetFlipStatus` with full named
    guest stacks (`guest-tid 1 ... lr=0x00379EE0 name="main"`, Bink/FMOD/
    SPURS threads), and the log contains `[FP] PSO FAIL (fp=0x08786001,
    0x80070057)` (E_INVALIDARG).  This is the D3D12/Wine PSO/present issue
    tracked outside this patch (see section 6 bullet and section 7); it is
    after the fixed loading milestone, not the keyboard loop.

## 7. Proven vs hypothesis / next experiments

**Proven (from code + logs):**
- The main thread's `lr=0x001D23CC` in both the pre-fix Wine stall and the
  lifted code is the `cellKey2CharGetChar` call in `func_001D20D8`; the
  immediately preceding `cellKbRead` and this call were unresolved NIDs
  (`0xFF0A21B7`, `0x56776C0D`), and the old `cellKey2char` Open ABI/error
  codes were wrong.  The user log contains the same unresolved NIDs and the
  same bogus `[cellKey2char] Open(arrangement=9535480)`.
- RPCS3 calls `cellAudioPortStart(2)` from main at `0:00:57.174958`; our
  pre-fix run never did, while our fixed run does and reaches RPCS3's 2:13
  save/profile milestone.
- `ERROR: Runtime configuration of SPU encoders and decoders...` is the
  game's own `sys_tty_write` (EBOOT string, same in RPCS3), not an HLE error;
  `cellMicSetNotifyEventQueue` is also TODO in RPCS3.
- The SPURS `WAIT_SIGNAL`/`EventFlagSet` loops and `[spurs-pm] poll #1` are
  live FMOD/WWS policy activity while main is stuck, not the cause of the
  loading-screen freeze; SPEEX jobs complete (`rc=0`).
- Crash diagnostics and minidump work under Wine; the hang watchdog fires on
  a real frozen-flip condition and prints named guest stacks.

**Hypotheses / not proven:**
- Whether the user's abrupt log end was an external kill or a fail-fast
  exception (e.g. heap/stack fail-fast) that bypassed the old filter; the new
  minidump/VEH/watchdog output will distinguish this on the next real-Windows
  run.
- The post-fix Wine flip freeze at `cellGcmGetFlipStatus` correlates with
  `[FP] PSO FAIL` and a Wine `wined3d.dll` present thread; likely the D3D12
  PSO/Wine path, not the keyboard/loading logic.  Test on real Windows with
  the D3D12 PSO fix; if it still occurs on real Windows, dump
  `cellGcm_flip_request_count`, `s_flip_status`, and the vblank ticker stack
  (`GCM_FLIPCOUNT=1`, `FLIP_DBG=1`, `PS3_DEBUG threads`).
- `cellMusicInitialize2` (`0xBE50B11E`) and `cellSearchInitialize`
  (`0xC81CCF8A`) are reached after the input fix and still return the
  unimplemented faked `CELL_OK`; they are candidates for the next
  loading-screen issues once D3D12 is healthy.
- Potential next targets if the Wine post-fix stall is also present on real
  Windows: inspect `func_00379EB8`'s `cellGcmGetFlipStatus` wait against
  `cellGcmSys.c` ticker/pump ordering and the `RSX/FPS` present path (keep
  `rsx_d3d12_backend.c` untouched per scope).

## 8. Reproduction / build commands (local, game data never committed)

```sh
# Base tmp source (local scratch checkout):
#   git -C ps3recomp archive origin/lbp | tar -x -C ps3recomp
#   git apply -p1 docker/patches/ps3recomp-lbp-{win,gfxfix,paths}.patch
# Apply new patches against the same base:
#   git apply -p1 ps3recomp-lbp-crashdiag.patch
#   git apply -p1 ps3recomp-lbp-inputfix.patch
# Regenerate the NID table from the patched sources:
python3 ps3recomp/tools/gen_hle_nids.py --all \
    --out <lifted>/src/gen/ppu_hle_nids.cpp
# Wine run (lbp1:wine-runner, no game data in the image):
docker run --rm --user 1000:1000 --security-opt label=disable \
  -v <run>/g:/g -v <repo>/lbp1disc:/disc:ro \
  -e HOME=/tmp -e WINEDEBUG=-all -e PS3_VFS_ROOT='Z:\g\hdd' \
  -e SPU_INTERP_UNLIFTED=1 -e PS3_NET_SOCKETS=1 -e PS3_VERBOSE=0 \
  -e PS3_DEBUG='Z:\g\dbg.txt' -e PAD_SCRIPT='4:0x4000,8:0x4000,...' \
  lbp1:wine-runner timeout -k 5 420 \
    run-win 'Z:\g\LittleBigRecomp.exe' 'Z:\g\PS3_GAME\USRDIR\EBOOT.elf'
# Crash self-test:
#   add -e PS3RECOMP_CRASH_TEST=1; look for [CRASH] and run/g/crash/*.dmp
# Hang watchdog knobs:
#   PS3RECOMP_HANG_SECS=0 disables; default 12
#   PS3RECOMP_MINIDUMP=0 disables dump; =<dir> redirects; =<file>.dmp exact
```

Evidence artifacts are kept locally under local scratch (untracked)
(`wine-stall2.log`, `stall2_*.txt`, `wine-fixed.log`, `crash-test.log`,
`run4/g/crash/*.dmp`); no game data is in the patches or this document.
