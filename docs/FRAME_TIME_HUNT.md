# Frame-time hunt: findings, numbers, owner protocol

Status 2026-12-17. Goal: find why LBP1 sits at ~15 fps (frame ~65 ms) on the owner's RTX PC in every run.

## Established facts (owner logs, real PC)
| Fact | Evidence |
|---|---|
| Rendering is not the limit | skipengine (draw engine fully off): 15.4 fps, eng=1 ms/s (logs 2026-12-16) |
| usleep(0) poll storm was ~5e6 calls/s (0.2-0.4 us each, no yield) | [BLOCKSUM] syscall 141, sys_timer.c usec==0 returns at once |
| The yield patch (v7) cut it to ~0.8e6/s but fps stayed 15.0 | logs/errors-10062452-26014.log: [USLEEP] b0~8e5/s, yield0~b0, gms 64.6 |
| The storm is from func_0037E8C8 (wait loop on 7 u16 counters), not func_0072C2A8 (that one calls usleep(10) and is idle) | .tmp/nssub-idea-producer-1/report.md (code-read) |
| All 6 JobManagerWorkers parked on an empty queue (no lost wakeup found in our sem HLE) | same report, gprof lines |
| FMOD plugin work is NOT dropped with the launcher defaults (SPU_INTERP_UNLIFTED=1); interpreter img4 ~22-24M steps/s ~ 0.7 core | .tmp/nssub-idea-fmodaudio-1/report.md |
| cellGcmSetWaitFlip is a fabricated 64 x Sleep(1) (up to 64 ms/frame, never pumps); beat clock is GetTickCount64 (15.6 ms lattice); flip DONE only at HLE boundaries | cellGcmSys.c:611-627, boot_main.cpp:925-954, verified by the decision agent |
Refuted: "33 ms event-queue full timeouts" (really ~17-19 ms/call), "FMOD jobs are dropped".

## New diagnostics in v9 (patches 25/26/27)
[PACE] (per second): beats/s flips_queued/s flips_drained/s flip_done/s pump/s setwaitflip/s + avg/max ms, flipstatus_polls/s, evq_recv/s evq_tmo/s, present/s frames/s.
[THREADS] per host thread: cpu% wait% blocked ms/s poll/s in=<syscall/hle> cur=<guest pc>; main thread now visible.
[SPUJOBS] per SPU image: runs/s avg_ms max_ms busy_ms/s interp_entries/s interp_steps/s; walkers, evf waits, pm admits, queue depth.

## Wine/lavapipe reference numbers (3 min, 4 CPUs; NOT representative of the RTX PC, shows the lines work)
Baseline t=4s: pump/s=21859, flipstatus_polls/s=669 (flipstatus_wait 668), evq_recv/s=46 evq_tmo/s=33, present/s=2.
[THREADS] busy: spu-task 39% cpu, spurs-pm 11%, FMOD stream 3% (blocked 718 ms/s in sys_lwmutex_lock), all others ~0%.
[SPUJOBS] t=4s: img=100 PM runs=447/s avg 2.3 ms busy 1037 ms/s, img=4 interp 1091 entries/s 9.3M steps/s, evf_waits 70-96/s = 910-925 ms/s waiting.
Runs: baseline / SETWAITFLIP=pump / block all PASS (crash=hang=fatal=0).

## Owner run protocol (v9) -- see dist/PACKAGES.txt
R0 baseline, R1 PS3_SETWAITFLIP=pump, R2 PS3_VBLANK_HZ=120, R3 PS3_FLIP_IMMEDIATE=1, optional R4 SETWAITFLIP=block. 45-60 s steady, heavy part of level 1.
Decision numbers: setwaitflip_avg_ms and setwaitflip/s (is the fake wait ~64 ms x 15/s?), flips_drained/s vs frames/s, evq_tmo/s, main-thread cpu% vs blocked, [SPUJOBS] busy_ms/s, fps per run.
Interpretation: if R1/R3 move fps -> pacing/flip emulation was the limit. If [THREADS] shows main at high cpu and no knob moves fps -> guest compute (find via cur= pc); if main mostly in=sys:xx wait -> follow that object.

## Open (not done)
P4 spursafe (event waits instead of Sleep polls in SPURS), P5 frametrace, FMOD lift (broken audio, keep off), interpreter speedups.

## Night 2 (2026-12-18) update
- v9 owner logs (5 runs): pacing knobs (SETWAITFLIP/VBLANK_HZ/FLIP_IMMEDIATE) do NOT change fps (12.5-14.3); LBP never calls cellGcmSetWaitFlip. Pacing theory is dead.
- Main thread: ~64% of the ~70 ms frame waits in func_0037E8C8 on the WWS job-manager row: min of 7 u16 consumer lanes >= submit ticket (code-read, .tmp/n2/mainloop/report.md). Producer = SPU-side policy module pm_wws (img=100), ~100 PM runs/frame, 1.7 ms wall each, 5 lanes: 100 x 1.75 / 5 ~ 36 ms. Printed host threads use only ~1.1-1.25 cores of 16: latency-bound chain, not throughput-bound.
- PM runs: 190 KB hash/staging is NOT in the gameplay path (persistent contexts, stage_ms=0). PM lifted tag/event loops are HOST BUSY-SPINS (channel reads never block by default): wall 1.75 ms vs ~0.3 ms CPU is unresolved (GetThreadTimes has 15.6 ms granularity): patch 30 [PMWAIT] measures it with real thread CPU time.
- Movie: first 5 s 36 fps, then 10 fps; Bink SPU decoder (img=1) runs in one persistent spu-task thread, invisible in logs; audio lag likely rate mismatch (movie produces audio at half speed, mixer consumes fixed 187.5 blocks/s).
- FMOD interpreter (img=4) 25-31M steps/s. Fast interpreter prototype (patch 29, in review): bit-exact differential on 620k single-instruction cases + 20k random programs, 1.7-3.0x faster.
- Patches landed: 28 hostprof, 30 pmwait. Patch 29 pending review. dist/win-v10 = diagnostics build.
