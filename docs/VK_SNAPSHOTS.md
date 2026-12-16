# Vulkan GPU snapshots (`depth_argb_snapshot`, `color_snapshot`, `depth_snapshot`)

Patch: `docker/patches/ps3recomp-lbp-vksnap.patch`, applied after
`ps3recomp-lbp-vkstats.patch` (stack: `win`, `gfxfix`, `paths`, `vkwin`,
`vkwin-m3`, `crashdiag`, `inputfix`, `spufix`, `logfix`, `vkstats`, `vksnap`).
It implements the two engine callbacks the Vulkan backend was missing and
removes the per-frame depth->guest readback loop that dominated the heavy 3D
scene in `VK_STATS` measurements.

## What changed

### Backend (`libs/video/rsx_vulkan_backend.c`)

* `depth_argb_snapshot` resolves a depth target into an RGBA8 image in the
  exact packing the CPU fallback produces for Z24S8 read as A8R8G8B8:
  host `R,G,B,A = (v>>8)&255, v&255, 0, (v>>16)&255` where
  `v = floor((double)d * 16777215.0 + 0.5)` after `[0,1]` clamp. The fragment
  shader reproduces that quantization with 32-bit integer arithmetic on the
  IEEE-754 depth fields (`rsx_vk_snapshot.frag`); a float product would round
  differently at boundaries. The engine then wraps the handle with its
  existing `surface_view(remap, format)` swizzle.
* `depth_snapshot` produces the R32F depth texture on the GPU with the same
  fullscreen resolve instead of the old host-buffer copy+wait; it supports
  every depth format the device can sample (`D32_SFLOAT`,
  `D32_SFLOAT_S8_UINT`, `D24_UNORM_S8_UINT`, `X8_D24_UNORM_PACK32`,
  `D16_UNORM`), not only D32.
* `color_snapshot` allocates a fresh immutable sampleable image of the colour
  target's format/size and records a GPU image copy (`vkCmdCopyImage`) for
  same-target feedback, matching Metal's per-draw copy ownership.
* All three are **GPU-only** and add no per-snapshot submit or wait. They
  queue one pending operation that `vk_begin()` records into the next
  command buffer (the draw that samples the snapshot), ahead of the draw's
  own commands, with the needed layout/visibility barriers. Explicit
  `submit_and_wait` flushes any queued snapshot if no draw ever consumed it.
  This keeps the change compatible with the later submit-batching work: the
  snapshot records into the same command buffer as the consuming draw.
* Depth formats without sampled-depth support fall back to the old engine
  CPU path (`depth_snapshot`/`depth_argb_snapshot` return 0), and
  `color_snapshot` returns 0 on allocation failure (engine rejects the
  consuming draw rather than silently using stale guest bytes).
* D24 formats use an exact-integer path (`rsx_vk_snapshot_raw.frag`): the
  depth aspect is copied through a device-local buffer into an R32_UINT image
  and the shader reads the stored 24-bit code points directly. This avoids a
  driver-dependent 1-ULP difference between hardware depth sampling and the
  CPU fallback's raw-bit decode; D32 formats are sampled directly and are
  verified bit-exact too.
* `depth_readback` now handles D24/D16 by copying the depth aspect and
  decoding its UNORM lanes on the CPU (previously it returned failure for
  non-D32 formats, so the CPU fallback could not run on those devices).
* New `rsx_vulkan_backend_readback_pixel(x,y)` test hook (engine pixel readback
  generalized from the centre-pixel hook).
* Shader sources live next to the existing fallback shaders:
  `libs/video/vulkan/rsx_vk_snapshot.vert`,
  `rsx_vk_snapshot.frag`, `rsx_vk_snapshot_raw.frag`, with precompiled SPIR-V
  headers embedded in the patch. Regenerate with:

  ```sh
  glslangValidator -V --target-env vulkan1.0 --vn rsx_vk_snapshot_vert_spv \
      -o rsx_vk_snapshot_vert.spv.h rsx_vk_snapshot.vert
  glslangValidator -V --target-env vulkan1.0 --vn rsx_vk_snapshot_frag_spv \
      -o rsx_vk_snapshot_frag.spv.h rsx_vk_snapshot.frag
  glslangValidator -V --target-env vulkan1.0 --vn rsx_vk_snapshot_raw_frag_spv \
      -o rsx_vk_snapshot_raw_frag.spv.h rsx_vk_snapshot_raw.frag
  # then expand -t 4 each header
  glslangValidator -V --target-env vulkan1.0 rsx_vk_snapshot.frag -o /tmp/f.spv
  spirv-val --target-env vulkan1.0 /tmp/f.spv
  ```

### Engine integration (`libs/video/rsx_draw_engine.c`)

* `depth_snapshot` is re-snapshotted after a depth write (`snapshot_valid` is
  invalidated in `eng_zdepth_wrote`), cached across repeated samples of the
  same depth version, and an old handle is released only when the new handle
  differs (so backends that reuse one snapshot image, like Vulkan, are safe;
  backends that allocate fresh ones, like Metal, do not leak).
* `depth_argb_snapshot` keeps using the existing `argb_serial` cache; the
  release of the previous handle is likewise guarded against same-handle
  reuse. `color_snapshot` releases the previous copy the same way.
* Cached snapshots are released when a depth target is recreated and at
  shutdown.
* `eng_zdepth_to_guest_impl` and the verifier share
  `rsx_draw_engine_pack_depth24()` so the CPU packing oracle is the exact
  production code.

## Verification

### `PS3RECOMP_VK_SNAPSHOT_VERIFY=1`

Debug-only. For every snapshot, after recording it, the backend flushes it,
reads the GPU result back, and compares byte-for-byte with:

* `depth_argb`: the old CPU fallback (`depth_readback` + shared
  `rsx_draw_engine_pack_depth24` + A8R8G8B8 decode), logging the first
  differing pixel once via `ps3_log_errf`;
* `depth_r32f` (`depth_snapshot`): `depth_readback` float bits;
* `color_copy` (`color_snapshot`): readback of the source colour image vs the
  copy.

It logs `ok=<n> mismatched=<n>` on the first/1000th snapshot per kind and a
summary at shutdown. It adds an extra submit+wait per snapshot, so it must
not be used for performance measurements.

Verified runs:

* Lavapipe `ps3recomp_host --depthsnap --frames=2`:
  `depth_argb ok=17 mismatched=0`, 16/16 code points exact.
* Lavapipe `ps3recomp_host --colorsnap --frames=2`:
  `color_copy ok=2 mismatched=0`, presented pixel matches.
* Lavapipe `ps3recomp_host --depthtex --frames=2`:
  `depth_r32f ok=2 mismatched=0`.
* Forced D24S8 device check (temporary candidate reorder, not in patch):
  `depth_argb ok=17 mismatched=0` through the raw path, `depth_r32f ok=2
  mismatched=0`; the host literal table expects mathematical D32 values so
  the 2.98e-8 strip rounds to 0 in a D24 target (15/16 literal, CPU oracle
  still byte-exact).
* Wine/lavapipe run of the real exe (`lbp1:wine-runner`, pre-seeded hdd, 180 s,
  `PS3RECOMP_VK_SNAPSHOT_VERIFY=1`): `depth_argb ok=1 ... ok=3000
  mismatched=0`, `color_copy ok=1 mismatched=0` — no mismatch lines in the
  heavy 3D scene.

### Standalone host modes (`runtime/host/host_posix.c`)

Run on lavapipe (`PS3RECOMP_VK_GUEST_PROGRAMS=1`):

```sh
PS3RECOMP_VK_GUEST_PROGRAMS=1 ps3recomp_host --depthsnap --frames=2
PS3RECOMP_VK_GUEST_PROGRAMS=1 PS3RECOMP_VK_SNAPSHOT_VERIFY=1 ps3recomp_host --colorsnap --frames=2
PS3RECOMP_VK_GUEST_PROGRAMS=1 PS3RECOMP_VK_SNAPSHOT_VERIFY=1 ps3recomp_host --depthtex --frames=2
```

`--depthsnap` renders a 16-strip depth ramp into a Z24S8 zeta, samples it as
A8R8G8B8 with the AA93 crossbar through the engine's GPU `depth_argb_snapshot`
and checks the 16 code points (including 0, 0.5, 0.75, 0.99999994, 1.0 and
tiny depths around the 1-code-point boundary). `--colorsnap` draws into an
offscreen target while sampling that same target, exercising
`color_snapshot`.

### Engine unit test

`libs/video/tests/test_snapshot_engine.c` (synthetic stub backend, no GPU):

```sh
clang-18 -D_GNU_SOURCE -std=c11 -Wno-comment -I include -I libs/video \
  -I libs/video/tests libs/video/tests/test_snapshot_engine.c \
  libs/video/rsx_dispatch.c libs/video/rsx_vertex_fetch.c \
  libs/video/rsx_vertex_compact.c libs/video/rsx_texture_layout.c \
  libs/video/rsx_vp_decompiler.c libs/video/rsx_fp_decompiler.c \
  -lm -o /tmp/test_snapshot_engine && /tmp/test_snapshot_engine
```

9 checks cover: GPU snapshot chosen over guest readback, cache reuse per depth
version, refresh + old-handle release after a depth write, same-handle reuse
safety, depth_snapshot cache invalidation and shutdown release.

## Measured effect (Wine/lavapipe, stats counters)

Two 360 s runs (`lbp1:wine-runner`, `--cpus 3`, same pre-seeded hdd, same pad
script, `PS3RECOMP_VK_STATS=1`, `PS3RECOMP_VK_GUEST_PROGRAMS=1`): before =
`lbp1-fixstats` build (up to `vkstats`), after = same + this patch. Heavy-scene
windows = `dr >= 400`; values are per window/frame means (one-frame heavy
windows under lavapipe), except where noted.

| metric | before | after |
|---|---:|---:|
| heavy windows in 360 s | 76 | 56 |
| guest readbacks (`rb`) MB/frame | **1198.4** | **6.1** |
| worst-window `rb` MB | **3280.2** (dr=49, pipeline burst) / **3343.5** heavy | **31.8** |
| steady dr=446–449 `rb` MB/frame | **820.4** | **4.8** |
| engine depth→guest CPU (`z`) ms/frame | **689–1000** (heavy mean 1153.8) | **~5** (heavy mean 7.1) |
| `bind_tex_ms` (`b`) ms/frame | **798–1102** (heavy mean 1281.0) | **14–81** (two 80/81 outliers; heavy mean 26.5) |
| texture hash ms (`h`) | ~53–85 (central mass; full heavy range 34–173, median 72) | ~1 |
| transient host buffers (`hb`) per heavy window | 183.3 mean (max 827) | 26.1 mean (max 720 early burst; 353 excluding t<60 s) |
| submits/waits per frame at dr≈448 | 666/666 | 546/546 |

The steady dr≈448 window illustrates the removed work directly: 820.4 MB/frame
of depth readbacks + 18.8 MB texture re-uploads + ~1000 ms depth->guest CPU
collapse to 4.8 MB/frame readbacks, 4.8 MB uploads, ~5 ms depth->guest CPU,
and 120 fewer submit/wait pairs per frame. The heavy-scene 1.30 GB/frame
readback loop measured in the vkperf report is gone; the residue (~5 MB/frame,
engine `z` ~5 ms) is unrelated guest-visible transfers / non-archetype paths,
not depth snapshots. Wall-clock FPS under lavapipe remains dominated by
software rasterisation (`wait_ms`), as expected; the CPU/synchronisation
counters are the transferable measurement. On real RTX hardware the removed
1.3 GB/frame PCIe transfer + 187 submit/wait round trips + ~529 ms CPU
quantisation is the expected gain.
