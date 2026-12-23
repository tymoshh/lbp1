# Graphics call map (Phase 1 inventory)

Inventory of every graphics-related call boundary in the Vulkan build path: guest HLE
entry points, FIFO decode, the two callback interfaces (`rsx_backend`, `rsx_draw_backend`,
`rsx_dispatch_sink`), the draw engine, state/shader/texture translation, present, and the
places where the Vulkan API is actually called.

Line numbers are in the **fully patched tree** (`out/patch-check/ps3recomp`, all 30 patches
applied) — that is what `make dist-win` builds. `ps3recomp/libs/video/rsx_vulkan_backend.c`
is 5553 lines in that tree.

Evidence tags: **[measured]** = a number from the owner's real run log or from a harness
this agent ran; **[code-read]** = read from the source, not measured.

Scope note (owner, 2026-12-18): this build is **strictly Vulkan**. The `rsx_backend` /
`rsx_draw_backend` callback interfaces exist today because D3D12, Metal and null backends
share them; in this build those backends are unmaintained (PROJECT.md: D3D12 is opt-in and
unmaintained) and the callback layer may be collapsed for the Vulkan path. See
`docs/VULKAN_DIRECT_DESIGN.md`. Non-graphics platform calls still stay behind the
`runtime/platform` seams.

## 1. Measured per-frame picture (owner log)

Source: `logs/errors-10062452-26014.log`, `[RSX vulkan][STATS]` lines t=101..106 s
(`PS3RECOMP_VK_STATS=1`, Windows launcher, RTX 4070 SUPER, Vulkan + `PS3RECOMP_VK_BATCH`
default on). Representative window (t=104 s):

```
fps=15.63 fr=64/118 dr=171 sw=4/5 wm=287 pl=0 tx=20.3MB hb=18 bt=18/2736
fl=0,0,0,9,9,10,0,0,0,0 s=343 p=9 b=131 f=18 h=6 r=0 w=0 z=0 g=0 pres=0.3 rbms=0.0
eng=343.2 vrec=193.0 drain=353.1
```

| Quantity | Value | Per frame (15.6 fps) | Tag |
|---|---|---|---|
| Engine draws | dr=171 (171-190 across windows) | 171 | [measured] |
| Submits | sw=4-5 | 4-5 | [measured] |
| Draws per batch flush | bt=18 batches / 2736 draws | ~152 draws/batch, ~1.2 batches | [measured] |
| Whole FIFO drain | drain=353 ms/s | 22.6 ms | [measured] |
| Engine draw+clear handling | eng=343 ms/s | 22.0 ms | [measured] |
| Backend draw entry (`vrec`) | vrec=193 ms/s | 12.3 ms (≈72 µs per draw) | [measured] |
| Engine's own CPU (eng − vrec) | 150 ms/s | 9.6 ms | [measured, derived] |
| — of which texture bind/cache | b=131 ms/s | 8.4 ms | [measured] |
| — of which vertex fetch | f=18 ms/s | 1.2 ms | [measured] |
| — of which pipeline key/lookup | p=9 ms/s | 0.6 ms | [measured] |
| — of which texture content hash | h=6 ms/s | 0.4 ms | [measured] |
| Present (engine path) | pres=0.3 ms/frame | 0.3 ms | [measured] |
| Pipeline creates in window | pl=0 | 0 (cache hit rate 100%) | [measured] |
| Flush reasons per window | present 9, engine hook 9, destroy 10 | — | [measured] |
| Function-pointer hops per frame | 11×171 + 1×171 ≈ 1881 + 171 | cost ≈ 2.6 µs | [measured cost × code-read count] |

The measured cost of one hop (two-TU `-O2` benchmark, this host, single core,
`.tmp/n2/vkdirect/hopbench`): indirect call 1.26 ns, direct call 1.51 ns. The indirection
is **not measurably slower than a direct call** on this host (single-target indirect call is
predicted; no misprediction). So the whole callback layer costs ~2.6 µs per frame = **0.011%**
of the 22.6 ms drain. That is the honest size of what "replace RSX calls with direct Vulkan
calls" can recover by itself. The 72 µs per draw inside `vrec` is not hop cost — it is the
backend's own per-draw work (see §5).

## 2. Call boundary inventory (top to bottom)

| # | Boundary | File:line | Caller → callee | Frequency | Tag |
|---|---|---|---|---|---|
| 1 | Guest HLE graphics calls | `libs/video/cellGcmSys.c` (88 `cellGcm*` definitions) | recompiled PPU → HLE | per call; LBP calls flip/label/map paths per frame | [code-read] |
| 2 | FIFO drain entry | `libs/video/cellGcmSys.c:1738` `cellGcm_rsx_process_fifo` | vblank ticker / present thread (`runtime/ppu/tests/boot_main.cpp:1590` `vblank_ticker`, `runtime/host/host_posix.c:1155`, `runtime/host/vk_win_smoke.c:139`) | ~15-19 drains/s [measured via `drain=`/window] | [code-read] |
| 3 | **Lock per drain** | `libs/video/cellGcmSys.c:1743` `AcquireSRWLockExclusive(&s_gcm_fifo_lock)` | the only graphics mutex | once per drain | [code-read] |
| 4 | FIFO word decode | `libs/video/cellGcmSys.c:1749` `gcm_rsx_process_fifo_unlocked` | decodes method headers, JUMP/CALL/RET, NV406E semaphore | per FIFO word | [code-read] |
| 5 | 3D method delivery, engine path | `libs/video/cellGcmSys.c:2166` `rsx_draw_engine_method((subch<<13)\|m, vm_read32(dea))` | walker → engine | per method (thousands/frame) | [code-read] |
| 6 | 3D method delivery, vtable path | `libs/video/cellGcmSys.c:2195` `rsx_process_method(&s_state, m, data)` | walker → `rsx_commands.c` state machine | per method on subch 0/1 | [code-read] |
| 7 | 2D engines (NV3062/NV308A/NV309E/NV3089) | `libs/video/cellGcmSys.c:1248` `gcm_2d_method` | walker → guest-memory blit + `rsx_draw_engine_guest_read/wrote` | per 2D method | [code-read] |
| 8 | Engine method → register file | `libs/video/rsx_dispatch.c:317` `rsx_dispatch_method` | stores `regs[method>>2]`, fires sink callbacks on EXEC methods | per method | [code-read] |
| 9 | Sink callbacks (8 function pointers) | `libs/video/rsx_dispatch.h:93-114`, called at `rsx_dispatch.c:343,381,390,397,401,435,441,449` | dispatcher → engine sink (`rsx_draw_engine.c:2971-2979` fills the sink and calls `rsx_dispatch_init`) | 1 per EXEC method; ≈1 per draw in practice | [code-read] |
| 10 | Engine draw entry | `libs/video/rsx_draw_engine.c:2531` `sink_end_impl` | engine: layout → fetch → pipeline key → texture cache → 11 backend calls | **171/frame** [measured] | [code-read] |
| 11 | Backend draw | `libs/video/rsx_vulkan_backend.c:5162` `vk_eng_draw_stats` → `5055` `vk_eng_draw` | engine vtable `.draw` | 171/frame | [code-read] |
| 12 | Batched record | `libs/video/rsx_vulkan_backend.c:4959` `vk_eng_draw_batched` | the default when `PS3RECOMP_VK_BATCH` on | ≈171/frame | [code-read + measured `bt=`] |
| 13 | Batch flush / submit | `libs/video/rsx_vulkan_backend.c:905` `vk_bat_flush`, `828` `vk_submit_and_wait` | at flush points | 4-5/frame [measured `sw=`] | [code-read] |
| 14 | Present | `libs/video/rsx_vulkan_backend.c:3227` `vk_eng_present` (engine) / `2688` `vk_cb_present` (vtable), `2571` `vk_present_window` (window WSI) | engine present / flip | 1/frame, `pres=0.3 ms` | [code-read + measured] |
| 15 | Flip bookkeeping | `libs/video/cellGcmSys.c:2484` `cellGcmSetDisplayBuffer`, `2628/2686/2693/2706` flip commands, `2473` `cell_gcm_replay_display_buffers_to_engine` | guest → engine display map | 1/frame | [code-read] |

## 3. Guest-facing entry points that touch graphics

| Group | File | Entry points | What they do graphics-wise |
|---|---|---|---|
| cellGcmSys | `libs/video/cellGcmSys.c` | 88 `cellGcm*` functions; e.g. `508 cellGcmInit`, `604 cellGcmSetupContext`, `645 cellGcmGetConfiguration` (returns a **host** pointer, see the comment at `930`), `2826/2958/3007/3108/3137/3159/3187` offset/IO resolution, `3249/3274/3302/3313` tile & zcull, `3222 cellGcmGetReport`, `3874 cellGcm_syscall_set_fifo` | state + IO mapping the FIFO decode depends on; nothing calls a GPU API directly |
| cellGcm flip/pacing | same file | `688 SetFlipMode`, `697 SetWaitFlip`, `766 GetFlipStatus`, `906 TickVBlank`, `923 TickFlip`, `836 request_tick`, `1656 fifo_kick_wait`, `1673 ref_on_poll`, `2412 fifo_recycle` | pacing and fence publication; no GPU calls |
| cellVideoOut | `libs/video/cellVideoOut.c` | `34 set_resolution`, `77 GetState`, `130 Configure`, `161 GetConfiguration`, `182 GetDeviceInfo`, `248 GetResolutionAvailability` | display-mode reporting only; **no host display path in this build** [code-read] |
| cellResc | `libs/video/cellResc.c` | `41 cellRescInit`, `134 SetSrc`, `157 SetDsts`, `177 SetConvertAndFlip` | resolution conversion + flip; `SetConvertAndFlip` reaches the flip path, not the Vulkan backend [code-read] |
| sys_rsx | `libs/video/sys_rsx.c` | `407 sys_rsx_init`, `155 rsx_driver_info_init`, `193 rsx_send_event`, `212 rsx_raise_user_cmd`, `228 rsx_isr_queue_bringup`, `245/246 sc_rsx_device_open/close` | lv2 event/channel emulation; no GPU calls |

## 4. The two callback interfaces (this is what the patch collapses)

### 4.1 `rsx_backend` (legacy vtable path, `rsx_commands.h:406-437`)

17 slots. Dispatch sites: `rsx_commands.c:466` (clear), `704-719` (dirty-flag setters, fired
only at `SET_BEGIN_END`), `722-725` (bind_texture), `772` (draw_arrays), `798` (draw_indexed).
Vulkan implementation `5213-5223`: 8 of the 17 slots are filled (`set_render_target`,
`set_vertex_attribs`, `set_depth_stencil` → `vk_cb_track_state:1568`, clear `2217`,
draw `2201/2207`, bind_texture `1198`, present `2688`); the other 9 are NULL and the
dispatcher guards on them. This path is used only when the
engine is off (`PS3RECOMP_RSX_ENGINE=vtable`); for LBP the engine is the default
(`rsx_vulkan_backend.c:5395-5410`: one path at a time). Cost per frame when active: ~5-9
hops + the fixed-function vertex expansion (`1573 push_vertex`, `1589 emit_tri`, `1607 expand`).

### 4.2 `rsx_dispatch_sink` (8 slots, `rsx_dispatch.h:93-114`)

`clear`, `begin`, `end`, `draw_arrays`, `draw_index_array`, `inline_array`, `flip`,
`immediate_vertex`. The engine implements them (`rsx_draw_engine.c:1922-2009`, `2531`,
registered at `2973`). It is a genuine semantic boundary: the dispatcher is a portable
register-file model that also serves the offline capture-replay harness, so it stays.

### 4.3 `rsx_draw_backend` (34 slots, `rsx_draw_engine.h:112-248`) — the hot interface

The Vulkan engine backend `s_vk_engine_backend` (`rsx_vulkan_backend.c:5175-5210`) fills all
34 slots; the engine calls them through `g.be`, so every one of them is an indirect call today.

Per-draw calls in `sink_end_impl` (11 per draw, in order; `set_scissor` `2758` and
`set_depth_bounds` `2771` are conditional on state, `clear_depth_stencil` fires only when a
depth target is bound for the first time, so the unconditional count is 9-11):

| Slot | Vulkan impl (line) | What it actually does | Removable? |
|---|---|---|---|
| `clear_depth_stencil` | `3209` | `vkCmdClearDepthStencilImage` only on first bind of a depth target (`2719-2723`) | hop removable, work required |
| `bind_targets` | `3181` | copies 4 handles + depth handle into `s_eng_bound` | **pure staging copy** — removable by passing the record |
| `bind_pipeline` | `4633` | one assignment `s_e2.pipeline = pipeline` | **pure staging copy** |
| `bind_vs_constants` | `4655` | `memcpy` into the shared UBO + size | copy required by the batch design; hop removable |
| `bind_ps_constants` | `4664` | `memcpy` into the shared UBO at `ps_off` | same |
| `bind_textures` | `4673` | copies 16 handles + 16 sampler descriptors into `s_e2` | **pure staging copy** |
| `bind_vertex_textures` | `4684` | **no-op** (logs "not supported yet") | removable entirely |
| `set_viewport` | `4690` | 4 floats + flag | **pure staging copy** |
| `set_scissor` | `4695` | 4 ints + flag | **pure staging copy** |
| `set_stencil_ref` | `4700` | one assignment | **pure staging copy** |
| `set_depth_bounds` | `4708` | 2 floats, clamped | **pure staging copy** |
| `draw` | `5162` → `5055` | the real work (§5) | required |

Everything except `draw` and the constant copies exists **only because the interface is
polymorphic**: the draw entry already reads the same `s_e2` state it was filled with. In a
Vulkan-only build the 11 hops can become one record (or 11 direct calls); the semantic content
is unchanged. Non-per-draw slots (`texture_create/upload/release`, `color_target_create/write`,
`surface_view`, `depth_target_create`, `depth_snapshot`, `depth_argb_snapshot`,
`color_snapshot`, `pipeline_create/release`, `pipeline_shader_keys`, `readback`,
`depth_readback`, `submit_and_wait`, `present`, `init`, `shutdown`) are resource-lifecycle
calls; they can also be direct calls but they are not per-draw.

Per-frame cost of the 11-hop layer: 1881 hops ≈ 2.4 µs (0.011% of the drain) [measured cost,
code-read count]. If the 7 trivial-copy slots are folded into one record, the surviving work is
the memcpys themselves, which the draw needs anyway.

## 5. What the backend actually does per draw (code-read)

`vk_eng_draw_batched` (`4959-5053`), the default path:

1. `vk_bat_reserve` (capacity check) + `vk_bat_alloc_set` → `pvkAllocateDescriptorSets` (**1 Vulkan call per draw**)
2. `vk_bat_begin` (once per batch)
3. `memcpy` vertex ring, `memcpy` index ring, `memcpy` UBO block (2 memcpys) — the batch ring design requires them; per-draw malloc does **not** happen here (rings grow via `vk_bat_grow`, `1010`)
4. `vk_eng_write_descriptors_to` (`4833`) → `pvkUpdateDescriptorSets` (**1 Vulkan call per draw**)
5. `pvkCmdPipelineBarrier` ALL_COMMANDS→ALL_COMMANDS (**1 per draw**) + `vk_barrier_image` per colour target (`1021`) — required only if something wrote those surfaces since the last barrier; consecutive draws with no upload/clear/snapshot in between do not need it [code-read]
6. `pvkCmdBeginRenderPass` / `pvkCmdEndRenderPass` **per draw** (the render pass is not opened once per frame) [code-read]
7. `pvkCmdBindPipeline`, `pvkCmdSetViewport`, `pvkCmdSetScissor`, `pvkCmdSetStencilReference`, `pvkCmdSetDepthBounds`, `pvkCmdBindDescriptorSets`, `pvkCmdBindVertexBuffers`, `pvkCmdBindIndexBuffer`, `pvkCmdDraw[Indexed]`
= **13 Vulkan entry points per draw** (≈2223/frame at 171 draws) + up to 5 barriers.

Pre-record lookups per draw: `vk_eng_variant` (`4523`, cached array index), `vk_eng_render_pass`
(`4259`, cached by format+count), `vk_eng_framebuffer` (`4717`, cached by rt set+depth+size).
Engine side per draw: `rsx_draw_engine_decode_render_state` (`313`), `eng_vertex_layout`
(`1435`), `dc_fetch` (`1833`, reads guest memory through the `rsx_vertex_guest_ptr_fn` function
pointer `rsx_vertex_compact.h:19` / `rsx_draw_engine.c:291`), `eng_pipeline_get` (`1524`, FNV hash
of the render state + layout + programs), `sink_bind_textures` → `eng_texture_slot` (`1088`)
→ content hash (`988`) → maybe `eng_texture_upload` (`1015`), `pd_note` (`2714`).

The measured `vrec` = 72 µs per draw is far above what 13 command recordings + 2 descriptor
calls cost, so most of it is **not** the hop layer and is **not** attributed by this inventory.
It is not measurable here: this host has no `vulkan.h` and no GPU, so no per-Vulkan-call timing
was taken. The per-frame hop cost is the only cost measured by this agent.

## 6. Vulkan API call sites by phase (`grep -c pvk`/`vkCmd` in `rsx_vulkan_backend.c`)

Tool: `.tmp/n2/vkdirect/vk_calls_by_func.py` (scratch), full output
`.tmp/n2/vkdirect/vkcall_by_func.txt`. **270 call sites across 192 functions** (116 functions
make no Vulkan call). Group totals:

| Phase | Call sites | Key functions (count) |
|---|---|---|
| init (once per process) | 56 | `vk_init_all` 13, `vk_pick_device` 5, `vk_load_*` 13, `vk_create_pipeline_objects` 5, `vk_create_render_pass` 2, `vk_snap_init` 8, `vk_guest_init` 5, `vk_has_device_extension` 2, `vk_find_graphics_queue` 3 |
| **per draw** | 52 | `vk_eng_draw_batched` 13, `vk_eng_draw` 12, `vk_guest_draw` 9, `vk_draw` 9, `vk_write_texture_descriptor` 1, `vk_barrier_image` 1, `vk_eng_write_descriptors_to` 1, `vk_bat_alloc_set` 1, `vk_eng_variant`/`framebuffer`/`render_pass`/`scratch_depth`/`sampler` 1 each |
| per frame / batch flush | 19 | `vk_begin` 2, `vk_submit_and_wait` 4, `vk_bat_after_wait` 1, `vk_snap_record_pending` 12 (only when a snapshot is pending) |
| per texture / upload | 5 | `vk_eng_upload_region_impl` 2, `vk_eng_upload` 1, `vk_eng_make_view` 1, `vk_unit_sampler` 1 |
| readback / snapshot | 18 | `vk_snap_read_image` 2, `vk_eng_readback_impl` 2, `vk_eng_depth_readback_impl` 2, `vk_snap_raw_ensure` 6, `vk_snap_get_depth_set` 3, `vk_snap_new_dest` 1, `vk_snap_make_*` 2 |
| present | 23 | `vk_present_window` 9, `vk_cb_present` 2, `vk_eng_present` 1, `vk_create_swapchain` 10, `vk_swapchain_lost` 1 |
| resource alloc | 11 | `vk_create_image_levels` 5, `vk_create_host_buffer` 5, `vk_invalidate` 1 |
| shutdown | 61 | `rsx_vulkan_backend_shutdown` 19, `vk_snap_shutdown` 13, `vk_window_drop` 8, `vk_guest_shutdown` 6, `vk_eng2_shutdown` 5, `vk_eng_release` 3, `vk_destroy_image` 3, `vk_destroy_buffer` 3, `vk_bat_shutdown` 1 |

Per-frame Vulkan traffic at the measured draw rate: ~2223 draw commands + ~855 barriers +
2 descriptor calls + 4-5 submits + 1 present ≈ **~3080 Vulkan entry points per frame**, of
which the removable-by-hygiene part is 0 (they are all real command recording) and the
removable-by-semantics part is the redundant barriers/dynamic-state sets and the per-draw
descriptor allocation when nothing changed [code-read; the fraction that is redundant on LBP
data was **not** measured].

## 7. Allocations and locks per call [code-read]

| Site | What | Frequency |
|---|---|---|
| `cellGcmSys.c:1743` | SRW lock around the whole drain | once per drain (≈15-19/s) — the only graphics mutex |
| `rsx_shader_cache.c:45-50` | SRWLOCK/pthread mutex, taken at `679, 692, 757, 849, 1197, 1207, 1237, 1259, 1321, 1329, 1350, 1368` | once per cache lookup/insert; the pipeline cache hit rate is 100% in the measured window (`pl=0`), so these are lookups, not creates |
| `rsx_vulkan_backend.c` | **no mutex at all** | — |
| `rsx_draw_engine.c` | **no mutex**; growth reallocs only: `584`/`1006` texture staging, `749` coherence rows, `1251` depth rows, `1793` refs, `1810` verts, `1942` immediate, `2682` fp_cb | amortised, not per draw in steady state |
| `rsx_vulkan_backend.c` | `malloc` only in readback/snapshot paths (`2320, 2321, 2364, 2365`) | per readback, not per draw (`rbms=0.0` measured) |
| Vulkan rings | pooled: `vk_bat_grow` `1010`, descriptor pool `4890`, reset at flush `937` | no per-draw malloc |

## 8. Which indirections are removable, which are required

Removable (hygiene, measured cost ≈ 2.6 µs/frame total):
- the 11 `rsx_draw_backend` function-pointer hops per draw → direct calls into the Vulkan
  backend, or one record per draw;
- `vk_eng_draw_stats` → `vk_eng_draw` wrapper hop (exists only to time the draw; the timing can
  live inside the draw entry);
- `bind_vertex_textures` (no-op in this backend);
- `rsx_get_backend()` lookups in dispatch (`rsx_commands.c:704-799` re-read `s_backend` per call).

Semantically required (must stay):
- `rsx_dispatch_sink`: the register-file dispatcher is shared with the offline replay harness and
  is the definition of the method stream;
- the vertex-fetch guest reader (`rsx_vertex_guest_ptr_fn`): the engine must read guest memory,
  not host pointers;
- texture content hash + decode (`rsx_texture_layout.c`): RSX swizzle/tiled layouts have no Vulkan
  equivalent, so the decode to host rows is real work;
- the batch rings and the memcpys into them (the whole point of patch 16);
- the descriptor write per draw **unless** dynamic offsets are used (then the set can be cached);
- at least one barrier per state change that crosses the pipeline (uploads, clears, snapshots);
- render pass begin/end (the backend records passes per draw; collapsing them into one pass per
  frame would change load/store semantics and guest-visible ordering — that is a semantic change,
  not a hygiene change, and must not be part of a "byte-identical when off" patch).

## 9. Numbers this inventory did not measure

- no per-Vulkan-call timing (no `vulkan.h`, no GPU on this host);
- no LBP-specific redundancy fraction (redundant dynamic-state sets, redundant barriers) —
  the counts per draw are code-read, the fractions depend on LBP's command stream;
- no `vrec` attribution: 72 µs/draw measured, unexplained by hop cost;
- `ci-tests` 73/0/3 and `linux-vk-test` 8/8 are the only tests run so far (see HANDOFF.md).
