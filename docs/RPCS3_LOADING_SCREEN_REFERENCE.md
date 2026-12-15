# RPCS3 loading-screen ("Important Information" sunburst) ground-truth reference

Source of truth: official RPCS3 `0.0.44-20769` / build tag `build-33afa21ffc9df88724b54fe610661dff569353ef`
(image `lbp1:rpcs3`), firmware 3.15 installed from the disc's own
`PS3_UPDATE/PS3UPDAT.PUP`, disc TITLE_ID `BCES00611` APP_VER `01.25`
(`lbp1disc/`, mounted read-only). All artifacts were
produced in the isolated tmp tree `.tmp/nssub-rpcs3ref-1/`; nothing here was
merged into the real tree. This document contains only addresses, hashes,
register values and descriptions; no game bytes/assets. Game-derived binaries,
captures, screenshots and logs stay in tmp (paths listed at the end).

## 1. What the screen is

The black screen with the golden half-sun **sunburst**, the "!?" bulb,
"Important Information", the warning text and the rotating circular-arrows
HDD-access icon is **`LBP`'s boot/autosave "HDD access" screen** (PS3's
savedata/HDD warning). It is rendered in real time by the game (not Bink) and
is the screen the recompiled build is stuck on when it logs
`[FP] PSO FAIL (fp=0x0559C401, 0x80070057)` and draws a white square.

It appears **before the intro movie**: in RPCS3 it is on screen from ~1-2 s
after the game's `cellSysmodule: module_start` until `cellAudioInit` /
`lbpintro.bik` open (the game is creating/checking game data and save data
while showing it; it also does the `cellSaveDataUserAutoLoad` probe here on a
fresh HDD). After the intro movie (or skipping it with Cross), a **different**
loading screen appears: the Sackboy/spotlight cardboard diorama. That later
screen is *not* the one with the sunburst quad our build fails on; captures of
it are kept for reference only (see §7).

## 2. Short version for the PSO-fail / RSX work

Our build's failing draw (see §5 for the exact log match):

| | RPCS3 ground truth |
|---|---|
| screen | "Important Information" HDD-access/autosave screen (pre-intro) |
| draw | `draw002` of the 10-draw frame (11 draws in some animation frames) |
| primitive / count | `QUADS` (RSX prim 8), `DRAW_ARRAYS first=36 count=4` |
| vertex layout | 5 live attrs, 48-byte stride, MAIN memory, `0x3B00000` VBO base: attr0 float32x4 pos, attr8 float32x4 tc0, attr3 ubyte4 col0, attr9 ubyte4, attr10 float32x2; input mask `0xF09`, output mask `0x14402A` |
| quad bbox | `(487,147)-(793,453)` (306x306 px, screen centre vertical) |
| FP program | guest `SET_SHADER_PROGRAM=0x055012C1` (LOCAL offset `0x055012C0`), 416 bytes, 23 instrs, `rsx_fp_code_hash=0x768D37E5`, structural hash `0x483C621BD428C222`, md5 `e2b358b3bcee41e2895f0106117a118b`, sha256 `4cfe613bb4aa568d22246e6d0eaf7a7542446fafac01b7483f848a106ec06287`, shader control `0x03000440` |
| FP outputs | 2 outputs (`SV_TARGET0`, `SV_TARGET1`); RSX surface color target mask reg `0x220 = 1` (RT A only) — see note below |
| textures sampled | `texmask=0x14`: **unit 4** (the sunburst rays) and **unit 2** (screen-space mask) |
| tex unit 4 | offset `0x05926B00` LOCAL, `DXT45` (fmt 0x88), 2D 256x256, mips=9, `remap=0xAAE4`, ctl0 `0x80078000`, wrap `0x10040404`, filter `0x02062000`, format reg `0x00098829` |
| tex unit 2 | offset `0x05536800` LOCAL, `A8R8G8B8` (fmt 0x85), 2D 512x512, mips=10, `remap=0xAA1B`, ctl0 `0x80050010`, wrap `0x10010101`, filter `0x02062000`, format reg `0x000A8529` |
| blend | enable=1; sfactor raw `0x00010001` (RGB `ONE`, A `ONE`); dfactor raw `0x00010303` (RGB `ONE_MINUS_SRC_ALPHA`, A `ONE`); equation `0x80068006` (ADD/ADD); blend color 0; color mask `0x01010101` |
| other state | alpha test off; depth test off (depth write bit set, func `0x203`); cull off; surface fmt `0x090A0148`; viewport/scissor 1280x720 (`0x05000000`/`0x02D00000`) |
| VS (shared by whole screen) | 31 instrs, 496 bytes, md5 `c4caf0b6db6edc03e91ed8d540f3401d`, sha256 `a22878d84a33c62c0be1f37e1186f8a93d34c91fdc46a5660aca87ee790fc974`; **FNV-1a = `0xBCA7A261`** = exactly the `hash=0xBCA7A261, 31 instrs` our build logs |

Notes:
- The sunburst texture (unit 4) is a **DXT5 256x256 grayscale 16-ray radial
  star with a radial falloff and alpha**. Decoded level-0 preview (tmp):
  `out/ref/sunburst_draw/tex_u4_preview_black.png`. The gold colour does not
  come from the texture: the FP multiplies the sampled ray texture by
  `saturate(COL1)`, and COL1 is the constant `c462*c463 =
  (1.0, 0.75294, 0.0, 1.0)` (RGB 255,192,0) uploaded by the game.
- The FP also reads unit 2 (`A8R8G8B8` 512x512) at a screen-space UV derived
  from the pixel position and compares the result with interpolated values to
  build the mask/falloff; it returns 2 targets. `ps3recomp`'s decompiler emits
  `struct PSOutput { float4 t0 : SV_TARGET0; float4 t1 : SV_TARGET1; }` for
  this program while the RSX surface color-target register is 1 (RT0 only).
  That mismatch is a plausible cause of D3D12
  `CreateGraphicsPipelineState` `0x80070057` (E_INVALIDARG) — not verified,
  but worth checking in the PSO-fail task alongside the decompiled HLSL.
- Our build's D3D12 log for this screen reports texture units 0-3 as all the
  same `offset=0x5500900 fmt=0x86 16x16` texture (lines 904-907). RPCS3 shows
  4 different textures bound on units 0-3: u0 `A8R8G8B8 256x512` (0x0579BF00),
  u1 `DXT1 512x512` (0x0550BD00), u2 `A8R8G8B8 512x512` (0x05536800, sampled
  by the sunburst FP!), u3 `DXT1 512x512` (0x0568BD80). Worth checking the
  unit 2 binding/state decode in our build even after the PSO is fixed.

## 3. How the data was captured (reproducible)

Environment: `lbp1:rpcs3` image, fresh named volume `lbp1-rpcs3-ref-config`
(firmware installed via `/usr/local/bin/install-firmware.sh`; the image's
`run-lbp.sh`/config defaults, `LOG_LEVEL=notice`). Host has no GPU: Vulkan via
Mesa lavapipe under Xvfb, `Renderer: Vulkan`, `Shader Mode: Async Recompiler
(multi-threaded)`, `Video/Resolution: 1280x720`.

Because PPU/SPU LLVM compilation and messing with captures before the game
starts cost time, do a warm-up first:
1. `MODE=headless LOG_LEVEL=notice run-lbp.sh 120` then `run-lbp.sh 150`
   (the first cold passes spend most of the time in PPU LLVM precompilation;
   the second warm headless run reached `module_start` at 27.2 s and started
   `lbpintro.bik` at 57.0 s).
2. Vulkan run with log-driven triggers (the wall time from container start to
   `module_start` varied 11-30 s with host load, so fixed-time key presses are
   unreliable). Helper scripts written for this task (in tmp):
   `out/tools/runprobe.sh`, `out/tools/runclean.sh` (start Xvfb + `rpcs3
   --no-gui --fullscreen --game-screen 0`, watch `/config/rpcs3/RPCS3.log`
   for `cellSysmodule: module_start(args=0`, then press F12 (screenshot) /
   Alt+C (RSX capture, then Ctrl+P after 2 s) / x (Cross, skips the intro
   movie) via xdotool). This exactly mirrors `run-lbp.sh`'s hotkey mechanism,
   only triggered by log milestones instead of fixed wall times.

Example clean capture run (vk4):
`docker run --rm -v .../lbp1disc:/disc:ro -v .../out:/out -v
lbp1-rpcs3-ref-config:/config -e HOME=/tmp -e XDG_CONFIG_HOME=/config -e
XDG_CACHE_HOME=/config --ulimit memlock=-1:-1 --cpus 6 -e OUT=/out/runs/vk4
lbp1:rpcs3 bash /out/tools/runclean.sh 80`
produced the clean PNG at log 17.75-19.73 s and the 175544 capture at log
21.05 s, then skipped the intro at ~26-28 s.

Parsing/extraction helpers (all in tmp, not merged):
- `ref/analyze_rrc.py` — RRC parse with full per-draw register state (attrs,
  textures incl. units 4..15, blend, masks, VP upload window).
- `ref/report_capture.py` — replays memory blocks per command, extracts FP
  microcode from RSX LOCAL memory, VP microcode from the `0x0B80` upload
  window, calls `ref/rsxdec` (host gcc build of the repo's
  `ps3recomp/libs/video/rsx_fp_decompiler.c` + `rsx_vp_decompiler.c`) to
  compute `rsx_fp_program_size`, `rsx_fp_code_hash`,
  `rsx_fp_structural_hash`, texture-unit mask and HLSL.
- `ref/extract_draw.py` — dumps one draw's state, texture blocks, vertex attr
  blocks, FP/VP bytes.
- `ref/draw_boxes.py` — per-draw screen-space bboxes from attr0 vertices.

## 4. The whole sunburst-screen frame (capture vk4 175544, 10 draws)

Coordinates are screen pixels (attr0 float32 xy; VS maps them 1:1 to 1280x720).
All draws use the same 31-instr VS; all have blend enable=1, sfactor
`0x00010001`, dfactor `0x00010303`, equation `0x80068006`.

| draw | prim x n | bbox | FP (addr / size / instrs / code_hash) | textures used |
|---|---|---|---|---|
| 001 | QUADS 36 | (340,100)-(940,680) | 0x055018C0 / 912 B / 48 / `0xE2094795` | u0 A8R8G8B8 256x512 `0x0579BF00`; u1 DXT1 512x512; u2 A8R8G8B8 512x512; u3 DXT1 512x512 |
| **002** | **QUADS 4** | **(487,147)-(793,453)** | **0x055012C0 / 416 B / 23 / `0x768D37E5`** | **u4 DXT45 256x256 `0x05926B00` (sunburst rays); u2 A8R8G8B8 512x512** |
| 003 | QUADS 4 | (442,264)-(838,363) | 0x055018C0 / 912 B / 48 / `0xE2094795` | u0 A8R8G8B8 256x256 `0x05746980` (+u1-u3) |
| 004 | QUADS 4 | (442,323)-(838,462) | same | same |
| 005 | QUADS 4 | (595,193)-(685,283) | same | same |
| 006 | QUADS 80 | (496,323)-(784,355) | 0x055027C0 / 1376 B / 72 / `0xD7C92EA8` | u0 0xAB (G8B8|LN, linear) 1024x2048 `0x00500000` in MAIN = font atlas (+u1-u3) |
| 007 | QUADS 12 | (390,362)-(890,372) | same | u0 A8R8G8B8 128x256 `0x05846A00` (dashed line) |
| 008 | QUADS 4 | (387,384)-(453,450) | 0x055018C0 | u0 A8R8G8B8 256x256 `0x05746980` (HDD/spinner icon quad) |
| 009 | QUADS 4 | (405,402)-(435,432) | 0x055018C0 | u0 A8R8G8B8 256x256 `0x05746980` (icon inner part) |
| 010 | QUADS 328 (72+256) | (451,380)-(890,464) | 0x055027C0 | u0 font atlas 1024x2048 `0x00500000` (warning paragraph) |

`draw002` is the sunburst quad (its geometry and FP texture sample match the
screenshot exactly). Draws 003-005 are the dark "hill"/bulb-card graphics over
it, 006/007/010 the text and dashed separator, 008/009 the circular-arrows
HDD-access "loading indicator" icon on the left of the text. An alternate
frame (probe capture 175152) has 11 draws (one extra UI quad in the vertex
buffer; the 12-vertex dashed-line draw uses u0 A8R8G8B8 128x256 at
`0x05846A00`, while the text draws use the 1024x2048 font atlas); the
sunburst draw (address, FP bytes, vertices, textures) is identical in all
three captures.

### Sunburst draw (draw002) details

- Primitive `QUADS`, `DRAW_ARRAYS first=36 count=4` = 4 vertices, one
  `SET_BEGIN_END` run (value 8/QUADS then 0).
- Vertex attributes (all MAIN, stride 48, `vertex_data_base_offset=0`,
  `in_mask=0xF09`; attr11 has format size 0 = degenerate):
  - attr0: type 2 (float32) x4, fmt `0x3042`, offset +0 — position
    (487,147), (793,147), (793,453), (487,453)
  - attr8: type 2 x4, fmt `0x3042`, offset +16 — tc0 = (0,0,0,0),
    (1,0,1,0), (1,1,1,1), (0,1,0,1); FP samples unit 4 at tc0.zw
  - attr3: type 4 (ubyte) x4, fmt `0x3044`, offset +32 — col0 (255,255,255,255)
  - attr9: type 4 x4, fmt `0x3044`, offset +36 — (10,255,4,0)
  - attr10: type 2 x2, fmt `0x3022`, offset +40 — (0.0, 612.0)
- FP microcode dumped to
  `out/ref/sunburst_draw/fp_055012C0.bin` (416 bytes); HLSL:
  `out/ref/sunburst_draw/fp_sunburst.hlsl`. Summary: samples tex4 at
  `input.tc0.zw`, multiplies by `saturate(input.col1)` (constant golden tint)
  and by a mask built from a screen-position lookup into tex2 and
  `min`/compare against `input.tc4`/`input.tc6`; writes t0 (colour) and t1.
  `rsx_fp_program_size=416`, `rsx_fp_code_hash=0x768D37E5`,
  `rsx_fp_structural_hash=0x483C621BD428C222`, `rsx_fp_texture_units=0x14`.
- Vertex program: `out/ref/sunburst_draw/vp.bin` (496 bytes, 31 instrs),
  HLSL `out/ref/sunburst_draw/vp_main.hlsl`. It maps attr0 as position,
  attr8->TEX0 (o7=tc0), attr3*const463->COL0 (o1), and constant
  `c462*c463` -> COL1 (o2). Transform constants at this draw (uploaded via
  `0x1F00+` window): c461=(2,0.5,0,0), c462=(1,0.75294,0,1),
  c463=(1,1,1,1), c464=(0,0,1280,720), c465=(1,1,1279,719),
  c466=(0,0,0,1), c467=(0,1,0,0.98).
  FNV-1a over the 496 VS microcode bytes = `0xBCA7A261` (ps3recomp
  `vp_hash_ucode`), identical to our build's logged VP hash.
- Texture dumps (all mips, raw guest LOCAL bytes, tmp only):
  - u4 `out/ref/sunburst_draw/tex_u4_05926B00.bin` 87,376 bytes,
    sha256 `be0ef16741bdc14eb45a8baa3ab0f39bb882ee51948bf48efbc6452e09cc5df3`
    (level 0 = 65,536 bytes DXT5 256x256; decoded preview:
    `out/ref/sunburst_draw/tex_u4_preview_black.png`, 16-ray star)
  - u2 `out/ref/sunburst_draw/tex_u2_05536800.bin` 1,398,100 bytes,
    sha256 `e172e3fb9c90261ed63a17aa641efdc5548fc7fe625f8c6e676da9cc8ba40e76`
    (A8R8G8B8 512x512, first mip is Morton-swizzled because LN=0 and format
    uncompressed power-of-two)
  - also captured: u0 256x512 A8R8G8B8 `tex_u0_0579BF00.bin`, u1/u3 DXT1
    512x512 `tex_u1_0550BD00.bin`, `tex_u3_0568BD80.bin`.
- Note on RSX addresses: guest VRAM/MAIN addresses and FP addresses change
  between runs/builds (e.g. our Windows build has the sunburst FP at
  `0x0559C400`); match by microcode hashes/draw state, not addresses.

## 5. Match against our Windows build log (`logs/run-20262-02-175901.log`)

The user log (NULs stripped; 28,894 lines) has no FP hash lines (only `fp=`
addresses in `[FP] guest FP pipeline ready` / `[FP] PSO FAIL`); the only hash
it prints is the VP hash. Matching is therefore by draw-state signature +
the VP hash:

- `[VP] per-draw VS cached (hash=0xBCA7A261, 31 instrs, slot 0)` (line 928)
  == FNV-1a of RPCS3's 496-byte sunburst-screen VS microcode (`0xBCA7A261`,
  31 instrs). Exact match — same vertex program.
- `set_shader: fp_addr=0x0559C400, vp_load=0, output_mask=0x0014402A`
  (line 975) and `bind_texture(unit=4, offset=0x5506500, fmt=0x88, 256x256)`
  (line 976), `draw_arrays #1 prim=8 first=36 count=4` (line 982), preceded
  by `set_blend(enable=1, sfactor=0x10001, dfactor=0x10303)` (line 885) and
  the 5-attr/48-byte-stride vertex layout (lines 888-902).
  This is exactly RPCS3 `draw002`: output mask `0x14402A`, quad first=36
  count=4, unit 4 DXT45 256x256, blend `0x00010001`/`0x00010303`, stride 48.
  The matching oracle FP is the 23-instr program with
  `rsx_fp_code_hash=0x768D37E5`, `structural_hash=0x483C621BD428C222`,
  size 416 B, md5 `e2b358b3...`.
- The other two FPs on this screen map by identical usage pattern (our build
  logs only these 3 FP programs on the screen):
  - our `0x0559CA00` (draw #0 36 verts + 4-vert UI quads, out_mask `0x17C02A`)
    <-> RPCS3 FP `0x055018C0`, 912 B/48 instrs, code_hash `0xE2094795`,
    md5 `0758876d13230b0d36958b5134c716bd`, structural
    `0xB02823C418C4C293`.
  - our `0x0559BB00` (84/12/244-vert text draws, out_mask `0x17C02F`)
    <-> RPCS3 FP `0x055027C0`, 1376 B/72 instrs, code_hash `0xD7C92EA8`,
    md5 `bc5244fee5dbad64d785db0b23d8ac41`, structural
    `0x29444BADBB7AEA9D`.
  - our failing `0x0559C400`/`0x0559C401` (sole use: draw #1 sunburst quad,
    out_mask `0x14402A`) <-> RPCS3 FP `0x055012C0`, as above.
- The log's `[FP] PSO FAIL (fp=0x0559C401, 0x80070057)` happens at line 1170
  (first time that FP is used), so every frame of this screen falls back to
  the white square in place of the sunburst quad.
- Observation (not a fix): our log lines 904-907 bind units 0-3 all to the
  same `0x5500900 fmt=0x86 16x16`; RPCS3 binds 4 distinct textures there and
  the sunburst FP samples unit 2 (512x512 A8R8G8B8). Verify unit 2 is bound
  correctly after the PSO fix.

## 6. RPCS3 boot / loading timeline (same disc, for the post-loading stall work)

The recompiled build stalls around opening `lbpintro.bik`: after Bink
Audio/IO threads and the second `cellAudioPortOpen(2)` it never calls
`cellAudioPortStart(2)`, then logs `[cellAudio] port 2 HAS DATA but never
started -- game withheld PortStart` while SPU workload slots sit in
`WAIT_SIGNAL` and PPU threads wait on event queues. RPCS3's ordering/timing
around the same point (warm cache, `--no-gui` Vulkan/lavapipe, vk4 run;
headless trace run in parentheses; both give the same call order):

| step | vk4 (vulkan, warm) | trace-headless (warm) |
|---|---|---|
| `cellSysmodule: module_start` (game start) | 16.055 s | 11.672 s |
| `cellGame` boot/data checks, `cellSysutil` video config, `data.farc`/`data.sdat`, fonts | 16.4-17.7 s | 11.96-13.28 s |
| SPURS groups created via libsre LLE: `jobmanagerCellSpursKernelGroup` 5 SPUs, `audioCellSpursKernelGroup` 1 SPU, `jobmanagerSpursHdlr0/1`, `audioSpursHdlr0/1` | ~17.5-17.75 s (`SPU: Loaded SPU image` x6) | 13.280-13.284 s |
| Important Information/sunburst screen visible (screenshots/captures) | first clean PNG saved 17.751 s; captures at 18.94/21.05 s | (headless: no RSX output) |
| `cellAudioInit()` | 23.207 s | 16.821 s |
| `cellAudioPortOpen(0)` + `GetPortConfig(0)` + `PortStart(0)` | 23.207-23.209 s | 16.8215-16.8223 s |
| `cellAudioPortOpen(1)` + `GetPortConfig(1)` + `PortStart(1)` | 23.244-23.245 s | 16.8466-16.8470 s |
| `cellMicInit()` (+ `cellMicSetNotifyEventQueue(key=0xdeadbeef)` TODO; creates `mic thread`, `SPEEXThread`, `scertVoiceThread`) | 23.812 s | 16.9813-16.987 s |
| main_thread: `sys_fs_open(lbpintro.bik)` + `cellAudioPortOpen(2)` + `GetPortConfig(2)` + creates `Bink Audio Thread`, `Bink IO Thread` + `cellAudioPortStop(2)` (returns `0x80310708 CELL_AUDIO_ERROR_PORT_NOT_RUN`) + `cellAudioPortClose(2)` + closes header fd (33.5 KB read) | 23.835-23.837 s | 17.0041-17.0051 s |
| `cellGameExec` `cellGameGetBootGameInfo` | ~23.846 s | 17.007 s |
| `JobManagerWorker`: re-opens `lbpintro.bik` + `cellAudioPortOpen(2)` + `GetPortConfig(2)`; main_thread creates `FMOD thread for FMOD_NONBLOCKING`; FMOD opens `musicbank.fsb`/`sfxbank_compressed.fsb`, creates `FMOD file thread` | 23.8459-23.846 s | 17.0123-17.0301 s |
| **main_thread `cellAudioPortStart(2)`** | **23.8789 s** (~33 ms after the 2nd PortOpen) | **17.0459 s** (~33 ms after the 2nd PortOpen) |
| Bink Audio Thread begins `PortStop(2)`/`PortStart(2)` toggling as the movie plays; skip with Cross closes `lbpintro.bik` (file position ~17.9 MB of 119 MB) and shows the post-intro Sackboy loading diorama | 26.6 s onward (first toggle 26.615 s) | movie finishes by itself at 1:31.98 s (full 118.99 MB read), then `PortStop/Close(2)` |

Key points for the stall:
- In RPCS3 the gap between the **JobManagerWorker's** `cellAudioPortOpen(2)`
  (+ `GetPortConfig(2)`) and the **main_thread's** `cellAudioPortStart(2)` is
  only ~33 ms. The main thread performs the final `PortStart(2)` right after
  creating the FMOD thread and while FMOD is opening the music/sfx banks;
  the Bink threads do not start the port.
- On a **fresh** HDD (warmup2 headless, first boot) the same sequence is
  preceded by `cellGameCreateGameData` 29.598 s -> `ContentPermit` 48.97 s
  (19.4 s creating `/dev_hdd0/game/BCES00611`) and
  `cellSaveDataUserAutoLoad(version=0,userId=1,dirName="BCES00141")` at
  50.07 s whose `funcStat` callback returns -4, so the call fails with
  `0x8002b401 CELL_SAVEDATA_ERROR_CBRESULT` at 50.15 s; then
  `cellAudioInit` 54.574, `PortStart(0)` 54.575, `PortOpen(1)` 54.624,
  `PortStart(1)` 54.624, `cellMicInit` 57.038, `lbpintro.bik` open 57.065,
  `PortOpen(2)` 57.065, `PortStop(2)` error, `PortClose(2)`, 2nd
  `PortOpen(2)` 57.075, `PortStart(2)` 57.175. (Our build's log shows the
  same auto-load fail and same ordering.)
- `cellSpurs`: RPCS3 resolves the game's `cellSpurs*` imports through the
  **firmware LLE module** `libsre.sprx` (`cellSysmodule` loads
  `/dev_flash/sys/external/libsre.sprx`, exports `cellSpursInitialize*` at
  `0x0a22d94` etc.), so a `cellSpurs: Trace` log channel produces no HLE
  call lines (only SPU kernel groups/threads and `SPU: Loaded SPU image`
  lines under `sys_spu:`/`SPU:`). SPURS kernel image:
  `spurs_kernel_executable.elf`; audio SPURS jobs use `fmodex_spurs.e`,
  `PS3_SPURS_Release_Decode/fmodex_*`, `fmod_codec_*`, `fmod_dsp_*`;
  video uses `binkspu.elf`; plus `All/FmodSpuDsp.elf`,
  `All/VoipInputSpuDsp.elf`. Our build's HLE log shows the corresponding
  `cellSpurs Initialize "jobmanager" nSpus=5` / `"audio" nSpus=1`, matching
  RPCS3's two SPU groups (`jobmanagerCellSpursKernelGroup` 5 SPUs,
  `audioCellSpursKernelGroup` 1 SPU).
- `cellMic`: only `cellMicInit()` and `cellMicSetNotifyEventQueue(key=0xdeadbeef)`
  are called in this window; RPCS3 logs the latter as `TODO` (unimplemented).
  Our build hits the same call as `[hle] unresolved NID 0x7903400E`
  (`cellMicSetNotifyEventQueue`), after `sys_event_queue_create` with
  `ipc_key=0xDEADBEFF size=32` (RPCS3: 0xdeadbeef, size 32) — a small gap in
  our HLE table to fill, though RPCS3 treats it as a no-op TODO too.
- `cellAudio` narrow Trace log channel works at Trace and emits the mixing
  thread's per-buffer lines (6,332 lines in 110 s headless, ~1.2 MB total
  log for 3 narrow channels — safe, not GBs). `cellMic: Trace` gives 2 lines
  (Init + TODO); `cellSpurs: Trace` gives 0 call lines (LLE, see above).
  Full logs in tmp (see §8).

## 7. Post-intro loading screen (different screen; reference only)

After skipping the intro movie (`x`/Cross), LBP shows a second, different
loading screen: a dark theatre diorama with a glowing circular lamp/spotlight
and Sackboy (animating through poses; the lamp ring is a loading spinner).
Captured in `out/runs/vk2` (14 PNGs 17_33_50..17_36_10; e.g.
`BCES00611_screenshot_2026_12_15_17_34_31.png`,
`..._2026_12_15_17_35_01.png`) and RRC captures 175458/175520 (453 draws,
62 unique FPs) and 175540/175600 (334 draws, 50 FPs), parsed into
`out/ref/cap_BCES00611_20261215173458_capture/`, `...173520...`,
`...173540...`, `...173600...`. This is not the frame our build's
`fp=0x0559C401` draw comes from (the sunburst FP `0x768D37E5` does not appear
in those captures), but it is useful for the general loading-screen look and
shows the same font-atlas (`0x8B` G8B8 1024x2048 MAIN) and
`0xAAE4`/`0xAA1B` remap patterns. Under lavapipe a single frame of this
screen took ~seconds (RSX compiles ~170 shader programs); the Pod / first
level was not reached within the 170 s cap.

## 8. Artifact paths in tmp (`.tmp/nssub-rpcs3ref-1/`; not merged, not committed)

- Clean sunburst-screen screenshot:
  `out/ref/screenshots/loading_sunburst_clean_1280x720.png`
  (source `out/runs/vk4/screenshots/BCES00611_screenshot_2026_12_15_17_55_42.png`;
  md5 `dabe09ed1a65fabfcecd8edb7aa91cef`). Also 17_55_41 and 17_55_43 in
  `out/runs/vk4/screenshots/`. Screenshots with the RPCS3 pause overlay
  ("Press and hold START") from the probe run are in `out/probe/screenshots/`.
- Sunburst-screen RRC captures (gzip, RPCS3 `c_fc_version 6`):
  - `out/ref/captures/loading_sunburst_175544.rrc.gz` (1.13 MB, clean frame,
    10 draws; source `out/runs/vk4/captures/...175544...`), md5
    `7cf1a50bbce8cd3ae4a04aa772c1250a`
  - `out/ref/captures/loading_sunburst_175152.rrc.gz` (11 draws, 1.14 MB)
  - `out/ref/captures/loading_sunburst_175155.rrc.gz` (10 draws, 1.15 MB)
  - raw runs: `out/runs/vk4/captures/`, `out/probe/captures/`
- Sunburst draw data: `out/ref/sunburst_draw/`
  - `fp_055012C0.bin` (416 B, md5 `e2b358b3bcee41e2895f0106117a118b`),
    `fp_sunburst.hlsl` (decompiled HLSL, 2,749 B)
  - `vp.bin` (496 B, md5 `c4caf0b6db6edc03e91ed8d540f3401d`),
    `vp_main.hlsl` (4,819 B)
  - `tex_u4_05926B00.bin` (raw sunburst DXT5 mip chain, 87,376 B),
    `tex_u4_preview.png` / `tex_u4_preview_black.png` (decoded level 0
    preview, game-derived, tmp only), `tex_u2_05536800.bin`, `tex_u0_*`,
    `tex_u1_*`, `tex_u3_*`
  - `vtx_attr*_first36_n4.bin` (raw captured vertex attribute blocks for the
    4 sunburst vertices — tmp only), `draw002.json`
- Parsed draw manifests / per-draw JSONL + dumped microcodes:
  `out/ref/manifests/*.txt` (parse_rrc.py output for the vk2 captures),
  `out/ref/vk4/BCES00611_20261215175544_capture/` (draws.jsonl, fp/vp
  bins+HLSL), `out/ref/probe/cap_BCES00611_20261215175152_capture/` etc.
- Logs:
  - `out/runs/warmup2-headless/RPCS3.log` — first boot (game-data creation,
    save auto-load fail, music/intro start; notice level; 5.6 MB)
  - `out/runs/trace-headless/RPCS3.log` — headless 110 s with narrow Trace
    channels `cellAudio`/`cellMic`/`cellSpurs` (4.3 MB, 52,100 lines),
    effective config `out/runs/trace-headless/config.effective.yml`,
    config source `out/tools/trace-config.yml`
  - `out/runs/vk1`, `vk2`, `vk3`, `vk4` — Vulkan/lavapipe runs (notice):
    vk1 = movie frames + first loading diorama; vk2 = 170 s with captures of
    the post-intro diorama; vk3 = failed pre-start capture probe (captures
    before the game starts produce 0-draw RRC); vk4 = sunburst clean shots +
    175544 capture + intro skip; `out/probe/` = first successful log-driven
    probe run.
  - `out/ref/ourrun.log` — NUL-stripped copy of the user's Windows build log
    used for §5.
- Helper code (tmp only, not merged): `out/tools/runprobe.sh`,
  `out/tools/runclean.sh`, `out/tools/trace-config.yml`, and
  `ref/analyze_rrc.py`, `ref/report_capture.py`, `ref/extract_draw.py`,
  `ref/draw_boxes.py`, `ref/rsxdec.c`, `ref/rsxdec` (host build of the repo
  decompilers).

## 9. What failed / limits (honest notes)

- Cold-cache first headless 120 s run never reached `module_start` (still in
  PPU LLVM precompilation). Two warm-up headless runs were needed; after
  that the Vulkan/lavapipe run reached `module_start` at 16 s and the
  sunburst screen at ~17.7-21 s.
- `module_start` wall time varies a lot with host load (11-30 s seen) because
  other agents were building concurrently; fixed-time hotkeys are unreliable,
  hence the log-driven probe scripts.
- Alt+C before the game's RSX thread is running creates an RRC with 0
  draws/memory blocks and can leave emulation paused (vk3); only capture
  after `module_start` + a few seconds.
- Screenshots via F12 can take 1-6 s to save under lavapipe (capture readback
  queued behind RSX work); screenshot timestamps are save time, not press
  time. Captures in vk2 at 24.9/26.9 s show 1 draw = Bink video frame, not a
  captured partial scene.
- Under lavapipe the game did **not** reach the Pod / first level within the
  caps used (up to 170 s per Vulkan run); it reached the intro movie (and
  skipped it), the post-intro Sackboy loading diorama, and was still
  compiling shaders / drawing it at 2:45. The sunburst screen and the
  post-intro screen were captured, and the sunburst RRC/HLSL could be
  produced; "first level" was not reached.
- `cellSpurs: Trace` does not produce HLE logs on RPCS3 (SPURS is LLE via
  firmware `libsre.sprx`); SPURS activity is only visible via
  `sys_spu:`/`SPU:` channels (SPU kernel groups/threads/loaded images).
- `cellAudio` narrow Trace is noisy from the mixing thread (6,332 lines in
  110 s headless); still small (~4 MB total log).
- Our build's D3D12/FP/VP logs do not include FP code hashes, so the FP
  match is by draw state (same 4-vertex quad, output mask `0x14402A`, unit 4
  DXT45 256x256 texture, blend `0x00010001`/`0x00010303`) plus the exact
  VP-hash match (`0xBCA7A261`), not an address or hash of the FP from our
  build. The FP `rsx_fp_code_hash=0x768D37E5` is what ps3recomp's own
  `rsx_fp_code_hash()` returns for this microcode and can be used to verify
  a fix once our build can log it.
