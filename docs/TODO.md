# TODO (parked work, ordered by owner priority)

Owner priority (2026-12-16): first make the game PLAYABLE (graphics, rendering, frame rate), then polish (audio). Design for 4-core machines. Only portable (Vulkan-capable platform) patches.

## Playability (now)
- Verify submit batching on the RTX (`dist/win-batch`): fps, `sw`/`wm`/`bt=`/`fl=` in STATS.
- Guest-side hitches (see `PS3_GUEST_PROF=1 PS3_SCBLOCK_PROF=1` runs).
- Flip pacing / present off the ticker thread (perf analysis P1/P3).
- Remaining per-frame depth readbacks (hook flushes) and per-present full-frame readback.
- Occasional visual glitches (needs screenshots/notes from the owner).
- 4-core thread budget: audit busy/spinning host threads.

## Polish (later)
- Audio: the game's audio producer (FMOD mixing on the interpreted SPU image 4, about 0.7 core) falls behind when the CPU is saturated, so audio feels frame-locked. Cheap candidates: raise the mix thread priority behind a platform seam, larger audio ring.
- FMOD offline lift (PARKED): check whether the FMOD DSP plugin blobs are present in the EBOOT as plain SPU code and can be lifted ahead of time and registered as extra images (would remove most of the 0.7 core). Investigation job was started (`.tmp/nssub-fmodlift-1/`, checkpointed) and paused on purpose; resume it when audio becomes a priority. Needs a run-time byte-equality check (FMOD may patch relocated code) and an audio A/B.
- Native SPU job promotion (lbp-port technique): needs tooling not in our pin.
- `AUDIO_UNDERRUN` is documented but not implemented.
- Exe size: /OPT:REF,/OPT:ICF not used yet (see exe-size report); inline stores are the 53 MB growth.
