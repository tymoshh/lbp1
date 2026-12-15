# D3D12 guest fragment-program PSO failure (`E_INVALIDARG 0x80070057`) — analysis and fix

## Symptom

In the Windows D3D12 build of LittleBigRecomp, the loading-screen graphic (the gold
sunburst plus "Important Information" text) was drawn as a plain white square. The
real-Windows run log (`logs/run-20262-02-175901.log`, RTX 4070 SUPER) contains:

```
[FP] guest FP pipeline ready (fp=0x0559CA01)
[FP] PSO FAIL (fp=0x0559C401, 0x80070057)
[FP] guest FP pipeline ready (fp=0x0559BB01)
```

Under Wine + vkd3d-proton the same program failed earlier as
`[FP] PSO FAIL (fp=0x0559BE81, 0x80004005)` (addresses shift per run; it is the same
23-instruction fragment program, matching `output_mask=0x0014402A`). When
`CreateGraphicsPipelineState` fails, `vp_get_fp_pso` returns `NULL` and the draw is
submitted with the hardcoded fallback colour/atlas PS, which is what paints the white
square. The identical guest programs work through the shared draw engine's
HLSL -> glslang -> SPIR-V Vulkan path, so the translated HLSL itself is valid.

## Investigation and evidence

1. **Failing guest FP HLSL (dumped under Wine with `FP_DUMP=1` / `FP_PICK`)**: the
   23-instruction program (`fp=0x0559BE81` in that run, `vmoff=0xC559BE80`) is:

   ```hlsl
   Texture2D    rsx_tex[16] : register(t0);
   SamplerState rsx_samp[16] : register(s0);
   ...
   { float4 _v = (float4)(rsx_tex[4].Sample(rsx_samp[4], ((input.tc0).zwzz).xy)); ... }
   ...
   { float4 _v = (float4)(rsx_tex[2].Sample(rsx_samp[2], ((r[0]).xyzw).xy)); ... }
   ```

   It samples texture/sampler **unit 4** (`t4` / `s4`) and unit 2; the other
   programs that succeeded (`fp=0x0559C481`, 48 instrs; `fp=0x0559D381`, 72 instrs)
   only sample units 0..2. The paired VS writes `pos`, `col0`, `col1`, `fog`,
   `t0..t7`; the PS inputs match those outputs, so the VS->PS signature is not the
   problem. Outputs, `NumRenderTargets`, RTV format (`R8G8B8A8_UNORM = 28`), DSV
   (`D24S8`), sample count, blend and input layout are identical to the passing
   programs.

2. **Root signature before the fix**: the VP root signature declared a pixel-shader
   SRV descriptor range of `NumDescriptors = 4` (t0-t3) and static samplers s0-s3
   only. The D3D12 runtime requires every shader resource/sampler register the PSO
   references to be covered by the root signature, so a pixel shader using
   `rsx_tex[4]` / `rsx_samp[4]` is rejected at PSO creation with
   `E_INVALIDARG` (0x80070057 on Windows).

3. **vkd3d-proton confirms the exact register**: at the failure the Wine log emits

   ```
   vkd3d:...:fixme:spirv_compiler_get_descriptor_binding Could not find descriptor binding
     for type 0x3, space 0, registers [4:4], shader type 0.
   vkd3d:...:fixme:spirv_compiler_get_descriptor_binding Could not find descriptor binding
     for type 0, space 0, registers [4:4], shader type 0.
   [FP] PSO FAIL (fp=0x0559BE81, 0x80004005)
   ```

   `type 0x3` = `D3D_SIT_SAMPLER` (`s4`), `type 0` = `D3D_SIT_CBUFFER`/texture
   reflection range at register 4 (`t4`), shader type 0 = pixel shader. vkd3d-proton
   fails with `E_FAIL` on the old Wine/vkd3d version and `E_INVALIDARG` with 3.2 —
   both are the same missing `t4`/`s4` root-signature binding.

4. **Secondary defect in the same area**: the backend also truncated texture-unit
   state to 4 units everywhere: `D3D12DrawRecord.tex[4]`/`tex_rt[4]`,
   `cur_texs[4]`, `d3d12_bind_texture` guarded by `if (unit < 4 ...)`, per-draw SRV
   fill/bind loops `_u < 4`, per-draw window stride `DRAW_SRV_BASE + d*4`. So even
   with a wider root signature, unit 4's `bind_texture(unit=4, ...)` was dropped
   and the draw could never sample the sunburst texture. The decompiler always
   declares `rsx_tex[16]` / `rsx_samp[16]`, matching `RSX_MAX_TEXTURES == 16`.

5. **Reproduced with the new diagnostics** by temporarily forcing the unit count
   back to 4 in a scratch build (root signature t0-t3/s0-s3):

   ```
   [FP] PSO FAIL (fp=0x0559BE81, 0x80070057 E_INVALIDARG: Invalid parameter.)
   [FP] PSO desc: fp=0x0559BE81 vs=0 vs_hash=0xBCA7A261 nrt=1 rtfmt=28 dsv=D24S8
        blend=0x1221185 cmask=0xF cull=0x0 cube_mask=0x0
        ps_tex=t0..t4 ps_samp=s0..s4 rootsig=t0-t3/s0-s3
   [FP] PSO FAIL cause: PS references texture unit 4/sampler 4 outside the root
        signature (declared t0-t3/s0-s3)
   ```

   and the loading-screen dump in that build has the white square instead of the
   sunburst.

## Root cause

The legacy D3D12 VP/FP backend hardcoded **4 fragment texture units** (root signature
SRV range t0-t3, static samplers s0-s3, draw-record/`cur_texs` arrays of 4, per-draw
SRV windows of 4), while the RSX fragment ISA and this backend's own decompiler
address **16 units** (`rsx_tex[16] : register(t0)`, `rsx_samp[16] : register(s0)`).
LBP's loading-screen sunburst fragment program (`fp=0x0559C401` real Windows /
`fp=0x0559BE81` Wine; 23 instructions) samples texture unit 4, so
`CreateGraphicsPipelineState` is rejected (`E_INVALIDARG` on D3D12,
`E_FAIL`/`E_INVALIDARG` under vkd3d-proton) and the draw falls back to the hardcoded
white/atlas PS.

## Fix (`ps3recomp-lbp-psofix.patch`, `libs/video/rsx_d3d12_backend.c` only)

- Added `VP_MAX_TEX_UNITS 16` and extended every unit-indexed structure/list to it:
  - VP root signature: SRV descriptor range `NumDescriptors = 16` (t0-t15) and
    16 static samplers (s0-s15; s0 keeps its point/clamp settings for the font
    atlas, s1-s15 linear/wrap as before).
  - `D3D12DrawRecord.tex[16]` / `tex_rt[16]`, `D3D12State.cur_texs[16]`.
  - `d3d12_bind_texture` now captures units `0..15` instead of dropping `unit >= 4`.
  - Record-copy loops in `draw_arrays`/`draw_indexed`, per-draw SRV fill loop,
    per-draw SRV-table bind loop, `dr_cube_mask`, diagnostic loops and the
    RSX capture manifest loop all iterate 16 units.
  - Per-draw SRV window stride is now `d*16` (fill and bind both use
    `VP_MAX_TEX_UNITS`).
  - `DRAW_SRV_BASE` moved from 32 to `1 + VP_TEX_SLOTS + 1` (98), above the
    per-frame VP texture SRVs (heap slots 1..96) and offscreen-RT SRVs (5..20).
    With 16 descriptors per draw, the old base overlapped the cached texture SRV
    slots immediately and per-draw window writes could clobber a cached texture
    view's descriptor mid-frame. `SRV_HEAP_SIZE` becomes
    `98 + 2048 * 16 = 32866` descriptors (~1.05 MB, well within FL 11_0 limits).
- **PSO failure diagnostics** (no validation was weakened; the D3D12 runtime still
  validates the full PSO):
  - `d3d12_format_hresult`: decodes HRESULTs to symbolic names
    (`E_INVALIDARG`, `E_FAIL`, DXGI/D3D12 errors) plus `FormatMessageA` system text.
  - `[FP] PSO FAIL` now reports the decoded HRESULT, a one-line PSO descriptor
    summary (`vs`, `vs_hash`, `nrt`, `rtfmt`, DSV, blend/cmask/cull/cube_mask, the
    highest `rsx_tex[N]`/`rsx_samp[N]` unit referenced by the PS, and the root
    signature's declared range), and a cause hint for `E_INVALIDARG`/`E_FAIL`
    naming a root-signature unit overflow when detected (otherwise listing the
    usual invalid-PSO causes and pointing at `PS3RECOMP_D3D12_DEBUG`).
  - `d3d12_dump_infoqueue`: shared `ID3D12InfoQueue` drain used on FP/VP PSO
    failures (previously only inline in `compile_vp`), printing
    `[D3D12-IQ][sev=.. id=..] <message>` and clearing the queue.
  - `PS3RECOMP_D3D12_DEBUG=1` (`D3D12_DBG=1` remains an alias) enables the D3D12
    debug layer before device creation and, on a PSO failure, dumps the offending
    HLSL to `fp_pso_fail_<fp_addr>.hlsl` and drains the debug-layer message queue.
    The debug layer needs the Windows optional feature **Graphics Tools**
    (`Settings > System > Optional features > Add a feature > Graphics Tools`, or
    `DISM /Online /Add-Capability /CapabilityName:Tools.Graphics.DirectX~~~0.0.1.0`).
    If unavailable the backend logs that and carries on; under Wine vkd3d-proton
    `D3D12GetDebugInterface` returns `DXGI_ERROR_SDK_COMPONENT_MISSING` as expected.

## Verification

- Built with the container pipeline toolchain (`lbp1:win-builder`: xwin +
  clang-cl, Release, static CRT) on base `origin/lbp` (d15591b) +
  `ps3recomp-lbp-win.patch` + `ps3recomp-lbp-gfxfix.patch` +
  `ps3recomp-lbp-paths.patch` + `ps3recomp-lbp-psofix.patch`.
- Ran under `lbp1:wine-runner` (Wine 11 + vkd3d-proton 3.2 + Mesa lavapipe, no
  GPU) with `PS3_VFS_ROOT`, `SPU_INTERP_UNLIFTED=1`, `PS3_NET_SOCKETS=1`,
  `FP_DUMP=1`, `RSX_TEX_LOG=1`, `PS3RECOMP_D3D12_FRAME_DUMP=<dir>` and
  `PS3RECOMP_D3D12_DEBUG=1`:
  - all three guest FPs compiled and created PSOs:
    `guest FP pipeline ready (fp=0x0559C481)`, `(fp=0x0559BE81)` (the 23-instr
    sunburst program), `(fp=0x0559D381)`; **zero** `[FP] PSO FAIL` lines.
  - the frame dump shows the gold sunburst + "Important Information" text
    (gold pixel count ~6.7k, not a white rectangle). The same dump from the
    root-signature-4 control build shows the white square.
  - `RSX_TEX_LOG` confirms the sunburst texture is now uploaded/sampled at unit 4
    (`unit=4 ... 256x256 fmt=0x88`).
- Existing host unit test `libs/video/tests/test_fp_decompiler.c`: 50 passed,
  0 failed (decompiler untouched).
- **Wine is not authoritative** (software Vulkan, vkd3d-proton lacks the D3D12
  debug layer). Real-Windows validation is still required.

### Confirming on the real Windows machine

1. Install the Windows **Graphics Tools** optional feature (needed for the D3D12
   debug layer to emit the exact validation message).
2. Launch with `PS3RECOMP_D3D12_DEBUG=1` (add
   `set "PS3RECOMP_D3D12_DEBUG=1"` to `LittleBigRecomp.bat`). Expect
   `[D3D12] Debug layer enabled` near startup.
3. Check the loading screen shows the gold sunburst (not a white square) and that
   the log has no `[FP] PSO FAIL`. If a PSO failure remains, the log now contains:
   `[FP] PSO FAIL (fp=..., 0x........ NAME: text)`, `[FP] PSO desc: ...`,
   the cause hint, `[D3D12-IQ][sev=.. id=..] ...` naming the rejected PSO field,
   and `fp_pso_fail_<addr>.hlsl` in the working directory.

## Residual risks / notes

- Static samplers s1-s15 are linear/wrap (the guest's per-unit `TEXTURE_FILTER` /
  `TEXTURE_ADDRESS`/wrap modes are still not translated into sampler state on this
  legacy backend; pre-existing). s0 keeps point/clamp for the font atlas.
- The legacy D3D12 backend still calls the non-buffered `rsx_fp_decompile`; the b1
  `vp_fpcb` constant-buffer contents (legacy texscale/alphatest/fp_k layout) are
  not consumed by the generated shader. Pre-existing, unrelated to the PSO failure,
  but relevant to fidelity/alpha-test on guest FPs.
- `vp_record_cb`'s legacy b1 `rsx_texscale` loop remains 4 units because the
  generated (non-buffered) HLSL does not reference `rsx_texscale`; if the backend
  is migrated to the buffered decompiler API, that buffer layout needs revisiting.
- PS with more `SV_TARGET` outputs than `NumRenderTargets` is accepted by D3D12 and
  vkd3d-proton (observed for both passing and failing programs); unchanged.
- Cube retargeting in the legacy backend remains legacy (the decompiler's
  `tex_cube_mask` parameter is not passed); unchanged, loops now cover 16 units.
- The descriptor heap grew by ~1 MB and its null-initialisation loop to ~32.9k
  descriptors; acceptable for FL 11_0.
- Patch order: applies cleanly after `ps3recomp-lbp-win`, `-gfxfix`, `-paths`;
  no conflicts with `ps3recomp-lbp-vkwin.patch` or `ps3recomp-lbp-vkwin-m3.patch`
  (verified in both orders). It touches only `libs/video/rsx_d3d12_backend.c`.
  Integration: add `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-psofix.patch"` after
  the paths patch in `docker/scripts/container/dist-win.sh` and include the patch
  in `PATCH_HASH`.
