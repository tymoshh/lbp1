# lbp-port investigation report (read-only; no code copied)

Repo: github samuelMadureira23/lbp-port, MIT, 77 files (~2.1 MB). Launcher (Python) + build
recipe only; the runtime and game-project sources ship inside release zips (`src\ps3recomp`,
`src\lbp-ps3`), NOT in this repo — so code-level diffing vs our tree is impossible from here.

## (A) What it technically is

- An unofficial native Windows port of LittleBigPlanet 1 (PS3) built by **static recompilation
  with ps3recomp** (sp00nznet fork) — same runtime family as our project. "Not an emulator."
- **Game target differs from ours**: US *digital* NPUA80472 updated to **01.30** (pinned EBOOT
  SHA-256, CODE_END `0x74B21C`). The **disc does not work, not even as ISO** (`.recomp.json`:
  disc BCUS98148 unsupported). We target disc BCES00611 v01.25 (CODE_END `0x745E34`). Their
  patch.sdat jobmod flow differs from our disc data.sdat flow.
- "Boots to the Pod" = boot+intro, Pod, level map, First Steps verified; finish/scoreboard/
  return-to-Pod verified only on a short test level; other levels untested. No DLC/mods/trophies.
  30 fps (PS3 rate); RTX 5070 @720p; 4K not 30 fps.
- Build happens **on the user's PC**: launcher decrypts the user's own EBOOT.BIN with their own
  .rap, installs the user's PSN pkg, downloads the official 01.30 update from Sony servers,
  downloads build tools (LLVM/MSVC/CMake/Ninja, few GB), then runs `receita/montar_trem.py`.
- **7-stage recipe**: 1 conferir (ELF SHA, decrypted patch.sdat, tools) -> 2 lift_ppu (ppu_loader
  -> gen_imports -> find_functions -> ppu_lifter `--chunks 32`, stub-end check `max(stub)+0x20 ==
  CODE_END`) -> 3 spu_base (lbp_relift_spu.py; exactly 46 jobmods for 01.30) -> 4 **nativos** ->
  5 arvore_spu (relift_spu_tree.py) -> 6 configurar (CMake+Ninja+clang-cl, `-DPORT_PPU_CACHE=OFF`)
  -> 7 compilar (ninja, RAM-aware `-j`: ~2.11 GB per clang-cl job). Resumable via `.ok` marker
  files keyed on input hashes; SHA-256 of every output checked against `referencia.json`
  ("exe differs = toolchain warning only").
- **Stage 4 "nativos" is their key perf trick**: 7 SPU job modules are promoted to **native C++**
  via their fork's `spu_job_native.py --promote`, hooked into the runtime by SHA-256:
  ss (softskin), rbgp (renderbasegetprimitives), rs (readshape), pbu (pbodyupdate),
  rsv (resolve), ep (endpoints), spl (spluid/fluid; variant 3 adds T-098 hand-written fluid loops
  generated on the user's PC from their own jobmod, SHA-checked).
- **Determinism lessons (theirs, process-level)**: `PYTHONUTF8=1` always — without it lift output
  differs by Windows locale/cp1252; `PYTHONHASHSEED` in the lift env; `lift_estavel.py`
  incremental lift with content-hash step stamps + mtime preservation.
- **Defaults live inside the exe** (their `src/lbp-ps3/main.cpp` "Default for LBP only when
  unset"); the launcher never exports them and strips them from inherited env (T-182),
  `PORT_KEEP_ENV=1` keeps inherited env for A/B. Game F3 menu writes the same ini the launcher
  reads (`PORT_SETTINGS_INI`), two-way settings sync.
- Their runtime knob names (from launcher settings + EXE_DEFAULT_KEYS): RSX_RES_SCALE,
  RSX_FPS_LIMIT, PORT_LOGIC_HZ (must pair equal), RSX_VSYNC, RSX_ANISO, RSX_FXAA, RSX_SHARPEN,
  RSX_OVERLAY(_POS), RSX_NET_OVERLAY(_POS), RSX_TROPHY_NOTICE, RSX_BACKEND (d3d12 default;
  vulkan option commented out), PORT_WINDOW, PORT_AUDIO_VOLUME/MUTE, PAD_TYPE/PAD_JOGADORES/
  PAD_SCRIPT/PAD_KEYMAP_FILE, and defaults: RSX_BATCH_DRAWS=3072, RSX_DRAW_SCISSOR,
  RSX_ZETA_COLOR_REMAP, RSX_OFFRT_SLOTS/WINDOW, RSX_CAP_FORMAT, RSX_TEX_LIMIT, RSX_CAP_FORMAT,
  SPURS_LANES/KERN_*/EF_ATOMIC, SPU_LKCACHE, SPU_IB_FAST, SPU_NATIVE_*, PPU_VMX_HW,
  PPU_BELL_COND, PPU_USLEEP0, PORT_GOV, LBP_POOL_ROT, GCM_FIFO_SEGMENT, GCM_FLIP_DONE_AT_FIFO,
  GCM_SEMA_ACQUIRE(_MS).

## (B) Findings

| # | Item | lbp-port file:line (approx) | Applies to our Vulkan/ps3recomp build | Minimal change in OUR tree | Known/NEW |
|---|------|------------------------------|----------------------------------------|-----------------------------|-----------|
| B1 | Native promotion of 7 SPU job modules (ss/rbgp/rs/pbu/rsv/ep/spl) compiled into runtime, hooked by SHA | receita/montar_trem.py etapa_nativos (~slice 5-6); core.py SPU_NATIVE_* keys | PARTIAL — problem domain (SPU-bound perf) matches our ~2 fps; their tooling (spu_job_native.py) does NOT exist in our pin (39a3629/origin/lbp); needs their newer fork (87368b49) | Investigate porting spu_job_native.py to our tools; big effort, not a small patch | NEW approach (our SPU_PERF_FIXES.md left x86 codegen/interp speedups out) |
| B2 | RSX_BATCH_DRAWS=3072 (no mid-frame cut; 2048 cut gave 4-8 frames of 42-54 ms in First Steps) | core.py play_env (~line 1182+); T-182 keys | UNKNOWN-YES-likely — our rsx_draw_engine.c has ENG_MAX_BATCHES=256 arrays + CUT recording, no draws-per-batch cap knob found in our pin | Grep our Vulkan backend for a cut/cap point; if exists, raise to 3072-equivalent; if not, file as missing feature | NEW knob name; concept possibly present via cuts |
| B3 | First-object-per-session draw fix (v0.1.2: ribbons black until drawn; also "first drawn") | CHANGELOG.md v0.1.2 | YES-class — matches our PSO/shader-cache/AOT work in flight: first-use compile race on Vulkan | Check our shader-cache/AOT pack for first-use compile race (draw before program ready) | Same bug class, different manifestation |
| B4 | `PYTHONUTF8=1` + `PYTHONHASHSEED` in lift env; content-hash step stamps; mtime-preserving incremental lift | montar_trem.py; lift_estavel.py | YES — directly applies to our relift determinism (AGENTS.md stage 1: hashes must match across hosts) | Set PYTHONUTF8=1/PYTHONHASHSEED=0 in `LittleBigRecomp/tools/relift.sh` + our lift scripts; optional lift_estavel-style stamping | NEW (mechanism); goal already stated in our docs |
| B5 | Defaults-inside-exe + strip inherited env (EXE_DEFAULT_KEYS/PORT_KEEP_ENV) | core.py ~line 2005-2035 | YES — good hygiene; prevents stale env leaking between runs (our knobs are read-once-cached) | Add a curated default set to our launcher .bat (dist-win LittleBigRecomp.bat) + optional keep-env flag | NEW process idea |
| B6 | Two-way settings: game menu writes same ini launcher reads (PORT_SETTINGS_INI) | core.py play_env | N/A-short-term — our game's F3 doesn't write our ini; only useful if we add runtime settings menu | None now | NEW |
| B7 | RAM-aware `-j` (2.11 GB/clang-cl job + 1.5 GB slack, cap 2 if unknown) | montar_trem.py etapa_compilar | YES — our dist-win ninja jobs unknown; clang-cl ~2 GB each | Set ninja `-j` cap in docker/scripts/container/dist-win.sh by container RAM | NEW (simple, non-invasive) |
| B8 | `--chunks 32` vs our `--chunks 48` | montar_trem.py etapa_lift_ppu | NO — chunks are per-binary tuning; their 01.30 ELF vs our 01.25 ELF differ | Leave 48 for our binary | Known difference, no action |
| B9 | Resumable build via `.ok` markers keyed on input hashes; `RESULT:`/`ETAPA:` progress lines | montar_trem.py | YES — useful for our long lift+build pipeline | Add marker files + progress lines to dist-win.sh (simple, non-invasive) | NEW |
| B10 | `referencia.json` SHA reference + "exe differs = toolchain warning only" | receita/referencia.json | YES — we already hash lift output (stage 1); extend to SPU tree + natives | Add expected-hash file for lift/spu outputs; warn-not-fail on exe | NEW (extends existing practice) |
| B11 | RC handling: direct llvm-rc via CMAKE_PROJECT_INCLUDE (paths with accents broke cmake_llvm_rc) | receita/rc_direto.cmake | N/A — we build in Docker with clean ASCII paths | None | NEW (irrelevant to us) |
| B12 | SDATA NPD decryption with public key (their 01.30 PKG flow) | launcher/sdata.py | N/A — our disc data.sdat already handled | None | Known, not applicable |
| B13 | SPURS_JOB_LANES=3 removed; job-chain priority-mask blink fixed in exe instead | core.py play_env comment | CLASS-relevant — we have SPURS hangs docs (SPURS_SCHEDULING.md); check if any blink/priority-mask class bug remains | None directly; noted for triage | NEW detail |
| B14 | Audio: volume=0 not MUTE=1 (mute blocked in-game raise) | core.py ~line 1044 | N/A for perf; noted | None | NEW (minor) |
| B15 | Online over Radmin VPN, F2 rooms, port 10061; room servers not distributed | docs/COMO_JOGAR_ONLINE.txt | NO — our LBP1 online is dead per AGENTS.md §9.9 | None | Known policy, no action |
| B16 | Known visual bugs: score-bubble glow brighter/bluer; Pod glass darker; 1/10 runs unpainted King face/house/sign; stickers swap frames | README.md known issues | PARTIAL — our dark-lighting + WPOS fix in flight overlaps glow/gamma class; unpainted-first-draw = B3 class | Track glow color vs PS3 after WPOS fix lands | Mostly NEW manifestations |

## (C) Security risks (theirs; do NOT copy)

- **Download-and-run surface**: prebuilt `LBP Launcher.exe` binary users run; README tells users
  to bypass SmartScreen ("More info > Run anyway"). updater.py self-updates from GitHub releases
  (SHA-256 checked, asks first). prep.py downloads multi-GB toolchains from official sites.
  None of this is relevant to our tree — we build in Docker from pinned sources.
- **License/EBOOT handling**: launcher decrypts the user's own EBOOT.BIN with the user's own .rap
  (selfdec.py: BCrypt/pycryptodome/pure-Python), installs the user's PSN pkg, downloads the 01.30
  update from Sony servers. Claim: license never leaves the PC. Their flow requires the user's
  own licensed copy — fine legally, but we must not adopt their decryption code (no reason to).
- **No RPCS3/firmware needed** in their flow; no dev_flash shipped.
- For our tree the only security-adjacent note: never vendor their launcher/updater code; the
  recipe scripts are readable reference only, and per PROJECT.md we copy no RPCS3 (GPL) code —
  their sdata.py references RPCS3-equivalent logic but uses a public SDATA key; still, we don't
  need it (our data.sdat path is established).

## (D) Recommended small patches/knobs, ranked by value/risk

1. **[SIMPLE, NON-INVASIVE] PYTHONUTF8=1 + PYTHONHASHSEED=0 in lift env** (B4). Value: makes our
   lift output deterministic across hosts/locales (their T-368 lesson). Risk: none; env only.
   Change: `LittleBigRecomp/tools/relift.sh` + our lift invocation in `make lift`/dist-win.sh.
2. **[SIMPLE, NON-INVASIVE] ninja `-j` RAM cap in dist-win.sh** (B7). Value: avoids OOM/killed
   clang-cl on small containers (~2.11 GB/job + slack, cap 2 when RAM unknown). Risk: none.
3. **[SIMPLE, NON-INVASIVE] Curated default-env block + PORT_KEEP_ENV escape hatch in our
   launcher .bat** (B5). Value: reproducible runs, no stale-inherited-knob surprises. Risk: low;
   document the default set.
4. **[SIMPLE, NON-INVASIVE] Resumable build markers + `ETAPA:`/`RESULT:` progress lines in
   dist-win.sh** (B9). Value: faster iteration on lift/build failures, machine-parseable output.
   Risk: low; keep marker invalidation on input-hash change (their `.ok` pattern).
5. **[SMALL, NON-INVASIVE] Expected-SHA reference file for lift/spu outputs, warn-not-fail on exe
   hash** (B10). Value: early detection of lifter drift (their referencia.json). Risk: low; needs
   a refresh procedure on reviewed changes.
6. **[INVESTIGATE] Vulkan first-use program-compile race** (B3/B16 "unpainted first draw"). Value:
   may fix a class of first-frame/first-object artifacts we already suspect in shader cache/AOT
   pack work in flight. Risk: medium (touches shader cache); investigate before patching.
7. **[INVESTIGATE, NOT A SMALL PATCH] Draw-batch cut point / RSX_BATCH_DRAWS equivalent** (B2).
   Our pin has no such knob; their 3072 vs 2048 delta cost 42-54 ms frames. First locate any cut
   in our Vulkan submit path; if absent, this is a feature request, not a knob.
8. **[BIG, LATER] Native SPU job promotion (B1)**. The single biggest perf lever they have for the
   SPU-bound workload (our ~2 fps suspect list includes SPU interpreter/FMOD). Their tooling is
   not in our pin; porting spu_job_native.py is a project, not a patch. Flag to NSBuild as a
   candidate for a follow-up task against their 87368b49 fork.
9. **[NO ACTION] B8 chunks, B11 rc, B12 sdata, B14 audio mute, B15 online**: documented above,
   not applicable or already-policy-decided.

## Summary (12 lines)

1. lbp-port = same runtime family (ps3recomp static recomp) but targets US digital NPUA80472 v01.30; disc unsupported there; our BCES00611 v01.25 flow differs (patch.sdat jobmods vs data.sdat).
2. Their repo ships launcher + recipe only; runtime/game src is inside release zips, so no code diff possible from here.
3. "Boots to Pod" = intro/Pod/map/First Steps verified; finish/scoreboard only on a test level; 30 fps cap; RTX 5070 @720p.
4. Their headline perf trick: promote 7 SPU job modules to native C++ (stage 4 nativos); tooling absent from our pin — candidate follow-up task, not a small patch.
5. Their draw-batch cut at 3072 (vs 2048) fixed 42-54 ms frames in First Steps; our pin has no equivalent knob — investigate before claiming.
6. v0.1.2 "first object per session" fix matches our first-use PSO/shader-cache race class — worth checking in our in-flight shader cache/AOT work.
7. Process wins to copy (no code): PYTHONUTF8/HASHSEED determinism, content-hash step stamps, resumable .ok markers, SHA reference with warn-not-fail exe, defaults-inside-exe + env stripping.
8. Small ranked patches for us: env determinism (1), ninja RAM cap (2), launcher env hygiene (3), resumable markers (4), SHA reference (5) — all SIMPLE + NON-INVASIVE.
9. Security: do not copy their updater, SmartScreen-bypass guidance, tool auto-download, or EBOOT/.rap decryption code; irrelevant to our Docker-pinned build.
10. Their knob names (SPURS_*/GCM_*/SPU_NATIVE_*) mostly DON'T exist in our ps3recomp pin — verified by grep; only PS3_HDD0_ROOT and GCM_SEMA_ACQUIRE-family overlap.
11. Their known visual bugs (glow bluer, Pod glass darker, unpainted first draw) overlap our gamma/WPOS and PSO classes; track after WPOS fix lands.
12. Unclear items: exact cut location in their Vulkan/D3D12 backend (src not shipped); whether their 46-jobmod 01.30 SPU tree differs semantically from our 46-jobmod 01.25 set.
