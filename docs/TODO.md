# TODO (parked work, ordered by owner priority)

Owner priority (2026-12-16): first make the game PLAYABLE (graphics, rendering, frame rate), then polish (audio). Design for 4-core machines. Only portable (Vulkan-capable platform) patches. Changes go through agent branches + reviewed MRs (see AGENTS.md).

## In flight / queued (resume after the strata restart)
1. Branch `agent/maketargets-1` (worktree `.tmp/wt/maketargets-1`, NSSubDual): `make pkg|wine-test|host-tests|patch-check|ci-tests|doctor`. Open defect sent back: `patch-check` printed OK but the tree was NOT patched (git apply silently no-op inside a repo subdir); fix = `git init` in each tree + reverse-check + sentinel markers + negative test. Merge only after `make patch-check` shows sentinels and `make ci-tests` reports real counts (>= 66 tests on the patched tree). Needs an independent review (different agent) before merge.
2. Branch `agent/bisect-1` (worktree `.tmp/wt/bisect-1`, NSSubDual): `ps3recomp-lbp-bisect.patch` with `PS3RECOMP_BISECT=skipdraw|skiptex|skipengine` and `eng=`/`vrec=`/`drain=` STATS fields. Review + merge, then build with `make pkg` and test with `make wine-test` (first real use of the new tooling and of the RAM work tree: use `BUILD_JOBS=4 LBP_TMPFS_SIZE=6g` while strata runs).
3. Owner test protocol for the bisect build: 4 runs (baseline, skipdraw, skiptex, skipengine) of ~2 minutes in the heavy part of level 1; send `logs\errors-*.log`. Also one run with `set "PS3_POLLTOP=30"` (poll-site table is empty in the latest log) and one with `PS3_USLEEP_BACKOFF_US=0` vs 20 vs 50.
4. Latest findings (win-v5 log): frame time 65-75 ms == guest flip-to-flip (gms ~66); present < 1 ms; fence waits ~20%; ~140 draws/frame; 5-6e6 usleep calls/s; JobManagerWorkers parked. Bottleneck is guest-side (PPU/SPU) or the draw-engine CPU on the ticker thread; the bisect build separates them.
5a. FIXED (merge 71f3cf6): `make wine-test` RAM guard now per-service (Wine runner tmpfs 4g + 3 GB, no per-job term); verified with a real default `make wine-test PKG=out/pkg-bisect/pkg MINUTES=2` = PASS.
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
