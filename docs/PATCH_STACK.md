# ps3recomp patch stack (Vulkan Windows build)

This is the exact order in which `docker/scripts/container/dist-win.sh` applies
the patches to a `git archive` snapshot of `ps3recomp` (`origin/lbp`, pinned
`d15591b4bdbad8e4adf573e61904a47566d43039`). Patches are never applied to the
submodule checkout. Every patch is `git apply --whitespace=nowarn -p1` in the
snapshot root.

The stack has 15 patches, not 13. `ps3recomp-lbp-micstub.patch` is already
applied unconditionally by `dist-win.sh` (commit `967833f`), after `vkstats`,
so it is part of the base for the runtime patches below.

## Apply order

| # | Patch | Applies to | Purpose |
|---|---|---|---|
| 1 | `ps3recomp-lbp-win.patch` | both | Windows/clang-cl build fixes in `CMakeLists.txt` and `ppu_fs.cpp`, D3D12 backend compile fix, `extract_jobmods.py` path handling. |
| 2 | `ps3recomp-lbp-gfxfix.patch` | both | Graphics fixes in the shared fragment decompiler, D3D12 and null backends, and their tests. |
| 3 | `ps3recomp-lbp-paths.patch` | both | Host path handling for cellFs/EDAT/HTTP/image decoders (`host_path.h`), with the matching docs. |
| 4 | `ps3recomp-lbp-vkwin.patch` | Vulkan only | Vulkan Windows backend (`rsx_vulkan_backend.[ch]`) and its CMake wiring. |
| 5 | `ps3recomp-lbp-vkwin-m3.patch` | Vulkan only | Vulkan backend follow-up: live draw wiring, `vk_win_smoke`, boot_main hooks. |
| 6 | `ps3recomp-lbp-crashdiag.patch` | both | Crash diagnostics in the PPU loader and thread syscalls. |
| 7 | `ps3recomp-lbp-inputfix.patch` | both | Keyboard/`cellKb`/`cellKey2char` ABI corrections. |
| 8 | `ps3recomp-lbp-spufix.patch` | both | SPU channel and timer fixes, SPU interpreter handoff tests. |
| 9 | `ps3recomp-lbp-logfix.patch` | both | Runtime log levels (buffered stdout) across the PPU/HLE/RSX layers. |
| 10 | `ps3recomp-lbp-vkstats.patch` | both | Opt-in Vulkan/engine perf counters (`PS3RECOMP_VK_STATS`), stderr only; the Windows launcher (`LittleBigRecomp.bat`) now enables it by default. |
| 11 | `ps3recomp-lbp-micstub.patch` | both | cellMic / cellMusicUtility / cellSearchUtility offline stubs (lift-hashed: changes the HLE table). |
| 12 | `ps3recomp-lbp-storefast.patch` | both | PPU vm_writeN store fast path + watch/PT env gating (lift-hashed: changes `tools/ppu_lifter.py`); applied right after micstub, all backends. |
| 13 | `ps3recomp-lbp-wposfix.patch` | Vulkan only | PS3 WPOS window-coordinate conversion and derivative scaling for AA targets (`RSX_FP_DECOMPILE_FLAG_WPOS`, `fp_wpos` slot). Fixes deferred-lighting UVs on 2x1 AA targets. |
| 14 | `ps3recomp-lbp-vksnap.patch` | Vulkan only | GPU depth/colour snapshots (`depth_argb`, `depth_r32f`, `color_copy`) with embedded SPIR-V, plus `PS3RECOMP_VK_SNAPSHOT_VERIFY`. Bypasses the shader cache. |
| 15 | `ps3recomp-lbp-shadercache.patch` | Vulkan only | Shader variant key/descriptor (schema 2, `decomp_flags`), SPIR-V memo + disk cache + persisted `VkPipelineCache`, offline `shaders.pack`, automatic source digest in the ABI hash (`PS3RECOMP_VK_SHADER_CACHE_VERIFY`); the Windows launcher now enables the disk cache by default (`PS3RECOMP_VK_SHADER_CACHE=1`). |
| 16 | `ps3recomp-lbp-vkbatch.patch` | Vulkan only | Vulkan submit batching: draws/clears/uploads/snapshot copies recorded into one open command buffer, submitted only at required flush points; per-batch vertex/index/UBO rings and pooled descriptor sets; kill switch `PS3RECOMP_VK_BATCH=0` (runtime-only, not lift-hashed). |
| 17 | `ps3recomp-lbp-asynclog.patch` | both | Buffered stderr (1 MiB, flushed every 250 ms, at exit and before a crash report), `PS3RECOMP_LOG_ASYNC=0` restores the old behaviour (runtime-only). |
| 18 | `ps3recomp-lbp-statsv2.patch` | both | STATS v2 (`pres=`/`rbms=`/`fp50/90/99=`), 1 Hz `[GUEST]` line, per-thread syscall/poll counters, present readback gate (`PS3RECOMP_VK_PRESENT_READBACK`), sampler fix (runtime-only). |
| 19 | `ps3recomp-lbp-usleepbackoff.patch` | both | Adaptive backoff for tight sub-100 us `sys_timer_usleep` polls (`PS3_USLEEP_BACKOFF_US`, runtime default OFF, launcher sets 20); spin-tail QPC liveness fix (runtime-only, depends on statsv2 context). |
| 20 | `ps3recomp-lbp-usleepyield.patch` | both | `sys_timer_usleep(0)` becomes a real host scheduler yield (`PS3_USLEEP0_YIELD`) with a bounded streak nap, plus a per-second usleep request histogram `[USLEEP]` (`PS3_USLEEP_HIST`) (runtime-only, not lift-hashed). |
| 21 | `ps3recomp-lbp-bisect.patch` | vulkan | Pipeline-bisect cuts (`PS3RECOMP_BISECT=skipdraw,skiptex,skipengine`) + STATS `eng=`/`vrec=`/`drain=` fields behind `PS3RECOMP_VK_STATS` (runtime-only, Vulkan-only). |
| 22 | `ps3recomp-lbp-bisecttestfix.patch` | vulkan | CI fix for 21: `tools/test_rsx_immediate_vertices.py` compiles `rsx_draw_engine.c` on its own, so it must also compile `libs/video/rsx_bisect.c` (was: undefined reference `rsx_bisect_on`, 67 pass / 1 fail). Tooling only, no runtime effect. |
| 23 | `ps3recomp-lbp-fmodlift.patch` | both | Opt-in FMOD DSP plugin lift path (`PS3_FMOD_LIFT=1`): resolve a plugin's lifted functions through its recorded runtime LS base, gate them on byte equality of the bytes the game actually put in local store **and** on a base confirmed by a full-region load, refuse image ids below 64 (the runtime's own namespace, including the taskset policy image), and print `[FMODLIFT] lifted=N interp=N` per second with the last PC served. Bisect knobs `PS3_FMOD_LIFT_ONLY` / `_MAX` / `_CONFIRM` / `_HEARTBEAT`. Off by default (no behaviour change); runtime-only, not lift-hashed. See the section at the end. |
| 24 | `ps3recomp-lbp-fmodtestfix.patch` | both | CI link fix for 23: the SPU fixtures in `tools/` compile `runtime/spu/spu_channels.c` with a hand-written source list, so they must also compile `runtime/spu/spu_fmod_lift.c` (was: undefined reference `spu_fmod_resolve`, 63 pass / 5 fail). Tooling only, no runtime effect; not in `PATCH_HASH`, recorded in `VK_PATCH_HASH` like patch 22. |
| 25 | `ps3recomp-lbp-diagcounters.patch` | both | Diagnostic counters: `[PACE]` (vblank/flip/SetWaitFlip/pump/syscall-130 recv+timeout), `[THREADS]` (per-host-thread CPU via the existing `GetThreadTimes` seam incl. main tid=1, tid-tagged trow blocked/poll, in-flight syscall/HLE, guest PC breadcrumb), `[SPUJOBS]` (per-image runs/avg/max/busy/stage/interp + SPURS walkers/guards/evf/PM counters), `PS3_WAIT_OBJ` nested producer probe + `if (!lr)` breadcrumb guard. Pure diagnostic, runtime-only, all backends; knobs default OFF in the runtime, the Windows launcher sets all three on. Not in `PATCH_HASH` or `VK_PATCH_HASH` (like 17-20/23). See the section at the end. |
| 26 | `ps3recomp-lbp-paceknobs.patch` | both | Frame-pacing experiment knobs, all legacy/off by default, runtime-only: `PS3_SETWAITFLIP=legacy\|pump\|block` (SetWaitFlip 64xSleep(1) / same wait pumping `ppu_gcm_pump` and exiting when DONE / blocking flip-done event wait with 100 ms safety timeout, no polling), `PS3_VBLANK_HZ=<30..240>` (QPC-scheduled ticker beat instead of the GetTickCount64 15.6 ms lattice), `PS3_FLIP_IMMEDIATE=1` (flip status DONE at request time), `PS3_USLEEP0_NAP_US=<10..5000>` (override the 50 us usleep(0) streak nap). Active settings printed once at startup in a `[PACE] knobs` line. Not in `PATCH_HASH` or `VK_PATCH_HASH`. See the section at the end. |
| 27 | `ps3recomp-lbp-audiointerp.patch` | both | Unlifted-local-store log honesty and `SPU_INTERP_UNLIFTED` semantics (`unset` = interpret runtime-loaded code, `=0` = old loud stop; the decision is made before the log line, dedupe 16→64, dump cap 8) plus the always-on `[mfc0]` tally of rejected zero-size MFC GET/PUT transfers (still rejected, never legalised). Runtime-only, not lift-hashed. Applied after `diagcounters` (25) and `paceknobs` (26): 25 and 27 edit the unlifted-LS block in `runtime/spu/spu_channels.c`, and the hunks here are generated on top of 25 (`spu_job_prof_interp_entry` is kept in the new `if (interp)` block); 26 touches disjoint files (`cellGcmSys.c`, `boot_main.cpp`, `sys_timer.c`). See the section at the end. |
| 28 | `ps3recomp-lbp-hostprof.patch` | both | Second-wave host profiling, runtime-only, all backends: `[GPROF2]` per-second top-8 sampled guest/SPU function addresses per interesting thread (main tid=1, JobManagerWorker*, spurs-pm*, spu-task, FMOD*, audio-mix) plus the thread's call-site lr, sampled at `PS3_GPROF_HZ` (default 500) by the existing 1 Hz reporter thread with a blocking waitable-timer wait; `[SPUJOBS]` `jobbin` per-job-binary table (key kind+img+`bin=0xADDR+SIZE` / PM job image id: runs/s, avg_ms, win_max_ms, busy_ms/s split into stage/compute/wait, top 8 per second; drop counter line); `[AUDIO]` per-second cellAudio health line (mix blocks, samples produced/consumed, device ring fill min/max, underruns/s, overrun samples/s) plus top-5 SPU interpreter entry buckets (img+pc, entries/s, steps/s); `[FRAMEBRK]` per-frame mean ms split (main sys:141 wait, other syscall waits, sampled HLE wall-time share clamped to main CPU ms, main CPU time from GetThreadTimes, remainder clamped at 0; wait fields only from main's own row); `[HOSTINFO]` one startup line (CPUs, priority class, timer resolution, power throttling, OS version). Master knob `PS3_HOSTPROF` default OFF in the runtime, ON in the launcher; while on it implies the thread registry and trow blocked-time accounting (without enabling the `[THREADS]`/`[GUEST]` printers). Not in `PATCH_HASH` or `VK_PATCH_HASH`. See the section at the end. |
| 29 | `ps3recomp-lbp-spuinterpfast.patch` | both | Fast SPU interpreter behind `PS3_SPU_INTERP_FAST` (runtime default OFF; the Windows launcher sets it ON). Thread-local predecoded decode cache keyed by `(ctx, LS address, live instruction word)` (self-modifying code/DMA visible every step, no invalidation hooks), rejoin probe kept exactly per-step like legacy (no cached rejoin answer), inlined execute switch with threaded computed-goto dispatch, fast LS quadword accessors; legacy loop unchanged and byte-identical when off (diagnostics/LS probes/policy WWS probes force legacy). The per-fiber/thread cache (8192 x 32 B = 256 KiB) is allocated lazily on first fast entry and owned ONLY by the platform slot: Windows FLS (`FlsGetValue`/`FlsSetValue`, per fiber -> freed by the `FlsAlloc` destructor on `DeleteFiber` or thread exit; no `__declspec(thread)` pointer), POSIX pthread key (per OS thread; ucontext guest fibers share it and it is freed at thread exit). Bit-exact differential host test `tools/test_spu_interp_fast.py` (reviewer corpus: 620,600 single cases incl. correctly encoded RI8 + 5,000 programs + B1/B2/B3 + slot-lifecycle + static source guard); `tools/test_spu_interpreter_handoff.py` extended to run each mode with the knob off and on. Only `runtime/spu/spu_interp.c` changes (plus tests); no fixture source lists change. Runtime-only, not lift-hashed, NOT in `PATCH_HASH` or `VK_PATCH_HASH`. See the section at the end. |
| 30 | `ps3recomp-lbp-pmwait.patch` | both | SPURS policy-module wait/compute split, runtime-only, all backends: `PS3_PMWAIT_PROF=1` (runtime default OFF, launcher ON) brackets each `spu_run_policy_module` dispatch and `spu_run_with_halt` PM run with a QPC/CLOCK_MONOTONIC wall clock and a thread CPU clock (`QueryThreadCycleTime` calibrated once vs QPC on Windows, `CLOCK_THREAD_CPUTIME_ID` on POSIX, `cpu_ok=0` when unavailable) and prints one `[PMWAIT]` block per second: main line (`win`/`qpc`/`tick_ms`, `pm_runs`, `wall/cpu` totals+avg+max+`cpu_pct`, `disp_*`), one `site=<name>` line per active timed site (`lockline`, `atomic`, `linehook`, `dma`, `chanwait`, `polslot`, `polrel`, `smc`), and one `cnt` line of channel/atomic/DMA/block/yield/irq/smc rates. Three always-safe A/B knobs, each default LEGACY and independent of `PS3_PMWAIT_PROF`, each printing one `[PMWAIT] knob` line when set: `PS3_PM_NOWAKE_GUARD=1` (skip `spu_ch_wake` while channel blocking is off), `PS3_PM_SLOTCACHE=1` (per-worker `PmSlot` cache dropping the directory SRW pairs while the directory generation is unchanged), `PS3_LOCKLINE_BACKOFF=<n>` (spin/pause budget before `SwitchToThread`/`sched_yield`, default 4096, clamped 1..1048576, bounded exponential pause). Not in `PATCH_HASH` or `VK_PATCH_HASH`. See the section at the end. |
| 31 | `ps3recomp-lbp-spusimd.patch` | both | x86 SSSE3/SSE4.1 implementations (one `pshufb`) of the SPU quadword byte rotate/shift helpers `rotqbyi`/`rotqby`/`rotqbybi`/`shlqbyi`/`shlqby`/`shlqbybi` in `runtime/spu/spu_helpers.h`, guarded by `__SSE4_1__` with the existing scalar helpers as the fallback (aarch64 NEON path untouched) and compile-time kill switch `SPU_NO_X86_SIMD`, plus host test `tools/test_spu_simd.py` (>= 2M random cases per helper, edge counts, shufb selector classes, pshufb asm check, existing C helper fixtures). Paired with `littlebigrecomp-win-spusimd.patch` (below), which adds a probed `-msse4.1` to the 76 `SPU_SOURCES` objects (75 under `src/spu_gen` + `runtime/spu/spu_dispatch_mt.c`) so the SSE4.1 helper paths (incl. the existing `spu_shufb` `pshufb`/`blendv` path) are actually live in lifted code. Pure arithmetic, runtime default ON, no new HW requirement (runtime TUs already build with `-msse4.1`). Not in `PATCH_HASH` or `VK_PATCH_HASH` (compile flags/header helper only, no lifted-output change, no relift). LS-probe gating is NOT part of this patch. See the section at the end. |
| 32 | `ps3recomp-lbp-spumon.patch` | both | SPU/task monitoring gaps that hid the Bink intro decoder (`img=1` persistent `spu-task` host thread), runtime-only, all backends: `[THREADS]` collects all live threads up to 128 (`PS3_THREAD_PROF_MAX`), sorts by CPU% descending and prints at most `PS3_THREADS_MAX` rows (default 48, clamped 1..128, launcher 48), always includes main (guest tid=1) and the top CPU threads, prints `shown=`/`hidden=`, and sums `cpu_total` over ALL threads; `spu-task` threads are named `spu-task img=<id>`; `[SPUJOBS]` per-image and `jobbin` rows gain active-run accounting (the 1 Hz reporter ticks still-running jobs: wall time and thread CPU time consumed in the window are credited, `active=1`, and the end-of-run remainder keeps totals exact) plus `active=`/`cpu_ms/s=`; `hostprof_spu_set_pc` (one relaxed store when on, gated by one inline cached-flag branch when off) is published at SPU trampoline hops / drain calls, indirect branches and every 64th channel op / channel wait so `[GPROF2]` names SPU-side LS PCs; new per-second `[SPUTASK]` lines for live persistent `spu-task` threads (img, thread cpu%, DMA get/put MB/s and count/s from the CBEA MFC GET/PUT/PUTR opcode families via `cmd & 0xE0`, channel waits/s, lockline ops/s). Fix round 2: `spu_mfc_dma_class` uses `cmd & 0xE0` (keeps putr 0x30..0x36 and s-modifier variants, rejects barrier/atomic/control families; exhaustive 0..255 test) and `hostprof_spu_pop` clears fields before the release store (claim/teardown ordering protocol). Fix round 1: thread CPU clock via the portable `ps3_thread_prof` seam (Linux clockid; Windows tid opened only at the tick; `ok=0` fallback elsewhere incl. macOS) with 32-bit htid uniformity; `g_hostprof_on`/`hostprof_is_on()` inline off check; TLS-batched non-locked per-thread event counters + 64-byte padded slots; CPU sampled only at the 1 Hz tick for active runs. All runtime knobs default OFF/legacy (`PS3_HOSTPROF`/`PS3_THREAD_PROF`/`PS3_SPUJOB_PROF` gating; `PS3_THREADS_MAX` default 48); launcher turns the existing masters on and sets `PS3_THREADS_MAX=48`. Not in `PATCH_HASH` or `VK_PATCH_HASH`. See the section at the end. |
| 33 | `ps3recomp-lbp-lsnoprobe.patch` | both | Compile the per-LS-access diagnostic probes/watchpoints out of the lifted SPU TUs behind `SPU_LS_NO_PROBES` (gating in `runtime/spu/spu_context.h`): `spu_ls_read128`/`spu_ls_write128` lose the `SPU_LS_WATCH` gate, the `SPU_LS_LOWREAD`/WWS-policy probe call, the WWS code-buffer write probe and the `SPU_SMC_WATCH` gate, and the probe globals/cold functions are not emitted; runtime TUs (interpreter, channels, DMA) keep the full diagnostics and env knobs. The runtime also prints one `[SPU] <KNOB> requested but probes are compiled out (build with LBP_SPU_PROBES=1)` startup line when a compiled-out knob is set (`SPU_LIFTED_NO_PROBES`, defined by `littlebigrecomp-win-lsnoprobe.patch` when `LBP_SPU_PROBES` is OFF, the default). Slot 33; applied after slot 32 `spumon` (which follows slot 31 `spusimd`). Not in `PATCH_HASH` or `VK_PATCH_HASH` (header gating + compile definitions only, no lifter/lifted-output change, no relift). See the section at the end. |
| 35 | `ps3recomp-lbp-spufast.patch` | both | Monitoring-cost fast paths, runtime/header-only (no lifter or lifted-output change, no relift): `PS3_PMWAIT_SITES` opt-in per-op PMWAIT site clocks (default 0 even with `PS3_PMWAIT_PROF=1`; per-op counters and per-run wall/CPU split kept; all eight site clocks gated), per-context `mfc_engine*` cache (`ctx->mfc_cache`, cleared in `spu_mfc_release`, `spu_context_init` memsets; single execution owner documented), inline `SPU_DRAIN`/`spu_drain_call` hook-gate fast paths (one-time `spu_drain_flags_init()` from `spu_run_with_halt`, stack-reset latch set by `spu_register_stack_reset_entry`, exact `ctx->steps` first-hop rule / LS-0 job-end / `SPU_TAILRET` / lockstep / hostprof / diagnostic-env fallback to the full hooks), and `/clang:-fno-ms-tls-guards` for the SPU runtime C TUs on Windows/clang-cl. Paired with `littlebigrecomp-win-spufast.patch` (same flag on the 76 `SPU_SOURCES` objects). The launcher sets `PS3_PMWAIT_SITES=0` explicitly and documents it (PS3_HOSTPROF=1 / PS3_PMWAIT_PROF=1 stay on). Not in `PATCH_HASH` or `VK_PATCH_HASH`. See the section at the end. |
| 36 | `ps3recomp-lbp-spufp.patch` | both | x86 SSE4.1/SSE2 vector fast paths (four lanes at once) for the SPU single-precision FP helpers in `runtime/spu/spu_helpers.h`: `fa`/`fs`/`fm`/`fma`/`fms`/`fnms` (double-precision fast path mirrored from the NEON code with per-lane scalar fix-up; no FMA contraction), `fceq`/`fcgt`/`fcmeq`/`fcmgt`, `cflts`/`cfltu`/`csflt`/`cuflt` (all 256 scales, double exact power-of-two scaling + SPU pack rules), `fi` (two 64-bit integer halves), `frest` (pshufb byte-plane 32-entry LUT) and `frsqest` (vector exponent + 64-entry LUT gather); guarded by `__SSE4_1__` with the scalar helpers as fallback (NEON path untouched; double-precision helpers and `fesd`/`frds` stay scalar) and compile-time kill switch `SPU_NO_X86_FP_SIMD`, plus host test `tools/test_spu_fp_simd.py` + `runtime/spu/tests/test_spu_fp_simd.c`. Runtime-only, all backends, header-inline only: no lifted-output or compile-flag change (lifted SPU TUs already build with `-msse4.1` from slot 31 `spusimd`), so NOT in `PATCH_HASH` or `VK_PATCH_HASH` and no relift. Slot 36, applied after slot 35. Slot 40 `spufp2` applies after 36; patch 34 `fmodlift2` applies after 40; slots 38 `negrejoin` and 41 `spursarg9` apply after 34 (authoritative order 33 -> 35 -> 36 -> 40 -> 34 -> 38 -> 41; patches 36/40 touch only `runtime/spu/spu_helpers.h` + their own tests, disjoint from 34). See the section at the end. |
| 40 | `ps3recomp-lbp-spufp2.patch` | both | Follow-up micro-optimisation of slot 36 in `runtime/spu/spu_helpers.h` (header-inline only, all backends): out-of-line FP wrappers take/return a 16-byte `vector_size(16)` type (SysV x86-64 in XMM, Windows/clang `__vectorcall`; public `spu_fa/fs/fm/fma/fms/fnms` stay ~4-instruction inline wrappers, non-clang Windows keeps the old aggregate wrappers and non-x86 hosts stay on NEON/scalar), slimmer FP fast-path admission (reject only denormal operands; exp-255 fails the result-range check) and double-compare normal-range test in `spu__x86_trunc0`, host-byte-order `spu_shufb` (no byte swaps, `pshufb` table specials) and SSE `spu_selb`; adds the 13-op differential host test `tools/test_spu_fp_diff.py` + `runtime/spu/tests/test_spu_fp_diff.c` (public helpers vs scalar `*_ref`, small 50k-vector default for CI, `SPU_FP_DIFF_ITERS`/argv for heavy runs). Bit-exact (3M vectors/op clean). Header-only: no lifter/lifted-output/compile-flag change, NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift. Slot 40, applied after slot 36 and before slot 34. See the section at the end. |

| 34 (applied after 40) | `ps3recomp-lbp-fmodlift2.patch` | both | Corrected opt-in FMOD DSP plugin lift (`PS3_FMOD_LIFT=1`, runtime default OFF; the Windows launcher ships it OFF with commented `rem set PS3_FMOD_LIFT=1` / `PS3_FMOD_LIFT_VERIFY=64` pending a real Windows audio demonstration): plugins are lifted once at natural ELF addresses with `spu_lifter.py --plugin-base-rel` (`ctx->ls_base`-relative constants; private function table) so any runtime LS base works; an MFC GET matching the content signature + full executable-segment hash registers a resident instance **owned by that context** (embedded per-context instances/token; another context is never served or poisoned); overlapping instances resolve by live content; the gate covers the entire executable PT_LOAD and is invalidated per-context by every overlapping GET/PUT/atomic/direct LS store through one inline `spu_fmod_ls_dirty(ctx,lsa,len)` span guard (direct stores 4/16 bytes; unaligned straddles caught; LV2 `write_ls`/image-load/group-start, policy KBE32/PM image, jobdrain and lifted-thread/image writers all covered; structural `tools/test_spu_ls_writers.py`; functional hook outside `SPU_LS_NO_PROBES`), with a packed global range guard + page mask/generation; `spu_drain_call` resume uses the gated `spu_lifted_lookup`; `PS3_FMOD_LIFT_VERIFY=N` self-checks the first N invocations of each entry with a side-effect-isolated shadow (local MFC shim/no guest writes/read-only GET, PUT bytes compared, reference result applied once, channel state + MFC command log + GPR/LS/pc/status/stop_code compared; shadow interpreter fallback runs in TLS shadow mode with no event consumption/global counters/traces/HLE/profiler/print side effects; no 64-hop cap, generous-budget exhaustion is inconclusive and refunds the verify slot; any real mismatch including abort-path pc/stop_code disables the plugin permanently and logs `[FMODLIFT] MISMATCH`); plugin-only lifted `heqi` abort emits `spu_fmod_halt_assert` (pc = halt instruction, stop_code = 0x1000, status HALT) while the main lifted tree stays byte-identical. Not in `PATCH_HASH` or `VK_PATCH_HASH` (like 23; generated plugin sources come from the lift step; a `LBP_DIST_REUSE=1` tree from before 34 must relift because the generated registration/helper ABI changed). See the section at the end. |
| 38 (applied after 34) | `ps3recomp-lbp-negrejoin.patch` | both | Negative rejoin cache for the fast SPU interpreter (`PS3_SPU_INTERP_FAST`): per-fiber/thread 256-entry (4 KiB, 16-byte entries with a 64-bit epoch) direct-mapped negative table appended to the existing decode-cache allocation, keyed on `ctx->image_id` + global `g_spu_lifted_gen`; the generation counter is bumped with **release semantics after the state write** by every mutator that can change a `spu_lifted_lookup()` answer (`spu_register_function`, overlay source/sig/region registration, overlay `note_get` when it actually evicts/assigns resident code or overlay state, `resident_task` residency in `spu_channels.c`; FMOD plugin/function/instance registration, gate invalidation via `fmod_invalidate_range`, `register_instance` and `disable_plugin` in `spu_fmod_lift.c`), and the fast loop reads it with acquire semantics; the cache is invalidated by a generation bump, `image_id` change, new run or the 0xA70 HLE syscall. Kill switch `PS3_SPU_NEGREJOIN=0` (default ON; bit-exact differential test runs both); legacy loop untouched; measured 11.10 -> 5.92 ns/step on the real FMOD plugin loop (~0.18-0.20 core saved). Runtime-only, all backends, NOT in `PATCH_HASH` or `VK_PATCH_HASH`. Slot 38, applied after the existing stack (`33 -> 35 -> 36 -> 40 -> 34 -> 38`; cannot go before 34 because 34 rewrites `spu_fmod_lift.c` and updates `spu_interp.c/.h` + `tools/test_spu_interp_fast.py`). See the section at the end. |
| 41 (applied after 38) | `ps3recomp-lbp-spursarg9.patch` | both | SPURS workload `maxContention` (9th argument at guest SP+0x70) recovery behind default-OFF knobs: `PS3_SPURS_WK_ARG9=1` (read the real arg9 via ctx handlers for both `_cellSpursWorkloadAttributeInitialize` NID 0xEFEB2679 and `cellSpursWorkloadAttributeInitialize` NID 0xFD4204D7), `PS3_SPURS_PM_MAXCONT=1..8` (effective maxContention override, `0` stays disabled in `SetMaxContention`), `PS3_SPURS_PM_PRIO_ALL=1` (eligibility A/B); plus `[SPURSLANES]` per-lane busy/nopend/maxcont/prio/nopm ms once per second (`PS3_SPURS_LANES=1` or implied under `PS3_SPUJOB_PROF`/`PS3_HOSTPROF`). The guest stores arg9 with `std r0,0x70(r1)` (big-endian doubleword, value right-justified), so it is read with `vm_read64` (a 32-bit read at SP+0x70 sees the zero high half). Default OFF keeps the legacy hardcoded `maxContention=1` that serialized LBP's 14 WWS job queues to one lane each. Runtime-only, all backends, not in lift `PATCH_HASH` or `VK_PATCH_HASH`; coordinator host test covers maxContention 1 vs 5 cap + readyCount consumption and the SP+0x70 layout. Slot 42 `spuchan` follows. See the section at the end. |
| 42 (applied after 41, last) | `ps3recomp-lbp-spuchan.patch` | both | SPU hot-channel/DMA/profile fast paths, runtime-only, bit-exact, three separable parts (each with its own `patchstack-lib.sh` sentinel): **A** `spu_channels.c` out-of-line `noinline spu_wrch_mfc_op` for `MFC_Cmd`/`WrTagUpdate`/stall-ack/other MFC channels plus an early inline switch for the six plain MFC parameter registers (`MFC_LSA`, `MFC_EAH`, `MFC_EAL`, `MFC_Size`, `MFC_TagID` masked `0x1F`, `MFC_WrTagMask`) after the unchanged fmod-verify/SPU_CHHIST/hostprof/pmwait hooks (removes the ~1.2 KB frame and 6-register save from every channel write; measured `MFC_EAL` wrch 9.2 -> 3.8 ns, DMA GET/PUT 64 B 112/113 -> 86/87 ns); **B** `spu_dma.h` `spu_dma_has_poison()` SIMD POISON-DMA word scan (SSE2 16 B/compare + scalar tail, `__SSE2__ && !__ARM_NEON`, identical result and `[POISON-DMA]` log; PUT 16 KB 2380 -> 1120 ns) and `g_spu_ls_watch_n` fast gate skipping `spu_ls_watch_list` on ordinary GETs; **C** `hostprof.[ch]` + `boot_main.cpp` `PS3_GPROF_TOP=<1..64>` (default 8, clamped, garbage warns once and uses 8) for `[GPROF2]` top-N rows with `HOSTPROF_TOP_MAX` 8 -> 64 and `hostprof_gprof_top()`, plus host test `tools/test_spuchan.py` + `runtime/spu/tests/test_spu_spuchan.c` (seq hash/diagnostics, POISON scan differential, wrch fast path, LS-watch gate, `PS3_GPROF_TOP`). Not in `PATCH_HASH` or `VK_PATCH_HASH` (runtime-only, no lifter/lifted-output/compile-flag change, no relift). Applied last after slots 38 and 41 (33 -> 35 -> 36 -> 40 -> 34 -> 38 -> 41 -> 42; 38 also edits `spu_channels.c`; hunks disjoint, patch regenerated against the post-38 stack). See the section at the end. |
| 45 (applied after 39, before 43) | `ps3recomp-lbp-usleepprecise.patch` | both | Precise timed `sys_timer_usleep` for requested sleeps >= 1 ms behind `PS3_USLEEP_PRECISE=1` (runtime default OFF; old sleep path behaviour unchanged when off, one cached flag test per `usec > 0` call) plus `o1000n`/`o1000p50`/`o1000p99` overshoot distribution fields (exact 1000 us requests, microseconds) on the `[USLEEP]` histogram line when `PS3_USLEEP_HIST=1` (runtime-only, all backends, not in `PATCH_HASH`/`VK_PATCH_HASH`, applied after 39 fmodreplay and before 43 metrics: order 39 -> 45 -> 43; 44 vkbatchfast will follow). Windows: high-resolution waitable timer armed below the 1 ms system-timer period (chunk cap 900 us only for <= 2 ms sleeps) plus an ADAPTIVE, hard-capped <= 100 us QPC tail spin (`YieldProcessor`, no busy-poll) gated by a per-thread token bucket (2% of wall time refilled, 4x tail cap) so a 1153/s caller spins <= ~2% of a core; long (10 ms) sleeps arm once. POSIX: absolute `CLOCK_MONOTONIC` deadline + relative `nanosleep` remainder loop (portable to devkitPro/newlib Switch; no `clock_nanosleep`), no spin. Addresses the owner-log-measured ~1.20-1.28 ms actual per 1000 us request (0.20-0.28 ms overshoot, [THREADS] `blocked`/`poll` on the FMOD mixer thread) that parks the SPU hand-off ~0.4-0.7 ms/block. Host test `tools/test_usleep_precise.py` + `tests/test_usleep_precise.c`. See the section at the end. |
| 39 (applied after 42) | `ps3recomp-lbp-fmodreplay.patch` | both | FMOD self-check GET/time-input replay (`PS3_FMOD_LIFT_VERIFY=N` only; runtime default OFF, lift still ships OFF; not in `PATCH_HASH`/`VK_PATCH_HASH`, no relift; applied after patch 42 `spuchan`, order `36 spufp -> 40 spufp2 -> 34 fmodlift2 -> 38 negrejoin -> 41 spursarg9 -> 42 spuchan -> 39 fmodreplay`): reference GET-input capture post-transfer (`spu_fmod_verify_note_get` from `mfc_do_transfer`; `spu_fmod_verify_note_atomic` for GETLLAR line + atomic_stat/resv_valid after the atomic op), shadow replay by ordinal MFC pairing (cmd/lsa/ea/size/tag must match; 128 KiB cap + list-element GETs = inconclusive; a shadow GET-sequence divergence = `replay` mismatch), plus `spu_rdch` capture/compare and replay of SPU_RdDec + SPU_RdEventStat (reference pre-read AND post-poll event_status/resv_valid snapshot; event wrch log for SPU_WrEventAck/SPU_WrEventMask; mismatches `rdch_count`/`rdch@i`/`rdch_state`/`evw_count`/`evw@i`); fixes the old `!bad_reg` bug that hid mfc/rdch log differences on a clean GPR compare. **Proven**: image 65 `ls@0x258FD` is a GET bounce-buffer race (fixed). Image 70 `ls@0x2D101` is an SPU_RdDec time-accumulator divergence (addressed by time-input replay, expected fixed; not yet re-run in-game). Image 86 `ls@0x27035` (spu_0022, no DMA, lifted==interp in 2,000 + 1.4M random cross-SIMD/scalar states) remains **unexplained**; `PS3_FMOD_LIFT_DUMP=<N>` (1=16) prints pre-entry GPR args + first N differing LS bytes (interp vs lifted) on mismatch for the next real run. Extends `tools/fmod_gate_test.c` (72 checks in verify pass) with guest-RAM-change GET replay, corrupted-consumer negative, GETLLAR+PUTLLC replay, GET pairing-guard negatives (extra/missing/reordered/mis-sized/wrong EA/LSA/tag with unchanged RAM), RdDec/EventStat replay + legitimate-WrEventAck positive + extra/reordered/wrong-WrEventAck negatives + isolated guards (direct event_status flip = rdch_state only; extra non-pending ack = evw_count only) + >64-ack overflow-inconclusive/refund checks, and links `win32_compat.c` for the live-fallback VirtualQuery. See the section at the end. |
| 43 (applied after 45, before 44) | `ps3recomp-lbp-metrics.patch` | both | Runtime diagnostics, all backends (the Vulkan parts sit in `rsx_vulkan_backend.c`; runtime/tooling only, NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift): **1** `PS3_FRAMETIME=1` (runtime default OFF, Windows launcher ON) records the frame (present/flip) interval at `present_guest_frame` and the game-frame time (guest flip-request interval) at `gcm_flip_request` / `cellGcmSetPrepareFlip` and prints one compact `[FRAMETIME]` line per second on the existing 1 Hz reporter thread: p50/p95/p99/max of both over a sliding window of the last 512 samples, plus one `[FRAMETIME][TOTAL]` whole-run line at exit (fixed 0.25 ms histogram + exact max; atexit). Pure percentile/histogram helpers in new `runtime/diag/frametime.[ch]` (relaxed atomics only, no lock, no new thread, no clock read when off) with host test `tools/test_frametime.py`; **2** `PS3_VK_GPU_TIME=1` (default OFF, requires `PS3_FRAMETIME=1`) adds per-frame GPU ms from `VK_QUERY_TYPE_TIMESTAMP` pairs stamped at the start/end of each command buffer (`timestampPeriod`; device `timestampComputeAndGraphics` + queue `timestampValidBits` checked; resolved for the previously submitted CB right after its fence wait, never a blocking query) as a `gpu(...)` field on the `[FRAMETIME]` lines; **3** `PS3_VK_DRAW_PHASES=1` (default OFF, requires `PS3RECOMP_VK_STATS=1`; requesting it alone logs once and stays off) prints one `[RSX vulkan][DRAW]` line per second with the per-draw recording phases named in `.tmp/n5/rsx/report.md`: `vrec`/`other`/`clamp`/`res`/`alloc`/`prep`/`upd`/`mem`/`bar`/`rp`/`bind`/`draw` ms/s (`prep` and `upd` disjoint, so the phases partition `vrec`; `other = max(0, vrec - sum)` holds un-instrumented work + timer overhead, `clamp` = `|vrec - sum|` when it goes negative), `sets`/`upds`/`rpbeg`/`bars` counters, per-draw vrec log2-us `p50`/`p90`/`p99`/`max`, `b_other`, `tslot_calls`/`tslot_iters` and zero-valued `dchit`/`dcmiss` placeholders, plus a shutdown `[RSX vulkan][DRAW] total n=... sets=... upds=... rpbeg=... bars=... dchit=... dcmiss=... vrec_ms=...` line (from `vk_eng_draw_batched` / `vk_eng_write_descriptors_to` / `vk_eng_draw_stats`). The GPU timestamp delta is masked to the queue family's `timestampValidBits` and taken modulo 2^bits (`ft_ts_mask`/`ft_ts_delta`/`ft_ts_delta_ms` pure helpers, host-tested for bits 0/24/32/36/48/64); `bits == 0` disables the knob. `runtime/host/host_posix.c` gains `--metrics-hold` and CMake registers ctest `vk_host_metrics` (`ps3recomp_host --shader --frames=2 --metrics-hold` with `PS3_FRAMETIME=1 PS3_VK_GPU_TIME=1 PS3RECOMP_VK_STATS=1 PS3_VK_DRAW_PHASES=1 PS3RECOMP_VK_GUEST_PROGRAMS=1`) so the `[FRAMETIME]`/`gpu(...)`/`[DRAW]`/`[DRAW] total`/`[FRAMETIME][TOTAL]` paths actually execute on headless lavapipe on every Vulkan gate (PASS_REGULAR_EXPRESSION requires those lines). `tools/test_gcm_map_flags.py` links the new frametime TU like `pace_stats.c`. Launcher keeps `PS3_FRAMETIME=1` on and ships `PS3_VK_GPU_TIME` / `PS3_VK_DRAW_PHASES` commented; `[FRAMETIME]` added to the quiet-mode stats-only findstr list. Applied after slot 45 `usleepprecise` (45 merged first; final order 39 -> 45 -> 43 -> 44 `vkbatchfast`; disjoint source files). See the section at the end. |

| 44 (applied after 43, before 46) | `ps3recomp-lbp-vkbatchfast.patch` | Vulkan only | Batched-draw fast path behind default-OFF `PS3RECOMP_VK_BATCH_FAST=1` (requires the patch-16 `PS3RECOMP_VK_BATCH` master, default on): UBO bindings become `UNIFORM_BUFFER_DYNAMIC`; bounded descriptor-set cache keyed on resolved descriptor contents (views/samplers/UBO ring handle/ranges; hash match also compares the full resolved fields -> `bad_cache`; sets never rewritten while a batch may name them; invalidated on view release, ring grow and table-full; capacity knob `PS3RECOMP_VK_BATCH_CACHE_SETS`); render pass kept open across consecutive same-target draws with `vk_bat_close_pass()` before every non-draw command, snapshot, readback, upload, clear, present and before feedback draws, plus debug invariant counters `bad_open` (any non-draw path/CB end/feedback guard with pass still open; feedback expectation computed independently from the seam/detection) and `fb` (attachment-detection hits); pipeline/viewport/scissor/stencil-ref/depth-bounds bind elision; OFF path is the old per-draw sequence. Counters appended to the shutdown `[RSX vulkan][BATCH]` vkstats line: `fast= sets= dchit= dcmiss= rpbeg= bars= bad_open= bad_cache= cclr=R,G,F fb=N`; patch 43's `[DRAW]` `dchit/dcmiss` placeholders are fed the real cache hits/misses and its `sets/upds/rpbeg/bars` count actual set allocations/updates/pass opens/barrier batches. Tests: `vk_batch_stream` (146-draw stream incl. displayed/read-back-visible per-draw UBO-constant draws, OFF/ON, ring32/cap/cache4/feedback/self_sample variants, goldens), `vk_batch_stress` (reviewer randomized 160-173-draw stress, 3 seeds + ring32/cap/cache4 variants) and host-mode ctests `vk_host_depthsnap/colorsnap/depthtex/rtt/mrt/cube` with `FAIL_REGULAR_EXPRESSION` on `bad_open=/bad_cache=/MISMATCH`. Runtime/test only, not in `PATCH_HASH`, in `VK_PATCH_HASH`, no relift. Final order `... 39 fmodreplay -> 45 usleepprecise -> 43 metrics -> 44 vkbatchfast`. See the section at the end. |
| 46 (applied last, Vulkan) | `ps3recomp-lbp-snaprelease.patch` | Vulkan only | Deferred colour-feedback snapshot release + bounded snapshot-image recycle pool (`libs/video/rsx_vulkan_backend.c`) behind `PS3RECOMP_VK_SNAP_DEFER` (default ON; `=0` restores the old synchronous `vk_bat_quiesce`/submit+wait release path): released snapshot destinations go to a retire list tagged with the submission epoch and are destroyed/recycled only after the fence wait in `vk_bat_after_wait`; recycle pool keyed by `(format, extent, usage, render-pass/framebuffer key)` (all fields checked by `vk_snap_key_match` and independently by `vk_snap_key_full_equal` -> `bad_key` invariant), capped by `PS3RECOMP_VK_SNAP_POOL` (default **4**), `PS3RECOMP_VK_SNAP_RETIRE` (default **16** pending retires) and `PS3RECOMP_VK_SNAP_POOL_MB` (default **96 MB** across pool+retire, whichever hits first); stale pool entries (extent/format of a released render target, e.g. resize) are evicted; pooled images keep VkImage/view/framebuffer alive (no ABA), cut views die after the descriptor-cache release clear, recycled images reset `snap_ready=0` (UNDEFINED transition). Pending snapshot ops only force a flush in `vk_snap_retire` when they actually name the released image (`vk_snap_pend_refs`). Stats: `[STATS]` appends `snnew/snrec/sndef/snfw/snpool/snret`; shutdown `[RSX vulkan][SNAP]` totals (`new recycled deferred forced_wait destroyed evicted live pool retire poolmb peakmb bad_reuse bad_key bad_double waits defer poolmax retiremax poolmbcap`); patch 43 `[DRAW]` line untouched. New lavapipe ctest `vk_snap_stream` (136 draws incl. RGBA8/RGBA16F colour feedback, depth R32F/RGBA8 snapshot destinations, ZETA depth-target recreate 1280->1408 with snapshots outstanding, display feedback, RT A/B/A, resizes 128->64 and RT_C 96->48, mid readbacks, DEFER x FAST combos, variants RETIRE=64/2, POOL=0, POOL_MB=1, BATCH=0; `bad_open/bad_cache/bad_reuse/bad_key/bad_double/live=0`, measured peak bytes; 3 key-field-drop mutations + early-recycle/missed-close/leak mutations caught; depth-recreate regression fails before the fix, passes after). Runtime/test only, not in `PATCH_HASH`, in `VK_PATCH_HASH`, no relift. See the section at the end. |
| 47 (applied after 46, all backends; 52/53 follow) | `ps3recomp-lbp-lift86.patch` | both | FMOD DSP plugin lift correctness + steady-state performance (follow-up to 34/39; runs after 46, before 52 vblankbeat and 53 profhot): (1) **multi-GET plugin registration**: `spu_fmod_note_get()` now accumulates coverage of a plugin's executable segment across several GETs in a per-context tracker (`spu_fmod_partial`, 16-byte granule bitmap, 4 slots); a GET starting at the segment start that matches the plugin's content signature opens it, later aligned GETs inside/extend past the segment mark granules, and once complete the content signature AND full-segment gate hash are verified before `register_instance()`. Non-GET LS writes (`fmod_invalidate_range`), MFC PUTs and invalid overlapping GETs reset the tracker. Registers image 69 / `spu_0005` (ADPCM, code_size 0x6430 > 16 KiB `MFC_MAX_DMA_SIZE`), which was silently never registered. (2) **exact-range gate invalidation + stale-instance drop**: `fmod_invalidate_instances()` tests the write against each instance's exact `[code_start, code_start+code_size)` range instead of a 4 KiB page mask (same-page plugin data/BSS writes no longer bump `ctx->fmod_ls_gen` / global `g_spu_lifted_gen` and defeat patch 38's negative rejoin cache); `state==2` instances are skipped and `eval_gate()` drops a plugin instance whose gate hash fails (`fmod_drop_instance()` clears it, recomputes masks, bumps `g_spu_lifted_gen`) so a stale/overwritten overlapping instance cannot keep invalidating / rehashing or misattributing interpreted dispatches. Measured interpreted plugin step cost with lift ON drops from ~2991-3038 ns/step (163,637 gen bumps + 600,000 lookups / 600k steps) to ~5.7-5.8 ns/step (lift OFF baseline 4.3-4.6; 0 bumps, 11 warm-up lookups). (3) **self-check shadow status normalization**: `verify_entry()` sets `shadow->status = SPU_STATUS_RUNNING` before the shadow run, matching the reference interpreter's entry normalization (`spu_interp_run_until_budget`). Fixes the owner-log image 86 entry 0x252F8 false MISMATCH at `ls@0x27035` (exactly the 4-lane table write at base+0x1EB0, 6 bytes): the mixer's first plugin call has a non-RUNNING pre-entry status, so the shadow entry only set its trampoline and `spu_fmod_shadow_drain` returned on `status != RUNNING`; reproduced bit-identically in a host harness with pre-status 0/8. Runtime/tests only, no lifter or lifted-output change: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift. Tests: `tools/fmod_gate_test.c` extended (multi-GET positive/negative/corrupt-completion/signature/ordering/reset, exact-range invalidation, stale drop, non-RUNNING trampoline verify; 8 passes total 409 checks: 3+3+69+15+73+70+69+107) and new repo test `tools/test_fmod_lift_steady.py` + `tools/fmod_steady_test.c` (fails before: 2991 ns/step, 163637 bumps, 600k lookups; passes after: 0 bumps, 11 lookups, ~5.7 ns/step). See the section at the end. |
| 50 (applied after 47, Vulkan) | `ps3recomp-lbp-rsxbind.patch` | Vulkan only | GPU depth-sampling extension + exact engine memoisation (`libs/video/rsx_draw_engine.[ch]`, `libs/video/rsx_vulkan_backend.c`). **A:** `PS3RECOMP_RSX_DEPTH_GPU` (default ON; `=0` restores the pre-patch decision rules byte-for-byte) extends **only the `depth_argb_snapshot` (A8R8G8B8) path**: (i) a cleared-only zeta (`had_write || cleared`; both paths read the same host depth attachment), (ii) any 32-bit depth pack (`zfmt != 1`, same 24-bit CPU packing), (iii) a linear top-left crop `t.width/height <= min(used,z)` whose guest decode row stride equals the zeta pitch and whose used clip covers it (shader texelFetch at (0,0) is the exact crop). Legacy ARGB-accepted cases stay first (exact extent + Z24S8 + had_write). `DEPTH24_D8`/R32F is **not extended**: the current-zeta case stays rejected (`rejcur`, host D32F float depth is not the 24-bit quantized guest value) and cleared-only R32F is rejected (`rejunw`) because the resolve is the whole host target while the guest pack covers only the used clip and Z16 packs 2 B/px vs the 4 B/px decode (review A1 reproducer: `vk_depth_edge`). Snapshot extent cache `argb_w/h`, single-owner release (backend does not release a replaced destination; engine does, no deferred `bad_double`), source depth barrier after the resolve pass. Fall-through classified into `depth_rej_*` counters (`format zfmt size unwritten cube rgba current backend be_return other`) and `dargb/dr32/dguest` appended to `[STATS]`; `[zsample]` prints `zrej=`. `PS3RECOMP_VK_SNAPSHOT_VERIFY=guest` adds the legacy guest-memory decode oracle (`depth_sample_hint` geometry -> pack used clip + decode texture with legacy stride): `depth_argb_guest` and `depth_r32f_guest` (the latter reports the pre-existing D32F raw-float-vs-quantised gap A2, documented). **B:** `PS3RECOMP_RSX_MEMO` (default ON; `=0` disables the two result memos, hash indexes stay) memoises `sink_bind_textures` (32 sets x 4 ways; key = `tex_used` texture-unit regs + target set/tex_used/current_zslot + `surf_gen`/`zd_gen`; guest texture slots re-resolved and per-frame content-hashed on hits; own-target feedback excluded) and `eng_pipeline_get` (16 sets x 4 ways; key = render state, unit/vtex/control regs, layout plan, target format/count and the actual VP/FP program bytes; fp_constants snapshot capped at 32, only used values copied); `eng_texture_slot` 1024-bucket exact-key hash chain replaces the 1024-entry scan and pipeline lookup uses an open-addressed exact-key table. `PS3RECOMP_RSX_MEMO_VERIFY=1` recomputes every call and asserts equality (`merr=`, 0 expected). **Tests:** `tools/test_rsx_engine_opt.py` (stub backend, `libs/video/tests/test_rsx_engine_opt.c`: 54 checks default/verify, 51 memo-off, 47 depth-legacy; also runs `test_snapshot_engine` in four env variants), lavapipe ctest `vk_rsxbind` (5 children ON/ON+verify/OFF/OFF+verify/ON+FAST: identical display hash, duplicate-draw bind memo hit, verify summaries, counters, `merr=0`, `[SNAP]` invariants `bad_double/bad_reuse/bad_key/live/pool/retire=0`) and `vk_depth_edge` (4 children: cleared-only Z24S8/Z16 R32F-A1 bands + cleared-only full ARGB + written R32F; ext ON/OFF pixel-identical, `depth_r32f_guest` reported under `=guest`). Runtime/test only, not in `PATCH_HASH`, in `VK_PATCH_HASH`, no relift. See the section at the end. |
| 52 (applied after 47, all backends) | `ps3recomp-lbp-vblankbeat.patch` | both | Dedicated 60 Hz vblank/flip beat thread behind default-OFF `PS3_VBLANK_BEAT=1` (runtime owner A/B; prints one `[PACE] vblank_beat=1` startup line only when ON; default output byte-identical). `boot_main.cpp`: `vblank_beater` thread started by / stopping with `vblank_ticker` (created inside the ticker; fallback to the in-ticker beat loop if creation fails; stop flag + stop event + join on ticker exit), sleeping on one high-resolution waitable timer + stop event per beat (Windows; `Sleep` fallback when no timer) or absolute `CLOCK_MONOTONIC` + relative `nanosleep` (POSIX, Switch-safe), never spinning; emits the same legacy 16 ms / `PS3_VBLANK_HZ` QPC beat schedule (`pace_vblank_next_due`, catch-up cap 240 + resync), calls only the lock-free `cellGcmTickVBlank`/`cellGcmTickFlip` primitives (atomic status + single-slot pending bitmask; no lock, no draw-engine/drain access) and counts `PACE_BEATS`. With the knob ON the ticker skips its beat loop and only presents/drains the FIFO; default OFF keeps the original loop byte-identical. Rationale (verified in `cellGcmSys.c` + owner log `logs/errors-10114332-6552.log`): flip status DONE is delivered by `ppu_gcm_pump` bit 2, set only by `cellGcmTickFlip`, which the ticker called only between drains; when the drain saturated (drain 982-1100 ms/s) beats/s fell to 9-11 and main spent 63% of the frame in `func_00379EB8` flip polling. Catch-up burst still completes at most one pending flip (flip ordering unchanged). Host test `tools/test_vblank_beat.py` (fake clock + condvar: 60 Hz during a simulated 100 ms drain vs 9-10 beats/s legacy stall, burst cap/flip-ordering/stop, POSIX wait never-early). Runtime-only, no lifter/lifted-output/compile-flag change: NOT in `PATCH_HASH` or `VK_PATCH_HASH` (no relift). See the section at the end. |
| 53 (applied after 52, all backends) | `ps3recomp-lbp-profhot.patch` | both | Knob-free micro-optimisation in `runtime/ppu/ppu_loader.cpp`: **1** per-thread (`PPU_THREAD_LOCAL`) last-RA cache in `ppu_prof_resolve_host()` (called on every lv2 syscall and HLE call; binary search (<= 18 steps over the 4 MiB host->guest inverse table) -> one pointer compare on the hot repeat; pure function of `ra`, NULL never cached; table still built lazily on first call); **2** skip the timed `lv2_syscall` path for `usleep(0)` (`ps3_sc_usleep0(num, r3)`: syscall 141 with r3==0 = guest scheduler yield; no two `ps3_qpc_us()` reads, no SCBLOCK/BLOCKSUM accumulators, no `ps3_sc_account` on a 100k-500k/s main poll loop; non-zero usleeps and every other syscall keep the exact old timing/accounting). Diagnostic semantics change (documented): `[FRAMEBRK] sys141_ms`, `[THREADS] blocked_ms_s` and the `[BLOCKSUM]`/sc141 accumulators no longer include `usleep(0)` time (previously ~0.3-0.5 us/call = up to ~140-180 ms/s on main in heavy); `[USLEEP]` b0 counts (in `sys_timer_usleep`) and all other counters are unchanged. Host test `tools/test_profhot.py` (60k-function table equivalence vs independent binary search incl. collisions/inside/between/NULL/random/two threads; helper + timed-predicate matrix incl. high-32-bit r3; source guards; fixture timing printed only (informational, no wall-clock assertion)). Runtime-only: NOT in `PATCH_HASH` or `VK_PATCH_HASH` (no relift). See the section at the end. |
| 51 | `ps3recomp-lbp-pmnative.patch` | both | Opt-in native SPU overrides for hot lifted job-module functions (`PS3_PM_NATIVE=1`, default OFF; `PS3_PM_NATIVE_VERIFY=N` shadow self-check). Pilot: `jobmod_a091e6316980_eC798` (image 229) functions 0x6940 (~26% of active SPU policy-module compute), 0xA9E0 (~21%) and 0x88D8 (~15%): hand-written SSE4.1/optional FMA3 kernels with plain-C fallback, keyed by (job module 16-byte signature, function entry), bound at `spu_register_function`, hooked at the lifted dispatch (`spu_indirect_branch` / `spu_indirect_branch_mt` / `SPU_DRAIN` / `spu_drain_call` / `spu_dispatch`) and guarded per call by a runtime hash of the function's LS code bytes. SPU truncating single-precision arithmetic is reproduced with MXCSR round-toward-zero + FTZ + DAZ `subps` and exact per-lane fallback for extended/denormal/NaN/overflow lanes; bit-exact vs the lifted function on millions of random+structured states. Runtime + host tests only, not in `PATCH_HASH`/`VK_PATCH_HASH`, no relift. See the section at the end. |
| 55 (applied right after 51 pmnative, all backends; before 49 snaprel2) | `ps3recomp-lbp-pmnfix.patch` | both | Fix the pmnative `PS3_PM_NATIVE_VERIFY=N` multi-entry verify mismatch: the three identical `spu_pm_native_*_verify` wrappers are ICF-folded by lld-link to ONE address, so `spu_pm_find_verify(verify_fn)` returned the first armed entry (`0x6940`) for `0xA9E0`/`0x88D8` calls; once `0x6940` spent its budget, `0xA9E0`/`0x88D8` ran the `0x6940` native kernel on their state, corrupting PM state and causing the real-game `pm_wws 0xA60` interrupt-handler recursion + stack overflow (~19 s, 5 PM lanes host_depth~1907; `PS3_PM_NATIVE_VERIFY=0` and `PS3_PM_NATIVE` OFF unaffected). `spu_pm_find_verify` now prefers the entry whose `entry == ctx->pc` (with `image_id` tie-break if two images arm the same LS entry; first pointer match kept as synthetic-test fallback). Also hardens the verify shadow (per-thread TLS marker `spu_pm_native_shadow_begin/end/active/suppress`; `spu_halt`/`spu_restart_dispatch`/`spu_check_stack_reset`/taskset-restart/`spu_irq_regs_maybe_restore` suppress non-local exits for the shadow; the two per-dispatch checks are gated behind `__builtin_expect(g_spu_pm_native_on, 0)` so the default-OFF path adds zero calls; shadow setup clears inherited `irq_saved`/`irq_resume_pc`/`srr0`/`host_depth`/`module_img_a00`; nested dispatch inside the shadow stays lifted); adds `PS3_PM_NATIVE_SKIP=0x6940,0xA9E0,0x88D8` entry-bisect knob and one-shot `[pmnative] verify begin` log. Regression tests: `tools/test_spu_pm_native.py` two-entries-same-verify-pointer case (fails before: entry B calls entry A's native; passes after) and `tools/test_spuchan.py` `pmnshadow` mode (fails before: shadow longjmp escapes). Runtime + test only, NOT in `PATCH_HASH`/`VK_PATCH_HASH`, no relift. See the section at the end. |
| 58 (applied last after 56, all backends, runtime default ON with `PS3_SPU_DMA_FAST=0` kill switch) | `ps3recomp-lbp-dmafast.patch` | both | MFC DMA fast path for the lifted SPU mixer: clean-run fast path for plain synchronous GET/PUT (all diagnostic/trace env knobs absent; malformed/uncommitted/out-of-range/list/atomic/barrier/special cases fall back to the legacy path before any state change), shared repeat-limit/POISON/zero-tick state and inline fixed-size copies for 4..128 B, inline lock-line reserved-line scan (`spu_coh_range_reserved`/`spu_coh_line_reserved` over the same bitmap), inline selected-PM gate (`spu_pmwait_selected_fast` TLS mirror, also used by `spu_channels.c` channel hooks so non-PM SPU threads no longer call `spu_pmwait_note_*` when `PS3_PMWAIT_PROF=1`), plus the FMOD GET-hook optimization (one shared 256-byte-window FNV signature per GET and a content-prefix fast reject recorded only after the full signature+gate proof; exact signature still checked whenever the prefix matches, old per-plugin hashing restored with `PS3_SPU_DMA_FAST=0`). Measured on host with registered plugins: 2 KiB GET 2111 -> 127 ns, 2 KiB PUT 206 -> 141 ns, 16 B GET 76 -> 62 ns; bit-exact differential test `tools/test_spu_dma_fast.py` + `runtime/spu/tests/test_spu_dma_fast.c`. Runtime/test only, NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift. See the section at the end. |
| 49 (applied last after 51, Vulkan) | `ps3recomp-lbp-snaprel2.patch` | Vulkan only | Snapshot ultra-heavy phase follow-up (`libs/video/rsx_draw_engine.c/.h`, `libs/video/rsx_vulkan_backend.c`): adaptive pool sizing (unset `PS3RECOMP_VK_SNAP_POOL`/`RETIRE` grow on demand up to the byte cap; default `PS3RECOMP_VK_SNAP_POOL_MB` 256 MB capped at 1/16 of device-local VRAM (1/32 on UMA/integrated), `PS3RECOMP_VK_SNAP_IDLE_FRAMES` shrinks after idle frames; retire back-pressure now evicts idle pooled entries first and counts retire bytes only), bounded colour snapshot copies (`PS3RECOMP_SNAP_PARTIAL`, optional `color_snapshot_rect` backend seam; statically proven sampled texel rect from a direct-TEX/direct-TC+VP-MOV certificate, full-copy fallback otherwise), reusable snapshots (`PS3RECOMP_SNAP_REUSE`, per-target write serial bumped in ONE `eng_surface_wrote` helper used by draws/clears/NV3089 guest->surface uploads/target recreation; reuse only when serial unchanged and copied rect covers the draw), cut views kept alive across recycle, colour-copy pre-barriers merged into one `vkCmdPipelineBarrier`, per-snapshot copy/reuse/CPU counters on `[STATS]`/`[SNAP]` (`snpart snfullp snrcand snrhit sncopykb snus`, `sn_reuse_candidates sn_reuse_hits sn_partial sn_full cpu_us poolmode retiremode idlemax viewhits shrunk`); new lavapipe ctests `vk_snap_workload` (60 snapshots/frame at 1280x720, old vs adaptive defaults, idle shrink) and `vk_snap_cert` (29-case adversarial certificate/wrap/reuse/view-cap/object-table guard), extended `vk_snap_stream` (partial-copy neighbour cases, non-provable shader fallback, reuse, NV3089 writer serial case, REUSE=0/PARTIAL=0 hash-equivalence variants). Runtime/test only, not in `PATCH_HASH`, in `VK_PATCH_HASH`, no relift. See the section at the end. |
| 57 (applied last after 49, all backends) | `ps3recomp-lbp-gcmclock.patch` | both | (A) `cellGcmGetVBlankCount()` is read-only (`return s_vblank_count;`; the counter advances only on the vblank beat, not on every poll) -- latent bug fix for titles that time off it, no LBP change (LBP does not import it). (C) `PS3_HOSTPROF=1`-only `[AUDIO]` guest-producer health counters in `libs/audio/cellAudio.c`: per mixed active port block, before the mixer clears the slot, all-zero raw block -> `guest_zero` (producer missed / silent block) and identical FNV-1a hash to the previous read of that ring slot -> `guest_stale` (any identical non-zero repeat, including legitimate constant/looped blocks -- not only misses; interpret together with `guest_zero` and the block rate); cumulative atomics exported in `hostprof_audio_snap.guest_zero/guest_stale` and appended to the `[AUDIO]` line as `guest_zero/s=`/`guest_stale/s=`; `slot_hash` reset on `cellAudioPortOpen`; hostprof OFF = no hash loop, output unchanged. New host fixture `tools/test_audio_guest_miss.py` (real `cellAudio.c`, fake producer, fake hostprof switch, SDL2 shim; counter matrix, PortOpen reset, hostprof gate, overhead print). Runtime/test only: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift. See the section at the end. |
| 56 (applied last after 57, all backends; pending 54 `adpcm` would sit before it once merged) | `ps3recomp-lbp-liftfreeze.patch` | both | FMOD plugin self-check escape root-cause fix + crash-monitoring diffs (`01-monitor-hang-lwm`, `02-fmod-reverify-knob`). **Root cause (measured on host harness):** `verify_entry()` uses `gpr[0]` at plugin entry as the reference interpreter's stop address; a plugin-internal computed jump (`bi $rX` switch table, image 69 has 21) can be dispatched while `gpr[0]` still holds an inner helper-call return inside the plugin's own executable segment. The no-rejoin reference pass then runs past the plugin's real return into caller (image-4) code; the interpreter did not HLE the taskset syscall address 0xA70 for image 4, executed its zero word as `stop 0`, left the real context STOPPED at pc=0xA74, and the enclosing `spu_drain_call` -> `spu_restart_dispatch` -> `spu_indirect_branch(0xA74)` logged `synthesised stop 0x0000 at LS 0x00A74` and ended the mixer task (PPU FMOD mixer holds lwmutexes across `cellSpursEventFlagWait` -> deadlock). **Fix:** (1) skip self-check when `stop` lies inside the plugin's `[code_start, code_start+code_size)`; (2) fence the reference and shadow interpreter passes to that segment (TLS `g_spu_interp_fence_lo/hi/fenced`, checked only on `no_rejoin=1` paths; a fenced reference keeps the fully interpreted call result and does not refund a re-verify slot); (3) align the interpreter's standalone `0xA70` task-syscall HLE gate (fast + legacy loops) with `spu_indirect_branch` (`!policy_mode && sc==0xA70 && !lifted`) so an interpreted image-4 syscall (or an escaped pass) takes the production HLE path instead of executing the zero word as `stop 0`. **Monitoring/safety:** `[LWM-STUCK]` + chunked long-wait polling in `sys_lwmutex_lock`; `PS3RECOMP_HANG_SECS` default 12; richer synthesised-stop dump (raw word, r0/r3/r4, ls_base, `syscallAddr@27C4`, last 8 dispatched PCs, LS at target+LR) + mixer-death note that disables every lifted plugin for the rest of the run; `async image=4 RETURNED` taskset warning; `[HANG]` diagnosis line; opt-in `PS3_FMOD_LIFT_REVERIFY=N` (re-checks every Nth call after the initial budget; inconclusive re-checks are never refunded, so no re-verify loop). **Tests:** `tools/test_fmod_lift_verify.py` + `tools/fmod_lift_verify_test.c` (`fence`/`outer`/`ground`/`reverify`/`refund`/`shadowrefund`/`standalone` fast+legacy + diagnostics guards; fails before fix: rc=1 pc=0xA74; `refund`/`shadowrefund` fail on the unconditional-refund mutation; `standalone` fails before the interpreter gate alignment). Runtime/test only, NOT in `PATCH_HASH`/`VK_PATCH_HASH`, no relift. See the section at the end. |
| 59 (applied last after 58 `dmafast`; consolidates parked 48 `audiokern` + 54 `adpcm`) | `ps3recomp-lbp-audiokern2.patch` | both | Native audio kernels behind default-OFF `PS3_FMOD_KERNELS=1` (requires `PS3_FMOD_LIFT=1`; `PS3_GPROF_TOP=64` usability): new `runtime/spu/spu_fmod_kernels.[ch]`; master knob enables lowpass (image 79 block 0x800->0x9D4) and IMA-ADPCM stereo/mono (image 69 0x3270/0x3888; only a7 >= 4 measured real-drain crossover) kernels, while compressor (image 72 0x218->0x298; `PS3_FMOD_KERNEL_COMPRESSOR=1`) and image-4 copy loop (0xA818<->0xA828; `PS3_FMOD_KERNEL_COPY=1`) default OFF (real-drain measured; not set in EXPERIMENTAL). One dispatcher hooked in `SPU_DRAIN`/`spu_drain_call`; plugin kernels guarded by `spu_fmod_kernel_resolve()` (lift on, real LS, confirm range, content/state_gen gate, disabled, ONLY/MAX, registered lifted entry) and `lifted_fn` equality (never hijacks `spu_indirect_branch`), with an O(1) hashed plugin-fn lookup + per-entry TLS cache keyed on ctx/ls/token/fmod_ls_gen/entry (revalidating instance state_gen, plugin metadata/disabled/ONLY/MAX, layout and lifted_fn) and a candidate pre-filter + direct-mapped negative cache for structural non-kernel hops only (per-call eligibility e.g. ADPCM a7<4 is never negative-cached); image-4 guarded by cached `lifted_fn == spu_lookup(entry,4)` (static workload, no hash gate); `PS3_FMOD_LIFT_VERIFY=N` shadow-checks each kernel's first N calls against the lifted reference chain on a context+LS copy (full GPR/LS/pc, reduced documented live contracts for lowpass/ADPCM) and permanently disables on mismatch; reference-chain failure restores the full pre-call context copy. `hostprof_hist_top()` single-pass top-N (`2000` buckets top-64 1.28 ms -> 9.5 us/call; `tools/test_hostprof.py`) + `tools/gprof_symbolize.py` (`tools/test_gprof_symbolize.py`). Runtime/test only: NOT in `PATCH_HASH`/`VK_PATCH_HASH`, no relift. See the section at the end. |
| 60 (applied after 59, Vulkan) | `ps3recomp-lbp-rsxwait.patch` | Vulkan only | Fewer stalls on the RSX/vblank thread (`libs/video/rsx_vulkan_backend.c`): engine constants kept in ordinary RAM instead of being read back from the mapped UBO for every batched draw (always on); `PS3RECOMP_VK_TEX_DEFER=1` (default OFF): texture create/release join the open batch; `PS3RECOMP_VK_ASYNC_PRESENT=1` (default OFF): batch + display blit + window blit in one submission, fence waited on by the next command buffer. Both ON in EXPERIMENTAL. In `VK_PATCH_HASH`, no relift. |
| 61 (applied after 60, all backends) | `ps3recomp-lbp-spudisc.patch` | both | SPU function discovery (`tools/find_spu_functions.py`): the constant long-branch idiom `brsl rX,.+4; ai rX,rX,8; bi rX` no longer seeds 17 bogus entries per site. 46 job modules: 18,273 -> 6,431 functions. IN `PATCH_HASH` (**relift**). No knob. |
| 62 (applied after 61, all backends) | `ps3recomp-lbp-spufp3.patch` | both | Cheaper bit-exact SPU `fa/fs/fm/fma/fms/fnms` in `runtime/spu/spu_helpers.h`: round-to-nearest result plus exact error term; FMA3/AVX2 bodies picked by CPUID. Not lift-hashed |
| 63 (applied after 62, all backends) | `ps3recomp-lbp-spuint.patch` | both | Vector forms of the SPU integer/convert helpers that wrote their result piecewise, cheaper `fi/fcgt/fceq/csflt`, early-out for the per-store FMOD check. Not lift-hashed |
| 64 (applied after 63, all backends) | `ps3recomp-lbp-spumerge.patch` | both | Job modules lifted with `spu_lifter.py --inline-hops` (`tools/spu_merge.py`): contiguous blocks merged into one function, branches between them are gotos that still take interrupts, loops keep registers in locals. IN `PATCH_HASH` (**relift**). Off at build time: `LBP_JOBMOD_INLINE_HOPS=0`. |
| 65 (applied after 64, all backends) | `ps3recomp-lbp-spudma.patch` | both | SPU DMA overhead: per-SPU repeat watchdog instead of shared counters written on every transfer, 64-byte-per-step POISON-DMA scan, faster runtime-stub interpreter. Not lift-hashed |
| 66 (applied after 65, all backends) | `ps3recomp-lbp-spushufb.patch` | both | x86 `shufb`: OR in the constant selectors instead of compare + blend. Not lift-hashed |
| 67 (applied after 66, all backends) | `ps3recomp-lbp-spucall.patch` | both | Return half of lifted SPU calls inline in merged job modules; recursion guard on merged functions; 16 MB worker stack reservation. Lift-hashed |
| 68 (applied last, all backends) | `ps3recomp-lbp-spuins.patch` | both | Short `shufb` for insertion masks (`spu_lifter.py`); `ctx->ls` cached per merged function; one compare for the per-store FMOD gate. Lift-hashed |
| 69 (applied after 68, all backends) | `ps3recomp-lbp-audiostretch.patch` | both | `PS3_AUDIO_STRETCH=1` (default OFF, ON in EXPERIMENTAL): cellAudio pump that never laps a late guest mixer; missing time is filled by pitch-preserving expansion instead of silence. `[AUDIO-STRETCH]` line. Not lift-hashed |
| 70 (applied after 69, all backends) | `ps3recomp-lbp-fmodgate.patch` | both | `PS3_FMOD_GATE_COPY=1` (default OFF, ON in EXPERIMENTAL): the FMOD plugin content gate compares with a proven copy of the segment instead of hashing every byte on each overlay load. `[FMODGATE]` line. Not lift-hashed |
| 71 (applied after 70, all backends) | `ps3recomp-lbp-fmodmerge.patch` | both | `--inline-hops` (patch 64) also for the FMOD mixer image `spu_0003` and the base-relative FMOD plugins. IN `PATCH_HASH` (**relift**). Off at build time: `LBP_FMOD_INLINE_HOPS=0`. |
| 72 (applied after 71, all backends) | `ps3recomp-lbp-ppuvmx.patch` | both | PPU vector float helpers (`vmaddfp vnmsubfp vaddfp vsubfp vmaxfp vminfp vrefp vrsqrtefp`, word/float compares, `vcfsx vctsxs vslw`) four lanes at a time with SSE2, and FMA3 when CPUID reports it, instead of per-lane byte loads and `fmaf()` calls. No knob. Not lift-hashed |
| 73 (applied after 72, all backends) | `ps3recomp-lbp-hlefast.patch` | both | Firmware import dispatch (`ps3_hle_call`): NID -> table place cache instead of two linear scans per call; 64-entry per-thread call-site cache in `ppu_prof_resolve_host()`. No knob. Not lift-hashed |
| 74 (applied after 73, all backends) | `ps3recomp-lbp-ppugate.patch` | both | Lifted PPU code: the gate in front of every inline guest load and store is one range compare (with `PPU_VM_FULL_SPACE`, set by `littlebigrecomp-win-ppufast`) instead of four globals; stores check one lock line instead of two; scalar `fmadd` family uses FMA3 by CPUID instead of the C library's `fma()`. IN `PATCH_HASH` (**relift**). No knob |
| 76 (applied after 74, all backends; 75 is the LittleBigRecomp half of 74) | `ps3recomp-lbp-spufma.patch` | both | SPU `fma/fms/fnms` (AVX2/FMA3 body): one fused double operation, error term only for lanes on a 24-bit boundary. MFC parameter `wrch` inline in merged modules. IN `PATCH_HASH` (**relift**). No knob |
| 77 (applied after 76, all backends) | `ps3recomp-lbp-aamask.patch` | both | RSX sample mask (`NV4097_SET_ANTI_ALIASING_CONTROL`, 0x1D7C) on antialiased targets, `PS3RECOMP_RSX_SAMPLE_MASK=1` (default OFF, ON in EXPERIMENTAL). Fixes the Pod's bright side windows (owner confirmed 2026-12-23). The empty Pod was patch 80. Not lift-hashed, no relift |
| 78 (applied after 77, all backends) | `ps3recomp-lbp-fpscap.patch` | both | `PS3_FPS_CAP=<n>` frame cap at the guest's flip wait (default OFF; 30 in EXPERIMENTAL, with `PS3_VBLANK_HZ=60`). LBP ran at about 42 fps and its physics with it. Not lift-hashed, no relift |
| 79 (applied after 78, all backends) | `ps3recomp-lbp-presentonce.patch` | both | `PS3_PRESENT_ONCE=1` presents each guest flip once instead of up to twice (default OFF, ON in EXPERIMENTAL). Not lift-hashed, no relift |
| 80 (applied after 79, Vulkan; one log line in the shared engine) | `ps3recomp-lbp-pipecap.patch` | both | Vulkan pipeline table 512 -> 8192, sampler table 64 -> 512, full tables logged. A full pipeline table silently dropped every new material: missing objects, empty Pod. No knob, not lift-hashed, no relift |
| 81 (applied after 80, Vulkan) | `ps3recomp-lbp-vkfpsui.patch` | both | Display-only Dear ImGui v1.90.9 overlay on the offscreen RGBA8 frame (top-right box: FPS, draws, 1% low / 95% / 99% FPS, 1 Hz FPS graph), drawn inside `vk_present_window()` before the swapchain blit; present-to-present stats ring (`libs/video/rsx_fps_stats.*`); Win32 titlebar FPS/draws/size suffix removed (static title kept). Default ON, `PS3RECOMP_VK_OVERLAY=0/false/no/off` disables with no ImGui calls; lazy init after the windowed/swapchain checks, fails safely to disabled; headless/`PS3RECOMP_VK_WINDOW=0` never inits. ImGui v1.90.9 vendored bit-identical under `libs/video/imgui/`, Vulkan loaded at run time (`IMGUI_IMPL_VULKAN_NO_PROTOTYPES` + shim loader; no `vulkan-1.dll` import). Not in `PATCH_HASH`/`VK_PATCH_HASH`, not lift-hashed, no relift |
| 82 (applied after 81, shared engine and Vulkan) | `ps3recomp-lbp-clearscissor.patch` | both | A colour `CLEAR_SURFACE` obeys the guest scissor (new optional backend call `clear_color_rect`). The full clear erased the whole 2048x2048 sticker atlas each time LBP cleared one 128x128 tile: vanishing stickers. Depth/stencil clears unchanged. No knob, not lift-hashed, no relift |
| 83 (applied after 82, shared engine and Vulkan) | `ps3recomp-lbp-texwindow.patch` | both | A linear 32-bit texture that is smaller than the render target at its address and has the same pitch samples a GPU copy of its own size (new optional backend call `color_window`) instead of the whole target. Tutorial video on the in-level TV filled only a quarter of the screen. No knob, not lift-hashed, no relift |
| 84 (applied after 83, all backends) | `ps3recomp-lbp-ppurip.patch` | both | `PS3_PPU_RIP=1`: `[PPURIP]` rows name the guest functions the main PPU thread really runs, from its sampled instruction pointer (2 = other PPU threads too; default OFF, 1 in Launcher.bat; Windows x64, needs `PS3_HOSTPROF=1`). Not lift-hashed, no relift |
| 85 (applied after 84, all backends) | `ps3recomp-lbp-pmnative2.patch` | both | Two more native SPU job kernels under `PS3_PM_NATIVE=1` with the same `PS3_PM_NATIVE_VERIFY` self-check: noise loop `0x6988` (module 15ab, image 208; AVX2+FMA3) and relaxation loop `0x9780` (module a091, image 229; FMA3). IN `PATCH_HASH` (**relift**). No new knob |
| 86 (applied after 85, all backends) | `ps3recomp-lbp-corebudget.patch` | both | `PS3_CORE_BUDGET=4` (default OFF, 4 in Launcher.bat = the 4-CPU limits on every PC, owner decision; 1 = real CPU count): lock spin, SPU job lanes, 200..999 us sleeps and the `usleep(0)` nap follow that CPU count. No knob: `resv_lock` yields after a bounded spin. Launcher.bat also turns on `PS3_PM_SLOTCACHE` and `PS3_PM_NOWAKE_GUARD` (patch 30). Not lift-hashed, no relift |
| 87 (applied after 86, all backends) | `ps3recomp-lbp-spufastjmp.patch` | both | `PS3_SPU_FASTJMP=1` (default OFF, 1 in Launcher.bat): SPU run exits and interrupt returns reload registers directly instead of going through `RtlUnwind`. x64 Windows only. Not lift-hashed, no relift |
| 88 (applied after 87, all backends) | `ps3recomp-lbp-ecowait.patch` | both | No new knob; changes the 4-CPU limits of `PS3_CORE_BUDGET` (patch 86): 4 SPU job lanes instead of 3, `usleep(0)` nap after 64 polls instead of 256. Not lift-hashed, no relift |
| 89 (applied after 88, all backends) | `ps3recomp-lbp-spuregs.patch` | both | No runtime knob; `LBP_SPU_BLOCK_REGS=0` at build time leaves it out. Merged SPU code (job modules, FMOD mixer and plugins) keeps registers in C locals between labels and calls and drops unused writes. **IN PATCH_HASH, relift** |
| 90 (applied after 89, all backends) | `ps3recomp-lbp-avx2.patch` | both | Build option `PS3RECOMP_X86_AVX2` (default OFF; dist-win.sh sets it from `LBP_AVX2`, default 1): C code for AVX2 + FMA3, SPU fm/fma/fms/fnms inlined. Older CPUs are not supported (owner decision) and there is no check. Not lift-hashed, no relift |
Patches 13-15 are applied inside `if [ "$RSX_BACKEND" = "vulkan" ]`, after
patch 12 (`storefast`). The legacy D3D12 package (`LBP_RSX_BACKEND=d3d12`)
keeps its previous patch list plus `storefast`.

## LittleBigRecomp patches (applied to the LittleBigRecomp copy)

These are applied to the staged `LittleBigRecomp/` copy (not the ps3recomp
snapshot), in this order, after all ps3recomp patches:

| Patch | Purpose |
|---|---|
| `littlebigrecomp-win.patch` | Windows build glue: CMakeLists.txt, `src/port/fn_trace.c`, `tools/relift.sh` adjustments for the cross-build. |
| `littlebigrecomp-win-paths.patch` | Windows packaging glue: CMakeLists.txt changes + adds `src/port/LittleBigRecomp.manifest`. |
| `littlebigrecomp-win-vkcond.patch` | (Vulkan only) CMakeLists.txt conditionals for the Vulkan-only package. |
| `littlebigrecomp-win-spusimd.patch` | (all backends, slot 31) CMakeLists.txt: probed `-msse4.1` on the lifted SPU TUs' `COMPILE_OPTIONS` (Clang/GNU, `check_c_compiler_flag`), keeping `-fno-strict-aliasing -fwrapv -ffp-contract=off`; enables the `spu_helpers.h` SSE4.1 paths in all 76 `SPU_SOURCES` objects (75 under `src/spu_gen` + `runtime/spu/spu_dispatch_mt.c`). Flags only, no lift-hash entry. |
| `littlebigrecomp-win-lsnoprobe.patch` | (all backends, slot 33; applied after `littlebigrecomp-win-spusimd.patch`; slot 32 `spumon` has no LittleBigRecomp half) CMakeLists.txt: option `LBP_SPU_PROBES` (default OFF) appends `SPU_LS_NO_PROBES` to the `COMPILE_DEFINITIONS` of the 76 `SPU_SOURCES` lifted SPU objects (75 under `src/spu_gen` + `runtime/spu/spu_dispatch_mt.c`) via `set_property(APPEND)`, independent of the patch-31 `COMPILE_OPTIONS` block, and defines `SPU_LIFTED_NO_PROBES` on `ps3recomp_runtime` for the startup warning line. Compile definitions only; no lift-hash entry. |
| `littlebigrecomp-win-spufast.patch` | (all backends, slot 35; applied after `littlebigrecomp-win-lsnoprobe.patch`) CMakeLists.txt: appends `/clang:-fno-ms-tls-guards` to `LBP_SPU_COMPILE_OPTIONS` when the compiler frontend variant is MSVC (clang-cl), dropping the on-demand TLS init guard from the 76 `SPU_SOURCES` lifted objects (static-CRT exe; probed lifted `pm_wws`: `__tls_guard` 268->0, `__dyn_tls_on_demand_init` 210->0, `_tls_index` 450->191, `callq` 693->480, object 281,750->252,196 B with `SPU_LS_NO_PROBES` + `SPU_USE_DISPATCH_MT`). Flags only; no lift-hash entry. |
| `littlebigrecomp-win-ppufast.patch` | (all backends, slot 75; applied last) Lifted PPU files: `/clang:-fno-ms-tls-guards`, `PPU_VM_FULL_SPACE` (patch 74), option `LBP_FN_PROBES` (default OFF = `FN_PROBE`/`FN_DUMP_AT` hooks compiled out; `tools/add_fn_trace.py` writes both forms). IN `PATCH_HASH` (**relift**). Described with patch 74. |


Roll back by removing the corresponding `apply_patch "$LBC" ...` lines from
`docker/scripts/container/dist-win.sh`.


## Lift hash vs runtime hash

* `PATCH_HASH` (lift marker, `patch_set_sha256`): patches 1, 2, 3, 6, 7, 11, 12
  and the LittleBigRecomp patches the lifter depends on. Patch 12 is in it
  because it changes `tools/ppu_lifter.py`. Patches 13-15 are not in it.
  They are runtime-only and do not change lifted output. Patch 31
  (`ps3recomp-lbp-spusimd` + `littlebigrecomp-win-spusimd`) is compile-flags/
  header-helper only and does not change lifted output either, so it is in
  neither `PATCH_HASH` nor `VK_PATCH_HASH`: a `LBP_DIST_REUSE=1` lift marker
  stays valid because CMake reconfigures from the patched LBC `CMakeLists.txt`
  and the changed flags/header mtimes rebuild the affected lifted objects
  (also in a persisted `LBP_TMPFS=0` build dir), so the flags take effect
  without a relift.
* `VK_PATCH_HASH` (`build-info.txt`): the Vulkan-only patches 4, 5, 8, 9, 10,
  plus 13, 14 and 15. Patch 11 is in `PATCH_HASH`, not here, because it changes
  the lifted HLE table. Patches 16-22 (Vulkan-only) are also hashed here,
  including 21 (`bisect`) and 22 (`bisecttestfix`); changing 22 changes the
  hash even though it only touches a test script, so a rebuild reports it.
  Patch 24 (`fmodtestfix`) is hashed here for the same reason: tooling only,
  recorded so a rebuild reports it. Patches 23 and 24 are not in `PATCH_HASH`
  (neither can change lifted output, and putting a tooling-only patch in the
  lift key would force a relift for no reason); patch 23 is not in
  `VK_PATCH_HASH` either, as it is off by default. Patch 34 (`fmodlift2`)
  follows the same classification: runtime/tool, not in `PATCH_HASH` or
  `VK_PATCH_HASH`. The non-plugin lifter output is unchanged (old-stack vs
  patched `spu_lifter.py` with the same arguments produces byte-identical
  output for all 23 ELFs; the new emissions are gated on `--plugin-base-rel`).
  Its generated plugin TUs (`src/spu_gen/fmod/*` and `fmod_register.c`) come
  from the lift step (`tools/lbp_fmod_lift.sh`), not from the main relift;
  because the generated registration/helper ABI changed
  (`spu_fmod_register_plugin` takes `code_va`/`sig_fp`/`gate_fp` and plugin
  `heqi` calls the new `spu_fmod_halt_assert`), a developer `LBP_DIST_REUSE=1`
  tree from before patch 34 must relift (`LBP_FORCE_LIFT=1`), while the
  default fresh lift is unaffected.

Patch 44 (`ps3recomp-lbp-vkbatchfast`) is a Vulkan-only runtime/test patch
(no lifter, lifted-output or compile-flag change), so it is in
`VK_PATCH_HASH` but not `PATCH_HASH`: changing it rebuilds the exe without
relifting.

Changing 13-15 therefore rebuilds the exe without relifting; changing 12
relifts.

Patch 33 (`ps3recomp-lbp-lsnoprobe` + `littlebigrecomp-win-lsnoprobe`) is
header gating plus compile definitions only and does not change lifted output
either, so it is in neither `PATCH_HASH` nor `VK_PATCH_HASH`: a
`LBP_DIST_REUSE=1` lift marker stays valid because `dist-win.sh` reconfigures
CMake from the patched LBC `CMakeLists.txt` with an explicit
`-DLBP_SPU_PROBES=ON|OFF`, and the changed `SPU_LS_NO_PROBES` definition /
header mtime rebuilds the lifted SPU objects (also in a persisted
`LBP_TMPFS=0` build dir), so flags/defines take effect without a relift.

Patch 35 (`ps3recomp-lbp-spufast` + `littlebigrecomp-win-spufast`) is runtime/
header code plus compiler flags only and does not change lifted output, so it
is in neither `PATCH_HASH` nor `VK_PATCH_HASH`: a `LBP_DIST_REUSE=1` lift
marker stays valid because CMake reconfigures from the patched LBC
`CMakeLists.txt`, and the changed compile options / changed headers
(`spu_context.h`, `spu_pmwait.h`) rebuild the affected lifted/runtime objects
(also in a persisted `LBP_TMPFS=0` build dir), so the flags take effect without
a relift.

Patch 36 (`ps3recomp-lbp-spufp`) is header-inline only too (no lifter or
lifted-output change and no compile-flag change; the lifted SPU TUs already
get `-msse4.1` from slot 31), so it is in neither `PATCH_HASH` nor
`VK_PATCH_HASH`: a `LBP_DIST_REUSE=1` lift marker stays valid and CMake
rebuilds the affected lifted objects from the changed header mtime (also in a
persisted `LBP_TMPFS=0` build dir).

Patch 40 (`ps3recomp-lbp-spufp2`) is header-inline only too (follow-up to
slot 36 in `runtime/spu/spu_helpers.h`; no lifter or lifted-output change and
no compile-flag change), so it is in neither `PATCH_HASH` nor `VK_PATCH_HASH`:
a `LBP_DIST_REUSE=1` lift marker stays valid and CMake rebuilds the affected
lifted objects from the changed header mtime (also in a persisted
`LBP_TMPFS=0` build dir).

Patch 34 (`ps3recomp-lbp-fmodlift2`) applies after slot 40 (authoritative
order: 33 lsnoprobe -> 35 spufast -> 36 spufp -> 40 spufp2 -> 34 fmodlift2;
patches 36/40 touch only `runtime/spu/spu_helpers.h` + their own tests,
disjoint files).

Patch 38 (`ps3recomp-lbp-negrejoin`) is runtime-only (`spu_interp.c/.h`,
`spu_channels.c`, `spu_fmod_lift.c` + test fixtures) and applies after slot 34
(authoritative order: 33 -> 35 -> 36 -> 40 -> 34 -> 38). It changes no lifter,
lifted-output or compile-flag behaviour, so it is in neither `PATCH_HASH` nor
`VK_PATCH_HASH`: a `LBP_DIST_REUSE=1` lift marker stays valid and the changed
headers/sources rebuild the runtime objects.

Patch 41 (`ps3recomp-lbp-spursarg9`) is runtime-only (no lifter or
lifted-output change, no compile-flag change) and is applied all-backends
after slot 38 `negrejoin` (authoritative order 33 -> 35 -> 36 -> 40 -> 34 -> 38 ->
41 -> 42); it is in neither
`PATCH_HASH` nor `VK_PATCH_HASH`, so a `LBP_DIST_REUSE=1` lift stays valid
and CMake rebuilds only the changed runtime/test objects.
Patch 42 (`ps3recomp-lbp-spuchan`) is runtime-only (`spu_channels.c`,
`spu_dma.h`, `hostprof.c/.h`, `boot_main.cpp` + tests) and applies last, after
slots 38 and 41 (33 -> 35 -> 36 -> 40 -> 34 -> 38 -> 41 -> 42; 38 also edits
`spu_channels.c`; the hunks are disjoint and the patch was regenerated against
the post-38 stack). It changes no lifter, lifted
output, compile flag or lifted-output tooling, so it is in neither
`PATCH_HASH` nor `VK_PATCH_HASH`: a `LBP_DIST_REUSE=1` lift marker stays valid
and the changed headers/sources rebuild the runtime objects.

Patch 43 (`ps3recomp-lbp-metrics`) is runtime diagnostics only (`runtime/diag/
frametime.c/.h` + `tools/test_frametime.py` new; `boot_main.cpp`,
`cellGcmSys.c`, `rsx_vulkan_backend.c`, `runtime/host/host_posix.c`,
`CMakeLists.txt` (test registration only), `tools/test_gcm_map_flags.py`
edited) and applies last on main, after patch 45 `usleepprecise` (final order
`... 39 fmodreplay -> 45 usleepprecise -> 43 metrics`; 44 `vkbatchfast` will
follow). It changes no lifter or
lifted-output tooling and no compile flag, so it is in neither `PATCH_HASH`
nor `VK_PATCH_HASH`: a `LBP_DIST_REUSE=1` lift marker stays valid and CMake
rebuilds the changed runtime sources. All knobs default OFF; the Windows
launcher turns only `PS3_FRAMETIME=1` on.


## Build-time requirements for 15

* The shader ABI hash includes a CMake digest of `rsx_fp_decompiler.[ch]`,
  `rsx_vp_decompiler.[ch]`, `rsx_shader_key.[ch]`, `rsx_shader_spirv.cpp` and
  `rsx_draw_engine.c`. Builds that do not go through CMake get digest 0 for
  this component. The digest is byte-sensitive: a comment-only edit to any of
  those files changes it and invalidates shader caches (checked: a comment edit
  moved the digest `0x28e79552u` -> `0x58328805u` and Ninja re-ran CMake by itself).
  The same sources give the same digest on Linux and in the Windows container.
* Patch 15 adds `docs/SHADER_CACHE.md` to the ps3recomp snapshot. Patch 14
  carries no docs; its design notes live with the NSSub report, not in the stack.

## Lines to add to `docker/scripts/container/dist-win.sh`

Applied as `dist-win-stack.patch` (unified diff against the current file),
plus the later `storefast` wiring. In short:

1. Vulkan preflight: check that the three new patch files exist (and that
   `ps3recomp-lbp-storefast.patch` exists for both backends).
2. After `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-micstub.patch"`,
   `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-storefast.patch"` (all
   backends), then a Vulkan-only block that applies `wposfix`, `vksnap`,
   `shadercache` in that order.
3. `VK_PATCH_HASH` gains those three patch files at the end. `PATCH_HASH`
   gains `storefast` (lift-hashed).

## Verification

See `TEST NOTES` in the NSSub+ report that accompanies this document for the
concrete run results (ctest, unit, host modes, pack, Windows exe, Wine boot).

## Regeneration notes (nssub-patchfix-1, 2026-12-16)

Patches 13-15 in `out/` are the merge-ready versions:

* `ps3recomp-lbp-wposfix.patch` — regenerated as base+11 -> (wposfix + the
  two code review fixes from (local investigation artifacts, untracked)):
  the `rsx->regs[M_SHADER_WINDOW >> 2] = 0x1000u;` RPCS3-reset seed in
  `rsx_dispatch_init` and the `rsx_draw_engine.c` comment de-overclaim.
  `docs/WPOS_FIX.md` (with the six wording corrections) is delivered
  separately as `WPOS_FIX.md`, NOT inside the patch.
* `ps3recomp-lbp-vksnap.patch` — regenerated on base+W as (vksnap + blocker
  B4a): the depthsnap verify block in `runtime/host/host_posix.c` is wrapped
  in `#if HOST_BACKEND_PIXEL_READ` / `#endif` so the null/Metal host build
  (no `host_backend_pixel` declaration) compiles. `docs/VK_SNAPSHOTS.md`
  (with nits N5a/N5b number fixes) is delivered separately.
* `ps3recomp-lbp-shadercache.patch` — the rebase-1 version applies cleanly
  (`git apply --check` RC=0) on the regenerated W+N; unchanged.


## Patch details (v5 additions)

## ps3recomp-lbp-statsv2 (runtime, diagnostics; STATS v2 + [GUEST] fields)

- **File:** `docker/patches/ps3recomp-lbp-statsv2.patch` (9 files: `libs/video/rsx_vulkan_backend.c`, `runtime/host/host_posix.c`, `runtime/host/vk_win_smoke.c`, `runtime/ppu/ppu_loader.cpp`, `runtime/ppu/tests/boot_main.cpp`, `runtime/syscalls/sys_ppu_thread.c|.h`, `runtime/syscalls/sys_timer.c|.h`).
- **Order:** after `asynclog`, before `usleepbackoff` (see `docs/PATCH_STACK.md` apply order).
- **Applies to:** all backends (generic runtime; the Vulkan parts sit in `rsx_vulkan_backend.c`, which is compiled only in Vulkan builds). Not in the lift hash (no lifted code touched).
- **Purpose:**
  - `[STATS]` line (`PS3RECOMP_VK_STATS=1`): appended fields `pres=` (mean present-call ms/frame), `rbms=` (mean gated readback ms/frame), `fp50/fp90/fp99=` (frame-interval percentiles over the window, 512-entry ring; gaps from the existing `vk_now_ms()` clock).
  - `[GUEST]` line (`PS3_GUEST_PROF=1`): `poll=` (usleep calls/s), `pt=` (top-3 poll sites, needs `PS3_POLLTOP`), `sc92/102/130=` (blocked ms per second, QPC clock).
  - Per-thread counter rows (`sys_timer.c`): one plain add per counted event; a row is claimed once per host thread; the 1 Hz reader sums rows. No shared atomic on the hot path. Measured on Linux x86-64 (not Windows): 0.49 ns/call (syscall blocked-time add), 0.49 ns/call (usleep counter).
  - Review fixes: B1 `vk_begin()` moved into the readback branch of `vk_cb_present` (queued snapshot copies were recorded into a CB that `vk_present_window` reset); B2 per-syscall timing limited to lv2 92/102/130/141 with early-out, usleep counter no longer pays the per-site scan (scan needs `PS3_POLLTOP>0`); B3 QPC clock instead of `GetTickCount64`.
  - F1 (review v5-2): each per-thread counter row is one 64-byte cache line (`ps3_trow_t`, `__declspec(align(64))` on MSVC, `__attribute__((aligned(64)))` otherwise). Removes false sharing between poll threads. Verified: sizeof = alignof = 64.
  - F2 (review v5-2): one-time `ps3_log_errf` line when the 256-row table is exhausted (later threads use the shared atomic fallback, still exact). `[GUEST]` prints the claimed-row count as `rows=`. Verified with 300 threads: exact sum, rows=256, one log line.
  - Harness: `host_posix.c` and `vk_win_smoke.c` set `PS3RECOMP_VK_PRESENT_READBACK=1` with overwrite=0, so an explicit `=0` is honoured (gate-off test path).
- **Env knobs:**
  - `PS3_GUEST_PROF=1` (launcher default): enables the [GUEST] sampler; also enables the per-syscall totals for 92/102/130/141 and the usleep counter.
  - `PS3_POLLSTATS=1`: usleep counter only, without the sampler.
  - `PS3_POLLTOP=<s>`: per-site histogram (linear scan of up to 128 entries per usleep call; diagnostic only, NOT default).
  - `PS3_SCBLOCK_PROF=1` (launcher default, pre-existing): windowed [BLOCK]/[BLOCKSUM] prints; now uses QPC (ms-scaled).
  - `PS3RECOMP_VK_STATS=1`, `PS3RECOMP_VK_PRESENT_READBACK=0|1` (readback gate; unset = off in game, harness sets 1 unless set explicitly).
- **Lift hash / Vulkan-only:** runtime only. Not in `PATCH_HASH`. Not in `VK_PATCH_HASH` (applied to all backends).
- **How to disable / roll back:** remove the `apply_patch .../ps3recomp-lbp-statsv2.patch` line AND the `usleepbackoff` line (usleepbackoff's `sys_timer.c` context depends on this patch). Without removing the lines: `PS3_GUEST_PROF` unset and `PS3_SCBLOCK_PROF` unset disables all timing; `PS3RECOMP_VK_STATS` unset disables STATS.
- **Measured cost:** Linux microbench only (see NOTES.md). Windows cost not measured. Owner to measure before enabling by default in new builds (4-core rule).
- **Review state:** conditional pass. Blockers B1-B3 (v5-1) fixed; F1-F2 (v5-2) applied. Unverified on Windows and RTX. Open (owner): measured Windows per-thread CPU before default-on `PS3_GUEST_PROF` (4-core rule). Lavapipe build, ctest 10/10, 14 host modes, CI loop 71/71: see NOTES.md.


## ps3recomp-lbp-usleepbackoff (runtime, shared sys_timer; adaptive usleep backoff)

- **File:** `docker/patches/ps3recomp-lbp-usleepbackoff.patch` (3 files: `runtime/syscalls/sys_timer.c`, `tests/test_usleep_backoff.c` (new), `tools/test_usleep_backoff.py` (new)).
- **Order:** after `statsv2` (its `sys_timer.c` hunks depend on statsv2's context). `dist-win.sh` line after the statsv2 line.
- **Applies to:** all backends (`sys_timer.c` is generic). Not in the lift hash.
- **Purpose:** a tight `sys_timer_usleep` poll (request <= 100 us, gap <= 300 us, 16 consecutive calls) escalates its real sleep from the request toward a cap. The aim is to cut host CPU burned by engine poll threads (poll report: 1e5 to 6e6 usleep calls/s). Per-thread TLS state machine; any non-poll sys_timer call or a gap resets it.
- **Default: OFF in the runtime.** `PS3_USLEEP_BACKOFF_US` unset or empty = 0 = exact old behaviour. The owner's launcher sets `PS3_USLEEP_BACKOFF_US=20` (see `launcher-snippet.bat`).
- **Env knobs:**
  - `PS3_USLEEP_BACKOFF_US=<cap us>`: unset/empty = 0 (off). Recommended on-value **20** (`UB_DEFAULT_CAP_US`, the launcher value). Clamped to 1 s.
  - Test/owner A/B: `PS3_USLEEP_BACKOFF_US=0` vs `20` vs `50` (see NOTES.md, protocol).
- **Guest timeout stretch (bound):** guest timeout loops count NOMINAL microseconds. The per-call real sleep is bounded by `min(cap, 5 * requested)`, so the REQUESTED real sleep is <= 5x and never shorter. Wall-clock is different: OS timer slack adds ~50 us to every nanosleep on Linux (measured, NOTES.md), so a 10 us request takes ~63 us wall even without the patch. With cap 20 an escalated 10 us poll sleeps 20 us requested, ~72 us wall (measured on this host). The wall-clock stretch is therefore a host-timer property, not 5x. Unit test T10 checks the requested bound only.
- **Windows spin tail (review U3):** `sleep_spin_qpc` has no `SwitchToThread()`; re-reads QPC every iteration. `sleep_yield_until` (beyond the 50 us spin budget) is unchanged from BASE17 (pre-existing, separate owner item).
- **Windows latency (review U2):** escalated sleeps take the waitable-timer / `Sleep` path. Wake latency at 20 and 50 us on Windows is NOT measured. The owner's A/B protocol (NOTES.md) must run before the 20 launcher default is trusted.
- **How to disable / roll back:** `PS3_USLEEP_BACKOFF_US=0` (or unset in the launcher; no rebuild). To remove the patch: delete its `apply_patch` line (statsv2 stays valid alone).
- **Review state:** conditional pass. F1-F4 of review v5-2 applied (F3: cap 20; F4: runtime default off). Unverified on Windows and RTX.


## ps3recomp-lbp-usleepyield (runtime, shared sys_timer; usleep(0) as a scheduler yield + request histogram)

- **File:** `docker/patches/ps3recomp-lbp-usleepyield.patch` (1 file: `runtime/syscalls/sys_timer.c`, 4 hunks).
- **Order:** after `usleepbackoff` (its hunks sit on the backoff context in `sys_timer.c`). `dist-win.sh` line right after the `usleepbackoff` line; added to the same preflight `for _p` loop and to the `make patch-check` sentinel list. No patch applied after it touches `sys_timer.c`.
- **Applies to:** all backends (`sys_timer.c` is generic runtime code). Runtime-only: NOT in the lift `PATCH_HASH`, no relift needed. Portable: the yield is a guarded seam (`SwitchToThread()` under `#ifdef _WIN32`, `sched_yield()` elsewhere) with no Win32-only behaviour.
- **Purpose:** real LV2 treats `sys_timer_usleep(0)` as a scheduler yield; this runtime returned immediately for `usec == 0`, so a guest that busy-polls with `usleep(0)` keeps the host core for itself. Four owner logs show ~5e6 syscall-141 calls/s at 0.2-0.4 us each (1 to 1.7 of the 4-core budget), and the starved threads are the producers that hold the frame. With the knob on, a zero-argument call yields the core; after `U0_YIELD_STREAK_N` (2000) consecutive `usec == 0` calls on the same host thread with no other syscall-141 argument between, it takes one bounded `U0_STREAK_SLEEP_US` (50 us) real sleep through the existing blocking sleep helpers — a yield only hands the core to a *ready* sibling, so on a loaded 4-core host full of pollers the nap is what guarantees progress. No spin, no poll loop.
- **Default: OFF in the runtime.** Both knobs unset/empty/`0` = byte-identical old behaviour (return at once, no counters, no clock read, no state touched). The Windows launcher enables both (`PS3_USLEEP0_YIELD=1`, `PS3_USLEEP_HIST=1`).
- **Env knobs:**
  - `PS3_USLEEP0_YIELD=1`: host yield for `usec == 0` + the streak nap. Constants `U0_YIELD_STREAK_N` = 2000 calls, `U0_STREAK_SLEEP_US` = 50 us. State is per host thread (TLS) because syscall 141 is called from several guest threads; a non-zero argument breaks the streak; `ub_reset()` still runs, so `usleepbackoff` behaves exactly as before.
  - `PS3_USLEEP_HIST=1`: count calls by requested usec bucket `{0, 1-9, 10, 11-99, 100-999, >=1000}` plus `yield0` (the calls that ran a host yield), and print per-second deltas:
    `[USLEEP] b0=N b1_9=N b10=N b11_99=N b100_999=N b1000p=N yield0=N`
    Counters are relaxed atomics (diagnostic; a lost increment under a race cannot change the shape of a histogram fed by millions of calls/s). Printed from the 1-second hook inside `sys_timer_usleep` — the same place `[POLLTOP]` prints from. The `[GUEST]` 1 Hz line lives in `runtime/ppu/tests/boot_main.cpp` and is gated by `PS3_GUEST_PROF`, so this knob does not depend on it and works on every backend/platform. To keep the hot path cheap the window is tested at most once per `UH_CLOCK_CHECK_CALLS` (4096) calls, so the line lands within a few ms of the second boundary; one printer wins each window. A second with no usleep call prints nothing.
- **Cost:** measured on this Linux host with a scratch harness (not committed): off = 7.5 ns per call (old immediate return); on = ~575 ns per call because `sched_yield()` is a syscall, plus ~50-60 us wall per streak nap. That extra cost is the price of handing the core to a ready sibling; the Windows `SwitchToThread()` cost is NOT measured. The knobs are off in the runtime and only paid when a build sets them.
- **How to disable / roll back:** `PS3_USLEEP0_YIELD=0` and `PS3_USLEEP_HIST=0` in the launcher (no rebuild). To remove the patch: delete its `apply_patch` line, its entry in the preflight loop, and the `PS3_USLEEP0_YIELD` sentinel line in `docker/scripts/patchstack-lib.sh`; `usleepbackoff` stays valid alone.
- **Review state:** reviewed by NSBuild mechanically (patch applies to the pinned `origin/lbp` snapshot through `make patch-check`, `bash -n` clean, markers present in the patched `sys_timer.c`). Behaviour checked on Linux with a scratch harness (6 checks, PASS). NOT measured on Windows or on the RTX 4070 SUPER run.


## ps3recomp-lbp-bisect (runtime, vulkan diagnostics; pipeline-bisect cuts + STATS fields)

- **File:** `docker/patches/ps3recomp-lbp-bisect.patch` (7 files: `libs/video/rsx_bisect.c` (new), `libs/video/tests/test_rsx_bisect.c` (new), `libs/video/rsx_draw_engine.c|.h`, `libs/video/rsx_vulkan_backend.c`, `libs/video/cellGcmSys.c`, `CMakeLists.txt`).
- **Order:** after `usleepbackoff` and `usleepyield`, applied inside the `RSX_BACKEND=vulkan` guard in `dist-win.sh` (last in the Vulkan list; counted in `VK_PATCH_HASH`, NOT in the lift `PATCH_HASH` — runtime-only).
- **Applies to:** Vulkan backend only (the cut sites and the STATS line it extends are Vulkan-path code). Not in the lift hash; no relift needed.
- **Purpose:** bisect the ~65–75 ms/frame bottleneck on the owner's RTX 4070 SUPER by cutting the RSX pipeline at one stage at a time while the game keeps running, and measure where the time goes with new per-window STATS fields.
- **Env knobs:**
  - `PS3RECOMP_BISECT=<comma list>`: parsed once per process (unset/empty => one cached int test per check, behaviour byte-identical to pre-patch). Tokens: `skipdraw` (backend counts draws but records no `vkCmdDraw*`; state tracking, counters and render-pass structure kept), `skiptex` (host texture uploads skipped in `vk_eng_upload_region`, bookkeeping kept), `skipengine` (shared draw engine consumes RSX draw commands but does no translate/submit — the earliest cut; clears still run, so the frame reaches the backend as clears + surface management). Unknown tokens ignored, whitespace tolerated, case-sensitive.
  - `PS3RECOMP_VK_STATS=1` (existing knob) additionally prints `eng=`/`vrec=`/`drain=` ms/window at the END of the `[RSX vulkan][STATS]` line (after `fp99=`): `eng=` = draw-engine draw/clear handling on the ticker thread (includes `vrec=`), `vrec=` = Vulkan draw recording inside the backend, `drain=` = whole FIFO drain. By construction drain >= eng >= vrec; eng−vrec = the engine's own CPU. See `docs/VK_STATS.md`.
- **Timing cost:** per-draw clock pairs measured at ~22.5 ns (Linux, 200k iters); ~140 draws/frame ⇒ ~3.5 µs/frame vs a 65 ms frame. No sampling needed; timing is gated by `PS3RECOMP_VK_STATS` and is zero-cost when unset (cached env check).
- **CMake note:** `libs/video/rsx_bisect.c` is picked up by the existing `file(GLOB_RECURSE HLE_SOURCES)`; the new `test_rsx_bisect` target (ctest name `rsx_bisect`) needs a FRESH cmake configure after applying the patch (old configure will not glob the new file). The unit test exercises the parser with no GPU, so it runs under `make linux-vk-test` ctest even though the container does not forward arbitrary env.
- **How to disable / roll back:** `PS3RECOMP_BISECT` unset = off (no behaviour change); `PS3RECOMP_VK_STATS` unset = new STATS fields print 0 and drain timing is not armed. To remove the patch: delete its `apply_patch` line and its entry in the Vulkan preflight loop and from `VK_PATCH_HASH` (nothing depends on it).
- **Review state:** unreviewed. Native checks: parser unit test compiled and PASSing (`cc -std=gnu17 -Wall -Wextra`), `rsx_draw_engine.c`/`cellGcmSys.c` compile clean, patch applies in full stack order. Container linux-vk build + ctest pending (see MR.md); unverified on Windows and RTX.
- **Test-compile dependency:** `tools/test_rsx_immediate_vertices.py` compiles `rsx_draw_engine.c` by itself, so it needs `libs/video/rsx_bisect.c` in its source list (patch 22). Rolling back 21 alone makes that CI test fail to compile (`rsx_bisect.c` no longer in the tree): remove patch 22 with it, or keep both.


## ps3recomp-lbp-bisecttestfix (tooling only; CI link fix for patch 21)

- **File:** `docker/patches/ps3recomp-lbp-bisecttestfix.patch` (1 file: `tools/test_rsx_immediate_vertices.py`, 1 hunk).
- **Order:** right after `bisect`, inside the same `RSX_BACKEND=vulkan` guard in `dist-win.sh`. The hunk is written against the state the earlier patches produce (`logfix` adds `runtime/ps3_log.c` to the compile line, `shadercache` adds `rsx_shader_key.c` to the source list), so it must stay after both.
- **Applies to:** Vulkan-only, because it depends on patch 21 being applied (the `rsx_bisect_on()` call in `rsx_draw_engine.c`). Tooling only: no runtime code, no lifted output; not in `PATCH_HASH`, recorded in `VK_PATCH_HASH`.
- **Problem it fixes:** `make ci-tests` was 68 pass / 0 fail / 3 skip before patch 21, then 67 pass / 1 fail / 3 skip: `tools/test_rsx_immediate_vertices.py` links `test_rsx_draw_engine.c + rsx_draw_engine.c + ...` as a standalone binary, and the engine now calls `rsx_bisect_on()`, which is defined only in `libs/video/rsx_bisect.c`. The runtime itself was never affected (`libs/video/*.c` is globbed into `ps3recomp_runtime`, so the exe links). Symptom: `undefined reference to 'rsx_bisect_on'` at link time.
- **Fix:** add `rsx_bisect.c` to the script's `sources` list plus a comment saying why. Behaviour of the test is unchanged: with `PS3RECOMP_BISECT` unset the parser resolves to mask 0, so every `rsx_bisect_on()` check in the engine returns 0 during the test.
- **Scope check (other tests):** `grep -rn "rsx_draw_engine.c"` in the patched tree finds `tools/test_rsx_immediate_vertices.py` as the only script that compiles the engine standalone. The `libs/video/tests/*.c` harnesses that `#include "rsx_draw_engine.c"` (`test_color_feedback_engine.c`, `test_snapshot_engine.c`, `test_shadow_engine.c`, `test_depth24_rounding.c`, `test_fp_export_cache.c`, `test_rsx_framebuffer_srgb.c`, `test_rsx_texture_gamma.c`, `test_color_feedback_metal.m`) are excluded from the CMake build (`file(GLOB_RECURSE)` + `list(FILTER ... EXCLUDE "/tests/")`) and are not run by `make ci-tests`, so they need no change; if they are ever built standalone they need the same source added.
- **Sentinel:** added to `docker/scripts/patchstack-lib.sh` as `rsx_bisect.c:tools/test_rsx_immediate_vertices.py` (the marker exists only when this patch landed).
- **How to disable / roll back:** delete the `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-bisecttestfix.patch"` line, its entry in `VK_PATCH_HASH`, the sentinel line, and this entry — i.e. roll back patch 21 and 22 together. No env knob: the fix is not a behaviour switch.
- **Review state:** reviewed mechanically (patch applies in stack order through `make patch-check`, `bash -n` clean, sentinel PASS). Checks run on Linux: the single fixture `tools/test_rsx_immediate_vertices.py` FAILed before the patch (undefined reference `rsx_bisect_on`), PASS after (158 checks, 0 FAIL); full `make ci-tests` back to `68 pass / 0 fail / 3 skip` (71 total). NOT run on Windows (`os.name == "nt"` => the test skips there by design).


## ps3recomp-lbp-fmodlift (patch 23; runtime, shared SPU dispatch; opt-in FMOD plugin lift path)

Adds `runtime/spu/spu_fmod_lift.c` + `runtime/spu/spu_fmod_lift.h` and four hooks in
`runtime/spu/spu_channels.c` (include, `spu_lifted_lookup`, `spu_indirect_branch`,
`spu_overlay_note_get`). Off unless `PS3_FMOD_LIFT=1` (`ps3_env_flag_on`, so `PS3_FMOD_LIFT=0`
means off exactly like every other knob): every hook is one cached-int test, so a build
without the knob behaves exactly as before. The `spu_lifted_lookup` hook is LAST, after the
existing ownership order (resident code slots, resident overlay, own image id): byte equality
of a code region cannot identify which program is resident there, so a plugin must not win
over a resident owner. The taskset-syscall special case at LS 0xA70 is checked before the
lookup order, so that path is unchanged.

Why it is needed: LBP's FMOD mixer SPU (image 4 in the logs) streams each DSP plugin
ELF into local store and applies the SCE `.fixup` itself, so the base a plugin runs at
is chosen at load time. The lifter bakes absolute local-store addresses into the
generated functions (`spu_ila` targets, `spu_ls_read` offsets), so lifting at base 0 --
what `relift_spu.sh` does -- can never serve a plugin that lands in the DSP region
(LS 0x25000-0x36000 on this disc), which is why every DSP plugin still runs on the
interpreter (`SPU_INTERP_UNLIFTED`). Two things are missing: the mixer context's
`image_id` is the mixer's own, so a lookup at a plugin address misses; and the lift
must be done at the base the game uses.

The gate (the safety part): a plugin's lifted functions are refused unless the bytes
now in local store at the base the plugin was lifted at hash (FNV-1a-64, the same
function as `spu_workload_fingerprint`) to the hash of the bytes that were lifted. A
plugin loaded at a different base, or whose bytes were patched after the copy, fails
the gate and stays on the interpreter, so a lookup can never serve a function from a
different program (issue #59 class). Re-evaluated when a GET writes inside a plugin
region; the per-instruction cost is the cached state test.

Two rules the first run with the knob on showed to be necessary (stalled at t=10 s; finding
`FMODLIFT-1`, full write-up in the worker's scratch `HANG_ANALYSIS.md`, to be moved to
`docs/DISCREPANCIES.md` when that file is created):

* a plugin is served only after a **full-region load confirmed its base**
  (`PS3_FMOD_LIFT_CONFIRM`, default 1). Byte equality proves bytes, not which program
  staged them, not its data segment, and not the `.fixup` state; a partial write can leave
  a region byte-equal by chance while a different program owns it. On the stall run the one
  plugin served by the lift had no "base confirmed" line -- it was accepted from a cached
  hash decision, which is exactly the case this rule closes.
* image ids below 64 are the runtime's own namespace and are refused at registration. Two of
  them carry runtime-side semantics that are not in the plugin's bytes:
  `SPU_RESOLVER_ONLY_IMAGE_ID` (23) needs the full resolver's r4 fixup, and image 22 is the CRI
  task runner whose taskset syscall is serviced by `spu_spurs_taskset_syscall`
  (`spu_channels.c`); the exit decode that signals a task completion only runs when *no* lifted
  function is found. `spu_lookup` keys on (address, id) only, so a plugin sharing an id with a
  runtime image cannot be told apart from it (issue #59 class). `tools/lbp_fmod_bases.py` now
  numbers plugins with `FMOD_ID_BASE = 64`, so `spu_0022_at_00830B00` registers as 86 instead of
  23; with that change, the stall run would have served zero lifted dispatches.
* recorded regions can overlap (`plugin_at()` takes the first registration), so a dispatch in an
  overlap is attributed ambiguously; the overlap is printed once at registration.

The semantic difference itself is not fixed by these gates. Proposal for a shared-runtime patch
(not applied here, needs review; this environment cannot run the game): when a `stop` is reached
inside a region owned by a gated plugin, decode it as a task completion -- signal the task's event
flag -- instead of only setting `SPU_STATUS_STOPPED_BY_STOP` (`spu_stop()` sets status and returns
and signals nothing), and make the id-keyed taskset behaviour depend on the registry entry rather
than on a hard-coded image number. Until that exists the confirm-required rule is the safe
behaviour and the lift stays a performance experiment.

Bisect knobs, all read once and cached, all empty/off by default:
`PS3_FMOD_LIFT_ONLY=<ids>` (allowlist of image ids the lift may serve),
`PS3_FMOD_LIFT_MAX=<N>` (serve at most N lifted dispatches, then the interpreter takes every
plugin dispatch), `PS3_FMOD_LIFT_CONFIRM=<0|1>`, and `PS3_FMOD_LIFT_HEARTBEAT=<sec>` (print the
counters even when nothing moved, plus the last PC the lift served and the last PC that went to
the interpreter, capped at 30 lines). They exist so a stall can be attributed to one plugin and
bisected without a rebuild.

Counters, per second (`[FMODLIFT] lifted=N interp=N`, deltas): dispatches in a plugin
region served by lifted code vs handed to the interpreter. A plugin whose gate fails
can only ever show up in `interp`, so the line is how a recorded base is confirmed or
falsified on a real run. Per-plugin gate decisions and any base mismatch are printed
once. Counters and the per-plugin state/seen marks are `__atomic_*` (RELAXED) because SPU
dispatch runs on several host workers on the 4-core target; the print itself is not locked,
which is acceptable for a per-second diagnostic line.

Per-second window (`mono_ns()`), portable: QueryPerformanceCounter with a cached frequency
under `#ifdef _WIN32` (`<windows.h>` included only there), same shape as `ub_now_us()` in
`runtime/syscalls/sys_timer.c` -- seconds plus remainder so multiplying by 1e9 cannot
overflow a 64-bit tick count; `clock_gettime(CLOCK_MONOTONIC)` with `<time.h>` elsewhere.
The first version used `clock_gettime` unguarded and failed a real clang-cl build
(`call to undeclared function 'clock_gettime'`, `undeclared identifier 'CLOCK_MONOTONIC'`);
the file and hooks were then read through for other POSIX-only calls (`unistd.h`,
`ssize_t`, `strcasecmp`, `pthread`, non-atomic counter races) and none remain.

Status of the bases (`tools/lbp_fmod_bases.py`): measured from runtime LS dumps in
`logs/` (the interpreter's per-miss diagnostic), matched against the recovered ELFs
through the ELF32 *program headers* (the section-header fields on these ELFs are
scrambled). Eight plugins have bases; only four have two or more agreeing probes. The
ranges those bases imply overlap inside a single run (`spu_0022` at 0x25180 spans
0x25200-0x26FD0 while a `spu_0015` probe at 0x25428 puts it at 0x25360), so a base is
a load-time choice, not a game constant: **the bases are unproven until the gate
confirms them on a run**, and 15 plugins have no runtime evidence at all. Nothing in
this patch depends on a base being right -- a wrong base costs performance, never
correctness.

How to update the table: `python3 tools/lbp_fmod_bases.py` prints the evidence table
and the per-plugin gate hash; `--machine` feeds `tools/lbp_fmod_lift.sh` (run after
`relift_spu.sh` in the lift stage, called by `dist-win.sh`), which re-lifts each plugin
at its recorded base and emits `src/spu_gen/fmod_register.c`. The tool prints addresses,
sizes and hashes only, never game bytes.

Disable / roll back: unset `PS3_FMOD_LIFT` (the default). To remove the change entirely,
drop the `apply_patch ... ps3recomp-lbp-fmodlift.patch` line in `dist-win.sh` and the
`lbp_fmod_lift.sh` call in the lift block; nothing else in the stack depends on it.
Not in `PATCH_HASH` or `VK_PATCH_HASH` (runtime-only, changes no lifted output).

Test: `tools/fmod_gate_test.c` (`make fmod-gate-test`) is a synthetic gate test with
no game data: it drives the gate directly and checks the safety property -- byte-equal
with no confirmed base is refused while `PS3_FMOD_LIFT_CONFIRM` is on and served when it is
off, a partial write invalidates the cached verdict, bytes identical to the lifted bytes at a
confirmed base are accepted, the same bytes at a different base are not served, an id in the
runtime's own namespace (< 64) is refused at registration even when its bytes match, the
allowlist and the cap are honoured, each bisect knob is read once and cached (the accessors match
the environment), and the hooks are inert when the knob is off. The test keeps its own model of
each plugin's state, so the expectations come from what the test did rather than from reading the
code. The runner runs it in seven passes (knob unset, knob `0`, knob `1`, `+ONLY=65`, `+MAX=1`,
`+CONFIRM=0`, `+HEARTBEAT=5`): 47 checks, 47 pass, 0 fail (2026-12-17; 8 checks over three passes
in round 1).

Review state: unreviewed (NSSubMono, 2026-12-17; round 2 adds the last hook order, the
confirmed-base rule, the reserved taskset image id, the bisect knobs and the per-second
last-served-PC line). Verified: `make patch-check` PASS
(patch 23 applies in stack order; the pre-existing `makefile-dist-win.patch` WARN is
unrelated), `clang -fsyntax-only -Wall -Wextra` on the new TU and on `spu_channels.c`
(5 warnings, all pre-existing in `spu_dma.h`), `bash -n` on the lift step and the test
runner, `make fmod-gate-test` 47 checks / 0 fail over seven passes (round 2; 8 checks over
three passes in round 1), a
`clang --target=x86_64-pc-windows-msvc -fsyntax-only -Wall -Wextra` check of the new TU and
of `spu_channels.c` against the xwin MSVC/SDK headers (clean for this patch; the only
warnings are pre-existing, plus the project-wide `getenv` deprecation in `spu_context.h`; the
include set needs `xwin sdk/include/shared` as well as `ucrt` and `um`, because
`winapifamily.h` lives there — the round-1 check missed it), a `python3 ast.parse` of
`tools/lbp_fmod_bases.py` plus a `--machine` run (ids 65, 69, 70, 71, 72, 79, 85, 86), and a dry
run of the lift step over the
recovered ELFs (8 plugins re-lifted at their recorded bases; the emitted
`fmod_register.c` and a generated TU compile cleanly with clang). NOT run: a real game
run, so no gate decision has ever been made on the bytes the game really loads and no
`[FMODLIFT]` line has been produced by the game.


## ps3recomp-lbp-fmodtestfix (tooling only; CI link fix for patch 23)

- **File:** `docker/patches/ps3recomp-lbp-fmodtestfix.patch` (6 files, 6 hunks: five
  `tools/test_*.py` SPU fixtures and `tests/bench/spu/run_spu_bench.sh`).
- **Order:** right after `fmodlift` (23), in the base stack for both backends. The hunks are
  written against the state the earlier patches produce (`logfix` adds `runtime/ps3_log.c` to
  these compile lines), so it must stay after `logfix` and after 23.
- **Applies to:** both backends. Tooling only: no runtime code, no lifted output. Not in
  `PATCH_HASH` (it cannot change lifted output), recorded in `VK_PATCH_HASH` the same way
  patch 22 is, so a rebuild reports it.
- **Problem it fixes:** after patch 23 `make ci-tests` was 63 pass / 5 fail / 3 skip. These
  fixtures compile `runtime/spu/spu_channels.c` as a standalone binary from a hand-written
  source list, and `spu_channels.c` now calls the gate hooks, which are defined only in
  `runtime/spu/spu_fmod_lift.c` — a file no fixture knew about. Symptom: `undefined reference
  to 'spu_fmod_resolve'`, `'spu_fmod_note_get'`, `'spu_fmod_count_interp'` at link time. The
  exe was never affected (`runtime/*.c` is globbed into `ps3recomp_runtime`). Failing:
  `test_spu_context_registries.py`, `test_spu_interpreter_handoff.py`,
  `test_spu_machine_status.py`, `test_spurs_scheduler.py`, `test_spu_sdcrz.py`.
- **Fix:** add `spu_fmod_lift.c` to each fixture's list plus a comment saying why. Test
  behaviour is unchanged: none of the fixtures call the hooks, and the gate prints nothing
  unless `PS3_FMOD_LIFT=1` is in the environment.
- **Symbol check:** `spu_fmod_lift.c` needs only `spu_workload_fingerprint()` (in
  `spu_workload.c`, already in every fixture list), `ps3_env_flag_on()` (static inline in
  `runtime/ps3_log.h`) and its own `static mono_ns()`, so nothing else had to be added. This
  differs from `tools/fmod_gate_test.c`, which links with unresolved symbols ignored because
  it does not compile `spu_channels.c` at all.
- **Scope check (other places that compile `spu_channels.c`):** `grep -rn "spu_channels.c"` in
  the patched tree finds only the five fixtures above plus `tests/bench/spu/run_spu_bench.sh`
  (also fixed here, so the SPU bench still links). `tools/test_spu_smc_lqa_stqa.py` reads the
  file as text and compiles nothing; `tools/spu_lifter.py` only mentions it in generated
  comments; `CMakeLists.txt` has no test target that compiles `spu_channels.c` on its own. The
  `runtime/spu/tests/*.c` fixtures that `#include "../spu_channels.c"` are built through these
  same lists, so they need no change.
- **Sentinel:** added to `docker/scripts/patchstack-lib.sh` as
  `spu_fmod_lift.c:tools/test_spu_interpreter_handoff.py` (the marker exists only when this
  patch landed).
- **How to disable / roll back:** delete the `apply_patch "$PS3"
  "$PATCHES/ps3recomp-lbp-fmodtestfix.patch"` line, its entry in `VK_PATCH_HASH`, the sentinel
  line and this entry — or `git revert -m 1 <merge commit>`. No env knob: the fix is not a
  behaviour switch. Rolling back alone makes `make ci-tests` fail again if patch 23 stays.
- **Review state:** unreviewed (NSSubMono, 2026-12-17). Verified: `make patch-check` PASS from a
  fresh tree (24 patches, documentation complete, sentinels including the new one); the five
  fixtures run individually in the patched tree, all PASS; full `make ci-tests` back to
  **68 pass / 0 fail / 3 skip** (71 total, 2026-12-17); `bash -n` clean on
  `docker/scripts/patchstack-lib.sh`, `docker/scripts/container/dist-win.sh` and on the patched
  `tests/bench/spu/run_spu_bench.sh`; `python3 ast.parse` on the five fixtures. NOT run: the SPU
  bench itself (needs a lift), no Windows run (these fixtures skip on `os.name == "nt"` by
  design).


## ps3recomp-lbp-diagcounters (patch 25; runtime, diagnostics; `[PACE]` + `[THREADS]` + `[SPUJOBS]` + wait-object probe)

- **File:** `docker/patches/ps3recomp-lbp-diagcounters.patch` (new files `runtime/diag/pace_stats.[ch]`, `runtime/platform/ps3_thread_prof.[ch]`, `runtime/spu/spu_job_prof.[ch]`; hooks in `libs/video/cellGcmSys.c`, `runtime/syscalls/sys_event.c`, `runtime/syscalls/sys_timer.c|.h`, `runtime/syscalls/sys_ppu_thread.c`, `runtime/ppu/tests/boot_main.cpp`, `runtime/spu/spu_channels.c`, `runtime/spu/spu_workload.c`, `runtime/spu/spu_interp.c`, `libs/spurs/cellSpurs.c`, `runtime/syscalls/lv2_register.c`, `runtime/spu/spu_raw.c`, `libs/audio/cellAudio.c`; fixture source lists in `tools/test_*.py`, `tests/sync_stress/CMakeLists.txt`, `tests/test_spu_fnms_zero_extended.py` and `tests/bench/spu/run_spu_bench.sh`).
- **Order:** after `fmodtestfix` (24), in the base stack for both backends. Base preflight `for _p` loop entry added in `docker/scripts/container/dist-win.sh`.
- **Applies to:** all backends (generic runtime). Runtime-only, pure diagnostic: NOT in the lift `PATCH_HASH`; not in `VK_PATCH_HASH` either (same as `usleepyield`/`fmodlift`), no relift needed. Portable: QPC under `#ifdef _WIN32` with `clock_gettime(CLOCK_MONOTONIC)` elsewhere, thread handles/times via the existing `runtime/platform/win32_compat` seam (`DuplicateHandle`/`GetThreadTimes`/`GetCurrentThreadId`), no new host APIs, no new host thread (the existing 1 Hz `guest_prof_thread` prints), no locks on the hot paths or in the printer, no spin loops.
- **Purpose:** the owner's sparse ~15 fps runs had no measurement for beat/flip pacing, per-thread CPU vs blocked time, or SPU job cost. With the knobs on, one line each per second on stderr:
  - `[PACE] t=.. beats/s= tickvbl/s= flips_hle/s= flips_queued/s= flips_drained/s= flip_done/s= pump/s= pump_vbl/s= pump_flip/s= pend_overwrite/s= setwaitflip/s= setwaitflip_avg_ms= setwaitflip_max_ms= waitflip_done/s= waitflip_forced/s= flipstatus_polls/s= flipstatus_done/s= flipstatus_wait/s= resetflip/s= vblankcount_polls/s= present/s= frames/s= evq_recv/s= evq_tmo/s= evq_q<id>=<recv>/<tmo>...` (deltas over the 1 s window; `setwaitflip_max_ms` is the window maximum; `evq_q` tokens only for queues active in the window). Flip counters partition the flip path so ~1 flip per frame is readable: **`flips_hle`** = direct HLE flip requests that never went through the FIFO (`cellGcmSetFlipCommand`/`cellGcmSetFlip*` wrappers, and `_cellGcmSetFlipCommand`'s fallback when it cannot write a FIFO marker); **`flips_queued`** = FIFO flip markers queued by `_cellGcmSetFlipCommand` (`gcm_flip_request(..., in_fifo=1)` at queue time); **`flips_drained`** = FIFO flip words the RSX walker executed (`GCM_FLIP_MARKER`, the raw libgcm `0xFEAD` word, and the `0xE920/0xE924` driver-method flip). Each flip is counted once per stage, never twice: LBP's main import flip path shows `flips_queued ≈ flips_drained ≈ flip_done ≈ frames` (~1/frame) with `flips_hle ≈ 0`; a statically-linked libgcm flip shows `flips_drained ≈ frames` with `flips_queued = flips_hle = 0`; a direct HLE flip shows `flips_hle ≈ frames` with the FIFO counters 0.
  - `[THREADS] t=.. win=..ms cpu_total=..% rows=..` + one line per live registered/guest thread (<= 32): `[THREADS] <name> tid=<n|-> htid=0x.. cpu=<..%|-> wait=<..%|-> blocked=<..>ms/s poll=<..>/s in=<sys:N|hle:<name>|-> cur=<0xXXXXXXXX|->`. `cpu%`/`wait%` come from `GetThreadTimes` on a duplicated handle claimed once per host thread (main tid=1 included via `ppu_thread_register_main`; `cpu=-` when the seam has no clock/handle); `blocked`/`poll` come from the per-thread `trow` rows tagged with the host thread id in `sys_timer.c`; `in=` from `g_sc_inflight`/`g_hle_inflight`; `cur=` from the guest PC breadcrumb.
  - `[SPUJOBS] t=.. img=<id> kind=<PM|JOB|THREAD> runs=<N>/s avg_ms=.. max_ms=.. busy_ms/s=.. stage_ms/s=.. active_max=.. interp_entries/s=.. interp_steps/s=..` (one per image active in the window) + `[SPUJOBS] t=.. walkers_started/s=.. walkers_live_max=.. guard_waits/s=.. evf_waits/s=.. evf_wait_ms/s=.. pm_admits/s=.. pm_busy_max=.. queue_depth_max=.. async_disp/s=.. async_spawn/s=..`. `runs`/`avg_ms`/`busy_ms/s`/`stage_ms/s`/`interp_*` are window deltas; `max_ms` is the largest single run **since boot** (cumulative), not a window max; `active_max` and the summary `walkers_live_max`/`pm_busy_max`/`queue_depth_max` are per-window maxima consumed by the read. `walkers_started` is counted on the walker thread itself (`jc_thread` after the claim) so a short chain that finishes immediately can never make `walkers_live` underflow; `walker_ended` also saturates at 0 defensively. `pm_busy` is accounted from the entry-time `policy_mode` pinned for the whole run.
  - `PS3_WAIT_OBJ=0037E994` / `0037E9F4`: the existing `[wait-obj]` dump gains a nested `[wait-obj] nested` line (`entry={u16,u32}` at r31, `obj=[u32]`, base, the 7 u16 counters and their min; at most once per 4096 matches) and a `[wait-obj-delta]` line every ~50 ms with the 7-u16 delta for the same object.
  - `ppu_prof_stamp`: `if (!lr) return;` before both writes, so a dispatch entered from runtime code no longer erases the guest PC breadcrumb (the main thread's row returns to `[gprof]`/`[THREADS]`).
- **Env knobs (runtime default OFF; all off = byte-identical old output):**
  - `PS3_PACE_STATS=1`: pace counters + `[PACE]` line.
  - `PS3_THREAD_PROF=1`: thread registry + `[THREADS]` lines.
  - `PS3_SPUJOB_PROF=1`: SPU job/workload counters + `[SPUJOBS]` lines.
  - **Launcher (`docker/dist-win/LittleBigRecomp.bat`) sets all three =1** via `if not defined`, so `set X=0` before launching turns one off. The same block documents `PS3_WAIT_OBJ=0037E994|0037E9F4`. The existing `guest_prof_thread` is created when any of the four (`PS3_GUEST_PROF` + the three above) is on; the old `[GUEST]`/`[gprof]` output is printed only when `PS3_GUEST_PROF` is on.
- **Cost / 4-core:** off = one cached int test per hook (no clock, no atomics); on = relaxed atomics on the hooked sites (flip/pump/event-queue are per-frame or per-poll, not per-instruction), one `GetThreadTimes` per registered thread per second, no new host threads, no spin loops; when only the 1 Hz printers are enabled the reporter blocks until the next 1 s window boundary instead of sampling every 5 ms. No runtime lock is held while printing; on POSIX hosts `GetThreadTimes`/`WaitForSingleObject(0)` inside `win32_compat` take that shim's internal lock, and on Windows they are lock-free syscalls. `PS3_THREAD_PROF=1` also enables the trow blocked/poll counters, so `blocked=`/`poll=` work even with `PS3_GUEST_PROF=0`. The `[wait-obj-delta]` sample state is per host thread (thread-local), so concurrent pollers on the same LR cannot garble each other.
- **Fixture wiring:** the new TUs are added to the hand-written SPU/SPURS fixture source lists (`tools/test_spu_context_registries.py`, `test_spu_interpreter_handoff.py`, `test_spu_machine_status.py`, `test_spu_sdcrz.py`, `test_spu_interpreter_ilh.py`, `test_spurs_scheduler.py`, `test_spurs_task_exit_code_initialize.py`, `test_spurs_taskset_size.py`, `test_gcm_map_flags.py`, `tests/sync_stress/CMakeLists.txt` (`runtime/diag/pace_stats.c` for `sys_event.c`'s hooks), `tests/test_spu_fnms_zero_extended.py` (`runtime/spu/spu_job_prof.c` for `spu_interp.c`'s hooks), `tests/bench/spu/run_spu_bench.sh`) so the standalone links keep resolving the hooks (the two `tests/` fixtures were added 2026-12-18 when the new `make linux-vk-patched` full ctest gate exposed their link errors). `tools/test_diagcounters.py` is a self-contained synthetic test (knob off/on, counter deltas, snapshot/reset semantics).
- **Sentinel:** `docker/scripts/patchstack-lib.sh` checks the three new files exist and greps `PS3_PACE_STATS` in `runtime/diag/pace_stats.c` and `libs/video/cellGcmSys.c`, `PS3_THREAD_PROF` in `runtime/platform/ps3_thread_prof.c`, `PS3_SPUJOB_PROF` in `runtime/spu/spu_job_prof.c`.
- **How to disable / roll back:** `PS3_PACE_STATS=0 PS3_THREAD_PROF=0 PS3_SPUJOB_PROF=0` (or unset in the launcher; no rebuild). To remove the patch: delete its `apply_patch` line and its preflight entry in `dist-win.sh`, its sentinel lines and this entry; nothing else depends on it. `ps3recomp-lbp-paceknobs.patch` (26) extends the same functions as 25 and `ps3recomp-lbp-audiointerp.patch` (27) is generated on top of 25's `spu_channels.c` block, so both must go if 25 is rolled back (roll back in reverse order: 27, 26, then 25).
- **Review state:** unreviewed (shared runtime; NSSub+ review required). Verified: `make patch-check` PASS (25 patches, documentation complete, sentinels PASS); `make ci-tests` 69 pass / 0 fail / 3 skip (test_diagcounters added); `clang --target=x86_64-pc-windows-msvc -fsyntax-only` on every touched C/C++ TU against the xwin headers; `python3 tools/check_ppu_scaffold.py` clean. NOT run: `make pkg`, `make wine-test` (NSBuild runs them), no Windows/RTX game run.

## ps3recomp-lbp-paceknobs (patch 26; runtime, frame-pacing experiment knobs; all legacy/off by default)

- **File:** `docker/patches/ps3recomp-lbp-paceknobs.patch` (edits `libs/video/cellGcmSys.c`, `runtime/ppu/tests/boot_main.cpp`, `runtime/syscalls/sys_timer.c`; new `tools/test_paceknobs.py`).
- **Order:** slot 26, after `diagcounters` (25) and before `audiointerp` (27): 24 `fmodtestfix` -> 25 `diagcounters` -> 26 `paceknobs` -> 27 `audiointerp`, in the base stack for both backends. Base preflight `for _p` loop entry in `docker/scripts/container/dist-win.sh`. Extends the same functions as 25 (`cellGcmSetWaitFlip`/`gcm_flip_request`/`ppu_gcm_pump`, the `vblank_ticker`, `u0_zero_call`), so 25 must stay in the stack if 26 is applied; 27 touches disjoint files (`spu_channels.c`/`spu_dma.h`), so 26 and 27 do not conflict in content.
- **Applies to:** all backends (generic runtime). Runtime-only, NOT in the lift `PATCH_HASH`; not in `VK_PATCH_HASH` either (same as `diagcounters`/`usleepyield`/`fmodlift`), no relift needed. Portable: no new host APIs — uses the existing `ps3_qpc_us` (QPC on Windows, `clock_gettime(CLOCK_MONOTONIC)` on POSIX), `runtime/platform/win32_compat` events/waits (`CreateEventA`/`ResetEvent`/`WaitForSingleObject` with the POSIX shim), no new host threads, no spin loops.
- **Purpose:** A/B knobs for the ~15 fps pacing hypotheses without a rebuild. Every knob keeps the legacy behaviour when unset/empty/`0` (`PS3_VBLANK_HZ` unset/0 = legacy 16 ms (~62.5 Hz) GetTickCount64 ladder; `PS3_USLEEP0_NAP_US` unset/0 = 50 us):
  - `PS3_SETWAITFLIP=legacy|pump|block`:
    - `legacy` (default, unknown values too): today's `for (i<64 && WAITING) Sleep(1)` + forced `DONE` (byte-identical loop).
    - `pump`: same 64 x 1 ms bounded wait, but calls `ppu_gcm_pump()` each iteration (its `GCM_PUMP_TRY_ENTER` re-entry guard makes the call safe from guest code) and exits as soon as the flip is `DONE`; still forces `DONE` and counts `waitflip_forced` on timeout.
    - `block`: one `ppu_gcm_pump()` then a single blocking `WaitForSingleObject` on a lazily created manual-reset event, signalled on every flip-status `DONE` transition (`ppu_gcm_pump`, `PS3_FLIP_IMMEDIATE`, `SetPrepareFlip`, `SetFlipStatus(DONE)`, init/terminate), with a safety timeout `GCM_WAITFLIP_BLOCK_TIMEOUT_MS = 100 ms` (named constant; above the legacy 64 ms so another guest thread's HLE pump has time to deliver a pending flip before `DONE` is forced; `forced`/`waitflip_forced` counts these timeouts). Flip status is read/written through `__atomic_load_n`/`__atomic_store_n` (ACQUIRE load after `ResetEvent`, RELEASE store before `SetEvent`) so the handshake is correct on weakly ordered ports, not a `volatile` data race. The event is created once (`CreateEventA` + atomic compare-exchange; a racing creator closes its duplicate); no per-call allocation, no polling.
  - `PS3_VBLANK_HZ=<n>` (clamped 30..240; unset/empty/0 = legacy): when set, the `vblank_ticker` schedules beats on the `ps3_qpc_us()` microsecond clock with interval `pace_vblank_interval_us(hz)` = `1000000/hz` us via `pace_vblank_next_due()` instead of the `GetTickCount64` + `next_tick += 16` 15.6 ms (~62.5 Hz) lattice; catch-up stays bounded at `fired < 240`, the outer wait stays `cellGcm_fifo_kick_wait(4)` (blocking, no spin), pending-bit semantics unchanged. Non-numeric/negative/trailing-junk values print one warning and fall back to legacy (not silently 30 Hz). Setting 60 explicitly gives a QPC 16.67 ms beat.
  - `PS3_FLIP_IMMEDIATE=1`: `gcm_flip_request` sets the flip status `DONE` (and signals the block-mode event, counting `PACE_FLIP_DONE`) instead of `WAITING`; `cellGcmTickFlip` still gates on `WAITING`, so no pending flip bits accumulate. Skipped when `GCM_FLIPCB_ONTICK=1` (such titles only receive their flip callback from the tick's pending bit 2, which a DONE flip never sets; the callback would otherwise be lost; LBP installs no handlers and is unaffected).
  - `PS3_USLEEP0_NAP_US=<us>` (clamped 10..5000; unset/empty/0 = 50): overrides `U0_STREAK_SLEEP_US`, the one bounded nap after `U0_YIELD_STREAK_N` consecutive `usleep(0)` calls. Only has an effect with `PS3_USLEEP0_YIELD=1` (the launcher already sets it); parsed once, read only on the nap path.
- **Visibility / startup banner:** active settings are printed once at startup via `ps3_log_errf`: `[PACE] knobs setwaitflip=<legacy|pump|block> vblank_hz=<hz> vblank_sched=<legacy|qpc> flip_immediate=<0|1> usleep0_nap_us=<us>`, **only when** at least one of the four knobs is non-default or `PS3_PACE_STATS` is on. With all knobs unset/legacy and `PS3_PACE_STATS` unset/0 the banner is not printed, so the default run's stderr is byte-identical to before this patch. (The Windows launcher sets `PS3_PACE_STATS=1`, so owner runs still see it.) With `PS3_PACE_STATS=1` the 1 Hz `[PACE]` line still shows `waitflip_done/s`/`waitflip_forced/s`/`setwaitflip_avg_ms`/`beats/s`/`flip_done/s`, so the knobs are observable in the existing counters.
- **Launcher (`docker/dist-win/LittleBigRecomp.bat`):** none of the four knobs is enabled by the launcher — all stay at the legacy/off default. A `rem` comment block documents them and has commented-out `rem set "..."` lines for one-per-run experiments (`set PS3_SETWAITFLIP=pump`, `set PS3_VBLANK_HZ=120`, `set PS3_FLIP_IMMEDIATE=1`, `set PS3_USLEEP0_NAP_US=500`). CRLF preserved.
- **Cost / 4-core:** default = legacy (one cached branch in `cellGcmSetWaitFlip`, one cached flip-immediate test per `gcm_flip_request`, one cached vblank_hz check per ticker loop, one cached nap lookup per streak nap, one atomic event-handle load per flip `DONE` transition in `ppu_gcm_pump`; no banner line unless a knob is non-default or `PS3_PACE_STATS` is on). Flip status uses acquire/release atomics (existing `__atomic` builtins); no new locks. No new host threads, no spin loops, no new host API; `pump` keeps the 1 ms blocking sleep between pumps, `block` blocks in the single wait, the QPC ticker keeps the 4 ms blocking `cellGcm_fifo_kick_wait`.
- **Fixture wiring / tests:** `tools/test_paceknobs.py` is a self-contained synthetic test (skips on Windows like the other POSIX fixtures): it extracts the real knob parsers, atomic flip-status/event helpers, `cellGcmSetWaitFlip` and the vblank schedule helpers from the runtime sources into a host program and checks defaults/clamps/parsing for all four knobs, invalid `PS3_VBLANK_HZ` values (garbage/negative/trailing junk -> legacy + one warning), QPC interval and due/advance schedule (legacy 16 ms and QPC us), plus the three `PS3_SETWAITFLIP` modes (legacy 64 sleeps + forced, pump exits early after N pumps with N-1 sleeps and not forced, block does one 100 ms event wait with a lazily created event and forced on timeout, and a pump -> signal -> `SetEvent` -> `WaitForSingleObject` wake path). No existing fixture compiles `cellGcmSys.c` unlinked beyond `tools/test_gcm_map_flags.py`, whose `-ffunction-sections -fdata-sections --gc-sections` drops the untouched wait path; `tools/test_gcm_map_flags.py` still links `runtime/diag/pace_stats.c` as before.
- **Sentinel:** `docker/scripts/patchstack-lib.sh` greps `PS3_SETWAITFLIP` and `PS3_FLIP_IMMEDIATE` in `libs/video/cellGcmSys.c`, `PS3_VBLANK_HZ` in `runtime/ppu/tests/boot_main.cpp`, `PS3_USLEEP0_NAP_US` in `runtime/syscalls/sys_timer.c`.
- **How to disable / roll back:** unset the env vars (or set `PS3_SETWAITFLIP=legacy`, `PS3_VBLANK_HZ=0`, `PS3_FLIP_IMMEDIATE=0`, `PS3_USLEEP0_NAP_US=0`) — no rebuild. To remove the patch: delete its `apply_patch` line and its preflight entry in `dist-win.sh`, its sentinel lines and this row/section; nothing else depends on 26, but 26 depends on 25's context in the same functions, and 27 sits after 26 in the stack (disjoint files; roll back in reverse order).
- **Review state:** unreviewed (shared runtime; NSSub+ review required). Reviewed by an independent NSSub+ session (2026-12-17): verdict CONDITIONAL, 1 blocker (unconditional startup banner broke byte-identical unset output) + advisories A1-A6. Fix round 2: banner now printed only when a knob is non-default or `PS3_PACE_STATS` is on (documented in code/PATCH_STACK/bat); `PS3_VBLANK_HZ` parse rejects garbage/negative/trailing junk to legacy with one warning; block timeout named `GCM_WAITFLIP_BLOCK_TIMEOUT_MS` (100 ms, rationale documented, `forced` counts timeouts); flip status switched from `volatile` to `__atomic_load_n`/`__atomic_store_n` (ACQUIRE/RELEASE); `PS3_FLIP_IMMEDIATE` guarded off for `GCM_FLIPCB_ONTICK=1` to preserve the on-tick callback; tests extended with invalid-vblank cases, QPC interval/schedule and pump->signal->block-wake; bat default-60 wording fixed to legacy 16 ms (~62.5 Hz). Verified: `make patch-check` PASS (all 27 patches incl. 25 -> 26 -> 27, documentation complete, sentinels PASS incl. the four new knob checks); `make ci-tests` 70 pass / 0 fail / 3 skip (test_paceknobs added; 73 total); `make fmod-gate-test` PASS; `bash -n` clean on `docker/scripts/container/dist-win.sh` and `docker/scripts/patchstack-lib.sh`; `clang --target=x86_64-pc-windows-msvc -fsyntax-only` clean on `libs/video/cellGcmSys.c`, `runtime/syscalls/sys_timer.c` and `runtime/ppu/tests/boot_main.cpp` against the xwin headers (boot_main with the scaffold stub `ppu_recomp.h`). NOT run: `make pkg`, `make wine-test` (NSBuild runs them), no Windows/RTX game run, no knob-enabled run yet.

## ps3recomp-lbp-audiointerp (patch 27; runtime, shared SPU dispatch; unlifted-LS log + `SPU_INTERP_UNLIFTED` semantics + `[mfc0]` zero-size tally)

- **File:** `docker/patches/ps3recomp-lbp-audiointerp.patch` (14 files, 17 hunks:
  `runtime/spu/spu_channels.c` 2 hunks, `runtime/spu/spu_dma.h` 3 hunks, and 1-hunk stub
  definitions of the two new `spu_dma.h` externs in the 12 standalone SPU test harnesses that
  include `spu_dma.h` without linking `spu_channels.c`: `runtime/spu/tests/test_mfc_resume_elements.c`
  plus the eleven `test_*_main.c` (`adapter`, `bringup`, `brsl_return`, `dma`, `event`,
  `lfqueue`, `shufb`, `sum`, `taskset`, `torture`, `workload`). The stubs follow the existing
  "diagnostics externs referenced from spu_dma.h in the full runtime" section in those files
  (`int g_cri_video_dma = 0;`) and do nothing: the tally is never printed by a harness).
- **Order:** in the base stack for both backends, slot 27, applied right after `paceknobs` (26)
  (which itself follows `diagcounters` (25)): `dist-win.sh` preflight `for _p` loop and
  `apply_patch` lines are 25 then 26 then 27. The hunks are generated on top of the
  `origin/lbp` + patches 1-25 stack (rebased on 25; 26 touches `cellGcmSys.c`/`boot_main.cpp`/
  `sys_timer.c` only, disjoint from this patch): patch 25 and this patch touch the **same**
  unlifted-LS block of `spu_indirect_branch` in `runtime/spu/spu_channels.c` (`diagcounters`
  adds `if (spu_job_prof_enabled()) spu_job_prof_interp_entry(ctx->image_id);` after
  `spu_fmod_count_interp(ctx, p);` at old line ~2421, and this patch rewrites that block), so
  the order is strictly 25 before 27 and the new `if (interp)` branch keeps the
  `spu_job_prof_interp_entry` call between `spu_fmod_count_interp` and `spu_interp_run`. The
  other hunk (the `spu_dma_zero_check` definition at the top of the file, ~line 57) sits away
  from `diagcounters`' `spu_run_with_halt` hook (~line 202) and from its top-of-file includes.
  Also in the preflight `for _p` loop in `dist-win.sh` and the `make patch-check` sentinel list.
- **Applies to:** all backends (`spu_channels.c`/`spu_dma.h` are generic runtime code).
  Runtime-only: NOT in `PATCH_HASH` or `VK_PATCH_HASH` (it changes no lifter or lift-output
  tooling), so a rebuild needs no relift. Portable: no new host API (`spu_host_ns` is the
  existing QPC/`clock_gettime` seam, `ps3_env_flag_on` is the existing env helper).
- **Problem it fixes (log honesty + knob semantics):** the unlifted-LS guard printed
  `[spu] img=%d branched into unlifted LS ... -- ending the job` *before* deciding whether the
  SPU interpreter would run the target, so a launcher run (which sets `SPU_INTERP_UNLIFTED=1`)
  read as if FMOD DSP plugin work was dropped. `SPU_INTERP_UNLIFTED` was also presence-only, so
  `=0` still enabled the interpreter, and a direct exe launch (without the `.bat`, knob unset)
  fell into the loud stop. This patch:
  - reads `SPU_INTERP_UNLIFTED` once and decides first: **unset = interpret** (default ON,
    matching the launcher), empty or a value starting with `'0'` = old loud stop
    (`ps3_env_flag_on` semantics when set), any other value = interpret. The interpreter still
    takes over only when the target word `w0 != 0`, exactly as before;
  - prints the outcome, once per unique LS target: `[spu] img=%d unlifted LS 0x%05X
    (lr=0x%05X): interpreting (runtime-loaded code)` or `...: ending the job
    (SPU_INTERP_UNLIFTED=0)` / `...: ending the job (zero word 0x00000000)` (the zero-word text is
    kept for the pre-existing condition; in practice an all-zero word is caught earlier by the
    synthesised-stop decode);
  - raises the unique-target dedupe `seen[16]` → `seen[64]` and keeps the `last dispatched PCs`
    + LS hex dump capped at 8 unique targets (was tied to the 16-entry dedupe); the old separate
    8-line "interpreting" print is gone (the outcome line replaces it);
  - still calls `spu_fmod_count_interp(ctx, p)` before `spu_interp_run(ctx, p)` (keeping
    `diagcounters`' `if (spu_job_prof_enabled()) spu_job_prof_interp_entry(ctx->image_id);`
    between them, in the rewritten `if (interp)` branch) and keeps `spu_halt` as the only halt.
    `PS3_FMOD_LIFT` stays off/default and the gate TU is unchanged (`spu_fmod_count_interp` is
    still gated on it; DECISION P3 does not un-gate it).
- **Zero-size MFC tally (diagnostic only, always on):** the malformed-transfer guard in
  `mfc_do_transfer` still REJECTS `size == 0` GET/PUT transfers (never legalised: accepting one
  would have to book MFC completion/tag state, which is unproven). It now bumps
  `g_spu_dma_zero_rejected` (defined in `spu_channels.c`, declared in `spu_dma.h`) and calls
  `spu_dma_zero_check()`. That prints at most one stderr line per second, only while the count
  is moving: `[mfc0] zero-size GET/PUT rejected=N (last 1s)`; the check also runs once per 4096
  DMA transfers (TLS counter in `mfc_do_transfer`) so a per-second delta is flushed after a
  burst stops. Zero lines while the count is zero, so titles without the bug log nothing new;
  the host clock is read only on rejected transfers and the 1-in-4096 check, not per DMA. The
  try-lock exchange is `__ATOMIC_ACQUIRE` / the release `__ATOMIC_RELEASE` and `s_win` is
  accessed with relaxed atomics (review advisory A1), so the rate limiter is race-free by the
  C11 model on the 4-core target; `s_prev`/`s_lock` are only touched under the lock.
- **Knobs & defaults:** `SPU_INTERP_UNLIFTED`: runtime default ON when unset (behaviour change
  vs before for titles that relied on the old unset = stop; `=0` restores the old behaviour
  exactly); the Windows launcher already sets `=1` and its comment now documents `=0` and the
  unset default. `[mfc0]`: no knob; the tally is always on and prints only when non-zero.
  `SPU_INTERP_UNLIFTED` now carries a source comment next to its `getenv` so
  `tools/gen_diagnostics_index.py` picks up a description (generated `docs/DIAGNOSTICS.md` is
  not regenerated by this patch; run the tool in the ps3recomp tree to refresh it).
- **Sentinel:** added to `docker/scripts/patchstack-lib.sh` as
  `SPU_INTERP_UNLIFTED=0:runtime/spu/spu_channels.c` and
  `g_spu_dma_zero_rejected:runtime/spu/spu_dma.h` (both markers exist only when this patch
  landed).
- **How to disable / roll back:** `set "SPU_INTERP_UNLIFTED=0"` before launching restores the
  old loud-stop behaviour with no rebuild; `[mfc0]` prints nothing unless the title rejects
  zero-size transfers and cannot be turned off (cheap). To remove the change entirely: delete
  the `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-audiointerp.patch"` line, its entry in the
  preflight loop, the two sentinel lines and this entry — or `git revert -m 1 <merge commit>`.
  Nothing else in the stack depends on it.
- **Review state:** reviewed by an independent NSSub+ session (2026-12-17): verdict CONDITIONAL,
  no branch-local blockers; the one condition was merge-time: `main` had moved to `51d9b66`
  (patch 25 `diagcounters` merged) and both patches edit the same unlifted-LS block, so patch 27
  was rebased on 25. Fix round 1: merged `main` (25), replaced the patch with the reviewer's
  tested rebased-on-25 version (`spu_job_prof_interp_entry` kept between
  `spu_fmod_count_interp` and `spu_interp_run` in the new `if (interp)` block), resolved the
  superproject conflicts keeping both sides in order 25 -> 26 -> 27 (26 `paceknobs` before 27), corrected the earlier false
  "line-disjoint" claim, and applied review advisory A1 (acquire/release + atomic `s_win` in
  `spu_dma_zero_check`). Round-0 note kept: the first cut declared the two `spu_dma.h` externs
  without the fixture stubs and `make ci-tests` dropped to 67 pass / 1 fail / 3 skip
  (`tools/test_mfc_resume_elements.py`: undefined reference `spu_dma_zero_check`, because that
  fixture compiles `test_mfc_resume_elements.c` without `spu_channels.c`); the 12 stub hunks
  fix that and `test_mfc_resume_elements.py` passes (4 tests OK). Verified after the merge:
  `make patch-check` PASS (all 27 patches: 25 -> 26 -> 27 apply in stack order, reverse-check
  OK, sentinels PASS, documentation complete); `make ci-tests` **69 pass / 0 fail / 3 skip** at
  that round (72 total, incl. `test_diagcounters.py`; 70 pass / 0 fail / 3 skip / 73 total after
  merging patch 26 `paceknobs`, which adds `test_paceknobs.py`); `make fmod-gate-test` 47 checks / 0 fail over 7 passes;
  `bash -n` clean on `docker/scripts/patchstack-lib.sh` and
  `docker/scripts/container/dist-win.sh`; `clang --target=x86_64-pc-windows-msvc -fsyntax-only`
  against the xwin CRT/SDK headers on `spu_channels.c` (0 errors; only pre-existing warnings plus
  the project-wide `getenv` deprecation); `clang -Wall -Wextra` on Linux (5 pre-existing warnings
  in `spu_dma.h`); the SPU fixtures that compile `spu_channels.c`
  (`test_spu_interpreter_handoff.py` etc.) PASS and link (no new TU needed); an ad-hoc scratch
  harness (not committed) exercised the four `SPU_INTERP_UNLIFTED` forms (unset / `=1` /
  `=0` / empty), the dedupe (2 visits, 1 line) and the `[mfc0]` tally (3 rejects, 1 line,
  counter==3), plus the synthetic handoff fixture's `halt` mode (unchanged: it runs with
  `policy_mode=1` and `pc < 0x15000` so it never reaches this branch). NOT run: a real game run
  (no `interpreting`/`ending the job`/`[mfc0]` line from the game itself, no Wine/Windows
  boot), `make wine-test`, `make host-tests`, `make pkg`.

## ps3recomp-lbp-hostprof (patch 28; runtime, second-wave host profiling; `PS3_HOSTPROF` + `PS3_GPROF_HZ`)

- **File:** `docker/patches/ps3recomp-lbp-hostprof.patch` (new `runtime/diag/hostprof.[ch]`, `tools/test_hostprof.py`; hooks in `runtime/spu/spu_channels.c`, `runtime/spu/spu_interp.c`, `runtime/spu/spu_workload.c`, `runtime/spu/spurs_job.c`, `runtime/spu/spurs_policy.c`, `libs/spurs/cellSpurs.c`, `libs/audio/cellAudio.c`, `runtime/syscalls/sys_ppu_thread.[ch]`, `runtime/ppu/tests/boot_main.cpp`; fixture source lists in `tools/test_spu_context_registries.py`, `test_spu_interpreter_handoff.py`, `test_spu_interpreter_ilh.py`, `test_spu_machine_status.py`, `test_spu_sdcrz.py`, `test_spurs_scheduler.py`, `test_spurs_task_exit_code_initialize.py`, `test_spurs_taskset_size.py`, `tests/test_spu_fnms_zero_extended.py`, `tests/bench/spu/run_spu_bench.sh` add `runtime/diag/hostprof.c`).
- **Order:** base stack for both backends, slot 28, applied after `audiointerp` (27): `dist-win.sh` preflight `for _p` loop entry and `apply_patch` line after 27. Touches disjoint hunks from 25/26/27 except the `boot_main.cpp` reporter thread, where the new `hp_on` blocks are inserted around (not inside) the existing `gp_on`/`pace_on`/`th_on`/`spuj_on` blocks; 25's `ppu_prof_snapshot` and the `[THREADS]`/`[SPUJOBS]` printers are unchanged. `sys_ppu_thread.h` gains `prof_lr` and `ppu_thread_prof_lr()` next to 25's `ppu_prof_snapshot()`; `sys_ppu_thread.c`'s `ppu_prof_stamp` records `ctx->lr` alongside the existing stamp ONLY when `hostprof_enabled()` (off = byte-identical hot path). `PS3_HOSTPROF=1` implies the two companion data sources it needs without turning on their own printers: the thread registry (`ps3_thread_prof_on()` is also true under `PS3_HOSTPROF`, so the `[THREADS]` printer still requires `PS3_THREAD_PROF=1`) and the trow blocked-time slots (`ppu_loader.cpp`'s `s_sgp` is also true under `PS3_HOSTPROF`, so `[GUEST]` still requires `PS3_GUEST_PROF=1`).
- **Applies to:** all backends (generic runtime). Runtime-only, NOT in the lift `PATCH_HASH`, not in `VK_PATCH_HASH` either (same as 17-20/23/25-27), no relift needed. Portable: no new host APIs outside `#ifdef _WIN32` (Win32 `GetProcAddress` lookups for `NtQueryTimerResolution` / `GetProcessInformation` / `GetActiveProcessorCount` / `RtlGetVersion` with a POSIX `uname`/`clock_getres`/`sysconf` fallback); sampling wait uses the existing waitable-timer seam (`CreateWaitableTimerExW` high-resolution on Windows with `CreateWaitableTimerA` fallback, `win32_compat` timer on POSIX) with `WaitForSingleObject` (blocking, no spinning); clock via `hostprof_now_ns()` (QPC / `CLOCK_MONOTONIC`); no new host threads.
- **Knobs & defaults:** `PS3_HOSTPROF=1` (master switch, runtime default OFF = every hook is one cached integer test and the output is byte-identical to before; the launcher sets it ON); `PS3_GPROF_HZ=<50..2000>` (sampling rate, default 500; garbage/negative/trailing junk warns once and falls back to 500; clamped). Output lines (all only while `PS3_HOSTPROF` is on):
  - `[GPROF2] t=<s> th=<name> tid=<guest-tid|-> n=<samples> lr=0x<lr> top=0x<PC>:<pct>,...` once per second per interesting thread (main tid=1, `JobManagerWorker*`, `spurs-pm*`, `spu-task`, `FMOD*`, `audio*`) with up to 8 buckets by sampled **wall-time occupancy** share. Guest PPU threads sample the existing `[THREADS] cur=` breadcrumb (`ppu_prof_snapshot`, stamp = callsite of the last syscall/HLE call) and the call-site guest LR (`ppu_thread_prof_lr`). **The guest stamp is the last syscall/HLE callsite, so a thread blocked in a syscall keeps that stamp and shows ~100% at its wait callsite: read the percentages as parked-time shares, not CPU shares; guest code between syscalls is invisible.** Host SPU threads (`spurs-pm`, `spu-task`) sample the `ctx->pc`/`image_id` published as VALUES around `spu_run_with_halt` (`hostprof_spu_publish/set_pc/pop/read`; no pointer dereference by the reporter; `set_pc` at `spu_indirect_branch`); other host threads (`audio-mix`) sample `0x00000000` (host/idle). Histogram is owned exclusively by the reporter thread (no atomics, no lock). `t=` is the reporter's existing epoch (`t_sec = (now - t0)/1000`, same as `[GUEST]`/`[gprof]`; `t0` resets with the 5 s histogram window when `PS3_GUEST_PROF` is on).
  - `[SPUJOBS] jobbin t=<s> kind=<JOB|PM|THREAD> img=<id> bin=0x<ADDR>+<SIZE> runs=<n>/s avg_ms=<ms> win_max_ms=<ms> busy_ms/s=<ms> stage_ms/s=<ms> compute_ms/s=<ms> wait_ms/s=<ms>` up to 8 rows per second (most expensive by busy_ms/s). The `jobbin` marker + `win_max_ms` distinguish these rows from patch 25's per-image `[SPUJOBS]` rows (same `[SPUJOBS]` prefix but `max_ms` there is cumulative since boot). A full 128-slot table prints `[SPUJOBS] jobbin t=<s> table_dropped=<n> total=<n>` when records were dropped. Key = kind + image_id + job binary EA/size (`ea_bin`/`size_bin` parsed in `spurs_job.c`, e.g. `0x007B8180+190752`) or the policy-module image id for PM runs (bin addr 0, size = pm_size); plain `spu_run_with_halt` runs with no job context are THREAD entries keyed on image id. Phases: **stage** = hash+lookup in `spu_workload_dispatch_job` + alloc/copies/descriptor parse and tail copy/free in `spurs_job.c` + PM setup before the run in `spurs_policy.c`; **compute** = time inside `spu_run_with_halt`; **wait** = PM admit->worker-wake latency stamped in `cellSpurs.c` plus the unaccounted remainder of the run's wall time (`total - stage - compute - explicit_wait`). `max_ms` is the per-window maximum (consumed by the read); `runs/avg/busy/stage/compute/wait` are window deltas of relaxed-atomic cumulative counters.
  - `[AUDIO] t=<s> mix_blocks/s=<n> prod_frames/s=<n> cons_frames/s=<n> ring_fill_min=<n|-> ring_fill_max=<n> underruns/s=<n> overruns_frames/s=<n>` once per second while audio is initialised (`cellAudio_hostprof_read`; **both `prod_frames` and `cons_frames` are STEREO FRAMES**: `prod_frames` = mixer output frames submitted, 256/block; `cons_frames` = guest port-ring frames consumed, 256 per active port-block regardless of channel count; `ring_fill_*` = device queued frames min/max over the window from WASAPI `GetCurrentPadding` or SDL queued samples; `underruns` = WASAPI mixer-loop iterations that observed the device buffer empty before mixing (POSIX SDL check is post-submit `queued==0`, so it rarely fires -- POSIX dev only); `overruns` = frames dropped because the host buffer was full, `g_audio_dropped`, counted only while hostprof is on). **`AUDIO_UNDERRUN` is NOT an implemented env knob** (the launcher's commented-out line is a leftover); this counter is the only underrun source. Plus up to 5 lines `[AUDIO] t=<s> interp img=<id> pc=0x<PC> entries/s=<n> steps/s=<n>` (top 5 interpreter entry (image, PC) buckets by steps/s; hooked at `spu_interp.c`'s three exits where `spu_job_prof_interp_steps` already fires; PC masked to `0x3FFFC`; FMOD DSP plugin code is image 4), and `[AUDIO] t=<s> interp_table_dropped=<n> total=<n>` when the 128-slot bucket table dropped new (image, PC) buckets.
  - `[FRAMEBRK] t=<s> fr=<frames> frame_ms=<ms> sys141_ms=<ms> other_sys_ms=<ms> hle_ms=<ms> guest_ms=<ms> other_ms=<ms>` once per second, all per guest frame mean: `sys141_ms` = main thread `trow` slot 3 (syscall 141 usleep wait), `other_sys_ms` = main `trow` slots 0-2 (syscalls 92/102/130), `guest_ms` = main thread CPU time per frame from `GetThreadTimes` (the `[THREADS]` source), `hle_ms` = sampled **wall-time occupancy** of an HLE handler on main (samples at `PS3_GPROF_HZ` with `g_hle_inflight[1]` set), clamped to `guest_ms` -- an upper bound, because a BLOCKING HLE handler (file I/O, legacy `SetWaitFlip`) counts wall time there; `other_ms` = `frame_ms - guest_ms - sys141_ms - other_sys_ms`, **clamped at 0** when the measured parts overlap/exceed the frame. No new hot-path timers. Wait fields come ONLY from main's own `trow` row (matched by host tid); if that row is unavailable (early boot) or main CPU time is unavailable the affected fields print `-` (never global-row attribution to main).
  - `[HOSTINFO] cpus=<n> prio=<class> timer_res=<ms|timeBeginPeriod(rc)> power_throttle=<on|off|n/a> os=Windows <maj>.<min>.<build>` one line at startup (`hostprof_hostinfo_line`): `NtQueryTimerResolution`, `GetProcessInformation(ProcessPowerThrottling)`, `GetActiveProcessorCount`, `RtlGetVersion` via `GetProcAddress` with fallbacks; POSIX fallback prints `sysconf`/`uname`/`clock_getres` and `n/a` for Windows-only fields.
- **Cost / 4-core:** default OFF = one cached branch per hook site (`hostprof_enabled`). On: reporter wakes at `PS3_GPROF_HZ` (500/s) on the existing reporter thread with a blocking wait (no spin, no new thread); per tick it visits ~10-20 interesting threads (direct reads; host SPU stamps via a 32-slot table), so well under 1% of a core. Job/PM/task hooks add a clock read per job run (~1500/s) and relaxed atomics; interpreter hook adds one relaxed atomic add per interpreter run; audio hook adds atomics per block (~187/s); the SPU stamp is a value write at `spu_run_with_halt` plus one cached-test + relaxed store per `spu_indirect_branch` (no pointer deref by the reader). Off: `ppu_prof_stamp`'s extra LR load/store and the audio overrun add are also behind the cached `hostprof_enabled()` test. Tables are fixed-size, lock-free, no malloc. The existing byte-identical-off path is preserved (`PS3_HOSTPROF` unset => no new lines, old reporter sleeps unchanged).
- **Fixture wiring / tests:** `runtime/diag/hostprof.c` is added to the hand-written fixture source lists (`test_spu_context_registries.py`, `test_spu_interpreter_handoff.py`, `test_spu_interpreter_ilh.py`, `test_spu_machine_status.py`, `test_spu_sdcrz.py`, `test_spurs_scheduler.py`, `test_spurs_task_exit_code_initialize.py`, `test_spurs_taskset_size.py`, `tests/test_spu_fnms_zero_extended.py` (added 2026-12-18 after the new `make linux-vk-patched` full ctest gate exposed its link error), `tests/bench/spu/run_spu_bench.sh`). `tools/test_hostprof.py` is a self-contained synthetic test (compiles the real `runtime/diag/hostprof.c` twice, knob off/on): histogram add/top-8 ordering (ties by PC), totals, last-lr, clear, full-table drop; SPU stamp value publish/**set_pc**/nested push/pop/read (no pointer); job table keys (JOB with set_image/set_bin, PM, THREAD), stage/compute/wait accumulation, nested begin ignored, window `ns_max` consumed, overflow `hostprof_job_dropped()`; interpreter buckets (PC mask, entries/steps, overflow `hostprof_interp_dropped()`); `[HOSTINFO]` line; `PS3_GPROF_HZ` parsing/clamps (`unset=500`, `1000`, `5->50`, `99999->2000`, garbage/negative/trailing junk -> 500 + warning).
- **Launcher (`docker/dist-win/LittleBigRecomp.bat`):** sets `if not defined PS3_HOSTPROF set "PS3_HOSTPROF=1"` and `if not defined PS3_GPROF_HZ set "PS3_GPROF_HZ=500"` in section 5c (documented in a `rem` block, incl. the implied companion accounting and the GPROF2 wall-time/frame-unit wording); adds `[GPROF2]`/`[AUDIO]`/`[FRAMEBRK]`/`[HOSTINFO]`/`[SPUJOBS]` to the stats-only `findstr /v` filter. CRLF preserved.
- **Sentinel:** `docker/scripts/patchstack-lib.sh`: file `runtime/diag/hostprof.c`; markers `PS3_HOSTPROF`/`PS3_GPROF_HZ` in `runtime/diag/hostprof.c`, `GPROF2`/`FRAMEBRK`/`hostprof_hostinfo_line` in `runtime/ppu/tests/boot_main.cpp`, `hostprof_interp_done` in `runtime/spu/spu_interp.c`, `hostprof_job_begin` in `libs/spurs/cellSpurs.c`, `cellAudio_hostprof_read` in `libs/audio/cellAudio.c`.
- **How to disable / roll back:** `set "PS3_HOSTPROF=0"` before launching (no rebuild; every line and hook turns off, `PS3_GPROF_HZ` is ignored). To remove the patch: delete its `apply_patch` line, its preflight `for _p` entry, the sentinel lines and this row/section; nothing else in the stack depends on it (patch 27 sits before it and does not touch its files).
- **Review state:** reviewed by an independent NSSub+ session (2026-12-17): verdict CONDITIONAL, 4 blockers + advisories, all addressed in fix round 1: B1 off-mode hooks gated (`ppu_prof_stamp` LR load/store behind `hostprof_enabled()`, WASAPI overrun add behind `hostprof_enabled()`); B2 `[AUDIO]` `prod_frames`/`cons_frames` both stereo frames (header/PATCH_STACK/bat updated); B3 `PS3_HOSTPROF` implies the thread registry (`ps3_thread_prof_on`) and trow blocked-time slots (`s_sgp`) while on without enabling `[THREADS]`/`[GUEST]` printers, and the global-row fallback in `[FRAMEBRK]` was removed (`-` when main's row is unavailable); B4 `[GPROF2]` shares documented as wall-time/parked-time occupancy (last syscall/HLE callsite) and `hle_ms` as sampled HLE wall-time occupancy clamped to `guest_ms` (upper bound), in hostprof.h/boot_main/PATCH_STACK/bat. Advisories: A1 SPU stamp is now published as values (`publish/set_pc/pop/read`, no pointer deref, `set_pc` at `spu_indirect_branch`); A2 overflow visible via `hostprof_job_dropped()`/`hostprof_interp_dropped()` and `jobbin_table_dropped=`/`interp_table_dropped=` lines; A3 new rows marked `jobbin` with `win_max_ms`; A4 `t=` epoch noted; A5 `other_ms` clamped at 0; A9 doc typo fixed; A10 `[SPUJOBS]` added to the bat stats filter; `test_diagcounters.py` strips `PS3_HOSTPROF` in its off mode. Not addressed: A6 (process-lifetime timer handle, accepted), A7 (POSIX SDL underrun heuristic, documented), A8 (pre-existing test_workload.deps gap). Verified locally: `make patch-check` PASS (28 patches in order, reverse-check + sentinels PASS); `make ci-tests` PASS (test_hostprof added); `bash -n` on `dist-win.sh` and `patchstack-lib.sh`; `clang --target=x86_64-pc-windows-msvc -fsyntax-only` on every touched C/C++ TU against the xwin headers; `python3 tools/test_hostprof.py` PASS; bat CRLF-only. NOT run: `make pkg`, `make wine-test`, `make host-tests`, no Windows/RTX game run, no knob-enabled game run.

## ps3recomp-lbp-spuinterpfast (patch 29; runtime, shared SPU dispatch; fast SPU interpreter behind `PS3_SPU_INTERP_FAST`)

- **File:** `docker/patches/ps3recomp-lbp-spuinterpfast.patch` (changes only `runtime/spu/spu_interp.c`, extends `tools/test_spu_interpreter_handoff.py`, adds `tools/test_spu_interp_fast.py`; fixture source lists are unaffected: no new TU, no hand-written source list changes).
- **Order:** base stack for both backends, slot 29, applied after `hostprof` (28) and before `pmwait` (30): `dist-win.sh` preflight `for _p` loop entry and `apply_patch` line after 28. The hunks on `runtime/spu/spu_interp.c` are generated on top of 28: the hostprof include, `_hp_entry` and the three `hostprof_interp_done(...)` exits in the legacy loop are kept byte-identical, and the fast loop calls `hostprof_interp_done` and `spu_job_prof_interp_steps` at the same rejoin/stop exits once per entry (never per step). Touches no file owned by patch 30 (`spu_channels.c`, `spu_coherency.c`, `spurs_policy.c`, `spu_drain.c`, `spu_job_prof.c`).
- **Applies to:** all backends (generic runtime). Runtime-only, NOT in the lift `PATCH_HASH`, not in `VK_PATCH_HASH` either (same as 17-20/23/25-28), no relift needed. Platform seam: the decode-cache pointer is owned by a platform slot, using `FlsAlloc`/`FlsGetValue`/`FlsSetValue` + `InitOnceExecuteOnce` on `_WIN32` (FLS is **fiber-local**; guest cellFiber fibers are Win32 fibers created/deleted in `libs/spurs/cellFiber.c`) and a `pthread_key_create`/`pthread_getspecific`/`pthread_setspecific`/`pthread_once` fallback elsewhere (pthread keys are thread-scoped; POSIX cellFiber uses ucontext `makecontext`/`swapcontext` inside one OS thread with no per-fiber destructor, so a switch never frees the key and it is released only at thread exit; no analogous hazard). These are new platform calls but sit behind the existing `#if defined(_WIN32)` + portable-fallback pattern (like `runtime/syscalls/sys_timer.c`), with no new TU seam: the cache pointer lives ONLY in the slot on both platforms (no `__declspec(thread)`/`__thread` copy). The fast LS path uses `_mm_shuffle_epi8` only under `__SSE4_1__` (headers already provide `<smmintrin.h>` there; the runtime already requires SSE4.1 on x86 via `spu_helpers.h`/CMake), otherwise the scalar `SPU_BSWAP32` path as before; computed goto is guarded by `#if defined(__GNUC__) || defined(__clang__)` (`SPU_INTERP_FAST_OK`), any other compiler (plain MSVC) compiles only the legacy loop. Respects `-fno-strict-aliasing -fwrapv -ffp-contract=off` (no fast-math/FMA changes; the fast loop calls the same `spu_<mnemonic>` helpers).
- **Knob & defaults:** `PS3_SPU_INTERP_FAST` — runtime default OFF (unset/empty/any value starting with `0` = the unchanged legacy loop, byte-identical output); any other value enables the fast loop when eligible. Diagnostics that alter per-step output force the legacy loop: `YDKJ_SPU_TRACE`, `SPU_STEPCAP`, `YDKJ_CRI_GATE1TRACE`, `SPU_LS_LOWREAD`/`SPU_LS_WATCH`/`SPU_SMC_WATCH` (or an armed LS probe/watch/SMC watch), and policy-mode image 2 (WWS code-buffer probes). `spu_interp_fast_on()` and the env test are cached once per process like other SPU knobs. The legacy loop is renamed `spu_interp_run_legacy` and remains the fallback (also on cache/TLS allocation failure); `spu_interp_run_until` dispatches only when the knob is on and eligible.
- **Design:** (1) lazy predecoded cache, 8192 x 32 B = 256 KiB per LIVE owning slot (per **fiber** on Windows, per **OS thread** on POSIX), entry keyed by `(ctx, lsa, word)`; every fetch re-reads the guest word (`memcpy`+`SPU_BSWAP32`) and compares, so self-modifying code and DMA writes are honoured automatically with no hooks. `spu_ic_get()` runs at each `spu_interp_run_fast` entry: it calls the slot getter (`FlsGetValue` / `pthread_getspecific`), and only when NULL allocates + stores it in the slot (`FlsSetValue` / `pthread_setspecific`). **No thread-local pointer exists** (round-2 fix): `__declspec(thread)`/`__thread` is never used for the cache, so a fiber deletion (FlsAlloc callback on `DeleteFiber`; scheduler thread keeps running) frees only that fiber's cache and leaves every other live fiber's slot intact; the next fast entry on another fiber fetches its own slot pointer, never a dangling one. The fast loop keeps the returned pointer only in a local `ic` for the duration of one `spu_interp_run_fast` call: a guest cellFiber switch cannot occur inside that region because the SPU interpreter executes only SPU instructions and runtime helpers -- `spu_lifted_lookup` is a pure registry lookup; `spu_rdch`/`spu_wrch`/`spu_rchcnt` park this SPU host thread on a CV or touch channel/MFC state and host mailbox hooks (raw-SPU mailbox/interrupt hook, test-only user hook), never running PPU guest code or cellFiber HLE; the 0xA70 taskset syscall parks this SPU thread and does not proxy PPU work. Even if a future host hook switched fibers, this fiber's cache remains owned by its own slot until that fiber is deleted, and a deleted fiber never resumes, so the local cannot dangle. `cellFiberPpuInitialize` converts the scheduler thread via `ConvertThreadToFiber` and workers are `CreateFiber`/`DeleteFiber`; `cellFiberPpuDeleteFiber`/`Finalize` delete workers while the scheduler thread continues, which is exactly the per-fiber FLS lifecycle. On POSIX `cellFiber` uses `makecontext`/`swapcontext` in one OS thread: `setcontext`/`swapcontext` do not run pthread key destructors, only thread exit does, so the thread-scoped cache is shared by the thread's ucontext fibers and freed once at thread exit (no per-fiber UAF analogous to Windows). (2) **No cached rejoin answer/epoch** (fix round 1, B1): the rejoin probe is the legacy loop's check exactly — `ctx->image_id >= 0 && ((stop_lsa && pc == stop_lsa) || spu_lifted_lookup(ctx, pc))` before every instruction; `stop_lsa` still short-circuits the lookup, and `spu_lifted_lookup` is called on every non-stop step, so registry/residency/image changes (including from another host thread) and channel/syscall side effects are always seen. This also keeps `[FMODLIFT]` lookup counters at legacy frequency. (3) Execute switch copied into the loop with fields in scalars and a threaded computed-goto table (one indirect jump per instruction); `steps`, `g_spu_interp_steps/last_pc`, `ctx->pc/status/stop_code`, `int_enable`, `irq_*`, 0xA70 and 0x110 paths kept identical. `L_default` and conditional-halt hits leave `next = pc` (fix round 1, B2) so a stale `stop_code==0x110` with a pending event services at the same pc like legacy `spu_step`. (4) `spu_fast_ls_read128/write128` keep the same mask and byte order as `spu_ls_read128/write128` with all probes provably off (checked once at run entry; otherwise legacy).
- **Bit-exactness evidence (old legacy vs fast):** `tools/test_spu_interp_fast.py` compiles the real `runtime/spu/spu_interp.c` twice (globals renamed; reference TU calls `spu_interp_run_legacy`/`spu_step`, fast TU calls `spu_interp_run_fast`) and compares 128 GPRs, the full 256 KB LS, pc/status/stop_code, `int_enable`, `irq_*`, `event_*`, `srr0`, `image_id`, `rcv_evt`, channel call log, step count and `hostprof_interp_done` per-entry exit args/steps/count. Deterministic fixed-seed corpus (reviewer harness integrated): 24,824 single-instruction words x 25 random architectural states = 620,600 cases (all opcode forms, exhaustive i7/i8, edge i10/i16/i18, E/D sweeps, channels, invalid `.word`/random words, ints + +-0/denormal/extended/NaN floats, random flags/srr0/irq/events at varied pc/image_id) plus a 79,000-case targeted sweep; **RI8 fix round 2:** encoder now puts the opcode in bits 31..22 (`<<22`; was `<<21`, which decoded as `rotqbi`/`rotqmbi`), so the structured `cflts`/`cfltu`/`csflt`/`cuflt` cases are real and pass (0 mismatches); 5,000 random multi-instruction programs (branches, counted loops, lq/st wraparound + unaligned, SMC islands + write-ahead stores, channels, stop_lsa/lifted-entry variants, negative image_id, policy mode); B1 exact repro (run1 `wrch; nop; stop`, run2 at 0x04 with a lifted entry there -> both 0x04 in 0 steps); B2 exact repro (stale `stop_code==0x110` + pending event + invalid op -> both 0x110 at pc 0 HALT after 2 steps); B3 thread test (4 rounds x 32 threads enter fast and exit; live caches return to the main thread's count, allocs == 128); **round-2 slot-lifecycle test** (`phase_slot_lifecycle`, POSIX injectable slot provider under `SPU_INTERP_FAST_TEST_SLOT`, same get/set/free API): fiber A/B each lazily allocate distinct caches, deleting A while B runs frees only A, B reuses its own slot, new C allocates fresh, deleting B leaves C intact, cleanup returns live count to base; **static source guard** (comments stripped): no `SPU_THREAD_LOCAL`/`__declspec(thread)`/`__thread`/separate `s_spu_ic` pointer in `spu_interp.c`, Windows FLS block has `FlsAlloc`/`FlsGetValue`/`FlsSetValue` and no cache pointer/TLS declaration, POSIX block has pthread key get/set; rejoin/stop_lsa/wrch registry+image change/0xA70/0x110/control and targeted phases; legacy-name equality. Total runtime ~16 s with clang (~20 s with gcc), under the 60 s ci budget. Extra scratch run: 20,000 random programs with a different seed (branches/loops/SMC/wraparound/unaligned/channels) + same single corpus -> 0 mismatches. `tools/test_spu_interpreter_handoff.py` runs all 14 modes with the knob unset and `PS3_SPU_INTERP_FAST=1` (28 runs) — PASS. `tools/test_spu_interpreter_ilh.py` (incl. `spu_interp_selftest`) PASS with the knob off and on.
- **Benchmark (honest, this host, after fix round 2):** AMD Ryzen 5 5500, Linux, clang 22 `-O2 -fno-strict-aliasing -ffp-contract=off -msse4.1`, `nice -n 19`, alternating runs, min of two 5-rep runs, ns/step old -> new (speedup): overhead (lnop/sync loop) 11.78 -> 6.04 (1.95x); int 12.01 -> 4.27 (2.81x); dsp (mixer-like, 18 ops) 12.25 -> 5.56 (2.20x); straight (36-op) 15.58 -> 8.60 (1.81x); big (576-op) 16.01 -> 8.92 (1.79x); fa/fm 16.80/15.87 -> 10.47/9.56 (1.60x/1.66x); fma/fms/fmamix 15.43/15.76/19.02 -> 11.19/11.20/12.13 (1.38x/1.41x/1.57x); shufb/selb/rotqbyi 8.92/7.41/13.48 -> 4.08/3.80/6.09 (2.19x/1.95x/2.21x); lqd/stqd 11.49/11.43 -> 3.80/3.93 (3.02x/2.91x). The old cached-rejoin prototype measured overhead 11.46 -> 2.60 (4.41x) and dsp 12.62 -> 4.92 (2.57x); dropping the rejoin cache (round 1 B1 fix) costs ~1.3 ns/step on the overhead kernel but keeps all changes obviously correct and still gives ~1.4x–2.2x on the float/DSP kernels; round 2 slot-only getter adds one slot fetch per run entry (not per step; numbers within host variance). Host-to-host/run-to-run variance is ~5-10%; GCC builds the computed-goto loop slower than clang; the Windows build uses clang-cl (clang numbers). Windows CRT `fma` speed is unmeasured.
- **Cost / 4-core / memory:** default OFF = one cached branch in `spu_interp_run_until` (no new code runs; legacy loop untouched). On: 256 KiB lazy per live interpreting fiber (Windows) / OS thread (POSIX), freed by the slot destructor (FlsAlloc callback on `DeleteFiber`/fiber or thread exit; pthread key at OS thread exit), so detached per-job threads and deleted guest fibers cannot leak it; no unbounded growth. Worst-case memory is one cache per concurrently/alive interpreting fiber on Windows (scheduler thread + each live cellFiber fiber that entered the fast loop) or per interpreting OS thread on POSIX (main, JobManagerWorker/spu-task, spu-mixer/audio, FMOD workers); reduce `SPU_IC_N` to 4096 (128 KiB) if a workload ever needs it. No new host threads, no locks/atomics in the hot loop; one indirect jump per instruction + one `spu_lifted_lookup` call per non-stop step (same as legacy) + one slot getter per run entry. The 4-core target benefits from fewer host cycles for non-lookup work; peak guest RAM/VRAM is unchanged.
- **Risks:** (a) `ctx->ls` is cached for the duration of a run (raw-SPU repointing is not concurrent). (b) The fast execute switch is a copy of `spu_step`'s switch; it must be kept in sync with the legacy case list (the differential test covers every opcode form; any new opcode without a label lands on `L_default` and halts loudly, the same as the legacy default). (c) `runtime/spu/tests/spu_interp_diff_test.c` (GPL RPCS3 oracle build, not in `ci-tests`) includes `spu_interp.c` and still needs a `hostprof_interp_done` stub — pre-existing gap from patch 28, not touched here. (d) `spu_ic_live`/`spu_ic_allocs` are test/diagnostic counters (updated once per slot, not in the loop). (e) The Windows FLS/fiber path cannot execute on the Linux CI host; it is covered by the static source guard + POSIX slot-lifecycle simulation here and requires the manual Windows fiber test below. (f) `spu_ic_slot_get_dispatch`/`set` test seam is compiled out unless `-DSPU_INTERP_FAST_TEST_SLOT` is passed by the unit test.
- **Launcher (`docker/dist-win/LittleBigRecomp.bat`):** adds a documented `rem` block and `if not defined PS3_SPU_INTERP_FAST set "PS3_SPU_INTERP_FAST=1"` in section 5 after `SPU_INTERP_UNLIFTED` (outlined knob, bit-exactness, fallback). CRLF preserved; the stats-only `findstr /v` filter needs no change (no new log lines).
- **Sentinel:** `docker/scripts/patchstack-lib.sh`: file `tools/test_spu_interp_fast.py`; markers `PS3_SPU_INTERP_FAST` and `spu_interp_run_fast` in `runtime/spu/spu_interp.c`.
- **How to disable / roll back:** set `PS3_SPU_INTERP_FAST=0` before launching (no rebuild; legacy loop byte-identical, diagnostics already force it). To remove the patch: delete its `apply_patch` line, its preflight `for _p` entry, the sentinel file/marker lines and this row/section; nothing else in the stack depends on it (patch 28 only adds the `hostprof_interp_done` hooks that are preserved in both loops).
- **Review state:** fix round 2 (2026-12-18) addresses round-2 reviewer verdict FAIL at `90ebb2e`: **B1 (Windows memory safety)** the cache pointer was held in a `__declspec(thread)` variable while FLS is per fiber and the `FlsAlloc` callback frees on `DeleteFiber` while the scheduler thread continues -> use-after-free; fixed by storing the cache pointer ONLY in the platform slot (`FlsGetValue`/`FlsSetValue` on Windows, no `__declspec(thread)`/`__thread` variable anywhere; pthread key on POSIX, safe with ucontext fibers because switches do not delete the key). `spu_ic_get()` fetches the slot pointer at every fast run entry; the fast loop holds it only in a local for a run, and no guest cellFiber switch can occur inside an interpreter run (SPU interpreter never runs PPU guest code/cellFiber HLE; channel callbacks are host mailbox/CV only; taskset syscall parks the SPU thread); even a future hook switching fibers cannot dangle because the suspended fiber's cache is owned by its own slot and a deleted fiber never resumes. Advisories fixed: test RI8 encoder shift `<<22` (cflts/cfltu/csflt/cuflt now covered, 0 mismatches), PATCH_STACK wording (new FLS/pthread key platform calls, per-fiber vs per-thread ownership), slot-lifecycle regression test with injectable provider seam (`-DSPU_INTERP_FAST_TEST_SLOT`), source-level guard (no thread-local cache pointer; Windows block FLS-only), and the manual Windows fiber test plan below. Re-merged main (docs-only `088b83f`). Verified after fixes/merge: `bash -n` all docker scripts; `make patch-check` PASS (30 patches in order, reverse-check + sentinels PASS); `nice -n 19 make ci-tests` PASS **73 pass / 0 fail / 3 skip (76 total)**; `python3 tools/test_spu_interp_fast.py` PASS (~16 s clang, includes slot-lifecycle + source guard + RI8 fix); `test_spu_interpreter_handoff.py` PASS with knob off and on; clang ASan+UBSan differential build PASS (0 sanitizer/UB findings); 20,000-program different-seed extra differential PASS (0 mismatches); `clang --target=x86_64-pc-windows-msvc -fsyntax-only` (default and `-msse4.1`) and `clang-cl /Zs /TC /std:c17` on `runtime/spu/spu_interp.c` against xwin headers clean (only pre-existing `getenv` deprecation warnings); bat CRLF-only. NOT run: `make pkg`, `make wine-test`, `make host-tests`, no Windows/RTX game or Windows fiber run (plan below), no knob-enabled game run.
- **Manual Windows fiber test plan (owner/Wine):** build a tiny Windows exe that compiles `runtime/spu/spu_interp.c` with the usual stubs (`spu_rdch`/`spu_wrch`/`spu_rchcnt`, `spu_lifted_lookup`, `spu_ls_watch_slow`, `spu_job_prof_enabled`/`spu_job_prof_interp_steps`, `hostprof_interp_done`, `spu_spurs_taskset_syscall`) and a 3-word program `nop; nop; stop 0x33`. In `main`: `ConvertThreadToFiber(NULL)` (scheduler); `CreateFiber(64*1024, worker, &ctxA)`; `SwitchToFiber(worker)` where `worker` runs `spu_interp_run(&ctxA, 0)` (allocates A's cache in A's FLS slot) and switches back; on the scheduler `DeleteFiber(worker)` (must invoke the FLS destructor and free A's cache while the thread continues), then run `spu_interp_run(&ctxB, 0)` on the scheduler and verify stop code 0x33; create a second fiber F2, run F1/F2 interleaved, delete each and run the scheduler again. Expected: all runs return 0x33 with `SPU_STATUS_STOPPED_BY_STOP`, no crash. Build an ASan variant (`clang-cl -fsanitize=address` or MSVC ASan) or run under Debug PageHeap/Application Verifier so touching a freed fiber cache is reported — expected 0 reports. With `-DSPU_INTERP_FAST_TEST_SLOT` the live counter after deleting each worker returns to 1 (scheduler only). Wine implements `CreateFiber`/`SwitchToFiber`/`DeleteFiber` in ntdll; NSBuild can build/run this small exe under `make wine-test` later (not run here; Wine ASan is not available, so the native-Windows ASan/PageHeap run is the memory-safety authority).

## ps3recomp-lbp-pmwait (patch 30; runtime, SPURS PM wait/compute split + A/B knobs; `PS3_PMWAIT_PROF`, `PS3_PM_NOWAKE_GUARD`, `PS3_PM_SLOTCACHE`, `PS3_LOCKLINE_BACKOFF`)

- **Slot / order:** slot 30, applied after slot 29 (`spuinterpfast`), which is
  applied after slot 28 (`hostprof`): `dist-win.sh` preflight `for _p` entry and
  `apply_patch` line after slot 29. The `spuinterpfast` source changes are confined
  to `runtime/spu/spu_interp.c`, so the hunks here are disjoint from it.
  Runtime-only for all backends, NOT in the lift `PATCH_HASH` nor in
  `VK_PATCH_HASH`, no relift needed. Portable: Windows-only calls
  (`QueryPerformanceCounter/Frequency`, `QueryThreadCycleTime`,
  `SwitchToThread`, `GetTickCount64`) are inside `#ifdef _WIN32` / `_MSC_VER`;
  POSIX uses `clock_gettime(CLOCK_MONOTONIC / CLOCK_THREAD_CPUTIME_ID)`,
  `sched_yield`, and a portable pause hint (x86 PAUSE, aarch64 YIELD, else a
  compiler fence). No new host threads, no malloc on the hot path.
- **File:** `docker/patches/ps3recomp-lbp-pmwait.patch` (new
  `runtime/spu/spu_pmwait.h`, new `tools/test_pmwait.py`; implementation
  appended to `runtime/spu/spu_job_prof.c`, which every standalone SPU fixture
  already links, so **no fixture source-list edits**; hooks in
  `runtime/spu/spu_channels.c`, `runtime/spu/spu_coherency.c`,
  `runtime/spu/spurs_policy.c`, `runtime/spu/spu_drain.c`; four inert stubs in
  `runtime/spu/tests/test_spu_coherency.c`, which `#include`s
  `spu_coherency.c` standalone).
- **What `PS3_PMWAIT_PROF=1` measures (off = one cached-int + TLS-byte test per
  hook):**
  - **Wall vs CPU:** `spu_run_with_halt` outermost PM run (`is_pm =
    ctx->policy_mode != 0`) and `spu_run_policy_module` dispatch (includes
    slot acquire/setup/release). Thread CPU = `QueryThreadCycleTime`
    converted with a one-time ~2 ms busy-spin calibration vs QPC on Windows
    (per-thread cycles actually executed, not `GetThreadTimes` 15.6 ms tick
    accounting), `CLOCK_THREAD_CPUTIME_ID` on POSIX; unavailable reports
    `cpu_ok=0` and only wall/site numbers.
  - **Per-second `[PMWAIT]` block** printed by one elected thread at
    run/dispatch end:
    `[PMWAIT] win=..ms qpc=..ms tick_ms=.. pm_runs=../s nested=../s wall_ms/s=..
    wall_avg_ms=.. wall_max_ms=.. cpu_ms/s=.. cpu_avg_ms=.. cpu_max_ms=..
    cpu_pct=.. cpu_ok=1 disp_runs=../s disp_wall_ms/s=.. disp_cpu_ms/s=..
    disp_pct=.. disp_wall_max_ms=.. disp_cpu_max_ms=..` (`win` and `qpc` are
    the same QPC/`CLOCK_MONOTONIC`-derived window; `tick_ms` is the
    `GetTickCount64` delta on Windows, window ms on POSIX).
    Site lines `[PMWAIT] site=<name> calls/s=.. total_ms/s=.. max_ms=..
    avg_us=..` for `lockline` (`spu_lockline_lock` acquire wait),
    `atomic` (`spu_mfc_atomic` total, includes `lockline`), `linehook`
    (taskset/event commit hooks after PUTLLC/PUTLLUC), `dma` (non-atomic
    `MFC_Cmd`), `chanwait` (`spu_ch_wait` park loop), `polslot`
    (`policy_slot`), `polrel` (`policy_slot_release`), `smc`
    (`spu_smc_microstep`). Count line `[PMWAIT] cnt rdch/s=.. evstat=..
    tagstat=.. atomstat=.. dec=.. inmbox=.. sig=.. rchcnt/s=.. rch_evstat=..
    rch_tagupd=.. wrch/s=.. mfccmd=.. evack=.. wrch_tagupd=.. dma_get/s=..
    dma_put/s=.. dma_in_MB/s=.. dma_out_MB/s=.. getllar/s=.. putllc_ok/s=..
    putllc_fail/s=.. putlluc/s=.. ch_skip/s=.. ch_park/s=.. yields/s=..
    irq/s=.. smc/s=..` (`ch_skip` = blocking-style read that returned at once
    because channel blocking is off; all labels are unique).
  - **Snapshot:** `spu_pmwait_read(snap)` returns the cumulative counters
    (relaxed loads; does not consume the report's window maxima).
  - **Cost:** off = one cached test; on = clock reads per site/operation and
    relaxed atomics flushed at run/dispatch end; report once per second, no
    new thread.
- **A/B knobs (each default LEGACY = pre-patch behaviour, independent of
  `PS3_PMWAIT_PROF`; one `[PMWAIT] knob ...` stderr line on first read when
  set):**
  - `PS3_PM_NOWAKE_GUARD=1`: `spu_ch_wake` returns early while `yz_ch_block()`
    is off. Behaviour-identical: only `spu_ch_wait` sleeps on `ch_wait_cv` and
    it returns before sleeping when blocking is off, so no thread can be
    parked there; removes a kernel `WakeAllConditionVariable` from
    `spu_coh_notify_write`, `MFC_WrTagUpdate` and list-stall producers. Off =
    old unconditional wake.
  - `PS3_PM_SLOTCACHE=1`: `spurs_policy.c` caches the `PmSlot*` (and owner)
    per worker thread in a TLS entry recorded at a sequentially consistent
    directory generation. The fast path skips both `s_pm_directory_lock`
    acquisitions per run (slot acquire + release) while the generation is
    unchanged; the directory lock is still taken wherever the directory can
    change (new instance admit, `spurs_policy_release_workload` bump before
    its BUSY test, `spurs_policy_release_instance` retiring wait). User
    refcounts (`users`/`workload_users`/`retiring`) are `__atomic`
    everywhere; the fast path adds a ref, re-validates generation+retiring,
    rolls back under the directory lock on a mismatch, and the release path
    wakes `release_instance`'s CV under the lock only when its decrement
    brings `users` to 0 while `retiring` is set. A thread holds one fast-path
    lease at a time (nested dispatches take the legacy path); the slow path
    records its result in the cache. Off = old double directory-SRW path.
  - `PS3_LOCKLINE_BACKOFF=<n>`: pause/spin budget before `SwitchToThread()`
    (Windows) / `sched_yield()` (POSIX) in `spu_lockline_lock`, default 4096
    (today's count), clamped 1..1048576; invalid text warns once and falls
    back to 4096. The pauses are a bounded exponential burst (1,2,...,64)
    clamped to the remaining budget and interrupted as soon as the lock reads
    free, so the default limit yields after exactly 4096 pauses with a
    per-pause recheck (identical to the legacy loop). Lock semantics are
    unchanged (only the exchange sets the lock). The POSIX branch also gains
    the pause hint and `sched_yield` (previously a bare spin loop).
- **Launcher (`docker/dist-win/LittleBigRecomp.bat`):** sets `if not defined
  PS3_PMWAIT_PROF set "PS3_PMWAIT_PROF=1"` in section 5c after a documented
  `rem` block (the three A/B knobs are left unset = LEGACY and documented for
  the cmd window); adds `[PMWAIT]` to the stats-only `findstr /v` filter. CRLF
  preserved.
- **Sentinel:** `docker/scripts/patchstack-lib.sh`: files
  `runtime/spu/spu_pmwait.h`, `tools/test_pmwait.py`; markers
  `PS3_PMWAIT_PROF`/`PMW_SITE_LOCKLINE` in `runtime/spu/spu_pmwait.h`,
  `spu_pmwait_note_rdch` in `runtime/spu/spu_job_prof.c`,
  `PS3_PM_NOWAKE_GUARD` in `runtime/spu/spu_channels.c`,
  `PS3_PM_SLOTCACHE` in `runtime/spu/spurs_policy.c`,
  `spu_pmwait_lockline_spin` in `runtime/spu/spu_coherency.c`,
  `spu_pmwait_note_interrupt` in `runtime/spu/spu_drain.c`.
- **Fixture wiring / tests:** no source-list edits (implementation lives in
  the already-linked `spu_job_prof.c`); `runtime/spu/tests/test_spu_coherency.c`
  gains the `spu_pmwait_lockline_spin` stub next to the existing pmwait stubs.
  `tools/test_pmwait.py` is a self-contained synthetic test compiling the real
  `spu_job_prof.c`: knob OFF (all hooks inert, zero snapshot, no output),
  knob ON (dispatch/run accounting, nested count, site call/ns/max histogram,
  every channel/atomic/DMA/block/yield/irq/smc counter mapping, second window
  printing the `[PMWAIT]` header/site/cnt block with unique labels),
  `spu_pmwait_parse_spin` table, and the three getters in separate processes
  (defaults, enable, clamp, invalid+warning, one-time knob line).
- **How to disable / roll back:** `set "PS3_PMWAIT_PROF=0"` before launching
  (no rebuild; hooks and output off); each A/B knob is opt-in, leave it unset
  for legacy. To remove the patch: delete its `apply_patch` line, its preflight
  `for _p` entry, the sentinel lines and this row/section; nothing else in the
  stack depends on it.
- **Review state:** reviewed by an independent NSSub+ session (2026-12-18):
  verdict CONDITIONAL, 3 blockers + advisories, all addressed in fix round 1:
  B1 `spu_pmwait_calibrate` now CASes 0->1 (a blind exchange could overwrite a
  finished 2 with 1 and leave a late first caller spinning forever); B2 the
  first printed `[PMWAIT]` window now initialises `s_pmw_prev_tick` so
  `tick_ms` is the window delta instead of system uptime; B3
  `spu_lockline_lock` clamps the exponential pause burst to the remaining
  budget and rechecks `g_lockline` after every pause, so the default is
  exactly the legacy 4096-pause/`SwitchToThread` cadence and release
  visibility (POSIX uses an `atomic_int` exchange/store lock to allow the same
  per-pause recheck). Advisories handled: A2 recycled-PmInstance rollback
  accounting documented in the equivalence comment; A3
  report timestamps and `s_pmw_prev_tick` use atomic loads/stores; A7 header
  wording fixed. A1/A4/A5/A6 remain documented/unchanged (diagnostic-only,
  opt-in knobs). Verified locally: `make patch-check` PASS (all patches in
  order incl. pmwait, reverse-check + sentinels PASS); `make ci-tests` PASS
  (72/0/3); `bash -n` on `dist-win.sh` and `patchstack-lib.sh`; `clang
  --target=x86_64-pc-windows-msvc -fsyntax-only` on the touched C files vs
  the xwin headers; `test_spu_coherency.c` standalone build+run PASS (195/0);
  `test_spurs_scheduler.py` PASS with legacy and with `PS3_PM_SLOTCACHE=1`
  (and with `PS3_PMWAIT_PROF=1`); bat CRLF-only. NOT run: `make pkg`,
  `make wine-test`, `make host-tests`, no Windows/Wine or RTX game run.

## ps3recomp-lbp-spusimd (patch 31; runtime + test, x86 helper SIMD) + littlebigrecomp-win-spusimd (lifted-TU flags)

- **Files:** `docker/patches/ps3recomp-lbp-spusimd.patch` (modifies `runtime/spu/spu_helpers.h`: x86 `spu__x86_perm`/`spu__x86_rot_idx`/`spu__x86_shl_idx` helpers under `#if defined(__SSE4_1__) && !defined(__ARM_NEON) && !defined(SPU_SCALAR_HELPERS) && !defined(SPU_SCALAR_INT) && !defined(SPU_NO_X86_SIMD)` (`SPU_X86_SIMD`), x86 branches for `spu_shlqbyi`, `spu_rotqbyi`, `spu_shlqby`, `spu_rotqby`, `spu_shlqbybi`, `spu_rotqbybi` with the existing scalar `spu_*_ref` fallback unchanged, `SPU_NO_X86_SIMD` also disables the pre-existing SSE4.1 `spu_shufb` path; new `tools/test_spu_simd.py`); `docker/patches/littlebigrecomp-win-spusimd.patch` (`CMakeLists.txt`: `LBP_SPU_COMPILE_OPTIONS "-w;-O2"` plus a `CheckCCompilerFlag`-probed `-msse4.1` for `Clang|GNU`, used as `COMPILE_OPTIONS` for `SPU_SOURCES` only; `-fno-strict-aliasing -fwrapv -ffp-contract=off` target options untouched, no fast-math).
- **Root cause fixed:** the 76 `SPU_SOURCES` objects (75 under `src/spu_gen` + `runtime/spu/spu_dispatch_mt.c`) compiled without `-msse4.1`, so `__SSE4_1__` was undefined and `spu_shufb` ran the 16-iteration scalar byte loop (0 `pshufb` in every lifted object); the six quadword rotate/shift helpers had no x86 fast path at all (NEON only). The runtime TUs already build with `-msse4.1` unconditionally, so this adds no hardware requirement.
- **Order / wiring:** slot 31, applied after `spuinterpfast` (29) and `pmwait` (30) in `dist-win.sh` (current order hostprof 28, spuinterpfast 29, pmwait 30, spusimd 31; `spuinterpfast` touches only `runtime/spu/spu_interp.c`, disjoint from `spu_helpers.h`). Preflight: `ps3recomp-lbp-spusimd.patch` added to the runtime `for _p` loop, `littlebigrecomp-win-spusimd.patch` has its own `[ -f ... ]` check; LBC patch applied after `littlebigrecomp-win-vkcond.patch`. All backends, runtime default ON (pure arithmetic). NOT in `PATCH_HASH` (must not trigger a relift; lift marker remains valid) and not in `VK_PATCH_HASH` (all-backend, like 25-28/30); default `dist-win.sh` build dirs are fresh per run; with `LBP_TMPFS=0` + `LBP_DIST_REUSE=1` the build dir persists, but CMake reconfigures and the changed flags/header mtimes still rebuild the affected lifted objects, so there is no stale-flag hazard.
- **Knobs / kill switch:** none at run time (default ON). Compile-time `-DSPU_NO_X86_SIMD` forces the scalar helpers (also disables the SSE4.1 `spu_shufb` path; covered by `tools/test_spu_simd.py`). The `-msse4.1` flag is only appended when `check_c_compiler_flag` accepts it on Clang/GNU, so arm64/scalar builds keep the old behaviour; aarch64 NEON path untouched. No LS-probe gating (`SPU_LS_NO_PROBES`) is included (separate decision).
- **Bit-exactness:** `tools/test_spu_simd.py` compiles the real header and compares each SIMD helper against its scalar `*_ref` for 2,000,000 random inputs per helper (x86-simd build) plus edge counts `0, 15, 16, 31, 32, 33, -1, -15, -16, -31, -32, large, INT_MIN`, shufb selector sweeps of all 256 values in every lane (every `0x80`/`0xC0`/`0xE0` class), scalar fallback builds (`-DSPU_NO_X86_SIMD`, `-mno-sse4.1`), an assembly check that `-msse4.1` emits `pshufb` and the kill switch emits none, and the existing `test_spu_helpers.c` (63 passed) / `test_spu_shufb.c` (200,000 cases) fixtures. Scratch lifted-function differential (not a repo test): pm_wws + job_00c5 TUs, 6 lifted functions, 200 random SPU contexts each, old header/no `-msse4.1` vs new header/`-msse4.1` — full `spu_context` FNV-1a hashes bit-identical (200/200 seeds); objects show 0 -> 685 (`pm_wws`) and 0 -> 4057 (`job_00c5`) `pshufb` instructions.
- **Fixtures:** no runtime `.c` added, so the hand-written fixture source lists in `tools/test_*.py` / `tests/bench/spu/run_spu_bench.sh` need no edits and still link (all SPU fixture tests pass in `make ci-tests`); `tools/test_spu_simd.py` is auto-discovered by `ci-tests` and also builds/runs `test_spu_helpers.c` and `test_spu_shufb.c` with `-msse4.1`.
- **Measured (Linux clang 22, Ryzen 5 5500, `taskset -c 2`, 200k iters; same bench driver as n2-codegen; host load is noisy, ranges over 3 runs):** helper latency (dependency-chained): `spu_shufb` 41.7-43.8 -> 4.6-4.8 ns (-msse4.1), `spu_rotqbyi` 16.4-17.3 -> 2.8 ns, `spu_shlqbyi` 15.2-16.3 -> 2.8 ns, `spu_rotqby` 6.7-6.8 -> 2.9 ns, `spu_shlqby` 14.3-15.6 -> 2.9 ns. Lifted blocks (base -> `-msse4.1` -> full patch): pm_wws 0x24D0 74.6-79.1 -> 30.8-31.8 -> 24.8-25.9 ns; pm_wws 0x3488 98.3-109.0 -> 48.4-57.1 -> 48.1-55.4 ns; pm_wws 2DF8..2E60 65.6-66.4 -> 62.0-65.9 -> 33.7-35.1 ns; job_00c5 0x4400 2720-3329 -> 1477-1817 -> 1209-1647 ns; job_00c5 0x4938 55.9-60.5 -> 15.7-19.1 -> 13.3-15.1 ns; job_00c5 0x40A0 246-280 -> 237-286 -> 199-237 ns. Honest note: the block numbers vary with host load; the helper ratios are stable and the report's earlier run showed the same relative wins (e.g. 0x4400 ~-47%/-70%).
- **How to disable / roll back:** compile-time `-DSPU_NO_X86_SIMD` restores scalar helpers (no rebuild configuration knob; add it via `CFLAGS`/CMake if testing). To remove the patches: delete their two `apply_patch` lines, preflight entries (`ps3recomp-lbp-spusimd.patch` in the `for _p` loop and the `littlebigrecomp-win-spusimd.patch` check), sentinel file/marker lines (`tools/test_spu_simd.py`, `SPU_X86_SIMD`, `SPU_NO_X86_SIMD`, `spu__x86_perm`, `spu__x86_rot_idx`, `spu__x86_shl_idx`) and this row/section; nothing else in the stack depends on them.
- **Review state:** reviewed by an independent NSSub+ session (2026-12-18): code verified correct (own 5M-case helper differential vs scalar refs + ISA model, 512-seed lifted differential, guard/ABI check, clang-cl CMake probe; `patch-check`, `ci-tests` 73/0/3, `bash -n`, Windows xwin syntax checks and ASan+UBSan all pass); verdict CONDITIONAL for a single blocker — the branch was based pre-patch-29 (`088b83f`) and needed `git merge main` (`5bcb9dd`, patch 29 merged). Fix round 1: merged `main`, resolved `dist-win.sh` (preflight `for _p` list now ... `spuinterpfast` 29, `pmwait` 30, `spusimd` 31; stale slot-29 gap comment removed) and `PATCH_STACK.md` (kept main's row 29 / pmwait section, spusimd section kept last in numeric order 29/30/31); `patchstack-lib.sh` auto-merged with both 29 and 31 sentinels (verified); advisories fixed: review-state bullet newline, 76 `SPU_SOURCES` objects wording (75 under `src/spu_gen` + `spu_dispatch_mt.c`) in the patch comment/row/dist-win, current 29/30/31 order wording, `LBP_TMPFS=0`+reuse build-dir note. Re-verified after merge: `make patch-check` PASS (31 ps3recomp patches + 4 LittleBigRecomp patches in order, reverse-check + sentinels PASS); `make ci-tests` PASS (74 pass, 0 fail, 3 skip, 77 total; `test_spu_simd.py` PASS); `bash -n` OK; `test_spu_simd.py` direct PASS. NOT run: `make pkg`, `make wine-test`, `make host-tests`, no Windows/RTX game run.

## ps3recomp-lbp-spumon (patch 32; runtime, SPU/task monitoring gaps; `[THREADS]` cap/sort/knob, active-run `[SPUJOBS]`, SPU PC publication, `[SPUTASK]`)

- **Files:** `docker/patches/ps3recomp-lbp-spumon.patch` (new
  `tools/test_spumon.py`; edits `runtime/platform/ps3_thread_prof.[ch]`,
  `runtime/diag/hostprof.[ch]`, `runtime/spu/spu_job_prof.[ch]`,
  `runtime/spu/spu_channels.c`, `runtime/spu/spu_context.h`,
  `runtime/spu/spu_drain.c`, `runtime/spu/spu_workload.c`,
  `runtime/ppu/tests/boot_main.cpp`; fixture source-list lines in
  `tools/test_hostprof.py`, `tools/test_pmwait.py`,
  `tools/test_spu_interpreter_ilh.py`, `tests/test_spu_fnms_zero_extended.py`
  and the removed duplicate POSIX stubs in
  `tests/test_spu_fnms_zero_extended.c` link the seam TU). Runtime-only, all
  backends, no new `.c` file.
- **Slot / order:** slot **32**, after slot 31 (`spusimd`) and before slot 33
  (`lsnoprobe`): final order 28 `hostprof`, 29 `spuinterpfast`, 30 `pmwait`,
  31 `spusimd`, 32 `spumon`, 33 `lsnoprobe`. `dist-win.sh` has the preflight
  `for _p` entry (after `spusimd`, before `lsnoprobe`) and the slot-32
  `apply_patch` line; `spumon` has no LittleBigRecomp half. Only depends on 25
  (`diagcounters`), 28 (`hostprof`) and 30 (`pmwait`) context; not in the lift
  `PATCH_HASH` nor in `VK_PATCH_HASH` (no lifter/lift-output change, no
  relift). The patch itself only touches files disjoint from `spusimd`/`lsnoprobe`
  (`spu_context.h` hunk is near the MFC constants, applied after `lsnoprobe`'s
  header gating hunk via context).
- **Problem it fixes (the intro movie's cost was invisible):**
  1. `[THREADS]` printed only 32 rows (ordered by registry claim, not CPU) and
     hid the img=1 `spu-task`, Bink Audio/IO and FMOD threads; `cpu_total`
     summed only the printed rows.
  2. `[SPUJOBS]` (per-image and per-binary `jobbin`) only accounted a run at
     `run_end`, so the Bink decoder's persistent `spu-task` host thread (which
     never returns) showed nothing in either table.
  3. `[GPROF2]` could not name SPU-side hotspots: `hostprof_spu_set_pc` was
     called only at `spu_indirect_branch` and run entry.
  4. There was no per-spu-task counter line (DMA/channel/lockline rates) for
     the persistent task.
- **What changed (all behind existing knobs; off = unchanged output):**
  - **`[THREADS]` (`PS3_THREAD_PROF=1`):** registry/row cap raised 64 -> 128
    (`PS3_THREAD_PROF_MAX`), the printer no longer breaks at 32 rows, and
    `cpu_total` sums every live registered thread. Rows are sorted by `cpu%`
    descending (unknown CPU last, deterministic tie-break) by
    `ps3_threads_select_rows()`, and at most `PS3_THREADS_MAX` rows are printed
    per second (default **48**, clamped 1..128; garbage/negative/trailing junk
    warns once and uses 48). Main (guest tid 1) is always printed: if it is not
    in the top N it takes the last slot, otherwise the top N CPU threads print.
    Summary gains `shown=<n> hidden=<n>` (`rows=` remains the trow-row count).
    `spu_workload.c` names async SPU worker threads `spu-task img=<id>` (format
    gated on `ps3_thread_prof_enabled()`; e.g. `spu-task img=1`).
  - **Active-run accounting (`[SPUJOBS]`, `PS3_SPUJOB_PROF=1` +
    `PS3_HOSTPROF=1`):**
    - Per-image (`spu_job_prof.c`): `spu_job_prof_run_begin` claims an
      active-run slot with the start wall stamp and a cheap thread CPU
      identity; `spu_job_prof_active_tick()` (reporter, once per second) credits
      each still-active run's wall delta into `ns_sum`/`busy_ns` and its thread
      CPU delta at the tick into `cpu_ns`. `run_end` adds only the remainder
      (`dt_ns - ticked wall`), so ticks + remainder == full run duration (no
      double counting). Rows print `active=<count> cpu_ms/s=<x>`.
    - Per-binary `jobbin` (`hostprof.c`): same scheme; `hostprof_jobs_tick()`
      credits active jobs, `hostprof_job_read` reports `active=1` when a
      matching run is live, `hostprof_job_end` adds the wall remainder;
      `hostprof_job_active_for_thread(htid, ...)` exposes the active job for
      `[SPUTASK]`. The `jobbin` line gains `active=<0|1> cpu_ms/s=<x>` and is
      emitted for active rows even with `runs=0/s`. JOB records are skipped
      until both image and bin are set (no stray `(-1)`/`bin=0` rows).
  - **Thread CPU time / portability (fix round 1 B1/B4):** the per-thread CPU
    clock identity lives in `runtime/platform/ps3_thread_prof.c`
    (`ps3_thread_cpu_id_self`/`_read`/`_release`): Windows stores the 32-bit
    tid and only opens `OpenThread`/`GetThreadTimes`/`CloseHandle` when a 1 Hz
    tick reads an active task (no per-run handle open/end); Linux stores
    `pthread_getcpuclockid(CLOCK_THREAD_CPUTIME_ID)` and reads with
    `clock_gettime`; macOS/generic POSIX/embedded return `ok=0` (compile-safe
    fallback, CPU reported as 0/unknown; no unguarded `pthread_getcpuclockid`).
    `hostprof_thread_id()` is truncated to the same 32-bit width as
    `GetCurrentThreadId()`/the registry on every platform. CPU is sampled only
    at the 1 Hz tick for active runs (first tick baseline, later ticks delta);
    no end-of-run CPU read. Windows `GetThreadTimes` granularity is 100 ns
    units / ~15.6 ms kernel tick, so `cpu_ms/s` is quantized there (open
    documentation note, not a bug).
  - **SPU PC publication (`PS3_HOSTPROF=1`):** `hostprof_spu_set_pc` is a
    single relaxed store with no inner knob check. Callers test the inline
    cached flag `hostprof_is_on()` once (one relaxed load + branch when off,
    spumon B2; `extern int g_hostprof_on` set atomically by
    `hostprof_enabled()`, initialised once at boot_main startup before worker
    threads). Published from `spu_indirect_branch`, `spu_task_launch_check`
    (trampoline hop / drain entry), `spu_drain_call` entry, every 64th channel
    op and `spu_ch_wait`.
  - **`[SPUTASK]` (`PS3_HOSTPROF=1`):** one line per second for every live
    `spu-task*` thread with an active hostprof `THREAD` job:
    `[SPUTASK] t=.. img=<id> htid=0x.. cpu=<..%|-> dma_get_MB/s=.. dma_put_MB/s=..
    dma_get/s=.. dma_put/s=.. ch_waits/s=.. lockline/s=..`. Counters are
    thread-local and folded into the 64-byte-padded slot on the 64-op channel
    boundary / channel wait / publish-pop (no locked RMW per DMA/lockline, no
    false sharing; spumon B4). MFC commands are classified by the CBEA
    command family bits via `spu_mfc_dma_class()` in `spu_context.h`
    (`cmd & 0xE0`: GET family 0x40..0x5F, PUT/PUTR family 0x20..0x3F incl.
    putr/putrb/putrf/putrl/putrlb/putrlf 0x30..0x36 and the start/s variants;
    SNDSIG/SDCR/BARRIER/EIEIO/SYNC/atomics and reserved families count nothing
    and never add stale `mfc_size`, spumon B3 + round-2 blocker 1; full 0..255
    table tested against an independent family reference). `[SPUTASK]` resets
    baselines while a task is inactive and prints `cpu=-` / 0 deltas on the
    first tick after activation (A1). `hostprof_spu_pop()` clears
    `htid`/`pc`/`image_id` before releasing the slot state with release
    ordering, so a new claimant's acquire CAS cannot have its fields zeroed
    after publish (round-2 blocker 2; protocol documented in the code).
  - **Knobs/defaults:** no new always-on cost. `PS3_THREAD_PROF`,
    `PS3_HOSTPROF`, `PS3_SPUJOB_PROF` stay the master gates (runtime default
    OFF; launcher sets them ON); `PS3_THREADS_MAX` default 48 (launcher sets 48
    via `if not defined`). With all knobs unset runtime output is unchanged.
- **Launcher (`docker/dist-win/LittleBigRecomp.bat`):** documents the changes
  in the `[THREADS]`/`[SPUJOBS]`/`[GPROF2]` blocks, adds
  `if not defined PS3_THREADS_MAX set "PS3_THREADS_MAX=48"`, documents
  `[SPUTASK]`, and adds `[SPUTASK]` to the stats-only `findstr /v` filter.
  CRLF preserved.
- **Cost / 4-core:** off = one inline relaxed load + branch per hook (no
  out-of-line `hostprof_enabled()` call on the channel/drain hot path); on =
  one relaxed PC store per sample, thread-local counter adds per DMA/lockline
  event folded once per 64 ops/wait, one non-locked owner write per flushed
  counter, one thread CPU read per active run/job per second and no per-run
  handle open/end. No new host thread, no malloc in hooks; active slots use the
  brief 2<->3 CAS handshake (yield if the 1 Hz tick holds it).
- **Fixture wiring / tests:** no new `.c` file, but `hostprof.c`/`spu_job_prof.c`
  now call the `ps3_thread_prof` seam, so `tools/test_hostprof.py`,
  `tools/test_pmwait.py`, `tools/test_spu_interpreter_ilh.py` and
  `tests/test_spu_fnms_zero_extended.py` add `ps3_thread_prof.c` +
  `win32_compat.c` (`-pthread -lm`) to their hand-written source lists, and
  `tests/test_spu_fnms_zero_extended.c` drops its now-duplicate
  `GetFileAttributesA`/`GetLastError`/`SetLastError` stubs
  (`runtime/platform/win32_compat.c` supplies them); the other fixtures
  already linked the seam. The CMake ctest fixture
  `tests/test_spu_fnms_zero_extended.py` was missed by the original round
  because `make ci-tests` only globbed `tools/test_*.py` (78 files), while
  this script is registered by `CMakeLists.txt` `add_test` and ran only in
  the `make linux-vk-patched` ctest (where it failed to link with undefined
  `ps3_thread_cpu_id_self/_read/_release`); `docker/scripts/ci-tests.sh` now
  discovers `tools/test_*.py` + `tests/test_*.py` (and defaults `CC=clang`
  when unset so the `-fsanitize=undefined` fixture links on hosts whose gcc
  lacks the libubsan runtime). `tools/test_spumon.py`
  covers row cap/sorting (`PS3_THREADS_MAX` parsing/clamps/warnings, main
  forced in, unknown CPU last, ties), `set_pc` publication + nested publish/pop
  + TLS-batched/flushed event counters, exact MFC GET/PUT classification table
  (`spu_mfc_dma_class`), per-image and `jobbin` active-run accounting (wall +
  tick-sampled CPU, `active=1`, end remainder exact/no double counting, nested
  runs), and static source guards (seam use, no direct
  `pthread_getcpuclockid` in hostprof/spu_job_prof, inline off checks, padded
  slots, non-locked counters, exact classifier, spu-task naming, boot_main
  ticks/`[SPUTASK]`). `test_hostprof.py`, `test_diagcounters.py`,
  `test_pmwait.py`, `test_spu_interpreter_handoff.py`,
  `test_spu_interp_fast.py`, `test_spu_interpreter_ilh.py`,
  `test_spu_context_registries.py`, `test_spurs_scheduler.py`,
  `test_spu_sdcrz.py`, `test_spu_machine_status.py` pass.
- **Sentinel:** `docker/scripts/patchstack-lib.sh`: file `tools/test_spumon.py`;
  markers `PS3_THREADS_MAX` and `ps3_threads_select_rows` in
  `runtime/platform/ps3_thread_prof.c`, `spu-task img=%d` in
  `runtime/spu/spu_workload.c`, `spu_job_prof_active_tick` in
  `runtime/spu/spu_job_prof.c`, `hostprof_jobs_tick` in
  `runtime/diag/hostprof.c`, `hostprof_spu_event` in
  `runtime/spu/spu_channels.c`, `hostprof_spu_set_pc` in
  `runtime/spu/spu_drain.c`, `SPUTASK` in `runtime/ppu/tests/boot_main.cpp`.
- **How to disable / roll back:** unset `PS3_THREADS_MAX` (default 48) or set
  `PS3_HOSTPROF=0`/`PS3_SPUJOB_PROF=0`/`PS3_THREAD_PROF=0` (no rebuild).
  To remove the patch: delete its `apply_patch` line, its preflight `for _p`
  entry, the sentinel lines and this row/section (restore `lsnoprobe`'s
  adjacency to `spusimd` if desired).
- **Review state:** fix round 1 (2026-12-18) addresses reviewer verdict
  CONDITIONAL at fe2b74b: **B1** unguarded `pthread_getcpuclockid` + 32/64-bit
  htid mismatch -> portable `ps3_thread_prof` seam helper with `ok=0` fallback
  on platforms without a per-thread CPU clock, identical 32-bit htid
  everywhere; **B2** out-of-line `hostprof_enabled()` on hot hooks and double
  checks in `set_pc`/`event` -> `g_hostprof_on` + inline `hostprof_is_on()`
  one predictable branch per hook, callers pass/check once, `set_pc`/`event`
  check only the thread-local slot; **B3** `(v & 0x40)` misclassified
  barriers/sync/sndsig/sdcrz -> `spu_mfc_dma_class()` exact opcode classes, no
  stale-size bytes for non-DMA, unit-tested; **B4** locked RMW per DMA/lockline
  + false sharing + per-run `OpenThread`/`GetThreadTimes` -> TLS local event
  deltas folded on 64-op/wait/publish-pop boundaries, 64-byte padded `hp_spu_slot`,
  no locked RMW removed, CPU sampled only at the 1 Hz tick for active runs.
  Advisories: A1 baselines reset/`cpu=-` first tick; A2 skip JOB until bin set;
  A3 name formatting gated; A4 dead field removed; A5 header comment fixed;
  A6 Windows `GetThreadTimes` quantization documented; A7 atomic lazy init for
  `hostprof_enabled`/`spu_job_prof_enabled`/`ps3_thread_prof_enabled`; A8
  review state/count updated after merge.
  Verified after merge with main (patch 31 `spusimd` + patch 33 `lsnoprobe`):
  `bash -n` all `docker/scripts/**/*.sh`; `make patch-check` PASS (all patches
  in order 28..32..33, reverse-check + sentinels + docs PASS); `nice -n 19 make
  ci-tests` PASS **75 pass / 0 fail / 3 skip (78 total)**; `test_spumon.py`
  PASS plain and clang ASan+UBSan; Windows xwin `clang`/`clang++`
  `-fsyntax-only` rc=0 on all touched TUs incl. `boot_main.cpp`; non-Linux
  POSIX branch compiled with `-U__linux__` (macOS sysroot unavailable here;
  Darwin build not run); bat CRLF-only ASCII. NOT run: `make pkg`,
  `make wine-test`, `make host-tests`, no Windows/RTX game run.
  Fix round 2 (2026-12-18) addresses re-review CONDITIONAL at baf4748 with
  2 blockers: **R2-B1** `spu_mfc_dma_class()` `cmd & 0xF8` dropped valid
  `putr`/`putr*` result-hint DMA opcodes 0x30..0x36 (and start/s variants) ->
  uses the CBEA family mask `cmd & 0xE0` (GET family 0x40..0x5F, PUT/PUTR
  family 0x20..0x3F; SNDSIG/SDCR/barrier/EIEIO/SYNC/atomics/reserved stay 0)
  with an exhaustive 0..255 table test against an independent family
  reference in `tools/test_spumon.py`; **R2-B2** `hostprof_spu_pop()` released
  slot state 0 before clearing `htid`/`pc`/`image_id` (new claimant could be
  zeroed after publish) -> clears fields FIRST then release-stores state 0,
  claim/teardown ordering protocol documented in the code and source-guarded.
  Advisories taken: `spu_mfc_atomic` fixture wrapper marked maybe-unused;
  `jp_active_begin` skips claiming a slot past `JP_ACTIVE_STACK` (no leaked
  slot); `hostprof_jobs_tick` no longer counts skipped JOB records. Merged
  current main `bd1a5af` (docs-only + parked vkdirect) cleanly; re-verified:
  `bash -n` all `docker/**/*.sh`; `make patch-check` PASS (order 28..32..33,
  reverse-check/sentinels/docs); `nice -n 19 make ci-tests` PASS **75 pass /
  0 fail / 3 skip (78 total)**; `test_spumon.py` plain + clang ASan+UBSan +
  TSan PASS; Windows xwin syntax rc=0 on the six C TUs + `boot_main.cpp`;
  generic non-Linux POSIX branch `-U__linux__` rc=0; bat CRLF-only ASCII.
  Fix round 3 (2026-12-18, after `make linux-vk-patched` merged): the new
  patched-tree ctest gate failed `spu_fnms_zero_extended` link with undefined
  `ps3_thread_cpu_id_self/_read/_release` because this patch missed the
  fixture list in `tests/test_spu_fnms_zero_extended.py` (the host
  `make ci-tests` blind spot: it only globbed `tools/test_*.py`, while this
  CMake `add_test` fixture only ran under `make linux-vk-patched` ctest).
  Fixed: the fixture now adds `runtime/platform/ps3_thread_prof.c` +
  `runtime/platform/win32_compat.c` (`-pthread`), and
  `tests/test_spu_fnms_zero_extended.c` drops its now-duplicate `GetFileAttributesA`/
  `GetLastError`/`SetLastError` stubs; `docker/scripts/ci-tests.sh` now runs
  `tools/test_*.py` + `tests/test_*.py` (defaulting `CC=clang` when unset so
  the UBSan fixture links on hosts whose gcc lacks libubsan). Verified:
  `make patch-check` PASS (all patches in order); `nice -n 19 make ci-tests`
  PASS **76 pass / 0 fail / 4 skip (80 total)** with
  `tests/test_spu_fnms_zero_extended.py` PASS (16164 checks, 0 failures,
  ~69 s suite); `nice -n 19 make linux-vk-patched` PASS MODE=full, ctest
  **11/11**, 0 failed (`spu_fnms_zero_extended` 6.58 s); `bash -n` all
  `docker/scripts/**/*.sh` OK. NOT run: `tests/bench/spu/run_spu_bench.sh`
  (generator needs `tests/conformance/spu/spu_ops.py`, absent from the
  snapshot; its source list already names `ps3_thread_prof.c`), `make pkg`,
  `make wine-test`, no Windows/RTX game run.

## ps3recomp-lbp-lsnoprobe (patch 33; lifted-TU diagnostic probes compiled out + littlebigrecomp-win-lsnoprobe)

- **Goal / change:** the lifted SPU TUs compile the per-LS-access diagnostic probes/watchpoints out of the shipped build, cutting most of the probe gate work and cold-call scaffolding in `spu_ls_read128`/`spu_ls_write128`. Those hooks are **pure diagnostics** (they only print/log; no state used by execution is updated). The runtime TUs keep every diagnostic and env knob; `LBP_SPU_PROBES=1` restores the lifted-TU probes.
- **Files:**
  - `docker/patches/ps3recomp-lbp-lsnoprobe.patch` (`runtime/spu/spu_context.h`: `SPU_LS_NO_PROBES` gates the per-LS probe globals/definitions and the call sites in `spu_ls_watch_hit2`, `spu_ls_read128`, `spu_ls_write128`; `runtime/spu/spu_channels.c`: `SPU_LIFTED_NO_PROBES` adds `spu_ls_probes_startup_warn()` called once from `spu_register_function`).
  - `docker/patches/littlebigrecomp-win-lsnoprobe.patch` (`LittleBigRecomp/CMakeLists.txt`: `option(LBP_SPU_PROBES ... OFF)` and, when OFF, `set_property(SOURCE ${SPU_SOURCES} APPEND PROPERTY COMPILE_DEFINITIONS SPU_LS_NO_PROBES)` for the 76 `SPU_SOURCES` lifted SPU objects plus `target_compile_definitions(ps3recomp_runtime PRIVATE SPU_LIFTED_NO_PROBES)` for the startup warning line). The block is appended after the existing `SPU_SOURCES` `set_source_files_properties` call, because that call's `COMPILE_DEFINITIONS SPU_USE_DISPATCH_MT` **replaces** the property if it runs later (verified: an earlier APPEND was lost); the patch uses a 1-line `endif()` context so it applies cleanly both before and after `littlebigrecomp-win-spusimd.patch` (tested both orders).
- **Order / slot:** slot 33, applied after slot 32 `spumon` (which follows slot 31 `spusimd`, itself after `spuinterpfast` 29 and `pmwait` 30); `spumon` has no LittleBigRecomp half (the LBC patches are slot 31 `spusimd` then slot 33 `lsnoprobe`). Preflight: `ps3recomp-lbp-lsnoprobe.patch` appended to the runtime `for _p` list, `littlebigrecomp-win-lsnoprobe.patch` has its own `[ -f ... ]` check. All backends; compile definitions/header gating only, so NOT in `PATCH_HASH` or `VK_PATCH_HASH` (see above) and no relift.
- **Compile switch / knob:** `make dist-win LBP_SPU_PROBES=1` (also `make pkg LBP_SPU_PROBES=1`, or `cmake -DLBP_SPU_PROBES=ON`) keeps the probes in the lifted SPU TUs; default `0` compiles them out. `dist-win.sh` validates `LBP_SPU_PROBES` in `{0,1}`, logs the choice, passes `-DLBP_SPU_PROBES=$SPU_PROBES_CMAKE` to CMake and records `spu_ls_probes=<0|1>` in `build-info.txt`; the host wrapper forwards `LBP_SPU_PROBES` to the container. No runtime knob changes behaviour except the one startup warning line (below); no launcher change.
- **Hook classification (post-patch `file:line`; diagnostic vs functional):**

  | Hook | Location | Class | Gate / effect |
  |---|---|---|---|
  | `spu_ls_watch_hit2` / `spu_ls_watch_hit` (`g_spu_ls_watch_n` gate; `SPU_LS_WATCH` watchpoint) | `runtime/spu/spu_context.h:48-59` | DIAGNOSTIC only (logs `[spu-watch ...]`) | **Gated**: body compiles to `(void)` casts under `SPU_LS_NO_PROBES`; both `spu_ls_read128`/`write128` call sites also gated (`:561-563`, `:665-667`). |
  | `g_spu_ls_probe`, `g_spu_smc_watch`, `g_wws_code_probe`, `g_wws_read_probe` + `spu_ls_read_probe` (`SPU_LS_LOWREAD`, WWS `bufferSetArray` read probe) | `runtime/spu/spu_context.h:503-550` | DIAGNOSTIC only (prints `[spu-lowread]`/`[wws-res]`) | **Gated**: globals and static cold function are inside `#ifndef SPU_LS_NO_PROBES`; call site `:555-558` gated. Runtime TU still defines the weak globals. |
  | `spu_ls_write_probe_pre` (WWS policy `LS[0x1320]` code-buffer probe, image 2 + policy mode) | `runtime/spu/spu_context.h:582-610` | DIAGNOSTIC only (prints `[wws-code]`) | **Gated**: definition + call site `:647-650`. |
  | `spu_ls_write_probe_smc` (`SPU_SMC_WATCH`/`SPU_SMC_LO`/`SPU_SMC_HI` store detector) | `runtime/spu/spu_context.h:612-635` | DIAGNOSTIC only (logs `[spu-SMC]` on writes; the real SMC mechanism is `spu_smc_microstep`, below) | **Gated**: definition + call site `:668-669`. |
  | `g_spu_ls_watch_n` / `s_spu_ls_watch` / `spu_ls_watch_list` / `spu_ls_watch_slow` (watch list, slow printer) | `runtime/spu/spu_channels.c:117-156` | DIAGNOSTIC support (runtime) | **Kept** (runtime/channels/DMA/tests use it; consumed by interpreter legacy loop, DMA GET watch, and unit fixtures). |
  | `spu_smc_microstep` (micro-interpreter for runtime-generated LS stub code reached by unlifted-LS dispatch) | `runtime/spu/spu_channels.c:2090`, called `:2841` | **FUNCTIONAL** (executes runtime-generated stub code; not a probe) | **Kept**, never gated. |
  | DMA GET `SPU_SMC_WATCH` log + `SPU_LS_WATCH` watch on DMA GET (`spu_ls_watch_list`) | `runtime/spu/spu_dma.h:635-664` | DIAGNOSTIC (runtime DMA TU) | **Kept** (runtime keeps full diagnostics; `SPU_LS_WATCH` still fires for DMA-delivered LS writes under `LBP_SPU_PROBES=1` in lifted code and in runtime DMA regardless). |
  | Interpreter legacy LS access (`spu_ls_read128/write128` from `spu_interp.c`) and fast interpreter LS accessors `spu_fast_ls_read128/write128` | `runtime/spu/spu_interp.c:137,141` (legacy, uses runtime header probes) / `:620,640` (fast, probes provably off; eligibility at `:672-683` rejects the knobs/policy mode) | Runtime diagnostics / functional fast path | **Kept**; runtime TU never defines `SPU_LS_NO_PROBES`. `SPU_LS_LOWREAD`/`SPU_LS_WATCH`/`SPU_SMC_WATCH` still force the legacy loop and work for interpreted images. |
  | `YDKJ_SPU_TRACE`, `SPU_STEPCAP`, `YDKJ_CRI_GATE1TRACE` (interpreter PC ring/dump) | `runtime/spu/spu_interp.c:1274-1300,1325-1335` (env check `:677-679`) | DIAGNOSTIC, interpreter-only | **Kept** (still work; not per-LS, not gated). |
  | `SPU_ATOMTRACE`, `SPU_POLLTRACE`, `YDKJ_POLTRACE` and other YDKJ channel/DMA traces | `runtime/spu/spu_channels.c:492,503,509,1145,1343,2381,2392`; `runtime/spu/spu_dma.h` (e.g. `YDKJ_DMA_IMG`, `SPU_DMATRACE*`) | DIAGNOSTIC (runtime TUs) | **Kept** (runtime diagnostics untouched). |
  | `SPU_TRACE`/`SPU_TRACE_*` line trace (`spu_trace_pc`/`spu_trace_rt`) | `runtime/spu/spu_channels.c:2940-3005` | DIAGNOSTIC (only emitted if the lifter was run with `--trace`; this lift emits none) | **Kept** (not per-LS probe; no lifted-TU call sites in this lift). |
  | `SPU_PCHIST` trampoline-hop bucket counter | `runtime/spu/spu_context.h:830-868`, called in `SPU_DRAIN` `:902` | DIAGNOSTIC (per hop, in the inline header used by lifted TUs) | **Kept** (not per-LS; still works; separate trampoline-hop optimization candidate). |
  | `SPU_DRAIN` hooks `spu_depth_guard`, `spu_tailret_enabled`, `yz_lockstep_tick`, `spu_task_launch_check`, `spu_take_interrupt`, `g_spu_trampoline_fn`/`g_spu_pch` | `runtime/spu/spu_context.h:879-907` | **FUNCTIONAL** (host stack/recursion guard, tail-return semantics, SPURS task launch, interrupt dispatch, lockstep) | **Kept**; never gated. |
  | `SPU_FLOATFIX_STATS` FP-lane fix-up tally | `runtime/spu/spu_helpers.h:684,707-710,756-769` (inline, used by lifted TUs) | DIAGNOSTIC (per-FP-op lane accounting) | **Kept** (not per-LS; still works; separate decision). |
  | `PS3_SPU_PCWATCH` indirect-branch PC ring | `runtime/spu/spu_dispatch_mt.c:27-45` | DIAGNOSTIC (per indirect branch) | **Kept** (not per-LS; still works). |
  | `SPU_LS_DUMP` job-end LS dump | `runtime/spu/spu_workload.c:787-796` | DIAGNOSTIC (job end, runtime) | **Kept**. |
  | `SPU_STEPTRACE`/`SPU_STEPTRACE_FROM`/`SPU_EXITTRACE`/`SPU_NO_LS0_END`/`SPU_JOBDRAIN` | `runtime/spu/spu_drain.c:72-124` | DIAGNOSTIC / functional job-exit guard (`SPU_NO_LS0_END` gates the LS-0 job-complete halt, default off) | **Kept** (runtime drain; not LS-access probes). |

- **Diagnostics that change in the default build (`LBP_SPU_PROBES=0`):** `SPU_LS_WATCH`, `SPU_LS_LOWREAD`, `SPU_SMC_WATCH` (with `SPU_SMC_LO`/`SPU_SMC_HI`) no longer observe accesses inside lifted SPU code (the 75 `src/spu_gen` TUs + `spu_dispatch_mt.c`); they remain active in the runtime interpreter's legacy loop (fast interpreter disables itself when these env vars are set), unlifted-LS microsteps and the runtime DMA GET path. The always-on WWS policy-mode probes (`[wws-res]` `bufferSetArray` reads and `[wws-code]` `LS[0x1320]` writes) are compiled out of the lifted `pm_wws` module too (no env knob; restore with `LBP_SPU_PROBES=1`). All other documented SPU knobs listed above keep working. To make the loss visible, `spu_channels.c` prints one line at the first `spu_register_function` (startup) per set compiled-out knob when `SPU_LIFTED_NO_PROBES` is defined: `[SPU] SPU_LS_WATCH requested but probes are compiled out (build with LBP_SPU_PROBES=1)` (same format for `SPU_LS_LOWREAD` / `SPU_SMC_WATCH`). `docs/DIAGNOSTICS.md` (submodule snapshot) and PROJECT.md section 10 are unchanged: the knobs still exist in runtime TUs; this section is the note that lifted-code coverage requires `LBP_SPU_PROBES=1`.
- **Sentinels / wiring:** `docker/scripts/patchstack-lib.sh` asserts markers `SPU_LS_NO_PROBES:runtime/spu/spu_context.h`, `SPU_LIFTED_NO_PROBES:runtime/spu/spu_channels.c`, `spu_ls_probes_startup_warn:runtime/spu/spu_channels.c` (no new files, so no new file-list entry and no fixture source-list edits). `docker/scripts/container/dist-win.sh` preflight/apply lines (slot 31 `spusimd`, slot 32 `spumon`, slot 33 `lsnoprobe`; LBC slot 31 `spusimd` then slot 33 `lsnoprobe`); host wrapper `docker/scripts/dist-win.sh` and `docker/scripts/pkg.sh` forward `LBP_SPU_PROBES`; `docker/scripts/help.sh` + `docker/README.md` document it.
- **Fixtures / CI:** no `runtime/spu` source list in `tools/test_*.py` changes (no new TU); `test_spu_program_pipeline.py` extracts the registry chunk of `spu_channels.c` between `typedef void (*spu_fn)` and `/* Which image registered`, where the new `SPU_LIFTED_NO_PROBES` block is compiled out in that fixture because the macro is not defined there. The hook classification table above is documentation only; no repo test was added by this patch (with patch 31's `test_spu_simd.py` the merged suite is 74 pass / 0 fail / 3 skip, 77 total).
- **How to disable / roll back:** no runtime knob (the warning line only prints when a compiled-out knob is set). To restore lifted-code probes without reverting: `LBP_SPU_PROBES=1 make dist-win` (or `cmake -DLBP_SPU_PROBES=ON`). To remove the patch: delete the two `apply_patch` lines, the preflight entries (`ps3recomp-lbp-lsnoprobe.patch` in the `for _p` loop, the `littlebigrecomp-win-lsnoprobe.patch` check), the `LBP_SPU_PROBES` forwarding/validation/CMake arg/build-info/help/README lines, the three sentinel markers and this row/section; nothing else in the stack depends on them.
- **Measured (honest, this host):**
  - **Object size (Linux clang 22 `-O2` lifted flags, no `-msse4.1`; probe-on -> probe-off):** `pm_wws` 303,168 -> 196,440 B (-35.2%); `job_007B8180` 5,793,728 -> 4,143,552 B (-28.5%); `jobmod_00c5` 1,073,584 -> 732,192 B (-31.8%); `jobmod_0358` 218,224 -> 149,120 B (-31.7%); `spu_0000` (binkspu) 4,047,288 -> 2,455,128 B (-39.3%); `spu_0001` (FmodSpuDsp) 47,888 -> 30,264 B (-36.8%); sample total 11,483,880 -> 7,706,696 B (-32.9%). The shipped 75 `src/spu_gen` objects are 52,618,669 B (50.18 MiB) baseline, so ~-32.9% implies roughly 35 MB of objects; the final linked Windows exe text size change was NOT measured here (no Windows link in this task; the n2 report's "-17 MB exe text" remains an estimate).
  - **Lifted-function differential:** 8 real lifted functions / 5 TUs (`pm_wws` 0x24D0/0x3488, `jobmod_0358` 0x4B34, `jobmod_4429` 0x6318, `spu_0001` 0x3C0/0x4A0/0x4D0, `job_007B8180` 0x20B40), full `spu_context` (incl. 256 KB LS, pointer fields normalised) FNV-1a hash with three builds (pre-patch header; patched header without macro; patched header with `SPU_LS_NO_PROBES`): 512 seeds base 0x7A5F1E2D3C4B6A80 -> all three `0xBDF73C4572D8245D`; 300 seeds base 0x2C94B0E7D15A638F -> all three `0x4D7F49E6A7A549B3`; 256 seeds base 0x7A5F1E2D3C4B6A80 -> all three `0xEFF07B4C87983E66`. No mismatches.
  - **Probe sites removed:** all `spu_gen` source has 35,915 `spu_ls_read128(` + 20,018 `spu_ls_write128(` call sites (55,933 LS accesses) = 131,884 statically compiled-out probe gate checks (2 per read: read probe + watch; 3 per write: WWS pre-probe + watch + SMC); plus the 5 weak/undefined gate symbols and 3 cold probe function bodies per lifted TU. Sample obj census probe-on -> probe-off (objdump gate-symbol refs / probe-call refs / gate symbols): `pm_wws` 1023/494/5 -> 0/0/0; `job_007B8180` 15072/6535/5 -> 0/0/0; `jobmod_00c5` 3123/1447/5 -> 0/0/0; `jobmod_0358` 612/343/5 -> 0/0/0; `spu_0000` 14302/6176/5 -> 0/0/0; `spu_0001` 120/131/5 -> 0/0/0.
  - **Per-function speed (Linux clang 22, Ryzen 5 5500, `nice -n 19 taskset -c 2`, 200k iters, 3 alternating reps; probe-on -> probe-off; lifted flags current branch without `-msse4.1`):** `pm_wws` 0x242C 52.3-53.7 -> 47.3-48.2 ns (-10%); `pm_wws` 2DF8..2E60 chain 46.9-48.3 -> 44.4-45.6 (-6%); `pm_wws` 0x3488 53.5-53.9 -> 50.0-50.1 (-7%); `pm_wws` 0x24D0 43.5-45.3 -> 42.6-45.3 (~-1%, noisy); `pm_wws` 0x2340 15.9-16.2 -> 15.7-15.8 (-1.5%); `job_00c5` 0x40A0 125.9-126.1 -> 127.3-127.6 (+1%, layout/noise); `job_00c5` 0x4400 1566-1576 -> 1594-1618 (~+1.7% slower in this scalar build, layout noise in a call/permute-bound block); `job_00c5` 0x4938 33.6-34.4 -> 38.4-41.5 (noisy, up). Rebuilt with `-msse4.1` on the lifted TUs (the flag patch 31 adds; still without patch 31's x86 rot helpers): `pm_wws` 0x242C 80.6 -> 74.4 (-7.7%), 2DF8..2E60 62.6 -> 54.6 (-12.8%), 0x3488 53.1 -> 50.6 (-4.7%), 0x24D0 30.5 -> 30.9 (~flat), `job_00c5` 0x4400 1867 -> 1804 (-3.4%), 0x4938 16.75 -> 16.45 (-1.8%), 0x40A0 ~270 both. Helper loop bench: `spu_ls_write128` 0.76 -> 0.51 ns/op (-33%); the constant-address `spu_ls_read128` loop was hoisted to 0.00 ns when probes compile out (not a comparable number). Honest conclusion: the policy-module blocks gain ~5-13%, job-module blocks 0-3.5% (or noise), object size drops ~1/3; the movie/game-level "10-15%" is NOT confirmed by this function-level bench (it was an n2 estimate) and should be re-measured in the merged package.
- **Review state:** reviewed by an independent NSSub+ session (2026-12-18): verdict **PASS (0 blockers)** at `a9b0a50`; fix round 1 merged main `b2d5913` (patch 31 `spusimd`; slot 32 `spumon` added at merge between 31 and 33), resolved `docker/scripts/container/dist-win.sh` (preflight/apply: ... `pmwait` 30, `spusimd` 31, slot-32 `SLOT GAP` note, `lsnoprobe` 33; LBC `littlebigrecomp-win-spusimd` then `littlebigrecomp-win-lsnoprobe`), `docker/scripts/patchstack-lib.sh` (spusimd 5 + lsnoprobe 3 sentinel markers, `test_spu_simd.py` file) and `docs/PATCH_STACK.md` (rows/sections 31 then 33 at review time; spumon 32 inserted between them at merge), then re-verified on the merged tree: `bash -n` OK; `make patch-check` PASS (37 patches: 32 ps3recomp + 5 LBC in order; reverse-check, targets, sentinels, docs); `nice -n 19 make ci-tests` PASS **74 pass / 0 fail / 3 skip (77 total)**; clang-cl `--target=x86_64-pc-windows-msvc /Zs /TC /std:c17` vs `~/.local/share/xwin` rc=0 on `spu_interp.c`, `spu_channels.c` (default + `-DSPU_LIFTED_NO_PROBES`), `spu_dispatch_mt.c` (`-DSPU_USE_DISPATCH_MT -DSPU_LS_NO_PROBES`), lifted `pm_wws`/`jobmod_0358`/`spu_0001` with/without `-DSPU_LS_NO_PROBES`; `LittleBigRecomp.bat` CRLF-only unchanged. Pre-merge independent review evidence remains in the previous round (lifted differential 512+300+256 seeds identical, objects -28.5..-39.3%, startup-line fixture, CMake property-order/both patch orders verified). Advisories accepted: `spu_ls_probes_startup_warn`'s `static int done` is non-atomic (startup registration is effectively serial; diagnostic line only), and WWS `[wws-res]`/`[wws-code]` prints vanish from lifted `pm_wws` by default (documented, no functional impact; `LBP_SPU_PROBES=1` restores). NOT run: `make pkg`, `make wine-test`, `make host-tests`, no Windows/RTX game run, no full 76-object Windows link/text-size measurement.

## ps3recomp-lbp-spufast (patch 35; monitoring-cost fast paths + mfc cache + TLS-guard flags) + littlebigrecomp-win-spufast

- **Apply order:** 33 lsnoprobe -> 35 spufast -> 36 spufp -> 40 spufp2 -> 34 fmodlift2 -> 38 negrejoin -> 41 spursarg9
  (patch 34 is rebased onto 35's `spu_context.h`/`spu_drain.c`/`spu_channels.c`
  state; patch 36 only touches `spu_helpers.h` + its own tests, disjoint;
  patch numbers are labels, apply order is authoritative).

- **Files:** `docker/patches/ps3recomp-lbp-spufast.patch` (new
  `runtime/spu/tests/test_spufast.c`, new `tools/test_spufast.py`; edits
  `runtime/spu/spu_context.h`, `runtime/spu/spu_channels.c`,
  `runtime/spu/spu_drain.c`, `runtime/spu/spu_job_prof.c`,
  `runtime/spu/spu_pmwait.h`, `runtime/spu/spu_coherency.c`,
  `runtime/spu/spurs_policy.c`, `runtime/spu/tests/test_spu_coherency.c`,
  `tools/test_pmwait.py`, `tools/test_spurs_scheduler.py`, `CMakeLists.txt`
  per-file Windows TU flag); `docker/patches/littlebigrecomp-win-spufast.patch`
  (`CMakeLists.txt` flag). Runtime/header/compile-option-only: no lifter or
  lifted-output change, no relift.
- **Slot / order:** slot **35**, applied after slot 33 `lsnoprobe` (LBC half
  after `littlebigrecomp-win-lsnoprobe`). `dist-win.sh` preflight entries and
  apply lines are added; `patchstack-lib.sh` sentinels
  (`tools/test_spufast.py`, `runtime/spu/tests/test_spufast.c`,
  `PS3_PMWAIT_SITES`/`g_spu_pmwait_sites_on` in `spu_pmwait.h`, `mfc_cache`/
  `hostprof_is_on` in `spu_context.h`, `spu_drain_flags_init` in `spu_drain.c`,
  `g_spu_stack_reset_on` in `spu_channels.c`). Not in `PATCH_HASH` or
  `VK_PATCH_HASH` (no lifted-output/tooling change; see above). The hunks in
  `spu_drain.c`/`spu_context.h` are kept small and delimited around the drain
  hooks/struct tail so the parallel slot-34 `fmodlift2` work can be merged.
- **Why:** the shipped launcher enabled diagnostics that slowed the game:
  `PS3_PMWAIT_PROF=1` timed every atomic MFC command site (+~43 ns/MFC_Cmd in
  the n3 report; our Linux real-runtime loop measured base `GETLLAR` 145.3 ns
  with PMWAIT active vs 40.5 ns off), and the PM hot loops spent most of their
  time in out-of-line channel/MFC runtime calls (`mfc_for` registry scans and
  per-op PMWAIT hooks). The Windows clang-cl build also emitted an on-demand
  TLS init guard on every lifted branch site's `__declspec(thread)` access.
- **Part A - `PS3_PMWAIT_SITES` opt-in site clocks:** new `PS3_PMWAIT_SITES`
  env knob (read once in `spu_pmwait_enabled`, exported as
  `g_spu_pmwait_sites_on`, default **0** even when `PS3_PMWAIT_PROF=1`). All
  per-op/per-lock/per-dispatch site clocks are gated (`spu_wrch`: atomic, DMA,
  linehook in `spu_mfc_atomic`, chanwait, smc; `spu_coherency.c` lockline;
  `spurs_policy.c` polslot/polrel) and `spu_pmwait_site_add` also returns
  early when the flag is off. The per-op counters, the run/dispatch wall-vs-CPU
  split and the one-per-second `[PMWAIT]` main+cnt lines remain with
  `PS3_PMWAIT_PROF=1`, so the launcher keeps the cheap useful `[PMWAIT]` split
  without the per-op clocks. `PS3_PMWAIT_SITES=1` restores the old full block
  including `site=` lines.
- **Part B - channel fast path (`mfc_cache` + inline note gate):**
  `spu_context.mfc_cache` caches the context's private `mfc_engine*` returned
  by `mfc_for()` (`mfc_for_slow` does the SRW registry scan only on a miss).
  A live `spu_context` has one execution owner (its SPU host thread) at a time,
  so the plain pointer store/load on `mfc_cache` needs no lock; the registry
  SRW lock still protects slot admission/lookup/removal across contexts.
  `spu_mfc_release()` clears `ctx->mfc_cache` before the slot can be freed (a
  recycled context address gets a fresh engine); `spu_context_init()` memsets
  the whole struct (`mfc_cache = 0`); `spu_mfc_forget_range()` only retires
  slots of abandoned contexts (pointer comparisons only, dead ctx memory is
  never read; a reused address must go through `spu_context_init`). The
  `spu_pmwait_note_wrch/rdch/rchcnt` calls in the channel hot path are gated by
  the inline cached `g_spu_pmwait_on` flag (published before the release store
  of `spu_pmwait_enabled`'s cached `on`), as are the `spu_pmwait_selected()`
  calls in `spu_ch_wait`/lockline/atomic/smc paths; when the knob is off they
  compile to one predicted branch (no out-of-line call per channel op).
- **Part C - inline drain hook gates:** `spu_drain.c` defines
  `g_spu_depth_limit` (2000 default), `g_spu_tailret_on`, `g_spu_drain_diag`,
  `g_spu_drain_flags_ready`, `g_spu_stack_reset_on` and
  `spu_drain_flags_init()`, which parses `SPU_HOST_DEPTH_MAX`, `SPU_TAILRET`
  and the diagnostic env set (`SPU_EXITTRACE`, `SPU_STEPTRACE`,
  `SPU_STEPTRACE_FROM`, `SPU_JOBDRAIN`, `SPURS_PM_FLOW`,
  `SPURS_PM_FLOW_ALL`, `SPU_NO_LS0_END`) once. It is called from
  `spu_run_with_halt`, `spu_drain_call` and lazily from `SPU_DRAIN`.
  `spu_register_stack_reset_entry()` sets `g_spu_stack_reset_on`. The inline
  gates in `SPU_DRAIN` (spu_context.h) and `spu_drain_call` are the same
  predicates as the hooks:
  - depth guard runs only when `ctx->host_depth >= g_spu_depth_limit` (same
    default/parse as `spu_depth_guard`);
  - tail return uses `g_spu_tailret_on` (same first-char `'1'` rule);
  - lockstep tick is skipped when `g_yz_lockstep_on == 0` (when `-1` it calls
    the tick once, which initialises `ls_hot` exactly like the base hook);
  - `spu_task_launch_check` is called whenever `g_spu_drain_diag` is set, a
    stack reset is registered with a live non-policy host frame, or the LS-0
    job-end rule matches (`steps != 0 && pc == 0 && !policy_mode && image_id >
    0`); otherwise the fast path performs the identical `ctx->steps = steps+1`
    and inline `hostprof_spu_set_pc` (order: hostprof then steps);
  - `SPU_NO_LS0_END` is in the diagnostic set because the base hook's
    `!s_no_ls0 && ctx->steps++` short-circuits `steps++` when set; forcing the
    full hook preserves that exact behaviour. `SPU_EXITTRACE`/`STEPTRACE`/
    `JOBDRAIN`/`SPURS_PM_FLOW` still record their rings/logs.
  - Diagnostic-only bookkeeping intentionally skipped on the fast path: the
    depth guard's recent-PC ring below the limit and `t_recent` in
    `spu_task_launch_check`; both still run on the full path when their env
    knobs are set (or depth limit is reached). No functional state differs.
- **Part D - Windows clang-cl TLS guards:** `CMakeLists.txt` (ps3recomp) adds
  `/clang:-fno-ms-tls-guards` per-source to `spu_channels.c`, `spu_drain.c`,
  `spu_job_prof.c`, `spu_lockstep.c`, `spurs_policy.c`, `hostprof.c` under the
  MSVC frontend variant; `littlebigrecomp-win-spufast.patch` appends the same
  flag to `LBP_SPU_COMPILE_OPTIONS` for the 76 `SPU_SOURCES` objects. Verified
  under clang-cl + xwin: bare `-fno-ms-tls-guards` is silently ignored (208
  on-demand calls remain), `/clang:` is required. Measured lifted `pm_wws`
  object with/without flag (same `SPU_LS_NO_PROBES`+`SPU_USE_DISPATCH_MT`
  flags): `__tls_guard` 268->0, `__dyn_tls_on_demand_init` 210->0,
  `_tls_index` 450->191, `callq` 693->480, size 281,750->252,196 B (-10.5%);
  without `SPU_LS_NO_PROBES` earlier probe: 266/208 -> 0, callq 1640->1432,
  size 362,730->340,218 B. `spu_channels.c`: guards 30->0, dyn 27->0,
  `_tls_index` 80->46, callq 1357->1344. A minimal CMake+clang-cl probe with
  the same source property confirmed guards 3->0/dyn 3->0/tls_index 6->3 on
  the CMake path. Static-CRT exe / C POD TLS only; C++ TUs keep their guards.
- **Launcher (`docker/dist-win/LittleBigRecomp.bat`):** keeps
  `PS3_HOSTPROF=1` and `PS3_PMWAIT_PROF=1` (the cheap wall/CPU split and
  counters); adds `if not defined PS3_PMWAIT_SITES set "PS3_PMWAIT_SITES=0"`
  and a rem block documenting the opt-in per-op `site=` clocks (CRLF
  preserved). No other launcher knob changes.
- **Measured (Linux clang 22, Ryzen 5 5500, `nice -n 19 taskset -c 2`,
  real runtime TUs + synthetic loops, min of 3; host load noisy):**
  - hop loop (2M hops): base **13.70 ns/hop** -> patched **9.88 ns/hop**
    (-28%); with `PS3_HOSTPROF=1`: 22.37 -> 10.55 ns/hop (inline hostprof PC
    update; report's prototype was 12.8 -> 4.1 ns/hop with a lighter handler).
  - channel ops with PMWAIT off: `wrch MFC_LSA` 25.45 -> 14.46 ns (-43%),
    `rdch TagStat` 21.14 -> 12.24 (-42%), `rchcnt EvStat` 11.19 -> 8.96
    (-20%), `GETLLAR` 40.53 -> 35.95 (-11%).
  - PMWAIT active (launcher): `MFC_LSA` 25.36 -> 19.43 ns (-23%); `GETLLAR`
    **145.30 -> 53.48 ns** (-63%, 10x fewer site-clock reads + cache); patched
    with `PS3_PMWAIT_SITES=1` 149.24 ns vs base 144.95 ns (site clocks are the
    cost; default keeps them off).
  - n3-hooks report context: +43 ns/atomic MFC_Cmd under PMWAIT_PROF=1, channel
    fast path -6.8 ns/MFC op (-7.4/rdch), Windows TLS guards 266->0.
  - Not proven: no Windows/Wine/RTX game run (package impact is [G]); Python
    `test_spufast.py`/POSIX fixtures skip on Windows (the C fixture uses
    pthreads), so Windows validation is clang-cl syntax/object checks + CMake
    probe; depth-ring/`t_recent` diagnostics are deliberately reduced only when
    no diagnostic env knob is set.
- **Bit-exactness / tests:**
  - `tools/test_spufast.py` builds the real `spu_channels.c` (included so it can
    inspect static `mfc_for`), `spu_drain.c`, `spu_lockstep.c`,
    `spu_coherency.c`, runtime TUs and `test_spufast.c`; covers mfc_cache
    create/release/reuse/fresh-engine/forget_range/two-thread ownership, LS-0
    halt/steps/first-hop rule, policy-mode and image-0 skips, tailret
    match/mismatch, stack reset, depth limit, `SPU_NO_LS0_END`, STEPTRACE/
    EXITTRACE full paths, lockstep quantum counter, hostprof PC publication,
    PMWAIT off/counters/sites-on/sites-without-prof; PASS locally.
  - `tools/test_pmwait.py` extended for default sites-off (no `site=` lines,
    zero site counters) and `PS3_PMWAIT_SITES=1`; `test_spu_coherency.c`
    extended with lockline site-gating checks; `test_spurs_scheduler.py` runs
    default, PMWAIT sites-off, sites-on and hostprof variants; all PASS.
  - Offline base-vs-patched differential (scratch `.tmp/n3/spufast-impl`): 20
    hop/draincall scenarios (ls0/policy/img0/first/tailret/stackreset/depth/
    lockstep/hostprof/`SPU_NO_LS0_END`/STEPTRACE/EXITTRACE, draincall) printed
    identical stop_code/status/pc/lr/steps/depth/visits/lockq/lines; 8 real
    lifted functions x seeds 300/512/256 (full normalized `spu_context` prefix
    + 256 KiB LS FNV-1a) identical base vs patched:
    `0x765DF1F92A934306` / `0xE5EA22B83E6D5075` / `0x2A623889E75E78A5`.
  - Windows xwin `clang-cl /Zs /TC /std:c17` rc=0 on all six runtime TUs; the
    lifted-object guard drop was verified as above.
- **How to disable / roll back:** runtime knobs: leave `PS3_PMWAIT_SITES`
  unset/0 (site clocks off; the rest of the patch is transparent), unset
  `SPU_*` diag knobs for the fast path (they force full hooks). To remove the
  patch: delete the two `apply_patch` lines, preflight entries, sentinel
  files/markers and this row/section; restore `LittleBigRecomp.bat` rem lines
  if desired. The `LBP_DIST_REUSE=1` lift marker stays valid without a relift
  (flags/headers only).
- **Review state:** initial implementation submitted for independent review
  (NSBuild/NSSub+); test run results in the MR note. `make patch-check`
  (order incl. slot 35, reverse-check, sentinels, docs), `make ci-tests`,
  `make linux-vk-patched`, `make fmod-gate-test`, `bash -n` and Windows xwin
  syntax checks are recorded there; Windows game/Wine/RTX validation NOT run.

## ps3recomp-lbp-spufp (patch 36; x86 SSE4.1/SSE2 vector single-precision FP helpers)

- **Goal / change:** give the SPU single-precision FP helpers four-lane x86
  fast paths (the SPU FP helpers are 76-96% of the Bink hot-loop cost and 92%
  of job 0x4400). The NEON path (`spu__nv_*`, already in `spu_helpers.h`) was
  the bit-exact template; the scalar implementations stay as the fallback and
  the exact reference. Guarded by `__SSE4_1__` (the lifted SPU TUs already get
  `-msse4.1` from slot 31 `littlebigrecomp-win-spusimd`); NEON untouched.
- **Files:**
  - `docker/patches/ps3recomp-lbp-spufp.patch`: modifies
    `runtime/spu/spu_helpers.h` (x86 SSE4.1/SSE2 vector implementations of the
    FA/FM/FMA family, compares, conversions, `fi`, `frest`, `frsqest`; scalar
    helpers renamed `*_ref` and kept as the fallback), adds
    `tools/test_spu_fp_simd.py` and `runtime/spu/tests/test_spu_fp_simd.c`.
  - no LittleBigRecomp half (no compile-flag/source-list change).
- **SPU single-precision semantics (the exact scalar reference each vector
  helper is proven against):** SPU single is **not IEEE**: biased exponent
  255 is an ordinary binade (no Inf/NaN; max magnitude `Smax=0x7FFFFFFF`),
  biased exponent 0 is zero whatever the fraction/sign (no denormals), the
  only rounding is truncation toward zero, every zero result is `+0`, results
  above `Smax` saturate to `+-Smax` (`sign|0x7FFFFFFF`) and below `Smin`
  (`2^-126`) flush to `+0`.

  | Helper | Exact SPU semantics (scalar reference) | x86 SSE4.1/SSE2 vector path (4 lanes) |
  |---|---|---|
  | `spu_fa` / `spu_fs` | exact extended-range add/subtract: operands split to 24-bit significand * 2^e; exact 128-bit signed sum; truncate once; zero operand returns the other operand's bits (or +0); saturation/flush per section 9.1; FS flips the sign bit of b | two `f64x2` halves: plain-or-true-`+-0.0` operands and exponent gap <=29 (or a true-zero term) are exact in double (24+d<=53 bits); mask the 29 low significand bits (truncation); clear sign of exact zeros; lanes that are denormal/extended/gap>29/out-of-range/joint-zero go to scalar `spu__fa_any` (fast else exact integer `spu__fa_lane`); no rounding-mode change |
  | `spu_fm` | exact product of two singles, truncated once; sign = xor; zero if either exp-0 operand; saturation/flush | two `f64x2` halves: 24x24 product exact in double (48<=53 bits), mask low 29 bits, clear zero sign; zero/extended/out-of-range lanes go to scalar `spu__fm_any` |
  | `spu_fma` / `spu_fms` / `spu_fnms` | single-rounding fused `(+-a*b)+-c`: product exact/unbounded, added to c exactly, one truncation; zero product returns sign-adjusted c; zero addend returns product; sign flips `negp`/`negc`; saturation/flush | two `f64x2` halves: double product exact, Knuth TwoSum gives double sum + exact rounding error; a lane is accepted when the result is a normal single (or exact zero) and either `err==0` or the rounded double has nonzero low 29 bits (not on a 24-bit boundary); otherwise scalar `spu__fma_any`; **no FMA instruction/contraction** (`-ffp-contract=off`, only addpd/mulpd/subpd) |
  | `spu_fceq` / `spu_fcgt` / `spu_fcmeq` / `spu_fcmgt` | extended-range compare, no NaN: `key = sign * (exp!=0 ? 31-bit magnitude : 0)`, `mag = exp!=0 ? 31-bit magnitude : 0`; all exp-0 values equal zero and compare as 0; result all-ones/0 per lane | full vector int32: signed key fits int32 (`<=0x7FFFFFFF`), built with masks/negation and compared with `pcmpgtd`; magnitude masked to 0 for exp-0 lanes and compared |
  | `spu_cflts` / `spu_cfltu` | `value * 2^(173-(i8&0xFF))` truncated toward zero, saturating signed `[-2^31,2^31-1]` / unsigned `[0,2^32-1]` (unsigned negative -> 0, sh>=9 -> `0xFFFFFFFF`); exp-0 -> 0 | vector `sh = be + 23 - (i8&0xFF)`; magnitude `0x800000|frac` exact in double, multiplied by a per-lane power-of-two double built from the exponent field (exact), `cvttpd2dq` truncates; saturation/negation/zero masks apply exact scalar rules; saturating lanes zero the double first to keep conversion in range |
  | `spu_csflt` / `spu_cuflt` | `v * 2^((i8&0xFF)-155)` as an extended-range single truncated to 24 bits: biased exp >255 saturates to `sign|0x7FFFFFFF`, biased exp <1 flushes to `+0`; INT_MIN magnitude is `2^31`; zero v -> +0 | vector abs/uint32 magnitude -> exact double `m * 2^(s-155)`; mask the 29 low significand bits; extract exponent/fraction from the double bits into SPU fields (`spu__x86_spu_single_pack`); apply saturation (`0x7FFFFFFF`), flush and sign rules exactly |
  | `spu_fi` | Floating Interpolate: rb estimate (sign, exp, 13-bit base, 10-bit step), ra Y low 19 bits; `m=((2^13|base)<<19)-step*y` fixed point (33 bits); exp==0 -> +0; `m<2^32` -> normalise `m<<=1`, `--exp`, underflow (exp 0) -> +0; `frac=(m>>9)&0x7FFFFF`; out=`sign|(exp<<23)|frac`; exp 255 stays extended | two 64-bit integer halves per 4 lanes: `pmuludq` for step*y, 64-bit subtract/shift for the exact 33-bit term, conditional normalise via high-dword-zero test, exponent decrement/underflow mask, lane-wise pack |
  | `spu_frest` | reciprocal estimate: sign kept; `rexp = exp==0 ? 255 : exp>=253 ? 0 : 253-exp`; 32-entry fraction LUT indexed by bits 22:18; `out=sign|(rexp<<23)|(lut&0x7FFFFF)` | vector exp/sign/rexp + `pshufb` byte-plane LUT lookup (2 blocks x 3 byte planes x 16 entries; low nibble selects within block, bit 4 selects block) |
  | `spu_frsqest` | reciprocal-sqrt estimate: sign ignored (0); `rexp = exp==0 ? 255 : 190-((exp+1)>>1)`; 64-entry LUT indexed by bits 23:18; `out=(rexp<<23)|(lut&0x7FFFFF)` | vector exp/rexp + four scalar 32-bit table loads assembled into a vector (the 64-entry pshufb expansion measured 4.3 ns vs 2.0 ns gathered; exponent/sign arithmetic is four-lane) |

  **No x86 vector path (stay scalar by design):** `spu_fesd`, `spu_frds`, all
  double-precision helpers (`spu_dfa/dfs/dfm/dfma/dfms/dfnms/dfnma/dfceq/dfcgt/dfcmeq/dfcmgt/dftsv`),
  and `spu_fscrrd`. In `fa/fs/fm/fma/fms/fnms` the exceptional lanes
  (SPU-denormal/exp-0-with-fraction, extended exp-255 operands, exponent gap
  >29, out-of-normal-range results, TwoSum boundary lanes) still use the
  scalar `spu__fa_any`/`spu__fm_any`/`spu__fma_any` fix-up, exactly like NEON
  (those helpers remain exact for every input; the vector fast path is only
  accepted where proven bit-identical). `SPU_FLOATFIX_STATS` remains
  NEON-only (not counted by the x86 path).
- **Inlining / codegen:** the public `spu_fa/fs/fm/fma/fms/fnms` wrappers are
  `noinline` (`unused`) on x86, not `always_inline` like NEON: forcing the
  fast path inline every time grew the Bink 0x151F8 function from 19 KB to
  38 KB and regressed both Bink loops by ~45% (i-cache pressure; matches the
  report's "forced-inline attempt regressed"). With out-of-line wrappers the
  function is 11.5 KB and emits `addpd`/`mulpd`/`subpd`/`cvtps2pd` per call;
  the inner fast path stays `always_inline` inside each wrapper. `fa/fm/fma_fix`
  are `noinline` (removing `cold` improved the hot loops ~4%; they are not
  rare on rotated Bink data).
- **Compile switch / kill:** `-DSPU_NO_X86_FP_SIMD` (also disables via
  `-mno-sse4.1`) restores the scalar helpers; `SPU_X86_FP_SIMD` is defined by
  the `__SSE4_1__ && !__ARM_NEON && !SPU_SCALAR_HELPERS &&
  !SPU_NO_X86_FP_SIMD` guard. Independent of slot 31's `SPU_NO_X86_SIMD`
  (tested: integer kill switch leaves the FP vector path active). No runtime
  knob; no new hardware requirement beyond the existing `-msse4.1` lifted TU
  flags and runtime TUs.
- **Order / slot:** slot **36**, applied after slot 35 `spufast` and before
  slot 40 `spufp2` / slot 34 `fmodlift2` in the merged stack (`... 33
  lsnoprobe, 35 spufast, 36 spufp, 40 spufp2, 34 fmodlift2`; `dist-win.sh`
  preflight `for _p` entry +
  `apply_patch` line; `patchstack-lib.sh` and `PATCH_STACK.md` row 51
  document the same authoritative order). Patch 36 touches only
  `runtime/spu/spu_helpers.h` + new tests, disjoint from patch 34. No LittleBigRecomp patch; no fixture source
  lists change. NOT in `PATCH_HASH` or `VK_PATCH_HASH` (header-inline only, no
  lifted output / compile-flag change, no relift; see the lift-hash note).
- **Sentinels / wiring:** `docker/scripts/patchstack-lib.sh` asserts files
  `tools/test_spu_fp_simd.py`, `runtime/spu/tests/test_spu_fp_simd.c` and
  markers `SPU_X86_FP_SIMD`, `SPU_NO_X86_FP_SIMD`, `spu__x86_trunc0`,
  `spu__x86_fi_pair`, `spu__x86_spu_single_pack`, `spu__x86_frest_lut` in
  `runtime/spu/spu_helpers.h`.
- **Host test (`tools/test_spu_fp_simd.py` + `runtime/spu/tests/test_spu_fp_simd.c`):**
  compares every public helper against its scalar `*_ref` on: exhaustive
  special-class pairs/triples (zeros, SPU denormals exp 0, min normal, exp
  254/255 extended range, +-Smax, 1.0, powers of two, 2^-24/2^-29/2^-30/2^-60
  boundary values, sign combinations, mixed lanes), all 256 scales x special
  float and integer inputs for `cflt*`/`csflt` (including INT_MIN/MAX),
  every `frest`/`frsqest` exponent and fraction index, `fi` field extremes
  and the `m=2^32`/underflow boundaries, fa/fs exponent-gap sweeps -32..32,
  fma TwoSum boundary sweep, cyclic lane-rotation mixes, and random weighted
  four-lane operands. Asserts the scalar kill switch (`SPU_NO_X86_FP_SIMD`,
  `-mno-sse4.1`) and slot-31 kill-switch independence; asm-probes that
  `-msse4.1` emits `addpd`/`mulpd`/`subpd`/`cvttpd2dq`/`cvtdq2pd` and the
  kill switch emits none; re-runs `test_spu_helpers.c` (63 checks) and
  `test_spu_numeric_semantics.c` (17 checks) with `-msse4.1`.
- **Evidence (this host, Linux clang 22, 2026-12-18):**
  - **Heavy differential (scratch):** `CC=clang SPU_FP_SIMD_ITERS=50000000
    SPU_FP_SIMD_JOBS=8 python3 tools/test_spu_fp_simd.py` -> **50,000,000
    random four-lane cases per helper** (200M random lane pairs/triples per
    helper), `total_cases=866,417,152`, `mismatches=0`; kill/nosse/intkill
    variants 100,000 iters each (`5,777,152` cases each, 0 mismatches);
    existing fixtures 63/17 passed; ASan+UBSan 3,000 simd + 1,000 scalar
    iterations passed.
  - **Independent reviewer differential (fresh harness, .tmp/n3/review-spufp):**
    - Host `rv_fp_diff.c` (vector vs scalar `*_ref` + independent `__int128`
      exact model): 120,000,000 four-lane iterations = **480,000,000 lane cases
      per each of the 17 helpers** (weighted ordinary/special/close/far-gap/
      cancellation/rotation mixes) -> 0 mismatches; edge cross-products/scales
      0 mismatches; 16-bit-mantissa sweeps (d=0..60, both roles, 4 sign combos)
      **223,870,976 lanes per fa/fs/fm** -> 0 mismatches; `fi` field sweep
      19,260,416 lanes -> 0; `fmaadv` constructed near-boundary suite
      27,027,744 lanes each for fma/fms/fnms -> 0; `frest`/`frsqest` **all
      2^32 word inputs** each (4,294,967,332 lanes each) -> 0 mismatches.
      FMA double-rounding audit: 1,600,000 constructed lanes, **24,862 true
      double-rounding trap lanes**, 0 vector mismatches; fa/fm/fma lane filters
      proven complete. GCC 14 build + ASan/UBSan build 0 mismatches, no
      sanitizer report.
    - Lifted-function differential (properly shadowed old header — see note
      below): 15 functions across 9 real TUs (`spu_0000` 0x151F8/0x14BE0,
      `jobmod_00c5` 0x4400, `jobmod_a091` 0xE8B8, `jobmod_0973` 0x6648 +
      0x4734 [fcmeq/fcmgt], `spu_0013` 0x15C, `spu_0004` 0x5154/0x10414,
      `pm_wws` 0x11B0 [25 fms], `job_007B8180` 0x35C0/0x137F8/0x11C04 [heavy
      fma/fm], `spu_0001` 0x90/0xA8 [integer-only]), full `spu_context`+LS
      hash, 3 seed bases x 400 seeds = 1,200 calls/function, old properly
      shadowed scalar vs new vector vs `-DSPU_NO_X86_FP_SIMD`: all three builds
      identical (`0x3A5B7C9D1E2F4051->0x5D677EE69F78C51A`,
      `0x6C1D2E3F4A5B6071->0x20223E0BC99B6B3B`,
      `0xF0E1D2C3B4A59687->0xE018D0602E769CA2`). Old objects verified 0 addpd;
      new objects addpd>0; kill 0.
    - **Correction (reviewer-found, author harness):** the author's original
      `build_diff.sh` old-header `-I` did not shadow the relative
      `#include "../../runtime/spu/spu_helpers.h"` used by the three jobmod
      TUs, so the author's old objects for `jobmod_00c5`/`jobmod_0973`/
      `jobmod_a091` (and the author's `hot_old` job 0x4400 function) contained
      vector code, not scalar. The patch is unaffected; the earlier "old
      objects 0 addpd" and "job 0x4400 flat" author claims are superseded by
      the independent reviewer evidence above/below (the author's host
      fixture differential in `test_spu_fp_simd.py` compares vector vs scalar
      `*_ref` in the same TU and is unaffected).
  - **Per-helper bench** (Ryzen 5 5500, `nice -n 19 taskset -c 10`, min of 5
    reps x 2M ops, ordinary single operands, old scalar -> new vector):
    `fa` 12.68 -> 6.13 ns (2.07x), `fs` 12.80 -> 6.54 (1.96x), `fm` 11.90 ->
    4.99 (2.39x), `fma` 13.54 -> 8.59 (1.58x), `fms` 13.46 -> 8.84 (1.52x),
    `fnms` 13.15 -> 8.99 (1.46x), `fi` 6.64 -> 4.74 (1.40x), `frest` 2.88 ->
    2.65 (1.09x), `frsqest` 2.49 -> 1.95 (1.27x), `fceq` 4.29 -> 1.61 (2.67x),
    `fcgt` 4.55 -> 1.60 (2.84x), `fcmeq` 1.87 -> 1.01 (1.85x), `fcmgt` 2.18
    -> 0.99 (2.20x), `cflts` 5.50 -> 2.70 (2.04x), `cfltu` 3.42 -> 3.48
    (~flat 0.98x), `csflt` 10.17 -> 4.80 (2.12x), `cuflt` 9.11 -> 3.73
    (2.44x). Per-op totals are ~2.4x faster for the `fa/fm/fma` family; the
    `cfltu` double path is neutral for ordinary small floats.
  - **Hot lifted functions** (reviewer `rv_hot_bench.c`, corrected old-header
    shadowing; old scalar vs new vector, realistic `coeff`/`pixel`/`unit`
    float LS data, fresh 2 KB GPR + 5 KB LS refresh, 57-58 ns refresh
    subtracted, min of reps; loop limits 20/8/2 = 10/4/1 iterations):
    - `coeff`: 0x151F8 12,625 -> 12,418 ns (1.02x, limit 20; 1.33x limit 8,
      1.41x limit 2); 0x14BE0 7,028 -> 4,247 ns (**1.65x**; 1.61x/1.52x at
      limits 8/2); job 0x4400 942 -> 630 ns (**1.49x**; 1.46x/1.48x).
    - `pixel`: 0x151F8 12,308 -> 12,329 (1.00x; 1.38x/1.61x at limits 8/2);
      0x14BE0 7,942 -> 5,811 (**1.37x**; 1.52x/1.54x); job 1,012 -> 816
      (**1.24x**; 1.55x/1.56x).
    - `unit`: 0x151F8 10,138 -> 7,272 (**1.39x**; 1.51x/1.47x); 0x14BE0
      7,380 -> 4,652 (**1.59x**; 1.57x/1.52x); job 1,004 -> 644 (**1.56x**;
      1.56x/1.55x).
    Forced-inline prototype was ~45% slower on both Bink loops; out-of-line
    wrappers selected. Honest conclusion: helper throughput improves
    1.05-2.8x; with realistic float data Bink 0x14BE0 gains 1.37-1.65x, job
    0x4400 1.24-1.56x, Bink 0x151F8 1.00-1.61x (flat only at 10 iterations on
    coeff/pixel, 1.39-1.61x at <=4 iterations / unit data); movie-level gain
    still needs a real package run.
  - **Windows syntax:** `clang --target=x86_64-pc-windows-msvc
    -fsyntax-only` against `~/.local/share/xwin` (clang-cl headers, `_MSC_VER`
    path) rc=0 on `runtime/spu/spu_interp.c` + `spu_channels.c` with
    `-msse4.1` and `-mno-sse4.1`, and on lifted `spu_0000` TU with
    `-msse4.1 -DSPU_LS_NO_PROBES` and with `-DSPU_NO_X86_FP_SIMD`.
  - **Verification in worktree (fix round 1, merged main `8307ceb`):**
    `bash -n` all `docker/scripts/**/*.sh` OK; fresh `make patch-check` PASS
    (41 patches: 35 ps3recomp + 6 LBC in order, docs complete);
    `tools/test_spu_fp_simd.py` PASS; `nice -n 19 make ci-tests` PASS (counts
    in the review-state line); `nice -n 19 make linux-vk-patched` ctest 11/11;
    Windows xwin syntax rc=0 on `spu_interp.c`/`spu_channels.c` and lifted
    `spu_0000`.
- **How to disable / roll back:** compile with `-DSPU_NO_X86_FP_SIMD` (or
  drop `-msse4.1` from the lifted SPU TUs) to restore the scalar helpers
  without removing the patch. To remove the patch: delete
  `docker/patches/ps3recomp-lbp-spufp.patch`, its preflight `for _p` entry and
  `apply_patch` line in `docker/scripts/container/dist-win.sh`, the two
  sentinel files and six marker lines in `docker/scripts/patchstack-lib.sh`,
  and this row/section plus the lift-hash note; nothing else in the stack
  depends on it.
- **Review state:** independent NSSub+ review `.tmp/n3/review-spufp/VERDICT.md`
  verdict **CONDITIONAL** (no code bugs; 2 mechanical conditions: merge
  conflicts vs main `8307ceb` and correct the old-header-shadowing evidence).
  **Fix round 1:** merged `main` (`8307ceb`, patch 35 `spufast`), union-resolved
  `dist-win.sh` (order ... 33 `lsnoprobe`, 35 `spufast`, 36 `spufp`),
  `patchstack-lib.sh` (both `test_spufast.*` and `test_spu_fp_simd.*`
  sentinels), `PATCH_STACK.md` (rows/sections 35 then 36, hash notes), and
  corrected evidence/benchmarks with the reviewer's independent numbers and
  noted patch 34 `fmodlift2` ordering (irrelevant to patch 36). Re-verified on
  the merged tree: `bash -n` all `docker/scripts/**/*.sh` OK; fresh `make
  patch-check` PASS (41 patches: 35 ps3recomp + 6 LBC in order, docs complete);
  `tools/test_spu_fp_simd.py` PASS; `nice -n 19 make ci-tests` PASS **78 pass
  / 0 fail / 4 skip (82 total)**; `nice -n 19 make linux-vk-patched` PASS
  MODE=full, ctest **11/11**, 0 failed; Windows xwin syntax rc=0. NOT run:
  `make pkg`, `make wine-test`, no Windows/RTX game run.

## ps3recomp-lbp-spufp2 (patch 40; x86 SPU helper follow-up: vector-ABI FP wrappers, slim fast path, host-order shufb, SSE selb)

- **Goal / change:** follow-up to slot 36 `spufp` in `runtime/spu/spu_helpers.h`,
  targeting the per-op overhead measured in the a091 job module (n4 report
  `.tmp/n4/jobmod/report.md`: FP helpers 75-80% of the hot loops, Windows x64
  `u128` aggregate ABI and fast-path checks the main costs):
  1. **Vector-ABI out-of-line FP wrappers.** The internal `spu__x86_fa_v` /
     `fm_v` / `fma_v` wrappers take/return a 16-byte
     `typedef int spu__v4i __attribute__((vector_size(16)))` (SysV x86-64 passes
     it in XMM; Windows/clang uses `__attribute__((vectorcall))`), while the
     public `spu_fa/fs/fm/fma/fms/fnms` stay ~4-instruction inline wrappers
     (`u128 -> vector -> call -> store`) so the single out-of-line body is shared
     and lifted loops do not grow (full inlining was rejected: 2-4x code size,
     3% regression in one loop). Guard:
     `#if (defined(_WIN32) && defined(__clang__)) || (!defined(_WIN32) && (defined(__x86_64__) || defined(_M_X64)))`;
     non-clang Windows and 32-bit x86 builds keep the original aggregate
     `noinline` wrappers, and non-x86 hosts never enter the x86 SIMD block at
     all (the NEON path and scalar fallback are unchanged).
  2. **Slimmer FP fast-path admission.** `spu__x86_notden` rejects only
     denormal operands (SPU reads them as zero, x86 double keeps them); an
     exponent-255 operand becomes inf/NaN in the double and fails the
     result-range check like any out-of-range result, so the plain-exponent
     test is gone (saves 2 compares per operand for `fa/fm/fma`).
  3. **Double-compare normal-range test in `spu__x86_trunc0`.** `|d|` in
     `[2^-126, 2^128)` via `cmpge_pd`/`cmplt_pd` on the abs-masked bits;
     ordered compares make NaN/inf fail for free; zero is still accepted and
     the sign cleared as before.
  4. **Host-byte-order `spu_shufb` on x86.** No byte swaps of A/B/C/result:
     result host byte `h` is SPU byte `h^3`, its selector is `C_host[h]`, and
     the source index `(sel & 0x0F)^3` folds into one XOR of the control;
     specials are one `pshufb` table lookup + `pblendvb` (10 vector ops vs
     14). `spu_shufb_ref` remains the byte-loop reference.
  5. **SSE `spu_selb`.** Three SSE ops (`andnot/or/and`) keep FP-result
     operands in XMM instead of two 64-bit scalar lanes and GPR round trips;
     `spu_selb_ref` stays the scalar fallback.
- **Files:** `docker/patches/ps3recomp-lbp-spufp2.patch` modifies
  `runtime/spu/spu_helpers.h` and adds `runtime/spu/tests/test_spu_fp_diff.c` +
  `tools/test_spu_fp_diff.py`. No LittleBigRecomp half, no fixture source-list
  change, no new files elsewhere.
- **Order / slot:** slot **40**, applied right after slot 36 `spufp` and before
  slot 34 `fmodlift2` (`dist-win.sh`: preflight `for _p` entry after
  `spufp.patch`, `apply_patch` line directly after slot 36; authoritative order
  `... 33 lsnoprobe -> 35 spufast -> 36 spufp -> 40 spufp2 -> 34 fmodlift2 ->
  38 negrejoin -> 41 spursarg9`). Patch 40 only touches
  `runtime/spu/spu_helpers.h` + its own tests, so it is disjoint from patch
  34 and from slots 38/41 (which apply after 34); patch-check passed with 40
  before 34 (the wired order) and the patch also applies cleanly after 34
  (verified separately). Runtime-only, all RSX backends (like
  other SPU helper patches; not Vulkan-only, not in `PATCH_HASH` or
  `VK_PATCH_HASH`: header-inline only, no lifter/lifted-output/compile-flag
  change, so a `LBP_DIST_REUSE=1` lift marker stays valid and CMake rebuilds
  the affected objects from the changed header mtime, also with
  `LBP_TMPFS=0`).
- **Sentinels / wiring:** `docker/scripts/patchstack-lib.sh` asserts files
  `tools/test_spu_fp_diff.py`, `runtime/spu/tests/test_spu_fp_diff.c` and
  markers `spu__x86_notden`, `SPU__X86_VCALL`, `spu__x86_fa_v`,
  `ps3recomp-lbp-spufp2` in `runtime/spu/spu_helpers.h`;
  `docker/scripts/container/dist-win.sh` preflight list and apply block.
- **Host test (`tools/test_spu_fp_diff.py` + `runtime/spu/tests/test_spu_fp_diff.c`):**
  adapted from the spufp2 prototype `bench/difftest.c` (same generator:
  uniform bits, special float words incl. SPU denormals / min normal / exp-255 /
  `+-Smax` / powers of two, typical normals, edge exponents, cancellation and
  near-tie pairs around the 29-bit exponent gap, mixed lanes, plus all 256
  uniform and 256 mixed shufb selectors). Compares public helpers against the
  exact scalar reference implementations (`spu_*_ref`) for 13 ops
  (`fa/fs/fm/fma/fms/fnms`, `shufb`, `selb`, `rotqbyi`, `cflts/cfltu/csflt/cuflt`;
  the prototype's 12 named ops plus `cfltu`) in `-msse4.1` mode, with
  `SPU_NO_X86_FP_SIMD` and `-mno-sse4.1` fallback checks and the
  `SPU_NO_X86_SIMD` integer-kill-switch independence check. CI default is
  50,000 vectors/op; `SPU_FP_DIFF_ITERS` env or first argv (`python3
  tools/test_spu_fp_diff.py 3000000`) and optional `SPU_FP_DIFF_SEED`/second
  argv select a heavier run.
- **Evidence (this host, Linux clang 22 / GCC, 2026-12-18):**
  - 3,000,000 vectors/op differential (`SPU_FP_DIFF_ITERS=3000000`, `-msse4.1`):
    `failures=0` (13 helpers incl. cfltu, exhaustive shufb selectors;
    fallback variants 10k each also 0; re-run after the dead-`sw` removal and
    the merge with 38/41).
  - `test_spu_fp_simd.py` PASS (with `SPU_FP_SIMD_ITERS=20000`: 849,644 cases
    each variant, 0 mismatches; helper fixtures 63/63 and 17/17) and
    `test_spu_interp_fast.py` PASS (620,600 single cases + 5,000 programs +
    threads/slot-lifecycle, 0 failures).
  - `make patch-check` PASS; `nice -n 19 make
    ci-tests` PASS **81 pass / 0 fail / 4 skip (85 total**,
    `test_spu_fp_diff.py` added). `make fmod-gate-test` PASS (46
    checks, 0 fail). `nice -n 19 make linux-vk-patched` PASS MODE=full
    (ctest 11/11, 0 failed). `bash -n` on touched shell scripts OK.
  - **Windows syntax:** `clang --target=x86_64-pc-windows-msvc -fsyntax-only
    -std=c17 -O2 -msse4.1` against `~/.local/share/xwin` headers rc=0 on a
    probe TU instantiating all six FP helpers + `spu_shufb`/`spu_selb`/
    `spu_rotqbyi`, and on `runtime/spu/spu_interp.c` + `spu_channels.c` (only
    pre-existing `getenv` deprecation warnings). `clang-cl /Zs /TC /std:c17 /O2`
    also rc=0 on the probe. Asm probe (`-S`) confirms `__vectorcall` is applied:
    call site `movups xmm0/xmm1; call spu__x86_fa_v@@32; movups xmm0` (three
    XMM args for fma, no hidden arg/return stack pointers).
  - Prototype perf (reported in `.tmp/n4/jobmod/report.md`, not re-benchmarked
    in this MR; Linux host): job-module hot functions -23..-31% (6940 -31%,
    A9E0 -29%, 88D8 -24.5%, 9780 -29%, A0A8 -31%, 8FE8 -23%), Bink float-LS
    loops -20..-25%, estimated ~23% of active PM compute; Windows-target loop
    instruction counts -16..-22% and zero loop stack ops in 6940/9780/A0A8
    after the vector ABI change. Real Windows/RTX run not done here.
- **How to disable / roll back:** compile with `-DSPU_NO_X86_FP_SIMD` (or drop
  `-msse4.1`) to restore the scalar FP/conversion helpers, and
  `-DSPU_NO_X86_SIMD` restores the scalar integer permutes/`spu_selb`; the
  non-clang Windows guard keeps the old aggregate wrappers and non-x86 hosts
  stay on their NEON/scalar paths. To remove the patch: delete
  `docker/patches/ps3recomp-lbp-spufp2.patch`, its preflight `for _p` entry and
  `apply_patch` line in `docker/scripts/container/dist-win.sh`, the two file
  and four marker sentinel lines in `docker/scripts/patchstack-lib.sh`, and
  this row/section plus the lift-hash/order notes; nothing else in the stack
  depends on it.
- **Review state:** independent NSSub+ review
  `.tmp/n4/review-spufp2/VERDICT.md` verdict **PASS** (0 blockers; own
  differential 22.7M vectors/op on 13 ops vs pre-patch header and an
  independent scalar SPU-ISA reference, plus ABI/fallback/lift-hash/order
  checks; nit 1 dead `sw` in `spu_shufb` removed in the merge commit, other
  nits non-blocking). Merge with main `75a12c6` (patches 38 `negrejoin` and
  41 `spursarg9`) union-resolved `dist-win.sh`, `patchstack-lib.sh` and this
  doc; final order 33 -> 35 -> 36 -> 40 -> 34 -> 38 -> 41. Re-verified after
  merge + nit: `bash -n` OK; `make patch-check` PASS (45 patches in order: 39
  ps3recomp + 6 LBC; docs complete; reverse-check + sentinels pass);
  `tools/test_spu_fp_diff.py` PASS (50k CI default and 3M vectors/op);
  `nice -n 19 make ci-tests` PASS **81 pass / 0 fail / 4 skip (85 total)**;
  `make fmod-gate-test` PASS 46/0; `nice -n 19 make linux-vk-patched` PASS
  MODE=full ctest 11/11; launcher CRLF-only (524 CRLF, 0 lone LF). NOT run:
  `make pkg`, `make wine-test`, no real Windows/RTX game run (no launchable
  game data here).

## ps3recomp-lbp-fmodlift2 (patch 34; corrected FMOD DSP plugin lift; APPLIED AFTER 40 spufp2)

- **Files:** `docker/patches/ps3recomp-lbp-fmodlift2.patch` rewrites
  `runtime/spu/spu_fmod_lift.c/.h` (from patch 23), and updates
  `runtime/spu/spu_context.h` (`ctx->ls_base`; embedded per-context gate state
  `fmod_token/fmod_inst/fmod_inst_mask/fmod_ls_gen/fmod_page_mask`; central
  inline `spu_fmod_ls_dirty(ctx,lsa,len)` span guard; shadow/interpreter probe
  suppression), `runtime/spu/spu_dma.h` (GET/PUT early-exit + skip-null
  memset hooks), `runtime/spu/spu_drain.c` (jobdrain LS stores, gated resume,
  shadow drain path), `runtime/spu/spu_interp.c/.h` (TLS shadow/verify-quiet
  interpreter modes, bounded no-rejoin `spu_interp_run_until_budget`,
  fast-LS-store hook, trace-state test oracle), `runtime/spu/spu_job_prof.c/.h`
  (test-only state digest), `runtime/spu/spu_channels.c` (dispatch hook, shadow
  channel/atomic/MFC isolation, shadow-halt/restart guards, gated GET hook,
  call-site range guard, direct LS-writer hooks), `runtime/spu/spu_lifted_thread.c`
  + `runtime/spu/spurs_policy.c` + `runtime/spu/spu_workload.c/.h` (LS
  image-copy/KBE32/job-image invalidation hooks; `spu_elf_load_to_ls_ex`),
  `runtime/syscalls/lv2_register.c` (LV2 `write_ls`, `spu_load_image_to_ls`
  and `group_start` live-LS writer hooks), `tools/spu_lifter.py`
  (`--plugin-base-rel`; plugin-only `heqi` halt helper; explicit `--functions`
  with `--auto-functions`), adds `tools/test_spu_fmod_lift.py` and
  `tools/test_spu_ls_writers.py`, and updates inert hook/stub fixtures in
  `tools/test_spu_interp_fast.py`, `tools/test_spu_smc_lqa_stqa.py`,
  `tools/test_spu_program_pipeline.py`,
  `runtime/spu/tests/test_mfc_resume_elements.c`,
  `runtime/spu/tests/test_spu_interpreter_ilh.c`,
  `runtime/spu/tests/spu_interp_selftest.c`,
  `runtime/spu/tests/spu_interp_diff_test.c`,
  `tests/test_spu_fnms_zero_extended.c`. Top-level `tools/lbp_fmod_bases.py`,
  `tools/lbp_fmod_lift.sh`, `tools/fmod_gate_test.c`,
  `docker/scripts/fmod-gate-test.sh` are updated in the same MR;
  `docker/dist-win/LittleBigRecomp.bat` keeps the lift OFF by default
  (commented `rem set PS3_FMOD_LIFT=1` / `rem set PS3_FMOD_LIFT_VERIFY=64`).
- **Order / wiring:** slot **34 is applied after slot 40 spufp2** in the single
  base stack (both backends); patch numbers are labels, the authoritative apply
  order is **33 lsnoprobe -> 35 spufast -> 36 spufp -> 40 spufp2 -> 34
  fmodlift2 -> 38 negrejoin -> 41 spursarg9**
  (34 is rebased on 35's `spu_context.h`/`spu_drain.c`/`spu_channels.c` state;
  slots 36/40 only touch `runtime/spu/spu_helpers.h` + their own tests, so there
  is no source overlap; `patch-check` and `dist-win.sh` apply 35, 36, 40, 34,
  then 38/41). Preflight checks the patch exists. Runtime/
  tool: **not in `PATCH_HASH` or `VK_PATCH_HASH`**, following patch 23. The
  main relift output is unchanged (same arguments, old vs patched lifter:
  byte-identical on all 23 analysis ELFs; new emissions gate on
  `--plugin-base-rel`). The generated plugin sources (`src/spu_gen/fmod/*` and
  `fmod_register.c`) come from the lift step (`tools/lbp_fmod_lift.sh`), not
  the main relift; a developer `LBP_DIST_REUSE=1` tree from before patch 34
  must relift (`LBP_FORCE_LIFT=1`) because the generated registration and
  halt-helper ABI changed.
- **Design (patch 23 findings + round-1 and round-2 independent review fixes;
  reports `.tmp/n3/review-fmodlift2/VERDICT.md` and
  `.tmp/n3/review-fmodlift2-2/VERDICT.md`):**
  1. **Per-context ownership.** Gate/instance state is embedded in the
     `spu_context` (`fmod_token`, `fmod_inst[32]`, `fmod_inst_mask`,
     `fmod_ls_gen`, `fmod_page_mask`) instead of process globals. Only private
     normal-LS contexts (`ctx->ls == ctx->ls_store`) own instances; a raw SPU
     PPU-mapped LS context never does. `spu_fmod_note_get` registers only in
     the calling context; dispatch/resolve search only that context's owned
     instance bits and require its token. Another context is never served this
     context's plugin, and a mismatching LS probe in another context cannot
     poison this context's verdict. Cached verdicts are tagged with
     `fmod_ls_gen`; shadow lookups hash read-only and never write shared
     state.
  2. **Content registration / overlap / ANY base.** Every plugin ELF is lifted
     once at its natural ELF address with `spu_lifter.py --plugin-base-rel`,
     which emits code-derived LS constants as `(ctx->ls_base + N) & mask`
     (branch/PC/link/return constants, `lqa/lqr/stqa/stqr`, drain return PCs,
     external stubs); the function table is private per plugin. An MFC GET of
     at least `code_size` bytes matching BOTH the content signature (FNV-1a-64
     of first min(256,size) bytes + big-endian size) and the full
     executable-segment hash registers `{base = lsa - code_va}` in the calling
     context. Overlapping instances resolve by live full-segment hash (exactly
     one match, otherwise ambiguous = interpreter); a fresh overlapping segment
     drops the stale instance in that context.
  3. **Gate + complete LS writer inventory (round-2 B1).** The gate covers the
     entire executable PT_LOAD; partial writes force a full-segment re-hash on
     next lookup. Every LS writer routes through the single inline
     `spu_fmod_ls_dirty(ctx, lsa, len)` in `spu_context.h` (outside
     `SPU_LS_NO_PROBES`), which checks the **full** `[lsa, lsa+len)` span
     against packed global `g_spu_fmod_ls_range` and only then calls the
     out-of-line `spu_fmod_note_ls_write` (O(1) page-mask + generation bump,
     never a 32-slot loop). `spu_ls_write32` passes 4 bytes and
     `spu_ls_write128` passes 16, so an unaligned 4-byte store straddling the
     range boundary invalidates (gate-test check). Hooked sites:
     - direct store helpers (`spu_context.h`), legacy/fast interpreter
       (`spu_interp.c`), atomic GETLLAR/uncommitted memset and taskset
       injection (`spu_channels.c`), MFC GET/PUT/skip-null memset
       (`spu_dma.h`), SMC microsteps (`spu_channels.c`);
     - image/context copies: `spu_lifted_thread.c`, `spurs_policy.c` (PM image
       copy **and** `KBE32` `SpursKernelContext` fields `0x1C0..0x1E7`),
       `spu_workload.c` (ELF PT_LOAD copies via `spu_elf_load_to_ls_ex`),
       `spu_drain.c` (jobdrain `0xDF0..0xE2F`);
     - LV2/PPU: `runtime/syscalls/lv2_register.c` `write_ls` (1/2/4/8-byte
       guest stores), `spu_load_image_to_ls` (memcpy/memset with the sctx
       when live), and `group_start` image load (via `t->sctx`), routed through
       `spu_ls_dirty(t->sctx, ...)`.
     Not hooked by invariant (fresh/local/raw): `spurs_job.c` and the
     initialization copies in `spu_workload.c`/`spu_lifted_thread.c` before a
     plugin instance is owned; `spu_raw.c` repoints `ctx->ls` away from
     `ls_store` so raw contexts never own/serve instances; `spu_raw.c` also
     writes guest RAM, not LS. `tools/test_spu_ls_writers.py` scans the source
     for raw writes to `ctx->ls`/`ls_store`/`ls` outside an audited per-file/
     per-pattern allowlist (41 entries) and asserts each required
     `spu_fmod_ls_dirty` hook site (13 sites) is present.
  4. **Side-effect-isolated self-check (round-2 B2/B3).**
     `PS3_FMOD_LIFT_VERIFY=N` (default 0) atomically claims a budget slot per
     entry. The reference pass runs the real interpreter on the real context in
     TLS verify-quiet mode (2): correct semantics and result applied once, but
     global interpreter counters/traces/diagnostics stay quiet. The shadow pass
     runs the lifted function on a full copy of `spu_context` + 256 KB LS in
     TLS shadow mode (1):
     - shadow channel/MFC handlers mutate ONLY the shadow copy: MFC commands
       `{cmd,lsa,ea,size,tag}` are recorded for both sides, a GET copies guest
       memory read-only into the shadow LS, a PUT is recorded with an FNV-1a-64
       digest of the source bytes and never writes guest RAM, atomic
       GETLLAR/PUTLLC/PUTLLUC semantics are mirrored in the shadow; channel
       locks/CVs/hostprof/PMW counters/user-mailbox hooks and global
       `mfc_engine` allocation are bypassed (`mfc_for(shadow)` is never
       called);
     - shadow interpreter fallback (unlifted branches/calls) runs in TLS
       shadow mode: it uses the pre-reference `g_spu_pending_evt` snapshot
       read-only (never consumes the global event), suppresses
       `g_spu_pending_evt_valid`/`g_spu_interp_last_pc`/`g_spu_interp_steps`,
       hostprof/jobprof counters, the global `s_trace` ring/dumps, HLE
       syscalls, diagnostic prints/probes and lifted `HALT-ASSERT` logs; the
       TLS mode globals are declared in `spu_interp.h` and defined in
       `spu_fmod_lift.c` so `spu_interp.c` stays free of thread-local
       variables (patch 29's source guard);
     - the shadow drain/indirect loops have **no 64-hop cap**; a generous
       hop/step budget exhaustion is **inconclusive**, not a mismatch: the
       verify budget slot is refunded, the reference interpreter result is
       kept, and the plugin is not disabled/counted as mismatch.
     The compare covers all 128 GPRs, full 256 KB LS, pc/status/stop_code,
     channel/mailbox/event/MFC/atomic/list-stall context state, and the
     recorded MFC command log (including PUT source digests). Any real
     difference disables the plugin permanently and logs `[FMODLIFT] MISMATCH
     image=<id> entry=0x... first_diff=...`; the real context keeps the
     interpreter result applied once. Allocation failure counts a mismatch and
     disables. On a match `verified` increments and the entry budget is
     consumed; `PS3_SPU_INTERP_FAST` on/off share the same bounded/no-rejoin
     interpreter path.
  5. **Abort-path parity + defaults (round-2 B5).** Under
     `--plugin-base-rel`, lifted `heqi` abort conditions emit
     `spu_fmod_halt_assert(ctx, ls_pc, "heqi")`: it suppresses the diagnostic
     line on a verify shadow, sets `ctx->pc` to the halt instruction,
     `ctx->stop_code = 0x1000`, `ctx->status = SPU_STATUS_STOPPED_BY_HALT`
     exactly like the interpreter, then calls `spu_halt`. The non-plugin
     lifter path still emits the old raw halt code untouched, so the main
     lifted tree is byte-identical. The real `spu_0007 0x1190` abort path now
     matches the interpreter with VERIFY=0 and VERIFY=1 instead of relying on
     the self-check to catch a divergence. The launcher still ships the lift
     **OFF**: runtime default OFF (`PS3_FMOD_LIFT` unset/0) and the Windows
     launcher's `PS3_FMOD_LIFT` / `PS3_FMOD_LIFT_VERIFY=64` lines are
     commented `rem set` with the reason documented (no real Windows audio
     demonstration yet). Do not uncomment until that demonstration exists.
  6. **Bisect/experiment knobs** remain (`PS3_FMOD_LIFT_ONLY`, `_MAX`,
     `_CONFIRM`, `_HEARTBEAT`). `CONFIRM=1` (default) serves only
     signature-GET registered instances; `CONFIRM=0` additionally content-scans
     registered function addresses at an unrecorded base with both signature
     and full hash match (`g_spu_fmod_confirm` bypasses the range guard).
- **Tests / evidence (round-2 fix; 2026-12-18):**
  - `make patch-check` (`LBP_PS3RECOMP_SRC`/`LBP_LBR_SRC` set, order 33 -> 35
    -> 36 -> 34): **PASS** (34 patches, reverse-check + sentinels + docs complete;
    new sentinels include `tools/test_spu_ls_writers.py`,
    `spu_fmod_ls_dirty`, `g_spu_interp_shadow_mode`,
    `spu_fmod_halt_assert` in both `spu_fmod_lift.c` and `spu_lifter.py`).
  - `make fmod-gate-test` (`-DSPU_LS_NO_PROBES`, eight passes: unset, 0, 1,
    ONLY=65, MAX=1, CONFIRM=0, HEARTBEAT=5, VERIFY=1): **PASS, 220 checks, 0
    fail** (3+3+37+15+41+38+37+46), including the new
    unaligned-boundary `spu_ls_write32(cs-2)` invalidation check, real
    direct-store invalidation, multi-context no-serve/no-poison and the
    self-check match/mismatch counters.
  - `tools/test_spu_fmod_lift.py` (patched tree, legacy + fast): **52 checks
    pass each** + separate 2-thread concurrent verify **4 atomic claims** each
    (`THREADS OK`). New coverage: >64 active trampoline hops verify with no
    false mismatch/disable; infinite-hop budget exhaustion keeps the
    interpreter result, refunds the verify slot and never disables/counts
    mismatch; isolated shadow interpreter fallback (brsl trace + `stop 0x110`
    pending event + halt helper) leaves every global event/interp counter/
    trace/hostprof/jobprof byte identical and emits no shadow `HALT-ASSERT`;
    synthetic plugin-only lifted `heqi` abort matches `pc`/`stop_code`/status
    in both shadow verify and a trusted call after the budget.
  - `tools/test_spu_ls_writers.py`: **PASS** — all raw LS writers match 41
    audited entries; structural `spu_fmod_ls_dirty` hook sites 13/13 present.
  - Scratch differential (not committed; game-derived bytes only under
    `.tmp/n3/fmodlift2-fix/verify-r2`, fresh seeds base `0xF00DBAAD20261220`,
    clang 22 `-O2 -msse4.1`, generated plugin TUs `-DSPU_LS_NO_PROBES`):
    real runtime + new-lifter plugin lifts, 16 entries x 300 trials (100 per
    base: recorded, 0x18000, 0x2B000) x legacy+fast = **9,600 trials, 0
    mismatches, 4,800 lifted/mode, 0 halted/stopped, 0 unresolved**; compares
    full 256 KB LS, 128 GPRs, pc/status/stop_code and 4 MB guest-memory hash.
  - B2 repro (`spu_0022` `0x1c0` and `0x418`, VERIFY=1, 10 trials each,
    legacy + fast): `mismatches=0`, `fmod_mismatch=0`, `verified=1`, plugin
    stays enabled (no false MISMATCH/disable).
  - Round-2 B5 abort parity on real `spu_0007` natural `0x1190` (legacy +
    fast): VERIFY=0 50 trials each -> `mismatches=0, halted=50, lifted=50`;
    VERIFY=1 10 trials each -> `mismatches=0, fmod_mismatch=0, verified=1`,
    plugin enabled, interpreter `pc`/`stop_code`/status preserved.
  - Corrupted-function negative tests (`spu_0001 0x90` `spu_ai` 4->8;
    `spu_0022 0x178` `ila(0x1C0)`->`0x1C1`; 20 trials each, legacy + fast):
    VERIFY=0 -> 20/20 mismatches each; VERIFY=1 -> `mismatches=0, lifted=0`,
    `fmod_mismatch=1`, plugin permanently disabled, log
    `[FMODLIFT] MISMATCH image=65 ... first_diff=ls@0x258E0` /
    `image=86 ... first_diff=ls@0x27037`, interpreter result kept.
  - Synthetic shadow MFC-PUT (`shadowput`): `detected=1 disabled=1
    untouched=1 noslot=1 notverified=1 pcok=1 g3ok=1 slots=0->0` (guest RAM
    untouched, no global MFC slot allocated).
  - Knob-OFF differential vs current `main` (`base35` = patches 33 + 35):
    identical lifted sources for `pm_wws 0x2340`, `pm_wws 0x3488` and
    job-module DMA `0x49B4`; 400 seeds each on identical ctx/LS/RAM with
    `PS3_FMOD_LIFT` unset (and `=0`): **400/400 identical semantic hash lines
    per mode**, only `sizeof(spu_context)` 268,848 -> 270,160 differs.
  - Main-lift parity: non-plugin `spu_lifter.py` old-stack vs patched on all
    23 analysis ELFs = **23/23 byte-identical outputs**; plugin lift dry run
    via `tools/lbp_fmod_lift.sh` twice: 20/20 plugin ELFs, 2,256 functions,
    20 registrations, 121 `spu_fmod_halt_assert` refs, both runs
    byte-identical (`sha256 af9f54eca9e88182ce4fcd51c9c47eb521df6adf9fae3149d46ce92ae2bf9650`).
  - `make ci-tests` (`nice -n 19`): **79 pass, 0 fail, 4 skip (83 total)**;
    `tools/test_spu_fmod_lift.py`, `tools/test_spu_ls_writers.py` and all
    existing runtime/fixture tests PASS.
  - `make linux-vk-patched` (`MODE=full`, patched tree, `--cpus 3`): **PASS**,
    ctest **11/11** passed.
  - Windows syntax: `clang --target=x86_64-pc-windows-msvc -fsyntax-only
    -std=c17 -O2 -msse4.1 -Wno-deprecated-declarations` against xwin headers
    (`~/.local/share/xwin`) -> rc 0, 0 diagnostics on
    `spu_fmod_lift.c`, `spu_channels.c`, `spu_drain.c`, `spu_interp.c`,
    `spurs_policy.c`, `spu_lifted_thread.c`, `spu_workload.c`,
    `spu_job_prof.c`, `lv2_register.c`, `spu_interp_selftest.c`,
    `test_spu_interpreter_ilh.c`, `test_mfc_resume_elements.c`,
    `tools/fmod_gate_test.c` (`-DSPU_LS_NO_PROBES`), generated sample plugin
    TUs (`-DSPU_LS_NO_PROBES`) and `fmod_register.c`. NOT standalone
    syntax-checked (missing generated fixture headers `spu_optab.h` /
    `fnms_test_lifted.h`, same as prior round): `spu_interp_diff_test.c` and
    `tests/test_spu_fnms_zero_extended.c`; ci-tests compiles the latter on
    Linux. Also clean: `bash -n` on touched shell scripts and
    `python3 -m py_compile` on touched tools.
  - NOT run: `make pkg`, `make wine-test`, `make host-tests`, no Docker
    Windows build/link, no RTX/game/audio run (hence launcher default OFF).
- **How to disable / roll back:** at run time leave `PS3_FMOD_LIFT` unset or set
  `PS3_FMOD_LIFT=0` (runtime is byte-identical old behaviour; hooks are a
  cached-int/range test and instance range is 0 when no plugin is registered).
  To remove the patch: delete its `apply_patch` line and preflight entry, the
  sentinel lines (`tools/test_spu_fmod_lift.py`, `tools/test_spu_ls_writers.py`
  + the fmod_lift/context/interp/lifter patterns), this row/section, the
  launcher comments, and revert the top-level tools (`lbp_fmod_bases.py`,
  `lbp_fmod_lift.sh`, `fmod_gate_test.c`, `fmod-gate-test.sh`) to patch 23's
  versions (or `git revert -m 1 <merge>`); patch 24's fixture source lists
  still include `spu_fmod_lift.c` and work with patch 23's file.
- **Review state:** round-2 fix for independent NSSub+ re-review verdict FAIL
  (B1-B5, `.tmp/n3/review-fmodlift2-2/VERDICT.md`, review 2026-12-18; fixes
  2026-12-18 on branch `agent/fmodlift2-1` rebased on `main` at 8307ceb /
  patch 35). Re-review required before merge. Remaining risks: the self-check
  covers the first N calls per entry and later calls are trusted (keep
  launcher default OFF until a real Windows audio run validates benefit);
  timing channels (RdDec) or host mailbox hooks that consume writes could make
  a correct entry compare unequal and disable the plugin (safe fallback to the
  interpreter); split code loads not covered by one GET stay on the
  interpreter; only observed entries/random-state paths plus targeted synthetic
  tests are covered, not every branch of all 2256 functions.

## ps3recomp-lbp-negrejoin (patch 38; negative rejoin cache for the fast SPU interpreter; APPLIED AFTER 34 fmodlift2)

- **Files:** `docker/patches/ps3recomp-lbp-negrejoin.patch` modifies
  `runtime/spu/spu_interp.c` (per-slot negative rejoin table + cache logic +
  `PS3_SPU_NEGREJOIN`), `runtime/spu/spu_interp.h` (`g_spu_lifted_gen` /
  `spu_lifted_bump` declaration), `runtime/spu/spu_channels.c` (generation
  counter definition + registry/overlay/task residency bumps) and
  `runtime/spu/spu_fmod_lift.c` (FMOD registration/instance/gate/disable
  bumps), and adds generation-counter stubs to the interpreter-only fixtures
  `runtime/spu/tests/spu_interp_diff_test.c`,
  `runtime/spu/tests/spu_interp_selftest.c`,
  `runtime/spu/tests/test_spu_interpreter_ilh.c`,
  `tests/test_spu_fnms_zero_extended.c`, plus the wrch-bump stub, a new
  gen-bump control case and a two-mode (cache ON / `PS3_SPU_NEGREJOIN=0`) run
  in `tools/test_spu_interp_fast.py` (inside the ps3recomp snapshot). Top-level
  MR files: `docker/scripts/container/dist-win.sh` (preflight + slot 38
  `apply_patch`), `docker/scripts/patchstack-lib.sh` (5 sentinels),
  `docs/PATCH_STACK.md` (this row/section + lift-hash note),
  `tools/fmod_gate_test.c` (`g_spu_lifted_gen`/`spu_lifted_bump` stub because
  the fixture links `spu_fmod_lift.c` without `spu_channels.c`).
- **Order / wiring:** slot **38 is applied after the existing stack, right
  after slot 34 `fmodlift2`** (`33 lsnoprobe -> 35 spufast -> 36 spufp -> 40
  spufp2 -> 34 fmodlift2 -> 38 negrejoin`, both backends). It cannot be placed before 34:
  patch 34 rewrites `spu_fmod_lift.c` (all hook sites this patch bumps) and
  rebases `spu_interp.c/.h` + `tools/test_spu_interp_fast.py`; the proposal
  diff was generated against the post-34 tree and pre-34 apply fails with
  context conflicts (checked on a fresh post-36 tree). `dist-win.sh` preflight
  `for _p` lists the patch; `patchstack-lib.sh` sentinels assert
  `PS3_SPU_NEGREJOIN` + `SPU_NEG_N` in `spu_interp.c`, `g_spu_lifted_gen` in
  `spu_interp.h`, and `spu_lifted_bump` in `spu_channels.c` and
  `spu_fmod_lift.c`. **Not in `PATCH_HASH` or `VK_PATCH_HASH`** (runtime-only,
  no lifter/lifted-output/compile-flag change; a `LBP_DIST_REUSE=1` lift
  stays valid and the changed headers/sources rebuild the runtime objects).
- **Design:**
  1. **Negative rejoin cache.** The fast loop appends a 256-entry direct-mapped
     table (`spu_neg_ent { uint32_t lsa; uint32_t pad; uint64_t epoch; }`,
     16 B x 256 = 4 KiB) to the existing per-fiber/thread decode-cache
     allocation (`spu_ic_get`), so it is still owned and freed by the same
     platform slot destructor (no new TLS, no allocation for fibers that never
     enter the fast loop). Each run bumps the global 64-bit `s_spu_neg_epoch`
     and stores the local epoch; a hit requires both `lsa == pc` and
     `epoch == neg_epoch`. The 64-bit epoch makes cross-run tag reuse
     impossible in practice (a 32-bit epoch could alias a stale non-zero entry
     after 2^32 bumps; the wrap-to-0 guard still clears the slot's table). A
     slot only ever caches **negative** answers; a positive rejoin is still
     re-evaluated every step (so the lookup cost is paid once per PC per
     generation/image, and any hit/rejoin path is unchanged). `stop_lsa` still
     wins before the cache; the legacy loop is untouched and
     `PS3_SPU_INTERP_FAST` is still required.
  2. **Generation counter and invalidation (release/acquire).**
     `g_spu_lifted_gen` is defined in `spu_channels.c`;
     `spu_lifted_bump()` is a **release** `__atomic_fetch_add` called **after**
     the state write, and every fast-loop read is an **acquire** load (the
     same instruction as relaxed on x86-64). Bumped by every mutation that can
     alter a `spu_lifted_lookup()` answer for an existing context:
     - `spu_channels.c`: `spu_register_function` (after hash insert);
       `spu_overlay_register_source`, `_register_region` (after the span write),
       `_register_sig`; `spu_overlay_note_get` only when it actually changes
       state (evicts a `resident_code[]` span, assigns a span or changes
       `resident_ovl`) — ordinary DMA GETs do not bump, so they no longer
       flush other threads' caches; `spu_taskset_register_task_entry`,
       `spu_taskset_register_task_elf`; `spu_indirect_branch` after every
       `resident_task` change (clear below the task region, depth-0 resume set,
       adopted task image) and after the WWS job-module `resident_ovl` change.
     - `spu_fmod_lift.c`: `spu_fmod_register_plugin`,
       `spu_fmod_register_function`, `register_instance` (after the instance/
       range/page-mask writes, including the `slot < 0` path that may have
       dropped overlapping instances, and the `CONFIRM=0` content-scan
       registration path), `fmod_invalidate_range` (after the per-context
       `fmod_ls_gen` increment; this covers `note_get`/`note_put`/
       `note_ls_write` without a separate entry bump), and `disable_plugin`.
     The fast loop loads `g_spu_lifted_gen` (acquire) before consulting the
     table; if it or `ctx->image_id` changed, it bumps the local epoch
     (invalidating every entry) and re-reads. The 0xA70 HLE syscall path also
     refreshes the epoch. A new run always uses a fresh epoch, so mutations
     between runs need no bump; the release-after-write + acquire-before-read
     pairing covers concurrent host threads and mid-run HLE/channel/DMA hooks
     (a reader that sees a new generation is guaranteed to see the state
     written before the bump, so it cannot cache a stale negative under it).
     Epoch wrap to 0 clears the slot's table before bumping again.
  3. **Kill switch `PS3_SPU_NEGREJOIN`** (default **ON**; `=0` disables): when
     off, the fast loop performs the pre-patch `spu_lifted_lookup` probe every
     step (still correct, just slower); the env is read once and cached like
     the other interpreter knobs. Default ON is justified because the
     bit-exact differential test passes with the cache enabled; the test runs
     both ON and `=0`.
  4. **Test-fixture support.** Fixtures that compile/include
     `runtime/spu/spu_interp.c` without `spu_channels.c` define
     `uint32_t g_spu_lifted_gen = 1; void spu_lifted_bump(void) { }`;
     `tools/test_spu_interp_fast.py` bumps the generation in its `spu_wrch`
     stub (matching the runtime's overlay `note_get` bump) and adds a control
     case where a PC cached negative at `0x04` is registered as lifted by a
     mid-run `wrch` and reached again by a branch (must rejoin after 4 steps
     in both modes). `tools/fmod_gate_test.c` defines the counter stub because
     the gate fixture links `spu_fmod_lift.c` without `spu_channels.c`.
- **Performance (measured by the source proposal, `.tmp/n4/audioopt/report.md`):**
  real FMOD lowpass loop under the fast interpreter 11.10 -> 5.92 ns/step
  (stable data; 12.9 -> 8.9 worst case), integer kernel 8.65 -> 4.33 ns/step,
  cache-hit overhead 0.76 ns/step; `spu_lifted_lookup` was 5.40 ns/call on the
  real compiled runtime. Saving ~5.0-5.4 ns/step x 35.7M steps/s img=4
  interpreter load = **~0.18-0.20 core** (~50% of the img=4 plugin
  interpreter CPU, per-block burst ~2.0 -> ~1.1 ms); helps Bink/policy/WWS
  interpreted code too. The added knob check is a cached branch; the
  generation reload is one acquire atomic load per interpreted step (the same
  instruction as relaxed on x86-64). The 4 KiB (vs 2 KiB) table is still a
  single slot-owned allocation; `spu_overlay_note_get` only bumps when a GET
  overlaps/evicts resident code or matches a registered overlay, so ordinary
  DMA GETs leave the generation unchanged.
- **Tests / evidence (this MR, 2026-12-18; worktree `agent/negrejoin-1` on
  `main` 62ab3fb; all commands re-run after fix round 1 with identical
  results):**
  - `tools/test_spu_interp_fast.py` on the patched tree: **PASS** in both
    modes — default (cache ON) and `PS3_SPU_NEGREJOIN=0` — each running
    620,600 single-instruction cases (24,824 words x 25 states), 5,000 random
    programs, 79,000 targeted cases, B1 negative-rejoin regression, stale
    `stop_code==0x110`, epoch-repro, 32-thread x 4-round decode-cache lifecycle,
    per-fiber slot lifecycle, control (incl. the new gen-bump invalidation
    case) and the static source guard (`MYDIFF: PASS`).
  - `make patch-check` (`LBP_PS3RECOMP_SRC`/`LBP_LBR_SRC` set): **PASS**
    (43 patches: 37 ps3recomp + 6 LittleBigRecomp in order, reverse-check +
    sentinels + docs complete).
  - `make ci-tests` (`nice -n 19`): **80 pass, 0 fail, 4 skip (84 total)**,
    same baseline as before the patch (includes `test_spu_fmod_lift.py`,
    `test_spu_ls_writers.py`, `test_spufast.py`,
    `test_spu_interpreter_ilh.py`, `test_spu_fnms_zero_extended.py`).
  - `make fmod-gate-test`: **PASS, 8 passes, 220 checks, 0 fail**
    (3+3+37+15+41+38+37+46).
  - `make linux-vk-patched` (`MODE=full`): **PASS**, patched tree built,
    ctest **11/11** passed, 0 failed.
  - `bash -n` on all `docker/scripts/**/*.sh`: OK.
  - NOT run: `make pkg`, `make wine-test`, Windows xwin build, real
    game/RTX/audio run (runtime-only change; measured numbers are from the
    proposal's host microbench, not an in-game run).
- **How to disable / roll back:** at run time set `PS3_SPU_NEGREJOIN=0`
  (default ON; no relift needed; legacy/old per-step lookup behaviour). To
  remove the patch: delete `docker/patches/ps3recomp-lbp-negrejoin.patch`, its
  preflight entry and `apply_patch` line in
  `docker/scripts/container/dist-win.sh`, the five sentinel patterns in
  `docker/scripts/patchstack-lib.sh`, this row/section and the lift-hash note,
  and the `g_spu_lifted_gen`/`spu_lifted_bump` stub in
  `tools/fmod_gate_test.c` (or `git revert -m 1 <merge>`); nothing else in
  the stack depends on it.
- **Review state:** independent NSSub+ review
  `.tmp/n4/review-negrejoin/VERDICT.md` verdict **CONDITIONAL** (no
  wrong-output path found; adversarial real-runtime tests included LS
  self-modifying `stqd`, overlay swap via DMA GET, FMOD code GET/instance,
  cross-thread generation bump and a dynamic bump-inventory check all pass).
  **Fix round 1 (new commit on `agent/negrejoin-1` on top of `2201131`):**
  (B1) `spu_lifted_bump()` is now a release RMW moved **after** the state
  write at every flagged site (`spu_overlay_register_source/_sig`, overlay
  `note_get`, `register_instance`, fmod `note_get`/`note_ls_write` now rely on
  `fmod_invalidate_range`/`register_instance` which bump after their writes),
  and the fast loop reads `g_spu_lifted_gen` with acquire semantics;
  (B2) the per-slot table uses 16-byte entries with a 64-bit `s_spu_neg_epoch`
  so wrap cannot alias a stale entry (4 KiB per slot); (perf note)
  `spu_overlay_note_get` now bumps only when it actually evicts/assigns a
  resident code span or changes `resident_ovl`, not on every DMA GET;
  (B3) MR.md no longer claims `git diff --check` is clean for the patch file
  (whitespace-only embedded context lines match every existing
  `docker/patches/*.patch`). Re-verified on the updated patch: `bash -n` all
  `docker/scripts/**/*.sh` OK; `make patch-check` PASS (43 patches, docs
  complete); `tools/test_spu_interp_fast.py` PASS both modes; `make ci-tests`
  80/0/4; `make fmod-gate-test` 220 checks 0 fail; `make linux-vk-patched`
  MODE=full ctest 11/11. Re-review required before merge. Scoped risk: the
  cache is negative-only and keyed on a release/acquire generation counter
  whose post-write bump inventory is audited above; a missed bump would only
  delay a newly appeared lifted entry until the next run/generation change, so
  reviewers should re-check the mutator inventory when touching
  `spu_lifted_lookup`, registry, overlay/taskset residency or
  `spu_fmod_lift.c` state.

## ps3recomp-lbp-spursarg9 (patch 41; SPURS workload maxContention arg9 recovery + `[SPURSLANES]`)

- **File:** `docker/patches/ps3recomp-lbp-spursarg9.patch` (4 ps3recomp files:
  `libs/spurs/cellSpurs.c`, `runtime/ppu/ppu_sysprx.cpp`,
  `tests/test_spurs_scheduler.c`, `tools/test_spurs_scheduler.py`). No new TU,
  no fixture source-list change, no CMake change, no LittleBigRecomp half.
- **Order / wiring:** applied all-backends **after slot 38 `negrejoin`**
  (authoritative order 33 -> 35 -> 36 -> 40 -> 34 -> 38 -> 41 -> 42; patch 38 applies
  after 34 `fmodlift2`, patch 41 after 38, disjoint hunks; patch 42 `spuchan` follows 41). Added to the
  `dist-win.sh` preflight `for _p` list and to
  `patchstack-lib.sh` sentinels (`spurs_workload_arg9_maxcont` in
  `cellSpurs.c` and `tests/test_spurs_scheduler.c`, `PS3_SPURS_LANES` in
  `cellSpurs.c`, `hle_cellSpursWorkloadAttributeInitialize` in
  `ppu_sysprx.cpp`). **Not in `PATCH_HASH` or `VK_PATCH_HASH`**: runtime/test
  only, no lifter or lifted-output tooling change, so a `LBP_DIST_REUSE=1`
  lift marker stays valid and no relift is needed.
- **Root cause (independently verified before implementing):**
  - `_cellSpursWorkloadAttributeInitialize` (the NID 0xEFEB2679 import LBP
    links) had only an 8-argument C signature and hardcoded
    `WKATTR_MAX_CONT = 1` ("9th arg is beyond the 8-GPR adapter");
    `cellSpursAddWorkload(WithAttribute)` published that 1 into
    `s_workloads[].maxContention` and the guest `wklMaxContention` byte, and
    the coordinator admits a workload only while `si->active[wid] < maxcont`.
    All 14 WWS job workloads therefore ran at most one lane each.
  - The guest passes maxContention=5 as the 9th argument. Lifted
    `ppu_recomp_008.cpp` `func_004D0AB0` (PA 0x4D0AB0) copies its r6
    (maxContention) through r28/r0 and writes it at line 110835
    `vm_write64(ctx->gpr[1] + 0x70, ctx->gpr[0])`, then calls the import stub
    `func_00745414`; the corresponding machine code in EBOOT.elf (VA 0x4D0B80,
    file offset VA-0x10000 in PT_LOAD 1) is `0xF8010070` = `std r0,0x70(r1)`
    (DS field 28 * 4 = 112 = 0x70) followed by `bl` at 0x4D0B84 to stub
    0x745414 (NID 0xEFEB2679; `analysis/imports.json` and
    generated `ppu_hle_nids.cpp:1915`). The 14-workload add loop in
    `ppu_recomp_006.cpp` sets `r6 = 5` at both calls to `func_004D0AB0`
    (lines ~108804/108867 on the BCES00611 lift). Smoke log
    `.tmp/nssub-lbpwin-1/logs/wine-smoke3.log:1851/1854` shows the raw attr
    `+20: 00000001 00000001` (minC=1, maxC=1) where the guest wanted 5.
  - PPC64 ELFv1 ABI: 48-byte linkage + 8 doubleword shadow slots for r3..r10
    puts arg9 at SP+0x70 (112); same convention already used by
    `cellSaveData.c` (`SAVEDATA_ARG9_SP_OFF 112`). **Big-endian correction
    vs `.tmp/n4/concur/proposed.diff`:** the guest stores arg9 as a 64-bit
    `std`, so the u32 value 5 is right-justified in the LOW word of the
    big-endian doubleword at SP+0x70. `vm_read32(SP+0x70)` returns the zero
    high word (0), which the clamp would turn into 1 and silently disable the
    fix; the patch reads `vm_read64(SP+0x70)` (low word), with a fallback to
    the high word only when the low word is zero for a hypothetical `stw`-at-
    0x70 caller. `runtime/ppu/ppu_sysprx.cpp` registers ctx handlers for both
    NIDs: `_cellSpursWorkloadAttributeInitialize` (0xEFEB2679) and the
    non-underscore `cellSpursWorkloadAttributeInitialize` (0xFD4204D7), which
    had the same dropped 9th-arg class (LBP does not import 0xFD4204D7; its
    existing public C host-struct layout is left unchanged, only the arg9
    path/override is wired).
- **Design / knobs (all default OFF = legacy behaviour):**
  - `PS3_SPURS_WK_ARG9=1`: ctx handlers read the real arg9 via
    `spurs_workload_arg9_maxcont(sp)` (clamp 1..8; invalid -> 1) and log the
    first 24 calls `[cellSpurs] _WorkloadAttributeInitialize arg9(maxCont)=N
    (SP+0x70 raw=0x... sp=0x...)`. Unset/0: both handlers pass 1 (legacy;
    for the public NID this replaces the previous undefined/garbage 9th host
    argument with the legacy 1 rather than leaving UB).
  - `PS3_SPURS_PM_MAXCONT=1..8`: cached override of the effective
    maxContention in `spurs_workload_attr_initialize_impl`,
    `cellSpursWorkloadAttributeInitialize`, `cellSpursAddWorkload`
    (host field + guest byte; values > 8 clamp to 8 before the override) and
    `cellSpursSetMaxContention` **only when the requested value is non-zero**
    (a guest `SetMaxContention(wid, 0)` still disables the workload, as the
    existing scheduler test asserts). Invalid/unset env = off.
  - `PS3_SPURS_PM_PRIO_ALL=1`: coordinator ignores zero per-lane priority bytes
    during admission (eligibility A/B; default keeps priority 0 = lane
    ineligible).
  - `PS3_SPURS_LANES=1` (or implicitly `PS3_SPUJOB_PROF=1` /
    `PS3_HOSTPROF=1`): coordinator prints once per second to stderr
    `[SPURSLANES] <prefix> lanes=N busy_ms=[...] nopend_ms=[...]
    maxcont_ms=[...] prio_ms=[...] nopm_ms=[...]` per lane, in ns
    accumulators printed as ms with 0.1 ms precision. `busy` = worker wall
    time inside `spu_run_policy_module`; the coordinator attributes each
    free lane's interval since its last free observation (accounting for the
    worker's `free_ns`, so busy and idle intervals do not double count) to
    nopend (no ready/signal work), maxcont (ready work blocked by
    `active[wid] >= maxcont`), prio (ready work blocked only by zero
    priority), or nopm (ready work whose policy module is unresolved); an
    admission interval is attributed as nopend. On lanes-off the coordinator
    does one cached atomic int load per pass and the worker reads no clock;
    no new thread, no new timer, no spin (existing CV wait/pass loop only).
- **Multi-lane PM safety (2+ lanes on the same workload):** the coordinator
  already supported `maxContention > 1`; this patch does not weaken it:
  `si->active[wid]` and `slot->busy` are only touched under `si->lock`, the
  cap check and increment happen in the same coordinator thread, and one
  ready unit (or signal bit) is consumed under `spu_lockline_lock` per
  admission. Workers for different lanes use distinct resident contexts:
  `spurs_policy.c` indexes `PmSlot` by `(instance EA, wid, lane)` with a
  per-slot SRW lock, so two lanes running the same wid keep separate LS and
  `spu_context`; `spurs_policy` directory locks / atomic `users`,
  `workload_users`, `retiring`, and the `PS3_PM_SLOTCACHE` generation keep
  slot lifetime safe against RemoveWorkload/Finalize (`RemoveWorkload` checks
  `si->active` and `spurs_policy_release_workload` returns BUSY while users
  exist; `Finalize` joins coordinator + workers before
  `spurs_policy_release_instance`). Per-run counters (`g_spurs_pm_polls`,
  `g_spurs_pm_exited`, `g_wws_batch_gets`) are `SPU_THREAD_LOCAL` per
  worker; shared guest lock lines are serialized by the existing lockline
  lock; the only new shared state is the per-instance `[SPURSLANES]`
  accumulators, updated under `si->lock`. No race was found requiring a fix.
  The host fixture now covers maxContention 1 vs 5 on five lanes.
- **Tests / evidence:**
  - `make patch-check` (with `LBP_PS3RECOMP_SRC=/home/tymek/NSDev/lbp1/ps3recomp`
    `LBP_LBR_SRC=/home/tymek/NSDev/lbp1/LittleBigRecomp`): **PASS** (whole
    stack incl. `ps3recomp-lbp-spursarg9.patch`; reverse-check, target files,
    sentinels, documentation complete).
  - `tools/test_spurs_scheduler.py` extended (same fixture/C TU, no new test
    file): 9 env variants including `PS3_SPURS_LANES=1` (asserts a
    `[SPURSLANES]` line with all five field arrays and `nopend_ms` ~1000 ms
    on an idle lane; default run asserts the line is absent) and attr-only
    modes for `PS3_SPURS_WK_ARG9`, `PS3_SPURS_PM_MAXCONT=5`,
    `PS3_SPURS_PM_PRIO_ALL`. New C checks: SP+0x70 `std` doubleword layout
    (raw=5, `vm_read32` high half=0, `spurs_workload_arg9_maxcont`=5; low
    word invalid/0/9 -> 1; `stw` high-word fallback), attr BE layout/min/max/
    clamp/override, legacy 8-arg entry, public entry, and the coordinator
    model: one workload with five lanes and readyCount=8, maxContention=1 vs
    5, held policy runs -> readyCount drops by exactly maxc (7 vs 3),
    active/peak/CURCONT == maxc and never exceed it, then release consumes
    the remaining credits to 0 and peak stays == maxc.
  - `nice -n 19 make ci-tests`: **80 pass / 0 fail / 4 skip (84 total)** —
    baseline counts unchanged; `tools/test_spurs_scheduler.py` PASS.
  - `make fmod-gate-test`: **PASS** (8 passes, 3+3+37+15+41+38+37+46 checks,
    0 fail).
  - `nice -n 19 make linux-vk-patched` (MODE=full, patched tree, lavapipe):
    **PASS**, ctest **11/11**, 0 failed.
  - `bash -n docker/scripts/container/dist-win.sh docker/scripts/patchstack-lib.sh`:
    OK; `python3 -m py_compile tools/test_spurs_scheduler.py`: OK.
  - Windows syntax: `clang --target=x86_64-pc-windows-msvc -fsyntax-only`
    (`-std=c17` for `libs/spurs/cellSpurs.c`, `-std=c++17` for
    `runtime/ppu/ppu_sysprx.cpp`, xwin headers, generated `ppu_recomp.h` for
    the latter): rc=0, only pre-existing header warnings. Host
    `clang -fsyntax-only` on `tests/test_spurs_scheduler.c` rc=0.
  - NOT run: `make pkg`, `make wine-test`, no Windows/RTX game run (per
    task); the A/B effect on the real game is the owner's run.
- **How to disable / roll back:** at run time leave `PS3_SPURS_WK_ARG9`,
  `PS3_SPURS_PM_MAXCONT` and `PS3_SPURS_PM_PRIO_ALL` unset/0 (legacy
  maxContention=1, no `[SPURSLANES]` unless `PS3_SPURS_LANES=1` or
  SPUJOB_PROF/HOSTPROF is on). To remove the patch: delete its `apply_patch`
  line and preflight entry in `dist-win.sh`, its 4 sentinel lines in
  `patchstack-lib.sh`, the apply-order row/section/hash paragraph in this
  file, and the patch file (or `git revert -m 1 <merge>`).
- **Risk / A/B:** default OFF keeps the legacy single-lane scheduling; the
  only default-path change is that both NIDs now dispatch through ctx
  handlers with the same r3..r10 values (and the public NID gets maxCont=1
  instead of an undefined host 9th argument). With `PS3_SPURS_WK_ARG9=1`
  (or `PS3_SPURS_PM_MAXCONT=5`) up to 5 lanes can run the same workload
  concurrently; watch `[pm-claim]` / `[SPURSLANES] maxcont_ms` (expect -> 0),
  `[SPUJOBS] active_avg`, `[PMWAIT]`, `[PACE]` fps. If a lane stalls in the
  persistent-LS wwsjob PM path, try `SPURS_PM_FRESH=1` (existing diagnostic)
  before suspecting the coordinator; multi-lane lockline contention/PM
  persistence semantics in the real game are not validated by the host test.
- **Review state:** independent NSSub+ review `.tmp/n4/review-spursarg9/VERDICT.md`
  verdict **PASS** (0 blockers; mechanical merge precondition resolved: merged
  `main` `5709407` (patch 38 negrejoin), order ... -> 34 -> 38 -> 41, wiring
  conflict union-resolved; no code changes to the patch).
## ps3recomp-lbp-spuchan (patch 42; SPU channel/DMA/profile fast paths; APPLIED LAST AFTER 38, 41)

- **Files:** `docker/patches/ps3recomp-lbp-spuchan.patch` modifies
  `runtime/spu/spu_channels.c` (part A: `spu_wrch` MFC parameter fast path +
  out-of-line `spu_wrch_mfc_op`), `runtime/spu/spu_dma.h` (part B:
  `spu_dma_has_poison` SIMD POISON-DMA scan + `g_spu_ls_watch_n` fast gate),
  `runtime/diag/hostprof.c`, `runtime/diag/hostprof.h` and
  `runtime/ppu/tests/boot_main.cpp` (part C: `PS3_GPROF_TOP`/`HOSTPROF_TOP_MAX`
  64/`hostprof_gprof_top`), and adds `runtime/spu/tests/test_spu_spuchan.c` +
  `tools/test_spuchan.py` (plus the part-A fixture expectation update in
  `runtime/spu/tests/test_spufast.c`: plain parameter-register stores are
  fast-path field writes and no longer allocate the MFC engine; plus the
  reviewer-advisory `int g_spu_ls_watch_n = 0;` stub in
  `runtime/spu/tests/test_mfc_resume_elements.c` so that fixture links at
  `-O0`/debug too). Top-level MR
  files: `docker/scripts/container/dist-win.sh`
  (preflight + slot 42 `apply_patch`), `docker/scripts/patchstack-lib.sh`
  (sentinels), `docs/PATCH_STACK.md` (this row/section + lift-hash note).
- **Order / wiring:** slot **42 is applied last, right after slot 38
  `negrejoin` and slot 41 `spursarg9`** (`33 lsnoprobe -> 35 spufast -> 36
  spufp -> 34 fmodlift2 -> 38 negrejoin -> 41 spursarg9 -> 42 spuchan`, both
  backends). Patch 38 also edits
  `spu_channels.c` (generation bumps), so the three source diffs from
  `.tmp/n4/mixer/` were regenerated against the post-38 patched stack; the
  hunks are disjoint. `dist-win.sh` preflight `for _p` lists the patch; the
  slot-42 `apply_patch` is after slots 38 and 41. **Not in `PATCH_HASH` or
  `VK_PATCH_HASH`:** runtime-only (only `spu_channels.c`, `spu_dma.h`,
  `hostprof.[ch]`, `boot_main.cpp` and tests; no lifter, lifted output,
  compile flag or lift tooling), so a `LBP_DIST_REUSE=1` lift stays valid and
  the changed headers/sources rebuild the runtime objects. The three parts
  are independent (disjoint files) and each has its own sentinels so a
  reviewer can drop any one part by deleting its hunks from the patch file,
  its `patchstack-lib.sh` sentinels, its test coverage and its docs lines.
- **Design:**
  1. **Part A — `spu_wrch` MFC parameter fast path (`spu_channels.c`).**
     `spu_wrch` previously inlined
     `mfc_channel_write -> mfc_submit -> mfc_do_transfer`, giving every
     channel write a ~0x498-byte stack frame and a 6-register save/restore
     (measured 9-14 ns even for a plain `MFC_EAL` store). The MFC command /
     tag-update / stall-ack / other MFC channels now go to a
     `static __attribute__((noinline)) void spu_wrch_mfc_op(ctx, channel, v,
     _hp_on)` whose body is the original block verbatim (atomic line-op
     check/PMWAIT atomic site, `mfc_channel_write` submit, exact GET/PUT
     opcode-class hostprof events, PMWAIT DMA notes, `MFC_WrTagUpdate` event
     raise + wake). The six plain parameter registers (`MFC_LSA`, `MFC_EAH`,
     `MFC_EAL`, `MFC_Size`, `MFC_TagID` masked `& 0x1F`, `MFC_WrTagMask`)
     take an early inline switch that stores the field and returns. The
     hooks before the split are unchanged and run in the same order/logic for
     every channel: fmod shadow/verify capture, `SPU_CHHIST` counter, `v =
     value._u32[0]`, `hostprof_is_on()`, `spu_hp_channel_tick`, PMWAIT
     `spu_pmwait_note_wrch`. Non-MFC channels fall through to the unchanged
     `switch (channel)`. No env knob: pure equivalent refactor.
  2. **Part B — SIMD POISON-DMA scan + LS-watch gate (`spu_dma.h`).**
     `spu_dma_has_poison(const void*, uint32_t)` replaces the per-4-byte-word
     scalar loop that ran on every PUT (`mfc_do_transfer`): under
     `__SSE2__ && !__ARM_NEON` it compares 16 bytes/iteration
     (`_mm_loadu_si128` + `_mm_cmpeq_epi32` + `_mm_movemask_epi8`) and then
     scans the <16-byte tail (and any non-SSE2/NEON build keeps the scalar
     loop); every 4-byte-aligned word in `[0,size)` is tested exactly once,
     so the boolean result is identical. The surrounding `[POISON-DMA]` log
     (region check, `_n < 12` cap, exact format/text) is unchanged; only
     comment wording and the helper boundary changed. On the GET path
     `spu_ls_watch_list` is now only called when `g_spu_ls_watch_n != 0`
     (the variable is `-1` until the first call, so the first GET still
     initialises it from `SPU_LS_WATCH`; afterwards the common zero case
     skips the call; armed watches log exactly as before).
  3. **Part C — `PS3_GPROF_TOP` (`hostprof.c/.h`, `boot_main.cpp`).**
     `HOSTPROF_TOP_MAX` is raised from 8 to 64 (`picked[HOSTPROF_TOP_MAX]`
     in `hostprof_hist_top`), and `hostprof_gprof_top()` parses
     `PS3_GPROF_TOP` once and caches it: default/unset/empty = 8, positive
     integer clamped to `1..HOSTPROF_TOP_MAX`, garbage/<=0/trailing junk
     warns once on stderr (`[GPROF2] PS3_GPROF_TOP='...' is not a positive
     integer; using 8`) and falls back to 8. The 1 Hz reporter
     (`guest_prof_thread` in `boot_main.cpp`) passes
     `(unsigned)hostprof_gprof_top()` as `max` to `hostprof_hist_top` instead
     of the fixed `HOSTPROF_TOP_MAX`, so `PS3_GPROF_TOP=64` names the
     scattered SPU lifted PCs the default top-8 hides. The default (8) is
     unchanged; diagnostics only (requires `PS3_HOSTPROF=1`).
- **Performance (source proposal `.tmp/n4/mixer/report.md`, Linux clang 22
  microbench, taskset -c 2, min of 3):** part A: `MFC_EAL` wrch 9.2 -> 3.8 ns,
  DMA GET 64 B 112 -> 86 ns, PUT 64 B 113 -> 87 ns (2 KB PUT 396 -> 209 ns
  combined with B); part B: PUT 16 KB 2380 -> 1120 ns (-53%), PUT 2 KB
  396 -> 209 ns (-47%), PUT 512 B 184 -> 117 ns; combined estimate in-game
  ~0.13 ms/block DMA + ~0.03-0.05 ms/block listed mix loops (honest: the
  plugin interpreter remains the dominant term; see the report). Part C is a
  diagnostic knob (no hot-path effect beyond one cached int call per [GPROF2]
  row per second).
- **Tests / evidence (this MR; 2026-12-18; worktree `agent/spuchan-1`):**
  - `tools/test_spuchan.py` (new, run by `make ci-tests`): **PASS** —
    seq: 200,000-op deterministic channel/DMA sequence state hash
    `E909A174650C5CEC` and exact stderr sha256 (20 lines incl. 12
    `[POISON-DMA]` hits) identical with and without the patch and with
    `PS3_HOSTPROF=1 PS3_PMWAIT_PROF=1 PS3_PMWAIT_SITES=1` (same hash + stderr);
    poison: 143,904 `spu_dma_has_poison` cases vs scalar reference 0
    mismatches; wrch: 13 targeted checks (six register stores, TagID mask,
    GET + tag completion, WrTagUpdate mask/event, outbox/SRR0); watch: unarmed
    zero-skip + `SPU_LS_WATCH=0x1000` armed log; gprof_top: 10
    parse/clamp/warn cases + 20-bucket histogram with max 64.
  - `tools/test_spufast.py` (existing fixture, updated for the part-A
    parameter-register semantics): **PASS**; `runtime/spu/tests/test_mfc_resume_elements.c`
    now also compiles/links at `-O0` with the `g_spu_ls_watch_n` stub
    (verified: `clang -O0 ... test_mfc_resume_elements.c` links).
  - `make patch-check` (`LBP_PS3RECOMP_SRC`/`LBP_LBR_SRC` set): **PASS**
    (46 patches: 40 ps3recomp + 6 LittleBigRecomp in order, reverse-check +
    sentinels + docs complete).
  - `nice -n 19 make ci-tests`: **82 pass, 0 fail, 4 skip (86 total)**
    (new `test_spuchan.py`; includes `test_hostprof.py`, `test_spufast.py`,
    `test_spu_fmod_lift.py`, `test_spu_ls_writers.py`, etc.).
  - `make fmod-gate-test`: **PASS** (8 passes, 220 checks, 0 fail).
  - `nice -n 19 make linux-vk-patched` (`MODE=full`): **PASS**, patched tree
    built, ctest **11/11** passed (re-verified after merging main 919d094, patch
    40 spufp2; order `... -> 36 -> 40 -> 34 -> 38 -> 41 -> 42`).
  - `bash -n` on all `docker/scripts/**/*.sh`: OK; `python3 -m py_compile`
    on `tools/test_spuchan.py`: OK.
  - `clang --target=x86_64-pc-windows-msvc -fsyntax-only` against
    `~/.local/share/xwin` headers: `spu_channels.c` (which includes
    `spu_dma.h`, `-msse4.1`), `hostprof.c`, `test_spu_spuchan.c` and
    `boot_main.cpp` (with the scaffold `ppu_recomp.h` stub) rc=0, no
    diagnostics.
  - NOT run: `make pkg`, `make wine-test`, real game/RTX/audio run (runtime-only
    fast paths; measured numbers are host microbench, not an in-game run).
- **How to disable / roll back:** no run-time kill switch is needed for A/B
  (bit-exact refactors; part C defaults to the old top-8 when `PS3_GPROF_TOP`
  is unset). To drop one part: remove its hunks from
  `docker/patches/ps3recomp-lbp-spuchan.patch`, its sentinel patterns (and test
  file entries if dropping tests) from `docker/scripts/patchstack-lib.sh`, and
  its docs lines. To remove patch 42 entirely: delete
  `docker/patches/ps3recomp-lbp-spuchan.patch`, its preflight entry and
  `apply_patch` line in `docker/scripts/container/dist-win.sh`, the
  `spu_wrch_mfc_op` / `Fast path for the MFC parameter registers`,
  `spu_dma_has_poison` / `g_spu_ls_watch_n != 0`, `PS3_GPROF_TOP` /
  `hostprof_gprof_top` sentinels and the `test_spuchan` file sentinels in
  `docker/scripts/patchstack-lib.sh`, this row/section + lift-hash note, and
  the patch's test files (they are inside the patch snapshot, not the
  superproject) plus the part-A expectation update in `test_spufast.c`, or
  `git revert -m 1 <merge>`; nothing else in the stack depends on it.
- **Review state:** unreviewed; shared-runtime patch (SPU channel/DMA hot
  path), independent NSSub+ review required before merge.

## ps3recomp-lbp-fmodreplay (patch 39; FMOD self-check GET/time-input replay; APPLIED AFTER 42 spuchan)

- **Files:** `docker/patches/ps3recomp-lbp-fmodreplay.patch` (applied after
  patch 42 `spuchan`; both backends; order `36 spufp -> 40 spufp2 ->
  34 fmodlift2 -> 38 negrejoin -> 41 spursarg9 -> 42 spuchan -> 39 fmodreplay`) updates `runtime/spu/spu_fmod_lift.c` (GET
  replay + post-execution capture hooks, `spu_rdch` channel log/replay,
  PRE-read + post EventStat state guard, `SPU_WrEventAck`/`SPU_WrEventMask`
  wrch log compare, `PS3_FMOD_LIFT_DUMP` mismatch dump, `bad_reg < 0`
  log-compare fix), `runtime/spu/spu_fmod_lift.h` (capture hook declarations),
  `runtime/spu/spu_dma.h` (POST-GET capture call in `mfc_do_transfer`, incl.
  the skip-null zeroing branch), `runtime/spu/spu_channels.c` (POST-atomic
  capture call in `spu_wrch`; `spu_fmod_verify_note_event_wrch` on
  `SPU_WrEventAck`/`SPU_WrEventMask`; `spu_fmod_verify_note_rdch` calls plus
  pre-read event/reservation snapshot in `spu_rdch`),
  `runtime/spu/tests/test_mfc_resume_elements.c` (inert `g_spu_fmod_verify_active`
  + hook stubs for the fixture that includes `spu_dma.h` with a hand-written
  stub list) and `tools/test_spu_ls_writers.py` (two allowlist entries for the
  shadow-only replay `memcpy`s).
- **Order / wiring:** base preflight `for _p` list and `apply_patch "$PS3"`
  list after patch 42 (`ps3recomp-lbp-spuchan.patch`); sentinels in
  `docker/scripts/patchstack-lib.sh` cover replay cap, GET/atomic/RdDec hooks,
  event-wrch hooks / `pre_event_status`, `FMOD_CH_LOG_MAX`, `rdch_count`,
  `rdch_state`, `evw_count`, `bad_reg < 0` and `PS3_FMOD_LIFT_DUMP`.
  Runtime/tooling only, **not in `PATCH_HASH` or `VK_PATCH_HASH`**: no lifter
  or lifted-output change, no relift; `PS3_FMOD_LIFT` stays default OFF and
  the Windows launcher still ships it OFF.
- **Root-cause status (corrected after the CONDITIONAL review, 2026-12-18):**
  The earlier MR claimed all three v17 Wine-run mismatches
  (`PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_VERIFY=64`, `.tmp/v17-on.log` lines
  953/1009/1265) were the same GET bounce-buffer race. **Only image 65 is.**
  1. **image 65 (spu_0001) `ls@0x258FD` — confirmed GET race, FIXED:** base
     `0x252E0`, offset `0x61D` = byte 29 of the 32-byte GET destination
     `base+0x600=0x258E0` (`LSA=base+0x600, Size=32, Cmd=0x40` at `0x25424`,
     read back by `lqr 0x258E0`). The reference pass's own PUT/another host
     thread changed the live GET source before the shadow GET. GET replay
     fixes it.
  2. **image 70 (spu_0006) `ls@0x2D101` — NOT a GET race; was an RdDec
     (time-input) divergence, addressed by channel replay (expected fixed;
     not yet re-run in-game):** base `0x2A500`,
     offset `0x2C01` = byte 1 of the 16-byte float slot `base+0x2C00`, the
     persistent time accumulator updated in func `0x17C8` (reachable via
     `0x468 -> ... -> 0x960 -> 0x1998 -> 0x17C8`): it reads `SPU_RdDec`
     (host clock) and adds a delta to `LS[0x2C00]`. The function's GET copies
     into the caller-supplied buffer (`LSA = gpr[12]`), **not** `base+0x2C00`;
     the shadow read RdDec at T1>T0 and computed a different float. The old
     claim that GET replay fixed image 70 was false; the new replay captures
     every reference `spu_rdch`, compares the channel sequence/values and
     replays `SPU_RdDec` and `SPU_RdEventStat` (including EventStat's
     post-poll `event_status`/`resv_valid` snapshot so the shadow does not
     poll live guest memory) into the shadow.
  3. **image 86 (spu_0022) `ls@0x27035` — cause UNKNOWN, NOT fixed:** base
     `0x25180`, offset `0x1EB5` = byte 5 of the deterministic PIC table at
     `base+0x1EB0` written by func `0x180` (entry natural `0x178` =
     `0x252F8`). spu_0022 has **no MFC/DMA commands at all** (no GET to
     replay), and the lifted function is deterministic in base + initial LS +
     `gpr1`. The reviewer's 2,000 random-state differential plus our further
     **1.4M random states** (7 seeds x 200k) across all four SIMD/scalar
     `-msse4.1` lifted vs interpreter combinations gave **0 LS/GPR/pc
     differences**, and the shadow setup copies the full `spu_context` + 256
     KB LS and sets `ls_base`. We could not reproduce or identify why the v17
     real-game run differed (host-compiler/build-state/caller-state hypotheses
     remain unproven). To diagnose the next real run,
     **`PS3_FMOD_LIFT_DUMP=<N>`** (default off; `1` = 16, `N` up to 256) prints
     on MISMATCH: entry/image/base/pre_ls_base/pre_pc/stop/host_depth,
     pre-entry `gpr[0..11]` args, and the first N differing LS offsets with
     `interp=` vs `lifted=` bytes plus the total differing-byte count.
- **Replay soundness / pairing guards:**
  - Reference GET capture occurs **after** the transfer (`mfc_do_transfer`:
    bytes just landed in LS, incl. skip-null zeros and env substitution;
    atomic GETLLAR: 128-B line from LS + `atomic_stat`/`resv_valid`, after
    `spu_mfc_atomic_hp`); shadow MFC ops pair by ordinal only when
    `cmd/lsa/ea/size/tag` all match; replay chunks must match transfer size;
    leftover/overrun is `replay` MISMATCH; 128 KiB cap overflow and list-GET
    calls are inconclusive (never mismatch, refund slot, never verified);
    GETLLAR/PUTLLC/PUTLLUC mirror reference atomic state and never re-read
    live RAM or repeat guest writes.
  - Every reference `spu_rdch` is logged via `spu_fmod_verify_note_rdch`
    (with the PRE-read event_status/resv_valid captured before the read's
    `spu_resv_lost_poll`); every shadow read is logged by
    `spu_fmod_shadow_rdch`; shadow read at index i pairs with reference read i
    only if channel matches. Sequence or value divergence is reported as
    `rdch_count` / `rdch@i` MISMATCH. `SPU_RdDec` and `SPU_RdEventStat` are
    replayed. For EventStat the shadow first requires its pre-read
    `event_status`/`resv_valid` to equal the reference's pre-read state
    (`rdch_state` MISMATCH otherwise) and only then applies the post-poll
    snapshot — this closes the round-2 hole where a wrong `SPU_WrEventAck`
    followed by an EventStat read had its wrong state overwritten and verified
    OK. In addition `SPU_WrEventAck`/`SPU_WrEventMask` wrch writes are logged
    and compared in sequence on both passes (`evw_count`/`evw@i` MISMATCH);
    log overflow (256 rdch / 64 event-wrch) is inconclusive (refund, never
    mismatch). Other channels (MFC status, mailbox/sig reads etc.) are
    computed/compared but not replayed (host-fed mailbox/timing changes
    between passes remain a documented residual).
  - **Additional bug found and fixed (blocker 2):** `verify_entry` guarded the
    MFC/rdch log compare with `!bad_reg`, which is false when `bad_reg == -1`
    (no GPR diff), so MFC/rdch log differences were skipped whenever GPRs
    matched. Now `bad_reg < 0`; the new no-mutation extra/missing GET and
    extra/reordered RdDec tests exercise it.
- **Knobs:** existing `PS3_FMOD_LIFT` (default OFF) and
  `PS3_FMOD_LIFT_VERIFY=N` (default 0); new diagnostic
  `PS3_FMOD_LIFT_DUMP=<N>` (default off, `1`=16, up to 256). Launcher defaults
  unchanged.
- **Tests / evidence (round-4 advisory fix; includes merge of main a268564
  with patches 40/41/42, order 36 -> 40 -> 34 -> 38 -> 41 -> 42 -> 39):**
  `make patch-check` PASS (all patches incl. 39 after 42, sentinels/docs);
  `make fmod-gate-test`
  PASS 8 passes, verify pass 72 checks / 0 fail (total 246 checks / 0 fail),
  incl. GET/GETLLAR/PUTLLC replay, extra/missing/reordered/mis-sized GET and
  wrong EA/LSA/tag pairing negatives with unchanged guest RAM, RdDec/EventStat
  replay positive (legitimate WrEventAck) and extra/reordered/wrong-ack
  negatives (wrong `SPU_WrEventAck(1)` then EventStat), and the harness now
  links `runtime/platform/win32_compat.c -lpthread -lm` so live-fallback
  VirtualQuery works; isolated guard negatives pass and mutation-verified
  (disabling `rdch_state_bad` fails the direct-flip negative; disabling the
  evw compare fails the extra non-pending ack negative), plus >64-ack overflow
  inconclusive + verify-slot-refund checks; `make ci-tests` PASS 82 pass /
  0 fail / 4 skip (86 total);
  `make linux-vk-patched` PASS MODE=full, ctest 11/11; `bash -n` clean;
  Windows `clang --target=x86_64-pc-windows-msvc -fsyntax-only` rc 0 for
  `spu_fmod_lift.c`, `spu_channels.c`, `test_mfc_resume_elements.c`;
  `docker/dist-win/LittleBigRecomp.bat` launcher CRLF-only (524 CRLF / 0 bare
  LF, unchanged).
  NOT run: `make pkg`, `make wine-test`, Windows/RTX game run; image 70's
  RdDec replay and image 65's GET replay are expected to verify in-game but
  have not been re-run there; image 86 remains unresolved pending the dump.
- **How to disable / roll back:** runtime leave `PS3_FMOD_LIFT` unset/0 or
  `PS3_FMOD_LIFT_VERIFY=0`; no behavior change when off. Remove the patch's
  `apply_patch` + preflight entry, its sentinels, this row/section, and the
  gate/README/script wording; patch 38/34 remain valid. No relift required.
- **Review state:** independent NSSub+ round-3 verdict **PASS**
  (`.tmp/n4/review-fmodreplay/VERDICT.md`, 0 blockers); advisory 1 (isolated
  gate negatives for each guard + overflow-inconclusive) now addressed and
  mutation-verified. Merge-ready after NSBuild checks. Risk: low-to-medium
  (opt-in self-check only; defaults OFF; new dump diagnostics off by default).

## ps3recomp-lbp-metrics (patch 43; frame-time percentiles + GPU time + per-draw phases; APPLIED AFTER 45 usleepprecise)

- **Files:** `docker/patches/ps3recomp-lbp-metrics.patch` (applied last on
  main, after patch 45 `usleepprecise`: order `... 39 fmodreplay -> 45
  usleepprecise -> 43 metrics`; 44 `vkbatchfast` will follow; runtime diagnostics, all backends; the Vulkan parts
  live in `libs/video/rsx_vulkan_backend.c`) adds `runtime/diag/frametime.h`
  and `runtime/diag/frametime.c` (new) and `tools/test_frametime.py` (new),
  and updates `runtime/ppu/tests/boot_main.cpp`, `libs/video/cellGcmSys.c`,
  `libs/video/rsx_vulkan_backend.c`, `runtime/host/host_posix.c`,
  `CMakeLists.txt` (registers the `vk_host_metrics` ctest) and
  `tools/test_gcm_map_flags.py`.
- **Order / wiring:** base preflight `for _p` list and `apply_patch "$PS3"`
  list after patch 45 (`ps3recomp-lbp-usleepprecise.patch`), which follows
  patch 39 (`ps3recomp-lbp-fmodreplay.patch`): final order `39 -> 45 -> 43`
  (43 applies after 45 since 45 merged first; 44 `vkbatchfast` will follow).
  Source files are disjoint from 45 (`sys_timer.c` + its tests), so patch 43
  applies unchanged. Sentinels in
  `docker/scripts/patchstack-lib.sh` cover the new `frametime` file entries
  and the `PS3_FRAMETIME` / `[FRAMETIME]` / `frametime_print_total` /
  `ft_hist_stats` / `frametime_frame_tick_ns` / `frametime_init` /
  `frametime_game_tick_ns` / `PS3_VK_GPU_TIME` / `vk_gpu_ts_begin` /
  `vk_gpu_resolve_after_wait` / `frametime_gpu_sample_ms` /
  `PS3_VK_DRAW_PHASES` / `[RSX vulkan][DRAW]` / `vd_res_ms` / `vk_hist_pct` /
  `vk_draw_phase_print_total` / `vd_dchit` / `gpu_ts_bits` / `ft_ts_delta_ms` /
  `ft_ts_delta` / `ft_ts_mask` / `--metrics-hold` / `frametime_print_window` /
  `vk_host_metrics` / `frametime.c` patterns.
- **Knobs (all runtime default OFF):**
  - `PS3_FRAMETIME=1`: enable the frame-time percentile lines. The Windows
    launcher sets it (`if not defined PS3_FRAMETIME set "PS3_FRAMETIME=1"`)
    and adds `[FRAMETIME]` to its quiet-mode stats-only findstr list.
  - `PS3_VK_GPU_TIME=1`: GPU frame ms via Vulkan timestamp queries; requires
    `PS3_FRAMETIME=1` (otherwise logged once and ignored). Launcher ships it
    commented.
  - `PS3_VK_DRAW_PHASES=1`: per-draw phase sub-timers in vkstats; requires
    `PS3RECOMP_VK_STATS=1`. Launcher ships it commented.
- **What `[FRAMETIME]` reports (1 Hz, existing `guest_prof_thread`, no new
  thread):**
  - `fr`: frame (present/flip) interval = wall time between consecutive
    presented guest frames (`present_guest_frame`, boot_main.cpp).
  - `game`: game-frame time = wall time between consecutive guest flip
    requests (`gcm_flip_request` / `cellGcmSetPrepareFlip`, cellGcmSys.c),
    i.e. the guest's own frame-to-frame cadence; it diverges from `fr` when
    presentation is delayed, coalesced or made outside a guest flip.
  - `gpu`: GPU frame time (ms) = sum of resolved Vulkan submission timestamp
    deltas since the previous present, sampled at present; field omitted when
    `PS3_VK_GPU_TIME` is off/unsupported.
  - Each line is `[FRAMETIME] t=<s> fr(n=<n> p50=.. p95=.. p99=.. max=..)
    game(...) [gpu(...)]`; percentiles are exact over a sliding window of the
    last `FT_WIN_RING` = 512 samples per stream (nearest-rank index
    round(p*(n-1)), same rule as the STATS v2 fp percentiles).
  - At exit (`atexit`, armed in `frametime_init` from `main()`) one
    `[FRAMETIME][TOTAL] t=<s> fr(...) game(...) [gpu(...)]` line reports the
    whole run from a fixed 0.25 ms histogram covering [0, 1024 ms) + overflow
    (bucket centre, clamped to the exact max; overflow -> exact max) with the
    exact max.
- **What `[RSX vulkan][DRAW]` reports (`PS3_VK_DRAW_PHASES=1`):** one line
  per STATS window (same 1 Hz cadence as `[RSX vulkan][STATS]`, printed just
  before its reset) with the phases named in `.tmp/n5/rsx/report.md`:
  `n` = `vk_eng_draw*` calls, `vrec` = backend draw-entry wall ms/s, `res` =
  reserve + batch begin, `alloc` = descriptor-set allocation, `prep` =
  descriptor array build EXCLUDING the update, `upd` = the
  `vkUpdateDescriptorSets` call alone, `mem` = ring take + vertex/index/UBO
  copies, `bar` = per-draw memory/image barriers, `rp` = `vkCmdBeginRenderPass`,
  `bind` = pipeline + viewport/scissor/stencil ref/depth bounds, `draw` =
  descriptor/vertex/index binds + draw + `vkCmdEndRenderPass` (all ms/s, wall
  clock on the ticker thread). `prep` and `upd` are disjoint, so
  `res+alloc+prep+upd+mem+bar+rp+bind+draw` partitions `vrec`; `other =
  max(0, vrec - sum)` is un-instrumented draw-entry work (fallback path,
  target/pipeline lookups) plus the timer's own `vk_now_ms()` calls; `clamp`
  is `|vrec - sum|` when timer overhead/rounding makes the sum exceed `vrec`
  (`other` is never negative). `sets`, `upds`, `rpbeg`, `bars` call counters;
  `p50`/`p90`/`p99`/`max` of the per-draw `vrec` wall time from a 16-bucket
  log2-us histogram (bucket upper edges); `b_other` = `bind_tex_ms -
  tex_hash_ms - zdepth_to_guest_ms`; `tslot_calls`/`tslot_iters` = engine
  texture-slot scan counters; `dchit`/`dcmiss` are zero-valued placeholders
  for a future descriptor cache. At shutdown (`vk_bat_shutdown`, after the
  final flush) one `[RSX vulkan][DRAW] total n=... sets=... upds=... rpbeg=...
  bars=... dchit=... dcmiss=... vrec_ms=...` line reports the whole-run
  counters. Requesting `PS3_VK_DRAW_PHASES=1` without `PS3RECOMP_VK_STATS=1`
  logs once and stays off (it does not turn stats on). Diagnostic only: adds
  `vk_now_ms()` clock reads per batched draw.
- **GPU timestamps (Vulkan only, `PS3_VK_GPU_TIME=1`):** `VK_QUERY_TYPE_TIMESTAMP`
  pairs (4 pairs) stamped `TOP_OF_PIPE` at `vk_begin` (after
  `vkBeginCommandBuffer`) and `BOTTOM_OF_PIPE` just before
  `vkEndCommandBuffer` in `vk_submit_and_wait` and `vk_present_window`;
  `vkGetQueryPoolResults` (64-bit, no WAIT bit) is called only for the
  previously submitted CB after its successful fence wait (already complete,
  no stall; the current CB resolves on the next submit) and accumulated into
  `gpu_acc_ms`, sampled into `frametime_gpu_sample_ms` at the end of
  `vk_cb_present`. The pool is created only when the device reports
  `timestampComputeAndGraphics`, `timestampPeriod > 0` and a non-zero
  `timestampValidBits` (bits) for the graphics queue family; otherwise the
  knob logs one line and is ignored. `bits < 64` wraps at 2^bits with
  undefined high bits, so the delta is computed as `((t1 & mask) - (t0 &
  mask)) & mask` (`mask = (1<<bits)-1`, 64 = no mask) via the pure
  `ft_ts_mask`/`ft_ts_delta`/`ft_ts_delta_ms` helpers (host-tested for bits
  0/1/24/32/36/48/64 incl. wrap and garbage high bits). lavapipe supports
  timestamps (executed by ctest `vk_host_metrics`). Overhead when off:
  one cached int check at `vk_begin` / the two submit sites; no Vulkan calls,
  no query pool.
- **Overhead / threading:** all three knobs default OFF: `frametime_enabled()`
  is a cached int; the frame/game hooks check it before reading any clock;
  `vk_gpu_ts_*`/`vk_gpu_resolve_after_wait` return on one int check;
  `vk_draw_phases_on()` is one cached int per draw. When on: relaxed atomics
  only (no lock, no allocation, no spin), the 1 Hz line rides the existing
  `guest_prof_thread` (thread creation condition now also includes
  `frametime_enabled()`), GPU resolution is post-fence (no `VK_QUERY_RESULT_WAIT_BIT`).
- **Tests:** `tools/test_frametime.py` (host cc, compiled with
  `-Wall -Wextra -Werror`): pure percentile/sort/max on known inputs, the
  `vk_pct` rounding rule for n=512, histogram bucket/overflow/clamp,
  `ft_ts_mask`/`ft_ts_delta`/`ft_ts_delta_ms` wrap handling for
  timestampValidBits 0/1/24/32/36/48/64 (wrap boundary, garbage high bits,
  ms conversion), knob OFF no-op/no output, knob ON sliding-window ring wrap
  (last 512 of 600 samples) vs whole-run totals/exit max, GPU sample stream,
  and the `[FRAMETIME]` / `[FRAMETIME][TOTAL]` line shapes. Discovered
  automatically by `make ci-tests` (`tools/test_*.py`).
  `tools/test_gcm_map_flags.py` links `runtime/diag/frametime.c` alongside
  `pace_stats.c`. CTest `vk_host_metrics` (patched `CMakeLists.txt`, only
  when the Vulkan backend is enabled and tests are on) runs
  `ps3recomp_host --shader --frames=2 --metrics-hold` with
  `PS3_FRAMETIME=1 PS3_VK_GPU_TIME=1 PS3RECOMP_VK_STATS=1
  PS3_VK_DRAW_PHASES=1 PS3RECOMP_VK_GUEST_PROGRAMS=1`: the host harness
  presents a frame driven by the FIFO on headless lavapipe, `--metrics-hold`
  waits ~1.15 s and presents once more so the 1 Hz `[STATS]`/`[DRAW]` window
  emits, then prints a `[FRAMETIME]` window line (the harness has no 1 Hz
  reporter thread; `[FRAMETIME][TOTAL]` follows from atexit). The harness
  captures `host_backend_center()` and `host_backend_guest_draws()` BEFORE the
  hold present: a present with no new draw resets the engine's
  `last_guest_draws` to 0 (`eng_present`), which would false-fail the
  `--shader` verdict; the captured values feed the normal pixel/guest-draw
  verdict (`... 1 OK`, exit 0 on success). Its `PASS_REGULAR_EXPRESSION`
  requires the `[RSX vulkan][DRAW] t=`, `[FRAMETIME] t=1s ... gpu(n=[1-9]`,
  `[RSX vulkan][DRAW] total n=[1-9]`, `[FRAMETIME][TOTAL]` and
  `draws through guest programs: [1-9]... OK` lines; `FAIL_REGULAR_EXPRESSION
  "NONE|MISMATCH|FAILED|backend init failed|guest VM alloc failed|VkResult"`
  makes CTest fail on any harness `NONE`/`MISMATCH`/`FAILED` verdict or
  backend error even though PASS_REGULAR_EXPRESSION overrides the process
  exit code (mutation-checked: changing the expected `--shader` colour makes
  the harness print `MISMATCH` and CTest fail `vk_host_metrics`, 11/12). The
  ctest does NOT run Vulkan validation layers (not installed in
  `lbp1:linux-vk`) and is lavapipe/llvmpipe-only; it verifies the metrics
  lines execute, the GPU timestamp resolve produces samples and the harness
  verdict is OK. So the GPU timestamp and draw-phase runtime paths execute on
  every `make linux-vk-patched` gate (not compile-only).
- **How to disable / roll back:** runtime leave `PS3_FRAMETIME`,
  `PS3_VK_GPU_TIME`, `PS3_VK_DRAW_PHASES` unset/0; in the Windows launcher
  change `set "PS3_FRAMETIME=1"` to 0. Remove the `apply_patch "$PS3"
  "$PATCHES/ps3recomp-lbp-metrics.patch"` line and its preflight entry in
  `docker/scripts/container/dist-win.sh`, the `frametime` file/sentinel
  entries in `docker/scripts/patchstack-lib.sh`, this row/section and the
  launcher lines, or delete `docker/patches/ps3recomp-lbp-metrics.patch`; no
  other patch depends on it (it is applied last). No relift required.
- **Review state:** round-1 review verdict CONDITIONAL
  (`.tmp/n5/review-metrics/VERDICT.md`). Round-2 fixes on the branch: B1 —
  patch 43 owns `PS3_VK_DRAW_PHASES` / the `[RSX vulkan][DRAW]` line (vkbatch
  opt0 dropped; extras `dchit`/`dcmiss` zero placeholders + shutdown
  `[DRAW] total` line taken from opt0, `PS3_VK_DRAW_PHASES=1` alone logs once
  and stays off, it does not imply stats); B2 — `prep`/`upd` made disjoint so
  the phases partition `vrec`, `other` clamped at 0 with `clamp=` reported
  separately, timer overhead documented; B3 — timestamp deltas masked and
  reduced mod 2^`timestampValidBits` via tested pure helpers; B4 — ctest
  `vk_host_metrics` executes the `PS3_VK_GPU_TIME`, `PS3_VK_DRAW_PHASES` and
  `PS3_FRAMETIME` paths on headless lavapipe in `make linux-vk-patched`
  (PASS_REGULAR_EXPRESSION checks the `[FRAMETIME]`, `gpu(...)`, `[DRAW]`,
  `[DRAW] total` and `[FRAMETIME][TOTAL]` lines). Round-3 fix (round-2 verdict
  blocker 1): `--metrics-hold` now preserves the pre-hold pixel/guest-draw
  verdict inputs (exit 0, `draws through guest programs: 1 OK` on success
  instead of the hold present clearing `last_guest_draws` -> `0 NONE` rc=4),
  the PASS regex also requires the `1 OK` verdict line, and
  `FAIL_REGULAR_EXPRESSION "NONE|MISMATCH|FAILED|backend init failed|guest VM
  alloc failed|VkResult"` prevents CTest from marking a harness failure as
  Passed (verified by mutation: wrong `--shader` expected colour -> `MISMATCH`
  -> ctest 11/12, FAIL). Awaiting re-review; Vulkan submit-path change still
  requires the independent NSSub+ verdict.

## ps3recomp-lbp-usleepprecise (patch 45; precise timed usleep behind `PS3_USLEEP_PRECISE=1` + `o1000*` overshoot monitoring; APPLIED AFTER 39 fmodreplay, BEFORE 43 metrics)

- **Files:** `docker/patches/ps3recomp-lbp-usleepprecise.patch` modifies
  `runtime/syscalls/sys_timer.c` and adds `tests/test_usleep_precise.c` +
  `tools/test_usleep_precise.py`; applied in the ps3recomp list after slot 39
  `fmodreplay` and before slot 43 `metrics` (`39 -> 45 -> 43`; 44
  `vkbatchfast` will follow), both backends.
- **Problem (measured in the owner logs):** the FMOD mixer thread (tid 19,
  `func_0047FA5C` -> LV2 syscall 141) sleeps `ms * 1000` us; `[THREADS]`
  `blocked=Nms/s poll=M/s` gives **1.20-1.28 ms actual per 1000 us request**
  (`logs/errors-20402353-22733.log`: 104 rows, median 1.266 / mean 1.281 ms;
  `errors-23161382-3685.log`: mean 1.204 ms; `errors-23095511-26039.log`:
  mean 1.217 ms) = **~0.20-0.28 ms overshoot** per request. `[USLEEP] b1000p`
  (all requests >= 1000 us) stats: v18 log n=108, avg 375.7/s, p90 724,
  p99 1077, **max 1153/s**; newer logs avg 222-244/s, max 448-541/s. Callers
  beyond the FMOD mixer (~50-61/s heavy, 462-512/s movie): FMOD stream ~90/s
  and scertVoice ~97/s at ~10.3 ms each, main thread mixed usleep(0)/1 ms.
  In heavy play the SPU task parks in the SPURS WAIT_SIGNAL stub 0xA70
  0.68-0.71 ms/block (see `.tmp/n5/audio/report.md`). Cause: the Windows path
  used the reusable `CREATE_WAITABLE_TIMER_HIGH_RESOLUTION` waitable timer
  with a relative due of exactly 1 ms, i.e. at/above the 1 ms system timer
  period raised by `timeBeginPeriod(1)` (`boot_main.cpp`), where
  high-resolution waitable timers round up to the next tick and add scheduler
  wake latency; the POSIX path used relative `nanosleep()`.
- **Knob / behaviour:** `PS3_USLEEP_PRECISE=1` (runtime default OFF;
  `ps3_env_flag_on` semantics: unset/empty/`0...` = off). **Off: the old sleep
  path behaviour is unchanged** (one cached flag test per `usec > 0` call;
  sub-ms QPC spin/yield, waitable-timer / `nanosleep` for >= 1 ms and
  backoff/`u0` logic untouched). On: requests whose real sleep is >= 1000 us
  take the precise path; sub-ms polls and backoff-escalated short sleeps are
  untouched.
  - **Windows:** `sleep_precise_timer()` arms the same per-thread
    high-resolution waitable timer from an absolute QPC deadline for
    `remaining - allowance`, where `allowance` is the adaptive spin budget
    below (<= 100 us). Only short/medium sleeps (<= 2000 us) that have an
    allowance are clamped to `< 900 us` arms (below the 1 ms timer period);
    **long sleeps (e.g. the ~10 ms stream/voice callers) arm the timer ONCE
    for the whole remaining time** (no thousands of extra 900 us wakeups/s).
    When `remaining <= allowance` the last <= `SLEEP_PRECISE_TAIL_US` (100 us
    hard cap) is spun on QPC (`YieldProcessor`, no `SwitchToThread`, never
    unbounded); the loop re-reads QPC and never returns before the deadline.
    Missing timer handle falls back to the existing `Sleep()` loop. Uses only
    the existing `#ifdef _WIN32` platform seam.
  - **Adaptive spin budget (4-core rule, per host thread):** TLS token bucket
    `{last_tick, tokens}` in QPC ticks. Elapsed wall time refills 1/50 of
    itself (2%), capped at 4 x tail (400 us); a cold start gets one tail
    (100 us), not a burst; only the ticks actually spun are charged. A
    low-rate caller (FMOD mixer ~60/s) gets the full 100 us tail every call
    (~0.6% of a core); a 1153/s caller refills ~20 us per 1 ms sleep and spins
    at most that, so a fixed 200 us tail's **23.1% peak / 7.5% avg worst case
    becomes <= ~2% of wall time per thread on average** (token cap 4 x tail).
  - **POSIX:** `sleep_precise_posix()` waits on an absolute `CLOCK_MONOTONIC`
    deadline and calls relative `nanosleep()` on the recomputed remainder
    (EINTR/early wake re-arms from the same absolute deadline). **No
    `clock_nanosleep`** (absent in devkitPro/newlib/Switch; libnx adds none),
    so the shared runtime compiles on every POSIX/newlib target with the knob
    off or on. No spin on POSIX (kernel hrtimer is already precise).
- **Monitoring (`PS3_USLEEP_HIST=1` only):** the `[USLEEP]` line is extended
  with `o1000n=<n> o1000p50=<us> o1000p99=<us>`: count and nearest-rank
  p50/p99 of the overshoot (`actual wall time - 1000 us`, microseconds) of
  exact 1000 us requests in the window (0/0/0 when none). Fixed 4096-sample
  table (16 KiB) with relaxed atomics on the index, every slot store and the
  printer's atomic exchange (no mixed atomic/non-atomic access); copy/sort
  once per printed second under the existing `uh_lock`. Off = no clock read,
  no counters, old line unchanged; lets the owner A/B `PS3_USLEEP_PRECISE=0`
  vs `=1` with the same log knob.
- **Tests / evidence (this MR; 2026-12-18; worktree `agent/usleep1ms-1`):**
  - `tools/test_usleep_precise.py` + `tests/test_usleep_precise.c` (new, run
    by `make ci-tests`): **PASS** -- knob default OFF and flag parsing;
    adaptive token bucket (cold tail, 1 ms cadence refill 20 us, 1000 x 1 ms
    allowance <= 2% of wall, 60/s full tail, 4x cap, tail <= 100 us); o1000
    sample table/p50/p99 nearest-rank/reset/overflow; 50 x 1000 us sleeps off
    vs on never return early (assert `dt + 1 us >= 1000 us`, generous 200 ms
    ceiling; on Linux measured p50/p99 ~55/56 us on vs ~55/57 us off -- no
    exact timing assert); direct `sleep_precise_posix(1000)` never early;
    other lengths 100/999/1000/1500/2000/5000 us; `PS3_USLEEP_HIST=1` line
    carries `o1000n=20 o1000p50=.. o1000p99=..`; source guards: no
    `clock_nanosleep(`, POSIX precise branch wired, atomic `uh_o1ms` store +
    exchange.
  - `make patch-check` (fresh origin/lbp snapshot): **PASS** (patch applied
    last; reverse-check, targets, sentinels, docs OK).
  - `nice -n 19 make ci-tests`: **PASS 83 pass / 0 fail / 4 skip (87 total)**.
  - `make fmod-gate-test`: **PASS** (72 checks, 0 fail).
  - `nice -n 19 make linux-vk-patched`: **PASS** (MODE=full, ctest 11/11;
    MODE=compile PASS).
  - Host test **20x under load** (nice -n 19 + CPU hogs): 20/20 PASS.
  - `bash -n` clean on `docker/scripts/container/dist-win.sh` and
    `docker/scripts/patchstack-lib.sh`; `clang --target=x86_64-pc-windows-msvc
    -fsyntax-only -Wall -Wextra` (xwin headers) rc=0 with no warnings in
    `sys_timer.c`; `clang -fsyntax-only -std=gnu17 -Wall -Wextra` rc=0 on
    Linux (no unused warnings); `python3 -m py_compile` OK.
  - NOT run: `make pkg`, `make wine-test`, no Windows/RTX game run (the
    Windows adaptive tail-spin benefit and real o1000p50/p99 numbers are to
    be measured by the owner's A/B run; the Linux host test cannot measure
    the Windows timer path). Risk: low-to-medium (opt-in knob, default off =
    old behaviour; bounded/adaptive <= 100 us spin only in the opt-in path;
    sub-ms/backoff unchanged).
- **Review state:** independent NSSub+ round-1 review (`.tmp/n5/review-usleep/VERDICT.md`)
  verdict **CONDITIONAL**, 3 blockers, all fixed in the follow-up commit on
  this branch: **B1** no `clock_nanosleep` (POSIX uses the absolute-deadline
  `nanosleep` remainder loop; portable to newlib/Switch; source guard in the
  test); **B2** tail spin shortened to <= 100 us and made adaptive (per-thread
  2% wall-time token bucket, 4x cap; long sleeps arm once instead of 900 us
  chunks; corrected worst-case wording/claim: 1153/s -> <= ~2%/thread instead
  of the old fixed-200 us 23.1% peak); **B3** `uh_o1ms[]` uses
  `__atomic_store_n` + atomic exchange. Also reworded "byte-identical" to
  "old behaviour unchanged" and added a direct `sleep_precise_posix` test +
  test source guards. Round-2 re-review requested.
- **How to disable / roll back:** runtime: leave `PS3_USLEEP_PRECISE` unset/0
  (old sleep path behaviour unchanged; `PS3_USLEEP_HIST=1` line still gains
  the o1000 fields but only with the histogram enabled). Full rollback:
  remove the `ps3recomp-lbp-usleepprecise.patch` `apply_patch` line and its
  preflight entry from `docker/scripts/container/dist-win.sh`, its
  file/sentinel markers from `docker/scripts/patchstack-lib.sh`, the patch
  file, this row/section; slot 39/42 remain valid (no hunk dependencies).
- **Order / hashes:** runtime-only, all backends; no lifter, lifted-output or
  compile-flag change, so NOT in `PATCH_HASH` or `VK_PATCH_HASH` and no
  relift. Applied after slot 39 `fmodreplay` and before slot 43 `metrics`
  (`36 spufp -> 40 spufp2 -> 34 fmodlift2 -> 38 negrejoin -> 41 spursarg9 ->
  42 spuchan -> 39 fmodreplay -> 45 usleepprecise -> 43 metrics`; 44
  `vkbatchfast` will follow). Final order is `39 -> 45 -> 43`: 45 merged to
  main first, so 43 applies after 45 (its source files are disjoint from
  `sys_timer.c` / the usleep tests); all touch wiring files, re-resolve on
  merge. Only `sys_timer.c` overlaps earlier slots (last edit was slot 26
  `paceknobs`), hunks disjoint from 39 and 43.

## ps3recomp-lbp-vkbatchfast (patch 44; Vulkan fast path, `PS3RECOMP_VK_BATCH_FAST`)

- **Files:** `docker/patches/ps3recomp-lbp-vkbatchfast.patch` (`libs/video/rsx_vulkan_backend.c`, `CMakeLists.txt`, new `libs/video/tests/test_vk_batch_stream.c`, new `libs/video/tests/test_vk_batch_stress.c`). Applied on main after 45 `usleepprecise` and 43 `metrics` (46 `snaprelease` now follows it): final order `... 39 fmodreplay -> 45 usleepprecise -> 43 metrics -> 44 vkbatchfast -> 46 snaprelease`. Regenerated on top of main `5913b28` (which carries 43+45), reconciling 43's `[DRAW]` instrumentation; no rebase outstanding.
- **Knob:** `PS3RECOMP_VK_BATCH_FAST=1` (default OFF) enables the fast path; requires submit batching (`PS3RECOMP_VK_BATCH`, patch 16, default ON). Patch 16 already uses `PS3RECOMP_VK_BATCH` as the master batching kill switch, so the fast path has its own default-OFF knob. Test/experiment knobs: `PS3RECOMP_VK_BATCH_CACHE_SETS=<power-of-two 2..256>` (default 256; exercises full-table flush/clear), `PS3RECOMP_VK_BATCH_TEST_FEEDBACK=1` (test-only seam forcing one-pass-per-draw feedback close) and `PS3RECOMP_VK_BATCH_TEST_SELF_SAMPLE=1` (test-only seam substituting the current colour target into a bound texture unit so the real attachment-detection loop fires; the resulting draw is an artificial self-feedback case used only to cover detection, its OFF/ON pixel equality is deliberately not asserted). Owner A/Bs `PS3RECOMP_VK_BATCH_FAST=0` vs `=1` with `PS3RECOMP_VK_STATS=1`, plus `PS3_VK_DRAW_PHASES=1` (patch 43) for the per-phase split.
- **What changes (all in `libs/video/rsx_vulkan_backend.c`):**
  1. **Dynamic UBO bindings:** VP/PS constant bindings become `VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC` in the shared and split set layouts and every pool sized for them (guest vtable set, split set, batch pool, new cached-set pool). Descriptor writes store offset 0 and ranges; binds pass `{0, ps_off}` (unbatched/vtable) or `{ubase, ubase + ps_rel}` (batched). Applies to OFF and ON (same data/ranges).
  2. **Descriptor-set cache (ON, non-split layouts):** up to 256 sets (`dcache_cap`, env above) in a never-reset `dyn_pool`; open-addressed cache keyed by an FNV hash of the **resolved** descriptor contents (UBO buffer handle, VS/PS ranges, cube/tex masks, each unit's resolved `VkImageView` and `VkSampler` including fallback/dummy handles). A hash match also compares the full resolved fields (`vk_bat_desc_key_equal`); a hash match with different fields increments `bad_cache` and is treated as a miss (catches key omissions/hash collisions). Cached sets are only allocated new on a miss, **never rewritten while a batch may still name them**; full table or failed allocation flushes (wait), resets `dyn_pool` and clears the cache (`cclr_full`). Cache is cleared after `vk_bat_quiesce()` in `vk_eng_release` (`cclr_release`) and before destroying the ring in `vk_bat_grow` (`cclr_grow`, including recreate failure). Split/cube pipelines keep per-draw sets from `s_bat.pool`.
  3. **Persistent render pass (ON):** kept open across consecutive draws with the same `(rp, fb)`; a new pass emits the old ALL_COMMANDS memory barrier + per-colour-target image barriers. `vk_bat_close_pass()` + state reset before `vk_begin`, `vk_bat_flush`, non-draw `vk_bat_begin` (clears/uploads), `vk_snap_add` (snapshots), readback/present (flush), release/framebuffer-drop (quiesce), and before a draw sampling any attached image (colour targets or bound depth; feedback guard). State reset in `vk_bat_after_wait` and on wait failure.
  4. **Bind elision (ON):** pipeline/viewport/scissor/stencil-ref/depth-bounds only when changed inside the open pass; descriptor bind with dynamic offsets, vertex/index bind and draw always issued; state resets per new pass.
  5. **Invariants (`bad_open`, `bad_cache`, `fb`):** `vk_bat_check_closed()` increments `bad_open` if a non-draw command path/CB end/snapshot record/feedback-guard check still sees `rp_open`; it is called after every close hook (vk_begin, vk_bat_flush, vk_bat_begin, vk_snap_add, vk_snap_record_pending), before `EndCommandBuffer` in `vk_submit_and_wait`/`vk_present_window`, after `vk_bat_begin` in batched upload/clear paths. In the fast draw the expected-feedback condition is computed locally from `seam = vk_bat_test_feedback() || vk_bat_draw_samples_attachment(...)` (detection function no longer contains the seam), `fb` counts real detection hits, and the invariant fires when `pass_was_open && expect_feedback && rp_open` remains; the feedback variant also asserts one pass/barrier batch per draw (`rpbeg/bars == n`), so a seam that returns 0 fails too, and the `self_sample` variant asserts `fb > 0`, so disabling the detection loop fails too. `bad_open`/`bad_cache` must be 0 and are asserted by both ctests; removing any close hook or cache clear/invalidation fails a committed test.
  6. **Counters / patch-43 reconciliation:** shutdown `[RSX vulkan][BATCH]` vkstats line now appends `fast= sets= dchit= dcmiss= rpbeg= bars= bad_open= bad_cache= cclr=R,G,F fb=N`. Patch 43's `[RSX vulkan][DRAW]` line/window is preserved: its `dchit`/`dcmiss` placeholders are fed the real cache hits/misses; its `sets`/`upds`/`rpbeg`/`bars` increment on actual calls (descriptor-set allocations/updates, pass opens, barrier batches), so OFF is per-draw and ON is per-miss/per-pass/per-barrier; its timers wrap the fast path's actual work (cache hit/miss/alloc/prep/upd, pass open close, bind, draw).
  7. **OFF path:** old per-draw descriptor set from pool, per-draw barriers, Begin/EndRenderPass, every state bind (only UBO bindings are dynamic).
- **Audit / equivalence:** feedback/layout transitions (guard closes pass; forced-branch test), RT/MRT/framebuffer changes (pass keyed on `(rp, fb)`, fb cache key includes all targets+depth), clears (close pass first; loadOp LOAD), scissor/viewport/stencil-ref/depth-bounds tracked per pass/reset, blend/depth/stencil in pipeline handle, present/flip/readback/guest-sync flush, snapshots (`vk_snap_add` close + pending record), resource destruction/ring grow cache clears, descriptor key/key compare, query/timestamps (patch 43's GPU timestamp query hooks unchanged), single-owner threading unchanged.
- **Tests:**
  - `vk_batch_stream` (`libs/video/tests/test_vk_batch_stream.c`, ctest, `SKIP_RETURN_CODE 77`): real FIFO -> draw engine -> Vulkan backend stream, 146 draws: display pass (60 + filtered same-texture pairs), offscreen RT A (20, depth/blend/scissor/clears) followed by two RT-A draws whose colour comes only from different per-draw UBO inline-constant blocks (4 finite constants; mid-stream readback hash depends on them, so reusing UBO ring offset 0 for every fast draw fails the golden/mid hash), mid-stream `rsx_draw_engine_guest_read` of RT A, MRT1 A+B (10), RT A sampling RT B (10) + self-feedback (2), display composite (21), release/grow/range phase on RT C (same-state MOV vs MOV 2-constant program for VP/PS range key, wide 16-attribute 64 KiB draw for ring grow, resize 128->64 for `vk_eng_release` cache clear). Runs OFF/ON base, plus variants `ring32` (`RING_KB=32`, grows vertex ring, asserts `cclr_grow>0`), `cap` (`MAX_DRAWS=3 POOL_SETS=2`), `cache4` (`CACHE_SETS=4`, asserts `cclr_full>0`), `feedback` (`TEST_FEEDBACK=1`, asserts ONE pass+barrier batch per draw) and `self_sample` (`TEST_SELF_SAMPLE=1`, asserts real detection `fb>0`; artificial feedback draw, OFF/ON equality not asserted). Requires identical display PPM hash, mid readback hash, centre pixel; `bad_open=bad_cache=0`; verifies patch 43's shutdown `[DRAW] total` n/sets/dchit/dcmiss/rpbeg/bars equal the `[BATCH]` counters on every run; OFF `fast=0 dchit=0 dcmiss=0 sets=rpbeg=bars=n`, ON `fast=1 dchit+dcmiss=n sets=dcmiss<n rpbeg=bars<n`; lavapipe OFF goldens (`GOLDEN_DISPLAY=0x256f120b66945379`, `GOLDEN_MID=0x2d875a4983734383`) checked on llvmpipe.
  - `vk_batch_stress` (`libs/video/tests/test_vk_batch_stress.c`, ctest): reviewer's randomized 160-173-draw stream (8 textures, MRT1, RT A/B/display switching, cross+self feedback, scissor/blend/depth, clears, periodic mid-stream readbacks, filter alternation, wide grow draw); 3 seeds (10/17/24) plus `ring32`, `cap`, `cache4` variants, OFF==ON hashes + `bad_open/bad_cache=0` + `cclr_grow`/`cclr_full` assertions. CI default runtime ~4 s (env `STRESS_SEEDS` override); generated-from-frozen-seed source committed (not hooked to a generator at test time).
  - Host-mode ctests (CMake, `UNIX AND PS3RECOMP_RSX_VULKAN_ENABLED`, after `ps3recomp_host`): `vk_host_depthsnap`, `vk_host_colorsnap`, `vk_host_depthtex`, `vk_host_rtt`, `vk_host_mrt`, `vk_host_cube` with `PS3RECOMP_VK_BATCH_FAST=1 PS3RECOMP_VK_STATS=1 PS3RECOMP_VK_GUEST_PROGRAMS=1 PS3RECOMP_RSX_ENGINE=dispatch`, `PASS_REGULAR_EXPRESSION "presented pixel: .* OK"`, `FAIL_REGULAR_EXPRESSION "MISMATCH|FAILED|CRASH|FATAL|bad_open=[1-9]|bad_cache=[1-9]"`. `linux-vk-patched.sh` requires `vk_batch_stream`, `vk_batch_stress`, `vk_host_depthsnap`, `vk_host_colorsnap` to run.
- **Mutation matrix (re-run in lbp1:linux-vk on this branch; 14/16 caught by committed tests):** caught — `no_close_bat_begin` (stock/stress bad_open 12/102 + hosts), `no_close_flush` (4/18 + hosts), `no_close_begin` (6/7 + hosts), `no_close_snap_add` (stock bad_open 4 + hosts), `no_feedback_check` (`feedback` variant bad_open=129), `key_no_view` (bad_cache 84/350 + hosts), `key_no_sampler` (10/35), `key_no_ranges` (bad_cache=3 via 2-constant PS-range program), `no_clear_release` (cclr_rel=0), `no_clear_grow` (ring32 cclr_grow=0), `ring_reuse_vbo` (hash/golden/host mismatch), `ring_reuse_ubo` (OFF mid hash `36311a67e9330383` != golden `2d875a4983734383` via the RT-A UBO-constant draws), `guard_detection_disabled` (`self_sample` fb=0), `guard_seam_returns_0` (`feedback` rpbeg/bars 17 != n 146). **Not caught / residual class (honest):** `skip_upload_barrier` (batched upload image barrier removed) and `skip_pass_open_barrier` (fast pass-open ALL_COMMANDS memory barrier removed) pass on single-queue lavapipe without validation layers — valid by spec/review, only a validation-layer run or real NVIDIA run can guard them; also residual: `vk_present_window` acquire/`DeviceWaitIdle` ordering relative to `vk_bat_check_closed` (callers flush first, not reachable in correct code), OOM/device-lost failure-ordering paths (not injectable), pre-existing engine `bind_ps_constants` 16 KB `maxUniformBufferRange` caveat (not introduced), and `vk_batch_stream` strict counters assuming no split/cube draws.
- **Lift hash / Vulkan-only:** not in `PATCH_HASH`, in `VK_PATCH_HASH`; no lifter/lifted-output/compile-flag change, no relift.
- **How to disable / roll back:** unset/0 `PS3RECOMP_VK_BATCH_FAST` restores the old batched draw sequence (keeps dynamic-UBO plumbing); or remove the patch (`apply_patch`, preflight, `VK_PATCH_HASH` entry, sentinels `PS3RECOMP_VK_BATCH_FAST`, `PS3RECOMP_VK_BATCH_CACHE_SETS`, `vk_bat_close_pass`, `vk_bat_draw_samples_attachment`, `vk_bat_check_closed`, `vk_bat_desc_key_equal`, `bad_open=%llu`, `bad_cache=%llu`, `test_vk_batch_stream`, `test_vk_batch_stress`, host test block, this row/section, docs/VK_STATS.md note). No relift required.
- **Evidence level:** lavapipe measured (2026-12-18, `make linux-vk-patched MODE=full`, llvmpipe LLVM 20.1.2, ctest **20/20**): `vk_batch_stream` PASS draws=146 display `256f120b66945379` / mid `2d875a4983734383` == ON; OFF `sets=rpbeg=bars=146`, ON `sets=15 dchit=131 dcmiss=15 rpbeg=17 bars=17`, `bad_open=0 bad_cache=0 cclr=2,0,0 fb=0` (base); `vk_batch_stress` PASS 3 seeds (draws 170/164/173) + 3 variants; 6 host modes PASS; 14/16 mutations caught (2 barrier-validity mutations uncaught on lavapipe, see residual). NVIDIA/RTX speedup is **not measured**—inferred from the lavapipe microbench (`.tmp/n5/rsx/bench_final.txt`: 10.3-10.9 -> 1.3 us/draw recording, 87-88% saved, pixel-verify A == C_full PASS); owner A/B (`PS3RECOMP_VK_BATCH_FAST=1`, patch 43 `PS3_VK_DRAW_PHASES=1`) is the real measurement.
- **Review state:** round-1 CONDITIONAL blockers 1 (rebase vs 43+45 and `[DRAW]` reconciliation) and 2 (missed close-hook detectability, snapshot/readback gate, stress/mutation coverage) addressed; pending re-review before merge (shared Vulkan submit/draw path).

## ps3recomp-lbp-snaprelease (patch 46; deferred snapshot release + recycle, `PS3RECOMP_VK_SNAP_DEFER`)

- **Files:** `docker/patches/ps3recomp-lbp-snaprelease.patch` (`libs/video/rsx_vulkan_backend.c`, `CMakeLists.txt`, new `libs/video/tests/test_vk_snap_stream.c`). Applied last on main, after 44 `vkbatchfast` (main merged: launcher wrappers): final order `... 39 fmodreplay -> 45 usleepprecise -> 43 metrics -> 44 vkbatchfast -> 46 snaprelease`. Regenerated on the merged tree (no rebase outstanding). No engine files touched (the optional `PS3RECOMP_SNAP_REUSE` guard was dropped in review round 1: the NV3089 2D guest->surface path did not bump `color_serial`).
- **Problem (measured, `.tmp/n6/ultra/report.md` §2/3/6):** in the ultra-heavy LBP phase every own-target colour-feedback draw calls `color_snapshot()` and releases the previous `s->feedback`; the Vulkan `vk_eng_release` did `vk_bat_quiesce()` -> `vk_flush(VK_FL_DESTROY)` -> submit+wait mid-batch (189-342/s, batch size 118 -> 8 draws) and `vk_snap_new_dest` created/destroyed a 3.7 MB image per snapshot, saturating the ticker (1005 ms/s, fps 25 -> 9.6).
- **Knobs:**
  - `PS3RECOMP_VK_SNAP_DEFER` — default **ON**; `=0` (or a value starting with `0`) is the old synchronous release path (byte-identical: `vk_eng_release` -> `vk_bat_quiesce` + descriptor-cache clear + immediate destroy, no recycle).
  - `PS3RECOMP_VK_SNAP_POOL=<0..64>` — max idle recycled snapshot images kept (default **4**). Each pooled image keeps its VkImage/VkImageView/framebuffer; pool key `(format, w, h, usage, render-pass/framebuffer presence+rp)`.
  - `PS3RECOMP_VK_SNAP_RETIRE=<1..64>` — pending retired snapshot images before bounded back-pressure forces a submit+wait (default **16**).
  - `PS3RECOMP_VK_SNAP_POOL_MB=<1..4096>` — hard byte cap across pool+retire combined (default **96 MB**; whichever of count/byte caps hits first triggers eviction/back-pressure). Accounting is an **estimate `w*h*bpp`** (not `VkMemoryRequirements`: driver alignment/compression overhead is extra), **excludes live surface snapshot destinations** (`s->feedback`, `z->snapshot`/`argb_snap`), and allows **one in-flight release over the cap** (a retire only back-pressures when `nret > 0`; that image is held until its wait and never pooled). `[SNAP] peakmb` is the measured high-water of pool+retire bytes (`poolmb` is the shutdown residual, 0; `poolmbcap` is the configured cap). Pool entries whose extent/format no longer matches any live render target are evicted when that target is released (resize / HDR switch) and stale entries are preferred victims when the pool is full. Size examples: 1280x720 RGBA8 = 3.69 MB, 1280x720 RGBA16F = 7.37 MB, **1080p HDR (1920x1080 RGBA16F) = 16.6 MB** — at defaults `POOL=4` alone can hold 66 MB of the 96 MB cap, leaving room for ~1 retire image, so a 1080p HDR stream forces a wait roughly every 2 releases; lower `SNAP_POOL` or raise `SNAP_POOL_MB` if that shows in owner stats.
  - Test-only seam `PS3RECOMP_VK_SNAP_TEST_USAGE_ALT=1` (off in production): alternates an extra `COLOR_ATTACHMENT` usage bit on colour-copy destinations so the pool holds two usage classes with otherwise identical keys; used by `vk_snap_stream` so a dropped usage key check trips `bad_key`.
- **What changes (Vulkan file):**
  1. **Deferred release:** `vk_eng_obj` marks snapshot destinations (`snap_dest`, `snap_kind`, `snap_usage`, `snap_rp`, `snap_serial`, `snap_inflight_epoch`, `snap_bytes`, `snap_pooled`). `vk_eng_release` routes snapshot destinations (DEFER on, batching not dead) to `vk_snap_retire`: no quiesce, no descriptor-cache clear, no flush; handle goes on `s_snapp.ret[]` with serial `done_serial + (s_bat.open ? 1 : 0)`. `vk_snap_retire` flushes pending snapshot ops only if `vk_snap_pend_refs()` says one actually names the released image (old snapshot destinations are not named by pending ops; pending ops name the current target and the new destination), keeping the old `vk_snap_before_destroy` invariant without a per-batch extra submit+wait. `vk_submit_and_wait` increments `done_serial` after a successful fence wait; `vk_bat_after_wait` calls `vk_snap_reap`, which (only while idle, no open batch/pass) reaps entries with `serial <= done_serial`: clears cached descriptor sets (`VK_BAT_CCLR_RELEASE`, idle), drops views cut from the image (`VK_ENG_VIEW`, `surface == handle`), then moves the handle to the free list or destroys it (`vk_snap_destroy_obj_now`, no blocking quiesce). Never blocks by itself.
  2. **Bounded back-pressure:** `vk_snap_retire` forces `vk_bat_flush(VK_FL_SNAP)` (close pass, submit, wait, after_wait -> reap) only when `nret >= retire_max` or adding the image would exceed `pool_byte_cap` across retire+pool; counts `forced_wait`. If the wait failed/dropped the batch (device-lost/edge), the oldest entries are destroyed directly (`vk_snap_force_destroy`, which clears the descriptor cache before dropping cut views).
  3. **Recycle / eviction:** `vk_snap_new_dest` matches free entries via `vk_snap_key_match(fmt, w, h, usage, rp/fb)` and then re-verifies with an independent `vk_snap_key_full_equal` (`bad_key` if a mutated match ever selects a mismatched entry), re-checks `snap_serial`/`snap_inflight_epoch` (`bad_reuse`), resets `snap_ready = 0` (pending op uses `dst_undef = 1`: full-image copy / fullscreen resolve overwrites every texel from UNDEFINED) and keeps image+own view+framebuffer alive (no ABA). Pool full / byte cap: evict stale (mismatched-key) entries first, else oldest, via `vk_snap_evict_free` (no cache clear needed: pooled entries were uncached since pooling; destroyed with `vk_snap_destroy_obj_now` without quiesce). Pooled/retired handles keep `snap_pooled=1` so `vk_eng_alloc` never hands them out.
  4. **Stale-target eviction:** `vk_eng_release_now` records a released COLOR/DEPTH target's kind/format/extent; if no other live target of that kind still has the same format+extent, `vk_snap_pool_purge_colour_target`/`vk_snap_pool_purge_depth_target` evict pooled snapshot destinations for that old target (resize / mode switch cannot retain old-resolution images).
  4a. **Depth-target release / double-retire safety:** `vk_eng_release_now`'s DEPTH branch skips snapshot destinations that are `snap_pooled` (owned by the retire/free lists); retiring/destroying a snapshot destination clears any DEPTH object's `surface`/`argb_snap` back-link (`vk_snap_detach_from_depths`); `vk_eng_release`/`vk_snap_retire` reject an already-`snap_pooled` (or non-destination) handle and count `bad_double` (asserted 0). Regression in `vk_snap_stream` phase 6b grows ZETA 1280->1408 after R32F+RGBA8 depth destinations exist (reproduced black/corrupt frame in `poolmb1` before the fix), with later waits/reaps/reuse and new snapshots.
  5. **Descriptor-cache soundness with patch 44:** deferred release keeps the image's own view and cut views alive while the open batch may name them; at reap (idle, after the fence wait) the cache is cleared with `VK_BAT_CCLR_RELEASE` before cut views are destroyed, then the recycled image keeps its own view handle across reuse (content changes, handle stable). `vk_snap_force_destroy` clears the cache before dropping views; pooled-entry eviction destroys uncached pooled objects without touching the cache. `vk_snap_add` still closes the pass before recording the copy; forced back-pressure uses `vk_bat_flush` (closes pass); `bad_open` unchanged.
  6. **Shutdown/device-lost:** `vk_eng_shutdown` skips `snap_pooled` handles in its generic loop and calls `vk_snap_pool_shutdown` (flush pending, quiesce, force-destroy every retire/free entry; resets byte accounting); a missed drain leaves pooled objects undestroyed and `live != 0` in `[SNAP]`. `vk_eng_release` uses the immediate path when `s_bat.dead`; device-lost wait failure leaves retire entries for shutdown (never reaped early). Recursive depth r32/argb releases inside `release_now` stay immediate. Threading unchanged (single ticker/present owner as `vk_bat_*`; no new lock, no new thread).
  7. **Stats:** `[RSX vulkan][STATS]` appends `snnew= snrec= sndef= snfw= snpool= snret=` (window counters / current free+retire sizes). Shutdown line `[RSX vulkan][SNAP] new= recycled= deferred= forced_wait= destroyed= evicted= live= pool= retire= poolmb= bad_reuse= bad_key= waits= defer= poolmax= retiremax= poolmbmax=` when `PS3RECOMP_VK_STATS=1`. Patch 43 `[DRAW]` line/window and `[BATCH]` line unchanged.
- **Tests (`vk_snap_stream`, ctest, `SKIP_RETURN_CODE 77`):** real FIFO -> draw engine -> Vulkan stream, 136 draws: 104 own-target colour-feedback draws on RGBA8 RT A/B (incl. 2 colour-mask-0 pairs), 6 RGBA16F (HDR, `SET_SURFACE_FORMAT 0x14B`, bpp 8) own-target draws composited into RT A, depth snapshot destinations R32F (`DEPTH24_D8` sample of ZETA after a depth-writing draw) and RGBA8 (`A8R8G8B8` `depth_argb_snapshot` at 1280x720), a pool key-coverage phase on RT_C 96x96 (two usage-parity entries + a dummy request + follow-up request; HDR request while an RGBA8 96x96 entry is pooled), three full-resolution (1280x720) display own-target feedback draws, a fresh RGBA8 depth-argb destination request at 1280x720 (Z2) while colour 1280x720 entries are pooled, a ZETA depth-target recreate 1280->1408 after depth destinations exist (phase 6b), and RT_C resize 96->48 for stale eviction; mid-stream guest readbacks after each block (hashed), final display composite. Runs DEFER x FAST (0/0, 1/0, 0/1, 1/1) in fresh children with `PS3RECOMP_VK_SNAP_TEST_USAGE_ALT=1`; requires identical display PPM hash, combined mid-hash and centre pixel across all four; `bad_open=bad_cache=bad_reuse=bad_key=bad_double=0`, `live=pool=retire=poolmb=0`, measured `peakmb <= poolmbcap + 3.8` (one in-flight max image); DEFER=0 shows `recycled=deferred=forced_wait=evicted=0`, `defer=0`; DEFER=1 shows `recycled>0`, `deferred>=100`, `waits < waits(OFF)/2`, `VK_FL_DESTROY flushes < OFF/2`, `forced_wait` in `1..24` and `< deferred/8`, `evicted>0` (RT_C resize purge), `peakmb` in `(5.0, 99.8]`. Variants (DEFER=1, hashes == baseline): `RETIRE=64` (fw=0, waits 55, peak 7.50), `RETIRE=2` (fw=54, waits 107: back-pressure path), `POOL=0` (rec=0), `POOL_MB=1` (ev=96, measured peak 3.90 MB > 1 MB cap and <= 1.0+3.8: one over-cap in-flight image), `BATCH=0` (`PS3RECOMP_VK_BATCH=0`, FAST=0: rec=106, no `[BATCH]` line expected). Lavapipe goldens checked (display `010923d3c9874383`, mid `7382e832ed99ca03`, centre `ff305070`); measured d1f0/d1f1: new=101 rec=23 def=124 fw=5 ev=95 waits=60 fl_d=2 peak 7.40 MB; OFF: new=124 waits=164 fl_d=111. `linux-vk-patched.sh` requires `vk_snap_stream` to run.
- **Mutation matrix (run in lbp1:linux-vk on this branch, rebuilt backend per mutation; all caught by committed `vk_snap_stream`):**
  - key drop `fmt` (`vk_snap_key_match` no longer compares `fmt`): `bad_key=1..7` -> FAIL (mixed RGBA8 / RGBA16F colour pool entries).
  - key drop `usage` (`snap_usage` comparison removed): `bad_key=2..3` -> FAIL (alternating-usage colour classes + test seam).
  - key drop `rp/fb` (fb-presence + `snap_rp` lines removed): `bad_key=1` -> FAIL (colour 1280x720 entry vs depth-argb 1280x720 render-pass destination).
  - `skip_fence_handoff` (recycle/destroy immediately in `vk_snap_retire`): FAIL (mid hash mismatch; wait/flush counters drop to 0 deferral; stress stream also fails).
  - `no_close_snap_add` (remove `vk_bat_close_pass()` in `vk_snap_add`): `bad_open>0` -> FAIL.
  - `leak_shutdown` (skip `vk_snap_pool_shutdown()` in `vk_eng_shutdown`): `live=10 pool=8 retire=2` -> FAIL.
  - depth-target release regression (phase 6b, ZETA recreate 1280->1408 with depth snapshot destinations outstanding): before the fix `poolmb1` corrupted (`disp 000000000000003c`, `bad` huge) / retire2 black; after the fix all DEFER x FAST + variants identical.
  - Reviewer independently ran `no_clear_release` (drop reap cache clear) -> caught by `vk_snap_stream` + `vk_batch_stress`.
  - Honest note: in this synchronous single-fence backend every submit waits, so the retire-serial condition `serial <= done_serial` is structurally always satisfied at `vk_bat_after_wait` (and `snap_inflight_epoch` too); the load-bearing ordering is "reap only idle after the wait, clear cache, drop cut views, `snap_ready=0`", guarded by the hash tests + `bad_key`/`bad_reuse`.
- **Lift hash / Vulkan-only:** not in `PATCH_HASH`, in `VK_PATCH_HASH`; no lifter/lifted-output/compile-flag change, no relift.
- **How to disable / roll back:** runtime: set `PS3RECOMP_VK_SNAP_DEFER=0` (old synchronous path byte-for-byte). Full rollback: remove the `apply_patch` line, preflight entry and `VK_PATCH_HASH` entry from `docker/scripts/container/dist-win.sh`, the sentinels (`PS3RECOMP_VK_SNAP_DEFER`, `PS3RECOMP_VK_SNAP_POOL`, `PS3RECOMP_VK_SNAP_RETIRE`, `PS3RECOMP_VK_SNAP_POOL_MB`, `PS3RECOMP_VK_SNAP_TEST_USAGE_ALT`, `vk_snap_retire`, `vk_snap_reap`, `vk_snap_pool_shutdown`, `vk_snap_key_match`, `vk_snap_key_full_equal`, `vk_snap_pool_purge_colour_target`, `bad_reuse=%llu`, `bad_key=%llu`, `[RSX vulkan][SNAP]`, `snnew=%llu`, `test_vk_snap_stream`, `vk_snap_stream`) from `docker/scripts/patchstack-lib.sh`, `vk_snap_stream` from `docker/scripts/container/linux-vk-patched.sh`, the patch file, this row/section and the docs/VK_STATS.md note. No relift required.
- **Evidence level:** lavapipe ctest (llvmpipe LLVM 20.1.2) PASS 21/21; counters below; no NVIDIA/RTX measurement. Default ON chosen on the identity matrix + mutation coverage; owner A/B with `PS3RECOMP_VK_STATS=1` (`PS3RECOMP_VK_SNAP_DEFER=0` vs default) is the real measurement.

## ps3recomp-lbp-vblankbeat (patch 52; dedicated 60 Hz vblank/flip beat thread behind `PS3_VBLANK_BEAT=1`)

- **Files:** `docker/patches/ps3recomp-lbp-vblankbeat.patch` (`runtime/ppu/tests/boot_main.cpp`, new `tools/test_vblank_beat.py`). Applied after 47 `lift86` (final order ... 46 snaprelease -> 47 lift86 -> 52 vblankbeat -> 53 profhot), all backends (slot 52). Runtime-only, no lifter/lifted-output/compile-flag change: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **Verified claim (code-read + owner log, before implementing):** in `libs/video/cellGcmSys.c`, a flip's `DONE` is set only in `ppu_gcm_pump()` when pending bit 2 is taken; bit 2 is set only by `cellGcmTickFlip()` (and only while `s_flip_status == WAITING`, which `gcm_flip_request` sets at `_cellGcmSetFlipCommand` request time or at a raw 0xFEAD word in the drain). `ppu_gcm_pump` runs at `ps3_hle_call` entry (`runtime/ppu/ppu_hle.cpp:254`), so the guest sees `DONE` only after a beat has run. In v2.x the only caller of `cellGcmTickVBlank`/`cellGcmTickFlip` was the `vblank_ticker` loop, which also runs `cellGcm_rsx_process_fifo()` (the FIFO drain + draw-engine work, under `s_gcm_fifo_lock`); in the owner EXP log `logs/errors-10114332-6552.log` the ultra phase shows `[RSX vulkan][STATS] drain=982-1100 ms/s`, `[PACE]` beats/s collapsing to 9-11 in half the seconds with catch-up bursts 116-247, `flips_queued=drained=flip_done=9/s`, main's `[GPROF2]` 60-74% at `0x00379EB8` (the `cellGcmGetFlipStatus` + `usleep(300)` poll loop) and `flipstatus_polls/s=2000-2450` with `done/s=8-9`. So yes: the flip completes at the next tick, and the tick was stuck behind the ticker's drain.
- **Knob:** `PS3_VBLANK_BEAT=1` (runtime default OFF; `ps3_env_flag_on` semantics, so unset/empty/`0*` = off). Owner A/B: default off vs `set PS3_VBLANK_BEAT=1` (baseline launcher carries it commented; a separate `[PACE] vblank_beat=1` startup line appears only when on; default output unchanged). `PS3_VBLANK_HZ` switches the beater to the QPC schedule just like the ticker.
- **What changes (`runtime/ppu/tests/boot_main.cpp`):**
  1. `pace_vblank_beat()` cached knob; `vblank_beater()` (named `vblank/beat` via `ps3_thread_claim`) mirrors the ticker's beat schedule: `pace_vblank_hz()`, `pace_vblank_interval_us()`, `pace_vblank_next_due()` legacy 16 ms lattice or QPC interval, catch-up capped at 240 beats + resync to now, `cellGcmTickVBlank()` + `cellGcmTickFlip()` + `PACE_BEATS` per beat.
  2. `vblank_beat_wait()` sleeps until the next absolute beat deadline (never spins, no busy tail; <= 1 wake per vblank): Windows one reusable `CreateWaitableTimerExW(CREATE_WAITABLE_TIMER_HIGH_RESOLUTION)` (plain `CreateWaitableTimerW` fallback when the flag is rejected, `Sleep` rounded-up-ms fallback if no timer) with the stop event in a single `WaitForMultipleObjects`, relative due rounded up 2 us so the 1 us QPC clock never reads early; POSIX `CLOCK_MONOTONIC` absolute deadline + relative `nanosleep` remainder loop (no `clock_nanosleep`; devkitPro/newlib safe).
  3. Ticker integration: the beater is created inside `vblank_ticker()` right after RSX init (so its lifetime is the ticker's; a creation failure logs and falls back to the in-ticker beat loop; on ticker exit it sets the stop flag/event and joins). With the beater running the ticker skips its beat loop (`if (!beat_on)`) and keeps only the present-before-drain + outer drain; with the knob OFF the original loop is byte-identical. `s_vblank_beat_stop` is atomic (`InterlockedCompareExchange`/`__atomic`) and the thread only reads static state, so process teardown (atexit / ExitProcess) cannot race it.
  4. Thread-safety: the beater calls ONLY `cellGcmTickVBlank()` (`s_vblank_count++` + atomic pending bit 1) and `cellGcmTickFlip()` (atomic flip-status load + atomic pending bit 2); neither takes a lock, allocates, or enters the draw engine/drain (`s_gcm_fifo_lock` stays ticker-only), so they are safe concurrently with present/drain. Guest handlers still run on guest threads via `ppu_gcm_pump()`. The pending mask is a single-slot bitmask (`GCM_PENDING_SET`), so a catch-up burst still completes at most ONE pending flip per pump: flip ordering is unchanged; the burst only restores vblank count/phase.
  5. Expected effect: heavy phase (healthy ticker, beats 63/s) ~unchanged flip wait (~vsync phase 7 ms); ultra phase main's flip wait no longer waits for the ticker to return from the drain (up to ~16 ms vsync latency replaced by the drain/renderer back-pressure). Root ultra fix stays the drain cost (other patches/issues). Note (semantic change, knob ON): `gcm_flip_request()` sets status WAITING at request time even for in-FIFO flips, so the beater can complete the flip (DONE / `cellGcmSetWaitFlip` / guest flip callback) at the next 16 ms beat before the drain reaches the FIFO flip marker and before the frame is presented. DONE is therefore no longer a "RSX has caught up" signal: the guest can run ahead by up to the FIFO ring capacity (the ring back-pressure in `cellGcm_fifo_recycle` bounds queue growth, the drain still executes in FIFO order and stops at flip markers, presentation order stays FIFO, and the Vulkan present copies/blits the surface on the ticker thread before later draws execute), and the 64 KB catch-up path can skip intermediate flips (existing behaviour, more likely when the guest runs ahead). Residual risk (same class as the `GCM_FLIP_NEEDS_FIFO` comment in `cellGcmSys.c`): the guest may overwrite guest-memory vertex/texture/command staging buffers still referenced by undrained draw commands. Keep the knob OFF by default until an in-game A/B shows no such regression.
- **Tests:** `tools/test_vblank_beat.py` extracts the real knob parser, schedule helpers, stop helpers and `vblank_beater` into a fake-clock/condvar harness: knob default OFF/1/yes/0/empty/01; with a simulated 100 ms drain on the ticker the beater emits 6 beats during the drain and 60-62 beats in a simulated second (legacy 16 ms lattice; QPC 60 Hz: 60); legacy ticker (+100 ms drain per beat, production `pace_vblank_next_due`) emits only 10 beats in the first simulated second; a 1 s beater stall bursts <= 240 beats with a single collapsed pending flip (pump completes exactly 1 flip; DONE status suppresses further flip bits); 10 s stall caps at 241 beats and resyncs the next deadline to now+16 ms; stop+join works; a second harness compiles the real POSIX `vblank_beat_wait` and checks a 30 ms deadline never returns early; source guards (beater started inside the ticker gated on the knob, ticker loop skipped when `beat_on`, no `SwitchToThread`/`YieldProcessor` in the wait, high-res timer + `nanosleep` present).
- **How to disable / roll back:** runtime: leave `PS3_VBLANK_BEAT` unset/0 (original ticker loop, no thread). Full rollback: remove the `apply_patch` line and preflight entry from `docker/scripts/container/dist-win.sh`, the `test_vblank_beat.py` file sentinel + the four `vblank` sentinels (`PS3_VBLANK_BEAT`, `vblank_beater`, `vblank_beat_wait`, `CREATE_WAITABLE_TIMER_HIGH_RESOLUTION`) from `docker/scripts/patchstack-lib.sh`, the patch file, this row/section and the launcher comment. No relift.
- **Review state:** reviewed by an independent NSSub+ session (2026-12-19, `.tmp/n7/review-looplat/VERDICT.md`): patch 52 **PASS** (default stays OFF; beater primitives lock-free/atomic, single-slot pending collapses catch-up bursts to one flip, no spin, +1 mostly-sleeping thread, OFF path identical, launcher CRLF/101 checks). Non-blocking notes fixed: rollback sentinel count (four vblank patterns + file sentinel), explicit DONE-before-drain/buffer-reuse risk wording; reviewer's scenario model confirmed FIFO presentation order / <=1 completion per request / lead bounded by ring cap.
- **Evidence level:** code-read + host simulation (`tools/test_vblank_beat.py` PASS, `make patch-check`/`ci-tests` PASS) + Windows xwin syntax check; NOT run on Windows/RTX or a game run, no knob-enabled game measurement (owner A/B required).

## ps3recomp-lbp-profhot (patch 53; knob-free `ppu_prof_resolve_host` last-RA cache + `usleep(0)` timed-path skip)

- **Files:** `docker/patches/ps3recomp-lbp-profhot.patch` (`runtime/ppu/ppu_loader.cpp`, new `tools/test_profhot.py`). Applied last on main after 52 `vblankbeat`, all backends (slot 53). Runtime-only, no lifter/lifted-output/compile-flag change: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **What changes (`runtime/ppu/ppu_loader.cpp`):**
  1. `ppu_prof_resolve_host()`: per-thread `static PPU_THREAD_LOCAL` last host-RA -> guest-address cache. Fast path `if (ra && ra == s_prof_last_ra) return s_prof_last_guest;`, fill right before return; the answer is a pure function of the host address (inverse table built lazily on first call, registration is boot-time-only), NULL is never served from the cache, no shared state and no lock. Called on every lv2 syscall (`lv2_syscall`) and every HLE call (`ps3_hle_call`), so the LBP main thread's 350-700k `/s` syscall/HLE traffic (barrier `usleep(0)` poll + 500 Hz sampler stamping) hits the same few return addresses. The binary search (<= 18 steps, ~17 for LBP's 68k functions, over the 4 MiB static `g_inv` table = 262144 x 16 B) becomes one compare on the hot repeat.
  2. `lv2_syscall()` timed path: new helper `ps3_sc_usleep0(num, r3)` (`n == 141 && r3 == 0`, i.e. the guest scheduler yield) added to the timed-path condition `if (!ps3_sc_usleep0(num, (uint32_t)ctx->gpr[3]) && (s_sbp || _gslot >= 0))`. For `usleep(0)` the call takes the untimed else-branch (still one `lv2_try_syscall` + `sc_trace` with the pre-dispatch r3 snapshot): no two `ps3_qpc_us()` reads, no `s_sc_acc`/`s_sc_cnt` (SCBLOCK), no `ps3_sc_account` (trow slot 3). This matters in the default launcher because `PS3_SCBLOCK_PROF=1` was already on, so the old diff's `_gslot = -1` alone would NOT have skipped the QPC reads. Non-zero usleeps (141 r3>0) and every other syscall keep the exact old timed path and accounting (including SCBLOCK when s_sbp is on).
- **Diagnostic semantics change (documented):** `usleep(0)` blocked time is no longer accumulated: `[FRAMEBRK] sys141_ms`, `[THREADS] blocked_ms_s` (sum of trow slots 0-3), and the SCBLOCK accumulators for syscall 141 (`[BLOCKSUM]`, `ps3_scblock_cumulative(141)`) drop the `usleep(0)` portion. Measured scale in the owner EXP log: `[USLEEP] b0` 95k-530k/s; at the measured ~0.35 us/poll that is ~35-185 ms/s of main's sys141/blocked numbers that were CPU yield cost, not blocked time, so the remaining `sys141_ms` becomes the real `usleep(300)` flip-wait time (heavy ~7 ms/frame, ultra dominated by the remaining poll). `[USLEEP]` `b0` counts are taken in `sys_timer_usleep` (`uh_add(uh_bucket(usec))`) and are unaffected; `[GUEST]` `sc92/sc102/sc130` and all other syscalls' counters are unchanged; `[BLOCK]` single-call lines only print >= 150 ms, which a `usleep(0)` never reached. Nothing else reads trow slot 3 (`[FRAMEBRK]` and `[THREADS]` only).
- **Tests:** `tools/test_profhot.py` extracts the real registry + `ppu_prof_resolve_host()` into a C++ harness (60,000-function table, ~60 B per entry like LBP's 68k functions; host/guest pairs with hash-slot probe chains): direct function addresses, host offsets inside a function (+1..+31), between functions, before first/after last, NULL (before/after a cached value), 100k hot repeats alternating with other RAs, two RAs inside the same function, 50k random queries, two concurrent threads — all compared against an independent sorted binary-search reference; fixture timing cached 1.6-1.8 ns/call vs binary search 7.8-11.5 ns/call (host load variance). A second helper harness extracts `ps3_sc_guest_slot()`/`ps3_sc_usleep0()` and checks the timed-path predicate matrix (usleep(0) never timed even with SCBLOCK+GUEST_PROF+HOSTPROF on; non-zero usleep and 92/102/130/other syscalls timed as before; profilers off = untimed). Source guards: thread-local statics, fast path/fill lines, the skip wired into the timed condition, `ps3_sc_account` only in the timed path, `[USLEEP]` b0 still in `sys_timer_usleep`.
- **How to disable / roll back:** remove the `apply_patch` line and preflight entry from `docker/scripts/container/dist-win.sh`, the `test_profhot.py` file + the two `s_prof_last_ra`/`ps3_sc_usleep0` sentinels from `docker/scripts/patchstack-lib.sh`, the patch file, this row/section. No relift; no knob.
- **Review state:** reviewed by an independent NSSub+ session (2026-12-19, `.tmp/n7/review-looplat/VERDICT.md`): runtime change **correct**, verdict CONDITIONAL on one blocking test defect (`tools/test_profhot.py` absolute wall-clock gate `ns_cached < 50.0`, load-flaky under 12 CPU hogs). Fixed: timing is informational only (best-of-3 print, no assertion; correctness checks unchanged) and verified 10x under 12 CPU hogs. Nits fixed: `ps3_sc_usleep0` takes full 64-bit `r3` (`ctx->gpr[3]`, no 32-bit truncation), table-size/steps wording (4 MiB, <= 18 steps), this review line.
- **Evidence level:** code-read + host unit test + fixture microbench; `make patch-check`/`ci-tests` PASS, Windows xwin syntax check. NOT run on Windows/RTX or a game run; the real in-game gain (ns per syscall/HLE call on the owner PC) is unmeasured.
## ps3recomp-lbp-snaprel2 (patch 49; snapshot pool sizing, bounded copies, reuse, per-snapshot cost)

- **Files:** `docker/patches/ps3recomp-lbp-snaprel2.patch` (`libs/video/rsx_draw_engine.c`, `libs/video/rsx_draw_engine.h`, `libs/video/rsx_vulkan_backend.c`, `CMakeLists.txt`, `libs/video/tests/test_vk_snap_stream.c`, new `libs/video/tests/test_vk_snap_workload.c`). Applied last, after 46 `snaprelease`, 47 `lift86`, 50 `rsxbind`, 52 `vblankbeat`, 53 `profhot`, 51 `pmnative` (slot 49; merged tree final order 46 -> 47 -> 50 -> 52 -> 53 -> 51 -> 49). Patch 49 touches only `libs/video` + `CMakeLists.txt`, so it applies unchanged after 51 (SPU files) with no regeneration.
- **Problem (measured, `.tmp/n7/logs/report.md` §4 + owner log `logs/errors-10114332-6552.log` ultra phase seconds 137-152):** patch 46 cut `VK_FL_DESTROY` flushes (189 -> 12/s) and raised batch size (22 -> 70 draws) but ultra stayed at 9.7 fps: 569 colour snapshots/s (~57 per ~10 fps frame) against patch-46 defaults POOL=4 / RETIRE=16 / 96 MB produced 340 new 3.7 MB images/s and 36 forced waits/s (ticker drain 997 ms/s, `[DRAW] b_other` 591 ms/s).
- **Knobs:**
  - `PS3RECOMP_VK_SNAP_POOL` / `PS3RECOMP_VK_SNAP_RETIRE` — unset now means **adaptive** sizing (VK_SNAP_FREE_MAX/VK_SNAP_RET_MAX 256 entries, byte cap is the only bound) so the pool grows on demand to the in-flight working set; an explicit value keeps the fixed-count behaviour (0 disables recycling).
  - `PS3RECOMP_VK_SNAP_POOL_MB` — default **256 MB**, capped at ~1/16 of device-local VRAM for discrete GPUs and **1/32** on unified memory (integrated GPU / CPU device type or a device-local heap exposing HOST_VISIBLE memory: a 4 GB UMA device defaults to 128 MB rather than 256 MB), queried from `VkPhysicalDeviceMemoryProperties` heaps, 8 MB floor; explicit value overrides. `[SNAP] poolmbcap` prints the effective cap, `vramcapmb` the queried budget and `umamode` whether the unified-memory rule applied. The cap covers free+retire images only; the one live snapshot per surface (`s->feedback`, depth `snapshot`/`argb_snap`) is outside the pool accounting and `peakmb` (bounded by surface count), and idle shrink evicts the free list only.
  - `PS3RECOMP_VK_SNAP_IDLE_FRAMES` — default **30** presented frames without any snapshot request before the free list is evicted (`shrunk=` counts evictions); 0 disables shrinking.
  - `PS3RECOMP_SNAP_PARTIAL` (engine, default ON; `=0` disables bounded copies) — backend seam `color_snapshot_rect(user, surface, x, y, w, h)` (optional; other backends keep full `color_snapshot`). Certificate per pipeline: every sampling instruction of the own-target unit must be a plain unconditional `TEX` reading an interpolated TCk directly (identity xy swizzle, no negate/abs/sat), and the vertex program's last writer of `o[7+k]` must be an unconditional unsaturated unnegated `MOV` of an input attribute with no flow control anywhere. Sampled texel rect = bounding box over all fetched vertices of those attribute components (interpolation stays in the vertex convex hull), scaled by the unnorm dimension if `RSX_TEX_FMT_UNNORM`, expanded by 1 texel for nearest/bilinear footprint, clamped for wrap modes that clamp to the edge; repeat/mirror/border whose footprint crosses the image edge, TXP/TXB/TXL/TXD, shadow/cube units, temps or any other shader/VP shape keep the **full copy**. The snapshot image stays full-extent (sampler coordinates unchanged); only `VkImageCopy` rect and byte count shrink. Strictly safer than a scissor-based bound: sampling is not limited by scissor.
  - `PS3RECOMP_SNAP_REUSE` (engine, default ON; `=0` still counts candidates, hits stay 0) — colour targets carry `feedback_serial` (the target write serial the snapshot represents) and the copied rect (`feedback_full`/rx/ry/rw/rh). A snapshot request reuses `s->feedback` only when `feedback_serial == color_serial` and the proven needed rect is inside the copied rect (or the old snapshot is full). `sn_reuse_candidates`/`sn_reuse_hits` count requests whose serial was unchanged / actually reused, whether or not the knob is on.
- **All colour-target writers (one helper `eng_surface_wrote`):** draws (`rs.color_mask != 0`; a zero-mask or depth-only draw writes no colour, MRT targets take target A's mask), colour clears (every target in the set), 2D guest->surface uploads via `rsx_draw_engine_guest_wrote` -> `color_target_write` (cellGcmSys NV3089/NV3062 path), and target creation/recreation in `eng_surface_get` (resize/format switch/seed from guest memory). Depth writes use `eng_zdepth_wrote` (not a colour writer); NV308A inline writes and NV0039 m2f write guest memory and only reach a surface through `rsx_draw_engine_guest_wrote`; no colour resolve/blit callback exists on the engine path; the backend writes colour only through these engine entry points.
- **Per-snapshot cost (patch 49):** cut views of a snapshot image now survive pooling/recycle (same format/extent by the pool key; key/reap cache clear ordering unchanged) so recycled snapshots do not recreate a `VkImageView` per frame (`viewhits=` counts reused views); colour-copy source-read + destination-transition barriers are merged into one `vkCmdPipelineBarrier` (post-copy barrier kept); `[STATS]` reports window `snus` (mean CPU us per colour snapshot request: new/recycled dest + pending record) and `[SNAP]` whole-run `cpu_us`, `sncopykb`/`snfullkb` (partial vs counterfactual full bytes), `poolmode`/`retiremode` (1 adaptive, 0 explicit), `idlemax`, `viewhits`, `shrunk`.
- **Tests:** extended `vk_snap_stream` (phase 10: clamp+linear partial-copy draws with neighbour samples and TC subrange, repeat-wrap interior partial, repeat-wrap full-range fallback, non-provable temp-TEX shader fallback, colour-mask-0 reuse pairs, NV3089 guest-wrote serial case; default runs assert `forced_wait=0`, `partial>0`, `full>0`, `reuse_cand/hit>0`, `copykb<fullkb`; variants `REUSE=0` and `PARTIAL=0` must render bit-identical to default and report `reuse_hits=0`/`partial=0`; fixed-count variants RETIRE=64/2, POOL=0, POOL_MB=1, BATCH=0 kept). New `vk_snap_workload` ctest: 60 own-target snapshots/frame at 1280x720 over 6 frames + one submit/wait per frame, old patch-46 defaults vs adaptive defaults vs idle shrink; asserts adaptive `forced_wait=0`, `new` <= one frame working set + 4, recycled, peak in `[100, cap+3.8]` MB, old has forced waits and more allocations, identical display hash/centre, idle shrink > 0.
- **Measured (lavapipe, 60 snapshots/frame x 6 frames + 3 idle frames at 1280x720; `vk_snap_workload` counters):**
  - old patch-46 defaults (`POOL=4 RETIRE=16 POOL_MB=96`): `new=268 recycled=92 deferred=360 forced_wait=18` `peakmb=56.2/96`, `viewhits=92`, `cpu_us=3.66-3.85` (mean CPU us per colour snapshot request), wall 652-716 ms.
  - patch-49 adaptive defaults: `new=61` (one frame's 60-image working set + 1), `recycled=299`, `forced_wait=0`, `peakmb=210.9/256`, `evicted=60`, `viewhits=299` (all recycled images reuse their cut view), `cpu_us=1.24-1.29` (2.9x lower), wall 439-603 ms; idle run `shrunk=60` (free list emptied after 2 snapshot-free presented frames). Identical display hash/centre old vs adapt vs idle.
  - `vk_snap_stream` (158 draws): default ON `new=79 recycled=58 deferred=137 forced_wait=0 evicted=71 peak=13.70/256 bad=0`; partial copies 10 of 134 colour snapshots (`sncopykb=18007` vs counterfactual `snfullkb=18477`); reuse `candidates=4 hits=4` (the colour-mask-0 pairs + none after NV3089 upload); view reuse hits 62. DEFER=0: `new=137 deferred=0 waits=183 fl_d=121`. Variants `REUSE=0` (`cand=4 hit=0`) and `PARTIAL=0` (`part=0 full=134`) have bit-identical display/mid/centre hashes; `RETIRE=2` `fw=58`, `POOL=0 rec=0`, `POOL_MB=1 ev=64 peak=3.70/1.0`, `BATCH=0` all identical hashes; all invariants `bad_open/bad_cache/bad_reuse/bad_key/bad_double=0`, `live=pool=retire=0`. Host llvmpipe 22.1.8 counters agree (display hash differs only because of lavapipe LLVM version; goldens recorded in the container's llvmpipe LLVM 20.1.2).
  - Per-snapshot CPU measured by the backend timer wraps `vk_eng_color_snapshot(_impl)` only (pool lookup or image create + pending push + batch pass close + copy/barrier record); **reused** requests (served in the engine without a backend call), release/retire, `surface_view` and the draw's descriptor update sit outside it (release/retire is counted separately as `deferred`; cut views are kept across recycle, capped at 4 per image, and pooled views are evicted on object-table pressure with `[SNAP] objfail=0 viewevict=` reported).
  - Goal (4) reuse-candidate count on the real ultra phase: the v22 owner logs carry only aggregate per-second `sn=`/`snnew` counters, no per-draw draw/mask trace, so the avoidable fraction cannot be reconstructed from them. `[STATS]` now prints `snrcand=`/`snrhit=` and `[SNAP]` prints `sn_reuse_candidates=`/`sn_reuse_hits=` for the next owner run; upper bound is the full 569 snapshots/s if every own-target draw followed a no-write draw, the lavapipe stream's observed rate is 4/137 (~3%, only the colour-mask-0 pairs), and the ultra blurb's 57 snapshots per ~439-draw frame suggests most feedback draws also write the target (so reuse alone is not expected to remove the snapshot load; pool sizing + bounded copies are the main wins).
- **Mutation matrix (rebuilt backend/engine in lbp1:linux-vk, all caught by committed ctests):**
  - M1 drop `eng_surface_wrote(slot)` after `color_target_write` (NV3089 guest->surface writer): `vk_snap_stream` FAIL `noreuse: result differs from defer0_fast0` (the `PS3RECOMP_SNAP_REUSE=0` equivalence variant; default run reused the stale pre-upload snapshot).
  - M2 drop the draw's `eng_surfaces_wrote` bump: `vk_snap_stream` FAIL (snapshot count/deferred/reuse mismatches, noreuse/nopartial hashes differ) + `vk_snap_workload` FAIL.
  - M3 remove the 1-texel sampler-footprint margin in `eng_snapshot_cert_rect`: `vk_snap_stream` FAIL, display+mid hashes differ (bilinear neighbour texels outside the copied rect).
  - M4 ignore non-clamping wrap modes (always clamp the UV range): `vk_snap_stream` FAIL, display+mid hashes differ (the repeat-wrap negative-UV case samples the far right edge).
  - M5 revert adaptive pool/retire defaults to 4/16: `vk_snap_stream` FAIL `forced_wait=5`; `vk_snap_workload` FAIL `forced_wait=18`, `new=268`, `peak=56.2 MB`.
  - M6 drop cut views at retire (patch-46 behaviour): `vk_snap_workload` FAIL `viewhits=0 recycled=299`.
  - Round-2 committed guard `vk_snap_cert` (29 cases x default-vs-all-off children, exact `sn_partial/sn_full/sn_reuse_candidates/sn_reuse_hits` counters, copied-KB minimums, bit-identical target hashes): B1a drop UNNORM `1/w,1/h` scale -> FAIL `unnorm_clamp sncopykb=0 < 1.5 KB`; B1b ignore FP swizzle/negate/abs -> FAIL `fp_swizzle_yx/fp_neg/fp_abs` counters; B1c accept TXP as direct TC -> FAIL `fp_txp`; B1d ignore VP neg/abs/saturate/condition-code and force source swizzle 0,1 -> FAIL `vp_neg/vp_abs/vp_sat/vp_cond` + `vp_swizzle_zw sncopykb=2 < 4 KB`; B2a mirror treated as clamp -> FAIL `mirror_outside`; B2b border treated as clamp -> FAIL `border_outside`; B3 drop colour-clear serial bump -> FAIL `reuse_after_clear` hash + counters (`part=0 full=1 cand=1 hit=1`); B4 drop copied-rect coverage check -> FAIL `reuse_chain` counters + copy KB (`part=1 hit=1`). All eight rebuilt in `lbp1:linux-vk` against the committed ctests. Also guarded: TXB/TXL fallback, conditional TEX, temp-source TEX, TC1/TC7 mapping, two-writer VP last-writer, two-unit union, TC0 z/w swizzle (sound partial), default clamp wrap outside [0,1], mirror/border interior partial, reuse-subset positive, colour-mask-0/hit reuse, fixed-extent `view_cap` (view cap eviction), 64 distinct extents with `PS3RECOMP_VK_TEST_OBJ_LIMIT=96` (no `objfail`, stale pool eviction, hashes equal). TXD itself is not emitted by the RSX fragment decompiler (its pipeline has no sample), so TXD cannot be exercised through a snapshot; the certificate still rejects the TXD opcode.
  - Honest residuals: the VP certificate only covers the single-MOV-output shape (LBP's more complex vertex programs fall back to full copies by design); the `[SNAP] cpu_us` timer does not include release/retire or descriptor update; the idle shrink is keyed on presented frames (`vk_eng_present`), so a runner that never calls present does not shrink; no real-GPU/NVIDIA measurement.
- **Lift hash / Vulkan-only:** not in `PATCH_HASH`, in `VK_PATCH_HASH`; no relift.
- **Rollback:** `PS3RECOMP_SNAP_REUSE=0`, `PS3RECOMP_SNAP_PARTIAL=0`, `PS3RECOMP_VK_SNAP_POOL=4 PS3RECOMP_VK_SNAP_RETIRE=16 PS3RECOMP_VK_SNAP_POOL_MB=96` restore patch-46 numbers at runtime; full rollback removes the patch, slot 49 apply line/preflight/VK_PATCH_HASH entry, sentinels, `vk_snap_workload` from `linux-vk-patched.sh`, this row/section.
- **Round 3 (rebased on patch 50 `rsxbind`; merged main `fa005c1` = 47+50+52+53; final order 46 -> 47 -> 50 -> 52 -> 53 -> 49):** patch 49 regenerated against the patched tree including 50. Semantic overlaps resolved: (1) **bind memo vs snapshot reuse**: patch 50's bind-textures memo still excludes any draw with an own-target feedback unit (`excluded = 1`, never inserted in `g.bind_memo`), so a `PS3RECOMP_SNAP_REUSE` hit is decided fresh every draw from `feedback_serial == color_serial` and the copied-rect coverage check and is never hidden by or stored in the bind memo; snapshot replacement bumps `g.surf_gen` as patch 50 did, guest->surface writes bump both `eng_surface_wrote` and `g.surf_gen`, colour sets bump `zd_gen` only when a zeta shares the address; `eng_surface_get` keeps both the feedback-serial reset and `surf_gen++`. (2) **pipeline memo vs certificate**: `eng_pipeline_get` now takes `u32* out_pipe_idx`; patch 50's pipeline memo carries `pipe_idx` (stored, returned on hits, compared under `MEMO_VERIFY`), and the certificate is computed in `eng_pipeline_get_impl` before `eng_pipeline_insert` / `g.n_pipelines++`, so memo hits return the right `g.pipelines[]` index for `eng_snapshot_cert_rect`. (3) **pool/release invariants**: patch 50's single-owner depth destination release (engine releases the replaced `z->surface`/`z->argb_snap`; backend must not) is preserved unchanged; patch 49's deferred/recycle ownership for colour+argb destinations is unchanged (`bad_double` guard still 0). (4) **stats lines**: patch 49's fields are appended after patch 50's on `[STATS]` (`snpart/snfullp/snrcand/snrhit/sncopykb/snus` after `dargb..merr`) and on `[SNAP]`; patch 50's fields untouched. Tests on merged branch: `make linux-vk-patched` 25/25 (22 patch-50 set + `vk_snap_workload` + `vk_snap_cert`), `MEMO_VERIFY=1`, `PARTIAL=0 REUSE=0` and `MEMO_VERIFY=1 + PARTIAL=0 REUSE=0` VK ctest runs pass with 0 `MEMO VERIFY FAIL` lines; all 14 mutations (M1-M6 + B1a-d/B2a-b/B3/B4) rebuilt against merged tree still fail committed ctests.
- **Evidence level:** lavapipe ctest + workload counters below; no NVIDIA/RTX run; the snapshot-reuse hit count on the real ultra phase needs the owner's next `[STATS] snrcand/snrhit` log (the v22 logs have no per-draw serial trace, so the kill rate of goal (4) could only be estimated by instrumentation, added as `sn_reuse_candidates`/`sn_reuse_hits`).

## ps3recomp-lbp-pmnative (patch 51; opt-in native SPU replacements for jobmod a091 functions 0x6940/0xA9E0/0x88D8, `PS3_PM_NATIVE`)

- **Files:** `docker/patches/ps3recomp-lbp-pmnative.patch` adds
  `runtime/spu/spu_pm_native.c` and `runtime/spu/spu_pm_native.h`, host tests
  `runtime/spu/tests/test_spu_pm_native.c`,
  `runtime/spu/tests/test_spu_pm_native_lifted.c`,
  `runtime/spu/tests/test_spu_pm_native_a9e0_lifted.c`,
  `runtime/spu/tests/test_spu_pm_native_88d8_lifted.c` and
  `tools/test_spu_pm_native.py`, and edits `runtime/spu/spu_context.h`
  (dispatch filter declaration + `SPU_DRAIN` hook), `runtime/spu/spu_channels.c`
  (`spu_register_function` binding hook + `spu_indirect_branch` filter),
  `runtime/spu/spu_dispatch_mt.c`, `runtime/spu/spu_drain.c`,
  `runtime/spu/spu_interp.c` (`spu_dispatch`), the fixed source lists of the
  existing synthetic SPU tool tests (`tools/test_spu_{chan,fast,fmod_lift,
  context_registries,machine_status,sdcrz,interpreter_handoff,interp_fast,
  program_pipeline,spurs_scheduler}.py`, `runtime/spu/tests/spu_interp_selftest.c`,
  `runtime/spu/tests/test_spu_interpreter_ilh.c`,
  `tests/test_spu_fnms_zero_extended.c`, `tests/bench/spu/run_spu_bench.sh`) to
  link/define the inert dispatch-filter hooks, and adds the rollback LS-write
  allowlist entry in `tools/test_spu_ls_writers.py`. Applied last to ps3recomp (all
  backends; merged order `... 46 -> 47 -> 50 -> 52 -> 53 -> 51`), no
  lifter/lifted-output/build-flag change.
- **Knobs:**
  - `PS3_PM_NATIVE=1` — default **OFF** (unset/0 = hooks inert; the filter
    compares a NULL target slot and returns the lifted function). Enables the
    native overrides once the module registration binds the lifted pointer.
  - `PS3_PM_NATIVE_VERIFY=N` — with `PS3_PM_NATIVE=1`, for the first N calls of
    each override run the lifted function on a shadow context + 256 KB LS copy,
    compare every GPR, pc, stop_code/status, LS and trampoline presence; on
    mismatch restore the lifted result (GPRs/pc/LS/trampoline) into the real
    context and disable that override permanently (`MISMATCH` + `DISABLED` log
    lines). Clean completion logs `verify OK ... calls=N mismatches=0`.
  Startup logs `[pmnative] PS3_PM_NATIVE=1 ...` and
  `[pmnative] armed image=229 entry=0x06940 hash=4c2ad788828c3818 ...`; a
  different module version/overlay logs `DISABLED ... module header or code
  hash mismatch` and keeps using the lifted function.
- **Overrides:** `jobmod_a091e6316980_eC798` (image 229, module header
  signature `43ee280242cf40824350610242dc5582`):
  - entry 0x6940, 352 code bytes 0x6940..0x6AA0, code hash `4c2ad788828c3818`;
  - entry 0xA9E0, 320 code bytes 0xA9E0..0xAB20, code hash `2af8e50df3d0d333`
    (16 `fa`, 4 `fm`, 8 `shufb`, sliding 64-byte block loop; its post-loop
    synchronous `brsl 0x4528` helper is resolved through `spu_lookup` with
    the dispatch residency order so the call bracket and `spu_drain_call` are
    reproduced exactly);
  - entry 0x88D8, 704 code bytes 0x88D8..0x8B98, code hash `f25ad9b57f15a10f`
    (32 self-`shufb`, 24 `rotqbyi`, 16 `shli`, 13 `fm`, 12 `fma/fms/fnms`,
    4 each `fa`/`fs`/`fcgt`/`selb`, 2 `cflts`/`cuflt`, 19 LS reads; loop-carried
    r31/r32/r33/r34; post-loop synchronous `brsl 0x4EA0` helper resolved via
    `spu_lookup`).
  The 6940 native
  kernel reproduces the exact loop and exit (`r16/r18/r19` 4-lane `ai`,
  `ceqi` r76 loop, all ~63 written scratch GPRs, the two exit LS stores, tail
  pc 0x6AD8/0x68C8/0x6AA0 via `spu_indirect_branch`). It deduplicates the 7
  sliding A loads (lifted loads 15), precomputes both `shufb` selector plans
  (2 pshufb + 2 OR each, bit-exact general/special selectors), and computes
  the 15 `fs` operations per iteration with SSE `subps` while MXCSR has
  round-toward-zero + FTZ + DAZ set (per-thread, saved/restored with compiler
  barriers); every lane whose x86 result is `>= FLT_MAX` (SPU extended
  exponent 255 / NaN / Inf / x86 RZ overflow clamp) goes to the exact integer
  reference `spu__fa_lane(x, y ^ 0x80000000)`, and negative-zero results are
  cleared to +0. A one-time circular-range alias guard falls back to the
  faithful plain-C helper loop whenever the 5 output slots could overlap the
  A/B read ranges (including LS wrap) so load/store ordering is preserved.
  The plain-C fallback is also the whole kernel on non-x86 / non-SSE4.1 builds
  (`SPU_NO_X86_FP_SIMD`). The A9E0 kernel uses the same MXCSR RZ+FTZ+DAZ
  single-instruction method for `fa` (`addps`) and `fm` (`mulps`) with exact
  `spu__fa_lane`/`spu__fm_lane` per-lane fallback and zero-sign clearing; its
  loop keeps the lifted load-then-store order (no alias guard needed, all loads
  precede the four end-of-iteration stores) and stores the complete final
  register set on its last iteration. The 88D8 kernel precomputes one
  self-`shufb` plan (`pshufb + OR`, 2 ops), pshufb rotate masks (`rotqbyi`),
  SSE `shli`/`mpyi`/`fcgt`/`selb` and calls the existing vector helpers for
  `cflts`/`cuflt`. `fma`/`fms`/`fnms` use the same RZ+FTZ+DAZ single-rounding
  method with `_mm_fmadd_ps` under a runtime-dispatched `target("avx,fma")`
  function (CPUID AVX/FMA + XCR0 OS check); on CPUs without FMA3 the exact
  plain-C lifted-order fallback runs. The FMA fast path was verified bit-exact
  against `spu__fma_lane` on 120,432,000 lane checks (0 mismatches).
- **Code-signature guard:** resolve matches the lifted function pointer bound
  at `spu_register_function` for one of the three (image 229, entry) pairs,
  then verifies `memcmp(ctx->ls + 0x4000, module_sig, 16)` and the FNV-1a
  4-chain hash over that function's LS code bytes (352 at 0x6940, 320 at
  0xA9E0, 704 at 0x88D8). Any mismatch returns the lifted function and disables
  that override permanently.
- **Verification (host, measured on Ryzen 5 5500, clang 22):**
  - Kernel/fs differential: `fs_rz` vs `spu__fa_lane` 134,745,600 lane checks
    (exhaustive special pairs: zeros/denormals/exp255/NaN/Inf/FLT_MAX/
    cancellation + 30M structured/random vectors): 0 mismatches.
  - Real lifted function 0x6940 vs native: 2,000,000 random + structured
    LS/register states (normal floats, random bits, zeros/denormals/extended
    exp255, cancellation pairs, random/special shufb selectors, overlapping
    aliases, LS wrap, 1-12 loop iterations): 0 mismatches on all 128 GPRs, pc,
    LS windows, MXCSR restore and trampoline presence (also 500k states through
    `tools/test_spu_pm_native.py` with `LBP_JOBMOD_LIFTED_DIR` set, plus
    synthetic SSE4.1 and fallback builds: 20/20 checks PASS).
  - A9E0 kernel/fa/fm differential: direct 164,608,000 lane checks
    (exhaustive special pairs + 20M random/structured vectors) vs
    `spu__fa_lane`/`spu__fm_lane`: 0 mismatches; real lifted A9E0 vs native
    500k random+structured states (1-5 loop iterations): 0 mismatches.
  - 88D8 kernel/fma differential: direct FMA3 `pm_fma_rz` 120,432,000 lane
    checks (all specials, random bits, zeros/denormals/exp255/FLT_MAX,
    near-cancellation, fma/fms/fnms) vs `spu__fma_lane`: 0 mismatches;
    synthetic FMA-vs-fallback 20k states and real lifted 88D8 vs native 250k
    random+structured states (1-3 loop iterations, special shufb selectors,
    edge address windows): 0 mismatches.
  - Microbench (lifted flags `-O2 -msse4.1 -DSPU_LS_NO_PROBES
    -fno-strict-aliasing -fwrapv -ffp-contract=off`, min of 5 runs, reset
    subtracted, realistic normal-float LS, repeated runs on a quiet and a
    loaded host): 6940 (6 inner iterations/call) lifted 562-577 ns/call ->
    native 146-169 ns/call = **3.4-3.9x**; A9E0 (64 iterations/call realistic
    reset) lifted ~9.3 us/call -> native ~3.4 us/call = **2.3-2.7x**; 88D8
    (33 iterations/call realistic reset) lifted ~9.0-13.8 us/call -> native
    ~2.8-4.5 us/call = **3.1-3.3x** (all target >= 1.8x; lowest observed
    ratio any run was 2.29x).. Non-FP 6940 remainder ~84 ns/call; the 15 fs/iter cost dropped
    from ~70 ns/iter to ~10 ns/iter via the RZ+FTZ+DAZ `subps` fast path.
  - Expected heavy-phase saving [G]: in the n5/v18 heavy log 6940 is 26.0%,
    A9E0 22.9% and 88D8 16.1% of active PM time (138 PM runs/frame at
    ~0.590 ms avg = ~81 ms work/frame at achieved concurrency ~1.7 -> ~48 ms
    frame). Cutting them ~3.8x / ~2.5x / ~3.2x removes
    26.0%*(1-1/3.8)=19.2%, 22.9%*(1-1/2.5)=13.7% and
    16.1%*(1-1/3.2)=11.1% = ~44% of active PM work -> work/frame ~45 ms,
    frame ~27 ms at unchanged concurrency (~37 fps from 21.6; the achieved
    concurrency and the RSX ticker then become the ceilings). The older
    0.741 ms log scales similarly (85.6 ms -> ~48 ms work/frame). Owner A/B
    is the real measurement (knob default OFF; all three overrides active).
- **How to disable / roll back:** leave `PS3_PM_NATIVE` unset/0 (hooks inert,
  zero targets). Full rollback: remove the `apply_patch` line and preflight
  entry from `docker/scripts/container/dist-win.sh`, the file/sentinel markers
  from `docker/scripts/patchstack-lib.sh`, the patch file, this row/section;
  the fixture list edits live in the patch itself and revert with it.
- **Order / hashes:** runtime + host tests only, all backends; no lifter,
  lifted-output or compile-flag change -> NOT in `PATCH_HASH` or
  `VK_PATCH_HASH`, no relift. Applied last to ps3recomp after 47 lift86 /
  50 rsxbind (Vulkan) / 52 vblankbeat / 53 profhot; its edits to
  `spu_channels.c`/`spu_context.h`/`spu_drain.c`/`spu_interp.c` are small
  hook lines generated against the merged stack (slot 51).
- **Review round-1 fixes (B1-B4, follow-up commit):**
  - **B1 verify race:** `spu_pm_verify_native()` now finds its entry by verify
    thunk ignoring `disabled`; if the entry was disabled between resolve and
    the verify call it executes the entry's lifted function (never skips the
    guest call). Budget-exhausted / pending-interrupt / alloc-failure paths also
    re-check `disabled` and serve lifted when disabled. Deterministic test:
    resolve returns verify thunk, `spu_pm_native_test_disable(999,0x1234)`,
    call thunk -> lifted ran (native 0). Test seam
    `spu_pm_native_test_disable`; synthetic `verify` pass.
  - **B2 helper resolution:** A9E0's 0x4528 and 88D8's 0x4EA0 helpers are
    registered descriptors keyed by `(module 16-byte signature, address)` with
    the same LS-header + code-hash guard as the kernels (hashes
    0x4528/len 0x18/`5e10fb33681c0cd1`, 0x4EA0/len 0x30/`6b7753bbfe0e2797`);
    `spu_pm_lookup_helper()` scans only these descriptors (never
    residency/wildcards). Registration binds only image 229's own helper
    (`spu_pm_native_on_register`); a different image's registration is ignored.
    On any miss/mismatch the kernel wrapper runs the entry's lifted function
    for the WHOLE call (`spu_pm_run_lifted`), never partially. Tests: synthetic
    A9E0/88D8 helper unresolved, helper code-byte mismatch, module-header
    mismatch -> lifted stub ran once, helper 0 times, no partial native state;
    helper-code-hash function fixed to round-robin tail 8-byte words consistently
    for 24/48-byte helpers; image-998 binding ignored / image-229 binds test in
    `on` pass; real lifted harnesses include generated module header/helper bytes
    and bind helpers via `spu_pm_native_test_add_helper`.
  - **B3 shadow side effects:** verify shadow clears `int_enable`, `event_mask`,
    `irq_frame`, `drain_ret_pc` before running lifted (interrupt/event handler
    dispatch and stale host-frame resume are inert). If the real context has a
    pending interrupt (`int_enable && (event_status & event_mask)`), the verify
    thunk skips shadow verification for that call and runs native once (no
    budget consumed, no double handler effects). Tests: shadow lifted sees
    `int_enable==0` while real native sees 1 (drain probe records 0 then 1);
    pending interrupt -> lifted shadow 0 calls, native 1 call, one drain probe
    with `int_enable==1`, budget remains armed.
  - **B4 CRLF:** `spu_drain.c` restored from original bytes; patch is now
    `1 addition, 0 deletions` (single `fn = spu_pm_native_filter(ctx, fn);`
    line, original CRLF/LF endings kept).
  - **Merged / re-verified after `main` fa005c1 (patches 47/50/52/53):** resolved
    union wiring/docs order `46 -> 47 -> 50 -> 52 -> 53 -> 51`; added
    `runtime/spu/spu_pm_native.c` to main's `tools/test_fmod_lift_steady.py`
    runtime list (it compiles spu_drain.c). Gates: patch-check PASS; ci-tests
    **90 pass / 0 fail / 4 skip (94)**; fmod-gate-test **107 checks, 0 fail**;
    linux-vk-patched **ctest 23/23**; tool test 20/20 with real lifted
    differentials **2,000,000 / 500,000 / 250,000** states (6940/A9E0/88D8, 0
    mismatches; low/high microbench **3.38x / 2.77x / 3.13x** in that run,
    repeated 3.1-3.9x / 2.3-2.7x / 3.1-3.3x overall). Mutation tests (scratch):
    6940 add80 80->81, shufb b3 3->2, 88D8 FMA RZ bit cleared, 88D8 selb mask
    inverted, plus B1 disabled-check removal, B2 helper-hash check removal and
    B3 shadow `int_enable=0` removal: **all 7 caught (rc=1)** by the committed
    suite. Windows clang-cl `/Zs` on touched runtime/test files rc=0; bash -n
    and py_compile OK.
- **Evidence level:** kernel bit-exactness + 3.8-3.9x microbench measured on
  host (not yet measured on the owner's Windows/RTX machine or in a game
  frame; per-frame saving is an extrapolation from the logged 26% share).
  Guard cost measured by reviewer: 14.3/12.5/25.5 ns per call for 352/320/704
  byte function hashes plus ~2 ns header compare (we said ~10 ns; ~6-12% of
  6940 native time).

## Windows launcher (`docker/dist-win/Launcher.bat`)

Since 2026-12-23 (owner request) the Windows package ships **one** launcher,
`Launcher.bat`, replacing the earlier `LittleBigRecomp.bat` baseline and the
`LittleBigRecomp-FAST.bat` / `LittleBigRecomp-EXPERIMENTAL.bat` wrappers. Its
defaults are the former EXPERIMENTAL set (which already included every FAST
knob): FMOD lift + verify/reverify, Vulkan batch fast path, SPURS arg9, precise
sleep, GPU time, draw phases, PM native + verify, FMOD kernels, texture defer +
async present, audio stretch, FMOD gate copy, sample mask, 30 fps cap +
`PS3_VBLANK_HZ=60`, present-once, ImGui overlay, `PS3_GPROF_TOP=64`, plus the
baseline diagnostics/knobs. Every variable is set with `if not defined`, so
`set NAME=0` (or another value) before launching overrides it. It prints a
`[launcher] knobs: "..."` banner and writes that line as the first line of
`logs\errors-*.log` in the default quiet mode; a log holding only the
`[launcher]` line is deleted and reported as no diagnostics, exactly like the
old empty baseline log. The single launcher keeps the path/junction setup,
EBOOT SHA-256 check, logging switch `LBP_LOG=0|1`, and exit-code propagation.
`docker/scripts/container/dist-win.sh` copies `docker/dist-win/Launcher.bat` to
`<pkg>/Launcher.bat` (Vulkan post-processing and CRLF check updated);
`docker/scripts/pkg.sh` verifies `Launcher.bat` in the package; the package ships only `LittleBigRecomp.exe` and `Launcher.bat` (no README-WIN.txt or EBOOT.elf.sha256; the expected EBOOT SHA-256 is hard-coded in `Launcher.bat`);
`tools/test_launchers.py` checks the merged launcher, knob values, guards,
cmd syntax, log wiring, README and packaging references. `README-WIN.txt`
documents the single launcher and all knobs. Rollback: restore the three old
`.bat` files and revert the packaging/doc/test references.

## ps3recomp-lbp-lift86 (patch 47; FMOD plugin lift multi-GET registration, exact-range invalidation + stale drop, self-check status normalization)

- **Files:** `docker/patches/ps3recomp-lbp-lift86.patch` (`runtime/spu/spu_context.h`, `runtime/spu/spu_fmod_lift.c`, `runtime/spu/spu_dma.h`), repo test `tools/test_fmod_lift_steady.py` + `tools/fmod_steady_test.c`, `tools/fmod_gate_test.c` extensions, wiring `docker/scripts/container/dist-win.sh` (slot 47 preflight + apply after 46), sentinels in `docker/scripts/patchstack-lib.sh`, this row/section. Applied last on main after 46 `snaprelease`, all backends. Runtime/test only: no lifter/lifted-output/compile-flag change, NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **Problem (owner v22 logs, `.tmp/n7/logs/report.md`):** lift ON made audio worse: heavy mixer block rate 144.7/s (lift OFF) -> 83.8 EXPERIMENTAL / 67.2 FAST of 187.5 needed.
  1. Image 69 (`spu_0005`, ADPCM decoder, 65-72% of the img=4 thread) was NEVER registered: `code_size 0x6430` exceeds one MFC DMA (`MFC_MAX_DMA_SIZE 0x4000`), and the old `spu_fmod_note_get()` required ONE GET with `size >= code_size`. Its interpreted loop then cost ~50 ns/step with lift ON vs ~9.9 ns/step OFF.
  2. That interpreted slowdown was the stale image-70 instance (`spu_0006` code [0x2A580,0x2CF60) registered at LS 0x2A580 then gate-mismatching, lines "byte mismatch, interpreter keeps it") overlapping image 69's LS data/code region: the 4 KiB page-mask invalidation bumped `ctx->fmod_ls_gen` + global `g_spu_lifted_gen` on every interpreted store in a shared page, invalidating the negative rejoin cache and forcing a `spu_lifted_lookup` per step (and a full-segment rehash when the PC fell in the stale instance's range).
  3. Image 86 (`spu_0022`) entry 0x252F8 self-check MISMATCH `ls@0x27035` (6 bytes, table write at base+0x1EB0) was a shadow-skip: the reference interpreter normalizes `ctx->status = RUNNING` on entry, but the shadow copy preserved the caller's non-RUNNING status, so `spu_fmod_shadow_drain()` returned immediately on `status != RUNNING` and never ran the trampoline target (0x25300, func 0x180) that performs the table write.
- **What changes:**
  1. `spu_context.h`: `spu_fmod_partial` + `SPU_FMOD_PARTIAL_MAX 4`, `SPU_FMOD_PARTIAL_BITS 2048` (16-byte granules, 32 KiB max code), embedded `fmod_partial[]` per context.
  2. `spu_fmod_lift.c`:
     - `fmod_partial_reset_range()` (drop a tracker whose candidate segment [code_start, code_start+code_size) overlaps any LS write), `fmod_partial_mark()`, `fmod_partial_try_complete()` (all granules covered -> verify `spu_fmod_signature_fp` AND `spu_workload_fingerprint` == plugin gate -> `register_instance()`; mismatch clears the tracker). `spu_fmod_note_get()`: first the existing full single-GET match path; otherwise extend aligned GETs inside existing trackers (accepting extension past the segment end, clipped), reset overlapping non-continuation trackers, or open a tracker when a GET starting at the segment start has >= min(256, code_size) bytes and its signature matches a unique registered plugin (partial GET size < code_size, 16-byte aligned), then `fmod_update_range()` so direct-store hooks see the range. `register_instance()` clears overlapping partial trackers.
     - `fmod_invalidate_instances()` exact-range check per instance (`[code_start, code_start+code_size)`), skipping `state == 2`, one `ctx->fmod_ls_gen` + `spu_lifted_bump()` per overlapping write; `fmod_invalidate_range()` = instances + `fmod_partial_reset_range()`; `eval_gate()` drops instances on cached/fresh mismatch (`fmod_drop_instance()` -> clears slot, recomputes page/inst masks, bumps `g_spu_lifted_gen`); STALE instances can only be re-registered by a fresh matching GET. Existing `fmod_page_mask`/`fmod_pages_mask()` are left computed for compatibility but no longer used for invalidation.
     - `verify_entry()` sets `shadow->status = SPU_STATUS_RUNNING` immediately before the shadow lifted run (matching the reference interpreter's entry normalization).
  3. `spu_dma.h`: the plain GET copy no longer calls the direct-store `spu_fmod_ls_dirty()` hook (which would reset partial trackers on every continuation GET); `spu_fmod_note_get()` handles GET gate invalidation + tracker extend/reset. Non-GET writers (direct stores, PUTs, atomics, workload/policy writers) still call `spu_fmod_ls_dirty()` -> `fmod_invalidate_range()` and reset partial trackers.
- **Evidence:**
  - Image 86: host harness `verify86` with the owner log's exact pre-register state (base 0x25180, entry 0x252F8, r0=0x17D00, r1=0x3FE60, r3=0x27020, ...) reproduces the exact MISMATCH/DUMP (`ls@0x27035`, 6 bytes `02 53 40` / `02 55 98`) for pre-status 0 and 8; after the fix `verified=1, mismatch=0` for status 0/1/4/8. Also confirmed the panel build's exe is not the cause; the 6 bytes are the unexecuted trampoline target's table write.
  - Image 69: real recovered ELF `spu_0005` exec segment (0x6430 B) + generated lifted `spu_0005` source: GET 0x4000 at code_start 0x26330 -> no instance; GET 0x2430 at +0x4000 -> instance base 0x262B0 registered; `spu_fmod_resolve` at the owner-log entries 0x27440 / 0x28770 / 0x27FC0 returns non-NULL lifted functions (natural 0x1190/0x24C0/0x1D10; generated lift has all three, 677 funcs; image 70's 0x3F0 is also present in its 189-func table). The loader splits segments > `MFC_MAX_DMA_SIZE` (mixer DMA helper uses 16384-byte chunk cap; single-GET image 70 is 0x29E0).
  - Perf regression: `tools/test_fmod_lift_steady.py` (`tools/fmod_steady_test.c`, 6 synthetic plugins at owner bases, stale image 70, interpreted loop with 3 stores/11 insns): BEFORE (46-patch tree) in-range 2991 ns/step, 163,637 `g_spu_lifted_gen` bumps, 600,000 `spu_lifted_lookup` calls / 600k steps; out-of-range 25.3 ns/step same bumps/lookups. AFTER: 5.83 / 5.71 ns/step vs lift-OFF baseline 4.32 ns/step, 0 bumps, 11 lookups (warm-up only). Test exits 1 before the fix, 0 after.
  - Gate tests (host, 8 passes): 409 checks, 0 fail: unset 3, =0 3, =1 69, ONLY=65 15, MAX=1 73, CONFIRM=0 70, HEARTBEAT=5 69, VERIFY=1 107 (was 68 pre-47; first round 329, round-2 blocker-1 completion-gate negatives add 16 checks in each pass that reaches them). New checks fail on the pre-fix runtime tree.
  - Round-1 review blocker 1 (mutation coverage of the multi-GET completion gate): `tools/fmod_gate_test.c` 8d now also covers completed coverage with one corrupt byte outside the 256-byte signature (M1 completion signature+full-segment hash removal -> registers, test FAILS), wrong first-256 signature then correct tail (never registers), reverse chunk order (tail then head: safe interpreted, no false registration), overlapping duplicate chunk with different bytes, first chunk reloaded with different bytes, and mixed plugins (A head + B tail never registers A or B). Mutation M2 (hash computed over a wrong range) fails the positive multi-GET test; M3 (drop `fmod_partial_reset_range` on LS write) fails the reset test.
- **Production status asymmetry (advisory, documented not silently masked):** `verify_entry()` normalizes the shadow `status` to `RUNNING` exactly like the reference interpreter's entry (`spu_interp_run_until_budget`), so image 86 is fixed. Production `spu_fmod_dispatch()` still leaves the caller's `ctx->status` unchanged: contexts created by `spu_run_lifted_job_abi()` start at `SPU_STATUS_STOPPED` (0), so a real lifted plugin call can leave status 0 where the interpreter path leaves `RUNNING`. This is a pre-existing lifted-vs-interpreter side-effect difference; verification cannot observe it now because both sides start RUNNING. Checked host paths reachable after a lifted plugin returns: `spu_drain_call` / `SPU_DRAIN` trampoline loops, `spu_smc_microstep`, and `spu_run_with_halt` do not gate trampoline execution on `ctx->status`; the one `status & RUNNING` rejoin test (`spu_channels.c:2473`) runs after the interpreter itself sets RUNNING on entry. No observed functional divergence; production status normalization is deliberately left out of slot 47 (keeps the opt-in lift behavior and scope minimal).
- **Out-of-scope pre-existing item (A5):** the end-to-end harness found `spu_smc_microstep()`'s `bisl` / `brsl`/`brasl` link writes use `spu_splat_u32()` instead of `spu_link()` (preferred word only, other lanes zero). It is unrelated to slot 47 (microstep not enabled by it); worth a separate patch, not touched here.
  - Real-loader chunking shape (0x4000 + remainder, aligned, first chunk >= 256 B) is inferred from `MFC_MAX_DMA_SIZE` and the mixer's 16384-byte DMA chunk cap; all mismatches fall back safely to the interpreter (false negative). In-game `[FMODLIFT] spu_0005 image 69 loaded` line to confirm.
- **How to disable / roll back:** runtime has no new knob; the fixes are behavior corrections for the existing `PS3_FMOD_LIFT=1` opt-in (lift ships OFF in the baseline, FAST and EXPERIMENTAL launchers since 2026-12-19; opt in with `PS3_FMOD_LIFT=1`). Full rollback: remove the `apply_patch ... ps3recomp-lbp-lift86.patch` line + preflight entry from `docker/scripts/container/dist-win.sh`, the sentinels in `docker/scripts/patchstack-lib.sh` (`SPU_FMOD_PARTIAL_MAX`, `fmod_partial_reset_range`, `fmod_partial_try_complete`, `fmod_invalidate_instances`, `fmod_drop_instance`, `normalize`, the spu_dma.h marker, `shadow->status = SPU_STATUS_RUNNING`), the patch file, this row/section; also revert the related changes in `tools/fmod_gate_test.c` / delete `tools/test_fmod_lift_steady.py` + `tools/fmod_steady_test.c`. No relift required; no hunk overlap with earlier slots except disjoint regions of `spu_fmod_lift.c`/`spu_context.h` (last edited by 39/34).
- **Review state:** round-1 CONDITIONAL (1 blocker: completion-gate negative tests; advisories A1/A2 docs, A5 out of scope). Block-1 tests added in round-2; awaiting re-review.

## ps3recomp-lbp-rsxbind (patch 50; GPU depth sampling extension + engine memoisation)

- **Files:** `docker/patches/ps3recomp-lbp-rsxbind.patch` (`libs/video/rsx_draw_engine.c`, `libs/video/rsx_draw_engine.h`, `libs/video/rsx_vulkan_backend.c`, new `libs/video/tests/test_rsx_engine_opt.c`, new `libs/video/tests/test_vk_rsxbind.c`, new `tools/test_rsx_engine_opt.py`, `CMakeLists.txt`). Applied after 47 `lift86` and before 52 `vblankbeat` / 53 `profhot`: order `... 46 snaprelease -> 47 lift86 -> 50 rsxbind -> 52 vblankbeat -> 53 profhot` (patch 49 `snaprel2` rebases on top of 50).
- **Knobs (all deferred-default safe):**
  - `PS3RECOMP_RSX_DEPTH_GPU` — default **ON**; `=0` restores the exact pre-patch GPU depth decision rules (had_write only, exact zeta extent only, Z24S8 only for ARGB, DEPTH24_D8 current-zeta skip). Legacy rules still take the ARGB exact-extent path when available.
  - `PS3RECOMP_RSX_MEMO` — default **ON**; `=0` disables the bind-textures result memo and the pipeline result memo (the texture-slot hash index and pipeline-key table stay; both are exact index structures).
  - `PS3RECOMP_RSX_MEMO_VERIFY` — default **OFF**; `=1` recomputes every bind/pipeline result and compares with the memo entry (`memo_verify_bad` / `merr=`, logged once on mismatch). Test/diagnostic only.
- **Diagnostics:** `[RSX vulkan][STATS]` appends `dargb dr32 dguest rejfmt rejzfmt rejsize rejunw rejcube rejrgba rejcur rejbe rejbe0 rejoth mhit mmiss phit pmiss merr` (window counters). They answer "why doesn't the depth sample take the GPU path in the heavy scene": each fall-through increments exactly one `rej*` (first failing condition). `[zsample]` lines (with `RSX_ZSAMPLE_LOG=1`) now include `zrej=`.
- **Part A (depth):** see the table row. Equivalence rests on: (1) both paths read the same host depth attachment (cleared at create, cleared/filled by draws); (2) the ARGB shader uses the integer 24-bit quantization shared with `rsx_draw_engine_pack_depth24`, verified byte-for-byte by `PS3RECOMP_VK_SNAPSHOT_VERIFY=1` (`depth_argb ok>0 mismatched=0`) and `=guest` (the ARGB check already compares against the guest decode); (3) the crop is exact only when the guest texture decode is linear (LN bit or non-pow2), its row stride equals the zeta pitch and the used clip covers it; otherwise `rejsize`; (4) the current-zeta `DEPTH24_D8` R32F case stays rejected (`rejcur`), (5) **review A1 fix:** `DEPTH24_D8`/R32F is not extended at all — `eng_zdepth_snapshot_ex` is called with `allow_cleared=0`, so cleared-only (and Z16) R32F uses the CPU path in both modes; the whole-target R32F resolve is not equivalent to the used-clip/Z16 guest pack. `PS3RECOMP_VK_SNAPSHOT_VERIFY=guest` adds the true legacy guest-decode oracle: the engine passes the pack/decode geometry (`rsx_depth_sample_hint`: used clip, zeta pitch, zfmt, texture rect/pitch/format) to `depth_sample_hint`; the backend packs the used rect at the zeta pitch (`pack_depth24` or Z16) and decodes the texture with the same row stride as `rsx_texture_layout_pitched` — `depth_argb_guest` (A8R8G8B8 -> R,G,B,A guest decode) and `depth_r32f_guest` (DEPTH24_D8 `float(code)/16777215`) — comparing bit for bit with the GPU snapshot. On D32F hosts `depth_r32f_guest` reports the pre-existing raw-float-vs-quantised gap (A2, legacy written-zeta R32F path; not introduced here, not fixed here).
- **Part B (memoisation):** generation counters `g.surf_gen` (surface create/recreate, guest write, feedback replacement) and `g.zd_gen` (depth create/recreate, write/clear, had_write/cleared, snapshot refresh, and colour writes to a target address that also has a zeta). The bind memo key fingerprints only the texture units present in the program's `tex_used` mask (a unit outside it is skipped unconditionally), plus tex_used/current_zslot/target set/width-height and both generations; surface registers are not in the key because the surface list is already materialised in `g.surfaces[]`/`g.zdepths[]` (target_slots + gens) before the bind runs. `eng_bind_memo` (32 sets x 4 ways = 128 entries, LRU stamp; the key hashes only the texture units in `tex_used`, the target set/tex_used/current_zslot, `surf_gen` and `zd_gen`) stores per-unit kind (`none/handle/guest/zguest`) + sampler; handles are cached (GPU snapshots/surface views), guest slots are re-resolved through the O(1) texture hash index on every hit (so per-frame content hashing and LRU touches still happen), and own-target feedback stays out of the memo. `eng_pipe_memo` (16 sets x 4 ways = 64 entries, fp_constants capped at 32 entries; larger blocks are not memoised) stores the pipeline result + fp_constants; the key hashes the actual VP/FP bytes, so rewriting a program at the same address misses the memo (tested). The shared fingerprint `eng_fnv_fast` is a sequential multiply/xor per 8-byte word plus a bijective finalizer (different initial states never merge on short slices). The old O(n) scans in `eng_texture_slot` (up to 1024 entries) and `eng_pipeline_get` (up to 8192 entries) are hash structures with exact full-field/key compares.
- **Tests:** `tools/test_rsx_engine_opt.py` builds `test_rsx_engine_opt.c` (includes `test_rsx_draw_engine.c` + `rsx_draw_engine.c`, stub backend) and runs the default/verify/memo-off/depth-legacy combinations (54 checks default/verify; 51 memo-off; 47 depth-legacy; all-off 44), plus `test_snapshot_engine` in default/verify/memo-off/depth-legacy. `vk_rsxbind` (ctest, lavapipe) runs five fresh children (ext ON, ON+verify, OFF, OFF+verify, ON+FAST) and requires identical display hash/centre, snapshot verify summaries ok>0 mismatched=0, `[SNAP]` invariants `bad_double/bad_reuse/bad_key/live/pool/retire=0`, bind memo hit on the duplicated band-0 draw (3 identical draws: create/store/hit), counter expectations (ON dargb=5 dguest=2 dr32=1 rejsize=1 rejunw=0 rejcur=1; OFF dargb=3 dguest=4 dr32=1 rejsize=2 rejunw=1 rejcur=1), `merr=0` and pipeline memo hits. `vk_depth_edge` (ctest, lavapipe; review A1 reproducer) runs four children (ext ON/OFF x `SNAPSHOT_VERIFY=guest`): cleared-only Z24S8 and Z16 R32F bands (64x64 used clip on 320x180 canvas), cleared-only full ARGB, written R32F; identical display hash/centre across ON/OFF, `dr32=1` (only the written band), ON rejunw=2 dguest=2 dargb=1 / OFF rejunw=3 dguest=3 dargb=0; under `=guest`: `depth_argb` ok>0 mismatched=0, `depth_argb_guest` ok>0 mismatched=0 (ON) / no ARGB snapshot (OFF), `depth_r32f` raw ok>0 mismatched=0, `depth_r32f_guest` ran (mismatched reported and required 0 only on raw D24 devices; on the pre-fix engine `depth_r32f_guest` also reports mismatches on the cleared-only bands). Before the A1 fix this test fails (ON takes bands 0/1 on the GPU and the display hash differs from OFF).
- **Mutation matrix (rebuilt and run on this branch):** dropping `g.zd_gen++` in `eng_zdepth_wrote` fails `test_rsx_engine_opt` `memo: bind depth generation` (stale snapshot handle). Dropping the VP/FP program-byte hash from the pipeline memo key fails `memo: pipeline result key`. Dropping `g.surf_gen++` in `eng_surface_get` fails `memo: bind surface recreate generation`. Reverting the A1 fix (allowing cleared-only R32F again) fails both `test_depth_r32f_cleared_reject` and `vk_depth_edge` (ext ON/OFF pixels differ, `dr32=3`). Reviewer/NSBuild can re-run by editing the applied tree.
- **Known residual (A2, pre-existing, documented):** on a D32F host the non-current written-zeta R32F snapshot shader returns the raw host depth float while the guest DEPTH24_D8 decode is `float(pack_depth24(d))/16777215`; `SNAPSHOT_VERIFY=guest` reports this in `depth_r32f_guest`. Likewise `depth_argb_guest` reports the pre-existing legacy exact-extent ARGB samples whose used clip is smaller than the texture (accepted before this patch and relied on by `vk_snap_stream`'s mid hash); neither is introduced by patch 50 and neither is relied on by the extended ARGB path (its gates require full used coverage + linear + matching row stride). All tests that enable `=guest` exercise only full-clip written/cleared cases. Also note guest texture content is re-hashed at most once per presented frame (unchanged from the legacy cache), and bind-memo replay re-runs the guest round trips so same-frame content changes behave identically with the memo on or off.
- **Lift hash / Vulkan-only:** not in `PATCH_HASH`, in `VK_PATCH_HASH`; no lifter/lifted-output/compile-flag change, no relift.
- **How to disable / roll back:** runtime `PS3RECOMP_RSX_DEPTH_GPU=0`, `PS3RECOMP_RSX_MEMO=0`; full rollback remove the `apply_patch` line, preflight entry, `VK_PATCH_HASH` entry, sentinels, this row/section and `vk_rsxbind` from `linux-vk-patched.sh`.
- **Evidence level:** engine tests run on host (GCC/clang, all env variants); lavapipe ctest + verify mode results recorded in `MR.md`; no NVIDIA/RTX measurement (owner A/B via `[STATS]` `z=`/`b=`/`p=` and the counters). The extension is ARGB-only for depth; R32F behavior is identical with `PS3RECOMP_RSX_DEPTH_GPU` on or off.

## ps3recomp-lbp-pmnfix (patch 55; pmnative verify path with multiple armed entries)

- **Files:** `docker/patches/ps3recomp-lbp-pmnfix.patch` (`runtime/spu/spu_pm_native.c`, `runtime/spu/spu_pm_native.h`, `runtime/spu/spu_channels.c`, `runtime/spu/spu_drain.c`, `runtime/spu/tests/test_spu_pm_native.c`, `runtime/spu/tests/test_spu_spuchan.c`, `tools/test_spuchan.py`). Applied right after patch 51 `pmnative` (before patch 49 `snaprel2`). No lifter/lifted-output/compile-flag change: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **Bug (owner package `out/pkg-v24`, real game under Wine):** with `PS3_PM_NATIVE=1 PS3_PM_NATIVE_VERIFY=64` the game terminates early (exit 1/7/137, no `[CRASH]` line) ~8-19 s in; without the two PM_NATIVE vars it passes 3 minutes, and with `PS3_PM_NATIVE=1 PS3_PM_NATIVE_VERIFY=0` it also passes 3 minutes (verified). Crash rstacks: 5 PM lanes at `spu_decode1` -> `spu_step` -> `spu_interp_run_legacy_budget` with `EXCEPTION_STACK_OVERFLOW` (`0xC00000FD`), ~1907 nested `pm_wws 0xA60` + `spu_drain_call(0xA90)` frames (`host_depth=1907`, `pc=0xA68`, `image_id=100`, `policy_mode=1`, `resident_ovl=229`, `srr0=0x2D38`). Logs only ever showed `[pmnative] verify OK image=229 entry=0x06940 calls=64 mismatches=0`; the A9E0/88D8 verify path never ran its own shadow.
- **Root cause (confirmed by inspecting the built exe and a runtime breakpoint on `spu_pm_verify_native`):** the three `spu_pm_native_{6940,a9e0,88d8}_verify` wrappers are identical one-line functions (`spu_pm_verify_native(ctx, <self>)`); lld-link `/OPT:ICF` folds them to ONE address (`0x14ab32c70` in the pkg exe, a single `lea rdx,self; jmp verify_native` thunk). `spu_pm_find_verify(verify_fn)` matched only by that function pointer and returned the FIRST armed entry (`0x6940`). With all three pilot entries armed: `0x6940` ran its 64 verify calls and cleared its `verify_active`; any later `0xA9E0`/`0x88D8` resolve->verify call again matched `0x6940`, whose `idx >= verify_budget` branch then executed `spu_pm_native_6940` (the 0x6940 native kernel) on the `0xA9E0`/`0x88D8` context. That corrupts PM state and the PM lane falls into repeated `pm_wws 0xA60` interrupt-handler re-entry inside `spu_drain_call(0xA90)` until the 1 MB host stack overflows. Runtime breakpoint confirmation: verify entry for pc=0x6940 x64 (int_enable=1, event 0/2, host_depth=4); then verify entry for pc=0xA9E0 x2+ (host_depth=5) with the same single verify thunk pointer `0x14ab32c70`, and no `verify begin` log for A9E0 (find_verify returned 6940, so `idx==0` was false). `VERIFY=0` never calls the verify wrappers; `PS3_PM_NATIVE_SKIP=0xA9E0` passes (the faulty entry never resolves to verify) and `SKIP=0x6940` passes (6940 absent, so A9E0 matches its own entry).
- **Why tests missed it:** the host verify tests added one synthetic entry at a time (so a pointer match was unique), the lifted differential tests exercised the native kernels directly rather than the verify dispatch, and no test armed two entries sharing the folded wrapper.
- **Fix:**
  1. `spu_pm_find_verify(verify_fn, ctx)` prefers the armed entry whose `entry == (ctx->pc & SPU_LS_MASK)` (the dispatcher sets `ctx->pc` to the target entry before calling the filter); if two images arm the same LS entry, it prefers `e->image_id == ctx->image_id` (first same-pc entry kept as fallback); first pointer match remains as fallback for synthetic tests whose `ctx->pc` is not the entry.
  2. Shadow hardening: per-thread TLS verify-shadow marker (`spu_pm_native_shadow_begin/end/active/suppress`); `spu_halt`, `spu_restart_dispatch`, `spu_check_stack_reset`, the taskset-restart longjmp and `spu_irq_regs_maybe_restore` suppress non-local exits for the shadow. The two per-dispatch call sites (`spu_irq_regs_maybe_restore`, `spu_check_stack_reset`) are gated by `__builtin_expect(g_spu_pm_native_on, 0)` (extern in `spu_pm_native.h`) so the default `PS3_PM_NATIVE`-OFF path adds zero calls (host/clang asm confirmed: branch on `g_spu_pm_native_on` before the call), fixing review round-2 blocker 1; shadow setup clears inherited `int_enable/event_mask/event_status/irq_frame/drain_ret_pc/irq_saved/irq_resume_pc/srr0/host_depth/module_img_a00`; `spu_pm_native_resolve` keeps nested dispatch lifted while the shadow marker is active.
  3. `PS3_PM_NATIVE_SKIP=0x6940,0xA9E0,0x88D8` (comma/space list, `strtoul` base 0) disarms selected pilot entries for A/B bisect; one-shot `[pmnative] verify begin image=%d entry=0x%05X` log.
- **Tests:** `tools/test_spu_pm_native.py` (`run_verify`) now adds two simultaneous armed entries that share one verify pointer (`spu_pm_native_6940_verify`) and asserts each call shadows and serves its own entry; before the fix (preference line reverted) it fails with `s_lifted2_calls == 1 && s_native2_calls == 1`, wrong gpr/pc/LS and `filter(...) == syn_native2` (entry B ran entry A's native). `tools/test_spuchan.py` gained `pmnshadow` (shadow halt/restart suppression; before fix fails `FAIL: pmnative verify shadow longjmp escaped`). `make ci-tests` runs both.
- **How to disable / roll back:** the fix is always on (no new knob changes the default path; `PS3_PM_NATIVE` still default OFF). Full rollback: remove the `apply_patch` line for `ps3recomp-lbp-pmnfix.patch`, its preflight entry, its sentinel lines and this row/section.
- **Review state:** round-1 CONDITIONAL PASS addressed and main `ebd0b14` merged (apply order `51 -> 55 -> 49 -> 57`). Round-2 blocker 1: default-OFF hot-path calls gated behind `g_spu_pm_native_on` (clang-cl `/c` objects inspected: `spu_irq_regs_maybe_restore` and `spu_check_stack_reset` test `g_spu_pm_native_on` and branch past `spu_pm_native_shadow_suppress` when 0, so the default path executes zero new calls; only a global load/test is added). Advisory same-pc `image_id` tie-break taken. New test env setters are `_putenv_s` on `_WIN32` so all five touched TUs pass `clang-cl /Zs /TC /std:c17` against xwin headers (rc=0); clang-cl Windows objects also compile. Mutation re-checks: reverting only pc/image preference -> `test_spu_pm_native` FAIL 14/16 while `test_spuchan` passes; reverting shadow suppression -> `test_spuchan` FAIL `pmnative verify shadow longjmp escaped` while `test_spu_pm_native` passes 16/16. Gates after merge: `make patch-check` PASS (incl. patch 57), `make ci-tests` 91 pass / 0 fail / 4 skip (95 total), `make fmod-gate-test` 107 checks / 0 fail, `make linux-vk-patched` PASS ctest 25/25, `bash -n` OK. pkg/wine-test NOT re-run after the default-off gate (previous 3-min PASS at `f937caf`, exe sha256 `855e1b89...c85f77c`). Real-game verification (`make pkg`, exe sha256 `855e1b893204408b15fddf835055e70033e7a78683d2463430d42b726c85f77c`): `make wine-test PKG=out/pkg-pmnfix/pkg MINUTES=3 ENV="PS3_PM_NATIVE=1 PS3_PM_NATIVE_VERIFY=64"` -> PASS, exit 124 (alive at 180 s timeout), `[pmnative] verify begin/OK` for all three entries (`0x6940`, `0xA9E0`, `0x88D8`) each `calls=64 mismatches=0`, zero `MISMATCH`/`DISABLED`/`skip` lines (see MR.md). Before the fix the same command with `out/pkg-v24/pkg` failed ~19 s (exit 7/137, `EXCEPTION_STACK_OVERFLOW`); `PS3_PM_NATIVE_SKIP=0xA9E0` passed 60 s and `SKIP=0x6940` passed 60 s.


## ps3recomp-lbp-gcmclock (patch 57; `cellGcmGetVBlankCount` read-only + PS3_HOSTPROF `[AUDIO]` guest-producer miss counters)

- **Files:** `docker/patches/ps3recomp-lbp-gcmclock.patch` (`libs/video/cellGcmSys.c`, `libs/audio/cellAudio.c`, `runtime/diag/hostprof.h`, `runtime/ppu/tests/boot_main.cpp`, new `tools/test_audio_guest_miss.py`). Applied last on main after 49 `snaprel2`, all backends (slot 57). Runtime/test only, no lifter/lifted-output/compile-flag change: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **Part A — `cellGcmGetVBlankCount()` read-only:** returns `s_vblank_count` instead of `s_vblank_count++`; the count is advanced only by the vblank beat (`cellGcmTickVBlank()` / `cellGcm_request_tick()`), matching the PS3/hardware counter. Polling the getter no longer mutates it. Grep of the patched tree: the only references are the header declaration/definition and the `PACE_VBLANKCOUNT_POLLS` pace-statistics slot; no HLE caller relies on the old post-increment. LBP does not import `cellGcmGetVBlankCount` (`vblankcount_polls/s=0` in `.tmp/n8/slowtime/report.md`), so no LBP behaviour change; fixes the latent lockstep-per-poll clock / handler-count drift bug for titles that time off it.
- **Part C — `[AUDIO]` guest-producer miss counters (`PS3_HOSTPROF=1` only):** `AudioPortSlot.slot_hash[CELL_AUDIO_BLOCK_32]` stores the FNV-1a hash of the last raw block read per ring slot. Before the mixer clears a slot: all-zero block -> `guest_zero` (guest did not write it in time; silence played; the raw test cannot distinguish a missed write from a deliberately-silent block), else identical hash to the slot's previous read -> `guest_stale`. `guest_stale` therefore means the guest wrote identical non-zero bytes again into the same ring slot, which includes legitimate constant/looped content, not only a miss; interpret `guest_zero` (miss/silence proxy) together with `guest_stale` and the guest block rate. Cumulative relaxed atomics `hp_guest_zero`/`hp_guest_stale`, exported via `hostprof_audio_snap.guest_zero/guest_stale` (`runtime/diag/hostprof.h`) and appended to the existing `[AUDIO]` line as `guest_zero/s= guest_stale/s=`; `slot_hash` is reset in `cellAudioPortOpen`. Default knob OFF = no hash loop (inside `if (hostprof_enabled())`, ~187 blocks/s/port) and byte-identical output.
- **Tests:** `tools/test_audio_guest_miss.py` compiles the real `libs/audio/cellAudio.c` (fake `hostprof_enabled()` switch + SDL2 shim + mmap guest memory, no device/thread) and drives a fake producer: fresh non-zero blocks -> neither counter; re-sent identical blocks -> `guest_stale`; unwritten/cleared slots -> `guest_zero`; mixed round (1 fresh + 7 zero); PortOpen resets `slot_hash` (reads known slot-0 bytes with hostprof ON before close, then writes the SAME bytes into slot 0 after reopen -- a missing reset makes the stale counter fail); hostprof OFF -> no counter movement and read returns 0; uninitialised -> read returns 0; source guards for the hostprof gate, atomics, export fields and `[AUDIO]` output; overhead timing printed. Measured on this host (clang `-O2`): +0.52 us/block 2ch and +2.06 us/block 8ch (~0.2-0.8 ms/s core at 187.5 blocks/s/port, <0.1% of one core); the test asserts only a generous 20 us/block sanity bound.
- **How to disable / roll back:** Part A has no knob; Part C is diagnostic-only under `PS3_HOSTPROF` (default OFF). Full rollback: remove the `apply_patch` line and preflight entry from `docker/scripts/container/dist-win.sh`, the sentinels (`return s_vblank_count;`, `hp_guest_zero`, `slot_hash`, `guest_zero`, `guest_zero/s=`, `guest_stale/s=`, `tools/test_audio_guest_miss.py`) from `docker/scripts/patchstack-lib.sh`, the patch file, this row/section. No relift.
- **Review state:** unreviewed (awaiting independent review).
- **Evidence level:** static code-read + host fixture test (`tools/test_audio_guest_miss.py` PASS) + host overhead measurement; `make patch-check`, `ci-tests`, `fmod-gate-test`, `linux-vk-patched` verified on this branch (see MR.md). NOT run on Windows/RTX or in a game run; `[AUDIO]` `guest_zero`/`guest_stale` rates are not yet measured in an owner log.

## ps3recomp-lbp-liftfreeze (patch 56; FMOD self-check escape root cause + hang diagnostics)

- **Files:** `docker/patches/ps3recomp-lbp-liftfreeze.patch` (`runtime/spu/spu_fmod_lift.c/.h`, `runtime/spu/spu_interp.c/.h`, `runtime/spu/spu_channels.c`, `runtime/spu/spu_workload.c`, `runtime/ppu/ppu_sysprx.cpp`, `runtime/ppu/tests/boot_main.cpp`, fence TLS stubs in 5 standalone interpreter fixtures); repo test `tools/test_fmod_lift_verify.py` + `tools/fmod_lift_verify_test.c`; wiring `docker/scripts/container/dist-win.sh` (+ preflight), `docker/scripts/patchstack-lib.sh` sentinels. Applied last after 57 `gcmclock` (slot 56).
- **Root cause (owner logs `errors-16290609-13213.log`, `errors-16304102-18504.log`, reproduced on host with the real lifted `spu_0005` code):** with `PS3_FMOD_LIFT=1` the FMOD mixer SPU task (image 4) exited at `[spu] img=4 exit: synthesised stop 0x0000 at LS 0x00A74`. At ~60-78 s a rare plugin block reached by a computed jump (`bi $rX` switch-table target, verify budget still >0) is dispatched while `gpr[0]` is an *inner* return address from a helper call inside the same plugin's executable segment (e.g. natural 0x2000 calls helpers 0x55E8/0x5698 leaving `r0 = base+0x2058`, then jumps to `gpr[2]`). `spu_fmod_dispatch` -> `verify_entry` takes `stop = gpr[0] & SPU_LS_MASK`; the reference interpreter (`no_rejoin=1`) runs the block to the plugin's real return (r0 restored to the image-4 caller address), never reaches `stop`, and keeps interpreting image-4 code. At the next taskset syscall wrapper (`bi syscallAddr`, LS 0xA70) the interpreter did NOT HLE 0xA70 for image 4 (gate was `image_id==22` or `policy_mode`), executed the zero word at LS 0xA70 as `stop 0` -> `pc = 0xA74`, `status = STOPPED_BY_STOP`. The shadow lifted run followed the same path and matched bit-for-bit, so verify reported success (no `MISMATCH`) while the real context was STOPPED at 0xA74; the enclosing `spu_drain_call` -> `spu_restart_dispatch` -> `longjmp(2)` -> `spu_indirect_branch(0xA74)` logged `synthesised stop 0x0000 at LS 0x00A74` -> `spu_halt` -> task `RETURNED rc=0`. The PPU FMOD mixer thread waiting in `cellSpursEventFlagWait` while holding FMOD lwmutexes then deadlocked main (`sys_lwmutex_lock` @ 0x47FCD8) and the window froze.
- **Fix (three layers):**
  1. `spu_fmod_dispatch`: when `stop` is inside the verified plugin's own executable segment (an inner link, not a caller return), do not claim/run verification for that entry; run the lifted block directly (the outer entry's verification covers the call). Cheap range test, only when `s_verify`.
  2. Interpreter fence (TLS `g_spu_interp_fence_lo/hi/fenced`, defined in `spu_fmod_lift.c`): on `no_rejoin=1` passes (verify reference + shadow drain) the interpreter stops as soon as `pc` leaves the plugin's executable segment without having reached `stop_lsa`, before executing any caller byte. `verify_entry` then keeps the complete interpreted plugin call result on the real context, skips the shadow compare and counts `interp` (inconclusive). Refunds of the verify slot happen only for initial-budget inconclusive calls, never for `PS3_FMOD_LIFT_REVERIFY` slots (prevents a permanently re-armed slot verifying every call; both the reference-budget-exceeded and the shadow-inconclusive refund branches are covered by tests).
  3. Defense in depth: both interpreter loops' `0xA70` gate now includes the same standalone case as `spu_indirect_branch` (`!policy_mode && sc==0xA70 && !lifted`, `lifted` via `spu_lifted_lookup(ctx, 0xA70)`; the legacy image-22 / policy-mode branches and their `image_id=22` wrapping are unchanged). An interpreted image-4 task syscall (or any escaped reference pass) therefore follows the production HLE path instead of executing the zero word as `stop 0`. Safe together with this patch because the gate + fence keep verification passes inside the plugin segment; without the fence a reference pass would execute task-syscall HLE side effects on the real context during verification. The real lifted path is unchanged (the lifted dispatcher already HLEs there).
- **Monitoring + safety net merged from the n8 crash diffs:**
  - `ppu_sysprx.cpp`: long/infinite `sys_lwmutex_lock` waits poll in <=1 s chunks (same timeout semantics) and after >2 s print bounded `[LWM-STUCK] tid self lwm owner owner-in recur waited_ms tmo waiter-pc` + waiter stack-scan code pointers (guard near-4 GiB r1; non-timeout WaitForSingleObject results break the loop; `(unsigned long long)` timeout cast).
  - `boot_main.cpp`: `PS3RECOMP_HANG_SECS` default 12; `[HANG]` header says live deadlock/freeze, not crash; extra `[HANG] note:` when the mixer task died via synthesised stop with the lift ON.
  - `spu_channels.c`: synthesised-stop log now includes raw word, r0, r3, r4, ls_base, `syscallAddr@27C4`, last 8 dispatched PCs and 32 bytes at target+LR; calls `spu_fmod_mixer_exit_note()` which logs loudly and disables every lifted plugin for the rest of the run when image 4 dies while the lift is active.
  - `spu_workload.c`: `async image=%d RETURNED` adds `taskset= task=` and a persistent-worker-died warning.
  - `PS3_FMOD_LIFT_REVERIFY=<N>` (default OFF): after an entry's initial verify budget, re-arm one self-check every Nth call (`reverify_ctr`, atomic) so a later-path divergence is caught and the plugin disabled (keeps `VERIFY=64` fast).
- **Tests:** `tools/test_fmod_lift_verify.py` compiles the patched runtime + synthetic fixture: `fence` (inner-stop computed jump after helper; before fix rc=1 pc=0xA74 + synthesised stop, after fix rc=0 pc=0x800 lifted=1 verified=0), `outer` (normal verification verified=1), `ground` (bad stop outside plugin; fence keeps interpreted result, no crash), `reverify` (`VERIFY=1 REVERIFY=2` 5 calls -> verified=3), `refund` (reverify slot whose reference exceeds the 2M-step verify budget must not be re-armed; call 3 stays lifted; the unconditional-refund mutation on this branch fails), `shadowrefund` (same with a shadow-only inconclusive: the shadow lifted function overflows the 256-entry channel log; covers the shadow-inconclusive refund guard), `standalone` (interpreted image-4 pc=0xA70 with `syscallAddr=0xA70` must take the HLE path: rc=1 pc=0xA70 instead of pre-fix rc=0 pc=0xA74; run with `PS3_SPU_INTERP_FAST=0` and `=1`) plus source guards for the diagnostics. Verified on host: fails on the pre-fix tree and on targeted mutations (fence removed, inner-stop gate removed, unconditional refund in the exceeded branch, unconditional refund in the shadow-inconclusive branch, interpreter standalone gate reverted); passes after.
- **Rollback:** `PS3_FMOD_LIFT=0` already disables the affected path; full rollback removes the `apply_patch` line + preflight entry, sentinels, row/section, and the two repo test files. No relift / no lift-hash entry.

## ps3recomp-lbp-dmafast (patch 58; MFC DMA fast path + FMOD GET signature/prefix fast reject)

- **Files:** `docker/patches/ps3recomp-lbp-dmafast.patch` (`runtime/spu/spu_dma.h`, `runtime/spu/spu_channels.c`, `runtime/spu/spu_fmod_lift.c/.h`, `runtime/spu/spu_coherency.c/.h`, `runtime/spu/spu_pmwait.h`, `runtime/spu/spu_job_prof.c`, new `runtime/spu/tests/test_spu_dma_fast.c`, new `tools/test_spu_dma_fast.py`); wiring `docker/scripts/container/dist-win.sh` (preflight + slot 58 apply after 56), `docker/scripts/patchstack-lib.sh` sentinels, this row/section. Applied last after 56 `liftfreeze`, all backends, runtime/test only: NOT in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **Problem (`.tmp/n9/audio/report.md`):** the guest FMOD mixer SPU task (image 4) renders only 32-49% of 187.5 blocks/s in levels; its wall time is per-block DMA/plugin work (1600-2400 DMA commands/block, 900-2700 in ultra) and `[GPROF2]` puts 16-26% of img-4 samples on the DMA issue helper `func_000181F4` (which includes the nested host `spu_wrch`/`mfc_submit`/`mfc_do_transfer` time). Root cause in the host DMA path: every aligned GET >= 256 B ran `spu_fmod_note_get()`'s plugin-registration content-signature loops, which hashed 256 bytes per registered plugin (7 plugins) on every GET even when it was ordinary audio data (~2.1 us for a 2 KiB GET vs ~0.1 us for the copy/channel path), plus `mfc_do_transfer`'s cache of ~30 per-DMA diagnostic getenv/static checks, out-of-line coherence bitmap calls per 128 B line, and the per-channel out-of-line pmwait hooks while `PS3_PMWAIT_PROF=1` is on.
- **What changes:**
  1. `spu_fmod_lift.c`: `fmod_sig_matches()` shares one 256-byte-window FNV-1a hash across all plugins with `code_size >= 256` (bit-identical to `spu_fmod_signature_fp`: same hash + 4 big-endian size bytes) and tries a 16-byte content-prefix compare first. The prefix is recorded (`fmod_plugin.prefix[16]`/`prefix_len`/`prefix_state`, CAS+release) only from bytes that passed BOTH the content signature and the full-segment gate fingerprint inside `register_instance()` (after multi-GET completion too), so a merely signature-colliding block can never poison it; on prefix match (or before first record) the exact signature+gate checks still run. With `PS3_SPU_DMA_FAST=0` `fmod_sig_matches()` calls the original `spu_fmod_signature_fp` per plugin and records no prefix.
  2. `spu_dma.h`: `spu_dma_fast_enabled()` (cached; default ON, `PS3_SPU_DMA_FAST=0` or any diagnostic env knob read by the DMA path forces legacy) selects `mfc_submit_fast()` for plain `MFC_GET_CMD`/`MFC_PUT_CMD` in `mfc_submit()`. The fast path keeps the exact malformed/alignment/range/committed validation (any failure or special case falls back to legacy before mutating state), the shared repeat-limit watchdog (same statics as legacy), tag in-progress/completion bookkeeping, `spu_fmod_note_put` gate invalidation, fmod self-check GET replay, `spu_overlay_note_get`, `SPU_LS_WATCH` gate, `g_spu_cri_video_dma`/`g_spu_put_hook`, and the POISON-DMA detector (shared 12-hit log cap). It replaces per-line out-of-line `spu_coh_is_reserved` calls with inline bitmap scans, skips the lockguard/label/env-hook maze in clean runs, and uses inline fixed-size copies for 4/8/16/32/64/128 B.
  3. `spu_coherency.c/.h`: exports `g_spu_coh_armed` + `spu_coh_bitmap` and adds inline `spu_coh_range_reserved`/`spu_coh_line_reserved` over the identical bitmap predicate (armed flag stored release, loaded relaxed; `spu_coh_is_reserved` unchanged).
  4. `spu_pmwait.h`/`spu_job_prof.c`/`spu_channels.c`: TLS `g_spu_pmw_active` mirrors `s_pmw_tls.active` and `spu_pmwait_selected_fast()` gates the hot channel/DMA pmwait notes inline; `spu_wrch` skips `spu_mfc_atomic_hp()` for non-atomic commands; `spu_wrch` parameter fast path and hooks unchanged otherwise.
- **Differential / tests:** `tools/test_spu_dma_fast.py` + `runtime/spu/tests/test_spu_dma_fast.c` compile the real runtime sources and run:
  * `sig`: calls the real exported `spu_fmod_signature_window`/`_finish` helpers (no duplicated formula in the test) over sizes 1..1024 against `spu_fmod_signature_fp`, plus independent golden FNV hashes for 5 sizes (1/63/255/256/1000), fails=0;
  * `diff` (3000 mixed ops: plugin full-GET + multi-GET registration, valid GET/PUT 4 B..16 KiB, 8 malformed fallbacks, poison hits, peer/self reserved-line coherent PUTs, GETLLAR, tag masks/updates, WWS LS-0xC00 fallback, image-22 flag, plugin invalidation+reload+dispatch masks, AND legacy-path command variants: GETB/GETF/PUTB/PUTF normal + low-EA malformed, GETL/PUTL list commands with big-endian list words, valid/rejected SDCRZ, BARRIER/EIEIO/SYNC): `PS3_SPU_DMA_FAST` unset == `=1` == `=0` state hash (`dmask_init=FF dmask_mid=FE dmask_end=FF put_n` same) and stderr identical after ctx-pointer normalization; also identical under `PS3_HOSTPROF=1 PS3_PMWAIT_PROF=1 PS3_PMWAIT_SITES=1` and with `PS3_FMOD_LIFT=0`;
  * `prefixgate`: signature-matching/gate-mismatching GET leaves `prefix_state=0` (no register/dispatch), then a valid load registers and records prefix (`good_state=2` fast, `0` with knob=0) — catches prefix-record-before-gate;
  * `pmmirror`: `g_spu_pmw_active` / `spu_pmwait_selected_fast()` equal `spu_pmwait_selected()` over dispatch enter/exit, run_enter(1)/nested(0)/exits, knob on and off, plus 4 pthreads with one active while others check isolation (fails=0);
  * source guards: reserved-span PUT copy lock/copy/notify/unlock order, unreserved re-check notify lock order, prefix-record call count/only-in-register_instance, exact plain GET/PUT opcode fast gate;
  * `bench` (host, clang -O2, registered plugins): timing reported only (informational; no wall-clock pass/fail assertion); observed fast vs legacy ~130 vs ~2110 ns 2 KiB GET, ~137 vs ~195–206 ns 2 KiB PUT, ~62 vs ~74–76 ns 16 B GET.
  * Fix round 1 reviewer mutations re-run against the committed tests: F (broaden gate to `mfc_is_get||mfc_is_put`) fails source guard and changes fast-vs-legacy diff hash/put_n; G (delete reserved-span lock/unlock) fails source guard; H (force `g_spu_pmw_active=0`) fails pmmirror 23 checks; I (record prefix on signature-only match) fails source guard and prefixgate (`bad_state=2`).
  * Existing fixtures re-run on the patched tree: `test_spuchan.py` (incl. exact `SEQ_HASH` + stderr sha256 under default fast path), `test_spufast.py`, `test_spu_fmod_lift.py`, `test_spu_ls_writers.py`, `test_spu_sdcrz.py` PASS.
- **Projected audio effect:** per typical-level block (~902 GETs, avg 2.4-2.9 KiB) saving ~2.0-2.6 us/GET removes ~1.8-2.3 ms of a ~10.9 ms block => ~20-27% higher mixer block rate (91.7 -> ~110-117 blocks/s), and ~24-30% in ultra-heavy (60.6 -> ~75-79 blocks/s), plus the small PUT/16 B gains; a large step toward the 187.5 block/s real-time target and a real reduction in missing/silent audio.
- **How to disable / roll back:** `PS3_SPU_DMA_FAST=0` restores the exact legacy DMA + fmod signature paths. Full rollback: remove the `apply_patch ... ps3recomp-lbp-dmafast.patch` line + preflight entry from `docker/scripts/container/dist-win.sh`, the sentinels in `docker/scripts/patchstack-lib.sh`, the patch file, this row/section and the two new test files. No relift.
- **Verified on this branch:** `make patch-check` PASS (all patches in order incl. dmafast, reverse-check + targets + sentinels + docs); `make fmod-gate-test` 107 checks / 0 fail; `nice -n 19 make ci-tests` **93 pass / 0 fail / 4 skip (97 total)**; `nice -n 19 make linux-vk-patched` PASS (patched tree built, ctest 25/25); `bash -n` on `docker/scripts/container/dist-win.sh` and `docker/scripts/patchstack-lib.sh`; clang-cl `--target=x86_64-pc-windows-msvc /Zs /TC /std:c17` vs xwin headers rc=0 on `spu_channels.c`, `spu_coherency.c`, `spu_job_prof.c`, `spu_fmod_lift.c`.
- **Review state:** round-1 CONDITIONAL (no runtime bug; committed-test coverage + wall-clock assertions) addressed: committed fence/list/SDCRZ/barrier variants, `prefixgate` + source guard for record-after-gate, `pmmirror` TLS transition/thread test, reserved-span lock source guard, `sig` now calls the real window/finish helpers + golden hashes, bench timing informational only; mutations F/G/H/I re-run and now fail. Awaiting re-review.
- **Evidence level:** host differential + benchmark + test suites (see MR.md for exact counts); NOT run on Windows/RTX or in a game run; block-rate projection is from the `.tmp/n9/audio/report.md` measured ops/block and host ns/DMA before/after, not a new owner log.

## ps3recomp-lbp-audiokern2 (patch 59; consolidated audio kernels + `PS3_GPROF_TOP=64` usability)

- **Files:** `docker/patches/ps3recomp-lbp-audiokern2.patch` (new `runtime/spu/spu_fmod_kernels.[ch]`, `runtime/spu/tests/test_fmod_kernels.c`, `runtime/spu/tests/test_fmod_adpcm_kernels.c`, `tools/test_fmod_kernels.py`, `tools/test_fmod_adpcm_kernels.py`; edits `runtime/spu/spu_context.h` (externs + `SPU_DRAIN` hook, atomic flag load), `runtime/spu/spu_drain.c` (include/init before ready + `spu_drain_call` hook, line endings preserved), `runtime/spu/spu_fmod_lift.c/.h` (`spu_fmod_kernel_resolve()` contract, O(1) hashed `find_plugin_fn` registry (8192-slot open-addressed), `spu_fmod_kernel_plugin_ok()` cached-entry revalidation), `runtime/diag/hostprof.c` (`hostprof_hist_top` single pass), `tools/test_hostprof.py` (top-64 ordering check), `tools/test_spu_ls_writers.py` audited raw-LS-write allowlist (incl. full-context restore `memcpy(ctx, shadow, sizeof *ctx)`), fixture source lists `tools/test_spu_*.py` / `tools/test_spurs_scheduler.py` / `tools/test_spuchan.py` / `tests/bench/spu/run_spu_bench.sh` (link line adds `$S/spu_fmod_kernels.c`); repo `tools/test_fmod_lift_steady.py` + `tools/test_fmod_lift_verify.py` runtime source lists). Repo: `tools/gprof_symbolize.py` + `tools/test_gprof_symbolize.py`, `docker/dist-win/LittleBigRecomp-EXPERIMENTAL.bat` (CRLF; adds `PS3_GPROF_TOP=64`, `PS3_FMOD_KERNELS=1` master only), `docker/dist-win/README-WIN.txt`, `tools/test_launchers.py`, `docker/scripts/container/dist-win.sh` (slot 59 preflight+apply after 58 `dmafast`), `docker/scripts/patchstack-lib.sh` sentinels, this row/section. Runtime/test only: **NOT in `PATCH_HASH` or `VK_PATCH_HASH`**, no lifter/lifted-output/compile-flag change, no relift. Applied order `... 57 gcmclock -> 56 liftfreeze -> 58 dmafast -> 59 audiokern2`; this patch is self-contained on top of the post-58 tree.
- **Consolidation:** supersedes parked branches `agent/audiokern-1` (patch 48: lowpass/clamp) and `agent/adpcm-1` (patch 54: IMA-ADPCM); both kernels are merged behind one dispatcher/knob/verify path and one `spu_fmod_kernels.c` TU (no duplicate `spu_context.h`/`spu_drain.c` hooks or two dispatchers). `spu_fmod_lift` exports the contract lookup (`spu_fmod_kernel_resolve`, which like lifted dispatch may update the gate cache/token/drop stale instances, not strictly read-only), the O(1) hashed plugin-fn registry, and `spu_fmod_kernel_plugin_ok()` cached-entry revalidation.
- **Kernels (bit-exact, portable C + SSE/NEON helpers via `spu_helpers.h`, scalar fallbacks):**
  1. `k_lowpass_fast` (image 79 `spu_0015` natural 0x800 -> exit 0x9D4): packs the 8 independent 2-pole channels into two 4-lane vector chains (`spu_fa/fm/fma`), preserves the lifted coefficient/epsilon (`R31`/`R32`) and tail live contract; layout-overlap/bad-`n` cases use `k_lowpass_exact` (full-state transliteration). The dispatcher's layout guard also refuses the native kernel when the output range would overlap the plugin executable segment.
  2. `k_compress_218` (image 72 `spu_0008` 0x218 -> 0x298): exact transliteration of the inner loop with touched GPRs in locals; full 128 GPR + LS + pc compare mode; **default OFF** via `PS3_FMOD_KERNEL_COMPRESSOR=1`; dispatcher layout guard refuses source/dst ranges overlapping plugin code.
  3. `k_adpcm_stereo` / `k_adpcm_mono` (image 69 `spu_0005`, 0x3270/0x3888 -> 0x3864/0x3878, 0x3C24/0x3DC8): scalar IMA-ADPCM decode with the 89-entry step/16-entry adapt tables read live from LS at `base+0x6260/0x6320`, exact lifted `lqx+rotqby` LE header/nibble reads, `chd` even halfword stores + `spu_fmod_ls_dirty`; layout guard falls back to lifted if output would overlap the plugin's executable segment; live contract mode compares LS + pc + r0/r1/r80..r127 (`r2..r79` scratch; **r3 is overwritten by the exit block 0x3864/0x3878 after the compared prefix and is not compared**).
  4. `k_copy_a818` (image 4 `spu_0003_at_007D8580`, 0xA818<->0xA828 -> 0xA83C complete / 0xAB0C partial): runs the whole aligned loop with exact `spu_ai`/`spu_clgti` lane semantics and writes back `gpr5/6/7/17/24` (full 128 GPR + LS + pc compare mode). **Default OFF** via `PS3_FMOD_KERNEL_COPY=1` (host dispatcher benchmark: 16/32 B no win, 64 B ~1.2x, 256 B 1.7x, 1024 B 2.1x; real-game copy-size distribution not measured yet). Image-4 entry is guarded by cached `lifted_fn == spu_lookup(entry, 4)`; indirect-branch entry falls back to lifted. Image-4 is static workload code, so it has no content hash gate.
  - **Excluded by measurement:** `0x3900` / `0x3A78` mix-accumulate transliterations were implemented and verified bit-exact (1000 trials each vs lifted `spu_0003`) but microbenched 0.98x / 1.03x, so they are NOT in the shipped table. DMA wrappers/helpers (`0x181F4`, `0x8320/0x8568/0x9900/0x9300/0x9A4C`) belong to patch 58 (`dmafast`); `0xA70` park is idle. Not touched here.
- **Verification / guard (review round 2 fixes):**
  - `spu_fmod_kernel_resolve(ctx, lsa, ...)` mirrors the lifted dispatch contract from `spu_fmod_lift.c`: `spu_fmod_lift_on()`, `ctx->ls == ctx->ls_store` (raw-SPU exclusion), confirm range, `fmod_find_hit()` content/`state_gen` gate (`eval_gate`), plugin `disabled`, `spu_fmod_allow()` (`PS3_FMOD_LIFT_ONLY`), `spu_fmod_cap_hit()` (`PS3_FMOD_LIFT_MAX`), and returns the registered lifted entry + runtime base/image/code range. `fk_lookup()` additionally requires `lifted_fn == returned entry`, so stale content after a code write can never serve a kernel and `_tf == spu_indirect_branch` (or any other function) is never hijacked. A stale fixture under `VERIFY=0/1/2` falls back to lifted and never claims a verify slot.
  - Image-4 kernels use cached `spu_lookup(entry, 4)`; the pending `lifted_fn` must equal it. `PS3_FMOD_LIFT_VERIFY=N` claims N slots per kernel and runs the lifted reference chain first on the real context with the kernel hook bypassed (`g_spu_fmod_kernel_bypass`), then runs the kernel on a context+LS shadow copy. Compare modes: `0` = full 128 GPRs + LS + pc/status/stop_code (compressor/copy), `1` = lowpass documented live contract (R0/R1/R32/R81 + lane 0 of the 16 state GPRs + LS + pc), `2` = ADPCM live contract (R0/R1/R80..R127 + LS + pc; R3 not compared). Mismatch logs `[FMODKERNEL] MISMATCH image=.. entry=.. base=.. pc=.. diff=..`, permanently sets that kernel's disabled flag, and keeps the lifted reference result; counters print at most 1/s as `[FMODKERNEL] calls= verified= mismatch= disabled=`. Reference-chain failure restores the **full pre-call context copy** (all mutable guest/architectural fields: LS, GPRs, pc/status/stop_code, channels/MFC/events, residency/overlays, IRQ/list-stall, FMOD gate state; keeps this context's own LS pointer and host wait primitive storage), dirties LS and runs the lifted entry with the kernel disabled. ICF-safe: each entry is a struct in `s_kernels[]` with per-entry flags indexed from `k - s_kernels`.
  - **Sub-knobs / defaults:** `PS3_FMOD_KERNELS=1` (runtime default OFF; EXPERIMENTAL sets master ON with lift ON + `PS3_FMOD_LIFT_VERIFY=64`). Lowpass + ADPCM (a7 >= 4 only; smaller blocks fall back to lifted) run with the master knob. Compressor and image-4 copy need `PS3_FMOD_KERNEL_COMPRESSOR=1` / `PS3_FMOD_KERNEL_COPY=1` (default OFF, **not set in EXPERIMENTAL**; `run_defaults` test asserts they fall through to lifted). `set "PS3_FMOD_KERNELS=0"` opts out. `PS3_GPROF_TOP=64` is set only in EXPERIMENTAL; override with `set "PS3_GPROF_TOP=..."`.
  - **Real-drain dispatch measurements (host, taskset -c 2, O2/lifted flags; lifted vs dispatcher ns/call):** lowpass n=4 1252->473 (2.65x), n=8 2536->801 (3.17x), n=16 5591->1354 (4.13x); ADPCM stereo a7=4 240->78 (3.1x), a7=8 479->101 (4.7x), a7=16 995->176 (5.6x) and mono a7=4 128->71 (1.8x), a7=8 379->94 (4.0x); ADPCM a7=1..3 stay on lifted (a7=1 55 vs 82 incl. hook; kernel 0.45-0.55x at a7=1 before threshold). Compressor iterations 8/16/32 105->78 (1.35x), 209->128 (1.62x), 416->224 (1.87x), but 4 iterations ~1.0x and <0.2% share -> sub-knob OFF. Image-4 copy cnt=64 24->20 (1.2x), 256 83->48 (1.7x), 1024 334->157 (2.1x); 16/32 no win -> sub-knob OFF. The 677-fn linear scan was replaced (resolve entry 230-304 ns -> 16.6 ns; non-kernel hook 369-406 ns -> 6.1 ns on image 69).
  - **Init/atomicity:** `spu_fmod_kernels_init()` is atomic-once (0/1/2 with wait) and is called **before** releasing `g_spu_drain_flags_ready` in `spu_drain_flags_init()`; hooks load `g_spu_fmod_kernels_on` with relaxed atomics, init stores it release. `fk_mono_ns()` on Windows splits QPC seconds/remainder (no 64-bit `QPC*1e9` overflow), caches QPC frequency atomically; `spu_fmod_kernel_print_window()` takes only a TLS counter sample on 31 of 32 kernel calls before reading the clock, and only one host thread wins a report window (atomic CAS), so small kernels are not slowed by per-call clock reads.
  - **Residuals (documented, non-blocking):** `PS3_FMOD_LIFT_REVERIFY` re-arms plugin self-checks only, not kernel `verify_left` (kernels verify their first N calls); kernel loops do not poll the per-hop drain interrupt checks (a pending interrupt is deferred until the kernel exits); the verify reference chain runs lifted functions directly (no interpreter, so patch-56's interpreter fence is not armed); full-context restore/failure fallback is tested via `restore`.
  - **Verified on this branch (host, round 4):** fresh `make patch-check` PASS (all patches in order incl. `... 57 -> 56 -> 58 dmafast -> 59 audiokern2`; reverse-check, targets, sentinels, docs); `make fmod-gate-test` 107 checks / 0 fail; `nice -n 19 make ci-tests` 96 pass / 0 fail / 4 skip (100 total); `nice -n 19 make linux-vk-patched` PASS (patched tree built, ctest 25/25); `bash -n` on `docker/scripts/container/dist-win.sh`, `docker/scripts/patchstack-lib.sh`, `docker/scripts/pkg.sh`; `python3 tools/test_launchers.py` PASS (130 checks); `clang --target=x86_64-pc-windows-msvc -fsyntax-only` and `clang-cl /Zs /TC /std:c17` vs xwin headers rc=0 on `spu_fmod_kernels.c`, `spu_fmod_lift.c`, `spu_drain.c`, `spu_channels.c`, `spu_coherency.c`, `spu_job_prof.c`, `hostprof.c` (and `test_fmod_kernels.c`/`test_fmod_adpcm_kernels.c` under clang; `test_spu_dma_fast.c` is POSIX-pthread host-only). Real-lifted stress (work59): lowpass 1,000,000 trials 0 mismatches; ADPCM stereo 1,000,000 + mono 1,000,000 0 mismatches; compressor 1,000,000 0 mismatches; copy 1,000,000 0 mismatches; verify budget full: lowpass 65535/65535, ADPCM stereo/mono 32767 each, compressor 65535, copy 65535, mismatch=0/disabled=0. Mutation re-runs caught: R3-B1 negative-caching an ineligible (a7<4) kernel entry (sequence test fails at small follow-up large calls); R2-B1 cache state_gen/gen invalidation, negative cache inst_mask/lifted_gen invalidation, ADPCM a7 threshold, cached lifted_fn equality, cached disabled, cached MAX cap; R2-B2 partial-restore mutation; plus round-2 image-4 guard, plugin fn equality, image_id, shadow-compare skip, LS compare, layout guard, mismatch-no-disable and numeric mutations. Reviewer harness `r3_neg` A/B/C PASS.
- **`PS3_GPROF_TOP=64` usability:** (a) `hostprof_hist_top` was O(max^2 * slots) repeated selection; with `PS3_GPROF_TOP=64` and 2000 live buckets it cost 1.28 ms/row (~28 ms/s at 22 `[GPROF2]` rows/s). The single-pass insertion-sorted top-N keeps exact hits-desc/pc-asc order and costs 9.5 us/row (~0.2 ms/s), top-8 2.4 us/row; `tools/test_hostprof.py` checks 300-bucket top-64 ordering against brute force. (b) `tools/gprof_symbolize.py LOG --lifted <LIFT_OUT> [--thread 'spu-task img=4'] [--json]` aggregates `[GPROF2]` PCs by enclosing lifted function, resolving plugin PCs through the log's `[FMODLIFT] ... image N loaded ... (base 0x...)` lines against the natural-address plugin tables and static PCs through the image's lifted table; reports mean top-N share and the residual. Test `tools/test_gprof_symbolize.py` (synthetic tables/log, no game data).
- **v25 log per-block finding (tooling result, `.tmp/n9/audio/report.md` + symbolizer):** across 323 `spu-task img=4` rows (top-8 only), mean top-8 sum is 57.4% -> **42.6% residual unnamed** (named: DMA helper `0x181F4` 19.4%, wrappers/other ~20%, park 11.4%, lowpass 4.0%, copy 1.9%). The 42.6% residual is the next target; `PS3_GPROF_TOP=64` + symbolizer is in EXPERIMENTAL so one owner run will name it.
- **Tests/evidence (host, no game data in repo):**
  - `tools/test_fmod_kernels.py`: `equiv` (lowpass 2000 states live contract, compressor 1000 states full GPR+LS+pc, image-4 copy 300 states full GPR+LS+pc, image-4 indirect guard, stale content, warmed-cache stale invalidation, negative-cache invalidation on plugin load, lowpass/compressor layout guards, image-id collision, disabled plugin after warm cache, `PS3_FMOD_LIFT_ONLY`/`MAX` after warm cache), `verify` (`VERIFY=2`: stale under verify does not claim/serve; lowpass/compressor/copy each accept a matching reference then observe a corrupt reference and assert `mismatch`/`disabled` **unconditionally**, keep the reference result, and later calls use the lifted stub), `restore` (`VERIFY=1`: forced reference-chain failure after corrupting event/MFC/resident/channel/IRQ/overlay fields verifies the full-context restore), `defaults` (master only: lowpass runs, compressor/copy fall back), `only`, `max`, `off`.
  - `tools/test_fmod_adpcm_kernels.py`: 2944 structured + 1200 random ADPCM states vs independent reference; dispatcher unsafe-layout fallback, small-a7 threshold fallback (stereo a7=1 / mono a7=2 stay lifted), committed small->large->small sequence tests (A: same-ctx a7=4->2->4, B: fresh-ctx a7=2->4, C: a7=2->gen-bump->4; kernel must run again after any small call - R3-B1), verify/disable, off.
  - Scratch differential vs the **real lifted TUs** (review evidence, current lift outputs, not committed): lowpass 1M trials + 200k forced-overlap full-state 0 mismatches; compressor 1M full 128 GPR 0 mismatches; ADPCM stereo+mono 1M each (random tables/overlaps/wrap) 0 mismatches; image-4 copy 1M full-state 0 mismatches; 2000 real-lifted verified calls each 0 mismatches.
  - Committed test mutations re-run against this patch (reviewer list): dropping image-4 lifted_fn guard, plugin lifted_fn equality, image-id check, shadow compare (`cmp_mode` 0/1 skip), LS compare, plugin disabled, ONLY, MAX, or state_gen gate each makes the committed fixture fail. (Exact failing assertion lines recorded in MR.md; lowpass/compressor layout guard drops are covered by the `equiv` gate cases; ADPCM layout guard drop fails the ADPCM fixture.)
- **Rollback:** unset `PS3_FMOD_KERNELS` (kernels inert; only a cached-flag test on the trampoline hop); remove the `apply_patch` line + preflight entry from `dist-win.sh`, sentinels from `patchstack-lib.sh`, the patch file, `tools/gprof_symbolize.py` + its test, launcher/README/test_launchers changes, this row/section. `hostprof_hist_top` change is behavior-identical (top-N ordering). No relift.
- **Risk/limits:** live contracts for lowpass/ADPCM do not compare scratch `r2..r79` (documented call-site ABI; full-state fallback covers layout corners); plugin kernels rely on patch-34 content registration and patch-56/lift86 safety; copy loop needs the A818 entry precondition (gpr5 > 15 unsigned, as lifted A7F8 guarantees); no Windows/RTX or real-game run yet (`make pkg`/owner log required; verify 64 catches a mismatch and disables that kernel). Compressor/copy are intentionally default OFF pending a real-drain measurement; `PS3_GPROF_TOP=64` is set only in EXPERIMENTAL.
- **Review state:** round-1 verdict CONDITIONAL (B1 plugin guard, B2 Windows QPC overflow/per-call clock, B3 bench link list, B4 test coverage/overclaims) addressed; round-2 verdict CONDITIONAL (R2-B1 per-hop plugin-kernel resolve tax, R2-B2 partial verify-chain restore; R2-B3 comment/notes) addressed: O(1) hashed fn registry + per-entry cache + candidate/negative cache, ADPCM a7>=4 threshold, full-context restore, real-drain table above; round-3 verdict CONDITIONAL (R3-B1 negative cache poisoned ineligible ADPCM entry) addressed: eligibility-dependent rejections are never negative-cached, structural non-candidates only, sequence tests A/B/C added (mutation caught). Awaiting re-review.

## ps3recomp-lbp-rsxwait (patch 60; RSX-thread stalls)

- **Files:** `docker/patches/ps3recomp-lbp-rsxwait.patch` (`libs/video/rsx_vulkan_backend.c` only). Vulkan only, in `VK_PATCH_HASH`, no relift.
- **Evidence (owner log, EXPERIMENTAL, RTX 4070 SUPER):** the RSX thread is busy 590-910 ms/s; `[DRAW] mem=` costs a constant ~66 us per draw in every scene (300-520 ms/s) and fence waits take 260-330 ms/s while the GPU itself needs ~10 ms per frame.
- **Change A (always on):** `vk_eng_draw_batched` copied ~8 KB of constants per draw out of the mapped, probably write-combined, UBO. They now live in `s_g.ubo_cpu`; the unbatched path uploads them with `vk_eng_sync_ubo()`. That write-combined reads are the cause is inferred from the constant per-draw cost, not measured on the GPU.
- **Change B, `PS3RECOMP_VK_TEX_DEFER=1` (default OFF, ON in EXPERIMENTAL):** texture creation records its layout transition in the open batch; released ordinary textures are destroyed after the next fence wait (64-entry list, full list = old synchronous path).
- **Change C, `PS3RECOMP_VK_ASYNC_PRESENT=1` (default OFF, ON in EXPERIMENTAL):** one submission per present; `s_vk.pending` marks it in flight and `vk_fence_complete()` runs before the command buffer, rings, pools, retire lists or acquire semaphore are reused. Inactive when headless, dumping or reading back, or with `PS3RECOMP_VK_BATCH=0`.
- **Verified:** patch applies in the full stack; clang `-fsyntax-only` of the Linux/SDL branch. **Not verified:** the `_WIN32` branch, any build, the lavapipe ctests, validation layers, any real run. The gain is a projection from the log.
- **Rollback:** set both knobs to 0; for change A drop the `apply_patch`, preflight and hash entries plus the `patchstack-lib.sh` sentinels.
- **Review state:** self-reviewed only; no independent review (owner asked for no subagents).

## ps3recomp-lbp-spudisc (patch 61; bogus SPU function entries)

- **Files:** `docker/patches/ps3recomp-lbp-spudisc.patch` (`tools/find_spu_functions.py`). All backends, IN `PATCH_HASH`: lifted job modules change, so a `LBP_DIST_REUSE=1` tree relifts.
- **Problem:** `collect_duff_targets` read the constant-displacement long branch as a Duff ladder, and `collect_branch_targets` seeded the get-PC target. Straight-line code became one-instruction functions, each a trampoline hop; the hot DMA loop 0x10718 in `jobmod_a091e6316980_eC798` paid 12 hops per iteration, now 0. Real ladders (variable register add) are still scanned.
- **Verified (Python only, all 46 modules lifted with both versions):** the old version reproduces the shipped lift byte for byte; 18,273 -> 6,431 functions, 0 added, 0 unsupported; every remaining function has the same statement sequence as the old chunk chain (137,052 statements) except two that gain unreachable code after a return; all 13 jump tables found by an independent scan resolve completely before and after; `pm_wws` and the 23 SPU images lift byte-identically; addresses used by the native kernels (patch 51) are still entries.
- **Not verified:** capture replay, any build, any real run. An entry that was missed would fall back to the interpreter (`SPU_INTERP_UNLIFTED=1`). Behaviour difference: merged loops no longer pass a trampoline hop, so pending SPU interrupts are taken after the loop.
- **Expected gain:** ~1-2% fps (estimate from `[GPROF2]`).
- **Rollback:** remove the `apply_patch`, preflight, `PATCH_HASH` and sentinel entries; relift.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spufp3 (patch 62; cheaper exact SPU float helpers)

- **Files:** `docker/patches/ps3recomp-lbp-spufp3.patch` (`runtime/spu/spu_helpers.h`, `tools/test_spu_fp_diff.py`). All backends, not in `PATCH_HASH`/`VK_PATCH_HASH`, no relift.
- **Why:** the owner's profile is flat across float-heavy job loops, and earlier measurements put 76-96% of those loops in the float helpers.
- **What:** SPU singles truncate. The result is computed round-to-nearest together with its exact error (TwoSum for add, fused multiply-subtract for multiply); if it was rounded away from zero, 1 ulp is taken off. `fma` does the same in double. Denormal operands are flushed first, so junk integers in unused lanes no longer force the slow path. Lanes outside the proven range still go to the old exact path. `fa`/`fs` are inline.
- **CPU support:** the FMA3/AVX2 bodies are per-function `target` attributes selected by a constructor after CPUID/XGETBV; other CPUs use the SSE4.1 bodies. No compile flag changes, no contraction. Needs the default MXCSR (nearest, no FTZ/DAZ) on SPU threads.
- **Measured (Ryzen 5 5500, Linux ABI):** `fa` 5.1 -> 2.4 ns, `fm` 3.2 -> 2.0, `fma` 6.3 -> 4.9. Six real lifted loops of `jobmod_a091e6316980_eC798`: 10-37% less time, identical final state.
- **Verified:** 24M random/edge vectors x 6 ops (FMA3 and SSE paths), `tools/test_spu_fp_diff.py`, `tools/test_spu_fp_simd.py`; header compiles for `x86_64-pc-windows-msvc`. **Not verified:** any build, Windows timing, any real run.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries (63 is on top and must go too). No relift.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spuint (patch 63; vector integer/convert helpers, cheaper LS-store check)

- **Files:** `docker/patches/ps3recomp-lbp-spuint.patch` (`runtime/spu/spu_helpers.h`, `spu_context.h`, `spu_fmod_lift.c`, `spu_pm_native.c`, `tools/test_spu_ls_writers.py` (hook names), new `tools/test_spu_int_simd.py`). All backends, not lift-hashed, no relift.
- **Why:** `cwd/chd/cbd/cdd`, `mpy*`, `xsbh/xshw`, `roti`, `rotqmby*`, `rotq*bii`, `fsmbi` built their result in 1-8 byte stores. The next helper loads all 16 bytes, which cannot be store-forwarded. Chosen by reading `x86_64-pc-windows-msvc` code: on that target the plain compares, adds and logic ops already vectorise and are left alone.
- **What:** SSE4.1 forms and small constant tables; `fi` in 32-bit lanes (103 -> 35 instructions), `csflt` (91 -> 14, for scales that cannot leave the exponent range), `fcgt`/`fceq` (33 -> 22).
- **LS-store check:** every lifted store tested the global FMOD plugin range, and stores of unrelated SPUs inside it (LS 0x25200-0x38000) made a call that found nothing. Stores now first test whether this context owns a plugin instance or ever opened a partial load (`fmod_partial_open`); without either there is nothing to invalidate. Bulk writers keep the old check.
- **Measured (Linux ABI):** word/halfword insert-and-store 9.7 -> 3.6 ns, 32-bit multiply idiom 5.3 -> 2.3, int->float+scale 9.3 -> 3.4, `frest/fi/fnms/fma` 25.6 -> 22.0 (with patch 62).
- **Verified:** `tools/test_spu_int_simd.py` (8M vectors x 38 checks against the scalar definitions, gcc and clang, -O0, kill switch); `csflt` over all 2^32 inputs at scale 155. **Not verified:** any build, Windows timing, any real run.
- **Rollback:** compile with `-DSPU_NO_X86_INT_SIMD`, or drop the `apply_patch`, preflight and sentinel entries. No relift.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spumerge (patch 64; merged job-module functions, `--inline-hops`)

- **Files:** `docker/patches/ps3recomp-lbp-spumerge.patch` (new `tools/spu_merge.py`, `tools/spu_lifter.py`, `tools/lift_jobmods.py`, new `tools/test_spu_merge.py`). All backends, IN `PATCH_HASH` (**relift**). Only the 46 job modules change; `pm_wws`, FMOD and the EBOOT images are lifted as before.
- **Why:** every branch target starts a lifted function, so each branch between blocks returned to `SPU_DRAIN` and was called back through a pointer, and every register lived in memory across it.
- **What:** (1) contiguous blocks between call targets become one static function; a branch inside it sets `ctx->pc` and jumps, or takes the old hop when an interrupt is pending. (2) Every block entry keeps its `spu_func_X` symbol, so indirect branches and saved PCs resolve. (3) `brsl rX,.+4; ai rX,rX,8; bid/bie rX` becomes a direct hop. (4) Loops of register helpers and LS accesses keep registers in C locals, written back on every exit; loops with inner blocks only up to 32 registers (more spills and got slower).
- **Threads:** a hop was an opaque call, so it also forced a reload of `event_status` and local store. Merged hops and loop back edges carry a compiler-only fence; without it clang and gcc both turn a loop polling a word written by another thread into an endless loop (`test_spu_merge.py` covers this).
- **Native kernels:** `KEEP_HOP` in `lift_jobmods.py` keeps every address of `spu_pm_native.c` behind a real hop. A new native kernel must be added there; the test fails otherwise.
- **Diagnostics:** `[GPROF2]`, `SPU_PCHIST` and `ctx->steps` see fewer hops in job modules, so job PCs are coarser and step counts are lower than before.
- **Measured (Linux, clang, helpers forced to the Windows calling convention, random job states, all 46 modules):** total time 15.7% lower than patch 63, per-entry geometric mean about 5% lower (a same-against-same control run showed 0.0% bias in the total and 1.6% in the geometric mean, subtracted here). Not uniform: a few entries are 20-40% slower. With the lifted functions themselves also on the Windows calling convention (`xmm6`-`xmm15` callee-saved) the total was 18% and 22% lower in the two run orders: the per-block code pays those saves more often. This is job code only, not frame time.
- **Verified:** differential run of every block entry of all 46 modules, old lift against new (57,879 runs, 3 interrupt modes): registers, local store, access trace and hop sequence equal; 3,556 runs timed out and were not compared. An earlier build of the same harness caught three injected bugs. With the switch off the output is identical to patch 61's lift. Module code grows about 8%. **Not verified:** any full build, Windows timing, any real run.
- **Tried and dropped (no measurable gain):** `restrict` on `ctx` in the merged functions (identical code, `ctx` escapes into calls); locals for straight-line runs outside loops (code 20% larger, same time).
- **Rollback:** `LBP_JOBMOD_INLINE_HOPS=0 make dist-win` (forwarded to the container and part of the lift hash), or drop the `apply_patch`, preflight, hash and sentinel entries. Relift either way.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spudma (patch 65; SPU DMA bookkeeping)

- **Files:** `docker/patches/ps3recomp-lbp-spudma.patch` (`runtime/spu/spu_dma.h`, `runtime/spu/spu_channels.c`, new `tools/test_spu_dma_repeat.py`). All backends, not lift-hashed, no relift, no knob.
- **Why:** owner logs show about 500k MFC commands/s from five SPU threads. Each one wrote the same three watchdog globals. Most of the DMA time is the copy itself (561 of 590 ns per command at the logged sizes with 5 threads) and is not changed here.
- **What:** (1) repeat watchdog: each SPU counts its own run, a shared token (transfer + generation) is written only when a repeat starts or ends. It never reports earlier than the old counter would, and at most one transfer later for a lone SPU. (2) `spu_dma_has_poison` compares 64 bytes per step, same result. (3) `spu_smc_microstep` (about 55k calls/s, register save/restore stubs) tests `stqd`/`lqd` first and loads the word at once.
- **Measured (Linux, 5 threads):** 16-byte DMA 104 -> 79 ns, logged sizes about 600 -> 575 ns, 80-move stub 415 -> 295 ns. Estimated below 1% of SPU job-thread time in heavy scenes (about 25 ms/s of 3,700 ms/s in the owner's log).
- **Verified:** `test_spu_dma_repeat.py` (three threads in scripted order against the old counter, several seeds, clang and gcc), `test_spu_dma_fast.py`, `test_spuchan.py`, `test_spu_smc_lqa_stqa.py`. **Not verified:** any build, Windows timing, any real run.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spushufb (patch 66; one step less per x86 `shufb`)

- **Files:** `docker/patches/ps3recomp-lbp-spushufb.patch` (`runtime/spu/spu_helpers.h`). All backends, not lift-hashed, no relift, no knob.
- **What:** `pshufb` already gives 0 where the selector has bit 7 set, and the constant table is 0 for all other selectors, so an OR replaces the compare and blend.
- **Measured (46 job modules, Linux):** 0.3-0.6% less total time in four runs, two per order.
- **Verified:** 20M vectors against `spu_shufb_ref`, clang and gcc; `tools/test_spu_simd.py`. **Not verified:** any build, any real run.
- **Tried and dropped:** explicit vector forms for `a/ai/sf/and/or/il/ceq/shli` and similar. They remove most split stores but were 1-7% slower in total: clang's lane loops keep a fast scalar copy of the address lane.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spucall (patch 67; inline return half of lifted SPU calls)

- **Files:** `docker/patches/ps3recomp-lbp-spucall.patch` (`runtime/spu/spu_helpers.h`, `tools/spu_merge.py`, `tools/test_spu_merge.py`, `libs/spurs/cellSpurs.c`). All backends. In `PATCH_HASH`: relift.
- **What:** every lifted `brsl`/`bisl` is followed by `spu_drain_call` and `spu_img_restore`. When the callee simply returned (no pending transfer, pc at the return address, depth below the limit, no FMOD self-check, flags initialised) the first only publishes the pc sample and clears `drain_ret_pc`; that case is now inline. Everything else still calls the real function. `spu_img_restore` is one assignment and is inline too. Only modules lifted with `--inline-hops` use them (macros emitted by `spu_merge.py`).
- **Recursion guard:** patch 64 keeps hops inside a function, so a merged function could recurse without passing the drain loop's depth check. Merged functions now check `host_depth` on entry. Their frames reach about 2.4 KB on the Windows target, so 2000 nested calls no longer fit the workers' 1 MB stack; the SPURS SPU workers now reserve 16 MB (reserved, not committed). No such recursion was seen in the logs; this is a precaution.
- **Measured (Linux):** a call to an empty leaf 5.6 -> 2.9 ns (hostprof on: 6.6 -> 3.3). All 46 job modules with the Windows calling convention: 0.8% and 1.0% less total time in the two run orders, 0.7-1.4% geomean. Job code only, not frame time.
- **Verified:** differential against the patch 64 lift and against the unmerged lift, 57,879 runs each: 0 mismatches (about 3,550 timeouts each not compared; no run reached the depth limit; the guard is covered by an endless recursion in `tools/test_spu_merge.py`, which fails without it). `tools/test_spu_pm_native.py` with the real lifted functions, 20/20. **Not verified:** any build, any Windows timing, any real run.
- **Rollback:** drop the `apply_patch`, preflight, `PATCH_HASH` and sentinel entries. `-DSPU_NO_INLINE_CALL` turns off the inlining alone.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spuins (patch 68; insertion shuffles and cheaper local-store access)

- **Files:** `docker/patches/ps3recomp-lbp-spuins.patch` (`tools/spu_lifter.py`, `tools/spu_merge.py`, `runtime/spu/spu_helpers.h`, `runtime/spu/spu_context.h`, tests). All backends. In `PATCH_HASH`: relift.
- **Insertion shuffles:** 35% of the `shufb`s in the job modules use a mask made by `cbd/chd/cwd/cdd` or `cbx/chx/cwx/cdx` earlier in the same basic block. Such a mask keeps `b`'s own bytes and never holds a special selector, so `spu_shufb_ins` needs one lookup and a blend. The lifter tracks the mask registers and forgets them at a label, a call, or anything that is not a plain helper assignment or a store. Applies to every lifted SPU image.
- **Local-store base:** stores may alias the context, so clang reloaded `ctx->ls` for every access. Merged job functions read it once on entry. A job's `ctx->ls` never changes while its code runs; the only code that rewrites it is the FMOD kernel fallback, which runs FMOD functions and puts back the same pointer.
- **FMOD gate:** the two adjacent words tested after every store are compared as one 64-bit word.
- **Measured (Linux, 46 job modules, Windows calling convention):** 2.2% and 2.7% less total time in the two run orders against patch 67; geomean 0.981 and 1.002 (second-slot bias favours the second module). Insertion shuffles alone 1.3%. Job code only, not frame time.
- **Verified:** all insertion masks against `spu_shufb_ref`, clang and gcc, SIMD and scalar builds; differential of the lift against patch 64's, 57,879 runs, 0 mismatches (3,555 timeouts not compared); `test_spu_pm_native.py` with the real lifted functions 20/20. **Not verified:** any build, any Windows timing, any real run.
- **Tried and dropped:** running SPU threads with MXCSR set to round toward zero, so that `fa/fm/fma` become one instruction plus a range check. At most 4% of job code on this benchmark, and every other float operation on those threads would have to be correct in that mode; a miss would give silently wrong numbers.
- **Also tried and dropped (same benchmark, both run orders):** `restrict` parameters for the context and the local-store base of merged functions, 0.5-0.8% and 3% more code, with correctness resting on how the compiler treats escaped pointers; building the job modules for AVX2, 0.3-2.4%, which would exclude older CPUs.
- **Patches 64-68 together:** 18% and 27% less total job-module time in the two run orders against the unmerged lift (which already had patch 66's `shufb`). The entries that got slower add up to 0.4% of the total.
- **Rollback:** drop the `apply_patch`, preflight, `PATCH_HASH` and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-audiostretch (patch 69; output pump for a late guest mixer)

- **Files:** `docker/patches/ps3recomp-lbp-audiostretch.patch` (new `libs/audio/audio_stretch.h`, new `tools/test_audio_stretch.py`, `libs/audio/cellAudio.c`, `runtime/diag/hostprof.h`, `runtime/ppu/tests/boot_main.cpp`). All backends, not lift-hashed, no relift. Knob `PS3_AUDIO_STRETCH=1`; default OFF, ON in `LittleBigRecomp-EXPERIMENTAL.bat`.
- **Why:** in the owner's win-v25 log the host output is healthy (188 blocks/s, no underruns) but FMOD delivers only 32-81% of the blocks in the level. Each missing block was played as 5.3 ms of silence between good blocks.
- **How FMOD behaves when late (read from the EBOOT):** `func_004812BC` turns `readIndex` changes modulo 8 into a cursor; `func_0047EC58` mixes until its fill counter equals the cursor it captured; the write slot is FMOD's own block counter modulo 8. A mixer that is 8 blocks behind therefore sees cursor == fill, does nothing, and 43 ms of audio is lost for good. Simply waiting on an unwritten slot would deadlock for the same reason.
- **What:** consumed slots carry a mark (guest bytes `80 00 00 01` in the last frame, a denormal the SPU cannot compute), so "not written" differs from "silent". Once a port has kept a lead of 3 blocks for 4 reads it is armed: the index step that would land on an unwritten slot is published only when that slot is written, so FMOD always has a block due and is never lapped. The output is stretched 1.13x / 1.3x / 1.6x when 3 / 2 / 1 blocks are left, and extended by repeated, waveform-matched periods (256-768 frames, cross-faded) when none is.
- **Limits:** a port that delivers nothing for 80 ms (21 ms if another port still delivers) is disarmed and gets the old behaviour. Ports that write just in time, or never, are never armed. All ports share the pump, so movie audio slows with the FMOD port if that one is late.
- **What it does not do:** it does not make the mixer faster. At 60% of real time music plays at 60% speed, at the right pitch and without holes.
- **When the mixer keeps up:** nothing is inserted and no latency is added; the samples are those of the knob-off path.
- **Diagnostics:** `[AUDIO-STRETCH] inserted_frames/s speed holds/s giveups/s`, printed after `[AUDIO]` (`PS3_HOSTPROF=1`) only in seconds with activity. `speed` is the share of real time the mixer delivered. With the knob on, `guest_zero/s` no longer counts late blocks of an armed port.
- **Verified:** by reading only. `git apply` on top of patch 68 reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, `tools/test_audio_stretch.py` (written, never run), any real run.
- **Rollback:** `PS3_AUDIO_STRETCH=0`, or drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-fmodgate (patch 70; cheap FMOD plugin content gate)

- **Files:** `docker/patches/ps3recomp-lbp-fmodgate.patch` (`runtime/spu/spu_fmod_lift.c`, `tools/test_spu_dma_fast.py`). All backends, not lift-hashed, no relift. Knob `PS3_FMOD_GATE_COPY=1`; default OFF, ON in `LittleBigRecomp-EXPERIMENTAL.bat`.
- **Why:** the FMOD mixer runs its DSP plugins from one local-store overlay area. In the owner's log images 65, 72 and 79 (LS `0x25360`, `0x253B0`, `0x253E0`) are served in the same phases at overlapping addresses, so they replace each other all the time. Every load ran `spu_workload_fingerprint()` (FNV-1a, one dependent multiply per byte) over the whole code segment, up to 25,648 bytes for image 69. A load also advances the context's gate generation, so every other resident plugin was hashed again at its next call. Patch 58 removed the 256-byte hash on ordinary GETs, not this one.
- **What:** the first time a segment matches `gate_fp` it is copied, and the copy itself is hashed before it is published. Later checks (load, multi-GET completion, re-check after an invalidation, self-check lookups, the 256-byte signature) are a `memcmp` with that copy.
- **Same decisions:** equal bytes give the same hash; different bytes are refused, as before except for a 64-bit hash collision, where the compare is the stricter answer. Invalidation, instance and generation handling are unchanged.
- **Expected effect:** estimated, not measured. FNV costs about 4 cycles per byte and `memcmp` a small fraction of one. The number of plugin loads per block is not known from existing logs; `[FMODGATE]` now reports it.
- **Diagnostics:** `[FMODGATE] plugin_loads compared hashed hash_kb`, printed with `[FMODLIFT]` (about once a second) while the knob is on. After start-up `hashed` should be 0.
- **Verified:** by reading only. `git apply` on top of patch 69 reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation; the new cases in `tools/test_spu_dma_fast.py` (state and stderr equal with the knob on and off, signature-only match still refused); any real run.
- **Rollback:** `PS3_FMOD_GATE_COPY=0`, or drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-fmodmerge (patch 71; merged FMOD mixer and plugin functions)

- **Files:** `docker/patches/ps3recomp-lbp-fmodmerge.patch` (`tools/spu_merge.py`, `tools/spu_lifter.py`, `tools/build_spu_workloads.py`), repo `tools/lbp_fmod_lift.sh`, `docker/scripts/dist-win.sh`, `docker/scripts/container/dist-win.sh`. All backends, IN `PATCH_HASH` (**relift**).
- **Why:** the FMOD mixer task is the audio bottleneck, and its lifted code (image 4 = `spu_0003`, plus the DSP plugins) still returned to the drain loop at every branch between blocks. Patch 64 removed that for the 46 job modules only.
- **What:** (1) `spu_merge` understands `--plugin-base-rel` code: each function reads `ctx->ls_base` once and uses `SPU_PB(n)` / `SPU_PL(n)`. The base is constant while a function runs, because every call bracket restores it. (2) `build_spu_workloads.py` takes `SPU_INLINE_HOPS_IMAGES="IMAGE[=ADDR,...];..."`; `dist-win.sh` sets it for `spu_0003_at_007D8580`. (3) `lbp_fmod_lift.sh` passes `--inline-hops` for every plugin.
- **Native kernels (patch 59):** a kernel runs at the hop to its entry, and its self-check stops at the hop to an exit, so entries and exits of the plugin kernels stay behind real hops. The list is in `lbp_fmod_lift.sh` and must follow `s_kernels[]`.
- **Changed on purpose:** the mixer's copy loop `0xA818`/`0xA828` is merged (only its exits are kept), so `PS3_FMOD_KERNEL_COPY=1` (default OFF) mostly has nothing to replace. Set `LBP_FMOD_INLINE_HOPS=0` to use that kernel.
- **Diagnostics:** `[GPROF2]` PCs for image 4 and the plugins are coarser, as for the job modules.
- **Expected effect:** not measured. Patch 64 measured 15.7% less time on job modules; the mixer may differ.
- **Verified:** nothing beyond `git apply` reproducing the edited tree. Not lifted, compiled, tested or run (owner decision). A lift or compile error is possible.
- **First check after a build:** `[FMODLIFT] mismatch=0`, no `[FMODLIFT] MISMATCH` or `[FMODKERNEL] MISMATCH`, no `[FMODLIFT] SAFETY`. Plugins are self-checked by `PS3_FMOD_LIFT_VERIFY`; the mixer image has no self-check, so listen for wrong sound.
- **Rollback:** build with `LBP_FMOD_INLINE_HOPS=0`, or drop the `apply_patch`, preflight, hash and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-ppuvmx (patch 72; vector forms of the PPU vector float helpers)

- **Files:** `docker/patches/ps3recomp-lbp-ppuvmx.patch` (`runtime/ppu/ppu_vmx.h`, new `tools/test_ppu_vmx_simd.py`). All backends, not lift-hashed, no relift, no knob. Every lifted PPU file includes the header, so all of them recompile.
- **Why:** each lifted VMX float instruction loaded its operands byte by byte, worked on one lane at a time and called `fmaf()`, `sqrtf()` or `ldexpf()` per lane. The lifted game has about 24,000 `vmaddfp`, 6,900 `vaddfp`, 3,000 `vnmsubfp` and 2,400 `vsubfp`.
- **What:** SSE2 for all of them; the fused multiply-adds use FMA3 when CPUID and XGETBV report it (one flag per file, asked on first use) and the old code otherwise. The old definitions stay as `vmx_X_ref`; an operation that meets a NaN, or a saturating `vctsxs`, runs them. `-DVMX_NO_X86_SIMD` turns the new forms off.
- **Same results by design:** add, sub, div, sqrt and FMA are correctly rounded in both; VSCR[NJ] flushing, the sign of zero in max/min and `vnmsubfp`, VSCR[SAT] and CR6 follow the reference.
- **Expected effect:** unknown. In the owner's log `[GPROF2]` addresses for PPU threads are stamped at HLE calls and syscalls only, so they do not say how much time goes to vector code. It helps the PPU thread, not the SPU jobs the main thread waits for.
- **Verified:** by reading only. `git apply` on top of patch 71 reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation with any compiler, `tools/test_ppu_vmx_simd.py` (written, never run), any real run.
- **Rollback:** `-DVMX_NO_X86_SIMD`, or drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-hlefast (patch 73; constant-time firmware import dispatch)

- **Files:** `docker/patches/ps3recomp-lbp-hlefast.patch` (`runtime/ppu/ppu_hle.cpp`, `runtime/ppu/ppu_loader.cpp`, `runtime/ppu/tests/test_hle.cpp`). All backends, not lift-hashed, no relift, no knob.
- **Why:** `ps3_hle_call()` walked the 78 context handlers and then the table of about 1,200 NIDs on every import call. The owner's log shows about 23,000 calls a second (`[PACE] pump/s`), roughly 830 a frame. `sceNpUtilCmpNpId`, one of the calls the main thread makes most, is near the end of the table. `hle_ms` in `[FRAMEBRK]` does not show this cost: the in-flight name it samples is set after the lookup.
- **What:** (1) a 4,096-slot cache of NID -> place, one atomic 64-bit word per slot, filled by the first walk. The first registration still wins and context handlers still outrank the table: registering one drops the slot of its NID. Unresolved NIDs are never cached. (2) `ppu_prof_resolve_host()` keeps 64 call sites per thread besides the last one (patch 53), which missed whenever a loop alternated between two imports.
- **Assumption:** handlers are registered at boot, before guest threads run. A context handler registered while another thread is resolving the same NID for the first time could be missed.
- **Expected effect:** estimated, not measured: 0.4-0.7 ms of a 37 ms frame, mostly on the main thread.
- **Verified:** by reading only. `git apply` on top of patch 72 reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, the new cases in `runtime/ppu/tests/test_hle.cpp`, `tools/test_profhot.py`, any real run.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-ppugate (patch 74; smaller guest load/store gate) + littlebigrecomp-win-ppufast (slot 75; per-call overhead)

- **Files:** `docker/patches/ps3recomp-lbp-ppugate.patch` (`tools/ppu_lifter.py`, `runtime/ppu/ppu_loader.cpp`, `runtime/ppu/ppu_vmx.h`, `runtime/ppu/tests/test_ppu_store_fastpath.cpp`, `tools/test_ppu_store_fastpath.py`) and `docker/patches/littlebigrecomp-win-ppufast.patch` (`CMakeLists.txt`, `tools/add_fn_trace.py`, `src/port/fn_trace.c`). All backends, both IN `PATCH_HASH` (**relift**), no runtime knob.
- **Why:** measured in the object files of the last build here (2026-12-15, one of 48 lifted PPU files, 3,000-odd functions): 23,331 on-demand TLS guards, 33,516 reads of `vm_inline_ok`, and an unwind frame plus a lookup in a 3 MB probe table in each function. The sources have about 508,000 guest loads, 2.2 million guest stores (mostly unrolled `memset`/`memcpy` tails repeated for each entry point) and 141,000 calls followed by a trampoline check. That build predates the inline stores of `storefast`, which put the old, larger gate at each store as well.
- **Load/store gate (74):** `vm_inl_ok()` read `vm_inline_ok`, `ppu_hle_inject_base` and `ppu_vm_size` and compared the address four times; a store also read `g_barrier_sync_watch`, `g_null_sweep_hi` and two bytes of the lock-line bitmap. `boot_main.cpp` always sets `ppu_vm_size = 0` (whole 32-bit space backed), so with `PPU_VM_FULL_SPACE` a load needs `ea - 0x10000 < vm_inline_span` and the ref-poll word test, and a store the same range test and one bitmap byte. Without the define the old terms stay (tests, other ports).
- **Diagnostics:** the variables that turned the inline paths off still do. `SPU_ATOM_EA` and `PS3_NULL_SWEEP`, which arm what the store gate used to test at run time, are read at start-up and also turn the loads off.
- **Straddling stores:** a store across two 128-byte lines now always takes the out-of-line path, which does what it did before.
- **Fused multiply-add (74):** about 3,000 sites called the C library. NaN handling is unchanged. The CPUID answer is now remembered when it is "no": patch 72 ran CPUID again for every vector multiply-add on a CPU without FMA3.
- **Per-call overhead (75):** `/clang:-fno-ms-tls-guards` for the lifted PPU files, as patch 35 did for the SPU ones (the only such variable is a plain pointer in a static-CRT exe), and `FN_PROBE`/`FN_DUMP_AT` compiled out unless the build sets `LBP_FN_PROBES=1`. The function-entry ring (`FN_TRACE_AT`, `FN_TRACE_EXIT`) stays. A build without the hooks says so when `FN_PROBE` is set.
- **Expected effect:** not measured. It speeds up PPU code on every guest thread. In heavy scenes about 40% of the main thread's time is waiting for SPU jobs, which this does not shorten.
- **Verified:** `git apply` of both patches in order (75 also on top of `vkcond`), the output of `add_fn_trace.py` on a dummy file, Python syntax. **Not verified (owner asked for no builds or test runs):** lift, compilation, `tools/test_ppu_store_fastpath.py` (now also covers the full-space gate), any real run.
- **Rollback:** drop the `PPU_VM_FULL_SPACE` line in `littlebigrecomp-win-ppufast.patch` for the old gate terms, or remove both `apply_patch` lines with their preflight, hash and sentinel entries. If 74 goes, 75 may stay: the define then does nothing.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spufma (patch 76; shorter SPU fused multiply-add, inline DMA parameter writes)

- **Files:** `docker/patches/ps3recomp-lbp-spufma.patch` (`runtime/spu/spu_helpers.h`, `tools/spu_merge.py`, `runtime/spu/tests/test_spu_fp_diff.c`). All backends, IN `PATCH_HASH` (**relift**), no knob.
- **Why (owner log win-v25, heavy scene, per second):** SPU job modules compute for about 3.4 s spread over 5 lanes, and the main thread waits for them. The 46 modules have 3,900 `fma/fms/fnms` sites against 2,300 each for `fm` and `fa`/`fs`; patch 62 measured `fma` as the slowest of them (4.9 ns against 2.0 and 2.4). There are 3.06 million channel writes, of which about 2.2 million only store a DMA parameter.
- **`fma`:** patch 62 multiplied and added in double, then ran TwoSum and a sign test for every operation, about eight dependent steps. Now one `vfmadd` gives the same double. Cutting it to 24 bits can only be wrong if it was rounded onto a 24-bit value, that is, if its low 29 bits are zero and the sum was not exact. Lanes with a zero operand are always exact. The remaining lanes with zero low bits, and results outside the normal range, go to the old body, now `spu__x86_fma_err`.
- **When it does not help:** results that are exact without any zero operand (small whole numbers) now cost the short path and then the old one.
- **CPUs without AVX2/FMA3:** unchanged SSE4.1 body.
- **Channel writes:** in modules lifted with `--inline-hops` (job modules, FMOD mixer and plugins), writes to `MFC_LSA`, `MFC_EAH`, `MFC_EAL`, `MFC_Size`, `MFC_TagID` and `MFC_WrTagMask` are one test and one store. `MFC_Cmd` and everything else still call the runtime. While an FMOD self-check runs, all writes call it.
- **Diagnostics:** `[PMWAIT] wrch/s` and `SPU_CHHIST` no longer count those parameter writes; `mfccmd` and `wrch_tagupd` are unchanged.
- **Expected effect:** not measured. Channel writes: roughly 1% of job time, from the per-call cost measured for patch 35. `fma`: depends on the job.
- **Verified:** the argument above on 300,000 random and boundary cases in a Python model with exact fractions (0 wrong on the short path; 20,830 cases that needed the correction were all handed on). `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, `tools/test_spu_fp_diff.py` (now with boundary cases), `tools/test_spu_merge.py`, lift, any real run.
- **Rollback:** `-DSPU_NO_INLINE_CALL` turns the inline writes off (and patch 67's inline calls); for `fma`, drop the `apply_patch`, preflight, `PATCH_HASH` and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-aamask (patch 77; RSX sample mask, the empty Pod)

- **Files:** `docker/patches/ps3recomp-lbp-aamask.patch` (`libs/video/rsx_draw_engine.c`, `rsx_fp_decompiler.c/.h`, `rsx_dispatch.c`, `tests/test_rsx_framebuffer_srgb.c`), EXPERIMENTAL launcher, README. All backends, not in `PATCH_HASH`, no relift.
- **Symptom (owner, win-v28, 2026-12-23):** after the first level the Pod shows only the PS3 controller; no Pod, no space.
- **What the log shows (`errors-13233410-1153.log`, from t=420s):** about 200 draws a frame are issued, GPU time is 9 ms, and there are no failed pipelines among those logged, rejected textures or vertex-texture warnings. The scene is submitted but not visible.
- **Suspected cause:** the engine never read register 0x1D7C. The game function at 0x0017F7DC takes a flag; when set it writes sample mask 0x5555 (`li r7,21845` at 0x0017F824) and sets stencil reference bit 0, otherwise mask 0xFFFF. The mesh code at 0x001A3BAC passes bit 0 of a per-object byte. With 2x antialiasing the layer covers one sample of each pixel and the other sample keeps what is behind. The engine draws these targets at sample resolution (2560x720), so an ignored mask lets the layer overwrite colour, depth and normals of both samples. Another LBP1 port found the same register behind missing hub backdrops (`logs/LBP1_PORT_LESSONS.md` 5.9).
- **Change:** when antialiasing is enabled in the register, the target has 2 or 4 samples a pixel and the mask excludes some, the fragment program discards the excluded samples. The mask and grid travel in the unused `fp_alpha.yzw`. Such programs are separate pipelines, keyed by exact text in the shader cache; all other programs and keys are unchanged.
- **Assumption:** mask bit 0 is the left sample. If it is the other one, the picture is still see-through but the game's lighting of the two layers could be swapped.
- **Diagnostics:** `[rsx engine] sample mask 0x5555 on a 2560x720 target ... applied` (or `IGNORED` with the knob off), first four times.
- **Verified:** disassembly of the game functions; `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, the Pod itself.
- **If the Pod is still empty:** no `sample mask` line means the Pod does not use it and the cause is elsewhere. Then capture a frame there with `RSX_ENGINE_PASS_DUMP=<dir>`, `RSX_ENGINE_PASS_DUMP_AFTER=<seconds>` and `RSX_ENGINE_PASS_DUMP_DRAWS=1`. Vulkan vertex textures and user clip planes (0x1478) are also not implemented.
- **Owner result (2026-12-23):** with `=1` the Pod's side windows look right. EXPERIMENTAL sets it again.
- **Rollback:** `PS3RECOMP_RSX_SAMPLE_MASK=0`.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-fpscap (patch 78; 30 fps cap)

- **Files:** `docker/patches/ps3recomp-lbp-fpscap.patch` (`libs/video/cellGcmSys.c`, `runtime/ppu/tests/boot_main.cpp`), EXPERIMENTAL launcher, README. All backends, not in `PATCH_HASH`, no relift.
- **Why:** LBP advances its simulation once a frame and expects 30. In `errors-13233410-1153.log` (win-v28) the guest queued 40-45 flips a second in most seconds, so the game ran up to about 1.4 times too fast.
- **Why the game's own limiter did not hold:** its vblank handler (0x00379AE4) counts down from an interval (0x00881E2C, initially 2) and then sets GCM label 65 to 1. The frame function (0x0037B780) queues, before each flip, an RSX semaphore wait for label 65 = 1 and a write back to 0. The FIFO walker skips semaphore ACQUIRE unless `GCM_SEMA_ACQUIRE=1`.
- **Change:** `cellGcmResetFlipStatus` (the start of a guest frame) records the vblank count; `cellGcmTickFlip` reports the flip as done only once the frame has lasted `PS3_VBLANK_HZ / PS3_FPS_CAP` vblanks (2). The guest waits in its own loop (0x00379EB8: poll, sleep 300 us). No new thread, sleep or lock. Frames that already take longer are not delayed.
- **Why not `GCM_SEMA_ACQUIRE=1`:** it blocks the FIFO for good on any label nobody writes, and flip status would still turn done at the next vblank before the held flip ran, so frames could pile up in the FIFO.
- **Exact rate:** the legacy beat is about 62.5 Hz, which gives about 31 fps; EXPERIMENTAL therefore also sets `PS3_VBLANK_HZ=60`.
- **Limits:** a cap cannot speed up scenes below 30 fps; the game still runs in slow motion there. It applies everywhere, menus included. No effect with `PS3_FLIP_IMMEDIATE=1`.
- **Audio:** in that log the output had one underrun in 512 logged seconds, so the frame rate was not starving the mixer. The cap keeps game events in step with real-time sound and frees CPU time in light scenes.
- **Check:** `[PACE] fps_cap=30` at startup, then `flips_queued/s` at about 30 instead of 40-45. `present/s` may be higher because repeated presents are counted.
- **Verified:** disassembly of the game functions; `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** `PS3_FPS_CAP=0` (and `PS3_VBLANK_HZ=0` for the old beat).
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-presentonce (patch 79; no duplicate presents)

- **Files:** `docker/patches/ps3recomp-lbp-presentonce.patch` (`runtime/ppu/tests/boot_main.cpp`), EXPERIMENTAL launcher, README. All backends, not in `PATCH_HASH`, no relift.
- **Symptom (owner, win-v29, 2026-12-23):** with `PS3_FPS_CAP=30` the game still looked capped at 60, and physics were still fast. No v29 log was available.
- **Cause of the 60 reading (from code):** `vblank_ticker` drains the FIFO, which runs a flip and sets both the flip count and the pending flag. The flip-count branch presents the frame but leaves the flag set, so the next loop presents it again. The win-v28 log shows about 60 `frames/s` for 42 `flips_queued/s`.
- **Change:** that branch clears the flag. No drain runs between the two presents, so the dropped one showed the same frame.
- **Not explained:** the fast physics. The game runs its physics step loop (0x00014E94) from the frame loop, normally once a frame. A v29 log is needed: `flips_queued/s` about 30 means the cap works and steps per frame are the question; higher means the cap is bypassed.
- **Verified:** `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** `PS3_PRESENT_ONCE=0`.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-pipecap (patch 80; missing objects, empty Pod)

- **Files:** `docker/patches/ps3recomp-lbp-pipecap.patch` (`libs/video/rsx_vulkan_backend.c`, `libs/video/rsx_draw_engine.c`). Not in `PATCH_HASH`, no relift, no knob.
- **Symptom (owner):** many objects and overlays missing in the level; earlier, an empty Pod after the first level.
- **Cause:** `VK_ENG_MAX_PIPE` was 512 while the engine keeps up to 8192 pipelines and never evicts any. When the table is full, `pipeline_create` returned 0 without a log line, the engine cached that failure, and every draw with that material was dropped until exit.
- **Evidence (`errors-13233410-1153.log`):** the `pl=` counts in `[RSX vulkan][STATS]` add up to exactly 512 by t=360s and stay there until the end at about 520 s. The owner reached the Pod at about 420 s, so all materials first seen there were dropped. This is a stronger explanation of the empty Pod than patch 77's.
- **Limit of the evidence:** `errors-14284903-7052.log` (win-v29) ends after about 115 s with about 260 pipelines, under the limit. Objects missing that early have another cause; compare with `PS3RECOMP_RSX_SAMPLE_MASK=0`.
- **Samplers:** the table held 64 and then used a default sampler. Raised to 512. Whether LBP reached 64 is not known.
- **Cost:** about 2 MB of static memory; more live pipelines in the driver.
- **Diagnostics:** `PIPELINE TABLE FULL`, `SAMPLER TABLE FULL` and `SURFACE TABLE FULL`, once each. None should appear.
- **Verified:** `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-vkfpsui (patch 81; display-only FPS overlay)

- **Files:** `docker/patches/ps3recomp-lbp-vkfpsui.patch` (new `libs/video/rsx_fps_stats.c/.h`, new `libs/video/rsx_vulkan_imgui.cpp/.h`, new `libs/video/imgui/**` (13 Dear ImGui v1.90.9 files, bit-identical upstream), `libs/video/rsx_vulkan_backend.c`, `CMakeLists.txt`). Vulkan only in effect; applies to both backends. Not in `PATCH_HASH` or `VK_PATCH_HASH`, no relift.
- **Why:** the Win32 window title carried FPS/draws/size, which is awkward to read and absent elsewhere; the overlay puts the same numbers (plus 1% low / p95 / p99 and a 1 Hz FPS graph) on the frame itself, where they scale with the window and show up in captures.
- **Overlay:** a borderless, input-less, auto-sized Dear ImGui window pinned 8 px from the top-right (`SetNextWindowBgAlpha(0.45)`): `FPS <fps> | draws <draws>`, `1% low / 95% / 99% FPS` (`--` until 10 frame intervals exist), then a 200x44 `PlotLines` graph of the 1 Hz history (hidden until 2 samples). Default 13 px embedded font; no font file, no `imgui.ini` (`IniFilename = NULL`).
- **Where it is drawn:** in `vk_present_window()`, after the frame's batch/pass is closed and after the pre-blit colour barrier, and before the swapchain barrier/blit: `BeginRenderPass` on the existing `s_vk.render_pass` / `s_vk.framebuffer` (RGBA8+depth, `LOAD`/`STORE`, `GENERAL`, subpass 0, `clearValueCount = 0`), `rsx_imgui_render`, `EndRenderPass`, then `vk_barrier_image` so the colour writes are ordered before `vkCmdBlitImage`. Because the blit reads `s_vk.color`, the box scales with the window; no swapchain/render-pass changes.
- **Stats:** `rsx_fps_stats` collects 600 present-to-present intervals in µs (new `vk_now_us()`: QPC on Windows, `CLOCK_MONOTONIC` on POSIX); `rsx_fps_stats_push` after a successful `vkQueuePresentKHR`, snapshot + 1 Hz history copy cached at 4 Hz (250 ms) into `s_vk.overlay_view`. `draws` is `s_vk.last_draws`.
- **Title:** the Win32 `SetWindowTextW` titlebar stats block and its `fps_t0`/`fps_frames` state are removed; `CreateWindowExW` still uses `win_title`.
- **Knob/lifecycle:** `PS3RECOMP_VK_OVERLAY` default ON; `0`/`false`/`no`/`off` disables (no ImGui calls, no stats). Lazy init on the first windowed present, after `vk_fence_complete()` and before any command buffer records (the font upload in `ImGui_ImplVulkan_CreateFontsTexture()` submits and waits on the queue); it creates its own descriptor pool (`FREE_DESCRIPTOR_SET_BIT`, 2 sets) and cannot reuse `s_vk.desc_pool`. Init/load failure logs once, destroys what it made and leaves the overlay off; the game keeps running. Headless and minimized paths never init. Shutdown (after the hold loop and device idle) calls `rsx_imgui_shutdown`/`ImGui_ImplVulkan_Shutdown` then destroys its pool, before the shared device objects.
- **No static Vulkan import:** `imgui_impl_vulkan.cpp` and the shim compile with `IMGUI_IMPL_VULKAN_NO_PROTOTYPES`/`VK_NO_PROTOTYPES`; `ImGui_ImplVulkan_LoadFunctions` resolves all 64 entry points through a loader in the shim (device/instance proc addr first, then the loader DLL's exports for the swapchain/surface helpers a headless device never enables). `UseDynamicRendering` stays false (no `VK_KHR_dynamic_rendering` needed).
- **CMake:** inside `if(PS3RECOMP_RSX_VULKAN_ENABLED)`: `PS3RECOMP_IMGUI_SOURCES` (the five upstream `.cpp` + `rsx_vulkan_imgui.cpp`) appended to `HLE_SOURCES`; `-w` on the five upstream files only (the shim and all our code stay under `-Wall -Wextra`); `IMGUI_IMPL_VULKAN_NO_PROTOTYPES` on `imgui_impl_vulkan.cpp` and the shim; `IMGUI_DISABLE_WIN32_DEFAULT_IME_FUNCTIONS` on `imgui.cpp` only (display-only overlay has no text input; under clang-cl `_MSC_VER` it would otherwise compile the Win32 IME default and import `imm32.dll`, which the packaging DLL whitelist rejects); private include dirs `libs/video/imgui` and `libs/video/imgui/backends`. `rsx_fps_stats.c` is picked up by the existing `libs/video/*.c` glob.
- **Verified:** `git apply --whitespace=nowarn -p1` reproduces the edited tree, reverse check and all patch targets pass. **Not verified (owner asked for no builds):** compilation, packaging (no `vulkan-1.dll` import check), the overlay on screen, any real run.
- **Rollback:** `PS3RECOMP_VK_OVERLAY=0` at run time, or drop the `apply_patch`, preflight, sentinel and doc entries (and the patch file).
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-clearscissor (patch 82; vanishing stickers)

- **Files:** `docker/patches/ps3recomp-lbp-clearscissor.patch` (`libs/video/rsx_draw_engine.c/.h`, `libs/video/rsx_vulkan_backend.c`, `libs/video/tests/test_rsx_draw_engine.c`, `test_vk_batch_stream.c`, `test_vk_snap_stream.c`, `test_vk_batch_stress.c`). Not in `PATCH_HASH`, no relift, no knob.
- **Symptom (owner):** stickers and painted faces on terrain appear for a moment, then vanish.
- **Cause:** the RSX limits `CLEAR_SURFACE` to the scissor; `sink_clear_impl` never read it and `vk_eng_clear_color` always clears the whole image.
- **Evidence (EBOOT disassembly):** `0x1acbb0` paints stickers into pages of 128x128 in a 16x16-page (2048x2048) atlas. For a new page it sets the scissor to that page, clears colour (mask `0xF0`) and draws the stickers; the page is then marked painted and not redrawn while it stays resident. `errors-15510842-20019.log` has one 2048x2048 colour surface (`0x00800000`). So each new page erased all the others. Not observed on screen.
- **Change:** the draw path's scissor rule is now `eng_guest_scissor()`, shared by draws and colour clears. A clear whose scissor covers the whole surface takes the old path; a partial one calls the new optional `clear_color_rect` (NULL falls back to the full clear); one outside the surface clears nothing. Vulkan does it with a short render pass and `vkCmdClearAttachments`.
- **Not changed:** depth and stencil clears still ignore the scissor (owner's decision; no case where LBP needs it was found). The per-channel clear mask is still ignored for colour.
- **Tests:** new `test_scissored_clear`. The two golden-hash stream tests now open the scissor before a colour clear so their hashes should stay valid; the stress test keeps its narrow-scissor clears and so covers the new path.
- **Diagnostics:** `PARTIAL CLEAR SKIPPED`, once, if the render pass or framebuffer cannot be made. It should not appear.
- **Verified:** `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-texwindow (patch 83; quarter-size video on the in-level TV)

- **Files:** `docker/patches/ps3recomp-lbp-texwindow.patch` (`libs/video/rsx_draw_engine.c/.h`, `libs/video/rsx_vulkan_backend.c`, `libs/video/tests/test_rsx_draw_engine.c`). Not in `PATCH_HASH`, no relift, no knob.
- **Symptom (owner):** the tutorial movie covers only a quarter of the in-game TV.
- **Cause:** `sink_bind_textures` matched a render target by address alone and bound all of it. Texture coordinates 0..1 then spanned the whole target, while the video sits in its top-left corner.
- **Evidence:** the missing size check is certain from the code. That the TV texture is such a window is inferred: `logs/LBP1_PORT_LESSONS.md` 5.6 measured it in another LBP1 port with the same symptom (640x360 texture on a 1280x720 target, both pitch 5120). Our logs do not show the TV texture's size.
- **Change:** a texture counts as a window when it is linear A8R8G8B8/D8R8G8B8, 2D, one level, has the target's non-zero pitch, and is smaller in width or height. It then samples a GPU copy of exactly its size. The copy is reused until the target's colour is written, up to four sizes per target, and freed with the target. Such binds stay out of the bind memo. All other textures bind as before.
- **Not covered:** a window that does not start at the target's first texel; FP16 targets; a window of the target being drawn into (still rejected as colour feedback).
- **Cost:** one small GPU copy per new video frame. A window of a target written between draws is copied again each time.
- **Diagnostics:** `[rsx engine] texture window WxH of surface ...`, at most 8 lines. `TEXTURE WINDOW FAILED`, once, if the copy cannot be made (then the old behaviour).
- **Tests:** new `test_texture_window` (size, reuse, refresh, equal size, other pitch, release).
- **Verified:** `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** drop the `apply_patch`, preflight and sentinel entries.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-ppurip (patch 84; real-RIP PPU sampler, item A14)

- **Files:** `docker/patches/ps3recomp-lbp-ppurip.patch` (`runtime/diag/hostprof.c/.h`, `runtime/ppu/ppu_loader.cpp`, `runtime/ppu/tests/boot_main.cpp`), new `tools/ppurip_top.py`, Launcher.bat, README. Not in `PATCH_HASH`, no relift.
- **Why:** for PPU threads `[GPROF2]` shows the last syscall or HLE call site, so guest code between two calls has no name.
- **How:** the existing reporter thread stops the main thread (`SuspendThread`), takes its registers and up to 32 KB of stack, and lets it go. Only then does it name the function under RIP. If that is runtime or system code, it unwinds the stack copy to the nearest lifted caller. At most about 250 samples a second per thread, whatever `PS3_GPROF_HZ` is.
- **Why not the old `PS3_SAMPLE` lookup:** it guesses a function's extent from the next table entry, and its notes say lifted code has no `.pdata`. Checked on the win-v33 exe: `.pdata` covers 30154 of the 33212 lifted functions, no two share an address (no code folding), and with the lookup used here all 33212 starts resolve to themselves. The other 3058 are leaves without a frame, matched only inside the gap between two `.pdata` entries.
- **Safety:** no lock, print or allocation while a thread is stopped. The stack page is queried first, because reading a guard page from another thread would break that stack's growth. The unwinder reads only the copy, never the live stack.
- **Log, once a second:** `[PPURIP] t= th=main tid=1 n= guest= host= sys= unnamed= stop_us=avg/max run= wait= hostfn=`. `guest` = in lifted code, `host` = in runtime or driver code, `sys` = in the kernel, mostly waiting; the three add up to 100%. `run` = lifted function charged for guest and host samples, `wait` = the one charged for sys samples, `hostfn` = the runtime function itself (`exe+RVA`, or a DLL name). `[PPURIP] on: 33212 guest functions, ...` once at startup.
- **Reading it:** `python3 -I tools/ppurip_top.py logs/errors-*.log --from S --to S` adds the rows up. The best targets are at the top of `run`.
- **Limits:** a lifted function the compiler inlined counts for the one it went into. `exe+RVA` needs a link map to get a name, which the package does not ship. A stop inside a function epilogue can end as `unnamed`.
- **Cost:** `stop_us` in the log is the measured stop time; not known before the first run.
- **Verified:** `git apply` reproduces the edited tree; the `.pdata` facts above and the unwind-code sizes of all 56265 entries, statically on the win-v33 exe; `tools/ppurip_top.py` on two made-up rows. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** `PS3_PPU_RIP=0`.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-pmnative2 (patch 85; native SPU kernels for the noise and relaxation loops)

- **Files:** `docker/patches/ps3recomp-lbp-pmnative2.patch` (`runtime/spu/spu_pm_native.c/.h`, `runtime/spu/spu_context.h`, `tools/lift_jobmods.py`, `tools/test_spu_merge.py`, `tools/test_spu_pm_native.py`). All backends, IN `PATCH_HASH` (**relift**). No new knob: `PS3_PM_NATIVE=1` (already in Launcher.bat), `PS3_PM_NATIVE_VERIFY=64`, and `PS3_PM_NATIVE_SKIP=0x6988,0x9780` to leave just these two out.
- **Why these two (`[GPROF2]`, log `errors-15510842-20019`, share of busy job-worker samples):** PCs `0x69E0`+`0x6A18` 11% are the loop `0x6988` in `jobmod_15ab327a226e_e3650`, which calls the noise function `0x4C00` twice per vector, about 220 vector operations each, through guest registers in memory. PC `0x9868` 4% is the loop `0x9780` in `jobmod_a091e6316980_eC798`. The newer log `errors-17182950-24225` has the same loops at 8% and 3%.
- **Looked at and left alone:** `0x181F4` in the FMOD mixer (img 4) is its DMA loop, not computation: 30% of img 4 in logs before patches 70/71, 0.2-0.3% of its busy samples now. The other hot mixer PCs (`0x98D8`, `0x99DC`, `0x9A4C`, `0x8278`, `0x872C`) are DMA set-up and table handling; the only sizeable DSP code near them, `0x6500`, is about 5% of img 4's busy time, 2% of a core. PC `0x5848` tops the newer log, but only while the workers are 81% idle.
- **How the kernels work:** `*_fast` runs whole iterations with one x86 operation per SPU operation under RZ|FTZ|DAZ. For `0x6988` both noise calls run together, one per half of a 256-bit register (generated from the lifted code; 204 operations). Results that reach FLT_MAX, Inf or NaN undo that iteration's stores and hand it to `*_step`, the lifted code of one iteration. `*_step` also always runs the last iteration of a row, so all registers are left as the lifted function leaves them.
- **Lifter:** `KEEP_HOP_MODULE` keeps the two entries separate in their own module only; the other 44 modules lift to the same C as before.
- **Side effect:** with `PS3_PM_NATIVE=0`, after a failed self-check, or on a CPU without AVX2/FMA3, the lifted `0x9780` runs without its registers held in locals, so somewhat slower than before this patch.
- **Interrupts:** pending SPU events are looked at once per row instead of twice per vector.
- **Expected effect:** not measured. The two loops were about 15% of busy job-worker time in the heavy log, roughly 0.3 of a core; that is the ceiling of the gain, and only in scenes that use these jobs.
- **Verified:** a Python model executes the generated C of both kernels and the lifted step with exact arithmetic and compares all 128 registers and all of local store: 122,000 noise cases and 3,050 random rows per loop (special values, denormals, overlapping buffers, random shuffle masks), 0 differences; deliberate errors in the noise formula, the range check, the store undo, a load offset and the -0 clean-up of `0x9780` were all caught. Removing the -0 clean-up of the last store in `0x6988` was not caught (it needs a rare coincidence), so that one is untested. The lift was run for all 46 modules. `git apply` reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, `tools/test_spu_pm_native.py`, `tools/test_spu_merge.py`, any real run. There is no C differential test for these two yet; the in-game self-check compares the first 64 calls of each.
- **Rollback:** `PS3_PM_NATIVE_SKIP=0x6988,0x9780`, or drop the `apply_patch`, preflight, `PATCH_HASH` and sentinel entries (relift).
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-corebudget (patch 86; core-aware waiting and SPU lanes, items A8/A9)

- **Files:** `docker/patches/ps3recomp-lbp-corebudget.patch` (new `runtime/platform/ps3_core_budget.h`, new `tools/test_core_budget.py`; `runtime/ppu/ppu_loader.cpp`, `runtime/ppu/tests/boot_main.cpp`, `runtime/spu/spu_job_prof.c`, `runtime/spu/spu_channels.c`, `runtime/syscalls/sys_timer.c`, `libs/spurs/cellSpurs.c`), Launcher.bat, README. Not in `PATCH_HASH`, no relift.
- **Knob `PS3_CORE_BUDGET`:** unset or 0 = off; 1 or `auto` = count the CPUs the process may use (affinity mask included, so `start /affinity F` counts as 4); 2..256 = plan for that many. **Launcher.bat sets 4 (owner decision, 2026-12-23): the last row of the table applies on every PC, large ones included.**

| usable CPUs | lock spin (pauses) | SPU job lanes | sleeps of 200..999 us | nap in a `usleep(0)` streak |
|---|---|---|---|---|
| off, 9 or more | 4096 | no cap | busy-wait (old) | after 2000 calls |
| 5..8 | 1024 | no cap | timer | after 2000 calls |
| 1..4 | 256 | 3 per workload | timer | after 256 calls |

- **Precedence:** an explicit `PS3_LOCKLINE_BACKOFF` or `PS3_SPURS_PM_MAXCONT` wins over the table. The lane cap is applied at host-side admission only; guest memory keeps the maxContention the game set.
- **Why the sleeps (owner logs `errors-15510842-20019`, `errors-17182950-24225`):** on average 2096 and 2611 sleeps/s of 100..999 us, each kept busy to its deadline by `sleep_short`. The histogram does not split that range; if all were the 300 us of the flip wait that is 0.6 to 0.8 of a core. The main thread also makes about 340,000 `usleep(0)` calls/s in the heavy scene.
- **`resv_lock` (no knob):** the wait was an endless pause loop. It now calls `SwitchToThread` after the lock spin budget (4096 pauses unless the table says less). Same lock, same exchange.
- **Patch 30 knobs, now 1 in Launcher.bat:** `PS3_PM_SLOTCACHE` and `PS3_PM_NOWAKE_GUARD`, both designed not to change behaviour. The gain is small: about 10,000 to 13,000 policy runs/s in the heavy scene.
- **`SPU_CH_BLOCK` stays off, on purpose:** `ch_skip/s` is 0 in all 1110 `[PMWAIT]` rows of the two logs and `ch_waits/s` is 0 in the `[SPUTASK]` rows looked at, so it would have nothing to park. Turning it on also cancels `PS3_PM_NOWAKE_GUARD`. `SPU_CH_BLOCK=0` now means off; before, any value turned it on.
- **Log:** `[HOSTINFO] corebudget host_cpus= plan_cpus= spin= lanes= timer_sleep= usleep0_streak=` at startup when the knob is on.
- **Risks on small CPUs:** a timer sleep can end up to about 0.5 ms late (more before Windows 10 1803, which has no high-resolution timer), and 3 lanes can make a burst of jobs take longer. The limits are estimates, not tuned on a 4-thread machine.
- **Not touched:** thread priorities (a spinning high-priority thread could hold up a low-priority lock holder), the SPU mailbox spin lock (no mailbox reads in LBP's job workers).
- **Verified:** the patch reproduces the edited tree; `bash -n`; launcher text conventions. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** `PS3_CORE_BUDGET=0 PS3_PM_SLOTCACHE=0 PS3_PM_NOWAKE_GUARD=0`.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spufastjmp (patch 87; SPU exits without the Windows unwinder)

- **Files:** `docker/patches/ps3recomp-lbp-spufastjmp.patch` (new `runtime/spu/spu_fastjmp.h`, new `tools/test_spu_fastjmp.py`; `runtime/spu/spu_channels.c`, `runtime/spu/spu_drain.c`), Launcher.bat, README. Not in `PATCH_HASH`, no relift.
- **Problem:** every policy-module run ends in `spu_halt` -> `longjmp`, and an SPU interrupt that returns from a deeper host frame does too. On x64 Windows `longjmp` calls `RtlUnwind` when the jump buffer's `Frame` field is not 0, and the compiler always fills it. Read in the win-v35 exe: `longjmp` at RVA 0x762C200 does `cmp [rcx], 0 / jne`, and that branch raises `STATUS_LONGJUMP` through `RtlUnwind`; with 0 it reloads the registers and jumps.
- **Fix:** set `Frame` to 0 right after the two SPU-side `setjmp` calls. No code between an SPU run and its exits has `__finally` blocks or C++ destructors, which is all the unwinder would add. With an active hardware shadow stack the buffer is left alone, because a zero `Frame` would then end the process.
- **What it explains (`[GPROF2]`, `errors-15510842-20019`, share of named busy job-worker samples):** the sampled SPU PC is set just before each `longjmp`, so its cost lands on the exit address and on the addresses interrupts return to. `0x9C0` 7.5% is exit-to-kernel. `0x4540` 10.1% and `0x4970` 4.7% are jump targets in module a091, where interrupts are taken; the code at `0x4540` is a four-step table clear. `0x5848` 6.2% is the instruction after `int_enable = 1` in module f7f42. `0x2D38` and `0x2328` are return addresses in the `[spu-int]` lines.
- **Expected effect:** not measured. Those four are 28% of 1.56 busy worker cores, so about 0.44 of a core is the ceiling. Some of it is real work, and that these samples are unwinding is inferred, not timed. Rates in that log: 10,392 runs/s and 24,434 interrupts/s.
- **Kernels not written, because of this:** `0x4540`, `0x4970`, `0x5848` and the scheduler. Look at the profile again after this patch. `0xDA50` and `0xBB40` are about 0.03 of a core each.
- **Log:** `[HOSTINFO] spufastjmp on: SPU exits skip the unwinder` once.
- **Verified:** the patch reproduces the edited tree; both `setjmp` sites are armed; the CRT code and the `rdsspq` bytes by disassembly. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run.
- **Rollback:** `PS3_SPU_FASTJMP=0`.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-ecowait (patch 88; 4-CPU plan: 4 job lanes, earlier nap)

- **Files:** `docker/patches/ps3recomp-lbp-ecowait.patch` (`runtime/platform/ps3_core_budget.h`, `tools/test_core_budget.py`), Launcher.bat and README text. No relift.
- **Goal (owner):** stay at 30 fps with far less CPU.
- **Lanes 3 -> 4:** in the last third of the v35 log (`errors-22301572-19467`) the policy module uses 3031 ms of CPU per second. Three lanes have no room for that, so frames would run past 33 ms.
- **Nap 256 -> 64 polls:** the job wait at `0x37E8C8` made about 642,000 `usleep(0)` calls/s there, about 0.34 of a core. One poll is about 0.5 us, so the thread now spins about 33 us before each nap. A nap can end about 0.5 ms late, as before.
- **Already covered by patch 86 once `PS3_CORE_BUDGET=4` is in force:** the flip wait at `0x379EB8` (300 us sleeps, busy-waiting in that log: v35 used `PS3_CORE_BUDGET=1` on 16 CPUs, `timer_sleep=0`), about 0.37 of a core.
- **Verified:** the patch reproduces the edited tree. **Not verified (owner asked for no builds or test runs):** compilation, tests, any real run; the savings are estimates.
- **Rollback:** `PS3_SPURS_PM_MAXCONT=5` removes the lane cap; `PS3_CORE_BUDGET=0` turns off all of it.
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-spuregs (patch 89; SPU registers in locals, unused writes dropped)

- **Files:** `docker/patches/ps3recomp-lbp-spuregs.patch` (`tools/spu_merge.py`, new `tools/test_spu_block_regs.py`). In `PATCH_HASH`: relift.
- **Problem:** lifted SPU code kept its registers in `ctx->gpr[]`. A local-store access may alias the context, so the compiler had to store and reload registers around each one. Only simple loops had them in locals (patch 64).
- **Fix:** between two labels, calls or channel operations each register is read from `ctx` once and stays in a local. It is written back at its last write in that stretch, not at the end, so locals do not pile up. A register that every path overwrites before reading it is not written back (liveness over the whole merged function). Before a call, a channel operation, a return or a real hop every register is in `ctx`.
- **Proof at every lift:** `check_blocks` compares each stretch with its input symbolically: same local-store accesses, conditions, calls and jumps in the same order, same values in `ctx` for every live register. A difference stops the lift.
- **Numbers (counted in the generated code, not weighted by how often it runs):** 46 job modules: register reads from memory -70%, writes -13%. FMOD mixer: -78% and -19%.
- **Not covered:** the policy module `pm_wws` is not lifted with `--inline-hops`.
- **Verified:** all 46 job modules, the mixer and the 20 FMOD plugins lift and pass the proof. With the pass off the 46 job modules lift to the same text as before. `tools/test_spu_block_regs.py` passes (15,550 planted faults, all found). Three job modules and the mixer pass `clang -fsyntax-only`. **Not verified (owner asked for no builds or test runs):** a build, speed, any real run.
- **Rollback:** build with `LBP_SPU_BLOCK_REGS=0` (relift).
- **Review state:** self-reviewed only; no independent review.

## ps3recomp-lbp-avx2 (patch 90; AVX2 + FMA3 build)

- **Files:** `docker/patches/ps3recomp-lbp-avx2.patch` (`CMakeLists.txt`, `runtime/spu/spu_helpers.h`, `tools/test_spu_fp_diff.py`), `docker/scripts/container/dist-win.sh`, `docker/scripts/dist-win.sh`. No relift.
- **What:** `-mavx2 -mfma` on the runtime's C code and, through `PUBLIC`, on the lifted SPU code. C++ (the lifted PPU code) is unchanged.
- **Direct float math:** SPU multiply and multiply-add were called through a function pointer picked at startup. In this build they are inlined. The function bodies are the ones an AVX2 CPU already used, so results do not change; `-ffp-contract=off` stays.
- **CPU:** needs AVX2 and FMA3. No startup check (owner: older CPUs do not matter); such a CPU stops with an illegal instruction.
- **Verified:** the patch reproduces the edited tree; three job modules pass `clang -fsyntax-only` with the flags. **Not verified (owner asked for no builds or test runs):** a build, speed, any real run.
- **Rollback:** build with `LBP_AVX2=0`.
- **Review state:** self-reviewed only; no independent review.

# Patches 91 to 95 (one merge each)

Applied in this order after patch 90. Each has its own section, its own merge and its
own markers (`---- 91 ----`) in the scripts, so one can be reverted alone with
`git revert -m 1 <merge>`.

<!-- ---- 91 ---- -->

## ps3recomp-lbp-pmmerge + littlebigrecomp-win-pmmerge (patch 91; job manager lifted as whole functions)

- **Files:** `docker/patches/littlebigrecomp-win-pmmerge.patch` (`tools/relift_spu.sh`), `docker/patches/ps3recomp-lbp-pmmerge.patch` (`runtime/spu/spu_channels.c`), `docker/scripts/dist-win.sh`, `docker/scripts/container/dist-win.sh`. **Relift.**
- **Why:** the policy module `pm_wws` was the last SPU image still lifted as one C function per basic block. About 20% of the SPU samples in `errors-23443415` (v38) are below LS 0x4000, where it lives.
- **What:** `--inline-hops` for it (patches 64 and 89): 163 blocks become 23 functions, accesses to the register file in the source go from 3,708 to about 1,850 and trampoline hops from 248 to 56. Same proof per block at every lift.
- **Interrupt entry:** the module writes `bra 0xA2C` to LS 0 at run time, so the function finder never saw LS 0xA2C and each of the ~23,500 interrupts a second started in the SPU interpreter. It is now a seeded entry, but only if the handler's first three instructions are found there.
- **Stub:** the generated code at LS 0x3FEC0 (76 `stqa` or `lqa`, then `bi`) stays interpreted; its two opcodes are now tested first.
- **Verified:** the job manager lifts with the block proof on, and the output passes `clang -fsyntax-only`; the patch applies to the staged tree. **Not verified (owner asked for no builds or test runs):** a build, speed, any real run.
- **Rollback:** build with `LBP_PM_INLINE_HOPS=0`, or revert the merge.
- **Review state:** self-reviewed only; no independent review.

<!-- ---- 92 ---- -->

## ps3recomp-lbp-spurip (patch 92; real-RIP sampler for the SPU job threads)

- **Files:** `docker/patches/ps3recomp-lbp-spurip.patch` (`runtime/ppu/ppu_loader.cpp`, `runtime/ppu/tests/boot_main.cpp`, `runtime/diag/hostprof.{c,h}`, `runtime/spu/spu_channels.c`, `tools/spurip_top.py`), `Launcher.bat`, `README-WIN.txt`, `tools/test_launchers.py`. No relift.
- **Why:** `[GPROF2]` charges SPU time to the last place that refreshed the SPU pc. That named `0x4540` (a loop of four turns) as a hot spot and led patches 87 and 89 astray.
- **What:** `PS3_SPU_RIP=1` (default OFF, 1 in Launcher.bat; needs `PS3_HOSTPROF=1`; Windows x64): the `[PPURIP]` method (patch 84) for the `spurs-pm` threads, one of them per sample in turn, about 250 samples a second in all. A thread that runs no SPU code is not stopped. One `[SPURIP]` row a second: shares in lifted code (`spu`), runtime or DLL code (`host`) and the kernel (`sys`); `self` = SPU functions as image:LS address; `hostfn` = runtime functions; `hostby` = the SPU functions that called them; `at` = 64-byte stretches of the exe.
- **Merged functions:** they are static and not registered. Each registered stub is `mov edx, block; jmp function`, so the sampler reads the jump and uses the lowest block address as the name.
- **Summary:** `python3 -I tools/spurip_top.py logs/errors-*.log --jobmods <lifted>/spu_gen/jobmods_register.c`.
- **Verified:** the name lookup, replayed in Python on the v38 exe, finds all 16,087 SPU code addresses under their right name; the changed files pass a syntax check against Windows headers. **Not verified (owner asked for no builds or test runs):** a build, the sampler itself, its cost (estimate: about 1% of one core).
- **Rollback:** `PS3_SPU_RIP=0`, or revert the merge.
- **Review state:** self-reviewed only; no independent review.

<!-- ---- 93 ---- -->

## ps3recomp-lbp-spufprz (patch 93; SPU float operations in the SPU's own rounding mode)

- **Files:** `docker/patches/ps3recomp-lbp-spufprz.patch` (`runtime/spu/spu_helpers.h`, `runtime/spu/spu_channels.c`, `CMakeLists.txt`, `tools/test_spu_fp_diff.py`, `runtime/spu/tests/test_spu_fp_diff.c`), `docker/scripts/container/dist-win.sh`, `docker/scripts/dist-win.sh`. No relift, no runtime knob.
- **Why:** the SPU truncates; x86 rounds to nearest by default. Patches up to 90 rebuilt truncation from doubles and range checks: about 34 host instructions per multiply-add in the v38 exe.
- **What:** `spu_run_with_halt`, the one entry to all SPU code, sets MXCSR to truncate, read denormals as zero and flush denormal results, and puts the old mode back at the end. `fa/fs/fm/fma/fms/fnms` are then one instruction plus a check: a result of magnitude 0x7F7FFFFF or more (overflow or an exponent-255 operand) goes to the integer reference, and -0 becomes +0. About 10 host instructions. The operations are inline asm, so the compiler cannot fold them in the wrong mode.
- **Double precision** needs round-to-nearest, so those helpers switch the mode back for the one operation. They are now slower. Nearly all of them (371) are in the voice job `job_007B8180`; `a091` has 6.
- **Consistency:** the interpreter, the FMOD and policy kernels use the same helpers. On Windows the linker refuses to mix files built with and without the option (`detect_mismatch`).
- **Verified:** an exact integer model of the x86 instruction plus the check against the SPU reference: 12.1 million cases (all combinations of 27 special values, cancellation, edge exponents), 0 differences. The instruction strings pass the assembler with the intended operand order. Runtime files and the lifted `a091` pass a syntax check in both modes. **Not verified (owner asked for no builds or test runs):** a build, `tools/test_spu_fp_diff.py` with its new `rz` variant, a run.
- **Gain:** unknown. Float operations are about 7% of the lifted SPU operations, but were among the most expensive ones.
- **Rollback:** build with `LBP_SPU_FP_RZ=0`, or revert the merge.
- **Review state:** self-reviewed only; no independent review.

<!-- ---- 94 ---- -->

## ps3recomp-lbp-spuscalar (patch 94; cheap copies of loops that move single words)

- **Files:** `docker/patches/ps3recomp-lbp-spuscalar.patch` (new `tools/spu_fastloop.py`, `tools/test_spu_fastloop.py`; `tools/spu_merge.py`, `tools/spu_lifter.py`, `runtime/spu/spu_context.h`), `docker/scripts/container/dist-win.sh`, `docker/scripts/dist-win.sh`. Changes lifted code: IN PATCH_HASH (relift). No runtime knob.
- **Why:** the plan was native kernels for the hot loops of `a091` and `f7f4`. The biggest plain copy loops there (`a091` 0x8048, 0xDBB0, 0x43C0, 0x4698, 0xFBC0) turned out to move single words. The SPU has no scalar store, so each word costs two quadword loads, a rotate, a mask, an insert and a quadword store. The same pattern is in 93 loops of the 46 job modules, so it is done in the lifter, for all of them.
- **What:** in front of such a loop goes a copy that runs every pass but the last. It stores only the bytes that change and loads only the word that is used; the rest becomes unused and the compiler drops it. The original loop does the last pass, which leaves every register as before. The end of the loop is worked out from registers at the top of each pass; loops where that needs local store are left alone. Pending interrupts still leave the copy.
- **Count:** job modules 93 of 472 straight loops, 653 word stores and 380 word loads; also 28 loops of the FMOD mixer, 1 of the job manager, and Bink and the FMOD plugins.
- **Verified:** `check_fast` proves each copy at every lift (same condition, same stores in the same order, same values handed on); a loop that fails is left as it was (none did). `tools/test_spu_fastloop.py` runs the loops of all 46 modules and four FMOD images in Python against the originals, with overlapping addresses: same registers and local store; planted faults are all found. The new lifts pass a syntax check. **Not verified (owner asked for no builds or test runs):** a build, a run.
- **Gain:** not measured. The loops above do about 14 SPU operations per word now and one load and one store with the copy; how much time they take in all is what `[SPURIP]` (patch 92) will show.
- **Rollback:** build with `LBP_SPU_FAST_LOOPS=0`, or revert the merge.
- **Review state:** self-reviewed only; no independent review.

<!-- ---- 95 ---- -->

## ps3recomp-lbp-dmatrim (patch 95; less work per SPU transfer)

- **Files:** `docker/patches/ps3recomp-lbp-dmatrim.patch` (`runtime/spu/spu_channels.c`, `runtime/spu/spu_dma.h`, two tests). No relift.
- **Instead of:** the planned "do not copy job code that is already loaded". The v38 log rules it out: job code is at most about 15% of the 1,113 MB/s copied in, so its copies cost about 1% of the job threads' time (estimate, 10 GB/s). Skipping safely needs a comparison of both sides, which costs about as much as the copy; skipping without one can run old code when the game loads another module at the same address.
- **What:** (1) each GET (434,000 a second) was compared with all 47 module signatures; one bit per hash now tells the GETs that cannot match, and only the others walk the list. (2) Every PUT (567 MB/s) was searched for the word 0xC708C708 only to print at most 12 `[POISON-DMA]` lines a run; that now needs `SPU_POISON_DMA=1`. The line for writes to 0x40003000..0x40005000 stays.
- **Verified:** the filter replayed on the real modules: 0 of the matches missed, 4% needless walks. Changed files pass a syntax check. **Not verified (owner asked for no builds or test runs):** a build, `tools/test_spuchan.py`, `tools/test_spu_dma_fast.py`, a run.
- **Gain:** about 1% of the job threads' time (estimate).
- **Rollback:** revert the merge.
- **Review state:** self-reviewed only; no independent review.

<!-- ---- end 91-95 ---- -->
