# Vulkan backend STATS lines (`PS3RECOMP_VK_STATS=1`)

Opt-in, strictly observational diagnostics for the Vulkan RSX backend
(`ps3recomp/libs/video/rsx_vulkan_backend.c`, `rsx_draw_engine.c`,
`rsx_shader_spirv.cpp`). They are meant to explain where CPU/frame time goes on
a real Windows machine (the user's RTX box) without needing a debugger or a GPU
capture.

The instrumentation is in `docker/patches/ps3recomp-lbp-vkstats.patch`, applied
last in the patch order:
`win, gfxfix, paths, vkwin, vkwin-m3, crashdiag, inputfix, spufix, logfix,
vkstats` (so `logfix`'s `ps3_log_errf` helper is already in place).
STATS lines are written through `ps3_log_errf` from `runtime/ps3_log.h` (format
into one stack buffer, then a single `fwrite` to stderr), so each line is one
write.

The runtime default is **off** (the Windows launcher now sets it to 1 unless already defined): when `PS3RECOMP_VK_STATS` is unset (or `0`/empty), both
counters and timers are skipped: the code costs one cached environment check
per instrumented call, takes no timing calls, updates no counters/timers, adds
no waits or allocations, and writes no output. When enabled, all counters and
timers live in static structures and the only formatting is one line per
second plus one worst-frame line every 10 seconds. Enabling it adds small CPU
overhead and changes timing, so use it for diagnosis, not for regression gating.

## Enabling it on Windows

Set the environment variable before launching the game, then run the
Introduction level for ~10-60 seconds:

```bat
set PS3RECOMP_VK_STATS=1
LittleBigRecomp.bat
```

or put `set "PS3RECOMP_VK_STATS=1"` in the launcher just before the game
starts (the Windows launcher does this by default). The lines are written to **stderr** on
purpose: in the launcher's default quiet mode (`LBP_LOG` unset/0) stdout goes to
`NUL` and stderr is captured in `logs\errors-HHMMSScc-random.log` (the launcher
deletes that file only when it is empty, so STATS lines keep it). In full
logging mode (`set LBP_LOG=1`) stderr is merged into `logs\run-*.log` and the
console.

To extract just the stats lines from a quiet-mode run:

```bat
findstr /c:"[RSX vulkan][STATS]" logs\errors-*.log
```

When sharing a report, sending the whole `logs\errors-*.log` is best (the
startup/context lines around the STATS lines are useful). A run with no Vulkan
present produces no STATS lines. Only the Vulkan backend prints
`[RSX vulkan][STATS]` lines; the shared engine/shader instrumentation is inert
unless the variable is set, and D3D12/Metal runs emit no STATS output even when
it is set.

## Output shape

At the end of a presented frame, when at least ~1 second has elapsed since the
last print, **one** compact line is written to stderr (under 200 characters)
via `ps3_log_errf` (single fwrite):

```
[RSX vulkan][STATS] t=12s fps=2.00 fr=500/900 dr=930 sw=930/930 wm=1234 pl=0 glxl=0/0 tx=1.2MB sn=0/0 rb=0.0MB hb=12|s=120,p=2,b=0,f=5,h=0,r=0,w=0,z=0,g=0
```

All counters are accumulated over the current ~1 second window and reset when
the line is printed. `t` is wall time in whole seconds since the first
presented frame with stats on. Times are milliseconds, printed rounded to whole
ms; `MB` means MiB (1024*1024 bytes). The engine timers after `|` are cumulative
over the same window.

Every ~10 seconds since the first printed line, one extra line reports the
single worst (longest-interval) frame in that 10 second window:

```
[RSX vulkan][STATS][WORST] t=20s frame=41 ms=1800 dr=1120 sw=1120/1120 wm=1780 pl=2 xl=54
```

It is printed after the per-second line when both are due, and the 10 second
worst-frame window is reset afterwards.

## Field reference - per-second line

| Field | Meaning |
|---|---|
| `t` | Seconds since the first presented frame with stats enabled (wall clock). |
| `fps` | Frames presented in the window divided by the window wall time. |
| `fr` | `avg/max` frame interval in ms: `avg = window_ms / frames`; `max` is the longest gap between consecutive presented frames in the window. |
| `dr` | Draws per frame in the window. Uses the engine's issued draws when the draw engine is active, otherwise the backend draw calls. Truncated to an integer. |
| `sw` | `submits/waits` per frame in the window (truncated integers). Submits are `vkQueueSubmit` calls (draws, clears, uploads, readbacks and the swapchain present submit); waits are `vkWaitForFences` calls. There is one synchronous submit+wait per operation in this backend. |
| `wm` | Total ms blocked in `vkWaitForFences` during the window (submit waits plus the swapchain present fence wait). Compare this with the wall time in the window (`frames * fr_avg`) to see how much of the frame time is GPU/driver drain; `wm` is host wait, not a GPU timestamp. |
| `pl` | Backend pipelines created in the window (`vk_eng_pipeline_create` successes). Each pipeline translates a vertex and fragment program and creates the Vulkan shader modules; driver `vkCreateGraphicsPipelines` variants are created lazily on first draw. |
| `glxl` | `glslang/translate` in ms: total time inside glslang for all HLSL->SPIR-V calls in the window (parse, link, mapIO, SPIR-V legalization), followed by total time inside `vk_eng_translate` (glslang plus `vkCreateShaderModule`). |
| `tx` | MiB uploaded into Vulkan images by the engine in the window (`vk_eng_upload_region`): decoded texture levels, colour-target seeds/writes and other host->image uploads. |
| `sn` | `depth/colour` snapshot callback counts in the window. `depth` is `depth_snapshot` callbacks (a depth target resolved to a sampleable texture because a later pass samples it). `colour` is `color_snapshot` callbacks (same-target colour feedback copies). The Vulkan backend currently implements only `depth_snapshot`, so colour is normally 0. |
| `rb` | MiB read back to guest memory in the window: requested bytes of backend colour `readback` plus `depth_readback` callbacks (`w*h*4` per call). Presentation readback is excluded. High `rb` together with high snapshots or high engine `z`/`g`/`b` indicates the GPU->guest round-trip path is active. |
| `hb` | Host-visible buffer allocations in the window (`vk_create_host_buffer` successes). Decoded texture uploads, readbacks and per-draw staging allocate these. |
| `s` | Engine `sink_end` total time in ms: all draw issue work for the window, including vertex fetch, pipeline lookup, texture binding, constants and the backend draw call. It includes the `p`, `b`, `f`, `h` timers below (do not add them to `s`). |
| `p` | Engine `eng_pipeline_get` time in ms: pipeline cache/key lookup and creation (includes backend shader translation when a key is new). |
| `b` | Engine `sink_bind_textures` time in ms: resolving sampled textures, content checks/decoding/uploads, depth snapshots and guest-memory readback routes. |
| `f` | Engine `dc_fetch` time in ms: vertex fetch/compaction and staging setup. |
| `h` | Engine texture content-hash time in ms (`eng_texture_content_hash`). |
| `r` | Engine `rsx_draw_engine_guest_read` time in ms (NV3089 transfer reading guest-memory surface bytes back from the GPU). |
| `w` | Engine `rsx_draw_engine_guest_wrote` time in ms (NV3089 transfer pushing guest bytes into a colour target). |
| `z` | Engine `eng_zdepth_to_guest` time in ms (depth target stored into guest memory as zeta bytes). |
| `g` | Engine `eng_surface_to_guest` time in ms (colour surface stored into guest memory for format-reinterpreting sampling). |

Engine timers (`s,p,b,f,h,r,w,z,g`) are populated when the register-file draw
engine is the active path (the normal Vulkan package with
`PS3RECOMP_VK_GUEST_PROGRAMS=1`). On the fixed-function/vtable path they read
zero; the backend fields (`fps/fr/sw/wm/pl/glxl/tx/sn/rb/hb`) still work.

## Field reference - worst-frame line

`[RSX vulkan][STATS][WORST]` is emitted at most once per 10 seconds while
frames are being presented. It describes the single frame with the largest
interval (end-of-present to end-of-present) in that 10 second window:

| Field | Meaning |
|---|---|
| `t` | Seconds since stats started. |
| `frame` | 1-based presented-frame number since stats started. |
| `ms` | That frame's interval in ms (same measure as `fr` max). |
| `dr` | Backend draw calls recorded during that frame. |
| `sw` | `submits/waits` recorded during that frame. |
| `wm` | Wait ms spent in `vkWaitForFences` during that frame. |
| `pl` | Pipelines created during that frame. |
| `xl` | Backend `vk_eng_translate` ms during that frame (shader translation included in the hitch). |

Use the worst line to tie a hitch to its cause: high `pl`/`xl` means a shader
translation/pipeline-creation hitch; high `wm` with high `sw` means synchronous
submit/wait stalls; high `dr` alone means a heavy draw burst.

## How to read a report from the user's machine

1. **Confirm the ~2 fps scene and the synchronous wait cost.** Look at `fps`
   and `fr`; at ~2 fps they are ~2 and ~500 ms. On the heavy 3D line
   `dr` (draws per frame) is hundreds to ~1000. If `sw` (submits and waits per frame)
   is of the same order as `dr` plus clears/uploads/readbacks/present, and
   `wm` is a large fraction of `frames * fr_avg`, the per-operation synchronous
   `vkQueueSubmit`+`vkWaitForFences` design is dominating. `wm` is total wait
   ms in the window; divide by frames for wait ms per frame.
2. **Check the depth/colour readback loop.** In the Introduction level expect
   many depth snapshots (`sn` depth count > 0), `tx` MB, and especially
   `rb` MB. A very large `rb` (hundreds of MB per second / GB-range per frame
   equivalent), with `z` / `g` / `b` / `h` engine timers near `s` or many
   backend readbacks, means depth or colour targets are being read back through
   guest memory and re-decoded/re-uploaded. `sn` `colour` stays 0 on this
   backend because colour snapshots are not implemented there; colour feedback
   falls back to the guest-memory path, which shows up in `rb`, `tx` and
   `b`/`g`.
3. **Check shader and pipeline compile stalls.** `pl > 0` with large `glxl`
   (first number glslang, second backend translate) in a window means HLSL ->
   SPIR-V is being compiled on the render thread; the timing split in the
   engine/code shows parse/link/legalization. Look at `[WORST]` lines for a
   single frame with large `ms`, `pl` and `xl` (a pipeline-creation hitch). If
   the hitch has high `wm` instead, it is a submit/drain stall, not shader
   compilation. Driver `vkCreateGraphicsPipelines` compilation happens lazily
   inside the engine draw (`s`) and is not part of `xl`.
4. **Check texture/level-load streaming.** Big `tx` (upload MB), high `hb`
   (staging allocations) and high `f`/`b`/`h` during loading/streaming mean
   decoded textures are being re-hashed/uploaded; `h` is the content-hash CPU
   cost and `tx`/`hb` show upload churn.
5. **Check engine CPU distribution per draw.** Compare `p`, `b`, `f`, `h`
   against `s`: `b` near `s` points at texture binding/hashing/snapshot work;
   `f` near `s` points at vertex fetch/compaction; `p` near `s` points at
   pipeline lookup creation; `r`/`w`/`z`/`g` show guest-memory transfer and
   readback work that is outside the simple draw loop.

A minimal report is one `logs\errors-*.log` (filtered or full) from a ~10 second
Introduction-level run with `PS3RECOMP_VK_STATS=1`, plus a note of whether
`PS3RECOMP_VK_GUEST_PROGRAMS` was set (it is on by default in the Vulkan
package) and the resolution. Even the first few per-second and `[WORST]` lines
usually distinguish the four main causes above.

# Additions for docs/VK_STATS.md (proposed; not applied to the tracked file)

Add to the field list, between `hb=` and the `|` separator:

| field | meaning |
|---|---|
| `bt=B/D` | batched submits (`B`) and draws recorded into them (`D`) in the window. Only batches with at least one draw count. Present only with `PS3RECOMP_VK_BATCH` on (default). |
| `fl=o,r,s,p,h,d,g,c,t,q` | flushes of an open batch in the window, by reason, in this fixed order: `o` other (a non-batched op needed a fresh command buffer), `r` readback, `s` snapshot (unused since the snapshot copy joins the batch; kept at 0), `p` present, `h` engine submit-and-wait hook (guest reference points), `d` destroy (a resource or framebuffer/pipeline was released), `g` ring full (vertex, index or UBO ring), `c` batch cap (`PS3RECOMP_VK_BATCH_MAX_DRAWS` draws), `t` retire list full (staging retire cap), `q` descriptor pool exhausted (flush and retry). |

Shutdown (with stats on, if any batch ran) prints one extra line:

```
[RSX vulkan][BATCH] batches=N draws=D fallback=F setfail=S fl=o,r,s,p,h,d,g,c,t,q
```

`fallback` counts draws that could not be batched (ring/pool/begin failure) and
went through the unbatched path; `setfail` counts descriptor-set allocations
that failed once and were retried after a pool flush. Both are normally 0.

Reading the line: a healthy heavy scene shows `sw` (submits per frame) close to
the number of required sync points (`p` + `h` + `r` + `d` per frame), not to the
draw count. Large `g` or `c` means the ring or cap knobs are small for the scene.

Environment knobs (read once, at the first engine draw or the first join op):

| variable | default | meaning |
|---|---|---|
| `PS3RECOMP_VK_BATCH` | `1` | `0` = old per-op submit path (kill switch) |
| `PS3RECOMP_VK_BATCH_RING_KB` | 8192 (vertex and UBO), 2048 (index) | ring size in KiB, all three rings; minimum 16. Rings grow only while idle. |
| `PS3RECOMP_VK_BATCH_MAX_DRAWS` | 4096 | draws per batch (1..4096) |
| `PS3RECOMP_VK_BATCH_POOL_SETS` | `MAX_DRAWS` | descriptor sets in the batch pool |
| `PS3RECOMP_VK_BATCH_RETIRE_KB` | 262144 | staging memory kept for the retire list before a flush |
| `PS3RECOMP_VK_BATCH_FAST` | `0` | `1` = per-draw fast path (cached descriptor sets, persistent render pass, bind elision; patch 44) |
| `PS3RECOMP_VK_BATCH_CACHE_SETS` | 256 | fast descriptor-cache capacity (power of two 2..256; small values exercise the full-table flush path) |

Threading note: the batch is owned by the backend's one driving thread (the
vblank/present ticker); no lock. See the comment above `s_bat` in
`libs/video/rsx_vulkan_backend.c` (once the patch is applied).

# VK_STATS.md additions: STATS v2 (`ps3recomp-lbp-statsv2.patch`)

> Paste-ready section for `docs/VK_STATS.md`.

## STATS v2: appended per-second fields

The STATS line gains five fields at the END (existing order unchanged):

```
... z g pres=<ms> rbms=<ms> fp50=<ms> fp90=<ms> fp99=<ms> [eng=<ms/s> vrec=<ms/s> drain=<ms/s>]
```

The bracketed tail appears only in builds with `ps3recomp-lbp-bisect.patch`
applied (Vulkan); it is always last, so older parsers keep working.

| field | meaning |
|---|---|
| `pres=` | mean `vk_cb_present` wall ms per frame |
| `rbms=` | mean gated readback ms per frame (copy + invalidate + submit of the full-frame readback). 0 when no consumer is active (`PS3RECOMP_VK_PRESENT_READBACK` unset, no `PS3RECOMP_VK_DUMP`) |
| `fp50/90/99=` | frame-interval percentiles over the window (exact nearest-rank on a 512-entry ring) |

## STATS v2: `[GUEST]` line (`PS3_GUEST_PROF=1`)

```
[GUEST] t=<s>s fr=<frames> gms=<ms> poll=<n>/s pt=<lr>:<tid>,<lr>:<tid>,<lr>:<tid> sc92=<ms/s> sc102=<ms/s> sc130=<ms/s> rows=<n>
```

| field | meaning | source knob |
|---|---|---|
| `fr=` | frames presented in the window | always |
| `gms=` | guest busy ms per frame (sampling estimate) | `PS3_GUEST_PROF` |
| `poll=` | `sys_timer_usleep` calls per second | `PS3_GUEST_PROF` or `PS3_POLLSTATS=1` |
| `pt=` | top-3 usleep poll sites (lr:tid) | `PS3_POLLTOP=<s>` (zeros otherwise) |
| `sc92/102/130=` | blocked ms per second in those lv2 syscalls (QPC clock) | `PS3_GUEST_PROF` (or `PS3_SCBLOCK_PROF`) |
| `rows=` | claimed per-thread counter rows (max 256). At 256 the first overflowing thread logs once and later threads use a shared atomic (exact) | always |

Notes:
- `sc=` values are QPC-based (sub-ms). Earlier builds used `GetTickCount64`
  (about 15.6 ms steps) and are not comparable.
- `poll=` is a cheap per-thread counter. `pt=` costs a linear scan per usleep
  call and is therefore NOT enabled by the launcher.
- Cost: measured on Linux x86-64 only: 0.49 ns per counted syscall, 0.49 ns per
  usleep. Windows cost not measured.

## USLEEP backoff (`ps3recomp-lbp-usleepbackoff.patch`)

Tight `sys_timer_usleep` polls escalate their real sleep up to a cap.
`PS3_USLEEP_BACKOFF_US`: runtime default OFF (unset/empty = 0). The launcher
sets 20. The requested real sleep is at most 5x the request; wall-clock adds
OS timer slack (~50 us on Linux). See `NOTES.md`.

## Bisect cuts + eng/vrec/drain (`ps3recomp-lbp-bisect.patch`)

The STATS line gains three fields at the very END (after `fp99=`), only when
`PS3RECOMP_VK_STATS=1` and the bisect patch is applied:

| field | meaning |
|---|---|
| `eng=` | draw-engine draw/clear handling ms per second of window, on the ticker thread (includes everything below) |
| `vrec=` | Vulkan draw-recording ms per second inside the backend (`vk_eng_draw*` wrapper around the `.draw` vtable slot) |
| `drain=` | whole RSX FIFO drain ms per second (`cellGcm_rsx_process_fifo`, covers all callers incl. the vblank ticker) |

By construction `drain >= eng >= vrec`; `eng - vrec` is the engine's own CPU
(state tracking, vertex fetch decisions, pipeline bookkeeping), `drain - eng`
is the ticker's non-draw work. All three are gated by `PS3RECOMP_VK_STATS`;
when unset the accumulators are never armed (one cached env test per drain).
Clock-pair cost measured at ~22.5 ns (Linux), so per-draw timing needs no
sampling: ~140 draws/frame ~ 3.5 us/frame vs a 65 ms frame.

Reading it for the ~65 ms/frame problem: if `drain=` (or the STATS `s=` field)
is small while fps stays low, the time is NOT in the draw path — look at guest
(`[GUEST] gms=`) or elsewhere. If `eng=` is large and `vrec=` is most of it,
the bottleneck is Vulkan command recording; if `eng=` is large and `vrec=`
small, it is the shared engine's own CPU.

### `PS3RECOMP_BISECT` pipeline cuts

Comma list, parsed once per process; unset/empty = off (byte-identical
behaviour). Tokens:

| token | cut |
|---|---|
| `skipdraw` | Vulkan backend counts draws (STATS `dr=` still counts) but records no `vkCmdDraw*`; all state tracking and render-pass structure kept |
| `skiptex` | host texture uploads skipped in `vk_eng_upload_region` (returns success); `tx=` bookkeeping kept — expect visual corruption, this is a bisect tool |
| `skipengine` | shared draw engine consumes RSX draw commands but does no translate/submit (earliest cut; clears still run, frame reaches backend as clears + surface management; STATS `dr=` falls to 0) |

Cuts are cumulative when combined (e.g. `skipengine,skiptex`). Unknown tokens
are ignored. The parser has a GPU-free unit test (`ctest -R rsx_bisect`); the
container does not forward arbitrary env, so the flags are exercised via that
test plus owner runs on Windows with the launcher env.

## Batched-draw fast path (`PS3RECOMP_VK_BATCH_FAST=1`, patch 44)

Default OFF; requires the patch-16 `PS3RECOMP_VK_BATCH` master (default ON).
With `PS3RECOMP_VK_BATCH_FAST=1`, consecutive batched engine draws reuse cached
descriptor sets (dynamic UBO offsets, bounded table keyed on resolved
views/samplers/UBO/ranges with a full resolved-field compare on a hash match,
never rewritten while in flight), keep one render pass open across same-target
draws (closed before every non-draw command, snapshot, readback, upload,
clear, present and feedback draw), and elide unchanged pipeline / viewport /
scissor / stencil-reference / depth-bounds binds. With the knob off the old
per-draw command sequence runs (only the UBO binding type is dynamic).
Each new render pass still gets the ordering ALL_COMMANDS memory barrier and
per-target image barriers at pass open (not per draw/set).

With `PS3RECOMP_VK_STATS=1`, the shutdown `[RSX vulkan][BATCH]` line now ends
with ` fast=0|1 sets=N dchit=N dcmiss=N rpbeg=N bars=N bad_open=N bad_cache=N
cclr=R,G,F fb=N`: batched-path descriptor-set allocations, fast cache
hits/misses, render-pass begins, barrier-batch counts, the invariant counters
(must be 0; any non-draw path/CB end/feedback guard with the fast render pass
still open increments `bad_open`; a hash match with different resolved
descriptor fields increments `bad_cache`), descriptor-cache clears by reason
(release/grow/full-table), and real attachment-detection hits (`fb`). Patch 43's `PS3_VK_DRAW_PHASES=1` / `[RSX vulkan][DRAW]`
line is preserved: its `dchit`/`dcmiss` placeholders are fed the real fast
cache counters, and `sets/upds/rpbeg/bars` count actual descriptor-set
allocations/updates, render-pass begins and barrier batches (misses/pass
opens only with the fast path on). Environment knobs: `PS3RECOMP_VK_BATCH_CACHE_SETS=<2..256>`
(default 256, power-of-two cache capacity; small values exercise the
full-table flush path) and test-only `PS3RECOMP_VK_BATCH_TEST_FEEDBACK=1`
(forces one pass per draw so the automated test proves the guard closes the
pass) / `PS3RECOMP_VK_BATCH_TEST_SELF_SAMPLE=1` (substitutes the current
colour target into a bound texture unit so the real attachment-detection loop
fires; artificial self-feedback draw, not for normal runs). `make
linux-vk-patched` runs `vk_batch_stream` (146 draws incl. read-back-visible
per-draw UBO-constant draws, OFF/ON + ring/cap/cache/feedback/self_sample
variants, lavapipe OFF goldens),
`vk_batch_stress` (3 randomized seeds + 3 variants), and host-mode ctests
`vk_host_depthsnap`, `vk_host_colorsnap`, `vk_host_depthtex`, `vk_host_rtt`,
`vk_host_mrt`, `vk_host_cube` with `PS3RECOMP_VK_BATCH_FAST=1` and
`FAIL_REGULAR_EXPRESSION` guards on `bad_open`/`bad_cache`/`MISMATCH`.
NVIDIA/RTX speedup is not measured by these tests.

## Snapshot release/recycle stats (`PS3RECOMP_VK_SNAP_DEFER`, patch 46; pool sizing/bounded copies/reuse, patch 49)

`PS3RECOMP_VK_SNAP_DEFER` (default ON; `=0` restores the old synchronous
`vk_bat_quiesce` + destroy per released snapshot) defers colour-feedback
snapshot image destruction until the submission that last used the image has
completed, and recycles completed images through a bounded pool.
Since patch 49 `PS3RECOMP_VK_SNAP_POOL` / `PS3RECOMP_VK_SNAP_RETIRE` default
to **adaptive** (unset = grow on demand up to the byte cap; explicit values
keep the fixed counts) and `PS3RECOMP_VK_SNAP_POOL_MB` defaults to 256 MB
capped at ~1/16 of device-local VRAM (1/32 on unified/integrated memory);
`PS3RECOMP_VK_SNAP_IDLE_FRAMES`
(default 30) evicts the free list after idle presented frames.
`PS3RECOMP_SNAP_REUSE` (engine, default ON) reuses the previous snapshot of a
target when its write serial is unchanged (all colour writers bump it), and
`PS3RECOMP_SNAP_PARTIAL` (engine, default ON) copies only a statically proven
sampled rectangle (full-copy fallback for any non-provable shader/VP/wrap
case).
Pool entries are keyed by format, extent, usage and render-pass/framebuffer;
entries for a released render target (resize/HDR switch) are evicted, and
stale entries are preferred victims when the pool is full.

With `PS3RECOMP_VK_STATS=1`:

- `[RSX vulkan][STATS]` appends
  `snnew=N snrec=N sndef=N snfw=N snpool=N snret=N`: snapshot images created /
  recycled from the pool / releases deferred to the retire list / forced
  back-pressure waits in the window, and the current free-list / retire-list
  sizes. The existing `sn=depth/colour` field is unchanged (engine callback
  counts).
- Shutdown prints one total line
  `[RSX vulkan][SNAP] new= recycled= deferred= forced_wait= destroyed=
  evicted= live= pool= retire= poolmb= peakmb= bad_reuse= bad_key=
  bad_double= waits= defer= poolmax= retiremax= poolmbcap=`: cumulative
  snapshot destinations created, recycled, deferred releases, forced waits,
  images destroyed, stale pool entries evicted, live snapshot image objects
  (must be 0 after engine shutdown), remaining pool/retire entries (must be 0),
  `poolmb` = pool+retire MB at shutdown (0), `peakmb` = **measured high-water**
  of pool+retire bytes during the run, `poolmbcap` = configured cap, invariants
  `bad_key` (pool key match mismatch), `bad_reuse` (recycled before fence) and
  `bad_double` (snapshot handle released/retired twice) — all must be 0 — a
  successful submit+wait count, and the knob/cap values. The byte accounting is
  an estimate `w*h*bpp` (not `VkMemoryRequirements`), excludes live surface
  snapshot destinations, and allows one over-cap in-flight release held until
  its wait (so `peakmb <= poolmbcap + one image`; a 1080p RGBA16F image is
  16.6 MB, so default POOL=4 can hold 66 MB of the 96 MB cap).
- Patch 49 appends to `[RSX vulkan][STATS]`:
  `snpart= snfullp= snrcand= snrhit= sncopykb= snus=` (partial/full colour
  copies, snapshot reuse candidates/ hits, bytes actually copied vs the
  counterfactual full copies, mean CPU us per colour snapshot request) and to
  `[RSX vulkan][SNAP]`: `shrunk= sn_reuse_candidates= sn_reuse_hits=
  sn_partial= sn_full= sncopykb= snfullkb= cpu_us= poolmode= retiremode=
  idlemax= vramcapmb= viewhits= umamode= objfail= viewevict=`. `umamode=1`
  means the unified-memory 1/32 cap rule applied; `objfail` counts failed
  engine object allocations (must be 0; object-table pressure evicts pooled
  snapshot cut views first, `viewevict`) and the per-recycled-image view cap
  is 4. A healthy adaptive run after the first
  frame shows `new` ~ working-set size, `forced_wait=0`, `recycled` high,
  `viewhits` ~ `recycled`, `poolmode=retiremode=1`; a real ultra-phase log
  should be read with `snrcand`/`snrhit` to see how many snapshots reuse
  avoids when its writers are unchanged.
- A healthy deferred run shows `recycled > 0`, `deferred ==` snapshot releases,
  `forced_wait` small/bounded (count/byte caps), `evicted > 0` after a target
  resize, `VK_FL_DESTROY` (`fl=` sixth field, `d`) far below the old path,
  `bad_reuse=bad_key=0`, `live=0`, `pool=retire=poolmb=0`. The patch 43
  `[DRAW]` line and the patch 44 `[BATCH]` line are unchanged; `cclr` release
  clears still occur (now at reap/wait time for snapshot images).
- `vk_snap_stream` (ctest on lavapipe) runs the DEFER x FAST matrix on a
  136-draw stream (RGBA8/RGBA16F colour feedback, depth R32F/RGBA8 resolve
  destinations, ZETA depth-target recreate 1280->1408 with snapshots
  outstanding, display full-resolution feedback, RT A/B/A, 128->64 and
  96->48 resizes, mid-stream readbacks) and asserts image equality, the
  invariants above, the wait/flush drop, bounded `forced_wait`, stale
  eviction, measured `peakmb` (`POOL_MB=1`: 3.90 MB > 1 MB cap and <= cap +
  one 3.69 MB image), plus `RETIRE=64/2`, `POOL=0`, `POOL_MB=1` and `BATCH=0`
  variants (test-only seam `PS3RECOMP_VK_SNAP_TEST_USAGE_ALT=1`
  alternates a colour-copy usage bit to cover the usage key).
