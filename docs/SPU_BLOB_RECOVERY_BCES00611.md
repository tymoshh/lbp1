# Recovery of the BCES00611 `pm_wws` policy module and raw voice job

Work dir: `.tmp/nssub-pmwws-1/` (all game-derived blobs stay local there; this
report gives hashes only).  Inputs were read read-only from `lbp1disc/` and from
the existing scratch tree `.tmp/nssub-lbpwin-1/` (ps3recomp lbp snapshot
`ps3recomp-lbp` / patched `ps3recomp-lbp-win`; lifted `lbc-win/`).

Disc: **BCES00611 v01.25**
`lbp1disc/PS3_GAME/USRDIR/EBOOT.elf`
SHA-256 `71735b56261f58d5bb38c71e44fb51191d5a8356b4c2affc75cc71e6ebb639ab`.

## Result in one paragraph

Both missing raw SPU blobs are **identified with high confidence (static
multi-signal: game data references, exact sizes/LS bases, SPU lift) inside the
BCES00611 EBOOT** at different guest EAs than the BCES00141 values assumed by
the port — pending RPCS3/dynamic oracle confirmation:

| blob | guest VA | file offset | length | LS base | SHA-256 |
|---|---:|---:|---:|---:|---|
| WWS policy module `pm_wws` | `0x00842F80` | `0x00832F80` | 11,520 B (`0x2D00`) | `0xA00` | `78994732a196adfebea9c3176499762e5073c46863331ccd993f214d68913941` |
| raw voice SPURS job (`JOBCRT Ver13`) | `0x007B8180` | `0x007A8180` | 190,752 B (`0x2E920`) | `0` | `65b7633844bced444648211c5b96ae4d089e6603611409ba35f688ddf6dda4a1` |

The earlier "not file-backed (BSS)" conclusion came from testing the BCES00141
addresses (`0x8C1D00`, `0x91D380`), which are indeed inside BSS on this disc.
The blobs themselves are present in the EBOOT's R-X PT_LOAD (`0x10000..0x845F60`),
just at the revision's real EAs.  Phase 2 (ps3recomp HLE dump knob / RPCS3) is
therefore not needed.

Extra per-blob fingerprints (runtime FNV-1a-64 with the custom offset basis
`1469598103934665603`, same as `spu_workload.c`):

- `pm_wws`: `0x1755B9CC1F95E680`
- `voice_job`: `0x080AFC0306F87CE0`

Recovered copies (game-derived; never commit):
`.tmp/nssub-pmwws-1/blobs/pm_wws.bin`,
`.tmp/nssub-pmwws-1/blobs/voice_job.bin`,
`.tmp/nssub-pmwws-1/blobs/recovered_spu_blobs.json`.

## Evidence chain

### `pm_wws` = VA `0x842F80`, 11,520 bytes

The EBOOT has two module TOCs (`0x871408`, used by 3,686 OPDs, and `0x881210`,
used by 3,098 OPDs).  The workload setup path is in the second TOC:

- `func_003845E8` (HLE/OPD entry, TOC `0x881210`) loops over workload ids
  (14 iterations) and calls internal wrapper `func_004D0AB0` at
  `0x384818`/`0x384910`.
- `func_004D0AB0` (disassembly `0x4D0AB0..0x4D0DEC`, called with
  `r2=0x881210`) calls:
  - `0x50AD50` = `lwz r3,-0x105C(r2)` -> `*(0x8801B4)` = **`0x00842F80`**
    (passed as `pm` in `r6`),
  - `0x50AD58` = `lwz r3,-0x1058(r2)`; `addi r3,r3,0x7F; rlwinm` ->
    `align128(*(0x8801B8))` = `align128(0x2CF8)` = **`0x2D00` = 11,520**
    (passed as `sizePm` in `r7`),
  - then calls import stub `0x745414` = `_cellSpursWorkloadAttributeInitialize`
    (NID `0xEFEB2679`) with `r3=attr`, `r4=1` (revision), `r5=0x310000`
    (sdk version), `r6=pm_ea=0x842F80`, `r7=size=0x2D00`, and `r8=data`.
  - before `cellSpursAddWorkloadWithAttribute` (`0x7453B4`) it passes the
    workload name `*(TOC-0x1B90)` = `0x794FA0` = `"Wws_Job"`.
- `0x842F80 + 0x2D00 = 0x845C80 < 0x845F60` (end of the R-X PT_LOAD), so the
  whole blob is file-backed at file offset `0x832F80`.

Structural confirmation:

- The blob begins with the 4 SPU `ila` words that this title's raw SPU images
  use (`42de1402 42caa282 432aa902 42c11982 ...`); it is not an ELF.
- `find_spu_functions.py --raw --base 0xA00` finds 187 functions over
  `0xA00..0x3700`; `spu_lifter.py` lifts **187 functions with 0 unsupported
  instructions**.
- Lifted code reads LS `0x14B0` (`lqa`/`stqa`) and the SPURS kernel context
  area at `0x1C0` / `0x1D0` / `0x1E0`, matching the fork's own
  `runtime/spu/spurs_policy.c` notes about the WWS job-manager PM (queue-line
  cache at LS `0x14B0`; kernel context fields `0x1C0/0x1D0/0x1D8/0x1DC/0x1E0`).
- The aligned size `0x2D00` is exactly the BCES00141 `pm_wws` length 11,520 B
  documented in `LittleBigRecomp/README.md` / `relift_spu.sh`; the raw size
  field is `0x2CF8` (11448), with `align128` applied by the game's wrapper.
- The fork docs (`SPURS_SCHEDULING.md`, `SPU_CONTEXT_REGISTRIES.md`,
  `FIRMWARE_LLE.md`, `instrument_policy.py`) describe the general SPURS
  kernel/taskset policy and firmware LLE, not a fingerprint for this title's
  PM; the decisive identification is the game's own pointer/size/name call path
  above plus the successful lift.

### voice job = VA `0x7B8180`, 190,752 bytes

- A `JOBCRT Ver13` banner is at VA `0x7B81B0` (file offset `0x7A81B0`); the
  raw SA job image starts `0x30` bytes earlier at VA `0x7B8180` (4 SPU `ila`
  prologue + 0x10 bytes `A5` padding before the banner).
- `.data` at VA `0x880080..0x88009C` is the SPEEx descriptor:
  `"SPEEXThread"` @ `0x880080`, **job binary EA `0x7B8180` @ `0x880084`**,
  **size `0x2E920` @ `0x880088`**, function pointer `0x504424` @ `0x88008C`,
  LS pattern/table `0x751888` @ `0x880090`, `"SPEEXJobChain"` @ `0x880094`.
- `func_00504328` (TOC `0x881210`) reads `*(TOC-0x118C)` = `0x7B8180` and
  `*(TOC-0x1180)` = `0x751888`, builds a `CellSpursJobHeader` at offset
  `+0x680`: `EA_BINARY` (u64) = `0x7B8180`, `SIZE_BINARY` (be u16) =
  `(0x2E920+0xF)>>4` = `0x2E92`, and calls
  `_cellSpursJobChainAttributeInitialize`/`CreateJobChainWithAttribute`
  (`0x745634` / `0x745614`).
- The `CellSpursJobHeader` size rule in `runtime/spu/spurs_job.c` /
  `cellSpurs.c` (`size_bin = SIZE_BINARY << 4`) gives exactly `0x2E920` =
  190,752 bytes.
- Blob content: `JOBCRT Ver13` at +0x30; header sizes `0x2E8E0` and `0x23DA0`
  at +0x3C/+0x40; `cellSpursJobMain2` at +0x20F00; `speex` at +0x21218;
  `%SPURS JOB INFO%` near the tail (+0x2E8F0).
- Lifting at base 0 with `--raw --return-entries`: 1974 function seeds ->
  **2480 functions lifted**; **404 `.word` unsupported** entries are data /
  padding / embedded strings inside the job image (e.g. `A5A5A5A5`, `"JOBCRT"`,
  string tables), not policy code.  The raw job loads at LS 0 and is separate
  from the 23 SPU ELFs and the 46 WWS job modules.

Revision note: BCES00141 documented this as a 175,744 B (`0x2AE80`) raw job at
`0x91D380`; BCES00611's job is 190,752 B (`0x2E920`) at `0x7B8180`.  Same role
(SPEEX voice codec `cellSpursJobMain2` job chain), different layout/version.

## Phase 1 inventory

### 1. Embedded SPU ELFs in EBOOT (23)

All 23 SPU ELFs (ELF32 BE, `e_machine=0x17`) are inside the EBOOT R-X
PT_LOAD; `spu_ident.py` on the stripped retail EBOOT finds 0 named images (no
`_binary_` symbols), so the `.note.spu_name` sections were parsed directly and
`spu_ident.spu_elf_layout` / `classify` used for layout/category.  Summary:
1 Bink (`binkspu.elf`), 1 FMOD DSP, 1 voice-input DSP
(`All/VoipInputSpuDsp.elf` — note: this is an SPU ELF, not the raw voice job),
2 FMOD Ex SPURS programs, 2 FMOD codec modules, 14 FMOD DSP plugins, 2 FMOD
MPEG codec modules.  None has size 11,520 B or is the raw `pm_wws`/voice job.

| file (EBOOT offset) | size B | entry LS | .text LS | .note.spu_name | role (manual + spu_ident) | SHA-256 |
|---|---:|---:|---|---|---|---|
| spu_0000_at_0078EC00.elf (0x78EC00) | 103804 | 0x3050 | 0x3040..0x137B8 | `binkspu.elf` | Bink video SPU decoder [Bink video/hle] | 397e4b0284f0a1b3792448e8f8a50112a7aaf0558d4dac2325c150421df8e92b |
| spu_0001_at_007D6B00.elf (0x7D6B00) | 2196 | 0x0090 | 0x90..0x5A0 | `All/FmodSpuDsp.elf` | FMOD DSP SPU program [FMOD audio/hle] | fce0f56d6ca191e8296642733cec2bf4324692e01487e9d1c9f21d066802224d |
| spu_0002_at_007D7400.elf (0x7D7400) | 4468 | 0x0090 | 0x90..0xD88 | `All/VoipInputSpuDsp.elf` | Voice input DSP (SPU ELF) [custom/lift] | b7212d2710c72c6c0f556e67a9bb67903dcbd907e30f461fd568a4bfeb571704 |
| spu_0003_at_007D8580.elf (0x7D8580) | 115356 | 0x3070 | 0x3060..0x1A728 | `PS3_SPURS_Release/fmodex_spurs.e` | FMOD Ex SPURS mixer [FMOD audio/hle] | db51da5e3d9d50f677e310885aa77b43c96653d683965f38d62dc387b65b592c |
| spu_0004_at_007F4880.elf (0x7F4880) | 87532 | 0x3070 | 0x3060..0x13DC8 | `PS3_SPURS_Release_Decode/fmodex_` | FMOD Ex SPURS decoder [FMOD audio/hle] | 25d7bde65b142c8a9ac6c35b60c5a4ad42a432bea2cc495722a8adeb7e16f26e |
| spu_0005_at_00809E80.elf (0x809E80) | 28128 | 0x1190 | 0x140..0x6230 | `PS3_codec_adpcm_Release/fmod_cod` | FMOD ADPCM codec [ADPCM codec/hle] | fff83da08c55e1de5fe7fb5040e7aaaa6fa02ae5fd81d10862bf44f9c83ad576 |
| spu_0006_at_00810C80.elf (0x810C80) | 13068 | 0x0248 | 0x140..0x28D8 | `PS3_codec_raw_Release/fmod_codec` | FMOD raw codec [FMOD audio/hle] | bc3fc728ab425548e00e33f64161679c8a384ed60cfcdea165dab6966b1d9986 |
| spu_0007_at_00814000.elf (0x814000) | 12100 | 0x00C8 | 0x90..0x2A38 | `PS3_dsp_chorus_Release/fmod_dsp_` | FMOD DSP plugin: chorus [FMOD audio/hle] | ffe0cb39a46fb08fbe819c16b405cca74b828b54254b0e254dfb0ef7f038411d |
| spu_0008_at_00816F80.elf (0x816F80) | 3216 | 0x00C8 | 0x90..0x7B0 | `PS3_dsp_compressor_Release/fmod_` | FMOD DSP plugin: compressor [FMOD audio/hle] | 883d2bf2f815d2e268f478fc88c596d9df55d2b6591012c9a2cc687db2cb65ac |
| spu_0009_at_00817C80.elf (0x817C80) | 2960 | 0x00C8 | 0x90..0x6D0 | `PS3_dsp_distortion_Release/fmod_` | FMOD DSP plugin: distortion [FMOD audio/hle] | 57458ee84f1ab3bba7bcd144a9db0584161d001a1315694b70bee4e12db1a03b |
| spu_0010_at_00818880.elf (0x818880) | 6212 | 0x00C8 | 0x90..0x12D8 | `PS3_dsp_echo_Release/fmod_dsp_ec` | FMOD DSP plugin: echo [FMOD audio/hle] | 80c0fa03f394b2f01fb80e1d5a831cfc418d5d54baff5832336b4d454210151b |
| spu_0011_at_0081A100.elf (0x81A100) | 3088 | 0x00C8 | 0x90..0x708 | `PS3_dsp_flange_Release/fmod_dsp_` | FMOD DSP plugin: flange [FMOD audio/hle] | d4867668184980f4cae02a18b3f9c3d820d7a875e8759345a3e7ac55c45b2c42 |
| spu_0012_at_0081AD80.elf (0x81AD80) | 7116 | 0x00C8 | 0x90..0x1668 | `PS3_dsp_highpass_Release/fmod_ds` | FMOD DSP plugin: highpass [FMOD audio/hle] | 2a411d17649aa0c5cb9602d19247a4e4d5c1b4b9921c14a52ede60a65ad8d7a4 |
| spu_0013_at_0081C980.elf (0x81C980) | 6220 | 0x00C8 | 0x90..0x12F8 | `PS3_dsp_lowpass2_Release/fmod_ds` | FMOD DSP plugin: lowpass2 [FMOD audio/hle] | 1cb80f2aa1ddc364b07629ea20d1c30239f28c9ee5ad8906358c8de5f182d232 |
| spu_0014_at_0081E200.elf (0x81E200) | 9948 | 0x00C8 | 0x90..0x21D0 | `PS3_dsp_lowpass_Release/fmod_dsp` | FMOD DSP plugin: lowpass [FMOD audio/hle] | 8482ac8e03f63cba88f2bea4db0f8baa43d2c154a5cfe529c2142ff05140d815 |
| spu_0015_at_00820900.elf (0x820900) | 5544 | 0x00C8 | 0x90..0xF98 | `PS3_dsp_lowpass_simple_Release/f` | FMOD DSP plugin: lowpass_simple [custom/lift] | f1a24f4376ee87f523be177deeb762b0f79c68aa9305846163f2ee72abd25b1f |
| spu_0016_at_00821F00.elf (0x821F00) | 2448 | 0x00C8 | 0x90..0x4A0 | `PS3_dsp_normalize_Release/fmod_d` | FMOD DSP plugin: normalize [FMOD audio/hle] | c89f15a8054f8e0c8a413ca9463741807e58dc03b6107d73798d2f7b08df96de |
| spu_0017_at_00822900.elf (0x822900) | 2972 | 0x00C8 | 0x90..0x7F8 | `PS3_dsp_oscillator_Release/fmod_` | FMOD DSP plugin: oscillator [FMOD audio/hle] | cde9d14fe39c13794eab78bf3c07acb8c5fb1a818b3a231cef8429f8e25dcb69 |
| spu_0018_at_00823500.elf (0x823500) | 6092 | 0x00C8 | 0x90..0x12B8 | `PS3_dsp_parameq_Release/fmod_dsp` | FMOD DSP plugin: parameq [FMOD audio/hle] | 6038287854f532384920742f586c99cd0e439000ecd3705c0e45f1a5dea38e65 |
| spu_0019_at_00824D00.elf (0x824D00) | 14736 | 0x00C8 | 0x90..0x3480 | `PS3_dsp_pitchshift_Release/fmod_` | FMOD DSP plugin: pitchshift [FMOD audio/hle] | 967ef439dc6cfb829f1e5be494adfb73fca61cda4bb909a9bd3c88e5d8afc787 |
| spu_0020_at_00828700.elf (0x828700) | 17136 | 0x3C78 | 0x90..0x3DB0 | `PS3_dsp_sfxreverb_Release/fmod_d` | FMOD DSP plugin: sfxreverb [FMOD audio/hle] | 0593d28c6fd8fa97b256c6275737dc6c15e5edd8960678ef35d7d92eb7b247a9 |
| spu_0021_at_0082CA00.elf (0x82CA00) | 16568 | 0x0178 | 0xC0..0x3B50 | `PS3_codec_mpeg_functions_Release` | FMOD MPEG codec functions [custom/lift] | 8a31c902f49da77d32c8fae18d0abdbdfccb58a48ac2ea319d4443547015872f |
| spu_0022_at_00830B00.elf (0x830B00) | 9248 | 0x0178 | 0xC0..0x1DF0 | `PS3_codec_mpeg_init_Release/fmod` | FMOD MPEG codec init [FMOD audio/hle] | e4e808b2e003d4746c5f05c96188962faa16683ccd1d2a3ad01f4214e94acd0c |

### 2. WWS job modules decrypted from `data.sdat` (46)

`data.sdat` (`flags=0x0100003C`, 16 KiB blocks, 0x20 metadata layout) decrypts
to 940,578 bytes (`FSHb`); the existing patched
`ps3recomp/tools/extract_jobmods.py` (`meta_0x20` layout) extracts **46 unique
modules**.  Every one validates as a WWS job module: `b[0]` is `0x42/0x43`
(4 `ila` header), `b[0x20:0x24] == C0DEC0DE`, and has an entry offset +
`imageSize`.  They all lift at LS `0x4000` with `lift_jobmods.py`:
**46 modules, 0 unsupported instructions**; `spu_ident` classifies all as
`custom/lift` (no middleware names/symbols; this is expected for these raw
modules).

None of the 46 is `pm_wws` or the voice job: no `C0DEC0DE` module is 11,520 B
or enters at LS `0xA00`, none carries a `JOBCRT`/`cellSpursJobMain2`/SPEEX
signature, and the 46 modules all use the LS `0x4000` job-code overlay model
(see manifest `src/spu_gen/jobmods/jobmods_manifest.json`).  Their raw images
are 528 B–52,368 B and entries LS `0x40A8..0x10798`.  The `pm_wws`/voice blobs
therefore are not among the 46 job modules.

**46 vs 43 documented (which 3 are extra?)**: the README's "43 job modules" is
for BCES00141 v02.00; no BCES00141 `data.sdat`/module-hash baseline is present
in this repo, so an exact set difference cannot be proven from what is
available.  Observation: **43 of the 46 modules have stored length exactly
`imageSize - 32`, while 3 have a stored payload shorter than the header's
`imageSize - 32`**:

| module | stored size | header `imageSize - 32` | short by |
|---|---:|---:|---:|
| `jobmod_77d9ac1c3647_e1EE8` | 8,336 | 8,576 | 240 B |
| `jobmod_c1ecf087d744_e5410` | 22,288 | 22,672 | 384 B |
| `jobmod_d1a745420d4f_e48B8` | 19,216 | 19,280 | 64 B |

Each is a single FSHb zlib stream; the next stream is another module, so this
is the archive's actual stored payload, not a truncation bug in
`extract_jobmods.py`.  Whether these three are the revision-added extras is
*n*ot established (could be archive/BSS-tail differences); they are definitely
ordinary WWS job modules, not `pm_wws`/voice.  See open questions.

| module (jobmod_<sha1[:12]>_e<entry>) | size B | entryOff | entry LS | imageSize | SHA-256 | header check |
|---|---:|---:|---:|---:|---|---|
| jobmod_00c5a2418fc0_e5E58 | 27664 | 0x5E58 | 0x9E58 | 0x6C30 | 8db4976d89b8abe9aac43a9657be61205dc22c49161f15e9c472e3a94807b27b | C0DEC0DE; ok |
| jobmod_0358a7b79a1b_e0D08 | 3984 | 0x0D08 | 0x4D08 | 0xFB0 | 95c7acf0b0e779e52b61cc56fd697d9a2d1abad4fa24d42f8031f7d590832b61 | C0DEC0DE; ok |
| jobmod_0973140b5612_e3130 | 13328 | 0x3130 | 0x7130 | 0x3430 | a74110079c5f51b5256d523496922fc6106a6c0e709099a06376234f8f77b216 | C0DEC0DE; ok |
| jobmod_09fb29b617f7_e0788 | 41872 | 0x0788 | 0x4788 | 0xA3B0 | 5a5ec4ff5becea9eb3d28741ca0b2b4bec60881c7d3a714b450b4193d5f26937 | C0DEC0DE; ok |
| jobmod_0f0535d09af6_e0720 | 2320 | 0x0720 | 0x4720 | 0x930 | 057f53fa80ef3bd7127e0221aef1f8c9c00eeb989b6008b29f356aa5d17c7654 | C0DEC0DE; ok |
| jobmod_13fb4d0f4e4d_e01F0 | 912 | 0x01F0 | 0x41F0 | 0x3B0 | 7e00c234f41ac87272b61e3a9fed4b575581a4fd0d00e96039623707684f041d | C0DEC0DE; ok |
| jobmod_148b74e8b5d8_e1560 | 6032 | 0x1560 | 0x5560 | 0x17B0 | b94c08abba3b42f742b307428793f38f8a0b2553028040b0c4e826027f53dc4b | C0DEC0DE; ok |
| jobmod_159df675c57f_e88A0 | 35472 | 0x88A0 | 0xC8A0 | 0x8AB0 | 8dd44101712af33a9b336e7bad16cb1e3e5b403646c0ac81585f848d409131f2 | C0DEC0DE; ok |
| jobmod_15ab327a226e_e3650 | 14352 | 0x3650 | 0x7650 | 0x3830 | 07d810568022f8685184ec52b1d2dbeba3d5277c31e4b3b8f61fac88b24735e0 | C0DEC0DE; ok |
| jobmod_1c87b364b22e_e3228 | 13584 | 0x3228 | 0x7228 | 0x3530 | e5c885a3bb89dfb2383e7ba02bcf288e809aeafa650cb4badba4410134e56583 | C0DEC0DE; ok |
| jobmod_1ee5fb543461_e1018 | 4624 | 0x1018 | 0x5018 | 0x1230 | d286585af8ac2cd9470b254193831e592d5b7c642518314d694f30ca1d0b3cb1 | C0DEC0DE; ok |
| jobmod_1ffdab105708_e2980 | 12688 | 0x2980 | 0x6980 | 0x31B0 | aa33692ab44c80c0d6899da5a4e7a6412d31a2927252c6686476561a7af14326 | C0DEC0DE; ok |
| jobmod_222e6e41af75_e3630 | 14352 | 0x3630 | 0x7630 | 0x3830 | 52acb5d982b0ed4db3244d33856cebb23f6e8f42c7f4457fdff48169f49bca15 | C0DEC0DE; ok |
| jobmod_2c78404ee007_e06D0 | 2320 | 0x06D0 | 0x46D0 | 0x930 | 9a3ab7c865f4005f4d9bdb5bebf4850823123f7291571c20daf0bceab97efb83 | C0DEC0DE; ok |
| jobmod_2ee8b21ff5d3_e0CE0 | 4112 | 0x0CE0 | 0x4CE0 | 0x1030 | 285247ffdddbefd61de8671cfd27ca5d7aeacb274f4c11fe8832ba887dc978d5 | C0DEC0DE; ok |
| jobmod_31530e5c5e05_e49F0 | 19728 | 0x49F0 | 0x89F0 | 0x4D30 | 49ed00536633f689251d21596827469d71c9bccc8b227884f6ca10328c1e5a17 | C0DEC0DE; ok |
| jobmod_37be2f2db93b_e4C30 | 20112 | 0x4C30 | 0x8C30 | 0x4EB0 | bd400ca7815f5f61aa65ba13f1115fb39447832cd845dba15d649bf56069366b | C0DEC0DE; ok |
| jobmod_38e4a0ad39f1_e01E8 | 1168 | 0x01E8 | 0x41E8 | 0x4B0 | d52018df9fea68bf5577be6cb212dc76437d85e99373283a28decac631e123cf | C0DEC0DE; ok |
| jobmod_44291ae44099_e4690 | 18832 | 0x4690 | 0x8690 | 0x49B0 | e7124afabcd6a8520e55bf4c71de1aea452788a8416103b628fbcceebf969994 | C0DEC0DE; ok |
| jobmod_4548ac18a8cb_e1618 | 6032 | 0x1618 | 0x5618 | 0x17B0 | 5e45563f2c69d7e8f970d4978d77a30710cbaad265a953069cc2f5e59d04e34c | C0DEC0DE; ok |
| jobmod_4cb63a5d5a10_e3868 | 14992 | 0x3868 | 0x7868 | 0x3AB0 | 1778cc79e8b48c77f831280847dc99ab0d0ca1086d89a591bfcf607c3143fffd | C0DEC0DE; ok |
| jobmod_59828816d8ae_e0A20 | 3088 | 0x0A20 | 0x4A20 | 0xC30 | 99045f9b056b7a066745f9ca7697f2acf4774d41624d5fc220dc316e9d01e8aa | C0DEC0DE; ok |
| jobmod_5b00f5f264dd_e0338 | 1296 | 0x0338 | 0x4338 | 0x530 | 779b674b8d399d85f84647eba1df7c0af922a5084fd1fdbc387b78962a82024d | C0DEC0DE; ok |
| jobmod_77d9ac1c3647_e1EE8 | 8336 | 0x1EE8 | 0x5EE8 | 0x21A0 | d62c989f47f20aea0b8be6afe2aed57124eaacb6f52b52244f3894d36fcf2503 | C0DEC0DE; short by 240 B |
| jobmod_7ebd374e0941_e10A0 | 5008 | 0x10A0 | 0x50A0 | 0x13B0 | b1d8a204336f40cf57ff4ef2163229bf06bb6db78a1140a4269d39b6ca362d40 | C0DEC0DE; ok |
| jobmod_8c28b881dee1_e0760 | 2320 | 0x0760 | 0x4760 | 0x930 | 04885c879e79e30f1038bb2e51550a81e8ce70fdfa4c01f20416d12265265ad2 | C0DEC0DE; ok |
| jobmod_8cc65d2c2e80_e1280 | 5264 | 0x1280 | 0x5280 | 0x14B0 | a19da6b64db55a75c49cba07844769a28f52c3edb25314c0bd7e2f159779c3a7 | C0DEC0DE; ok |
| jobmod_94753e1d1e46_e7D70 | 33168 | 0x7D70 | 0xBD70 | 0x81B0 | 3ec5ad026b325332d521f13bd7c92c4c2876d2fb0d00d63b2d1e9ef032d0c96f | C0DEC0DE; ok |
| jobmod_9caf4daee78d_e1458 | 5648 | 0x1458 | 0x5458 | 0x1630 | 3bfcaf5eaca1e126c2cb08977d5c3f62149fb6a2a103a4c57bbee81ebf138767 | C0DEC0DE; ok |
| jobmod_a091e6316980_eC798 | 52368 | 0xC798 | 0x10798 | 0xCCB0 | 44443fc9d6798520d8c8cc003020250ec8cd3ccc82a63fc797a918484d10ced9 | C0DEC0DE; ok |
| jobmod_a0bf522fb44f_e1018 | 4880 | 0x1018 | 0x5018 | 0x1330 | 0047c51a9b32bae43ae5d79ca64a2892064fbdd2ae08610802d7d811c8512538 | C0DEC0DE; ok |
| jobmod_a1e22f1901f6_e01A0 | 784 | 0x01A0 | 0x41A0 | 0x330 | 24e3421c1c830eab218444d5a3553945c4e16bf7e1897c01b5b3e92b2d25dd40 | C0DEC0DE; ok |
| jobmod_a74c7cf8d19c_e1F08 | 8720 | 0x1F08 | 0x5F08 | 0x2230 | b9094dfc0d9e743163a594eda6f122efe0c0d70d45be009f520fdc7c3afe24a0 | C0DEC0DE; ok |
| jobmod_ac5772666f15_e3048 | 13072 | 0x3048 | 0x7048 | 0x3330 | 487dbe23c4acbb3097ec62d80ff13701871adbb52c73e22157abaef45257a3d2 | C0DEC0DE; ok |
| jobmod_b7ea6cef3963_e01A0 | 784 | 0x01A0 | 0x41A0 | 0x330 | b189b7af092597f9ff20fa1e19625592d10d3654d29be9a0dfff5568b9b02d9f | C0DEC0DE; ok |
| jobmod_bb48cf93d51c_e1070 | 4752 | 0x1070 | 0x5070 | 0x12B0 | f93e591a7c57306a300964abeca61dac5c38c281c6b03f90f2ff0fdbbf473af5 | C0DEC0DE; ok |
| jobmod_bda3d0db86b1_e05C0 | 1936 | 0x05C0 | 0x45C0 | 0x7B0 | d2932d64d4e0aac648820de7581358802715fbbfcab2e54030b127247b371d3a | C0DEC0DE; ok |
| jobmod_c1ecf087d744_e5410 | 22288 | 0x5410 | 0x9410 | 0x58B0 | 3e9d40ed28d49053560f43a3cc3bdefc1b6261e43ec7ebf582ce3ab3de706bf6 | C0DEC0DE; short by 384 B |
| jobmod_c39421091453_e2428 | 11792 | 0x2428 | 0x6428 | 0x2E30 | 7c8d029995e3544cf83c24c9c57fcfb01a6b5bcb6ed48be7a2d3de314395f88f | C0DEC0DE; ok |
| jobmod_c4e5b96ec888_e1FF0 | 8720 | 0x1FF0 | 0x5FF0 | 0x2230 | 4ce5531945eba4626d5924b515cca499a8674f0a6456277795f98e1716660618 | C0DEC0DE; ok |
| jobmod_d1a745420d4f_e48B8 | 19216 | 0x48B8 | 0x88B8 | 0x4B70 | f740f6cf81d44531b7a2b8d5c5b0e7545b7d6bc404481dae976b5d5cccb7dfaa | C0DEC0DE; short by 64 B |
| jobmod_dc38ce1a1b82_e00A8 | 528 | 0x00A8 | 0x40A8 | 0x230 | 6c7624c0cd32d76174cb5dabde7365d431f6817018574bec7531539f7e10c38e | C0DEC0DE; ok |
| jobmod_e821e4a5471a_e0E80 | 4240 | 0x0E80 | 0x4E80 | 0x10B0 | b2dbd97529f336aa897b48eae0a7baf01357e13491b22b0eacd3b095b4b7dd74 | C0DEC0DE; ok |
| jobmod_ef09ccbb7171_e3528 | 14352 | 0x3528 | 0x7528 | 0x3830 | b04368e2326c524cc17b1edabbf8f41cc106e0e80602ecc631425b348134f12d | C0DEC0DE; ok |
| jobmod_ef33c6c99dc7_e0A40 | 39952 | 0x0A40 | 0x4A40 | 0x9C30 | 32dd0f776bcbf5ef3dc5f18efa67c145612cfd0f6b3806be38f9d22a7fe993c2 | C0DEC0DE; ok |
| jobmod_f7f42f0bd13a_e2AF8 | 13328 | 0x2AF8 | 0x6AF8 | 0x3430 | ed6e585e32aae1da9570318d5ecea2d59487af9315ab60afdb22f39c03e5842c | C0DEC0DE; ok |

### 3. Whole-EBOOT / other-disc-file scans

- Every PT_LOAD file byte of `EBOOT.elf` scanned for SPU ELF magic
  (`7f 45 4c 46`, `e_machine=0x17`): 23 hits (the 23 above), all in the R-X
  segment.  No SPU ELF hidden in the RW segment / BSS (BSS is zero in the file).
- All non-media disc files (`USRDIR/*`, `gamedata/**` excluding `.bik`/`.fsb`
  media; `output/blurayguids.map`, `data.sdat`, `EBOOT.BIN`) and the 347 MB
  `data.farc` were scanned: **0 additional SPU ELFs, 0 `JOBCRT` strings**.
  Only the EBOOT contains the raw `JOBCRT Ver13` voice job and the raw `pm_wws`
  code (the latter has no JOBCRT/ELF magic; it is identified by the game's
  pointer/size globals above).

## Scripts / wiring

### `tools/lbp_recover_spu_blobs.py` (new standalone CLI, stdlib only)

Recovers both blobs from any EBOOT and prints the existing `relift_spu.sh`
environment hooks, or writes them for inspection:

```sh
python3 tools/lbp_recover_spu_blobs.py --eboot game/EBOOT.elf --emit-relift-env
# -> LBP_PM_WWS_VA=0x00842F80
#    LBP_PM_WWS_LEN=11520
#    LBP_PM_WWS_LS=0xA00
#    LBP_VOICE_JOBS=0x007B8180:190752

eval "$(python3 tools/lbp_recover_spu_blobs.py --eboot game/EBOOT.elf --emit-relift-env)"

# optional: write game-derived blobs + JSON provenance manifest
python3 tools/lbp_recover_spu_blobs.py --eboot game/EBOOT.elf --out-dir blobs
```

Detection (no hard-coded addresses): scans the EBOOT's file-backed writable
data for a `(pm_ea, raw_size)` pair whose pointer lands in an R-X blob with
the 4-`ila` SPU prologue (aligned size `<= 0x4000`), and finds the voice job by
locating the `JOBCRT Ver` banner 0x30 bytes after an SPU prologue plus the
data `(job_ea, size)` reference.  Detection is fail-closed: if more than one
candidate ties at the top score (or the best voice candidate has score 0 / no
descriptor reference), it raises an `ambiguous ...` error carrying the
candidate count and asks for explicit `--pm-va/--pm-len` or
`--voice-va/--voice-len`; giving only one half of either pair is an argparse
error.  The manifest `source` records the path exactly as passed (`args.eboot`,
no `abspath`).  For this EBOOT it detects exactly one candidate for each and
yields the identical values/hashes above.

The already-patched `LittleBigRecomp/tools/relift_spu.sh` needs **no code
change** for these blobs: its existing `LBP_PM_WWS_VA/LEN/LS` and
`LBP_VOICE_JOBS` extraction path is file-backed-aware and extracts directly
from `game/EBOOT.elf`.  Verified end-to-end in a temp stage (see tests).

### `patches/relift-pmwws.patch`

Wiring patch for this repo's Windows lift entry point
`docker/scripts/container/dist-win.sh`: if any of the four `LBP_PM_WWS_*` /
`LBP_VOICE_JOBS` values is unset it invokes
`tools/lbp_recover_spu_blobs.py --eboot "$EBOOT" --emit-relift-env` (expected
repo-root location inside the container: `tools/lbp_recover_spu_blobs.py`,
mounted at `/work/tools/lbp_recover_spu_blobs.py`), validates that the tool
emitted exactly the four expected assignment lines, snapshots and restores
any caller-set variables (never clobbering them), exports the resolved values
for `relift_spu.sh`, and leaves the existing lift-info marker lines recording
the resolved values.  Tool failure / empty output / unexpected keys are fatal;
a missing tool is fatal on BCES00611 (`PARAM.SFO` contains `BCES00611`) because
the built-in BCES00141 defaults point into BSS, and prints a loud warning on
other titles.  If all four vars are pre-set the block is skipped entirely
(BCES00141 default path untouched).  (No change to `LittleBigRecomp/` or the
submodules is proposed; it is reference-only for this task.)

## Verification / test notes

All runs were inside `.tmp/nssub-pmwws-1/`; no real-tree writes, no submodule
edits, no game data committed.  Docker: `lbp1:tools` only (no RPCS3 run).

1. **Jobmod extraction/lift** (`lbp1:tools`, patched `extract_jobmods.py`):
   46 unique modules, `lift_jobmods.py`: 46 modules/0 unsupported; manifest in
   `work/relift-stage-spu/src/spu_gen/jobmods/jobmods_manifest.json`.
2. **PM lift**: `find_spu_functions.py --raw --base 0xA00` (187 funcs),
   `spu_lifter.py` -> 187 functions, **0 unsupported**; generated C references
   LS `0x14B0`, `0x1C0`, `0x1D0`, `0x1E0`, `0x1400`.
3. **Voice job lift**: `--raw --base 0 --return-entries` -> 2480 functions,
   404 `.word` unsupported (all from embedded data/strings/padding); 109 call
   targets.  `spu_jobs.c` registers `job_7B8180` image id 300; `pm_register.c`
   registers `pm_wws` image id 100 with FNV `0x1755B9CC1F95E680`.
4. **Full `relift_spu.sh` integration** in a temp stage (symlinks to the
   snapshot, `lbp1disc`, and `EBOOT.elf`; env from `--emit-relift-env`):
   - with the patched `ps3recomp-lbp-win` extract tool: data.sdat decrypted
     940,578 B / 46 modules; 46 jobmods lift with 0 unsupported; `pm_wws`
     lifted (187 funcs) and `job_7B8180` lifted (2480 funcs); no "skipped
     unlifted" PM/voice warnings.  (A first attempt against the unpatched
     snapshot failed jobmods extraction only because `extract_jobmods.py` there
     rejects the 0x20 flag; `pm_wws` and `job_7B8180` still lifted correctly.)
   - Log: `work/relift_spu_test2.log`.
5. **Detection CLI**: `tools/lbp_recover_spu_blobs.py` emits the expected
   env lines and writes `blobs/pm_wws.bin` (11,520 B) and
   `blobs/voice_job.bin` (190,752 B); hashes match the report values.
6. `patches/relift-pmwws.patch` passes `git apply --check` against the real
   `docker/scripts/container/dist-win.sh` (read-only) and applies cleanly to a
   copy of it.  Isolated tests of the patched detection block: all four
   caller-pre-set vars leave the built-in BCES00141 path untouched (tool not
   invoked); missing tool dies on BCES00611 `PARAM.SFO`; tool failure, empty
   output, unexpected keys and duplicate keys each die loudly; partial
   pre-set vars are restored after auto-detection.
7. Review fixes re-verified on this EBOOT: `detect_pm`/`detect_voice` still
   each yield exactly one candidate (`candidate_count=1`) with identical
   VA/len/hash (`pm_wws` 0x842F80 / 11520 / `789947...`; voice 0x7B8180 /
   190752 / `65b763...`); synthetic two-candidate input raises the
   `ambiguous ...` error with candidate count; half-specified `--pm-va` or
   `--voice-va` is an argparse error; `--json`/`--emit-relift-env` outputs
   contain no absolute home-directory path when given a relative `--eboot`, and the manifest
   stores `"source"` verbatim (`args.eboot`).

## Open questions / uncertainty

1. **The exact three "extra" job modules vs BCES00141's 43** cannot be proven
   without a BCES00141 `data.sdat`/jobmod hash list (not in this tree).  The
   three modules whose stored payload is shorter than header `imageSize - 32`
   are listed above; this is an observation, not proof they are the revision
   addition.
2. **404 `.word` in the raw voice job lift**: the job image is a raw CRT+Speex
   blob containing data/padding/string tables inside the lifted range; those
   words are not executable code, but if strict `0 unsupported` matters, a
   `--code-end`/data-boundary or `find_spu_functions` refinement may be needed.
   Not checked against BCES00141's voice-job lift (not available).
3. **`pm_wws` raw size vs aligned size**: the game's size global is `0x2CF8`
   (11,448), while `0x50AD58` aligns it to `0x2D00` (11,520).  We use the
   aligned size (the value passed to `cellSpursAddWorkloadWithAttribute` and
   the documented 00141 length); the last 72 bytes include only a few nonzero
   tail words/zeros.  If a future run needs exact uploaded bytes, confirm the
   kernel's PM load length (0x2D00) against RPCS3.
4. **No RPCS3 ground-truth run**: Phase 2 was conditional on static failure;
   both blobs were statically located and lifted, so RPCS3 was not booted (the
   `lbp1-rpcs3-config` volume had no `dev_flash` at the time).  A future oracle
   check could break at `cellSpursAddWorkloadWithAttribute` /
   `cellSpursCreateJobChainWithAttribute` and confirm pm EA `0x842F80`/size
   `0x2D00` and job EA `0x7B8180`/size `0x2E920`.
5. **00141 hash comparison**: no BCES00141 EBOOT was available, so the match
   to the upstream policy/voice blobs is structural/semantic (size, LS base,
   call path, name, SPURS context/queue-line references), not byte-equality.
6. The recovered blobs and lifted test output are game-derived and **must stay
   in `.tmp`**; only this report's hashes and the tool/patch are mergeable.

## Windows rebuild with recovered blobs (auto-detection path)

Repeated the Windows distribution build in `.tmp/nssub-pmwws-1/` from the real
in-repo scripts as the base, without touching the real tree or submodules:
copied `docker/scripts/container/dist-win.sh`, `docker/patches/*.patch`,
`docker/dist-win/*` and the fixed `tools/lbp_recover_spu_blobs.py` into
`buildroot/`, applied `patches/relift-pmwws.patch` to the staged
`dist-win.sh`, and mounted the real repo read-only at `/repo` for
`PS3RECOMP_SRC=/repo/ps3recomp` (`origin/lbp`, `d15591b4...`).  The expected
in-container tool location is **`tools/lbp_recover_spu_blobs.py`** (i.e.
`/work/tools/lbp_recover_spu_blobs.py`); the patched script finds and invokes
it when `LBP_PM_WWS_*` / `LBP_VOICE_JOBS` are unset.

Command shape (no `LBP_PM_WWS_*` / `LBP_VOICE_JOBS` passed — exercises the
auto-detect path end-to-end):

```sh
docker run --rm --init --security-opt label=disable --cpus 8 --memory 16g \
  --user "$(id -u):$(id -g)" \
  -v "$PWD/buildroot:/work" -v "$REPO:/repo:ro" \
  -v "$REPO/lbp1disc:/disc:ro" -v "$PWD/build-out:/out" \
  -v lbp1-ccache:/ccache -e HOME=/tmp -e CCACHE_DIR=/ccache \
  -e PS3_DISC=/disc -e LBP_OUT=/out -e LBP_WORK=/work \
  -e PS3RECOMP_SRC=/repo/ps3recomp -e LBP_PS3RECOMP_REF=origin/lbp \
  -e BUILD_JOBS=8 -w /work lbp1:win-builder \
  bash /work/docker/scripts/container/dist-win.sh
```

Result: exit 0, wall **596 s** (9m56s total; lift-info written at
`13:33:43Z`, build-info at `13:41:19Z` — ~2m20s lift + ~7m36s configure/build/
package).  Auto-detect log line (first line of `work/win_build.log`):

```
==> Auto-detected raw SPU blobs: pm=0x00842F80 len=11520 ls=0xA00 voice=0x007B8180:190752
```

Lift stats (`build-out/dist-win-work/lift.log`, `work/win_build.log`):

- PPU: **33,212 functions lifted** into 49 chunks, 401 HLE stubs, 1,196 NID
  handlers (93 modules).
- Embedded SPU ELFs: **23 images, 480,156 B, 5,693 functions** (same 2 `.word`
  data words as before: 31 in `spu_0000` + 1 in `spu_0003`).
- WWS job modules: 46 modules, 0 unsupported.
- `pm_wws`: 187 functions lifted, 0 unsupported (`src/spu_gen/pm_register.c`
  FNV `0x1755B9CC1F95E680`).
- voice job (`job_007B8180`): 2,480 functions lifted, 404 `.word` data/padding.
- **No `relift_spu: WARNING` / "skipped unlifted" lines in the lift log**.
  (Only `MISSING disc/PS3_GAME/USRDIR/patch.sdat`, expected for this disc.)
- Lift marker (`lifted/lift-info.txt`) records resolved values:
  `pm_wws_va=0x00842F80`, `pm_wws_len=11520`, `pm_wws_ls=0xA00`,
  `voice_jobs=0x007B8180:190752`.

Build/package result (copied to `.tmp/nssub-pmwws-1/dist/win/`):

| field | value |
|---|---|
| exe | `dist/win/LittleBigRecomp.exe` |
| SHA-256 | `77f3863e554e5d54d49f56053987f5f9c9bb80485e212f4275139a756772f0bd` |
| size | 148,612,096 bytes |
| packages | `LittleBigRecomp.exe`, `LittleBigRecomp.bat`, `README-WIN.txt`, `EBOOT.elf.sha256` |
| imported DLLs | `D3DCOMPILER_47.dll GDI32.dll KERNEL32.dll USER32.dll WINMM.dll WS2_32.dll XINPUT1_4.dll bcrypt.dll d3d12.dll dxgi.dll ole32.dll` |
| patch set | `b1fc3af6fbd9ab4052396b062d3187b9f2f9717f296fdea772eced0e339e421b` |
| built | `2026-12-15T13:41:19Z` |

This exe is 3,872,768 bytes larger than the previous BCES00611 build
(144,739,328 B, which lacked lifted `pm_wws` and the voice job).  All blobs and
build scratch remain under `.tmp/nssub-pmwws-1/`; nothing game-derived was
committed or written into the real tree.  `git status --porcelain` in the real
repo was empty after the build and `git apply --check` of
`patches/relift-pmwws.patch` against the real
`docker/scripts/container/dist-win.sh` passed read-only.

