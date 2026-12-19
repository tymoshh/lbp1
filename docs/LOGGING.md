# Logging and runtime diagnostics

This document describes the runtime log-level gate, stdio buffering and log
routing introduced by `docker/patches/ps3recomp-lbp-logfix.patch`.

Patch order in `docker/patches`:

1. `ps3recomp-lbp-win`
2. `ps3recomp-lbp-gfxfix`
3. `ps3recomp-lbp-paths`
4. `ps3recomp-lbp-vkwin`
5. `ps3recomp-lbp-vkwin-m3`
6. `ps3recomp-lbp-crashdiag`
7. `ps3recomp-lbp-inputfix`
8. `ps3recomp-lbp-spufix`
9. `ps3recomp-lbp-logfix` (this patch)
10. `ps3recomp-lbp-vkstats` (comes **after** logfix; rebased separately)

## Log levels

`runtime/ps3_log.h` reads the environment **once** into a process-wide cached
level defined in `runtime/ps3_log.c` (`g_ps3_log_level`); `main()` calls
`ps3_log_level()` at startup before threads start, and an unknown
`PS3RECOMP_LOG` value warns once on stderr.

`PS3RECOMP_LOG` (exact value, case-insensitive):

| Value | Level |
|---|---|
| `off`, `false`, `no`, `0`, `warn`, `error`, `quiet`, `q` | `quiet` |
| `info`, `i` | `info` |
| `trace`, `1`, `on`, `verbose`, `debug`, `t`, `2` | `trace` |
| anything else | `info` + one-time stderr warning |

Precedence and legacy compatibility:

| Env state | Level |
|---|---|
| `PS3RECOMP_LOG` set (any non-empty value) | table above (overrides `PS3_VERBOSE`) |
| `PS3RECOMP_LOG` unset, `PS3_VERBOSE` unset | `quiet` |
| `PS3RECOMP_LOG` unset, `PS3_VERBOSE` empty or `0` | `quiet` |
| `PS3RECOMP_LOG` unset, `PS3_VERBOSE` nonzero | `trace` |

The old default (`verbose` whenever stderr was redirected / not a tty) is
removed: a redirected stderr is the normal launcher/pipe case and made every
redirected run flood the log and the CRT stdio lock at hundreds of lines per
second. `tools/regress.py` sets `PS3_VERBOSE=0` and `docs/ONLINE.md` uses
`PS3_VERBOSE=0` for play, so both immediately get the quiet mapping without
changes.

`ps3_log_verbose()` is true only at `trace`; `ps3_log_info_on()` is true at
`info` and `trace`. Hot sites check the cached integer **before** evaluating or
formatting any arguments (one predictable branch, ~0.4 ns when off).

### What each level contains

- **quiet** (shipped launcher default on Windows): fatal/error diagnostics and
  one-time feature reports only.
  - `[CRASH]`, `[ABORT]`, `[STACKOVERFLOW]`, `[GUARDVIOLATION]`, `[HANG]`
  - fatal/startup errors and failed opens
  - one-time init lines that were already low-volume
  - `[hle] UNRESOLVED NID ... -> faking CELL_OK / CELL_ERROR_ERROR`
    (`ps3_hle_unresolved()`, always on): one line per **distinct** NID
    (first-seen table `seen[512]` with hit counts, lock/atomic around the
    insert), plus a sparse `(+N more suppressed past first-seen cap)` line if
    the table fills; `PS3_HLE_UNRESOLVED=fail` makes them return an error.
  - shader/pipeline failures and one-time `unsupported` / `not supported` /
    `unhandled` feature reports
- **info**: adds low-volume one-time diagnostics such as `[fs] open` /
  `[fs] read` non-FAIL lines (and its `FS_READ_PATH` continuation) and
  `[HLE] _sys_spu_image_import` lines. It still suppresses the hot
  per-wait/per-poll/per-job trace sites.
- **trace**: the full explicit diagnostic stream (what the old explicit
  `PS3_VERBOSE=1` run produced; it is **not** the shipped default). It is
  distinct from the old unset-variable "redirected stderr implies verbose"
  behavior, which is gone. Includes the hot sites gated by
  `ps3_log_verbose()`:
  - `[cellSpurs] EventFlagSet` / `EventFlagSet#` / `EventFlagWait` lines
  - `[WAIT]` (`event_queue_receive`, `semaphore_wait`, `timer_usleep`,
    `event_flag_wait`, `ppu_thread_join`, `lwcond_wait`)
  - `[WAKE]`, `[evt]` high-rate lines, `[LWM-*]`, `[mfc-list]`,
    `[spurs-pm] poll` / `DMA` / `RUN` / `END`, `[spu_workload]` dispatch /
    signal / `WAIT_SIGNAL`, `[spu-raw] image_import`, `[hle-trace]`,
    `[cellGcmSys] SetUserHandler`, `[cellPad] PAD_FILE` / `PAD_SCRIPT` presses
  - the two `[WATCHDOG]` 8 s / 15 s thread-stack sample dumps (unless
    `WATCHDOG_AT=a,b` explicitly asks for them). The `[HANG]` dump after
    `PS3RECOMP_HANG_SECS` inactivity still runs in quiet mode.

## Streams and routing

- `stdout`: informational `printf` lines (boot/title init, cellGcmSys init,
  shader/engine status). In the shipped launcher quiet path stdout is sent to
  `NUL`.
- `stderr`: `[CRASH]`/`[HANG]`/fatal diagnostics, unresolved NIDs, Vulkan/
  pipeline failures, and one-time `unsupported`/`not supported`/
  `unhandled` feature reports. In the shipped launcher quiet path stderr is
  saved to `logs\errors-<stamp>.log`, so these reports land there.
- One-time unsupported/unhandled reports in `libs/video` were routed to
  stderr (`ps3_log_errf`) where any were still on stdout:
  - `[NV3089] unsupported colour format ...` and `[GCM2D-UNH] ...` in
    `cellGcmSys.c`
  - Vulkan `VK_LOG(...)` messages in `rsx_vulkan_backend.c`
  - `[RSX fp] unsupported ...` messages in `rsx_fp_decompiler.c`
  (Rendering logic was not changed.)

## Buffering, flushing and crash safety

`ps3_log_configure_stdio(buf, len)` is called at the **very top of `main()`**
in `runtime/ppu/tests/boot_main.cpp`, before any `printf` (including the usage
text) and before runtime threads start. The buffer has a **single definition**
(`s_log_stdout_buf[PS3_LOG_STDOUT_BUF_SIZE]`, 256 KiB) in `boot_main.cpp` and
is passed into the helper — there is no per-TU buffer in the header.

- `stdout` is fully buffered with the caller's **256 KiB** buffer when it is
  redirected to a file or pipe (`_IOFBF`). The Windows UCRT issues one
  `WriteFile` per output character for formatted `fprintf` on an unbuffered
  stream; full buffering reduces that to one write per 256 KiB fill. On a
  console (`isatty(stdout)`) stdout stays unbuffered so interactive output
  appears immediately.
- `stderr` stays **unbuffered** (`_IONBF`) so diagnostics are never sitting in
  a userspace buffer when the process dies.
- `ppu_run()` no longer resets stdout to `_IONBF`; buffering is configured once
  at the top of `main()`.
- `ps3_log_level()` is warmed once at the same point, so the environment is
  read once before threads start.

Buffered `stdout` is drained:

- periodically every ~500 ms from the hang-progress watchdog loop (the vblank
  ticker intentionally never calls `fflush(stdout)`, so it cannot block on
  stdio),
- explicitly before/after the `[HANG]` dump and in `dump_threads`,
- explicitly at normal exit (`fflush(stdout)` after `ppu_run` returns and in
  `sys_process_exit`, stdout only; `stderr` is unbuffered) and at stuck-call
  exit,
- in `ps3_crash_report()` (unhandled-exception, last-chance VEH,
  stack-overflow VEH, abort): the `[CRASH]` header line is emitted first via
  the raw `WriteFile` helper, **then** buffered stdout is flushed best-effort
  on a short-lived helper thread with a 200 ms join timeout, and the report
  continues. The same bounded helper replaces the final direct
  `fflush`/`_flushall`/`FlushFileBuffers`: a crashed thread holding a CRT stdio
  lock can no longer hang the crash report, and a corrupt CRT/heap still
  cannot suppress the raw `[CRASH]` text.

Large formatted writes to unbuffered stderr use `ps3_log_errf()`, which
`vsnprintf`s into a stack buffer, clamps the length (`n<0` -> return;
`len=min(n,sizeof-1)`; empty -> return) and issues one `fwrite` (and
`dbg_printf` in `boot_main.cpp` does the same), avoiding the UCRT
per-character syscall path in hot error/diagnostic paths.

## Launcher integration (`LittleBigRecomp.bat`)

The launcher keeps `LBP_LOG=0` as the quiet default (`> NUL 2> logs\errors-*.log`)
and `LBP_LOG=1` as the full console+file PowerShell tee. Add this block to
`LittleBigRecomp.bat` in section 5 (runtime environment), before section 7:

```bat
rem --- 5b. Logging level (runtime site-level gates) ----------------------
rem Quiet default: site-level gates drop hot per-wait/per-poll lines. Set
rem PS3_VERBOSE too so older/external exes without PS3RECOMP_LOG also go quiet.
if "%LBP_LOG%"=="1" (
  if not defined PS3RECOMP_LOG set "PS3RECOMP_LOG=trace"
  if not defined PS3_VERBOSE   set "PS3_VERBOSE=1"
) else (
  if not defined PS3RECOMP_LOG set "PS3RECOMP_LOG=quiet"
  if not defined PS3_VERBOSE   set "PS3_VERBOSE=0"
)
```

The user can override either variable before launching; the `if not defined`
checks preserve that. A direct `LittleBigRecomp.exe` run with no env defaults
to `quiet` in this runtime; developers who want a direct redirected log use
`PS3RECOMP_LOG=info` or `PS3RECOMP_LOG=trace` (or legacy `PS3_VERBOSE=0` /
`PS3_VERBOSE=1`).

## Notes for diagnostics

- `WATCHDOG_AT=a,b` still forces the two thread-stack sample dumps at the given
  seconds even in quiet mode.
- `PS3RECOMP_HANG_SECS` (default 12, 0 disables) controls the `[HANG]` dump;
  the `[HANG]` header and dump always print (stderr) regardless of log level.
- `PS3RECOMP_CRASH_TEST=1` self-test hook still fires the `[CRASH]` path. The
  raw `[CRASH]` header is written first, then buffered stdout is flushed with
  the bounded helper, then the rest of the crash report follows; in trace mode
  the pre-crash buffered stdout lines appear in the merged log (after the
  header, before the remaining `[CRASH]` lines).
- Existing diagnostic env knobs (`SPURS_PM_TRACE`, `SPURS_KTRACE`, `FS_*`,
  `LWM`/`PS3_LWMUTEX_TRACE`, `PAD_FILE`, etc.) remain; trace-gated messages are
  additionally suppressed below `trace`, so enable `LBP_LOG=1` (or set
  `PS3RECOMP_LOG=trace`) when collecting them.

## Performance expectation

Measured on the captured reference runs (window ~301 lines/s, Wine ~460
lines/s, dominated by `[cellSpurs] EventFlagSet`, `[WAIT]`, `[spurs-pm] poll`
and `[WAIT_SIGNAL]`):

- `trace` keeps the previous diagnostic volume but removes per-character
  `WriteFile` overhead from the edited hot sites via `ps3_log_errf`.
- `info` suppresses the hot trace sites.
- `quiet` keeps the two `[WATCHDOG]` 900-line dumps off by default and gates
  every hot per-event site, leaving only startup/error-feature lines (expected
  well under 1% of the previous line rate).

Measured in the `lbp1:wine-runner` (Wine + llvmpipe, `--cpus 3`) 300 s boot
check with this patch:

| Mode | Log bytes | Lines | Lines/s | vs. ~460 lines/s reference |
|---|---:|---:|---:|---:|
| `quiet` (stdout -> NUL, stderr -> log) | 40,015 | 525 | 1.75 | ~0.38% |
| `trace` (stdout+stderr merged) | 7,025,801 | 98,159 | 327.2 | — |

`PS3RECOMP_CRASH_TEST=1`: quiet/default mode prints `[CRASH]` to stderr; trace
mode flushes buffered stdout first so boot stdout lines appear ahead of the
`[CRASH]` block in the merged log.
