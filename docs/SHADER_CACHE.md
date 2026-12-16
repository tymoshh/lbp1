# Vulkan shader cache and ahead-of-time SPIR-V pack

The Vulkan RSX backend used to run glslang synchronously on the render/FIFO
thread for every new engine pipeline key, translating both stages even when
only render state changed. A reduction to practice on LBP's boot/scene showed
486 glslang calls (243 pipelines x 2) = 16.3 s, 92% in SPIR-V legalisation,
with a single 93-pipeline hitch costing 6.7 s, and every launch repeated it.

This document describes the cache/AOT implementation. It is split into four
independently useful stages; all four are implemented. **Stages S2-S4 are
opt-in**: the disk cache, `shaders.pack` auto-load and the persisted
`VkPipelineCache` file are only active when `PS3RECOMP_VK_SHADER_CACHE=1`
(B3, default-off). The in-memory translate-once memo (S1) is always on; it
never touches the filesystem.

| Stage | What | Where |
|---|---|---|
| **S1** | In-memory SPIR-V memoisation keyed by the exact shader-variant key (plus HLSL-keyed cache for built-ins/vtable path). Each distinct variant is translated once; state-only pipeline variants reuse the cached SPIR-V bytes. Always on, no file I/O. | `libs/video/rsx_shader_key.c`, `rsx_shader_cache.c`, `rsx_shader_resolve.cpp`, `rsx_draw_engine.c`, `rsx_vulkan_backend.c` |
| **S2** | Persistent on-disk SPIR-V cache under `<PS3_VFS_ROOT>/cache/shaders/`, versioned (`ABI hash + glslang/SPIRV-Tools tool hash + key schema`), atomic temp+rename writes, thread-safe, bounded, corrupt/stale tolerant, loaded lazily. **Opt-in** (`PS3RECOMP_VK_SHADER_CACHE=1`). | `libs/video/rsx_shader_cache.c` |
| **S3** | Persisted `VkPipelineCache` in the same cache directory, validated with `VkPipelineCacheHeaderVersionOne` (vendorID/deviceID/pipelineCacheUUID), passed to every `vkCreateGraphicsPipelines`, saved atomically **only at shutdown** (B2: no periodic inline saves; never in the draw hot path). **Opt-in** (`PS3RECOMP_VK_SHADER_CACHE=1`). | `libs/video/rsx_vulkan_backend.c` |
| **S4** | Harvest manifest (`PS3RECOMP_VK_SHADER_HARVEST=<file>` JSONL: key + canonical descriptor/state + raw microcode + HLSL + HLSL SHA-256, base64) and offline pack tool: `tools/vk_shader_pack.cpp` (same decompilers + `rsx_shader_spirv.cpp` as runtime) driven by `tools/vk_shader_pack.py`, producing a memory-mappable `shaders.pack` sorted by variant key (format v2, 80-byte records carrying the HLSL SHA-256). Runtime consults the pack before translating (auto-load **opt-in**; an explicit `PS3RECOMP_VK_SHADER_PACK` path is honored unconditionally). | `rsx_vulkan_backend.c`, `rsx_shader_cache.c`, `tools/vk_shader_pack.cpp`, `tools/vk_shader_pack.py` |
| **S5** | Async compile for misses. **Not implemented** (deferred; see below for the safe opt-in design). `PS3RECOMP_VK_ASYNC_COMPILE` is not consumed yet. | — |

## 1. Shader variant key

The generated HLSL is a pure function of guest microcode and a small set of
effective fields. Render state (blend, depth test/func, cull, colour mask,
stencil state, depth bounds), alpha reference *value*, vertex layout/stride,
`rt_fmt`/`rt_count` and topology are pipeline state, not shader identity, and
are deliberately excluded.

The canonical descriptor structs are in `libs/video/rsx_shader_key.h`
(`rsx_aot_fp_key`, `rsx_aot_vp_key`), serialized explicitly little-endian, no
padding/host-struct memcpy:

* **FP** (241 bytes): `stage(1) schema(1) ctrl_key(1) srgb_output(1)
  alpha_key(2) cube_mask(2) shadow_mask(2) unnorm_mask(2) gamma_masks[16]
  unnorm_dim[16][2] u32 shadow[16] {enabled,func,linear,unnormalized}
  ucode_struct_len(u32) ucode_struct_hash(u64) ucode_struct_hash2(u64)
  decomp_flags(u8)`. `decomp_flags` holds the `RSX_FP_DECOMPILE_FLAG_*` bits
  the HLSL was generated with (`RSX_FP_DECOMPILE_FLAG_WPOS` = 0x1 for the
  engine). Parse rejects unknown bits. A WPOS-converted program and the same
  microcode without the flag produce different HLSL, so they get different
  keys (unit-tested in `test_shader_cache`, `test_wpos_flag`).
  `ctrl_key = shader_control & 0x4E`; `alpha_key = 0` or `1 + cmp` where
  `cmp = alpha_func - 0x200` (0..6), ALWAYS/no-op excluded; `shadow[]` and
  `unnorm_dim` are canonicalised to zero where their mask bit is clear (and
  cube `unnorm_dim` is zero); inline CONST payload values are skipped in the
  structural stream/hash (buffered constants live in `PSConstants`).
* **VP** (32 bytes): `stage(1) schema(1) flags(1 compact_inputs|invert_y)
  reserved(1) vtex_mask(2) input_mask(2 effective compact mask)
  start_slot(2) branch_base(2) ucode_len(u32) ucode_hash(u64)
  ucode_hash2(u64)`.
* **HLSL kind** (44 bytes, fixed built-in pair and legacy vtable path):
  `stage schema kind=1 reserved flags(u32=0) hlsl_len(u32) hlsl_sha256[32]`.

The 128-bit cache key is the first 16 bytes of SHA-256 over
`"RSX-AOT-KEY-V1" || le32(KEY_SCHEMA) || le32(ABI hash) || stage || kind ||
le32(desc_len) || canonical descriptor`. Cache/pack lookups always also
compare the exact canonical descriptor bytes (and the exact canonical
microcode/structural bytes for disk entries), so the hash is an index, not the
only collision check.

Versioning:

* `RSX_AOT_KEY_SCHEMA` = 2 (bump on any key/descriptor semantics change;
  2 added `decomp_flags` to the FP descriptor, so schema-1 caches, packs and
  manifests are rejected).
* `RSX_FP_DECOMPILER_VERSION` (2: WPOS/derivative conversion) /
  `RSX_VP_DECOMPILER_VERSION` in the decompiler headers (bump when unchanged
  input yields different HLSL/SPIR-V). These are manual and remain the
  first line of defence, but no longer the only one (see below).
* **Automatic source digest** (`RSX_AOT_SOURCE_HASH`): the root
  `CMakeLists.txt` computes `file(SHA256)` over the decompiler, key and
  draw-engine sources (`rsx_fp_decompiler.[ch]`, `rsx_vp_decompiler.[ch]`,
  `rsx_shader_key.[ch]`, `rsx_shader_spirv.cpp`, `rsx_draw_engine.c`), folds
  them into a short digest and compiles it into `rsx_shader_key.c` only.
  `CMAKE_CONFIGURE_DEPENDS` on the same files re-runs configure when one
  changes, so an incremental build cannot keep a stale digest. Any edit to
  those sources therefore changes `rsx_aot_abi_hash()` and rejects every
  existing disk entry, pack and harvest key, even when no version constant
  was bumped. Builds that do not go through CMake compile
  `RSX_AOT_SOURCE_HASH` as 0; for those the manual constants above are the
  only guard.
* `rsx_aot_abi_hash()` hashes schema + decompiler versions + source digest
  + HLSL patch order (`unnorm -> sRGB -> alpha test`) + binding ABI. It is
  independent of the glslang build, so a pack built on another host still
  matches when the sources match.
* `rsx_hlsl_to_spirv_tool_hash()` (in `rsx_shader_spirv.cpp`) hashes the
  glslang version macros + SPIRV-Tools/legalisation ABI constant + translation
  options (`disableOptimizer=false`, `validate=false`, `stripDebugInfo=false`,
  SPIR-V 1.0, Vulkan 1.0, shifts 16/48, vertex `invertY`). It is required to
  match for the **local disk cache**; the pack header records it for
  diagnostics but accepts packs from another glslang version as long as pack
  format, key schema, ABI hash and the SPIR-V portability whitelist pass.

Engine integration: `rsx_draw_backend` gained an optional trailing callback
`pipeline_shader_keys(user, vs, fs)`; the engine calls it with the two exact
variants immediately before `pipeline_create` (only for new pipeline keys).
Other backends ignore it (NULL). The Vulkan backend falls back to an
HLSL-keyed variant if a caller provides none.

## 2. Runtime lookup and verification

Order in `rsx_shader_resolve()` (steps 2-4 require `PS3RECOMP_VK_SHADER_CACHE=1`;
step 1 is always on):

1. in-memory map (bounded 4096 entries / 64 MiB, LRU eviction);
2. memory-mapped `shaders.pack` (binary search on `(stage, key)`, exact
   descriptor compare, CRC32 + SPIR-V whitelist check);
3. on-disk cache entry `<stage>_<keyhex>.spvc` (exact descriptor + canonical
   microcode + HLSL + SPIR-V CRC + whitelist);
4. glslang translation, then store into memory (always) and disk (opt-in).

**HLSL SHA-256 backstop (B1).** Every memo entry and every pack index record
carries the SHA-256 of the generated HLSL that produced its SPIR-V. On lookup
the runtime recomputes the digest from the current HLSL and compares: a
mismatch means the cached bytes came from different generated code, so the
entry is dropped, the miss counted (`hlsl_mismatches` stat), logged once per
variant key via `ps3_log_errf`, and the shader is regenerated. Pack format
bumped to v2 (record size 48 -> 80 bytes) to carry the digest; v1 packs are
rejected wholesale at map time. The disk cache entry format is unchanged
(its exact-HLSL byte comparison already covers this). `RSX_AOT_KEY_SCHEMA`
is NOT bumped: the key inputs did not change, only the stored digest.

`VkShaderModule` objects are still created per pipeline handle (`vkCreateShaderModule`
is cheap); only the HLSL->SPIR-V translation is shared.

**Verify mode** (`PS3RECOMP_VK_SHADER_CACHE_VERIFY=1`): on every cache/pack/
memory hit the shader is re-translated with glslang and compared byte for byte
with the cached SPIR-V. A mismatch logs once per variant key
(`[rsx shader cache] VERIFY mismatch stage=... cached=... fresh=...`), uses the
fresh bytes and repairs the cache entry. A failed re-translation keeps the
valid cached shader and logs once.

## 3. Disk cache format (S2)

Directory: `PS3RECOMP_VK_SHADER_CACHE_DIR` or `RSX_SHADER_CACHE_DIR`, else
`<PS3_VFS_ROOT>/cache/shaders/` (or `./cache/shaders/` if no VFS root).
Disable with `RSX_NO_SHADER_DISK_CACHE=1` or
`PS3RECOMP_VK_NO_SHADER_CACHE=1`. Bound:
`PS3RECOMP_VK_SHADER_CACHE_MAX_MB` (default 64; oldest `.spvc` entries are
pruned after a write when the directory exceeds it).

Entry layout (all scalars little-endian, 72-byte header):

```
u32 magic = 0x564B5352 ("RSKV"), u32 format_version = 1
u32 key_schema, u32 abi_hash, u32 compile_tool_hash
u32 stage, u8 key[16]
u32 desc_len, u32 ucode_len (canonical structural/ucode bytes),
u32 hlsl_len, u32 spirv_words, u32 spirv_crc, u32 flags, u32 reserved[2]
canonical descriptor bytes | canonical microcode bytes |
HLSL bytes | pad to 4 | SPIR-V words (LE)
```

Writes use a unique temp file (`<final>.tmp.<pid>.<tid>.<seq>`, created
exclusively, `fsync`/`_commit`) followed by `MoveFileExA(REPLACE_EXISTING)` on
Windows or `rename()` on POSIX. A torn/truncated/corrupt file, a changed
`abi_hash`/`compile_tool_hash`/schema/version, a descriptor or microcode
mismatch, or a bad CRC/whitelist is ignored and regenerated. Stale temp files
are never read. The old-file removal uses the same helper style as the
`paths` patch (`cellSaveData.c`/`cellFs.c`/`edat.c`).

## 4. Pipeline cache (S3)

`vk_pipe_cache_create()` runs after device creation. It reads
`<cache_dir>/vk_pipeline_cache_v1.bin` and accepts it only when the first
`VkPipelineCacheHeaderVersionOne` matches the current physical device's
`vendorID`, `deviceID` and `pipelineCacheUUID` (and header size/version);
otherwise the stale/corrupt file is ignored and an empty cache is created.
`vkCreatePipelineCache` is retried empty if a driver rejects cached data.
The `VkPipelineCache` handle is passed to all three `vkCreateGraphicsPipelines`
sites (vtable fixed, vtable guest, engine variants).

`vkGetPipelineCacheData` is queried and written atomically **only at
shutdown** (B2: the former once-every-60 s present-time save was removed;
there is no inline I/O anywhere on the render path, and no background save
thread). `vk_pipe_cache_path()` resolves through
`rsx_shader_cache_directory()`, which returns failure while the cache is
disabled (B3), so no pipeline-cache file is read or written unless
`PS3RECOMP_VK_SHADER_CACHE=1`. There is no work on the per-draw/per-pipeline
compile hot path beyond setting a dirty flag.

## 5. Harvest and pack (S4)

`PS3RECOMP_VK_SHADER_HARVEST=<file>` appends one JSONL record per distinct
variant encountered (deduplicated by `(stage,key)` for the process):

```json
{"format":"rsx-vk-shader-harvest","version":1,"key_schema":1,
 "abi_hash":"c2457faa","compile_tool_hash":"...","stage":0,
 "stage_name":"vertex","kind":"guest","key":"<32 hex>",
 "desc_len":32,"desc_b64":"...","ucode_len":32,"ucode_b64":"...",
 "hlsl_len":1710,"hlsl_b64":"...","hlsl_sha256":"..."}
```

`desc_b64` carries all state fields needed to regenerate the shader;
`ucode_b64` is the raw VP microcode or full raw FP microcode (including
constant payload slots so the decompiler can reproduce the structural stream
and HLSL).

Build the host helper in the Linux Vulkan image (or any host with glslang):

```sh
cmake -S . -B build -G Ninja -DPS3RECOMP_RSX_VULKAN=ON -DPS3RECOMP_BUILD_TESTS=ON
cmake --build build --target vk_shader_pack
python3 tools/vk_shader_pack.py --manifest harvest.jsonl \
    --out shaders.pack --helper build/vk_shader_pack
```

The helper links the **same** `rsx_fp_decompiler.c`, `rsx_vp_decompiler.c`
and `rsx_shader_spirv.cpp` as the runtime, decompiles from the manifest
microcode + descriptor, verifies that the regenerated descriptor/key and
harvested HLSL are identical, compiles with the same glslang options, and
rejects anything outside the SPIR-V portability whitelist. The Python driver
also runs `spirv-val --target-env vulkan1.0` when available, deduplicates
identical SPIR-V blobs, and writes the pack atomically. Rejected variants are
reported and left to the runtime fallback (`--allow-failures` writes the
remaining entries and exits 0).

SPIR-V portability whitelist (`rsx_aot_spirv_validate`): SPIR-V 1.0, schema 0,
`OpCapability Shader` only, only `GLSL.std.450` as an extended instruction
import, no `OpExtension`, `OpMemoryModel Logical GLSL450`, and a `main` entry
point of the expected stage. The runtime also runs this check when loading
pack/disk blobs.

Pack layout (`shaders.pack`; all little-endian; format **v2** since the B1
HLSL-digest backstop):

```
64-byte header:
  u32 magic = 0x504B5352 ("RSKP"), u32 format_version = 2,
  u32 key_schema, u32 abi_hash, u32 compile_tool_hash (informational),
  u32 entry_count, u32 index_offset (=64), u32 index_record_size (=80),
  u32 flags, u32 reserved[7]
entry_count x 80-byte index records, sorted by (stage, key):
  u8 stage, u8 schema, u8 kind, u8 reserved, u8 key[16],
  u32 desc_off, u32 desc_len, u32 blob_off, u32 blob_words,
  u32 crc32 (LE SPIR-V bytes), u32 flags, u32 reserved,
  u8 hlsl_sha256[32]   (SHA-256 of the generated HLSL; all-zero when the
                        record has no HLSL, e.g. guest-microcode entries)
canonical descriptors (4-byte aligned)
SPIR-V blobs (4-byte aligned, deduplicated)
```

The packer (`tools/vk_shader_pack.py`) requires `hlsl_sha256` on every
harvest manifest record and rejects a record whose digest does not match the
record's HLSL bytes; the runtime verifies the digest on every pack lookup
(mismatch = miss, log once, regenerate). v1 packs (format_version 1, 48-byte
records) are rejected at map time.

At startup the runtime tries `PS3RECOMP_VK_SHADER_PACK` (if set; honored
unconditionally), then — only when `PS3RECOMP_VK_SHADER_CACHE=1` (B3 opt-in)
— `<exe dir>/shaders.pack` and `<cache dir>/shaders.pack`; it memory-maps the
file (`MapViewOfFile`/`mmap`, read-only sharing on Windows — no
`FILE_SHARE_WRITE`), validates the header, sorted index and bounds, and
looks up entries with O(log n) binary search before touching the disk
cache or glslang. A corrupt/foreign pack is ignored without failing startup.
The fixed built-in pair and legacy vtable shaders are `kind=hlsl` entries; the
game's engine path uses `kind=guest` entries.

## 6. Switch / Tegra conversion route (documented, not implemented here)

The manifest and pack are deliberately portable; the future deko3d backend
consumes the same records offline with no glslang/SPIR-V runtime:

```
manifest (key + canonical descriptor + microcode)
  -> shared decompilers -> HLSL -> glslang -> SPIR-V 1.0 (desktop runtime)
  -> spirv-cross --vulkan-semantics --version 450 -> Vulkan GLSL:
       drop set=0; map UBO bindings 0/1 to deko3d UBO slots 0/1;
       combine (rsx_tex[N], rsx_samp[N]) into explicit
       layout(binding=N) sampler2D/samplerCube (split cube variant already
       has explicit TextureCube units)
  -> uam --stage vert|frag -> .dksh (DKSH header + control/code sections)
  -> switch pack: same sorted 128-bit variant-key index, .dksh blobs, same
     key computation from the shared engine
```

The packer already rejects non-portable SPIR-V; the Switch tool would add
`spirv-cross`/`uam` steps and validate module binding/UBO layout against the
deko3d limits (UBO 0..15, samplers 0..31 combined, images 0..7, no default
uniforms outside UBOs). This is Phase B work and is intentionally not
implemented in this patch.

## 7. Environment variables

| Variable | Meaning |
|---|---|
| `PS3RECOMP_VK_SHADER_CACHE=1` | **opt-in master switch (B3, default off).** Enables the disk SPIR-V cache (S2), `shaders.pack` auto-load from exe/cache dir (S4) and the persisted `VkPipelineCache` file (S3). The in-memory translate-once memo (S1) is always on and unaffected. |
| `PS3RECOMP_VK_SHADER_CACHE_DIR`, `RSX_SHADER_CACHE_DIR` | override cache directory (used only when the cache is enabled) |
| `PS3RECOMP_VK_SHADER_CACHE_MAX_MB` | disk cache bound in MiB (default 64) |
| `RSX_NO_SHADER_DISK_CACHE`, `PS3RECOMP_VK_NO_SHADER_CACHE` | kill switches: force the disk cache off even if `PS3RECOMP_VK_SHADER_CACHE=1` |
| `PS3RECOMP_VK_SHADER_PACK` | explicit `shaders.pack` path; honored unconditionally (even with the cache off) |
| `PS3RECOMP_VK_SHADER_HARVEST` | append JSONL harvest manifest to this file |
| `PS3RECOMP_VK_SHADER_CACHE_VERIFY=1` | re-translate cached hits and compare SPIR-V byte-for-byte, log mismatches once |
| `PS3RECOMP_VK_STATS=1` | existing per-second stats (`glslang` ms/calls show the remaining translation work) |

## 8. Tests and measurements

* `libs/video/tests/test_shader_cache.c` (built as `test_shader_cache`, ctest
  `shader_cache`): SHA-256/CRC32/base64/hex, descriptor serialization/parse,
  field sensitivity of both keys, inline-constant payload invariance, SPIR-V
  whitelist accept/reject, disk cache hit/corruption/tool-hash rejection/
  atomic replace/pruning, pack reader hit/descriptor mismatch/CRC/header
  rejection; plus C1 coverage: default-off (no env -> memo-only, zero disk
  files, restart still misses), HLSL SHA-256 mismatch on memo and pack =
  miss + `hlsl_mismatches` count + entry drop + re-store restores hit,
  foreign disk format version and v1 (48-byte record) packs rejected at map
  time, prune cadence (no prune before the 64th store, exactly one at it),
  orphan `*.tmp.*` older than 1 h removed at init while fresh temps survive;
  and `--emit-manifest <file>` / `--check-pack <pack>` modes for
  the host end-to-end test. Hand build/run (from a repo root with the patch
  applied):
  `cmake -S . -B build -DPS3RECOMP_BUILD_TESTS=ON && cmake --build build
  --target test_shader_cache && ctest --test-dir build -R shader_cache
  --output-on-failure`.
* `tools/test_vk_shader_pack.py` (ctest `vk_shader_pack_roundtrip` when the
  helper is built): manifest -> helper/pack -> Python independent pack
  validation -> runtime pack reader, plus corrupt-HLSL/microcode/schema
  rejection.
* The existing host scene set (`ps3recomp_host --draw/--depth/--tex/--tex-io/
  --quads/--shader/--mip/--rtt/--depthtex/--mrt/--mrt-a/--cube/--depthbounds`
  with `PS3RECOMP_VK_GUEST_PROGRAMS=1`) passes with a cold cache, with a warm
  disk cache, with verify mode, and from an AOT `shaders.pack`.
* Wine/lavapipe smoke runs measure second-run `glslang` calls/ms in
  `PS3RECOMP_VK_STATS` lines. Same 100 s boot/scene script on the same host
  (llvmpipe, 3 CPUs; wall-clock waits are software-rasteriser time):

  | build / run | pipelines | glslang total | worst 1 s window | worst frame |
  |---|---:|---:|---:|---:|
  | before (base + vkstats) | 149 | 6977 ms | 4257 ms / 98 pipelines | 14689 ms |
  | after, cold cache (memo + disk fill) | 147 | 1878 ms (97 distinct variants) | 1361 ms / 96 pipelines | 12022 ms |
  | after, warm disk cache | 149 | 56 ms (2 variants not seen in cold run) | 36 ms | 10405 ms |
  | after, AOT `shaders.pack` from harvest, disk cache removed | 146 | **0 ms** | 0 ms | — |

  The cold run translates 97 distinct variants for 147 pipeline keys instead of
  294 calls (S1 memoisation). The pack built on Linux (glslang 15.1) loads in
  the Windows exe (glslang 16.7) because pack acceptance uses the ABI/key
  schema plus SPIR-V validation, not the glslang version. The warm verify run
  (`PS3RECOMP_VK_SHADER_CACHE_VERIFY=1`, 60 s) logged zero mismatches.

### glslang options evaluation

`glslang::SpvOptions` defaults are `disableOptimizer=true`, `validate=false`,
`stripDebugInfo=false`; the runtime already sets `disableOptimizer=false` (the
HLSL legalisation pass runs inside `GlslangToSpv`) and leaves `validate` off.
Measured on the synthetic/guest scene HLSL in the Linux container:

| HLSL | `disableOptimizer=0` (current) | `disableOptimizer=1` |
|---|---|---|
| VP 2-instr | 874 words, ~8-10 ms | 1615 words, ~5-7 ms |
| FP MOV | 244 words, ~6.6 ms | 976 words, ~5.2 ms |

Both produce SPIR-V that passes `spirv-val --target-env vulkan1.0`, but the
outputs are not byte-identical and the opt-disabled modules are ~2-4x larger;
the runtime keeps `disableOptimizer=false` for identical code generation. The
cache removes this cost on warm runs; first-run savings from flipping the
option are only ~25-35% on this host and would need a full pixel-exact A/B
before being considered. `validate` was already false and `stripDebugInfo` has
no effect (no debug info is generated), so no option change was made.

## 9. S5 (async compile) — deferred

No async compile is enabled. The safe opt-in design, if added later, is a
single worker thread translating variants not found in memory/pack/disk while
the render thread skips only those draws until the worker publishes SPIR-V
(default `PS3RECOMP_VK_ASYNC_COMPILE=0`); `VkShaderModule`/`VkPipeline`
creation would remain on the render thread (or under a mutex) and a flag would
guard startup before glslang process initialisation. It is intentionally not
shipped in this patch to avoid placeholder-draw visual risk.

## 10. Interaction with the WPOS conversion and the GPU snapshots

Stack order (`docker/scripts/container/dist-win.sh`, Vulkan only):
`... vkstats, micstub, wposfix, vksnap, shadercache`.

* **WPOS (`wposfix`).** The engine emits every guest FP with
  `RSX_FP_DECOMPILE_FLAG_WPOS` (`RSX_ENG_FP_DECOMP_FLAGS` in
  `rsx_draw_engine.c`, the same constant as the emit call and the descriptor
  field `fk.decomp_flags`). The variant key therefore covers the converted
  HLSL. `tools/vk_shader_pack.cpp` regenerates HLSL with
  `rsx_fp_decompile_buffered_shadow_color_flags_ex(..., k.decomp_flags, ...)`.
  The flag-less entry point would regenerate different HLSL for WPOS/DDX
  programs and the pack build would reject them. `test_shader_cache` checks
  this (`test_wpos_flag`), and `test_vk_shader_pack.py` checks that a WPOS
  record with its flag byte cleared is rejected.
* **GPU snapshots (`vksnap`).** The snapshot passes (`rsx_vk_snapshot*`) use
  their own embedded SPIR-V, created with `VK_NULL_HANDLE` as pipeline cache
  and never passed to `rsx_shader_resolve`, so they neither read nor write the
  shader cache or pack. Their pending operations are recorded by `vk_begin()`
  ahead of the consuming draw. They do not touch `vk_pipeline_cache_v1.bin`
  either: that file is only written by `vk_pipe_cache_save()`, which runs
  after a presented frame (or at shutdown, after pipelines are destroyed), not
  inside a recording command buffer.
* **Persisted `VkPipelineCache` (this patch's S3).** Engine and guest
  pipelines use it, snapshot pipelines do not. Nothing in the snapshot path
  depends on cache contents, so a stale or discarded pipeline cache cannot
  change snapshot results.
