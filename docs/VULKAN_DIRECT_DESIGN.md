# Vulkan direct path — design for `ps3recomp-lbp-vkdirect.patch` (slot 35, default OFF)

Companion to `docs/GRAPHICS_CALL_MAP.md` (the inventory). This document decides *what the
patch does*, what it can honestly claim, and how it is tested.

Scope (owner, 2026-12-18): this build is **strictly Vulkan**. The `rsx_backend` /
`rsx_draw_backend` callback interfaces exist today for D3D12, Metal and null backends; those
backends are **unmaintained in this build** (PROJECT.md: D3D12 is opt-in and unmaintained), so
this patch does not preserve their interface, adds no compatibility macros or `#ifdef` layers
for them, and spends no effort keeping them compiling or tested. Collapsing the callback
dispatch for the Vulkan build is allowed. Non-graphics platform calls still stay behind the
`runtime/platform` seams.

Evidence tags: **[measured]** = a number this agent measured or read from the owner's real run
log; **[guess]** = an estimate, not measured; every other statement is **[code-read]**.

## 1. Honest verdict first

**The function-pointer hop is not the cost.** Two-TU `-O2` benchmark on this host
(`.tmp/n2/vkdirect/hopbench`, target in a separate TU so the call cannot be devirtualised):
indirect call **1.26 ns**, direct call **1.51 ns** — the indirection is *not measurably slower*
(single-target indirect calls are predicted by the branch predictor). [measured]

The per-draw layer is 11 backend calls per draw (`sink_end_impl`,
`rsx_draw_engine.c:2531-2793`) × 171 draws/frame [measured `dr=171`] = **1881 hops/frame**,
worth ≈ **2.4 µs/frame**, i.e. **0.011%** of the measured 22.6 ms drain
(`drain=353 ms/s` at 15.6 fps). [measured cost × code-read count]

So: **collapsing the dispatch is a structure/hygiene change, not a performance fix.** It cannot
be sold as a frame-time win, and this patch must not claim one. The measurable per-draw costs are
the backend's own work inside the draw entry (`vrec` = 193 ms/s = 12.3 ms/frame = **72 µs per
draw** [measured]), which is *not* hop cost — it is 13 Vulkan entry points + 2 descriptor calls
+ up to 5 barriers + 3 memcpys per draw (see §5 of the call map). Even counting those at a
typical driver cost of ~20 ns per command [guess], command recording alone would be ~44 µs/frame,
so **the 12.3 ms/frame is not explained by the count of calls**; the dominant share is unattributed
and must be measured before anyone claims a gain.

What the patch is therefore worth, stated honestly:

| Benefit | Size | Tag |
|---|---|---|
| Fewer indirect calls (11 → 1 per draw) | ≈ 2.2 µs/frame | measured cost, code-read count |
| Removing the 7 pure staging copies (mirror state `s_e2` + `s_eng_bound`) | ≈ 68 KB of memcpy/frame ≈ 10 µs/frame | [guess] |
| Deleting the no-op slot (`bind_vertex_textures`) | ~0 | code-read |
| One implementation instead of a polymorphic interface; a clean place to add per-draw dependency tracking | not a number | code-read |

Total honest runtime gain: **well under 0.05% of frame time**. Do not merge this expecting fps.

## 2. The design

### 2.1 One record per draw instead of eleven calls

The engine already *has* the record — `sink_end_impl` computes targets, pipeline, constants,
textures, viewport, scissor, stencil ref, depth bounds and then copies them into the backend's
mirror state (`s_e2`, `s_eng_bound`) one slot at a time. The patch makes that state a **value
passed to one entry point** instead of eleven calls that each copy part of it:

```c
/* libs/video/rsx_draw_record.h (new) — pure host data, no Vulkan types. */
typedef struct rsx_draw_record {
    u32  targets[RSX_BE_MAX_COLOR_TARGETS]; u32 n_targets; u32 depth;   /* was bind_targets */
    u32  pipeline;                                                    /* was bind_pipeline   */
    const void* vs_cb; u32 vs_bytes;                                /* was bind_vs_constants */
    const void* ps_cb; u32 ps_bytes;                                /* was bind_ps_constants */
    u32  tex[RSX_BE_MAX_TEXTURES];  rsx_be_sampler_desc samp[...]; u32 tex_mask;  /* bind_textures */
    u32  vtex[...];   rsx_be_sampler_desc vsamp[...]; u32 vtex_mask;              /* bind_vertex_textures (ignored) */
    float vp[4]; int have_vp;                                       /* was set_viewport    */
    u32  sc[4];   int have_sc;                                      /* was set_scissor      */
    u32  stencil_ref;                                               /* was set_stencil_ref  */
    float depth_bounds[2];                                          /* was set_depth_bounds */
    rsx_topology topology; const void* vertices; u32 vertex_count, stride;
    const u32* indices; u32 index_count;                            /* was draw             */
} rsx_draw_record;
```

Engine side (`sink_end_impl`): fill the record, then

```c
if (g_vk_direct) be->emit(be->user, &rec);      /* new path: one call, no staging copy */
else             { /* the existing 11 calls, byte for byte as today */ }
```

The knob is a runtime branch, not a compile macro, so **one binary supports both paths** and the
A/B the owner asked for remains possible. The off path is the current code unchanged → byte-identical
command stream when off.

### 2.2 Why the entry point stays a function pointer

The engine-side fixtures observe engine behaviour **through** the backend interface:
`libs/video/tests/test_rsx_draw_engine.c` runs against "a stub backend that records what it was
asked for" (its own words, line 6), and `tools/test_rsx_immediate_vertices.py` compiles
`rsx_draw_engine.c` alone with no GPU and no Vulkan. If the engine called the Vulkan backend's
functions directly, those fixtures could not link and would lose their observation point. So the
patch keeps **one** slot (`emit`) as the seam and removes the eleven. A GPU-free test can then
assert "the record the engine produced equals what the stub received field by field" — that is the
new test (§6).

If the owner wants the seam gone entirely (full collapse, no stub), it is possible: the eleven
slots and `emit` become plain calls to `vk_direct_emit()`, and the patch must then add
`libs/video/tests/vk_direct_stub.c` to the fixture source list and rewrite the stub assertions to
read the record. That is a bigger patch for no measured gain; it is **not** in this MR, and the
runtime A/B would be lost (the old path would have to be a separate build). State this in the MR
and let the owner choose; the recommended shape is the single `emit` slot above.

### 2.3 What stays a call (and why)

`clear_depth_stencil` (fires only on first bind of a depth target, `2719-2723`), the resource
lifecycle slots (`texture_create/upload/release`, `color_target_create/write`, `surface_view`,
`depth_target_create`, the four snapshot slots, `pipeline_create/release`,
`pipeline_shader_keys`, `readback`, `depth_readback`, `submit_and_wait`, `present`, `init`,
`shutdown`) are once-per-resource, not per-draw: they cost nothing measurable, they are where the
GPU-free fixtures assert, and several can flush the batch (`vk_bat_alloc_set` flushes on pool
exhaustion, `vk_eng_draw_batched` may create a texture and flush before taking ring space).
Collapsing them is cosmetic; keeping them is what makes the patch reviewable.

The `rsx_backend` vtable path (`rsx_commands.h:406-437`, 17 slots, 8 filled) is the legacy
`PS3RECOMP_RSX_ENGINE=vtable` path. Under strict Vulkan it is dead for LBP (the engine is the
default path, `rsx_vulkan_backend.c:5395-5410`: one path at a time). The patch leaves it alone:
deleting it is a separate decision and would break `vk_guest_draw` / `vk_cb_*`, which read the same
mirror state `s_e2` that the direct path replaces. If the full collapse is chosen, `s_e2` must stay
for the vtable path, which is why the record and `s_e2` must not be conflated.

### 2.4 The Vulkan implementation of `emit`

`vk_direct_emit(user, rec)` is `vk_eng_draw_batched` with the mirror state replaced by `rec`:

1. `vk_bat_reserve` + `vk_bat_alloc_set` — unchanged;
2. the three ring memcpys (vertex, index, UBO) — **required**, the batch design is the point of
   patch 16, they stay;
3. `vk_eng_write_descriptors_to(P, set, ...)` reading `rec` instead of `s_e2` — unchanged work;
4. barrier — unchanged in this patch (see §5 for why skipping it is not free);
5. `vkCmdBeginRenderPass` / `pvkCmdEndRenderPass` — unchanged (see §5);
6. dynamic state sets, binds, draw — unchanged.

The command stream when the knob is ON must be **identical** to the OFF stream for the same draw,
because the record carries exactly the values the eleven calls carried. That is the acceptance
criterion, and it is what the test enforces: the patch is a **data-flow change, not a behaviour
change**. Any behaviour difference (skipping a barrier, skipping an unchanged `vkCmdSet*`) is out
of scope for this patch and goes in a separate, separately-reviewed patch.

### 2.5 The knob

`PS3RECOMP_VK_DIRECT=1`, default **off**, read once at the first engine draw (like every other
Vulkan knob, which are read at launch and cached). It prints one line at first use so a log shows
which path ran:

```
[RSX vulkan][DIRECT] per-draw path: record+single emit (PS3RECOMP_VK_DIRECT=1)
```

Launcher, `docker/dist-win/LittleBigRecomp.bat` (CRLF file, commented example only, nothing set):

```
rem Set PS3RECOMP_VK_DIRECT=1 to use the single-emit per-draw path (A/B, see docs\VULKAN_DIRECT_DESIGN.md).
```

`ps3recomp/docs/DIAGNOSTICS.md` is generated, so the knob is documented here and in the
`PATCH_STACK.md` row, not by hand-editing the generated file.

## 3. Slot-by-slot decision (the 34 `rsx_draw_backend` slots)

| Slot | Decision in this patch |
|---|---|
| 7 pure staging copies (`bind_targets`, `bind_pipeline`, `bind_vs_constants`, `bind_ps_constants`, `bind_textures`, `set_viewport`, `set_scissor`, `set_stencil_ref`, `set_depth_bounds`) + `draw` | become record fields; the eleven calls become one `emit` on the ON path, stay as-is on the OFF path |
| `bind_vertex_textures` | no-op in this backend (`4684-4689`, logs once); record carries the values, the one-time warning stays in `emit`; the slot is dropped from the interface only in the full-collapse variant |
| `clear_depth_stencil` | stays a call (conditional, not per-draw) |
| 23 lifecycle slots | stay calls (fixture assertion point, no measurable cost) |
| `vk_eng_draw_stats` wrapper (`5162`) | folded into the draw entry: the `vrec` timer moves inside, so the ON path has no extra hop and stats keep working when off |

## 4. Risks

1. **Re-entrancy.** `vk_bat_alloc_set` can flush (reason `q`, pool exhausted) and `vk_eng_draw_batched`
   can create a dummy cube view before taking ring space; the record must not be a static buffer that
   a flush can walk over. Use a caller-stack record (engine-owned), and never hold pointers into
   engine-owned staging across a flush: `vs_cb`/`ps_cb` point at `g.vp_cb`/`g.fp_cb`, which are live
   for the whole draw. `emit` copies them into the UBO ring immediately, so the pointer does not
   outlive the call.
2. **Lock order.** The only graphics mutex is `s_gcm_fifo_lock` (`cellGcmSys.c:1743`) around the
   drain; the shader cache has its own lock (`rsx_shader_cache.c:45-50`, taken at 12 sites). The
   engine has no mutex. `emit` must not take the shader-cache lock while holding anything else — the
   record path does not call the cache (pipeline keys are resolved before the draw), so no new
   lock-order edge is created. State this explicitly in the patch comment.
3. **STATS counters.** `s_win.draws`, `s_bat.ndraw`, `s_vk.frame_draws`, `s_win.bt_draws` and the
   `fl=` flush-reason histogram must count identically on both paths, otherwise `docs/VK_STATS.md`
   reading guides break and A/B logs become incomparable. The patch must route counters through one
   helper used by both paths, and `vrec` must still be reported (the timer lives in the draw entry).
4. **`rsx_bisect`.** `skipengine` returns before any backend call; `skipdraw` skips only the draw
   command but still records state and counters (`4985-4991`). `emit` must keep both bisect checks,
   or `PS3RECOMP_BISECT=skipengine` (the cut that showed the engine is not the frame-time limit)
   stops working. `rsx_bisect.c` is already in the fixture source list (patch 22); no change needed.
5. **Shader cache hooks.** `pipeline_create` / `pipeline_shader_keys` stay as calls, so the disk
   cache path (patch 13) is untouched. If the full-collapse variant moves them into `emit`, the
   offline precompile tool and `test_vk_shader_pack.py` must be re-checked — currently SKIPPED in
   ci-tests, so it would not catch a break.
6. **`vkbatch` interaction.** The batch ring, the descriptor pool, the retire list and the flush
   reasons are shared by both paths; the record must not introduce a second notion of "current
   state". `s_e2.pipeline`/`s_e2.tex` are currently the *only* state `vk_eng_write_descriptors_to`
   reads — if `emit` reads `rec` while `s_e2` still exists for the vtable path, the two must be
   clearly separated in code (`s_e2` = vtable path state, `rec` = engine path state) and the
   framebuffer/render-pass caches must be keyed off `rec` on the record path.
7. **Redundant work is not removable here.** Two things often called "redundant" are formally
   required, so they are **not** part of this patch:
   - `vkCmdPipelineBarrier` per draw: each draw is its own render pass, so there is no implicit
     attachment synchronization between draws that touch the same subresource (write-write hazard)
     or that sample a texture written earlier (read-write hazard). Skipping it needs a proven
     hazard test per draw (compare the 16 sampled images against the bound targets, plus a
     "written since last barrier" flag). Possible, but it is a semantic change → separate patch.
   - `vkCmdBeginRenderPass`/`EndRenderPass` per draw: the bound framebuffer changes between draws,
     so one render pass per frame is not equivalent (load/store ops, guest-visible ordering).
   Skipping an *unchanged* `vkCmdSetViewport/Scissor/StencilRef/DepthBounds` is safe (dynamic state
   persists across render passes), but it is also a behaviour change → separate patch.
8. **Non-Vulkan backends.** Under the scope update the D3D12/Metal/null implementations of the
   interface are not maintained. If `emit` is added to `rsx_draw_engine.h`, those backends'
   sources would need the slot to compile; this patch does not fix them, and `make patch-check`
   applies Vulkan-only patches unconditionally, so the patch must either keep the interface
   (recommended) or be listed Vulkan-only and applied inside the `if [ "$RSX_BACKEND" = "vulkan" ]`
   guard, with `docs/PATCH_STACK.md` stating that the non-Vulkan builds are unsupported with this
   patch applied.

## 5. Patch wiring (reproducibility rule) — as delivered

- File: `docker/patches/ps3recomp-lbp-vkdirect.patch`, **slot 35**, Vulkan-only.
  Slots 32 (`spumon`), 33 (`lsnoprobe`, already merged) and 34 (`fmodlift2`,
  reserved) are claimed, so the free number is 35. It is applied at the END of the
  ps3recomp stack because its context lines are the state `vkwin`/`vkstats`/
  `vkbatch`/`bisect`/`shadercache` produce; it touches none of the 32-34 files, so
  the order is safe either way.
- `docker/scripts/container/dist-win.sh`: `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkdirect.patch"`
  inside the `if [ "$RSX_BACKEND" = "vulkan" ]` guard, with a `# SLOT 35:` comment
  saying what it does and that it is runtime-only → it goes into **`VK_PATCH_HASH`**,
  not the lift `PATCH_HASH`, because it changes no lifter or lift-output tooling.
- `docker/scripts/patchstack-lib.sh`: file sentinels
  `libs/video/tests/test_vk_direct_record.c` and `tools/test_vk_direct_record.py`,
  string sentinels `PS3RECOMP_VK_DIRECT:libs/video/rsx_draw_engine.c` (the parse) and
  `vk_eng_emit:libs/video/rsx_vulkan_backend.c` (the slot).
- `docs/PATCH_STACK.md`: row 35 plus a section at the end, including the no-fps claim.
- Launcher `docker/dist-win/LittleBigRecomp.bat`: commented `rem set
  "PS3RECOMP_VK_DIRECT=1"` example only (the knob stays default OFF), CRLF-only.
- Commit convention: own branch `agent/vkdirect-1`, explicit paths, `--author="tymoshh <tymoshh@github>"`,
  trailer `Co-authored-by: claude <noreply@anthropic.com>`.

## 6. Test plan

1. **Record-equivalence test (no GPU, runs in ci-tests).** New `tools/test_vk_direct_record.py`:
   compile `rsx_draw_engine.c` + the record header + the existing stub backend (the same fixture
   shape as `tools/test_rsx_immediate_vertices.py`), drive a small method stream twice — knob off
   (11 calls recorded by the stub) and knob on (the record captured) — and assert the captured
   record equals what the stub received for every field, including the conditional ones (scissor,
   depth bounds) and the `skipdraw`/`skipengine` bisect behaviour. This is the test that proves the
   patch is a data-flow change. It must be added to `tools/` so `make ci-tests` picks it up, and it
   must print `SKIP:` when the POSIX toolchain is absent (the existing convention).
2. **`make patch-check`** — must stay PASS, including the new sentinels.
3. **`make ci-tests`** — baseline measured on this stack: **73 pass, 0 fail, 3 skip** (76 total).
   After the patch the count may only grow by the new test; nothing may turn from PASS to FAIL.
   Run with `nice -n 19`.
4. **`make linux-vk-test`** (lavapipe, the real Vulkan backend) — baseline measured here:
   **8/8 ctest pass** (`LBP_TMPFS=0 BUILD_JOBS=4`; the RAM guard refused the default 10g tmpfs +
   8 jobs at 23.5 GB available, so the disk build is the reproducible command here). Re-run after
   the patch with the knob on and off; ctest must stay 8/8.
5. **`make host-tests`** — the 14 Vulkan host modes (`--draw --tex --shader --mip --rtt --depthtex
   --mrt --mrt-a --cube --depthsnap --colorsnap --depthbounds --depth --quads`) under lavapipe with
   `PS3RECOMP_VK_GUEST_PROGRAMS=1`: run once with the knob off, once on, and compare the mode verdict
   lines. The modes exercise the descriptor loop, MRT, render-to-texture, cube and snapshot paths —
   the places where `rec` must replace `s_e2` correctly. Not yet run by this agent (see HANDOFF.md).
6. **Frame-hash A/B** is the behaviour authority: `PS3RECOMP_VK_DUMP=<file.ppm>` +
   `PS3RECOMP_VK_DUMP_EVERY=<n>` already exist in the backend (`2680`, `5232-5236`), so a
   pre-patch and post-patch run of the same scripted scenario must produce identical PPMs. This
   needs a run target that does not exist yet (`make linux-vk-test` only builds + ctest); per the
   Make-only rule a `make linux-vk-run` target must be added first, in its own patch. Until then the
   frame-hash comparison can only be done by the owner on Windows with `make wine-test` or the real
   package.
7. **Not run by this agent:** no GPU on this host (`vulkan.h` absent; only the ICD jsons and
   `libvulkan_lvp.so` are present), so no per-Vulkan-call timing and no real-GPU validation. Any
   number in §1 that is not tagged [measured] is a [guess].

## 7. Rollback

The patch is revertible as one unit: `git revert -m 1 <merge-commit>` removes the patch file, the
`dist-win.sh` line, the sentinels and the `PATCH_STACK.md` row. Independently, at runtime the knob
is unset by default, so the shipped behaviour is the old path; setting `PS3RECOMP_VK_DIRECT=0` (or
any value starting with 0) restores the 11-call path without rebuilding. Reverting only the
`apply_patch` line is enough to get a byte-identical binary to the pre-patch build.

## 8. Follow-up patches worth measuring (not in this MR)

Ordered by the size of the honest expected effect, all needing a measurement before they are
claimed:

1. **Per-draw hazard proof to skip barriers** — biggest countable work (1 memory barrier + up to 4
   image barriers per draw, ≈855 calls/frame [code-read count]); driver cost per barrier unmeasured
   [guess]. Needs the sampled-vs-bound image comparison and a "written since last barrier" flag.
2. **Descriptor set caching with static offsets** — 1 `vkAllocateDescriptorSets` + 1
   `vkUpdateDescriptorSets` (19 writes) per draw ≈ 3249 descriptor writes/frame [code-read count];
   only cacheable if the ring offsets stop changing per draw.
3. **Dedupe unchanged dynamic state sets** — up to 4 commands/draw; the unchanged fraction on LBP
   data is unknown, so the gain is unknown.
4. **Attributing `vrec`** — 72 µs per draw measured, unexplained by call counts. Add a per-op
   breakdown to `[RSX vulkan][STATS]` before optimising anything inside the draw entry. This is the
   cheapest real measurement available and should come first.

## 9. What this patch does not claim

- It does not claim a frame-time or fps improvement. Measured hop cost is 2.4 µs/frame (0.011%);
  the whole honest ceiling is under 0.05% of frame time.
- It does not claim to have measured anything on a GPU.
- It does not change the command stream when the knob is off, and when on it must produce the same
  stream for the same draws — that is the acceptance criterion.
