# PROJECT.md

Static recompilation of LittleBigPlanet 1 onto the ps3recomp runtime: Windows x86-64 now, homebrew Nintendo Switch later.

## Disc revision

The user's disc is BCES00611, APP_VER 01.25, VERSION 01.01, PS3_SYSTEM_VER 03.1500 (verified from PARAM.SFO), NOT BCES00141 v02.00 which LittleBigRecomp targets; consequences: CODE_END derived from the ELF (401 import stubs, `.lib.stub` ends 0x745E34 vs 0x83F824), data.sdat 0x20 layout, WWS policy module and voice job found at VA 0x842F80 (11520 B) and 0x7B8180 (190752 B) via `tools/lbp_recover_spu_blobs.py` (high confidence, unproven; see `docs/SPU_BLOB_RECOVERY_BCES00611.md`), 46 WWS job modules. See `docs/LIFT_REPORT_BCES00611.md`.

## 1. Goal and phases

- **Phase A (now):** LBP1 running natively on Windows x86-64 via ps3recomp. Vulkan ONLY is the build backend (decision 2026-12-15, project owner); legacy D3D12 is opt-in (`make dist-win-d3d12`) and unmaintained; its unfixed texture-unit-4 bug has a parked unreviewed patch in `docker/patches/parked/` and analysis in `docs/PSO_FAIL_ANALYSIS.md`. Compile-time backend choice: `PS3RECOMP_RSX_BACKEND=d3d12|vulkan` (no run-time selector, no fallback; one backend per exe). See `docs/VULKAN_WINDOWS.md`.
- **Phase B (later, do not work on it now, never block it):** homebrew Nintendo Switch (aarch64, devkitA64/libnx, deko3d). See section 9 for rules that apply today.
- The developer host is Linux. Windows builds are cross-compiled from the Linux host inside Docker (section 4.1), no native Windows machine; toolchain = xwin + clang-cl (`lbp1:win-builder-vk`). Wine/Proton is for smoke tests only; real Windows remains the validation authority.

## 2. Hard rules

- **Never commit or publish game data or derivatives:** `lbp1.iso`, `lbp1disc/`, decrypted `lbp1disc/PS3_GAME/USRDIR/EBOOT.elf`, `game/` (to be created / git-ignored), `disc/` (to be created / git-ignored), `hdd/` (to be created / git-ignored), lifted output `LittleBigRecomp/src/recomp` / `LittleBigRecomp/src/gen` / `LittleBigRecomp/src/spu_gen` (to be created / git-ignored), `analysis/` (to be created / git-ignored), frame/audio dumps, `run/` (to be created / git-ignored). The repo currently has NO top-level `.gitignore` (to be created) and `lbp1.iso` and `lbp1disc/` show as untracked: add ignore rules before any commit (open item).
- **Never copy RPCS3 (GPL-2.0) code into this tree.** RPCS3 is a behavioural reference/oracle only; see `ps3recomp/runtime/spu/tests/rpcs3_oracle/README.md` and the `rpcs3/` submodule (section 3).
- **Never hand-edit lifted code.** If generated code is wrong, fix the lifter/runtime and re-lift; see `ps3recomp/docs/GAME_PORTING_GUIDE.md` ("Don't fight the lifter").
- **Do not change lifted-code compile flags:** `-fno-strict-aliasing -fwrapv -ffp-contract=off` (see `LittleBigRecomp/CMakeLists.txt`). No fast-math, no FMA contraction, ever (numeric determinism vs PS3).
- **Submodule discipline:** never edit the submodules (`ps3recomp/`, `LittleBigRecomp/`, `rpcs3/`, `deko3d/`) in place and never leave them detached with edits. All changes to ps3recomp/LittleBigRecomp are patch files in `docker/patches/` applied to a snapshot by the pipeline; the superproject pins stay as they are.
- **Agent workflow (NSDev agents):** NSBuild plans/merges, NSSubMono (or NSSub) implements on its own git branch/worktree (see the Git workflow rule below), a different subagent reviews the merge request, NSBuild merges. Scratch/build output lives in `.tmp/nssub-<slug>-<n>/`. Never write directly into the main tree from a sub-task.
- **Commit conventions:** agents commit after each reviewed major change with the OWNER as author (`git commit --author="tymoshh <tymoshh@github>"`, so the owner is the visible main committer) and Claude as co-author via the trailer `Co-authored-by: claude <noreply@anthropic.com>` (owner decision 2026-12-16; commits made before this date keep the old attribution); stage explicit paths only (never `git add -A`); never commit game data, logs, dist/ or lifted trees.
- **Licence consent record (verified):** The project owner has explicitly accepted the Microsoft CRT/SDK licence terms for the xwin toolchain and authorised passing `ACCEPT_MSVC_LICENSE=yes` in builds (consent given in conversation on 2026-12-15).
- **Portability rule (project owner, 2026-12-16):** only propose and merge patches that are portable between Vulkan-capable platforms (Windows, Linux, Android, Switch via a Vulkan-class path). Fixes must live in the shared engine/runtime (rsx draw engine, Vulkan backend logic, SPU/PPU runtime), never rely on Win32/D3D/DXGI-only behaviour, and any unavoidable platform call (thread priority/MMCSS, timers, WASAPI, file mapping) must sit behind the existing platform seams (`runtime/platform`, `#ifdef _WIN32` with a portable fallback). A Windows-only change is acceptable only as an isolated, clearly guarded seam implementation with the other platforms keeping the old behaviour.
- **4-core target (project owner, 2026-12-16):** design and tune for 4-core machines (Switch has 3-4 usable A57 cores; weak PCs too). Never assume more than 4 hardware threads: bound the number of busy host threads (PPU threads, SPU workers, RSX/present, audio), no spin or poll loops that burn a core, prefer blocking waits, keep per-thread work balanced, and report CPU cost per thread when changing threading. Priorities: make the game playable first (rendering/graphics/frame rate), audio and polish later (see `docs/TODO.md`).
- **Reproducibility rule (project owner, 2026-12-16):** every change to ps3recomp/LittleBigRecomp must be a patch file in `docker/patches/` applied by `docker/scripts/container/dist-win.sh` (so anyone cloning the repo can rebuild with scripts only), and every patch must have an entry in `docs/PATCH_STACK.md` (name, order, purpose, env knobs, lift-hash or Vulkan-only list, how to disable/roll back, review state). Agents never hand-edit generated trees or submodules, and never ship a change that exists only as a description or only under `.tmp/`. If a task cannot be expressed as a patch + script, do not apply it: document it in `docs/PATCH_STACK.md` as a proposal instead.
- **Container CPU limits (project owner, 2026-12-16):** compilation/build containers may use `--cpus 8` / `BUILD_JOBS=8` (mind the RAM guard in `docker/README.md`: ramdisk + jobs x 2.2 GB); Wine test containers use `--cpus 4`; other helper containers `--cpus 3` or less. Lift reuse (`LBP_DIST_REUSE=1`) is opt-in for developer test builds only; the default `make dist-win` does a fresh lift in the RAM work tree with no cache.
- **Make-only rule (project owner, 2026-12-16):** agents and developers never assemble `docker run`/`docker compose` flags by hand. Every container operation (build package, Wine smoke test, host tests, patch check, CI tests, shell) is a `make` target with sane defaults and argument validation (`make help`, `make doctor`); if a needed operation has no target, add a target first (as a patch to the Makefile/scripts), never paste a raw docker command into a prompt, script copy or recipe file under `.tmp/`.
- **Makefile UX rule (project owner, 2026-12-16):** plain `make` (no target) must run `make help` (`.DEFAULT_GOAL := help`): a short, readable list of targets with one-line usage and copy-paste examples. Every target works with ZERO arguments and good defaults (e.g. `make pkg`, `make wine-test`, `make host-tests`, `make patch-check`, `make ci-tests`, `make doctor`), takes optional simple variables (`OUT=`, `PKG=`, `MINUTES=`, `ENV=`, `REUSE=1`, `BUILD_JOBS=`), validates its inputs and fails with a clear human message saying what to do next. Prefer sensible defaults over flags; never require knowledge of docker, cpus, mounts or env plumbing. Any new target must be listed in `make help` and in the `docker/README.md` cheat sheet.
- **Git workflow rule (project owner, 2026-12-16; supersedes the copy-into-`.tmp` fork workflow for anything that lands in the repo):** every change to tracked files (patches, Makefile, scripts, tools, docs, PROJECT.md) is made by an agent on its own git branch in its own worktree, never on `main` and never by hand-copying files:
  1. NSBuild creates the branch+worktree: `git worktree add .tmp/wt/<slug>-<n> -b agent/<slug>-<n> main` (or the `worktree_create` tool) and gives the agent that path; the agent edits and `git commit`s there (small commits, message says what/why/how tested, author `tymoshh <tymoshh@github>` (use `--author`), trailer `Co-authored-by: claude <noreply@anthropic.com>`; stage explicit paths only).
  2. The agent finishes with a merge request note `MR.md` in its worktree root (not committed): goal, files, commit list, tests actually run with counts, what was NOT run, rollback, risk. Build scratch (lift trees, wine runs, logs, binaries) stays in `.tmp/<slug>/`, never in a commit.
  3. A different subagent reviews the branch diff (`git diff main...agent/<slug>-<n>`), runs the cheap checks (`make patch-check`, `make ci-tests`, shellcheck/`bash -n`, applying patches), and answers PASS/CONDITIONAL/FAIL with numbered blockers; fixes are new commits on the same branch and the review is repeated until PASS. Reviewer: NSSubMono/NSSub for tools/docs/scripts, NSSub+ only for shared-runtime/Vulkan-submit patches (usage rule below), never the author's own session.
  4. Only NSBuild merges: `git tag pre-merge/<slug>-<n>` then `git merge --no-ff agent/<slug>-<n>` into `main` (one merge commit per MR, message lists review verdict), then re-runs the quick sanity checks. Never rebase/force-push `main`, never squash away history. NSBuild pushes `main` (plain `git push origin main`, never force) after each verified merge batch and at least every few merged MRs; before every push check that no game data, logs, `dist/` or lifted trees are in the unpushed range (`git diff --name-only @{u}..HEAD`, ignore rules) and say what was pushed.
  5. Revert = `git revert -m 1 <merge-commit>` (or reset the branch to its `pre-merge/` tag if nothing built on it); a bad MR must always be revertible as one unit, so keep MRs small and single-purpose (one patch, one tool, one doc set per MR).
  6. Delete merged worktrees/branches only after the merge is verified (`git worktree remove`, `git branch -d`); keep the tags. Submodules are never edited (patch files in `docker/patches/` stay the only way to change ps3recomp/LittleBigRecomp, and those patch files go through this same branch + MR flow).
- **Agent preference (project owner, 2026-12-16):** prefer `NSSubMono` (local strata model) first for implementation work; use `NSSub` (`freellmapi/auto`) only when more concurrency is needed or for complex tasks; keep tasks small and checkpointed, with at most 2 strata agents at once. NSSub+ remains a last resort (usage rule below).
- **Agent usage rule (project owner, 2026-12-16):** NSSub+ (Claude) costs the owner real usage: use it only as a last resort (a failed-twice task or a shared-runtime review with no cheaper check), one at a time. Default to NSSubMono on strata, max 2 strata agents at once; NSSub (freellmapi) for extra concurrency and complex tasks.
- **Agent model routing (2026-12-16):** NSSubMono = `strata/qwen3.8-flash-next-iq2_xs` (self-hosted, unpriced) first choice for normal tasks; NSSub = `freellmapi/auto` (free router) for extra concurrency and complex tasks; NSSub+ = `claude-agent/haiku` only for small reviews of NSSubMono/NSSub work and ultra-high-risk tasks (shared runtime, Vulkan submit path); NSReview no longer exists. Reviewers gate merges of shared-runtime/Vulkan patches; never merge unreviewed shared-runtime patches; trivial doc/script fixes are verified mechanically by NSBuild. Treat all small-model output as unverified: re-check paths, hashes and claims.

## 3. Repo map (verified state)

| Path | What | Note |
|---|---|---|
| `lbp1.iso` | 7.7 GB disc image | Untracked, user-supplied, never commit |
| `lbp1disc/` | Extracted disc: `lbp1disc/PS3_GAME/USRDIR/EBOOT.BIN` (encrypted), `lbp1disc/PS3_GAME/USRDIR/EBOOT.elf` (decrypted), `lbp1disc/PS3_GAME/USRDIR/data.farc`, `lbp1disc/PS3_GAME/USRDIR/data.sdat`, FMOD audio (`*.fsb`), videos (`*.bik` Bink), fonts | Untracked, user-supplied, never commit |
| `ps3recomp/` | Submodule, `github.com/benjidotsh/ps3recomp` (fork of `sp00nznet/ps3recomp`). Superproject pins `master` @ `39a36296511c445707adabcd312f0b740cfbd694` (verified) | LittleBigRecomp declares branch `lbp`; branches diverged: `git -C ps3recomp rev-list --left-right --count master...origin/lbp` = `2 7` (origin/lbp has 7 commits not in master; master has 2 not in origin/lbp), merge-base needed (verified). `git -C ps3recomp diff --stat master...origin/lbp` = 17 files, +509/-193; two-dot `master origin/lbp` = 18 files (verified). Spot-check of differing files (not exhaustive): `sysNet` loopback sockets, `cellSaveData`, `cellSpurs`, `rsx_draw_engine`, `spu_channels`/DMA, `ppu_fs`, `boot_main`, `sys_fs`, etc. Mismatch must be resolved before building (section 4) |
| `LittleBigRecomp/` | Submodule (`github.com/benjidotsh/LittleBigRecomp`, pinned `10a129c06108304b5c74efbb5a21e6b323597698`). Port glue: `LittleBigRecomp/CMakeLists.txt`, `LittleBigRecomp/run.sh`, `LittleBigRecomp/src/port/` (`LittleBigRecomp/src/port/fn_probe.cpp`, `LittleBigRecomp/src/port/fn_trace.c`), `LittleBigRecomp/tools/` (`LittleBigRecomp/tools/relift.sh`, `LittleBigRecomp/tools/relift_spu.sh`, `LittleBigRecomp/tools/autorun.sh`, `LittleBigRecomp/tools/extract_iso.py`, `LittleBigRecomp/tools/ps3iso.py`, `LittleBigRecomp/tools/ppcdis.py`, `LittleBigRecomp/tools/fnstrings.py`, `LittleBigRecomp/tools/memrd.py`, `LittleBigRecomp/tools/rd.py`, `LittleBigRecomp/tools/peek.sh`, `LittleBigRecomp/tools/ppm2png.py`, `LittleBigRecomp/tools/strip.py`, `LittleBigRecomp/tools/add_fn_trace.py`) | REFERENCE ONLY (project owner decision): our build glue lives in `docker/` + `docker/patches/` + `tools/`; the pipeline still copies LittleBigRecomp sources and patches them (transitional). Nested `LittleBigRecomp/ps3recomp/` is an EMPTY directory (nested submodule not initialised): do not use it; use top-level `ps3recomp/` or point CMake's `PS3RECOMP_DIR` to it |
| `deko3d/` | Submodule `devkitPro/deko3d`, pinned `373bfd43d8b2d805fa2eb7d406dbb823032df958`; `git -C deko3d describe --tags --long` = `v0.5.0-8-g373bfd4` (Switch GPU API) | Phase B only, unused now |
| `rpcs3/` | Submodule `https://github.com/RPCS3/rpcs3`, shallow, non-recursive, pinned `33afa21ffc9df88724b54fe610661dff569353ef`; licence GPL-2.0 | REFERENCE/ORACLE ONLY: never copy code into this tree. `ps3recomp/runtime/spu/tests/build_diff_test.sh` / `ps3recomp/runtime/spu/tests/rpcs3_oracle/` look for it at `<ps3recomp>/../rpcs3` = `rpcs3/` (default `RPCS3_SRC`) |
| `docker/patches/` | Patch series applied to the `origin/lbp` snapshot of ps3recomp; no submodule edits | Transitional build glue, patches applied in order per `docker/scripts/container/dist-win.sh` |
| `docs/` | Project documentation (see section 5) | Git-ignored outputs: `dist/`, `logs/` |
| `tools/lbp_recover_spu_blobs.py` | SPU blob recovery for BCES00611 disc variant | High confidence, unproven; see `docs/SPU_BLOB_RECOVERY_BCES00611.md` |
| `dist/` | Git-ignored Windows build output | Contains Vulkan/D3D12 binaries, launcher, packages (no game data; EBOOT sha256 is hardcoded in Launcher.bat) |
| `logs/` | Git-ignored user logs | Debug traces, error logs from builds/runs |

LittleBigRecomp status per its `LittleBigRecomp/README.md`: boots on Apple silicon through first-boot save creation, logos, Bink intro (decoded by recompiled SPU code), loads first level "Introduction", live and answers pad at ~30 fps. Known limits: occasional bright wedge frame; depth/stencil clears ignore scissor; FMOD runtime-relocated DSP plugins run through the SPU interpreter.

## 4. Setup gotchas to resolve first (checklist)

- [ ] Check out `ps3recomp/` on branch `lbp` (or merge `lbp` into the fork's default) and update the superproject pin; confirm which commit `LittleBigRecomp/` expects.
- [ ] Initialise/ignore the nested empty `LittleBigRecomp/ps3recomp/`, or run CMake with `-DPS3RECOMP_DIR` pointing to top-level `ps3recomp/` (CMakeLists currently hard-codes `${CMAKE_CURRENT_SOURCE_DIR}/ps3recomp`).
- [ ] Re-extract the ISO fresh: `LittleBigRecomp/README.md` notes a previously extracted copy had 73 corrupt files, incl. `blurayguids.map` in the disc tree, which breaks resource loading. Validate `lbp1disc/` against a fresh extract (`LittleBigRecomp/tools/extract_iso.py`) before debugging any resource-load failure.
- [ ] Decrypted `lbp1disc/PS3_GAME/USRDIR/EBOOT.elf` exists (ELF64 MSB PPC64, stripped). The port expects it at `game/EBOOT.elf` (to be created / git-ignored).
- [ ] Scripts are macOS/POSIX-flavoured: `LittleBigRecomp/run.sh` defaults `PS3_DEV_FLASH` to a macOS RPCS3 path (`~/Library/Application Support/rpcs3/dev_flash`); `LittleBigRecomp/tools/autorun.sh` uses `gtimeout`; `LittleBigRecomp/tools/relift.sh` / `LittleBigRecomp/tools/relift_spu.sh` are `sh`. On Windows use Git Bash/WSL or port to Python. The user must supply their own legally dumped `dev_flash` (see `ps3recomp/docs/FIRMWARE_LLE.md`); never commit it.
- [ ] CMake uses clang-style flags and builds `ps3recomp/runtime/spu/spu_dispatch_mt.c` with `musttail` (needs clang). On Windows use clang-cl (ps3recomp CI uses clang-cl), not MSVC `cl`.
- [ ] `LittleBigRecomp/tools/relift.sh` hard-codes `CODE_END=0x83F824` and `--chunks 48` for this exact binary.
- [ ] Env the port needs: `PS3_VFS_ROOT` (`hdd/` with a `PS3_GAME` symlink to `lbp1disc/PS3_GAME`; on Windows symlinks need privileges, use a junction/copy or configure cellFs VFS root, see `ps3recomp/docs/CELLFS_VFS_ROOT.md`), `SPU_INTERP_UNLIFTED=1`, `PS3_NET_SOCKETS=1` (LBP runs single-player as a loopback network session), `PS3_DEV_FLASH`.

## 4.1 Docker environment (all images BUILT and smoke-tested except `lbp1:switch-dev` phase B stub)

The Docker environment is fully created. Images and intended purposes:

| Image | Purpose |
|---|---|
| `lbp1:tools` | python, lifter/audits, clang-tidy, powerpc64 binutils, qemu-ppc64, cppcheck |
| `lbp1:ghidra` | Headless Ghidra analysis |
| `lbp1:win-builder-vk` (default builder now) | xwin + clang-cl + lld-link; glslang with SPIRV-Tools for Vulkan backend; use `make image-win-builder-vk` |
| `lbp1:win-builder` | Legacy D3D12 builder (xwin + clang-cl, glslang without SPIRV-Tools); used only by `make dist-win-d3d12` |
| `lbp1:win-builder-mingw` | Fallback: llvm-mingw |
| `lbp1:linux-vk` | Native Linux + Vulkan on Mesa lavapipe, headless (no GPU on this host) |
| `lbp1:wine-runner` | Wine + DXVK + vkd3d-proton smoke tests only; never the validation authority |
| `lbp1:rpcs3` | Headless RPCS3 PS3 oracle; RPCS3 0.0.44-20769, firmware 3.15 from disc's `PS3UPDAT.PUP`, GDB stub port 2345 NOT published by default, LOG_LEVEL=notice default |
| `lbp1:switch-dev` | Phase B stub (not built) |

Rules:

- Build context = the image's own directory.
- Never bake game data into images.
- Mounts: `/work`, `/disc:ro`, `/iso:ro`, `/out`.
- Shared ccache volume `lbp1-ccache`; shared RPCS3 config volume `lbp1-rpcs3-config`.
- Non-root dev user with host UID.
- Entry points via root `Makefile` / `docker/compose.yml`; docs in `docker/README.md`.
- Microsoft CRT/SDK licence consent is recorded in section 2; xwin builds are authorised to pass `ACCEPT_MSVC_LICENSE=yes`.

Build commands:
- Vulkan Windows dist: `make dist-win` (Vulkan, -> ./dist/win)
- D3D12 dist (opt-in): `make dist-win-d3d12`
- Static audit: `make static-audit`
- Lift: `make lift`

## Windows build pipeline

How `make dist-win` works:
1. Lift in `lbp1:tools` (host independent).
2. Build in `lbp1:win-builder-vk` (xwin + clang-cl, /O2, static CRT).
3. Patches (git-archive snapshot of `origin/lbp`, never the submodule): ps3recomp `win`, `gfxfix`, `paths`, then (Vulkan only) `vkwin`, `vkwin-m3`, then `crashdiag`, `inputfix`, `spufix`, `logfix`, `vkstats`; LittleBigRecomp copy: `littlebigrecomp-win`, `littlebigrecomp-win-paths`, (Vulkan only) `littlebigrecomp-win-vkcond`. All in `docker/patches/` (names `ps3recomp-lbp-<name>.patch`); the exact order is the `apply_patch` list in `docker/scripts/container/dist-win.sh`. The lift marker hashes the base list; Vulkan-only patches go into `VK_PATCH_HASH`.
4. Lift marker/reuse via `LBP_DIST_REUSE=1` (reuses previous lift output if present).
5. Launcher `docker/dist-win/Launcher.bat` (single .bat; former FAST + EXPERIMENTAL knobs are the defaults, guarded by `if not defined`): LBP_LOG=0 default (stdout->NUL, stderr->logs\errors-*.log); LBP_LOG=1 full tee.
6. Env knobs: `PS3RECOMP_LOG`, `PS3RECOMP_VK_STATS`.
7. Packages contain only `LittleBigRecomp.exe` and `Launcher.bat` (no game data, README or sha file; the EBOOT sha256 is built into `Launcher.bat`).

## 5. README / docs index (read before touching the area)

### Top-level

| What to read | When |
|---|---|
| `LittleBigRecomp/README.md` | Port status, build steps, LBP debugging aids |
| `ps3recomp/README.md` | Runtime overview, platform matrix, status |
| `deko3d/README.md`, `deko3d/Primer.md` | Phase B GPU API constraints |
| `docker/README.md` (to be created) | Docker images, compose usage, mounts, licence env |
| `ps3recomp/CONTRIBUTING.md`, `ps3recomp/CHANGELOG.md`, `ps3recomp/CONTRIBUTORS.md` | Contribution rules, history (e.g. #258 64-bit file sizes, #271 TLS) |

### ps3recomp docs

| What to read | When |
|---|---|
| `ps3recomp/docs/GETTING_STARTED.md`, `ps3recomp/docs/BUILDING.md`, `ps3recomp/docs/ARCHITECTURE.md` | First build, Windows/macOS/Linux setup, architecture |
| `ps3recomp/docs/GAME_PORTING_GUIDE.md` | Porting workflow, flOw case study, lifter rules |
| `ps3recomp/docs/RUNTIME.md`, `ps3recomp/docs/SYSCALLS.md`, `ps3recomp/docs/NID_SYSTEM.md`, `ps3recomp/docs/MODULES_REFERENCE.md`, `ps3recomp/docs/MODULE_STATUS.md`, `ps3recomp/docs/CUSTOM_MODULES.md` | Runtime internals, syscall/NID/HLE coverage |
| `ps3recomp/docs/PLATFORM_ABSTRACTION.md`, `ps3recomp/docs/cross-platform-candidates.md` | Host seams and portability rules |
| `ps3recomp/docs/PPU_RECOMP.md`, `ps3recomp/docs/SPU_LIFTER.md`, `ps3recomp/docs/SPU_FALLBACK.md`, `ps3recomp/docs/SPU_CONTEXT_REGISTRIES.md`, `ps3recomp/docs/SPU_INTERPRETER_LIFTED_HANDOFF.md`, `ps3recomp/docs/spu-fnms-zero-extended-design.md` | Lifting, SPU interpretation/fallback |
| `ps3recomp/docs/SPURS_SCHEDULING.md`, `ps3recomp/docs/SPURS_TASK_EXIT_CODE_INITIALIZE.md`, `ps3recomp/docs/SAIL_BOOT_CALLBACK.md`, `ps3recomp/docs/SYSMODULE_UNLOAD_MODULE_EX.md` | SPURS/SPU hangs, boot callbacks |
| `ps3recomp/docs/FIRMWARE_LLE.md`, `ps3recomp/docs/CELLFS_VFS_ROOT.md`, `ps3recomp/docs/ONLINE.md` | Firmware/LLE, VFS root, networking |
| `ps3recomp/docs/RSX_GRAPHICS.md`, `ps3recomp/docs/RSX_FRAGMENT_PROGRAM.md`, `ps3recomp/docs/FRAGMENT_COLOR_INPUTS.md`, `ps3recomp/docs/DEPTH24_ROUNDING.md`, `ps3recomp/docs/SHADOW_COMPARISON.md`, `ps3recomp/docs/FP_EXPORT_CACHE.md`, `ps3recomp/docs/rsx-color-feedback.md`, `ps3recomp/docs/rsx-framebuffer-srgb.md`, `ps3recomp/docs/rsx-texture-gamma.md`, `ps3recomp/docs/METAL_DEPTH_READBACK.md` | RSX translation, rendering bugs, formats |
| `ps3recomp/docs/DEBUG_CONSOLE.md`, `ps3recomp/docs/DIAGNOSTICS.md`, `ps3recomp/docs/REGRESSION_GATE.md`, `ps3recomp/docs/PROTO_BUILDS.md`, `ps3recomp/docs/TOOLS.md`, `ps3recomp/docs/FAQ.md` | Debugging, env knobs, regression gate, tools |

### Tool READMEs

| What to read | When |
|---|---|
| `ps3recomp/tools/compare/README.md` | Cross-binary matcher (Xbox 360 vs PS3) and its reusable anchors |
| `ps3recomp/tools/harness/README.md` | Automated analysis tiers, incl. tier 6 Ghidra/IDA cross-check |
| `ps3recomp/runtime/spu/tests/rpcs3_oracle/README.md` | RPCS3 differential SPU oracle (read-only reference) |
| `ps3recomp/tests/bench/spu/README.md`, `ps3recomp/libs/video/tests/metal-frame-rate.md` | SPU and Metal frame benchmarks |
| `ps3recomp/libs/network/psnr/README.md` | PSNR network lib |
| `ps3recomp/templates/project/README.md` | New-port template |
| `ps3recomp/third_party/at3_standalone/README.txt` | ATRAC3 decoding dependency |

### Read first for X

- Windows build: `ps3recomp/docs/BUILDING.md`, `ps3recomp/docs/PLATFORM_ABSTRACTION.md`, `ps3recomp/docs/RSX_GRAPHICS.md`.
- Graphics bugs: `ps3recomp/docs/RSX_GRAPHICS.md`, `ps3recomp/docs/RSX_FRAGMENT_PROGRAM.md`, `ps3recomp/docs/DEPTH24_ROUNDING.md`, `ps3recomp/docs/SHADOW_COMPARISON.md`, `ps3recomp/docs/rsx-color-feedback.md`, `ps3recomp/docs/rsx-framebuffer-srgb.md`, `ps3recomp/docs/rsx-texture-gamma.md`.
- Hangs/audio/movie: `ps3recomp/docs/SPURS_SCHEDULING.md`, `ps3recomp/docs/SPU_LIFTER.md`, `ps3recomp/docs/SPU_FALLBACK.md`, `ps3recomp/docs/FIRMWARE_LLE.md`, `ps3recomp/docs/DEBUG_CONSOLE.md`.
- Env knobs: `ps3recomp/docs/DIAGNOSTICS.md` (generated; ~553 knobs across 86 groups; `LBP_*` group = 10 knobs, e.g. `LBP_NO_TASKSET`, `LBP_WS_DRAIN`, `LBP_SYNC_ACK`, `LBP_POLICY_CTX`).

## 6. Windows plan - do it smartly

| Stage | Work | Exit criterion |
|---|---|---|
| 0 | Toolchain + clean build of ps3recomp runtime for Windows inside Docker (`lbp1:win-builder`: xwin + clang-cl, Ninja, Python 3.10+, SDL2 optional; `lbp1:linux-vk` for headless Vulkan checks) | Runtime lib + unit tests green |
| 1 | Lift on any host (lifting is host-independent Python; Linux is fine). Keep lifted output byte-identical across hosts (hash it) | One lift, hashes match across hosts |
| 2 | Headless first: null RSX backend + null audio | Reaches the same milestone stream as the reference (see 7.2) up to first RSX flip |
| 3 | Live graphics via Vulkan on Windows (port pending, TODO) (D3D12 legacy, unmaintained), then input (XInput/SDL2), audio (WASAPI/SDL2) | Frame on screen, pad and audio respond |
| 4 | Boot milestones in order: logos -> Bink intro (SPU-decoded) -> first-boot save -> main menu/Pod -> Introduction level -> pause menu -> level exit/save | Each milestone reached in sequence |
| 5 | Performance + frame pacing, then quality/regression gate | Stable 30 fps target, regression gate green |

Principles:

- Bring up behind small host interfaces.
- Keep LBP-specific code in `LittleBigRecomp/src/port`; push generic fixes upstream to `ps3recomp/` (shared runtime benefits all ports; must keep the regression gate green: `ps3recomp/docs/REGRESSION_GATE.md`, `python ps3recomp/tools/regress.py check --all`).
- Register LBP in `ps3recomp/tools/regress_ports.toml`; record a golden TWICE and keep the intersection (docs warn single runs bake in races).
- First run after a build is a warm-up, not a measurement.

## 7. Finding PS3-vs-Windows dissimilarities (static first)

Goal: compare the original PS3 binary against our lifted/recompiled code **statically** to find semantic and structural divergence. Dynamic tracing is secondary: use it to confirm what static analysis flags.

### 7.0 Static first - the comparison ladder

Each level lists what is compared, concrete tools/commands, what a finding looks like, and whether it is exact or heuristic. Run S1-S5 after every lifter or `ps3recomp` bump.

| Level | Compare | Tools / command | Finding looks like | Exact vs heuristic |
|---|---|---|---|---|
| **S1 Decode coverage** | Every PPU/SPU instruction word in EBOOT `.text` and in each SPU image decodes and is lifted | `ps3recomp/tools/lift_audit.py`, `ps3recomp/tools/disasm_audit.py`, `ps3recomp/tools/disasm_audit_operands.py`, `ps3recomp/tools/spu_disasm_audit.py`, `ps3recomp/tools/objdump_audit.py`; baseline `ps3recomp/scratch/lift_audit_baseline.txt`; `LittleBigRecomp/tools/relift.sh` | Unknown/unlifted/no-op'd instructions per function and global counts; diff against pinned baseline; empty stubs for branch targets outside function list; unlifted VMX. flOw example: 51,658 functions, 16,718 empty stubs, ~24,660 unlifted VMX insns (`ps3recomp/docs/GAME_PORTING_GUIDE.md`) | Exact |
| **S2 Function boundary / CFG fidelity** | Original function list (OPD via `ps3recomp/tools/ppu_loader.py` + `ps3recomp/tools/find_functions.py` heuristics) vs second opinion from Ghidra/IDA headless | `ps3recomp/tools/ghidra_analyze.py`, `ps3recomp/tools/ida_analyze.py`, `ps3recomp/tools/harness/README.md` tier 6 (`--oracle ghidra\|ida\|both`, recall/extra); `ps3recomp/tools/callgraph.py`, `ps3recomp/tools/show_func.py` | Functions missing from lifted tree, unresolved jump tables (`bctr`/`lwax`), empty stubs, unresolved indirect calls; per-function basic-block count, branch targets, direct call targets, tail calls. Feed missing ones back with `ps3recomp/tools/find_functions.py --seed-json` | Heuristic vs oracle, concrete diff |
| **S3 Per-instruction semantic equivalence** | Lifter-emitted C for each opcode form vs an independent semantic model | Options in recommended order: (1) Ghidra SLEIGH p-code `PowerPC:BE:64:64-32addr` (+AltiVec) exported per instruction vs lifter semantics via randomized-state evaluation; (2) QEMU user-mode ppc64 and/or Unicorn as executable reference for integer/FP/VMX (not Cell-exact; document deviations); (3) `ps3recomp/scratch/ppu_conformance.cpp`, `ps3recomp/tools/lift_selftest.py`, `ps3recomp/tools/spu_lift_selftest.py`; SPU: `ps3recomp/runtime/spu/tests/build_diff_test.sh` vs local RPCS3 oracle (`rpcs3/`) | Opcode x {decoded, lifted, tested, differential-passed, known-deviation} coverage gaps; mismatched result state for randomized inputs | Exact |
| **S4 Lifter-output regression diff** | Same `EBOOT.elf` lifted with two lifter revisions (or two hosts), generated C++ normalised (strip comments/timestamps, sort chunks by guest address; `--chunks N` rewrites only changed files) | Hash lifted output; keep lifted tree in a LOCAL, git-ignored scratch git repo for meaningful `git diff` on `LittleBigRecomp/src/recomp` | Any diff = intentional lifter change, review per function; host-to-host hash mismatch is a bug | Exact |
| **S5 Data-layer static checks** | Endianness and pointer correctness in generated/host code | `ps3recomp/tools/endian_audit.py`, `ps3recomp/tools/audit_guest_ptrs.py`, `ps3recomp/tools/hle_abi_audit.py`, `ps3recomp/tools/audit_entry_calls.py` and whitelists | Big-endian guest struct access via host-endian loads, host pointers leaking into guest memory, 32-bit effective-address truncation/sign-extension bugs (`ps3recomp/docs/GAME_PORTING_GUIDE.md` lesson 3) | Exact on audited patterns |
| **S6 HLE contract coverage** | Every EBOOT import stub (~307 `.lib.stub` trampolines) vs real semantics | `ps3recomp/tools/gen_hle_nids.py`, `ps3recomp/tools/nid_database.py`, `ps3recomp/tools/prx_analyzer.py --stubs`, `ps3recomp/tools/nid_from_protos.json`, `ps3recomp/docs/MODULE_STATUS.md`; compare arg counts/struct layouts to RPCS3 module definitions (read-only) and firmware ABI | Per-NID table: library, NID, name, handler status = real / stub-returns-OK / offline-model / UNRESOLVED, caller list, call-site count. Dangerous class: "stub returns CELL_OK while guest depends on out-params". Output `docs/HLE_COVERAGE_LBP.md` (to be created) | Exact inventory, heuristic risk |
| **S7 SPU-image inventory and lift fidelity** | Each SPU image (43 WWS job modules + policy module + FMOD + Bink + voice codec) vs lifted SPU code | `ps3recomp/tools/extract_spu_images.py`, `ps3recomp/tools/find_spu_functions.py`, `ps3recomp/tools/extract_jobmods.py`, `ps3recomp/tools/lift_jobmods.py`, `ps3recomp/tools/spu_ident.py`, `ps3recomp/tools/rebase_spu_elf.py`, `ps3recomp/tools/build_spu_workloads.py`, `LittleBigRecomp/tools/relift_spu.sh` | Images not statically liftable (FMOD runtime-relocated DSP plugins run through SPU interpreter via `SPU_INTERP_UNLIFTED`) = biggest semantic/perf risk surface; gaps in lifted images | Exact where lifted; inventory for the rest |
| **S8 Host-layer portability analysis** | Our own code (not lifted code) across target compilers/architectures | Compile-only matrix script: {x86_64-pc-windows-msvc clang-cl, aarch64-apple-darwin or aarch64-linux, x86_64-linux, later aarch64-none-elf devkitA64} with `-Wall -Wextra -Wconversion -Wshorten-64-to-32 -Wformat -Wcast-align -Wundef`; clang-tidy (`bugprone-*`, `portability-*`, `performance-*`), cppcheck, scan-build, optional IWYU; grep for `\blong\b`, `wchar_t`, `#ifdef _WIN32` density, `__int128`, `MAP_NORESERVE`, `SIGSEGV`, `fork`, `pthread_*` outside platform dir, `sizeof(long)`; count platform `#ifdef` blocks per file (coupling metric) | Portability warnings, platform coupling hotspots, non-portable types/syscalls; also Switch pre-flight (section 9) | Exact for emitted diagnostics; heuristic overall |
| **S9 OS/HLE logic behavioural-reference diff** | Each lv2 syscall / `cell*` function LBP uses vs RPCS3 handler semantics (READ-ONLY reference) | Manual/semi-automated checklist table in `docs/HLE_COVERAGE_LBP.md` (to be created); `ps3recomp/libs/network/sysNet.c` and HLE libs | Return-code/error-path mismatches, missing struct fields/out-params. Do not paste RPCS3 (GPL) code | Heuristic |
| **S10 Cross-binary comparison harness** | `ps3recomp/tools/compare/` (README) compares Xbox 360 vs PS3 builds. LBP1 has no 360 build, so not directly applicable | Reuse its matcher (string/const/name anchors, call-graph propagation, mnemonic histogram): (a) retail LBP1 EBOOT vs a second PS3 binary if one appears (patch/debug/proto; see `ps3recomp/docs/PROTO_BUILDS.md`); (b) idea to evaluate: original-EBOOT function units vs units recovered from lifted C++ (constant hashes, string refs, call graph, size) to flag structural divergence | Structural divergence or missing/extra function units between compared binaries | Heuristic; (b) unproven idea |

Static deliverables and baselines:

- Pin an LBP baseline for S1 (decode/unlifted counts) and fail CI on growth; regenerate only on reviewed changes.
- Keep per-level outputs reproducible from a clean checkout (except required game data/firmware); store only summaries and hashes in the repo, never lifted code or game-derived dumps.
- Record every static finding with its stable ID in `docs/DISCREPANCIES.md` (to be created / git-ignored) and coverage tables in `docs/LIFT_COVERAGE.md` / `docs/HLE_COVERAGE_LBP.md` (to be created).
- S1-S5 are the must-have static gate; S6-S10 feed triage and long-term coverage.

### 7.1 Principle: three-way triage

Oracles, strongest first: (a) RPCS3 running the same disc = PS3 truth; (b) the same lifted code on a second host (macOS arm64 port if a Mac is available, or Linux) = isolates HOST bugs; (c) the Windows build. Diff matrix:

- Windows != macOS/Linux but both == RPCS3-ish => host-layer bug (platform code, ISA numerics, Win32 semantics).
- Windows == macOS but != RPCS3 => lifter/HLE/runtime bug shared by both.

Always classify a bug into one of: **LIFTER, SPU, HLE-semantics, HOST-OS, GRAPHICS-TRANSLATION, TIMING/RACE** before fixing.

### 7.2 Dynamic confirmation (secondary - confirm what static analysis flags)

| Layer | What to compare | How | Tolerance |
|---|---|---|---|
| Static lift audits (S1-S6) | See 7.0 | Run after every `ps3recomp` bump | Exact |
| SPU instruction-level | SPU interpreter/lifted results vs RPCS3 | `ps3recomp/runtime/spu/tests/build_diff_test.sh` vs LOCAL RPCS3 checkout (`ps3recomp/runtime/spu/tests/rpcs3_oracle/`; `rpcs3/`); run on x86-64 AND arm64 (NEON vs SSE float paths bit-identical) | Exact |
| Call-sequence/milestones | Ordered first-occurrence stream of firmware imports, lv2 syscalls, RSX draw paths + counts | `ps3recomp/include/ps3emu/milestone.h`; `ps3recomp/tools/regress.py`; compare Windows run vs golden vs RPCS3 log level All (modules, NIDs, TODO/unimplemented); verdicts LOST/UNRESOLVED/DROPPED fail; `ps3recomp/tools/gen_hle_nids.py` + `ps3recomp/docs/MODULE_STATUS.md` for unimplemented NIDs (307 import stubs; `LittleBigRecomp/tools/relift.sh` references `.lib.stub`) | Exact stream |
| Guest-state | Memory dumps at named checkpoints | `FN_DUMP_AT`/`FN_DUMP_SEC` + `LittleBigRecomp/tools/memrd.py`; `PS3_DEBUG` file console `mem`/`threads`/`stat`; compare with RPCS3 memory viewer / GDB stub via `ps3recomp/tools/rpcs3_probe/` (`rsp.py`, `probe.py`, `snap_addrs.py`, `trace.py`). Data-structure level (hash selected regions), not raw heap addresses | Selected regions match |
| Function-level trace | Function entry/exit sequence | `FN_PROBE=<addrs>`, `FN_PROBE_REGS=1`, `FN_TRACE_AT`/`FN_TRACE_EXIT`; RPCS3 debugger breakpoints (`ps3recomp/tools/rpcs3_probe/bp_test.py`); `ps3recomp/tools/dwarf_line.py` only for DWARF builds (retail LBP stripped: `LittleBigRecomp/tools/fnstrings.py`, `LittleBigRecomp/tools/ppcdis.py`, `ps3recomp/tools/show_func.py`, `ps3recomp/tools/callgraph.py`) | Match function address stream |
| Rendering | Per-draw ground truth from RPCS3 RSX capture (`ps3recomp/tools/parse_rrc.py`: draw list, textures, shaders, blend state) vs our RSX draw log (`RSX_*` knobs, `RSX_TEX_LOG`/`RSX_TEX_DUMP`, `RSX_ZSAMPLE_LOG`); frame images via frame dump + scripted input (`PAD_FILE`) vs RPCS3 screenshots at same scripted point | Perceptual metric (SSIM/colour-count), never exact pixels; `ps3recomp/docs/REGRESSION_GATE.md` `--shots`. NOTE: `PS3RECOMP_METAL_FRAME_DUMP` is Metal-only; a D3D12 frame-dump equivalent likely has to be added in `ps3recomp/` (open item). Known LBP visual risks: depth/stencil clears ignore scissor, bright wedge frame, depth24 rounding, shadows, sRGB/gamma (the `ps3recomp/docs/rsx-*.md` docs) | Perceptual match |
| Audio | Final mix vs RPCS3 audio dump | `AUDIO_WAV=<file>` (raw f32le stereo 48 kHz), `AUDIO_UNDERRUN=1`; compare length/envelope/spectrum; FMOD DSP runs in SPU interpreter - verify timing | Envelope/spectrum match |
| Input/determinism | Pad scripted runs | Drive pad only via `PAD_FILE` button masks (0x4000 CROSS, 0x0008 START). Scenario files = timed pad inputs + checkpoint names, stored in repo so any host/RPCS3 can replay. Physics (WWS SPU jobs) is float-sensitive: compare level state at fixed frame counts | Deterministic state match |
| Filesystem/save | Resulting `hdd/` tree vs RPCS3 `dev_hdd0` after same scenario | PARAM.SFO binary format, directory listing order, path case, file sizes; names, sizes, hashes of non-timestamp bytes | Byte match except timestamps |
| Network | Socket call sequences | LBP single-player uses a loopback network session; compare errno/return-code sequences (`ps3recomp/libs/network/sysNet.c`; Winsock errors map to `0x80010200\|errno`, EWOULDBLOCK `0x80010223`, EINPROGRESS `0x80010224`) | Exact return sequence |
| Timing/threads | Thread scheduling/performance | Multiple runs, thread-stack dump (`threads`), hang watchdog | Statistical equivalence only; never assert exact interleavings |

### 7.3 Process for each discrepancy

1. Reproduce with a scripted scenario.
2. Classify (7.1).
3. Give every static finding a stable ID, severity (**CRASH / WRONG-OUTPUT / DRIFT / PERF**), and a link to the check that found it (S# / tool / command).
4. Build a minimal test (synthetic test in `ps3recomp/**/tests` when possible; tests must not contain game code/data).
5. Fix at the lowest shared layer.
6. Add a checkpoint/milestone so it cannot regress silently.
7. Log in `docs/DISCREPANCIES.md` (to be created / git-ignored): id, symptom, layer, root cause, fix commit, status, finding severity, check link.

## 8. Windows-specific risk checklist (classic traps, check each)

- **LLP64:** `long`/`unsigned long` are 32-bit on Windows; `wchar_t` is 16-bit; use fixed-width types for sizes/offsets (changelog #258 fixed 64-bit file sizes).
- **Compiler:** clang-cl required for `__int128`/u128 VMX types and `musttail`; MSVC-only constructs break.
- **Float/NaN/denormal:** x86 SSE vs ARM NEON differ in default-NaN sign/payload and denormal handling; PS3 VMX/SPU flush behaviour is emulated explicitly - run SPU diff test on x86-64; keep `/fp:strict`-equivalent semantics.
- **Timing:** timebase 79.8 MHz mapped from QueryPerformanceCounter; Windows `Sleep()` granularity ~1 ms/15.6 ms -> use `timeBeginPeriod(1)` or high-res waitable timers; 30 fps pacing and VSync via DXGI present.
- **Threads:** PS3 priorities 0..3071 mapped to a few Windows levels; SPURS policy modules are multi-threaded (race-prone); fibers via `CreateFiber`; TLS under MinGW vs MSVC differs (changelog #271).
- **Virtual memory:** guest has a 4 GB-reserve 32-bit address space with big-endian memory (`vm_base + addr`); `VirtualAlloc` reserve/commit semantics, overcommit and ASLR differ from `mmap`; large reserve may fail in Wine.
- **Filesystem:** Windows is case-insensitive, `\` separators, cannot delete/rename open files, `MAX_PATH`, antivirus latency on huge asset trees, no symlinks without privilege. PS3 paths are case-sensitive - log case mismatches rather than silently succeeding (could mask bugs Switch/Linux will hit).
- **Sockets:** `WSAStartup`, `WSAPoll` quirks, non-blocking connect semantics, `WSAE*` mapping (BSD+10000).
- **Graphics:** RSX->HLSL->SPIR-V translation for Vulkan (NV40 vertex/fragment programs; the legacy D3D12 path also uses the HLSL), PS3 texture swizzle/tiling, depth24 format, sRGB, MSAA (sample-resolution), render-to-texture/MRT, scissor on clears (LBP known issue). Vulkan on Windows is the preferred primary backend (TODO, section 1); D3D12 stays the reference and second renderer. D3D12 backend is older than the shared draw engine used by Metal/Vulkan - check `ps3recomp/docs/BUILDING.md` (sections on guest programs and the draw engine, `RSX_LIVE_DRAW`) and `ps3recomp/libs/video/rsx_draw_engine.h`, `ps3recomp/libs/video/rsx_draw_engine.c`, `ps3recomp/libs/video/rsx_live_draw.c` for which engine path is live; `ps3recomp/docs/RSX_GRAPHICS.md` is stale on that point. Keep new fixes in the SHARED engine, not backend-specific code, wherever possible.
- **Audio:** PS3 48 kHz f32 -> WASAPI shared mode resampling/latency; FMOD mixing via SPU.
- **Video:** Bink (`.bik`) is decoded by recompiled SPU code, not host codecs - do not "fix" it by substituting a host decoder unless behind a flag.

## 9. Switch-readiness rules (apply from day one; Phase B itself is out of scope now)

Why: Switch = aarch64 Cortex-A57, ~3.2 GB usable app RAM, devkitA64 GCC + libnx (no Win32, no D3D, no runtime shader compiler in deko3d - shaders are compiled offline with `uam` to `.dksh`; see `deko3d/README.md`: "Can I use the shader compiler inside my program? No").

1. All host-specific code goes behind the existing platform seams (`ps3recomp/runtime/platform`, `ps3recomp/docs/PLATFORM_ABSTRACTION.md` inline `#ifdef _WIN32` pattern). No Win32/D3D12/WASAPI/XInput types in LBP port code or in shared draw-engine code. New seam = one small interface (window/present, gfx backend, audio out, pad, time, thread/fiber, virtual memory, file I/O, sockets).
2. RSX: keep the `rsx_backend` callback interface (`ps3recomp/libs/video/rsx_commands.h`) and the shared register-file draw engine (`ps3recomp/libs/video/rsx_draw_engine.h`, `ps3recomp/libs/video/rsx_draw_engine.c`) as the single place game state is interpreted; a future deko3d backend should be the 4th backend after D3D12/Metal/Vulkan. Keep guest shader -> host shader translation (`ps3recomp/libs/video/rsx_vp_decompiler.c`, `ps3recomp/libs/video/rsx_fp_decompiler.c`, `ps3recomp/libs/video/rsx_shader_spirv.cpp`, `ps3recomp/libs/video/rsx_shader_msl.cpp`) able to run OFFLINE with a stable cache key (e.g. hash of microcode + state), because Switch must ship precompiled shaders. Add a tool/knob to dump every distinct LBP vertex/fragment program encountered during a full playthrough (feeds the later offline UAM step).
3. aarch64 first-class: the macOS arm64 port already proves NEON paths; keep NEON/SSE paths bit-identical and tested on both. Do not add x86-only intrinsics without a portable fallback.
4. Do not depend on clang-only features without a fallback: `musttail` SPU dispatch (`ps3recomp/runtime/spu/spu_dispatch_mt.c`) needs a switch/tail-call fallback because devkitA64 is GCC.
5. Memory budget awareness: record peak guest RAM/VRAM use and host overhead per stage; avoid unbounded caches; make caches size-configurable. Lifted code size (`--chunks 48`) matters for NRO/NSO size and load time - track binary size per commit.
6. Prefer SDL2 for window/input/audio where the ps3recomp backend allows (SDL2 exists in devkitPro portlibs) and keep the SDL2 backends building and tested on Windows too, so Switch inherits them. Pad mapping: PS3 -> Switch Joy-Con/Pro maps cleanly (Cross/Circle swap caveat: Nintendo layout).
7. No JIT, no dynamic code generation, no reliance on `mmap` tricks (`MAP_NORESERVE`, guard-page faults for MMIO) in new code unless isolated behind the virtual-memory seam; avoid dependence on SIGSEGV/SEH handlers for correctness.
8. Keep a ledger `docs/HOST_API_LEDGER.md` (to be created / git-ignored; create when first Windows-only API is added): table of every host API used on Windows -> status/equivalent on libnx/devkitPro. No new host API without a ledger row.
9. Online/PSN features: LBP's online is dead; keep offline default; do not add Windows-only network assumptions.
10. CPU budget: SPU interpreter fallback (FMOD DSP) and physics SPU jobs are the heaviest; profile and keep them behind switchable implementations (see `ps3recomp/docs/SPU_FALLBACK.md`) so a faster PPU-side replacement can be dropped in later.

## 10. Diagnostics cheat sheet

From `LittleBigRecomp/README.md` and `ps3recomp/docs/DIAGNOSTICS.md`:

- Guest tracing: `FN_PROBE` (entry/return), `FN_PROBE_REGS=1` (all GPRs), `FN_TRACE_AT`, `FN_TRACE_EXIT`.
- Dumps: `FN_DUMP_AT` / `FN_DUMP_SEC` (for `LittleBigRecomp/tools/memrd.py`).
- SPU/SPURS: `SPURS_KTRACE`, `SPU_TAGSTUCK`, `SPU_SNTRACE`.
- Graphics: `RSX_TEX_LOG`, `RSX_TEX_DUMP`, `RSX_ZSAMPLE_LOG`, `RSX_LIVE_DRAW`, `PS3RECOMP_METAL_FRAME_DUMP*` (plus `_FROM`, `_EVERY`; Metal-only).
- Audio: `AUDIO_WAV`, `AUDIO_UNDERRUN`.
- Input: `PAD_FILE`.
- Console: `PS3_DEBUG` file console (`mem`, `threads`, `stat`).
- Full knob reference: `ps3recomp/docs/DIAGNOSTICS.md` (generated).

Rules:

- Most knobs are read once at launch and cached.
- Verbose logging changes timing: do not use it for gating.
- A run right after a build is a warm-up; confirm a red with a second run.
- Facts about the build (unresolved NIDs) are trustworthy at once; facts about a run need a second run.

## 11. Tooling needed (user will install on request)

| Tool | Why | Needed for | Priority |
|---|---|---|---|
| Python 3.10+ venv with `ps3recomp/requirements.txt` | All lifting/audit/analysis scripts | S1-S10, build, stage 0-1 | Must-have |
| clang/LLVM (`clang`, `clang-cl`, `lld`, `llvm-objdump`, `clang-tidy`, `scan-build`) | Windows build (musttail/u128), static analysis | S8, stage 0 | Must-have |
| CMake 3.20+ and Ninja | Build system | Stage 0 | Must-have |
| Windows SDK/CRT via `xwin` (decided default; inside `lbp1:win-builder`) or a Windows machine/VM with Visual Studio Build Tools + clang-cl | Windows target build/validation; no native Windows machine now (section 1) | Stage 0, 3-5 | Must-have |
| Wine/Proton + vkd3d-proton | Smoke tests only; real Windows validates | Stage 0, 2-3 | Nice-to-have |
| Ghidra headless, language `PowerPC:BE:64:64-32addr` (SPU language needs a community processor module - verify availability) | Independent disassembly/CFG/SLEIGH oracle | S1, S2, S3 | Must-have |
| IDA with idalib | Optional second oracle (`ps3recomp/tools/ida_analyze.py`) | S2 | Nice-to-have |
| binutils cross objdump `powerpc64-linux-gnu-objdump`; optionally Capstone | Independent instruction decoding | S1, S3 | Must-have (objdump) |
| QEMU user-mode ppc64 and/or Unicorn | Executable reference for integer/FP/VMX semantics | S3 | Nice-to-have |
| LOCAL RPCS3 checkout (`RPCS3_SRC`, GPL, never committed; `rpcs3/` submodule present) + RPCS3 binary + own `dev_flash` + RPCS3 GDB stub | SPU differential oracle, behavioural reference, `ps3recomp/tools/rpcs3_probe/` | S3, S9, 7.2, stage 4-5 | Must-have |
| cppcheck | Extra static analysis | S8 | Nice-to-have |
| ffmpeg (optional, runtime-loaded) | cellVdec/ATRAC reference | Stage 3-4 | Nice-to-have |
| SDL2 dev package | Windows input/audio/window backend (Switch inherits) | Stage 3, section 9 | Must-have |
| devkitPro (devkitA64, libnx, deko3d, `uam`, `dekotools`) | Compile-only Switch checks | Phase B, S8 later | Nice-to-have now |
| 7-zip / PS3 tools (`ps3sce`) | Only if needed by harness | As required | Nice-to-have |

Must-have for static stages S1-S5: Python, clang/LLVM, Ghidra, powerpc64 objdump, CMake/Ninja.

Suggested install order: Python venv -> clang/LLVM + CMake/Ninja -> cross objdump + Ghidra -> local RPCS3 + `dev_flash` -> xwin SDK/CRT -> streams 1-10 optional tools. Section 4.1 Docker images bundle these tools where available. Keep all tool paths and licenses (RPCS3 GPL, Ghidra Apache-2.0) out of the repo; reference environment variables instead.

## Known status

The Vulkan package boots through the loading screen and runs the Introduction level on the user's RTX 4070 SUPER but lighting was dark and performance ~2 fps before the in-progress fixes; investigations (see docs): `docs/LOADING_STALL_ANALYSIS.md` (keyboard-poll stall fixed), `docs/RPCS3_LOADING_SCREEN_REFERENCE.md`, `docs/SPU_PERF_FIXES.md`, `docs/LOGGING.md`, `docs/VK_STATS.md`; in-flight, not yet merged: WPOS lighting fix, GPU depth/colour snapshots, shader cache/AOT pack.

## 12. Open decisions for the user (checklist)

Already decided (recorded, do not reopen):

- [x] Vulkan-only build backend; legacy D3D12 is opt-in (`make dist-win-d3d12`) and unmaintained. (decided)
- [x] LittleBigRecomp reference-only; our build glue lives in `docker/` + `docker/patches/` + `tools/`; the pipeline still copies LittleBigRecomp sources and patches them (transitional). (decided)
- [x] Patch-series approach (no forks); patches applied to `origin/lbp` snapshot. (decided)
- [x] Microsoft CRT/SDK licence consent: accepted by project owner; `ACCEPT_MSVC_LICENSE=yes` authorised (2026-12-15). (verified)

Still open:

- [ ] Whether to fork ps3recomp/LittleBigRecomp later.
- [ ] Real-GPU validation of the Vulkan backend on RTX 4070 SUPER.
- [ ] Mac second-host oracle largely replaced by `lbp1:linux-vk` and `lbp1:rpcs3`.
