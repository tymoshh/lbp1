# TODO (parked work, ordered by owner priority)

Owner priority (2026-12-16): first make the game PLAYABLE (graphics, rendering, frame rate), then polish (audio). Design for 4-core machines. Only portable (Vulkan-capable platform) patches. Changes go through agent branches + reviewed MRs (see AGENTS.md).

## In flight / queued (resume after the strata restart)
1. Branch `agent/maketargets-1` (worktree `.tmp/wt/maketargets-1`, NSSubDual): `make pkg|wine-test|host-tests|patch-check|ci-tests|doctor`. Open defect sent back: `patch-check` printed OK but the tree was NOT patched (git apply silently no-op inside a repo subdir); fix = `git init` in each tree + reverse-check + sentinel markers + negative test. Merge only after `make patch-check` shows sentinels and `make ci-tests` reports real counts (>= 66 tests on the patched tree). Needs an independent review (different agent) before merge.
2. Branch `agent/bisect-1` (worktree `.tmp/wt/bisect-1`, NSSubDual): `ps3recomp-lbp-bisect.patch` with `PS3RECOMP_BISECT=skipdraw|skiptex|skipengine` and `eng=`/`vrec=`/`drain=` STATS fields. Review + merge, then build with `make pkg` and test with `make wine-test` (first real use of the new tooling and of the RAM work tree: use `BUILD_JOBS=4 LBP_TMPFS_SIZE=6g` while strata runs).
3. Owner test protocol for the bisect build: 4 runs (baseline, skipdraw, skiptex, skipengine) of ~2 minutes in the heavy part of level 1; send `logs\errors-*.log`. Also one run with `set "PS3_POLLTOP=30"` (poll-site table is empty in the latest log) and one with `PS3_USLEEP_BACKOFF_US=0` vs 20 vs 50.
4. Latest findings (win-v5 log): frame time 65-75 ms == guest flip-to-flip (gms ~66); present < 1 ms; fence waits ~20%; ~140 draws/frame; 5-6e6 usleep calls/s; JobManagerWorkers parked. Bottleneck is guest-side (PPU/SPU) or the draw-engine CPU on the ticker thread; the bisect build separates them.
5a. FIXED (merge 71f3cf6): `make wine-test` RAM guard now per-service (Wine runner tmpfs 4g + 3 GB, no per-job term); verified with a real default `make wine-test PKG=out/pkg-bisect/pkg MINUTES=2` = PASS.
5c. 2026-12-17 night: merged usleepyield (9de6753), built dist/win-v7. Owner run needed: win-v7 as is, then again with `set "PS3_USLEEP0_YIELD=0"`; compare fps/gms/[USLEEP]. Also add PS3_POLLTOP=30. KNOWN: tools/test_rsx_immediate_vertices.py fails to link (rsx_bisect_on undefined, caused by the bisect patch; needs rsx_bisect.c in that test's build); FIXED by merge of bisecttestfix: ci-tests = 68/0/3.
5b. `make pkg` first real run (2026-12-16): PASS with BUILD_JOBS=5 LBP_TMPFS_SIZE=6g (fresh lift + cold compile in RAM, no cache), exe sha256 e352ce19... (bisect build).
5. Remaining AGENTS.md leftovers: the rule line "Default to NSSub on strata" is superseded by the NSSubDual preference; fix wording.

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
