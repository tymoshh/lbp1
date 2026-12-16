# ps3recomp patch stack (Vulkan Windows build)

This is the exact order in which `docker/scripts/container/dist-win.sh` applies
the patches to a `git archive` snapshot of `ps3recomp` (`origin/lbp`, pinned
`d15591b4bdbad8e4adf573e61904a47566d43039`). Patches are never applied to the
submodule checkout. Every patch is `git apply --whitespace=nowarn -p1` in the
snapshot root.

The stack has 15 patches, not 13. `ps3recomp-lbp-micstub.patch` is already
applied unconditionally by `dist-win.sh` (commit `967833f`), after `vkstats`,
so it is part of the base for the runtime patches below.

## Apply order

| # | Patch | Applies to | Purpose |
|---|---|---|---|
| 1 | `ps3recomp-lbp-win.patch` | both | Windows/clang-cl build fixes in `CMakeLists.txt` and `ppu_fs.cpp`, D3D12 backend compile fix, `extract_jobmods.py` path handling. |
| 2 | `ps3recomp-lbp-gfxfix.patch` | both | Graphics fixes in the shared fragment decompiler, D3D12 and null backends, and their tests. |
| 3 | `ps3recomp-lbp-paths.patch` | both | Host path handling for cellFs/EDAT/HTTP/image decoders (`host_path.h`), with the matching docs. |
| 4 | `ps3recomp-lbp-vkwin.patch` | Vulkan only | Vulkan Windows backend (`rsx_vulkan_backend.[ch]`) and its CMake wiring. |
| 5 | `ps3recomp-lbp-vkwin-m3.patch` | Vulkan only | Vulkan backend follow-up: live draw wiring, `vk_win_smoke`, boot_main hooks. |
| 6 | `ps3recomp-lbp-crashdiag.patch` | both | Crash diagnostics in the PPU loader and thread syscalls. |
| 7 | `ps3recomp-lbp-inputfix.patch` | both | Keyboard/`cellKb`/`cellKey2char` ABI corrections. |
| 8 | `ps3recomp-lbp-spufix.patch` | both | SPU channel and timer fixes, SPU interpreter handoff tests. |
| 9 | `ps3recomp-lbp-logfix.patch` | both | Runtime log levels (buffered stdout) across the PPU/HLE/RSX layers. |
| 10 | `ps3recomp-lbp-vkstats.patch` | both | Opt-in Vulkan/engine perf counters (`PS3RECOMP_VK_STATS`), stderr only; the Windows launcher (`LittleBigRecomp.bat`) now enables it by default. |
| 11 | `ps3recomp-lbp-micstub.patch` | both | cellMic / cellMusicUtility / cellSearchUtility offline stubs (lift-hashed: changes the HLE table). |
| 12 | `ps3recomp-lbp-storefast.patch` | both | PPU vm_writeN store fast path + watch/PT env gating (lift-hashed: changes `tools/ppu_lifter.py`); applied right after micstub, all backends. |
| 13 | `ps3recomp-lbp-wposfix.patch` | Vulkan only | PS3 WPOS window-coordinate conversion and derivative scaling for AA targets (`RSX_FP_DECOMPILE_FLAG_WPOS`, `fp_wpos` slot). Fixes deferred-lighting UVs on 2x1 AA targets. |
| 14 | `ps3recomp-lbp-vksnap.patch` | Vulkan only | GPU depth/colour snapshots (`depth_argb`, `depth_r32f`, `color_copy`) with embedded SPIR-V, plus `PS3RECOMP_VK_SNAPSHOT_VERIFY`. Bypasses the shader cache. |
| 15 | `ps3recomp-lbp-shadercache.patch` | Vulkan only | Shader variant key/descriptor (schema 2, `decomp_flags`), SPIR-V memo + disk cache + persisted `VkPipelineCache`, offline `shaders.pack`, automatic source digest in the ABI hash (`PS3RECOMP_VK_SHADER_CACHE_VERIFY`); the Windows launcher now enables the disk cache by default (`PS3RECOMP_VK_SHADER_CACHE=1`). |

Patches 13-15 are applied inside `if [ "$RSX_BACKEND" = "vulkan" ]`, after
patch 12 (`storefast`). The legacy D3D12 package (`LBP_RSX_BACKEND=d3d12`)
keeps its previous patch list plus `storefast`.

## Lift hash vs runtime hash

* `PATCH_HASH` (lift marker, `patch_set_sha256`): patches 1, 2, 3, 6, 7, 11, 12
  and the LittleBigRecomp patches the lifter depends on. Patch 12 is in it
  because it changes `tools/ppu_lifter.py`. Patches 13-15 are not in it.
  They are runtime-only and do not change lifted output.
* `VK_PATCH_HASH` (`build-info.txt`): the Vulkan-only patches 4, 5, 8, 9, 10,
  plus 13, 14 and 15. Patch 11 is in `PATCH_HASH`, not here, because it changes
  the lifted HLE table.

Changing 13-15 therefore rebuilds the exe without relifting; changing 12
relifts.

## Build-time requirements for 15

* The shader ABI hash includes a CMake digest of `rsx_fp_decompiler.[ch]`,
  `rsx_vp_decompiler.[ch]`, `rsx_shader_key.[ch]`, `rsx_shader_spirv.cpp` and
  `rsx_draw_engine.c`. Builds that do not go through CMake get digest 0 for
  this component. The digest is byte-sensitive: a comment-only edit to any of
  those files changes it and invalidates shader caches (checked: a comment edit
  moved the digest `0x28e79552u` -> `0x58328805u` and Ninja re-ran CMake by itself).
  The same sources give the same digest on Linux and in the Windows container.
* Patch 15 adds `docs/SHADER_CACHE.md` to the ps3recomp snapshot. Patch 14
  carries no docs; its design notes live with the NSSub report, not in the stack.

## Lines to add to `docker/scripts/container/dist-win.sh`

Applied as `dist-win-stack.patch` (unified diff against the current file),
plus the later `storefast` wiring. In short:

1. Vulkan preflight: check that the three new patch files exist (and that
   `ps3recomp-lbp-storefast.patch` exists for both backends).
2. After `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-micstub.patch"`,
   `apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-storefast.patch"` (all
   backends), then a Vulkan-only block that applies `wposfix`, `vksnap`,
   `shadercache` in that order.
3. `VK_PATCH_HASH` gains those three patch files at the end. `PATCH_HASH`
   gains `storefast` (lift-hashed).

## Verification

See `TEST NOTES` in the NSSub+ report that accompanies this document for the
concrete run results (ctest, unit, host modes, pack, Windows exe, Wine boot).

## Regeneration notes (nssub-patchfix-1, 2026-12-16)

Patches 13-15 in `out/` are the merge-ready versions:

* `ps3recomp-lbp-wposfix.patch` — regenerated as base+11 -> (wposfix + the
  two code review fixes from (local investigation artifacts, untracked)):
  the `rsx->regs[M_SHADER_WINDOW >> 2] = 0x1000u;` RPCS3-reset seed in
  `rsx_dispatch_init` and the `rsx_draw_engine.c` comment de-overclaim.
  `docs/WPOS_FIX.md` (with the six wording corrections) is delivered
  separately as `WPOS_FIX.md`, NOT inside the patch.
* `ps3recomp-lbp-vksnap.patch` — regenerated on base+W as (vksnap + blocker
  B4a): the depthsnap verify block in `runtime/host/host_posix.c` is wrapped
  in `#if HOST_BACKEND_PIXEL_READ` / `#endif` so the null/Metal host build
  (no `host_backend_pixel` declaration) compiles. `docs/VK_SNAPSHOTS.md`
  (with nits N5a/N5b number fixes) is delivered separately.
* `ps3recomp-lbp-shadercache.patch` — the rebase-1 version applies cleanly
  (`git apply --check` RC=0) on the regenerated W+N; unchanged.
