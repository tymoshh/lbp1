# TODO (parked work, ordered by owner priority)

Owner priority (2026-12-16): first make the game PLAYABLE (graphics, rendering, frame rate), then polish (audio). Design for 4-core machines. Only portable (Vulkan-capable platform) patches. Changes go through agent branches + reviewed MRs (see PROJECT.md).

## In flight / queued (resume after the strata restart)
1. Branch `agent/maketargets-1` (worktree `.tmp/wt/maketargets-1`, NSSubDual): `make pkg|wine-test|host-tests|patch-check|ci-tests|doctor`. Open defect sent back: `patch-check` printed OK but the tree was NOT patched (git apply silently no-op inside a repo subdir); fix = `git init` in each tree + reverse-check + sentinel markers + negative test. Merge only after `make patch-check` shows sentinels and `make ci-tests` reports real counts (>= 66 tests on the patched tree). Needs an independent review (different agent) before merge.
2. Branch `agent/bisect-1` (worktree `.tmp/wt/bisect-1`, NSSubDual): `ps3recomp-lbp-bisect.patch` with `PS3RECOMP_BISECT=skipdraw|skiptex|skipengine` and `eng=`/`vrec=`/`drain=` STATS fields. Review + merge, then build with `make pkg` and test with `make wine-test` (first real use of the new tooling and of the RAM work tree: use `BUILD_JOBS=4 LBP_TMPFS_SIZE=6g` while strata runs).
3. Owner test protocol for the bisect build: 4 runs (baseline, skipdraw, skiptex, skipengine) of ~2 minutes in the heavy part of level 1; send `logs\errors-*.log`. Also one run with `set "PS3_POLLTOP=30"` (poll-site table is empty in the latest log) and one with `PS3_USLEEP_BACKOFF_US=0` vs 20 vs 50.
4. Latest findings (win-v5 log): frame time 65-75 ms == guest flip-to-flip (gms ~66); present < 1 ms; fence waits ~20%; ~140 draws/frame; 5-6e6 usleep calls/s; JobManagerWorkers parked. Bottleneck is guest-side (PPU/SPU) or the draw-engine CPU on the ticker thread; the bisect build separates them.
5a. FIXED (merge 71f3cf6): `make wine-test` RAM guard now per-service (Wine runner tmpfs 4g + 3 GB, no per-job term); verified with a real default `make wine-test PKG=out/pkg-bisect/pkg MINUTES=2` = PASS.
5c. 2026-12-17 night: merged usleepyield (9de6753), built dist/win-v7. Owner run needed: win-v7 as is, then again with `set "PS3_USLEEP0_YIELD=0"`; compare fps/gms/[USLEEP]. Also add PS3_POLLTOP=30. KNOWN: tools/test_rsx_immediate_vertices.py fails to link (rsx_bisect_on undefined, caused by the bisect patch; needs rsx_bisect.c in that test's build); FIXED by merge of bisecttestfix: ci-tests = 68/0/3.
5b. `make pkg` first real run (2026-12-16): PASS with BUILD_JOBS=5 LBP_TMPFS_SIZE=6g (fresh lift + cold compile in RAM, no cache), exe sha256 e352ce19... (bisect build).
5. Remaining PROJECT.md leftovers: the rule line "Default to NSSub on strata" is superseded by the NSSubDual preference; fix wording.

## Playability (now)
- Verify submit batching and backoff on the RTX (`dist/win-v5`): fps, `sw`/`wm`/`bt=`/`fl=`/`poll=` in STATS.
- Guest-side hitches (see `PS3_GUEST_PROF=1 PS3_SCBLOCK_PROF=1` runs).
- Flip pacing / present off the ticker thread (perf analysis P1/P3).
- Remaining per-frame depth readbacks (hook flushes).
- Occasional visual glitches (needs screenshots/notes from the owner).
- 4-core thread budget: audit busy/spinning host threads.

## Polish (later)
- Audio: the game's audio producer (FMOD mixing on the interpreted SPU image 4, about 0.7 core) falls behind when the CPU is saturated, so audio feels frame-locked. Cheap candidates: raise the mix thread priority behind a platform seam, larger audio ring.
- FMOD offline lift (PARKED, research done): 14 FMOD DSP plugin ELFs (spu_0007..spu_0020) lift cleanly (993 functions, ~21k instructions) in `.tmp/nssub-fmod-nemo-1/` (script `lift_fmod.sh`, notes `FMOD_SPU_NOTES.md`, proposal `integration_proposal.md`). Verdict PARTIAL: the plugins are linked at va 0x80 and FMOD relocates them into local store at run time, so the lift must be rebased to the real run-time LS base and registered under image 4 at the interpreted entry PCs (0x252F8, 0x25340, 0x25370, 0x253F8, 0x25598, 0x35CF8). Needs a small env-gated dump of the loaded LS bytes (SPU_DUMP_MISS only covers job-dispatch misses) to prove byte equality, and an AUDIO_WAV A/B. Fallback model chain for the job: see `.tmp/nssub-fmod-nemo-1/FALLBACK_CHAIN.md`.
- Native SPU job promotion (lbp-port technique): needs tooling not in our pin.
- `AUDIO_UNDERRUN` is documented but not implemented.
- Exe size: /OPT:REF,/OPT:ICF not used yet (see exe-size report); inline stores are the 53 MB growth.

## Ideas (last resort, not started)
- **Whole-frame deferred drawing (owner idea, 2026-12-16):** record/queue every draw of a frame and execute them all at the end of the frame (at the flip) in one go, instead of draining the FIFO and issuing draws as the guest produces them. Potential benefits: one submit per frame, free reordering/merging of draws, the guest thread no longer waits on draw-engine work mid-frame, and a natural place for a persistent per-frame command buffer with frames in flight. Risks: RSX semantics (guest readbacks, label/semaphore writes, render-target reuse and texture-after-render within a frame require flush points, so it is a deferral with flushes, not a pure end-of-frame replay), added latency of one frame, memory for the recorded command stream. NOTE: the 2026-12-16 bisect logs show that with the draw engine fully disabled (`PS3RECOMP_BISECT=skipengine`) the game still runs at ~15 fps, so rendering is not the current limit; this idea only pays off after the guest-side bottleneck is fixed. Builds on the existing vkbatch work (batched submits) and the RSX FIFO walker in `cellGcmSys.c`.
- **Asynchronous draw thread (owner idea, 2026-12-16):** when the guest issues a draw, hand it to a dedicated render thread (a producer/consumer queue of decoded draw packets) so the thread that walks the FIFO and the guest never wait on draw-engine or Vulkan recording work. The render thread translates, records and submits in order. Needs: a bounded lock-free (or low-contention) queue, an immutable snapshot of everything a draw reads at issue time (register state, vertex/index/texture bytes referenced from guest memory, which the guest may overwrite afterwards), ordered synchronisation points (guest readbacks, label/semaphore writes, flips, render-target changes), and backpressure when the queue is full. 4-core note: it adds a busy thread, so it should block (not spin) when idle, and may be a net loss on 4 cores unless the freed guest/FIFO time exceeds the cost. Today the draw engine runs on the vblank/ticker thread (`eng=` ms/s in STATS), not on a guest thread, so first check from a bisect log where the ticker thread's time goes before building this. The 2026-12-16 logs show the game stays at ~15 fps with the engine fully skipped (`PS3RECOMP_BISECT=skipengine`), so this only helps after the guest-side bottleneck is fixed. Can be combined with the whole-frame deferred drawing idea above (the render thread executes a frame's recorded draws at the flip).

## Tooling gap closed (2026-12-18, agent/vkpatched-1)
- CLOSED: `make linux-vk-test` built the UNPATCHED `ps3recomp` submodule (`/work/ps3recomp` = master pin), so no Vulkan-side patch (`rsx_vulkan_backend.c`, `rsx_draw_engine.c`, ...) from the `docker/patches/ps3recomp-lbp-*.patch` stack was ever compiled or tested on lavapipe; a broken Vulkan patch (`ps3recomp-lbp-vkdirect.patch`, parked) passed all CI. New `make linux-vk-patched [MODE=full|compile]` compiles (and, `MODE=full` default, runs ctest on lavapipe) the verified PATCHED tree from `make patch-check` (`out/patch-check/ps3recomp`, mounted read-only at `/work/ps3recomp`; honours `LBP_PS3RECOMP_SRC` / `LBP_LBR_SRC` / `LBP_PATCH_CHECK_TREE`), in `lbp1:linux-vk` with `--cpus 3` (or lower), `BUILD_JOBS=3` default and `nice -n 19`; prints PASS/FAIL with counts and log path, logs + `summary.txt` in `out/vk-patched/`. `MODE=compile` is the fast compile-only gate (`ps3recomp_runtime` + asserts `rsx_vulkan_backend.c.o` / `rsx_draw_engine.c.o`); `make ci-tests` additionally does a host-only `-fsyntax-only` check of those two patched files when the host has Vulkan + SDL2 headers and prints a clear SKIP otherwise. Negative test: applying the parked vkdirect patch on a scratch copy of the patched tree makes `MODE=compile` fail with its real compile errors. The full gate also exposed two fixture source-list omissions from patches 25/28 (patched-tree ctest link failures: `tests/sync_stress/CMakeLists.txt` missing `runtime/diag/pace_stats.c`; `tests/test_spu_fnms_zero_extended.py` missing `runtime/spu/spu_job_prof.c` and `runtime/diag/hostprof.c`), fixed in those two patch files. See `docker/README.md` ("`make linux-vk-patched`").

## FMOD lift status (2026-12-17)
- Merged opt-in FMOD DSP plugin lift (patches 23+24, `PS3_FMOD_LIFT=1`, default OFF). Package `dist/win-v8-fmod` (knob off by default). Wine 3 min PASS with knob off and on (lifted=61 interp=1245), ci-tests 68/0/3.
- Owner run needed: win-v8-fmod with `set "PS3_FMOD_LIFT=1"`: listen for audio errors, send log with `[FMODLIFT]` lines, compare CPU/fps to win-v7. 8 plugin bases are recorded, 15 have no runtime evidence yet.
- Open: runtime semantic fix proposal (decode a `stop` in a plugin region as task completion; registry-based taskset ids) in docs/PATCH_STACK.md; byte-equal audio A/B (`AUDIO_WAV`) not done.
- Notes for resuming: .tmp/nssub-fmodlift-1/HANDOFF.md, HANG_ANALYSIS.md.

## Night 2-3 (2026-12-18) queue / status
- Landed: 28 hostprof, 29 spuinterpfast, 30 pmwait, 31 spusimd. Packages: dist/win-v10 (monitoring), v11 (+fast interpreter), v12 (+SSE4.1 lifted SPU).
- In flight: 32 spumon (SPU task visibility), 33 lsnoprobe (LS probe gate), 34 fmodlift2 (corrected lift, owner wants it even for ~0.1 core), vkdirect (local-model agent, Vulkan-only scope).
- FMOD lift analysis (.tmp/n3/fmodlift/report.md): plugin calls are bisl/bi, no stop semantics; round-3 lift served only 1-2 of 8 plugins; real bugs: note_get first-overlap-only, plugin_at overlap misattribution, 7/15 missed entries, spu_drain_call raw lookup; gain < 0.15 core with the fast interpreter. Other FMOD ideas: vectorised spu_fma, rejoin negative cache.
- Movie finding (.tmp/n3/movie/report.md): content-bound: frames 0-119 are tiny, 120+ are 40-80 KB; decode in one persistent spu-task (img=1) runs ~45 ms even on empty frames due to scalar shufb (fixed by 31).
- Owner run needed: v12 (A/B vs v11 logs): [PMWAIT], [SPUJOBS] img=100 avg_ms, movie smoothness, fps.

## Morning state (2026-12-18, written 08:45)
- Landed on main (all independently reviewed, see docs/PATCH_STACK.md): 25 diagcounters, 26 paceknobs, 27 audiointerp, 28 hostprof, 29 spuinterpfast, 30 pmwait, 31 spusimd, 32 spumon, 33 lsnoprobe, 34 fmodlift2 (ships OFF), 35 spufast, 36 spufp. Tooling: `make linux-vk-patched` (lavapipe build+ctest of the PATCHED tree; found a real fixture bug within minutes), ci-tests now also discovers tests/test_*.py. Parked: vkdirect (review FAIL, no gain, docker/patches/parked/).
- Packages in dist/: win-v7 (usleep yield) ... win-v16 (best verified: all speedups except FMOD lift) and win-v17 (v16 + FMOD lift compiled in, OFF; `rem set PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_VERIFY=64` to try). Wine can only prove boot/stability, not speed.
- KEY FINDINGS: (1) pacing is not the limit (v9 logs); (2) main thread waits ~64% of the frame for the WWS job-manager chain (~100 PM runs/frame x 1.7 ms / 5 lanes); (3) lifted SPU code was compiled without SSE4.1 (scalar shufb) and with debug probes: fixed (31, 33); (4) our own PMWAIT per-op timers cost up to ~80% on hot blocks: now opt-in (35); (5) intro movie is content-bound (frames >= 120 are 40-80 KB) and decode-bound on one SPU thread, FP helpers dominate: vector FP (36); (6) FMOD lift gain is < 0.15 core: kept opt-in.
- OWNER RUN NEEDED: dist/win-v16 (or v17) normal launch; play the intro movie + 1 min heavy level 1; send logs; compare with v11/v14: movie smoothness, [SPUTASK] img=1, [SPUJOBS] img=100 avg_ms, [PMWAIT] cpu_pct vs wall_ms/s, STATS fps. Optional A/B lines: PS3_SPU_INTERP_FAST=0, PS3_PMWAIT_SITES=1, PS3_NO_X86... see PATCH_STACK.
- NEXT IDEAS (not started): spufast follow-ups from .tmp/n3/hooks (trampoline fn in ctx = lifter change/relift; channel fast path for Windows SRW), FP helpers for the double-precision ops, FMOD interpreter vector fma, per-frame job-manager chain analysis once [PMWAIT]/[SPUTASK] data from the RTX PC exists, RSX Vulkan path (only after the guest-side wait is fixed), the TSan advisory on one-time flag inits (spufast A1), regex-tripwire limits of the LS-writer guard (fmodlift2 C4).

## FMOD lift: real-game MISMATCHES found (2026-12-18 09:00; investigated 2026-12-18)
- Wine run of win-v17 with PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_VERIFY=64: the VERIFY self-check caught 3 mismatches in the running game and disabled those plugins: image 86 entry 0x252F8 (first_diff ls@0x27035), image 65 entry 0x25370 (ls@0x258FD), image 70 entry 0x2A968 (ls@0x2D101). Log: .tmp/v17-on.log lines 953, 1009, 1265.
- Investigation (patch 39 fmodreplay): image 65 `ls@0x258FD` is byte 29 of the 32-B GET bounce buffer at base+0x600 — a GET-input race (reference PUTs/other threads changed live guest RAM before the shadow's GET); GET-input replay covers it. Image 70 `ls@0x2D101` is byte 1 of the 16-B time accumulator at base+0x2C00 updated in func 0x17C8 from `SPU_RdDec` (host-time input), not its GET (which targets caller arg); SPU_RdDec/SPU_RdEventStat replay covers it (and a channel-sequence guard rejects extra/reordered reads). Image 86 `ls@0x27035` is byte 5 of the deterministic PIC table at base+0x1EB0 written by func 0x180 of spu_0022; spu_0022 has NO MFC commands, and the lifted spu_0022 matched the interpreter on 2,000 reviewer states and 1.4M further random states (SIMD/scalar cross combos); the v17 real-game cause is UNKNOWN. `PS3_FMOD_LIFT_DUMP=1` now prints pre-entry GPR args + the first 16 differing LS bytes (interp vs lifted) on mismatch for the next real run. The lift stays OFF by default; the self-check still detects + disables + keeps the interpreter result.

## Status 2026-12-18 midday (v18)

### Merged since v17
- Patches: 38 negrejoin, 39 fmodreplay (lift self-check input replay; lift still OFF by default), 40 spufp2, 41 spursarg9 (OFF; `PS3_SPURS_WK_ARG9=1`), 42 spuchan.
- Patch 39 re-read of the v17 mismatches: image 65 = GET bounce-buffer race (covered by GET/GETLLAR replay), image 70 = `SPU_RdDec` time accumulator (covered by RdDec/RdEventStat replay), image 86 still unexplained — use `PS3_FMOD_LIFT_DUMP=<N>` on the next real run.
- Package `dist/win-v18` = stack through 42, without 39.

### Root causes
- Heavy part at 15 fps: HLE dropped the 9th argument `maxContention=5` of `_cellSpursWorkloadAttributeInitialize`, so each WWS queue got one lane instead of five; only ~2 of 5 lanes are busy. Fixed by patch 41.
- Audio lag: the FMOD SPU mixer renders only ~60% of blocks in the level (7-16 ms per block against a 5.33 ms budget); the plugin interpreter is 73% of that thread, and the lifted real plugin measured 4.66x faster.

### vkdirect (patch 37) — PARKED
- Review verdict CONDITIONAL: code is correct and dormant-safe, but the benefit is only ~2.4 us/frame for a 1965-line dual-path surface; the device test does not cover backend consumption of `tex_mask`/`stencil_ref`/`depth_bounds`/`scissor` (mutation test passed 14/14), and the design doc contradicts the patch.
- Branch `agent/vkdirect-2` kept; review at `.tmp/n4/review-vkdirect/VERDICT.md`. Revisit only with a measurable direct-path change (barriers, descriptor caching).

### Next
- Owner run protocol lives in `dist/PACKAGES.txt`.
- Then the next package with patch 39 + FMOD lift test: `PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_VERIFY=64 PS3_FMOD_LIFT_DUMP=16`.
- Mixer "other" share (lifted image-4 mixer, 18% scattered): name it with `PS3_GPROF_TOP=32`.
- Mixer diff `01-spu-fp-lean` to rebase on patch 40: `.tmp/n4/mixer/01-spu-fp-lean.diff`.
- RSX ticker ~24 ms/frame is the next ceiling after the SPU side.

## Status 2026-12-19 morning (win-v22)
- Merged since the 2026-12-18 midday status: 43 metrics (`[FRAMETIME]` p50/p95/p99, optional GPU time `PS3_VK_GPU_TIME`, draw phases `PS3_VK_DRAW_PHASES`), 44 vkbatchfast (`PS3RECOMP_VK_BATCH_FAST`, default OFF), 45 usleepprecise (`PS3_USLEEP_PRECISE`, default OFF), 46 snaprelease (default ON; `PS3RECOMP_VK_SNAP_DEFER=0` disables); launchers `LittleBigRecomp-FAST.bat` / `LittleBigRecomp-EXPERIMENTAL.bat`. Package `dist/win-v22` = commit a7e8744.
- Root cause of the "ultra heavy" collapse: colour-feedback snapshots per own-target draw forced `vk_submit_and_wait` + image create/destroy (`rsx_draw_engine.c` `sink_bind_textures` -> `vk_eng_release` -> `vk_bat_quiesce`); fixed by patch 46 (lavapipe waits 164 -> 60, destroys 111 -> 2; NVIDIA unmeasured; reviewed 3 rounds incl. a reproduced depth-recreate double-release bug).
- Audio: the guest FMOD mixer renders only ~66% of blocks in ultra heavy (33.5% missing) because the img4 SPU thread is compute-saturated (steps/block 404k -> 576k, ~64-72M steps/s ceiling). Fix path = FMOD DSP plugin lift (patch 34+39, ships in the FAST launcher with `VERIFY=64`; image 86 entry 0x252F8 still mismatches in the self-check: the lifted code leaves zeros where the interpreter writes `02 53 40` at `ls@0x27035..`; unexplained — use `PS3_FMOD_LIFT_DUMP` output from the owner log) + lifted mixer "other" ~18% (name it with `PS3_GPROF_TOP=32`).
- DONE as patch 61 `spudisc` (static equivalence proof instead of capture replays; game A/B still open): SPU function-discovery fix (lesson from another LBP1 port team's notes, `logs/LBP1_PORT_LESSONS.md`): our `find_spu_functions.py` seeded `brsl`/`brasl` targets at `pc+4` (the "get-PC" idiom) and a 64-byte span for constant-displacement jump tables, inventing ~11,842 bogus function starts in the 46 jobmods (functions 18,273 -> 6,431 after fix, tiny functions 13,420 -> 565, trampoline stmts 23,060 -> 9,977, lifted C 13.6 -> 10.1 MB, hot module a091 DMA loop 12 hops/iteration -> 0). Diff at `.tmp/n6/lift/find_spu_functions_duff.diff`, report `.tmp/n6/lift/report.md`. Estimated gain only ~1-2% fps (unproven) and needs a full re-lift + differential checks (30 capture LS+DMA replays, `build_diff_test.sh`, `test_spu_fp_diff.py`), so it was NOT merged.
- Other ideas from the lessons digest (`.tmp/n6/lessons/report.md`): symbolise PM LS PCs and fix `[THREADS]` cpu% accounting for spurs-pm (contradicts `[PMWAIT]`); main-thread priority knob; `[RUNINFO]` knob dump line; audio latency probe (producer-late counter); SPU float hardware-MXCSR mode (their +26%, high risk); PGO deferred (negative in our microbench, needs profile data); native rewrites of the top SPU functions (6940, A9E0, 88D8: realistic 2.1-2.6x per function but 10-20x the effort of helper work).
- Pending owner A/B list: FAST launcher first, then EXPERIMENTAL (SPURS arg9 = lanes 2-4 blocked by maxContention, expect more fps); compare `[AUDIO]` block rate vs 187.5, `[FRAMETIME]` p99, `[SNAP]`.

## Audio lag, patches 69 + 70 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 69 `PS3_AUDIO_STRETCH=1`: a late FMOD mixer no longer causes 5.3 ms holes or lost audio; playback slows at the same pitch. 70 `PS3_FMOD_GATE_COPY=1`: plugin reloads are compared with a proven copy instead of hashed. Both default OFF, ON in EXPERIMENTAL.
- First build: `make patch-check`, then `tools/test_audio_stretch.py`, `tools/test_audio_guest_miss.py`, `tools/test_spu_dma_fast.py`, `tools/test_spu_fmod_lift.py`, `tools/test_launchers.py`.
- First run: read `[AUDIO-STRETCH] speed=` (1.00 or no line = mixer keeps up) and `[FMODGATE] plugin_loads= hash_kb=` in a heavy scene. The last owner log with audio numbers is win-v25, before patches 58-68.
- If `speed` is still well below 1: the next lever is the mixer image itself (spu_0003) and its plugins, which `--inline-hops` (patch 64) does not cover yet. It needs a relift, a `keep_hop` list for the native kernel entries, support for `--plugin-base-rel`, and a bit-exact differential.
- Ruled out: thread priority on a 16-thread PC. `[PMWAIT]` shows the SPU workers get 99% of their core; the 5-25% in `[THREADS]` for `spu-task img=4` is `GetThreadTimes` undercounting. Still open for 4-core machines.

## Main-thread CPU, patches 72 + 73 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 72 `ppuvmx`: PPU vector float helpers four lanes at a time (SSE2, FMA3 by CPUID). 73 `hlefast`: firmware import calls no longer scan about 1,300 table entries each. No knobs, no relift, but every lifted PPU file recompiles.
- First build: `make patch-check`, then `tools/test_ppu_vmx_simd.py`, `tools/test_ppu_vmx_lanes.py`, `tools/test_profhot.py`, and `runtime/ppu/tests/test_hle.cpp`.
- Reading `[GPROF2]` for PPU threads: the address is the last HLE call or syscall site, not a sampled PC. "`0x522DB0` 17%" is the game code that runs after `sys_ppu_thread_get_id`, not that function. About a third of the main thread sits in such stretches; which functions they are is unknown. Next step: sample the real RIP of the main thread (the sampler in `ppu_loader.cpp` around `samp_lookup` already does SuspendThread + GetThreadContext) and optimise what it names.

## Lifted PPU code, patches 74 + 75 (2026-12-23; NOT lifted, NOT compiled, NOT run: owner asked for no builds)
- 74 `ppugate`: one range compare in front of every inline guest load/store, FMA3 for scalar multiply-adds. 75 `littlebigrecomp-win-ppufast`: no TLS guards after lifted calls, `FN_PROBE` hooks only with `LBP_FN_PROBES=1`. Relift (patch 71 needs one anyway).
- First build: `make patch-check`, `tools/test_ppu_store_fastpath.py`, `tools/test_ppu_lift.py`, then compare the size of the exe and of `ppu_recomp_008.cpp.obj` with the previous build; `llvm-objdump -dr` on that object should show no `__tls_guard`.
- Still open on the PPU side: guest registers live in `ctx->gpr[]` memory; each compare builds the whole CR field and reads XER; `memset`/`memcpy` tails are lifted once per entry point (`func_005471xx`, up to 1,536 stores each), so a native `memset`/`memcpy` would shrink the exe and help the caches.
- About 40% of the main thread in heavy scenes is the wait at `0x37E8C8` for SPU jobs. PPU patches do not touch that; the SPU job modules and how many lanes get work do.

## SPU jobs, patch 76 (2026-12-23; NOT lifted, NOT compiled, NOT run: owner asked for no builds)
- 76 `spufma`: shorter SPU `fma/fms/fnms`, DMA parameter writes inline in merged modules. Relift.
- First build: `tools/test_spu_fp_diff.py`, `tools/test_spu_merge.py`, `tools/test_spu_pm_native.py`, `tools/test_spu_fmod_lift.py`.
- First run: compare `[PMWAIT] wall_avg_ms` in a heavy scene with win-v25 (0.47 ms); patches 58-68, 71 and 76 are all newer than that log.
- Still open: about 25% of each job lane is `nopend` (no job ready), so job order limits the frame as well as job speed. `fa`/`fs` could compare the rounding error against the smaller operand (shorter chain, about two more instructions); needs a benchmark first.

## Empty Pod, patch 77 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 77 `aamask`: honours the RSX sample mask, the suspected cause of the Pod showing only the controller. No relift.
- First run: EXPERIMENTAL, enter the Pod, look for `[rsx engine] sample mask` in the log. Still empty: capture a pass dump there (see `docs/PATCH_STACK.md`, aamask).

## 30 fps cap, patch 78 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 78 `fpscap`: `PS3_FPS_CAP=30` (ON in EXPERIMENTAL, with `PS3_VBLANK_HZ=60`). No relift.
- First run: `[PACE] fps_cap=30` at startup, then `flips_queued/s` about 30. Check that jumps and moving platforms feel right and that menus are fine at 30.

## Duplicate presents, patch 79 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 79 `presentonce`: FPS counters should now read the real game rate. No relift.
- OPEN: owner reports fast physics on win-v29 with the 30 fps cap. Needs a v29 EXPERIMENTAL log (`fps_cap`, `flips_queued/s`).

## Missing objects and empty Pod, patch 80 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 80 `pipecap`: the Vulkan pipeline table was full (512) after the first level and new materials were dropped. Now 8192. No relift.
- First run: play past the first level into the Pod; `pl=` may now add up to more than 512, and no `TABLE FULL` line should appear.
- `PS3RECOMP_RSX_SAMPLE_MASK` (patch 77) was off in EXPERIMENTAL for a while; back to `=1` since the owner confirmed it fixes the Pod's bright side windows. If objects go missing in levels again, compare with `=0`.

## Vanishing stickers, patch 82 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 82 `clearscissor`: a colour clear ignored the scissor, so clearing one 128x128 sticker tile erased the whole sticker atlas. No relift.
- First run: stickers and painted faces on terrain should stay. If some are still missing, look next at the sticker page table (256x256 A8R8G8B8, CPU-written) and at depth.
- OPEN: depth/stencil clears still ignore the scissor (owner: leave depth for now).

## Quarter-size TV video, patch 83 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 83 `texwindow`: a texture smaller than the render target at its address now samples only its own part. No relift.
- First run: the tutorial movie should fill the TV, and the log should have `[rsx engine] texture window WxH of surface ...`. No such line and still a quarter: the TV texture is not a same-pitch window; log its size, format and pitch next.

## Real-RIP PPU sampler, patch 84 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 84 `ppurip` (A14): `[PPURIP]` rows name the guest functions the main thread really runs. `PS3_PPU_RIP=1` in Launcher.bat. No relift.
- First run: play a heavy scene, then `python3 -I tools/ppurip_top.py logs/errors-*.log`. Check `[PPURIP] on: 33212 guest functions` at startup, `unnamed` of a few percent at most, and `stop_us` of some tens of microseconds at most.
- Then pick the next override from the top of `run`. If the 1% lows get worse, compare with `PS3_PPU_RIP=0`.

## More native SPU kernels, patch 85 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 85 `pmnative2` (A7/A5): job-worker loops `0x6988` (noise, module 15ab) and `0x9780` (relaxation, module a091) as native kernels under the existing `PS3_PM_NATIVE=1`. **Relift.**
- First run: the log must show `[pmnative] armed image=208 entry=0x06988` and `image=229 entry=0x09780` at startup, then `verify OK ... calls=64 mismatches=0` for each in a level that uses them. A `MISMATCH` line switches that kernel off by itself; keep the log.
- A/B: `PS3_PM_NATIVE_SKIP=0x6988,0x9780`.
- Not done, on purpose: `0x181F4` (mixer DMA loop, now 0.2-0.3% of the mixer's busy time) and the FMOD mixer image (mostly DMA set-up; largest DSP piece about 2% of a core).

## Threading on small CPUs, patch 86 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 86 `corebudget` (A8/A9): `PS3_CORE_BUDGET=4` (Launcher.bat, owner decision) applies the 4-CPU limits on busy-waiting and SPU lanes on every PC; `resv_lock` yields after a bounded spin on every CPU. `PS3_PM_SLOTCACHE` and `PS3_PM_NOWAKE_GUARD` are now on in Launcher.bat. No relift.
- First build: `tools/test_core_budget.py`, `tools/test_pmwait.py`, `tools/test_launchers.py`, `tools/test_usleep_precise.py`.
- First run: `[HOSTINFO] corebudget ... plan_cpus=4 spin=256 lanes=3 timer_sleep=1 usleep0_streak=256`. If the 1% lows get worse, compare with `PS3_CORE_BUDGET=0`.
- 4-core test on the same PC: `set "PS3_CORE_BUDGET=0"` against `4`, both started with `start /affinity F Launcher.bat`; compare `[FRAMETIME]` and `maxcont_ms` in `[SPURSLANES]`. If the lane cap costs frames, set `PS3_SPURS_PM_MAXCONT=5`.
- `SPU_CH_BLOCK` left off: the logs show no read it would park.

## SPU exits without the unwinder, patch 87 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 87 `spufastjmp`: `PS3_SPU_FASTJMP=1`. No relift.
- First build: `tools/test_spu_fastjmp.py`, `tools/test_spufast.py`, `tools/test_launchers.py`.
- First run: `[HOSTINFO] spufastjmp on` must appear. In `[GPROF2]` the shares of `0x9C0`, `0x4540`, `0x4970` and `0x5848` on the spurs-pm threads should drop sharply. If they do not, the unwinder was not the cause and `0x4540` needs a new look.
- A crash or hang in SPU jobs right after start: try `PS3_SPU_FASTJMP=0`.
- Only then pick the next SPU kernel, from the new profile.

## 30 fps with less CPU, patch 88 (2026-12-23; NOT compiled, NOT run: owner asked for no builds)
- 88 `ecowait`: 4-CPU plan uses 4 SPU job lanes and naps after 64 polls. No relift.
- First build: `tools/test_core_budget.py`.
- First run: `[HOSTINFO] corebudget` must show `lanes=4`, `timer_sleep=1`, `usleep0_streak=64`. Main-thread `poll=` in `[THREADS]` should fall from about 640,000/s. Compare `[PMWAIT] cpu_ms/s` (3031 in heavy scenes with v35) and check that `fr p50` stays near 33 ms.
- v35 log: patch 85 kernels 0x06988 and 0x09780 verified OK, 0 mismatches.

## SPU registers in locals (patch 89) and AVX2 build (patch 90) (2026-12-23; NOT built, NOT run: owner asked for no builds)
- 89 `spuregs`: relift. 90 `avx2`: no relift. Turn off at build time with `LBP_SPU_BLOCK_REGS=0` / `LBP_AVX2=0`.
- First build: `tools/test_spu_block_regs.py`, `tools/test_spu_merge.py`, `tools/test_spu_fp_diff.py`. The configure log must say `C code built for AVX2 + FMA3`.
- First run: compare CPU per policy-module run, `[PMWAIT] cpu_avg_ms`; 0.155 ms in the last third of `errors-23172741-17482` (patches 87 and 88), 0.204 in `errors-22301572-19467` (v35). The scenes differ, so per run is the fairer number.
- Kernels: 0 MISMATCH expected in `[pmnative]` and `[FMODLIFT]`.

## Patches 91 to 95 (one merge each; NOT built, NOT run: owner asked for no builds)

<!-- ---- 91 ---- -->

### 91 `pmmerge`: job manager lifted as whole functions
- Relift. First run: levels must load and play (this code picks and starts every SPU job); no `[pm-end]`, `BRANCH-TO-0 ... image=100` or `[spu-depth]` lines that v38 did not have.
- Compare `cpu_avg_ms` in `[PMWAIT]` in heavy scenes (0.160 in v38) and `interp_steps/s` of `img=100` (about 50,000 in v38; should be near 0).

<!-- ---- 92 ---- -->

### 92 `spurip`: what the SPU job threads really run
- First run: `[SPURIP] on: ... registered SPU entries` once, then one row a second. `unnamed` should be a few percent. Then run `tools/spurip_top.py` on the log; it decides the next SPU work.

<!-- ---- 93 ---- -->

### 93 `spufprz`: SPU float operations in truncating mode
- The log must show `[HOSTINFO] spufprz on` once. Compare `[PMWAIT] cpu_ms/s` and time per run with v38. If animation, cloth or sound looks wrong, build with `LBP_SPU_FP_RZ=0` and compare.
- `tools/test_spu_fp_diff.py` has a new `rz` variant that has not been run.

<!-- ---- 94 ---- -->

### 94 `spuscalar`: cheap copies of loops that move single words
- Relift. The lift log must have no `spu_fastloop: ... not proved` line (such a loop is only left as it was). Compare `[PMWAIT] cpu_ms/s` with v38.
- Native kernels for `a091`/`f7f4` were not written; choose them, if still useful, from the first `[SPURIP]` log.

<!-- ---- 95 ---- -->

### 95 `dmatrim`: less work per SPU transfer
- No log line of its own. `[POISON-DMA]` lines with `haspoison=1` appear only with `SPU_POISON_DMA=1`.

<!-- ---- end 91-95 ---- -->
