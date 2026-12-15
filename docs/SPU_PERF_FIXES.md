# SPU overlay-rejoin + Windows sleep fixes (`ps3recomp-lbp-spufix.patch`)

Source of truth for the analysis: the local (untracked) stutter investigation report
(H1/F1 and H3/F3). Patch is incremental after
`ps3recomp-lbp-win`, `gfxfix`, `paths`, `vkwin`, `vkwin-m3`, `crashdiag`,
`inputfix` (applied with `git apply -p1` in that order).

## What changed

### 1. `spu_lifted_lookup()` honours code ownership (`runtime/spu/spu_channels.c`)

Before, the interpreter's "is this LSA already lifted?" probe only asked the
context's base image:

```c
return (spu_lifted_fn)spu_lookup(lsa, ctx ? ctx->image_id : 0);
```

A SPURS policy context runs with `image_id=100`, while streamed WWS job modules
are lifted under overlay images 200..245 and selected by content signature.
`spu_dispatch_mt.c` and the full resolver in `spu_channels.c` already resolved
overlay-first, but `spu_lifted_lookup()` did not, so once the interpreter
entered streamed job code it never found a lifted rejoin entry and interpreted
the module (body + policy loop) indefinitely.

The lookup now mirrors the full dispatcher's ownership order:

1. an independently streamed `resident_code[]` region (owns its range
   exclusively, matching the full resolver: a miss in the owning image does
   not fall through to base/overlay),
2. `resident_task` (SPURS-taskset task image),
3. `resident_ovl` (overlay before base image: streamed bytes overwrote that LS
   range, so a base-image entry at the same address is stale and must lose),
4. the context's `image_id`.

The final base lookup is skipped only when an equal-id task/overlay lookup
already missed, so the common paths keep a single hash lookup.

Callers fixed by the single change: the per-step interpreter rejoin and
`spu_dispatch` (`runtime/spu/spu_interp.c`), and the microstep→interpreter
hand-off rejoin (`spu_channels.c`). Other lookup sites were checked and already
honour the overlay: `spu_dispatch_mt.c`, the full resolver, `spu_drain.c`, the
lifted-taskset syscall check; `spu_lifted_thread_setup` resolves the thread's
start image from entry ownership (no overlay is resident at thread start), so
no further lookup change was needed.

Tests added (existing SPU test style):

- `runtime/spu/tests/test_spu_lifted_start.c`:
  `test_lifted_lookup_ownership()` checks base-only, overlay-only, overlay-wins
  at a shared LSA, base fallback where overlay has no lift, resident-task
  precedence, resident-code-region exclusivity.
- `runtime/spu/tests/test_spu_interpreter_handoff.c` + `tools/test_spu_interpreter_handoff.py`:
  new `overlay-rejoin` mode. The base image has no lift at LS `0x260`; only the
  resident overlay image has one. The interpreter runs unlifted `0x4000` and
  branches to `0x260` (where LS holds `stop 0`). With the fix it rejoins the
  overlay's lifted function; with the old lookup it executes the stop word and
  the test fails (verified against the unpatched `spu_channels.c`).

### 2. Windows `sys_timer_usleep` backend (`runtime/syscalls/sys_timer.c`, `runtime/ppu/tests/boot_main.cpp`)

Measured problem (report H3): `main` polls with `usleep(10)` ~70–80k times/s;
the old sub-ms path called `SwitchToThread()` from every loop iteration and the
>= 1 ms path called `CreateWaitableTimerW` / `CloseHandle` on every call.

New Windows behaviour (POSIX path untouched — still `nanosleep`):

- All paths compute one absolute QPC deadline (`sleep_deadline_usec()`,
  overflow-safe) and loop until the deadline passes, so a sleep never returns
  early even if the OS wakes it early.
- `< 1000 µs`: spin on QPC (`YieldProcessor`) for at most a 50 µs budget
  (`SLEEP_SPIN_BUDGET_US`), then `SwitchToThread()` + QPC re-check until the
  deadline. A 10 µs poll is covered entirely by the spin budget and avoids a
  kernel transition per iteration; longer sub-ms waits yield for the tail.
- `>= 1000 µs`: one reusable high-resolution waitable timer per host thread
  (`CreateWaitableTimerExW(..., CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, ...)`,
  plain `CreateWaitableTimerW` if the flag is rejected), cleaned up at thread
  exit via an `FlsAlloc` destructor (no handle leak per guest thread). The
  relative due time is rounded up to 100 ns units from the remaining QPC time.
  If no timer can be created, falls back to `Sleep()` with millisecond
  rounding under the process-wide `timeBeginPeriod(1)`. Nothing is created or
  closed on the per-call path.
- `boot_main.cpp` already called `timeBeginPeriod(1)` at startup on Windows;
  it now also registers `atexit(win_timer_cleanup)` so `timeEndPeriod(1)` runs
  at exit. Startup resolution is therefore always ~1 ms for the Sleep fallback.
- Semantics preserved: wait is at least the requested time; no cancellation or
  thread-exit handling is touched; overshoot is bounded by the OS timer wake /
  scheduler latency. The guest's own 10 µs polling still consumes wall time
  *within* the requested interval (that is inherent to the request; freeing
  the core entirely would require oversleeping beyond the request). This patch
  removes the per-iteration kernel transition and per-call timer object churn.

## Verification

- Patch applies cleanly with `git apply -p1` on a fresh
  `git -C ps3recomp archive origin/lbp` snapshot after the 7 base patches; the
  resulting tree matches the fork tree byte-for-byte.
  Patch sha256: `f78ee49c393d7585692815cd2dbb73d3b58c045bff9c8110ccfe3ad3c68cb6ed`.
- Host (gcc) unit tests:
  - `python3 tools/test_spu_interpreter_handoff.py` — all modes pass,
    including `overlay-rejoin`; the same mode fails against the unpatched
    `spu_lifted_lookup`, proving it catches the regression.
  - `runtime/spu/tests/test_spu_lifted_start.c` (same compile command as CI
    workflows) — `103 passed, 0 failed` including `test_lifted_lookup_ownership`.
- Windows Vulkan build via the dist-win pipeline in `lbp1:win-builder-vk`
  (staged from `origin/lbp` d15591b + base patches + this patch; lifted tree
  reused by marker because this patch is runtime-only, and its hash recorded in
  `vk_patch_sha256`):
  - `exe_sha256=d1dfcbfeeb35af6da7f12e362976dc65f79a8b1eb2469204d7649adfba83062d`,
    `exe_bytes=155845632`, `rsx_backend=vulkan`.
- Wine/lavapipe boot in `lbp1:wine-runner` (3 CPUs, 360 s, `--cpus 3`,
  `SPU_INTERP_UNLIFTED=1`, `PS3_NET_SOCKETS=1`,
  `PS3RECOMP_VK_GUEST_PROGRAMS=1`, default `GCM_FIFO_KICK_MS=4`; log lines
  timestamped from process start; build is the uninstrumented real tree, so no
  `[STAT-THREAD]`/`[STAT-SPU]` counters):
  - no crash/hang: ran to the expected 360 s timeout (`wine-exit=124`),
    `crashdir` empty, no access-violation/stack-overflow/abort output; audio
    stayed at 187.5 blocks/s, 0 dropped; `[audio-rate]` silent % matches the
    report's caveat.
  - movie phase starts sooner: `lbpintro.bik` open at **33.6 s** elapsed.
    Report comparison (all report runs used the instrumented tree, same
    container): default-kick pre-fix `movie3` open at `STAT t≈100.6 s`
    (`level1` default-kick pre-fix `≈74.4 s`); report's A/B patched `movie6`
    open at `≈22.1 s`, but `movie6` used the instrumented `GCM_FIFO_KICK_MS=1`
    override (not present in the real tree), so it is not a same-knob
    comparison. `33.6 s` at default kick is consistent with the overlay fix
    being active.
  - overlay rejoin evidence: `[spu-smc] microstep img=100 ... handing to the
    interpreter` appears only 8 times, all during startup (`t≈6.7–6.9 s`), and
    zero times after 10 s (pre-fix report logs showed img100 interpreter
    activity through `t≈146.9 s`). `[spu-ovl] ... image 244` matches continue
    throughout.
  - `POLLTOP` shows the main 10 µs poll (`tid=1 lr=0x0072C47C`) still at
    134k–401k calls per 5 s window with ~requested sleep time
    (`1348–4012 ms` per 5 s). A `/proc` thread sampler shows the same
    three-thread saturation profile as report `movie6` (~0.65–0.85 core for
    main, Bink `spu_async:1`, FMOD `spu_async:4`). **Wine timer behaviour is
    not representative of Windows** (Wine's waitable-timer/high-resolution
    semantics and scheduler differ), so no CPU reduction is claimed from this
    run; the expected gain is removal of per-iteration syscalls and per-call
    timer create/close plus correct high-res timer use on real Windows.

## Considered but intentionally left out of this patch

- **H2/F2 — x86 SPU codegen / interpreter speed** (`-msse4.1` on lifted SPU
  TUs, always_inline scalar helpers + SSE4.1 f64x2 fast paths, `spu_lshufb`,
  per-step interpreter lookup caching): medium-risk, broad change; separate
  patch. The interpreter now does overlay-first lookup only when a context has
  an overlay, and the lookup is skipped when `resident_task`/`resident_ovl`
  equal `image_id`.
- **H2/F6 — Bink/FMOD execution model**: not changed. Ideas if needed later:
  lift runtime-relocated FMOD DSP plugins after relocation by hashing the
  relocated bytes on first execution; reduce SPU taskset wake overhead; check
  `[audio-rate] silent 67–80%` on real WASAPI; consider host-side Bink audio
  only behind an explicit flag (do not replace the SPU decoder path).
- **H4/F4 — GCM ticker/fence wake latency**: measurements showed fps did not
  reliably track kick cadence; touches the shared renderer/fence path and
  needs its own careful patch (publish kick on every ref, bounded bursts,
  keep drain on present thread).
- **H5/F6 — Audio/WASAPI**: mix thread is cheap; silent-block observation needs
  a real Windows `AUDIO_WAV`/`AUDIO_UNDERRUN` run.
- **H6/F5 — PPU store path / `sys_ppu_thread_get_id`**: correctness-sensitive
  guest memory path; separate patch with PPU tests.
- **F7 — Introduction-level lavapipe ticker stall**: renderer/driver issue,
  out of scope here.
- Optional `SYS_USLEEP_SPIN=1` A/B env knob from report F3: not added to keep
  the surface minimal; the spin budget is a single documented constant.
