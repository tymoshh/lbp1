# Lift report - LittleBigRecomp Windows x86-64 build

## Inputs and provenance

- Source tree: `LittleBigRecomp/` pinned at `10a129c06108304b5c74efbb5a21e6b323597698`
  (port glue; `ps3recomp/` nested dir is an empty submodule, not used).
- Runtime snapshot: `git -C ps3recomp archive origin/lbp` ->
  `d15591b4bdbad8e4adf573e61904a47566d43039` (2026-10-17, "Syscalls: thread-exit
  trace hook, atomic usleep log limiter").  The generated `src/gen/ppu_hle_nids.cpp`
  and the runtime that links against it are both from this exact snapshot.
- Game binary: `lbp1disc/PS3_GAME/USRDIR/EBOOT.elf`
  - SHA-256: `71735b56261f58d5bb38c71e44fb51191d5a8356b4c2affc75cc71e6ebb639ab`
  - size: 8,911,640 bytes, ELF64 MSB PPC64 EXEC, entry OPD `0x85C018` -> code
    `0x10230`, TOC `0x871408`; 2 PT_LOAD segments:
    - RX `0x10000..0x845F60` (file 0x0..0x835F60)
    - RW `0x850000..0x88B690` file-backed, BSS to `0x969720`
  - OPD descriptors: 6,784; firmware imports: 401 across 34 libraries;
    `.lib.stub` trampolines: 401 x 0x20 at `0x742C14..0x745E34`
    (first stub `0x742C14`, last stub start `0x745E14`, end `0x745E34`).

## IMPORTANT: disc revision mismatch (BCES00611 v01.25 vs BCES00141 v02.00)

The local disc dump is **not** the binary the port was written against:

| | Upstream docs / `relift*.sh` constants | This disc (`lbp1disc/`) |
|---|---|---|
| TITLE_ID | BCES00141 (README / PROJECT.md) | **BCES00611** |
| APP_VER / VERSION | v02.00 | **01.25 / 01.01** |
| PS3_SYSTEM_VER | - | **03.1500** |
| Import stubs (`.lib.stub`) | 307 | **401** (34 libs) |
| `.lib.stub` range | `0x83D1C4 + 307*0x20 = 0x83F824` | `0x742C14 + 401*0x20 = 0x745E34` |
| `relift.sh` `CODE_END` | `0x83F824` | must be `0x745E34` |
| WWS policy blob VA | `0x8C1D00`, 11,520 B | **not file-backed** (inside BSS `0x88B700..0x969720`) |
| Raw voice job VA | `0x91D380`, 175,744 B | **not file-backed** (inside BSS) |
| `data.sdat` flags/layout | code assumed no `0x20` metadata flag | `0x0100003C` (SDATA + 0x20 metadata layout) |
| WWS job modules | README says 43 | **46** unique modules extracted |

This affects any other hard-coded address in the port (e.g. probe addresses or
FMOD/Bink/policy locations). Nothing in `LittleBigRecomp/src/port` or
`CMakeLists.txt` had revision-specific literals (grep checked); `relift.sh` and
`relift_spu.sh` did, and were made data-driven in `patches/littlebigrecomp-win.patch`.

## Lift run 1 - unmodified scripts (baseline, fails)

Ran `LittleBigRecomp/tools/relift.sh` as-is in `lbp1:tools` against the lbp
snapshot, 3m18s:
- PPU: with `CODE_END=0x83F824` the lifter lifted **40,189 functions / 49 chunks**
  (656 MB apparent; 1.3 GB on disk). 4,153 of those start above the real end of
  `.text` (`>= 0x745E34`, in `.rodata`/embedded data); warning
  `func_0083F740 has no continuation at 0x0083F7FC; emitting halt`.
- SPU: 23 embedded SPU images extracted and lifted (5,693 functions); then
  `relift_spu.sh` aborted with
  `FileNotFoundError: analysis/pm_wws.bin` because VA `0x8C1D00` is not in any
  file-backed PT_LOAD range of this EBOOT. The rest (jobmods, raw voice job)
  never ran.
- Manual run of `extract_jobmods.py` on the unmodified script:
  `data.sdat: decrypt failed / not SDATA` (it rejects flags bit `0x20`); 0 modules.

## Lift run 2 - data-driven scripts (used for the build)

Changes (kept in `patches/littlebigrecomp-win.patch` / `patches/ps3recomp-lbp-win.patch`):
- `relift.sh`: compute `CODE_END` as `max(import stub) + 0x20` from
  `analysis/imports.json`; allow `LBP_CODE_END` and `LBP_CHUNKS` override;
  print the derived value. For this EBOOT: `401 stubs -> CODE_END=0x00745E34`.
- `relift_spu.sh`: policy blob address/length/LS (`LBP_PM_WWS_VA`,
  `LBP_PM_WWS_LEN`, `LBP_PM_WWS_LS`) and raw job list (`LBP_VOICE_JOBS`) are
  env-overridable, defaults remain the 00141 values; a blob not in a file-backed
  PT_LOAD range is skipped with an explicit WARNING (does not abort the lift);
  jobmods lift guarded when 0 modules.
- `ps3recomp/tools/extract_jobmods.py`: accept EDAT_FLAG_0x20 block layout
  (`0x100 + bn*(0x20+block_size) + 0x20`), matching the runtime's
  `runtime/ppu/sdata_decrypt.h` (was already supporting Twisted Metal's
  `0x0100003C`); LBP's data.sdat is the same flags value.

Run 2 result (`lbp1:tools`, `--cpus=4`), wall time **2m10.7s**, exit 0:

PPU:
- OPD descriptors: 6,784; `find_functions.py`: 22,015 candidates.
- `ppu_lifter.py`: "Lifting 22,308 functions..." (401 HLE stubs trimmed,
  403 jump-table dispatchers / 3,679 case targets / +278 case funcs, boundary
  recovery 72 splits, 5 mid-function passes adding 10,904 tail-entry wrappers).
- **33,212 functions lifted** into 49 source chunks (`ppu_recomp_000..047` +
  `ppu_recomp_table.cpp`), 653 MB on disk.
- No lifter "no continuation"/halt warnings with the correct `CODE_END`.
- `src/gen/ppu_hle_nids.cpp`: 1,196 NID handlers from 93 modules (~156 KB).

SPU:
- 23 embedded SPU ELF images extracted (480,156 bytes total, addresses
  `0x78EC00..0x830B00`), **5,693 functions lifted** (`spu_workloads.c`,
  23 images registered, image ids 1..23).
- 2 unsupported instructions in the SPU images: 31 `.word` in
  `spu_0000_at_0078EC00`, 1 `.word` in `spu_0003_at_007D8580` (data/padding
  inside reported text; both images still lifted, 0 unsupported in jobmods).
- WWS job modules from `data.sdat`: decrypted 940,578 bytes (`FSHb`),
  **46 unique modules**, 18,273 functions, **0 unsupported instructions**,
  registered as image ids 200..245 (`jobmods_register.c`,
  `jobmods/jobmods_manifest.json`).
- WWS policy module (`pm_wws`) and raw voice-codec job (`job_91D380`): **NOT
  lifted** - their 00141 addresses are in zero-initialised BSS here. Script
  warnings:
  - `relift_spu: WARNING: policy module VA 0x8C1D00 (11520 bytes) is not in any file-backed PT_LOAD range of this EBOOT`
  - `relift_spu: WARNING: raw job VA 0x91D380 (175744 bytes) is not in any file-backed PT_LOAD range of this EBOOT`
  - `relift_spu: WARNING: skipped unlifted SPU binary/binaries: pm_wws; job_91D380;`
  They can only run through the SPU interpreter (`SPU_INTERP_UNLIFTED=1`) if
  the game supplies them at runtime; if the game expects pre-lifted policy
  dispatch, SPURS/jobs may stall. This is the main functional risk of building
  this disc revision.

Output sizes (lift run 2): `src/recomp` 653 MB, `src/gen` 156 KB,
`src/spu_gen` 23 MB (72 generated `.c` files), `analysis/` 3.1 MB.

## Extra inputs / dependencies for `relift_spu.sh`

- Needs only: `game/EBOOT.elf`, `disc/PS3_GAME/USRDIR/data.sdat`, the ps3recomp
  snapshot `tools/`, and `LittleBigRecomp/tools/`. No firmware, no `dev_flash`,
  no extracted SPU images, no rebase tools, no `--input` workload images.
- `data.sdat` is required for the WWS job-module lift; `patch.sdat` is optional
  (absent on this disc, prints MISSING, harmless).
- The old script silently depended on the 00141 `EBOOT.elf` layout (policy and
  voice blob file offsets); on BCES00611 those inputs do not exist in the ELF
  file. To lift them for BCES00611 one needs either the matching 00141 disc or
  a dynamic memory dump (e.g. from the RPCS3 oracle) to find their actual
  source/offsets.

## Tooling used

`lbp1:tools` for lifting (Python venv from ps3recomp requirements + Crypto),
`lbp1:win-builder` for the Windows build (xwin + clang-cl, Ninja, ccache).
No game data was written outside `.tmp/nssub-lbpwin-1/`; the EBOOT was read
read-only from `lbp1disc/` and linked lifted code stays local/git-ignored.
