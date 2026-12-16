# PS3 WPOS window conversion for the fragment-shader path

This document describes the fix in `ps3recomp-lbp-wposfix.patch`, applied
after `ps3recomp-lbp-vkstats.patch` in the Windows/Vulkan patch stack:

```
win, gfxfix, paths, vkwin, vkwin-m3, crashdiag, inputfix, spufix, logfix, vkstats, wposfix
```

## Symptom and root cause

LBP's deferred lighting shaders reconstruct the screen position from the
fragment input `WPOS` (fragment input register 0, `INPUT_SRC = 0`), using
logical 1280x720 constants, e.g. the `pipe16` deferred light:

```
uv = WPOS.xy * (1/1280, -1/720) + (0.5/2560, 1)
```

The RSX surface is a **2x1-antialiased 1280x720** target (`SET_SURFACE_FORMAT`
AA field = 3): it is held at sample resolution **2560x720**, and the shared
engine's host viewport is 2560 wide. On the PS3, `WPOS` is in **logical window
coordinates** (`SET_SHADER_WINDOW` = `0x12D0`: height 720, origin BOTTOM,
pixel centre HALF). The decompiler previously exposed the host
`SV_Position` directly:

* `wpos.x` spanned `0..2560` instead of `0..1280`, and
* `wpos.y` was top-left host Y instead of the PS3 bottom-origin window Y.

The G-buffer and depth were therefore sampled at wrong UVs (`uv.x` in 0..2,
`uv.y` vertically inverted), the reconstructed world position landed at the
light volume edge (`light-space UV (-0.89, >=1)`), falloff/cookie became 0 and
the additive deferred light wrote RGB 0. The original investigator's report
((local investigation artifacts, untracked)) confirms the mechanism with in-engine
probes and a temporary `WPOS.x * 0.5` shader patch.

## Window-coordinate semantics implemented (RPCS3-derived, deviations disclosed)

The Metal backend and shared register-file engine in this tree both obtain
fragment HLSL from the same `rsx_fp_decompiler.c` and mapped `WPOS` straight to
`input.position` (raw host `SV_Position`) with no window conversion; the fix
therefore lives in the shared decompiler/engine so Vulkan and Metal follow the
same window-coordinate semantics. The reference is the RPCS3 oracle (read
only, no code copied); note the oracle's GL path computes WPOS from
`gl_FragCoord` on its sample grid:
`rsx/Emu/RSX/Core/RSXDrawCommands.cpp` (`wpos_scale` / `wpos_bias`) and
`Program/GLSLSnippets/RSXProg/RSXFragmentPrologue.glsl` (`get_wpos`):

```
wpos.x = frag_x * abs_scale + bias_x
wpos.y = frag_y * wpos_scale + bias_y
wpos.zw = frag_coord.zw
```

where the oracle's `frag_coord` is `gl_FragCoord` in host framebuffer pixels
and `pixel_center == integer` subtracts 0.5 from both biases. Two deliberate
deviations from the oracle: this engine's `SV_Position` is already on the AA
sample grid, so the oracle's `res_scale` division is omitted (no resolution
scaling), and the derivative AA scaling below has no RPCS3 counterpart. The
per-draw constants actually emitted (`fp_wpos = (sx, sy, bx, by)`) are:

```
sx = 1 / aa_sx
sy = (origin == bottom ? -1 : +1) / aa_sy
bx = (pixel_center == integer) ? -0.5 : 0
by = (origin == bottom ? window_height : 0)
     - (pixel_center == integer ? 0.5 : 0)
```

with `window_height` from `SET_SHADER_WINDOW` bits `[0:11]`, origin from bits
`[12:15]` (0 = top, 1 = bottom), pixel centre from bits `[16:19]`
(0 = half, 1 = integer). `aa_sx/aa_sy` come from the surface AA field exactly
as the engine already scales its clip/scissor: none = 1x1, 2x1 (3) = 2x1,
2x2 (4, 5) = 2x2.

For LBP (`aa = 2x1`, `SET_SHADER_WINDOW = 0x12D0`, target 1280x720):

```
fp_wpos = (0.5, -1.0, 0.0, 720.0)
```

so a host `SV_Position` sample-grid coordinate becomes
`(x/2, 720 - y)`, and `pipe16` computes `uv.x` in `0..1` and `uv.y` from top
to bottom. `WPOS.z` and `WPOS.w` pass through unchanged (depth and
`1/w` have the same meaning on the host).

### Derivative ops

`DDX`/`DDY` must be derivatives per **logical pixel**, while the host renders
the AA surface on a sample grid. Its raw `ddx`/`ddy` are therefore smaller by
`aa_sx`/`aa_sy` (this is load-bearing for LBP's profile-dialog font shader and
for `ddx` of converted `WPOS`). With the conversion flag:

```
_rsx_ddx(v) = ddx(v) * (1.0 / fp_wpos.x)     // 1 / (1/aa_sx) = aa_sx
_rsx_ddy(v) = ddy(v) * abs(1.0 / fp_wpos.y)  // abs(1/(±1/aa_sy)) = aa_sy
```

For a converted WPOS read, this makes `_rsx_ddx(_rsx_wpos(SV))` equal to 1 per
logical pixel. This is a deliberate deviation from RPCS3: the oracle's GLSL
`ddx`/`ddy` on `gl_FragCoord` stay in sample units and are not rescaled to
logical pixels; the AA scaling is chosen to match PS3 hardware derivative
semantics, not RPCS3 output.

### Viewport, surface offsets and clip

No extra x/y offset is added beyond the formula above:

* The viewport `x/y` offset and scale are already applied by the transform
  program's viewport epilogue (`VPConst` `vp_posscale`/`vp_posoffset`) before
  rasterisation; `SV_Position` is the resulting host target coordinate.
* `SET_WINDOW_OFFSET` only offsets the surface address in memory, not shader
  window coordinates.
* The engine allocates each colour target at `clip_w x clip_h` and renders
  from the target origin `(0, 0)`; a surface clip origin (`clip_x/clip_y`) is
  not represented as an offset in the host target (RPCS3's
  `prepare_render_target` appears to use only clip width/height —
  spot-checked at `surface_store.h:1027`, not exhaustively verified). A future
  sub-window renderer would add the clip-origin translation here.
* Window origin/height/AA/pixel-centre are all per-draw constants, so changing
  them does not change the pipeline key or the generated HLSL.

## Implementation

### `libs/video/rsx_fp_decompiler.{h,c}`

* New flag `RSX_FP_DECOMPILE_FLAG_WPOS` and buffered entry points
  `rsx_fp_decompile_buffered_flags_ex` and
  `rsx_fp_decompile_buffered_shadow_color_flags_ex`.
* With the flag, an `INPUT_SRC == 0` read emits `_rsx_wpos(input.position)`
  instead of `input.position`; `DDX`/`DDY` emit `_rsx_ddx(...)`/`_rsx_ddy(...)`.
* The helper definitions and the trailing `float4 fp_wpos;` in
  `cbuffer PSConstants` are emitted **only when the emitted body actually uses
  WPOS or DDX/DDY**. A program that uses neither is byte-identical with and
  without the flag, so there is no source/cache churn for unaffected shaders.
* `rsx_fp_uses_wpos` and `rsx_fp_uses_derivatives` scan the instruction stream
  (used by the engine key/guard and the legacy-path diagnostic).
* `rsx_fp_note_unconverted_wpos` emits the one-time `ps3_log_errf` note when a
  WPOS-reading program is used on an AA target on a path without conversion
  support.

The old decompiler entry points keep the old raw `SV_Position` behavior.
Legacy vtable paths (Vulkan `vk_fp_slot`, Metal `fp_slot_for`) are unchanged
except for the diagnostic below; the legacy D3D12/`rsx_live_draw.c` path is
not touched by this patch (Windows now runs the Vulkan backend).

### `libs/video/rsx_dispatch.{h,c}`

Added `rsx_dsp_get_shader_window()` decoding `SET_SHADER_WINDOW` (0x1D88)
into `height`, `origin_bottom` and `pixel_center_integer`.

### `libs/video/rsx_draw_engine.c`

* The shared register-file engine decompiles guest FPs with
  `RSX_FP_DECOMPILE_FLAG_WPOS` and records whether the generated HLSL needs
  the `fp_wpos` constant slot.
* Per draw, `fp_wpos` is written after `fp_alpha` in the existing
  `PSConstants` block (`fp_bytes = (nslots + 1 + needs_wpos) * 16`). No new
  binding, allocation or wait is added: the existing per-draw PS constant
  bind carries it.
* The pipeline key gains a fixed `"WPS1"` tag only for programs that use WPOS
  or derivatives (their generated code differs). AA grid, origin, window
  height and pixel centre are **not** in the key, so they produce no variants.
* A sanity guard calls `rsx_fp_note_unconverted_wpos` if a WPOS-reading guest
  FP ever reaches an AA target without the conversion helper in its generated
  HLSL. With this patch that branch never fires in the engine.

### `libs/video/rsx_vulkan_backend.c`

* The shared guest UEBO (`s_g.ubo`) reserves one more trailing `float4` for
  `fp_wpos` (`RSX_FP_MAX_INLINE_CONSTANTS + 2` slots; the descriptor range is
  already sized from the per-draw `ps_bytes`).
* The legacy vtable guest-program path (`vk_fp_slot`) does not apply the
  shared engine conversion; it now calls `rsx_fp_note_unconverted_wpos` once
  if it compiles a WPOS-reading FP while the target is antialiased.

### `libs/video/rsx_metal_backend.m`

* The shared engine path gets the same HLSL and dynamic `fp_wpos` PSConstants slot with no
  Metal-specific changes: `eng_bind_ps_constants` already copies variable-size
  blocks and `setFragmentBuffer` uses the full staged buffer.
* The legacy vtable `fp_slot_for` path gets the same one-time diagnostic as
  Vulkan's `vk_fp_slot`.

## Diagnostic string

When triggered, once per process, on stderr via `ps3_log_errf`:

```
[RSX fp] fragment program reads WPOS on a <S>x<V> AA target without PS3 window-coordinate conversion; screen-space UVs and deferred lighting will be wrong
```

After this fix the shared Vulkan and Metal engine paths always include the
conversion, so this line should never appear for them. It remains useful as a
guard for the legacy vtable/D3D12-style paths, which still lack conversion.

## Tests

Added to the existing unit tests (run in the Linux-Vulkan container and the
repo CI compile commands):

* `libs/video/tests/test_fp_decompiler.c`
  * WPOS program: raw API has `input.position`; flag produces
    `_rsx_wpos(input.position)`, the scaling/bias helper and the
    `fp_wpos` cbuffer field; no derivative helper when DDX/DDY is unused.
  * DDX/DDY program: flag emits `_rsx_ddx`/`_rsx_ddy` with the AA scale
    helpers and `fp_wpos`; without the flag the old `ddx`/`ddy` text is
    unchanged.
  * Program reading neither WPOS nor derivatives: byte-identical output with
    and without the flag.
  * Scan helpers (`rsx_fp_uses_wpos`/`rsx_fp_uses_derivatives`) cover both.
* `libs/video/tests/test_rsx_draw_engine.c`
  * LBP-shaped draw (1280x720, 2x1 AA, `SET_SHADER_WINDOW = 0x12D0`):
    HLSL contains `_rsx_wpos`, PS constants are 48 bytes and `fp_wpos =
    (0.5, -1, 0, 720)`.
  * Origin top, pixel-centre integer, 2x2 AA and no-AA constants;
    pipeline is created once and reused across all AA/window changes
    (constants, not variants).
  * Non-WPOS program has no helper/field, keeps the 32-byte constant block,
    reuses its own pipeline, and switching back reuses the converted WPOS
    pipeline.
  * Derivative-only program gets `_rsx_ddx`/`fp_wpos` and the extra slot.
* `libs/video/tests/test_shader_msl.c`
  * A WPOS+DDX program passes through glslang (HLSL parse) and
    spirv-cross (MSL) with the helper and `fp_wpos` buffer; the Vulkan path
    uses the same glslang front end.

## Verification notes

* Unit tests: `test_fp_decompiler` (71 passed), `test_rsx_draw_engine` (all
  checks passed), `test_shader_msl` (88 passed), plus full `ctest` in
  `lbp1:linux-vk` (8/8) and `tools/test_rsx_immediate_vertices.py`.
* Offline replay of the investigator's saved frame shaders
  ((local investigation artifacts, untracked), 176 `pipe*.fp.bin` with their
  `ctrl` words): all 176 decompile with the WPOS flag; all 93 that read WPOS
  emit `_rsx_wpos`, and all 7 that use DDX/DDY emit the scaled derivative
  helpers. The `pipe16` deferred-light program (36 instructions, 16 inline
  constants, `ctrl=0x03000400`) now contains
  `fp_wpos`/`_rsx_wpos(input.position)` around its `c0` UV reconstruction.
* Windows Vulkan executable: cross-built via `lbp1:win-builder-vk` with the
  base stack + logfix + vkstats + this patch, reusing the existing lifted
  tree (`/out/pkg/LittleBigRecomp.exe`, exe sha256
  `7d2bed6a687b25d2e3ea8856c26b8f0c89cb3bfa8948a121a38a5781d60f03f5`,
  from the build where only the later test-only height check differed).
* Wine + lavapipe (`lbp1:wine-runner`, `PS3RECOMP_VK_GUEST_PROGRAMS=1`,
  `RSX_ENGINE_PASS_DUMP_AFTER=650`, `RSX_ENGINE_SHADER_DUMP`): the run reached
  the Introduction cutscene lighting chain (`pass dump: 55 passes written`,
  start frame 994 after 650 s; artifacts in (local investigation artifacts, untracked)).
  * `shaders/pipe16.ps.hlsl` (pipeline `c2f89fe4c77c8d41`, `fp 36` instrs,
    16 constants -> `ok`) contains `float4 fp_wpos;`,
    `float4 _rsx_wpos(float4 p)` and `_rsx_wpos(input.position)` around its
    `fp_constants[0]` UV reconstruction.
  * The 3-draw lighting pass (draws `pipe 15`, `pipe 16`, `pipe 124` into
    target `0x034A0000`, 2560x720) is `pass050_t0.ppm`: mean RGB
    `(5.41, 5.36, 5.26)`, nonzero coverage `27.9%`. The investigator's
    pre-fix baseline for the same 3-draw lighting pass
    ((local investigation artifacts, untracked)) has mean RGB
    `(1.91, 1.90, 1.87)`, coverage `6.0%` (pipe16 additive light = 0).
  * The following 77-draw composite (`pass051_t0.ppm`, target `0x02D70000`)
    now has mean `(5.14, 4.37, 3.23)` (warm R>G>B) vs the baseline
    equivalent (`wine3/passes/pass052_t0.ppm`, `(1.20, 1.10, 0.92)`); the
    640x360 post pass following it is `(5.18, 4.41, 3.27)` vs baseline
    `(1.19, 1.09, 0.91)`. Note the two runs' frame counters differ (994 vs
    2202 at dump start), so this is the same pass/draw structure rather than
    an identical frame, and the baseline is the investigator's artifact.
  * No `[RSX fp] ... without PS3 window-coordinate conversion` diagnostic and
    no pipeline translation failure appeared in the run log.
* Not verified here: a real Windows/NVIDIA (RTX) run and a pixel-exact RPCS3
  frame comparison; lavapipe is the only GPU available on this host. The
  pixel-level checks above are mean-RGB/coverage statistics only (no per-pixel
  or Y-coordinate comparison), on Wine + lavapipe only, and no RPCS3 GL
  reference frame was captured for comparison. The deterministic unit tests
  (constants, HLSL text/translation) and the lavapipe lighting-buffer
  mean-brightness result are the verification performed.
