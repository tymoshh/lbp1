# lbp1 Docker environment

Docker images for the LittleBigPlanet 1 (PS3 -> Windows x86-64 now, Nintendo
Switch later) static-recompilation toolchain. Everything is driven through the
root `Makefile` (`make help`) and `docker/compose.yml`; all logic lives in
`docker/scripts/`.

Game data (`lbp1.iso`, `lbp1disc/`, `EBOOT.elf`, firmware, lifted output) is
**never** baked into an image and is **never** committed. Images only contain
tools; host data is bind-mounted at run time.

## Conventions

| Rule | Value |
|---|---|
| Image naming | `lbp1:<service>` (e.g. `lbp1:tools`, `lbp1:win-builder`) |
| Build context | `docker/<name>` **only** — one directory per image. Never build with repo-root context. |
| Repo mount | `..:/work` (repo root at `/work`) |
| Disc mounts | `../lbp1disc:/disc:ro`, `../lbp1.iso:/iso/lbp1.iso:ro` |
| Output mount | `../out:/out` (created by the wrapper scripts on the host) |
| Compiler cache | **none** — no ccache, no `lbp1-ccache` volume; every build container gets `CCACHE_DISABLE=1` and images are always built with `--no-cache` (see "Build policy") |
| RAM work tree | compiling services mount a tmpfs at `/tmp` (`LBP_TMPFS_SIZE`, default `10g`); the build scripts pass `docker run --tmpfs /tmp:exec,mode=1777,size=...` themselves and honour `LBP_TMPFS=0` |
| RPCS3/firmware volume | named volume `lbp1-rpcs3-config` at `/config` (`XDG_CONFIG_HOME=/config`, so config, `dev_flash`, `dev_hdd0` live in `/config/rpcs3/`); shared by `rpcs3`, `wine-runner` and `linux-vk` |
| Working dir | `/work` |
| User | `"${UID:-1000}:${GID:-1000}"` (the scripts export the real host UID/GID; files written to `/out` or `/work` are owned by you) |
| Privileges | never `privileged`; SELinux `label=disable` (see below) |
| Resources | per-service `cpus` / `mem_limit`, overridable via env, e.g. `WIN_BUILDER_CPUS`, `WIN_BUILDER_MEM`, `TOOLS_MEM`, `RPCS3_CPUS` |
| Profiles | `static`, `windows`, `windows-fallback`, `linux`, `oracle`, `phaseB` |

### Build contexts and `.dockerignore`

Each service has `build.context: ./<name>` under `docker/`. A repo-root
`.dockerignore` is provided only for accidental repo-root builds; Docker does
not use it for `docker/<name>` contexts (add `docker/<name>/.dockerignore` if
needed).

### Profiles

Every service has a profile, so `docker compose --profile windows build`
builds only the Windows images:

```sh
docker compose -f docker/compose.yml --profile windows build   # win-builder + wine-runner
docker compose -f docker/compose.yml --profile static build    # tools + ghidra
docker compose -f docker/compose.yml --profile linux build     # linux-vk
docker compose -f docker/compose.yml --profile oracle build    # rpcs3 (+ ghidra)
docker compose -f docker/compose.yml --profile phaseB build    # switch-dev (Phase B only)
```

`make images` builds every Phase A image (everything except `switch-dev`).

## Images

| Image | Service | Purpose | Profile(s) | Phase |
|---|---|---|---|---|
| `lbp1:tools` | `tools` | Python, ps3recomp lifter/audits, clang-tidy, powerpc64 binutils, qemu-ppc64, cppcheck | `static` | A |
| `lbp1:ghidra` | `ghidra` | Headless Ghidra analysis (PowerPC oracle) | `static`, `oracle` | A |
| `lbp1:win-builder` | `win-builder` | **Default Windows toolchain:** xwin CRT/SDK + clang-cl + lld-link + Ninja | `windows` | A |
| `lbp1:win-builder-mingw` | `win-builder-mingw` | Fallback Windows toolchain: llvm-mingw (same `docker/win-builder` context, `TOOLCHAIN=mingw`) | `windows-fallback` | A |
| `lbp1:linux-vk` | `linux-vk` | Native Linux + Vulkan on Mesa lavapipe, headless | `linux` | A |
| `lbp1:wine-runner` | `wine-runner` | Wine + DXVK + vkd3d-proton smoke tests only (real Windows validates) | `windows` | A |
| `lbp1:rpcs3` | `rpcs3` | Headless RPCS3 PS3 oracle; firmware from your own disc `PS3UPDAT.PUP` | `oracle` | A |
| `lbp1:switch-dev` | `switch-dev` | devkitA64 / libnx / deko3d stub (`FROM devkitpro/devkita64`, verifies `aarch64-none-elf-gcc --version`) | `phaseB` | **B** (not built now) |

### Microsoft CRT/SDK licence (xwin)

`lbp1:win-builder` defaults to the xwin + clang-cl toolchain and requires
`--build-arg ACCEPT_MSVC_LICENSE=yes`; it is also built with `TOOLCHAIN=xwin`.
**The licence is accepted by the project owner** (consent recorded in
`PROJECT.md`), and the build passes:

```yaml
build:
  args:
    TOOLCHAIN: xwin
    ACCEPT_MSVC_LICENSE: "yes"
```

This is mirrored in the Makefile (`WIN_BUILDER_BUILD_ARGS`) and in
`docker/scripts/build-images.sh`. xwin's prompt prints the licence URL
(verified in xwin `src/main.rs`):
<https://go.microsoft.com/fwlink/?LinkId=2086102> — the Microsoft Visual
Studio licence terms redirect. Do not remove the acceptance without the
owner's consent.

## Build policy: RAM work trees, no cache

| Knob | Default | Meaning |
|---|---|---|
| `LBP_TMPFS` | `1` | Build in a tmpfs mounted at `/tmp` inside the container (`WORK=/tmp/lbp-build`): the ps3recomp snapshot, the LittleBigRecomp copy, the lifted tree, the CMake build dir and all objects live in RAM; only the package and logs are written back to `out/`. `LBP_TMPFS=0` is the explicit opt-out (old on-disk behaviour under `/out/dist-win-work`). There is **no silent fallback** to disk. |
| `LBP_TMPFS_SIZE` | `10g` | Size of that tmpfs (docker size suffix `k`/`m`/`g`). Must hold the work tree; the compilers also run inside it. |
| `BUILD_JOBS` | `8` | Parallel compile jobs (unchanged default). |
| `LBP_DIST_REUSE` | `0` | `1` opts into reusing the previous lift in `out/dist-win-work/lifted` (written only when `REUSE=1`, validated by the `lift-info.txt` marker). **Not reproducible** — a developer convenience; the default is a fresh lift every build. |
| `LBP_SPU_PROBES` | `0` | `0` compiles the per-LS-access diagnostic probes/watchpoints (`SPU_LS_WATCH`, `SPU_LS_LOWREAD`, `SPU_SMC_WATCH`, WWS policy buffer probes) out of the lifted SPU TUs only (patch 33). Runtime interpreter/channels/DMA keep the full diagnostics; the runtime prints one `[SPU] <KNOB> requested but probes are compiled out (build with LBP_SPU_PROBES=1)` startup line when a compiled-out knob is set. `1` keeps the probes in lifted code (debugging builds). |
| `LBP_FN_PROBES` | `0` | `1` keeps the `FN_PROBE`/`FN_DUMP_AT` hooks in every lifted PPU function (slot 75). They cost time on each call, so normal builds leave them out and print one line when `FN_PROBE` is set. Changing it recompiles the lifted PPU files, no relift. |
| `LBP_DRY_RUN` | `0` | `1` prints the exact `docker run` command instead of running it. |

**Memory guard.** Before a build container starts, the host wrapper reads
`MemAvailable` from `/proc/meminfo` and requires

```
MemAvailable >= LBP_TMPFS_SIZE + BUILD_JOBS * 2.2 GB
```

If not, it aborts with a message telling you to lower `BUILD_JOBS`, lower
`LBP_TMPFS_SIZE`, or set `LBP_TMPFS=0`. It never silently switches to disk.
On hosts without `/proc/meminfo` (macOS/Windows Docker Desktop) the guard is
skipped with a notice; size the tmpfs and jobs yourself there. The same
formula sets the container's `--memory` limit, because tmpfs pages are charged
to the container cgroup. The guard is per service/workload: the Wine test
runner (`lbp1:wine-runner`) compiles nothing, so it is charged a fixed 3 GB
instead of a per-job term and its default tmpfs is `4g` (compile services keep
10g + `BUILD_JOBS` x 2.2 GB); an explicit `LBP_TMPFS_SIZE` overrides either
default. `LBP_DRY_RUN=1` still evaluates the guard, so a dry run reports what a
real run would do.

On a 30 GB shared host the default 10g tmpfs + 8 jobs needs ~27.6 GB, so the
guard will usually ask you to pick e.g. `BUILD_JOBS=4 LBP_TMPFS_SIZE=6g` (or
`LBP_TMPFS=0`). That is intended: RAM builds are fast but budgeted.

**No cache, ever.** ccache is removed from the build flow: no `CCACHE_DIR`, no
`lbp1-ccache` volume mounts, no `CMAKE_*_COMPILER_LAUNCHER=ccache`. Images
built before this policy may still contain the binary, so every build
container exports `CCACHE_DISABLE=1`. Image builds always pass `--no-cache`
(`docker compose build --no-cache`, `no_cache: true` in `docker/compose.yml`)
so images are fresh and predictable. `make clean CLEAN_VOLUMES=1` still
removes a leftover `lbp1-ccache` volume if one exists. Only the explicit
`LBP_DIST_REUSE=1` dev opt-in keeps a derived artefact between builds.

## Quick start

```sh
make help                 # list targets and images
make images               # build all Phase A images (--no-cache, takes a while)
make lift                 # run LittleBigRecomp/tools/relift.sh in lbp1:tools
make win-build            # Windows cross-build in lbp1:win-builder (see below)
make static-audit         # run ps3recomp static audits (non-fatal summary)
```

Other targets:

```sh
make shell-tools          # interactive shell with /work, /disc, /iso, /out
make image-win-builder    # build just lbp1:win-builder (xwin + accepted licence)
make image-win-builder-mingw
make linux-vk-test        # build + ctest the UNPATCHED submodule's Vulkan backend on lavapipe
make linux-vk-patched     # compile (+ ctest, MODE=full) the PATCHED tree from patch-check
                          # with the Vulkan backend on lavapipe; MODE=compile = fast gate
make rpcs3-firmware       # install /disc/PS3_UPDATE/PS3UPDAT.PUP into the named volume
make rpcs3-run            # run RPCS3 on /iso/lbp1.iso (override LBP_RPCS3_TARGET=/disc)
make wine-smoke           # run LittleBigRecomp.exe under Wine (smoke only)
make clean                # remove out/, lifted trees, build dirs (game data untouched)
make dist-win             # fresh Vulkan Windows package -> ./dist/win (RAM build)
```

Targets check that the required image exists and fail with the exact build
command if not (`make image-<name>`).

## Make target cheat sheet (developer workflow)

Every container operation is a plain `make` target: zero arguments, good
defaults, validated inputs, human error messages. `LBP_DRY_RUN=1 make <t>`
prints the exact docker command instead of running it.

| Target | What it does | Optional variables |
|---|---|---|
| `make doctor` | Checklist: docker reachable, images (`lbp1:win-builder-vk`, `wine-runner`, `linux-vk`, `tools`), free disk >= 10 GB, RAM, disc (`lbp1disc/PS3_GAME/USRDIR/EBOOT.elf`). Run first. | — |
| `make pkg` | Windows Vulkan package into `OUT/pkg` (exe, LittleBigRecomp.bat plus the FAST/EXPERIMENTAL wrapper launchers, README-WIN.txt, EBOOT.elf.sha256) + `OUT/logs`, in the RAM build tree with the memory guard. Prints exe sha256/size; verifies CRLF-only launchers/README and the patch marker strings. Never writes `dist/`. | `OUT=out/pkg-build`, `REUSE=1`, `BUILD_JOBS=8` |
| Launcher variants | The Windows package ships `LittleBigRecomp-FAST.bat` (baseline + safe-by-design fast-path opt-ins, recommended) and `LittleBigRecomp-EXPERIMENTAL.bat` (FAST + not-yet-validated knobs + extra monitoring) next to `LittleBigRecomp.bat`; both set knobs with `if not defined`, call the main .bat and return its exit code. See `README-WIN.txt` "WHICH LAUNCHER TO USE" and `docs/PATCH_STACK.md`. | - |
| `make wine-test` | Wine/lavapipe smoke run (`lbp1:wine-runner`, 4 cpus): fresh `hdd` per run, disc mounted read-only, CROSS held via `PAD_FILE`, timeout `MINUTES*60`; prints a VERDICT block (exit 124 = pass, `[CRASH]`/`[HANG]`/`FATAL` counts, crash-dir files, first/last STATS `t=`/`fr=`, `[GUEST]` lines, `pres=`/`fp50=`) and writes `out/wine-test/<stamp>/verdict.txt`. Heavy per-run cache is deleted afterwards. | `PKG=<dir>` (default `out/pkg-build/pkg` else `dist/win`), `MINUTES=5`, `ENV='A=1 B=2'` |
| `make host-tests` | ps3recomp Vulkan build + ctest + the 14 `ps3recomp_host` Vulkan modes (`PS3RECOMP_VK_GUEST_PROGRAMS=1`) on lavapipe (`lbp1:linux-vk`); build tree on tmpfs; compact table. | `BUILD_JOBS=8` |
| `make linux-vk-patched` | Compile the **patched** `ps3recomp` tree from `make patch-check` (`out/patch-check/ps3recomp`, patches applied + verified, mounted read-only at `/work/ps3recomp`) with the Vulkan RSX backend in `lbp1:linux-vk` on lavapipe. `MODE=full` (default) builds everything and runs its ctest suite; `MODE=compile` builds only `ps3recomp_runtime` (rsx_vulkan_backend.c + rsx_draw_engine.c + the rest of the Vulkan library) — the fast compile gate that catches broken Vulkan patches. Helper container: 3 cpus max, `BUILD_JOBS=3` default, `nice -n 19` inside; prints PASS/FAIL with counts and logs under `out/vk-patched/`. | `MODE=full\|compile`, `BUILD_JOBS=3`, `LBP_TMPFS=1`, `LINUX_VK_CPUS=1..3`, `LBP_PS3RECOMP_SRC=`, `LBP_LBR_SRC=`, `LBP_PATCH_CHECK_TREE=` |
| `make patch-check` | Fresh `git archive origin/lbp` of ps3recomp + LittleBigRecomp copy, applies the ordered patch list parsed from `docker/scripts/container/dist-win.sh` (single source of truth), per-patch OK/FAIL; checks every `docker/patches/*.patch` is listed in `docs/PATCH_STACK.md`. No docker. | `LBP_PS3RECOMP_SRC=`, `LBP_LBR_SRC=`, `LBP_PATCHES=` |
| `make ci-tests` | The ps3recomp `tools/test_*.py` + `tests/test_*.py` suites from the (re)patched tree of `make patch-check`, run with `CI=1` from the patched ps3recomp root, plus the repo `tools/test_*.py` (`tools/test_launchers.py`: Windows launcher CRLF/knob/call guards) from the repo root; prints `ci-tests: N pass, M fail, K skip` (skip = exit 77 or a `SKIP:` line; ZERO tests found = FAIL). Defaults `CC=clang` when `CC` is unset and clang exists. Also runs a host-only `-fsyntax-only` check of the patched `rsx_vulkan_backend.c` + `rsx_draw_engine.c` when the host has Vulkan + SDL2 headers; otherwise SKIPs with the missing headers named (use `make linux-vk-patched MODE=compile` in `lbp1:linux-vk`). No docker. | `LBP_CI_TEST_TIMEOUT=300`, `LBP_VULKAN_INCLUDE=`, `CC=` |
| `make fmod-gate-test` | Compile (`-DSPU_LS_NO_PROBES`, linked with `runtime/platform/win32_compat.c` for the Linux VirtualQuery shim) and run `tools/fmod_gate_test.c` (synthetic content/gate test for the FMOD plugin lift path, patches 34 + 39) against the patched tree, in eight passes: knob unset, knob `0` (must be off), knob `1`, `+PS3_FMOD_LIFT_ONLY=65`, `+PS3_FMOD_LIFT_MAX=1`, `+PS3_FMOD_LIFT_CONFIRM=0`, `+PS3_FMOD_LIFT_HEARTBEAT=5`, `+PS3_FMOD_LIFT_VERIFY=1`; includes unaligned direct-LS-store span invalidation, per-context no-serve/no-poison, patch-39 GET/GETLLAR/PUTLLC replay, pairing-guard negative controls (extra/missing/reordered/mis-sized GET, wrong EA/LSA/tag with unchanged guest RAM) and RdDec/EventStat replay + extra/reordered read negatives + wrong-WrEventAck(1) then EventStat read negative + isolated guard negatives (direct event_status flip = rdch_state; extra non-pending ack = evw_count) + >64-ack overflow inconclusive/refund checks. No docker, no game data, no game run. | `CC=clang`, `LBP_FMOD_TEST_OUT=` |

Typical loop:

```sh
make doctor            # environment ok?
make patch-check       # patch stack sane? (no docker)
make ci-tests          # tool tests (no docker)
make pkg               # build the package (RAM tree, ~30 min fresh lift)
make wine-test         # 5-minute lavapipe smoke run + verdict
```

### `make lift`

`LittleBigRecomp/tools/relift.sh` expects, relative to its working directory:

* `ps3recomp/` inside LittleBigRecomp — the nested `LittleBigRecomp/ps3recomp/`
  is an **empty** nested submodule; the real runtime is top-level `ps3recomp/`;
* `game/EBOOT.elf` — the decrypted EBOOT, supplied on your disc tree as
  `lbp1disc/PS3_GAME/USRDIR/EBOOT.elf`;
* `disc/PS3_GAME/USRDIR` for the SPU jobmod extraction (`relift_spu.sh`);
* `tools/` (`add_fn_trace.py`, `relift_spu.sh`) and output dirs
  `src/recomp`, `src/gen`, `src/spu_gen`, `analysis/`.

`docker/scripts/container/relift.sh` creates a staging tree under
`/work/out/relift-stage` with symlinks for all inputs (`ps3recomp -> /work/ps3recomp`,
`tools -> /work/LittleBigRecomp/tools`, `disc -> /disc`,
`game/EBOOT.elf -> /disc/PS3_GAME/USRDIR/EBOOT.elf`), runs the unmodified
`relift.sh` there, then moves the generated outputs into
`LittleBigRecomp/src/{recomp,gen,spu_gen}` and `LittleBigRecomp/analysis/`
(git-ignored by both `.gitignore` files). **No tracked submodule files are
modified and no submodule change is needed.** The derived `game/` and nested
`ps3recomp/` paths never exist in the real submodule; an optional upstream
cleanup would be to let `relift.sh` read `PS3RECOMP_DIR` / `GAME_DIR` from
the environment.

### `make linux-vk-patched`

`make linux-vk-test` builds the **unpatched** `ps3recomp/` submodule (the
pinned checkout), so Vulkan-side patches in `docker/patches/ps3recomp-lbp-*.patch`
were never compiled or tested on lavapipe. `make linux-vk-patched` closes that
gap (the gap found when `ps3recomp-lbp-vkdirect.patch` did not even compile and
still passed CI):

1. It refreshes/uses the same **verified patched tree** as `make patch-check`
   (`out/patch-check/ps3recomp`, built by `patchstack_build_tree`: every
   `apply_patch` from `dist-win.sh`, reverse-checked, target-checked and
   sentinel-checked; honoured overrides: `LBP_PS3RECOMP_SRC`, `LBP_LBR_SRC`,
   `LBP_PATCH_CHECK_TREE`, `LBP_PATCHES`, `LBP_DISTWIN_SH`). If the tree cannot
   be built/verified the target fails instead of compiling an unpatched tree.
2. It mounts that tree read-only at `/work/ps3recomp` in `lbp1:linux-vk`
   (Mesa lavapipe, headless) and configures it with the same flags as the
   existing Vulkan target: `-DCMAKE_BUILD_TYPE=Release
   -DPS3RECOMP_RSX_VULKAN=ON -DPS3RECOMP_BUILD_TESTS=ON`. The build tree lives
   in the RAM (tmpfs) work tree (`LBP_TMPFS=1`, default) or under
   `out/vk-patched/build` (`LBP_TMPFS=0`); logs and `summary.txt` are written
   to `out/vk-patched/`.
3. `MODE=full` (default) builds all targets and runs `ctest` on lavapipe,
   printing the pass/fail counts; `MODE=compile` builds only
   `ps3recomp_runtime` (which compiles `libs/video/rsx_vulkan_backend.c`,
   `libs/video/rsx_draw_engine.c` and the rest of the Vulkan library) and
   asserts both object files were produced — the fast compile gate. The script
   also verifies patch sentinels in the mounted tree (`PS3RECOMP_VK_BATCH`,
   `rsx_bisect_on`) and records the sha256 of the two key source files in
   `out/vk-patched/summary.txt`.

Helper container rules: `--cpus 3` (or lower via `LINUX_VK_CPUS`, values > 3
are rejected), `BUILD_JOBS=3` default (override e.g. `BUILD_JOBS=2`), `nice -n
19` for configure/build/ctest, and the standard RAM guard from `_common.sh`.
Host-only `make ci-tests` runs both `tools/test_*.py` and `tests/test_*.py`
(so the CMake-registered `tests/test_spu_fnms_zero_extended.py` is covered
too), defaulting `CC=clang` when `CC` is unset and clang exists. It also runs
a compile-only syntax check of the patched `rsx_vulkan_backend.c` +
`rsx_draw_engine.c` when the host has Vulkan + SDL2 headers, and SKIPs with
an explicit message otherwise (`make linux-vk-patched MODE=compile` is the
authoritative gate in that case).

### `make dist-win`

`docker/scripts/dist-win.sh` (host) checks the RAM guard, then starts
`lbp1:win-builder-vk` (or `win-builder` for `LBP_RSX_BACKEND=d3d12`) with an
explicit `docker run --tmpfs /tmp:exec,mode=1777,size=$LBP_TMPFS_SIZE`.
`docker/scripts/container/dist-win.sh` stages the `ps3recomp` snapshot
(`git archive` of `origin/lbp` plus the portability patches), the
`LittleBigRecomp` copy and a **fresh** lift in `/tmp/lbp-build/dist-win-work`,
cross-compiles there, and writes only the package (`out/dist-win`) and logs
(`out/dist-win-work/{lift,configure}.log`, `build-info.txt`) back to `/out`.
The host wrapper copies `out/dist-win` to `dist/win`. With `LBP_TMPFS=0` the
work tree is `out/dist-win-work` on disk again. With `LBP_DIST_REUSE=1` the
lifted tree and its `lift-info.txt` marker are kept in
`out/dist-win-work/lifted` and reused when the marker matches (EBOOT sha256,
ps3recomp commit, patch-set hash, knobs); this is an explicit developer
opt-in and is not a reproducible build.

### `make win-build`

`docker/scripts/container/win-build.sh` looks for a generic
`build-ps3recomp-win.sh` (image `PATH`, `/work/docker/scripts/`,
`/work/docker/win-builder/`, `/usr/local/bin/`, …) and runs it if present.
Until that script exists it prints the intended xwin + clang-cl + Ninja steps
and exits successfully **without building**. One known gap the generic script
must handle: `LittleBigRecomp/CMakeLists.txt` hard-codes
`${CMAKE_CURRENT_SOURCE_DIR}/ps3recomp`, which is empty; overlay/link
`/work/ps3recomp` there from a staging tree (like the relift wrapper) or pass
a small `PS3RECOMP_DIR` change upstream.

### `make static-audit`

Runs the five `ps3recomp/tools` audits in `lbp1:tools` with explicit paths
into the lifted tree / disc / `rpcs3` oracle:

| Audit | Command shape |
|---|---|
| `lift_audit.py` | `--elf /disc/.../EBOOT.elf --functions LittleBigRecomp/analysis/functions.json --recomp-dir LittleBigRecomp/src/recomp --baseline ps3recomp/scratch/lift_audit_baseline.txt` |
| `disasm_audit.py` | `<EBOOT.elf>` (Capstone cross-check) |
| `endian_audit.py` | `--libs-root /work/ps3recomp/libs --whitelist tools/endian_audit_whitelist.txt` |
| `hle_abi_audit.py` | `--libs /work/ps3recomp/libs --oracle /work/rpcs3/rpcs3/Emu/Cell/Modules --whitelist tools/hle_abi_audit_whitelist.txt --json out/static-audit/hle_abi_audit.json` |
| `audit_guest_ptrs.py` | `/work/ps3recomp/libs` |

Each log is saved under `out/static-audit/<name>.log`. Failures are
**non-fatal**: all five run, a summary table is printed at the end, and the
target exits 0. Run `make lift` first so `lift_audit` has a lifted tree.

### RPCS3 oracle and firmware

```sh
make rpcs3-firmware    # rpcs3 --installfw /disc/PS3_UPDATE/PS3UPDAT.PUP
make rpcs3-run         # defaults to /iso/lbp1.iso; LBP_RPCS3_TARGET=/disc for extracted tree
```

Firmware is installed from your own disc (`lbp1disc/PS3_UPDATE/PS3UPDAT.PUP`)
into the `lbp1-rpcs3-config` volume at `/config/rpcs3/dev_flash`; it is never
copied into an image or committed. `wine-runner` and `linux-vk` see the same
volume as `PS3_DEV_FLASH=/config/rpcs3/dev_flash`. Extra RPCS3 flags:
`LBP_RPCS3_ARGS="--no-gui"`. Without `DISPLAY` the wrapper uses `xvfb-run`
when available.

## Commit conventions

Agents commit after each reviewed major change as `claude <noreply@anthropic.com>`
with the trailer `Co-authored-by: tymoshh <tymoshh@github>`. Stage explicit
paths only — **never** `git add -A` — and never commit game data (`lbp1.iso`,
`lbp1disc/`, `EBOOT.elf`, `EBOOT.BIN`, `*.PUP`, `game/`, `disc/`, `dev_flash/`,
lifted trees, dumps).

## Adding an image

1. Create `docker/<name>/Dockerfile` (and `.dockerignore` if it needs one).
   Keep the context `docker/<name>`; never copy the repo or game data in.
2. Add a service to `docker/compose.yml` using the `x-image-defaults` anchor:
   `image: lbp1:<name>`, `profiles: ["<profile>"]`,
   `build: { context: ./<name>, no_cache: true }`, the standard mounts, env
   (`CCACHE_DISABLE: "1"`, no ccache) and any named volume, plus
   `cpus`/`mem_limit` with `${<NAME>_CPUS:-N}` / `${<NAME>_MEM:-...}`. If the
   image compiles, add the `tmpfs: ["/tmp:exec,mode=1777,size=${LBP_TMPFS_SIZE:-10g}"]` entry.
3. Add `<name>` to `known_services` and `service_profile` in
   `docker/scripts/_common.sh`, to `IMAGES` in the root `Makefile`, and to the
   table/help in this README + `docker/scripts/help.sh`. Add it to the `all`
   loop in `docker/scripts/build-images.sh` if it is a Phase A image.
4. `docker compose -f docker/compose.yml config` must parse cleanly, and
   `make image-<name>` / `make shell-<name>` must work.

## SELinux and permissions (this host is RHEL-like)

Facts measured on this host (2026-12-15):

* `getenforce` = `Enforcing`.
* `docker info` lists only `seccomp` and `cgroupns` under Security Options
  (no SELinux option); container processes run as
  `system_u:system_r:spc_t:s0`.
* Plain bind mounts (both read-only and read-write, **without `:z`**) work:
  the container reads `lbp1disc/` and writes files into a host directory,
  owned by the host UID (`1000:1000`).
* Adding `:z` was a no-op here (`ls -Z` labels stayed `user_home_t`), and on a
  truly SELinux-enabled Docker daemon `:z` would recursively relabel the host
  source to `container_file_t` — including the whole repo and the 7.7 GB
  `lbp1.iso` / multi-GB `lbp1disc/`.

**Decision:** compose services set `security_opt: [label=disable]` and no bind
mount carries `:z`/`:Z`. This:
* avoids any relabelling of `lbp1.iso`, `lbp1disc/`, the repo or `out/` (and
  never needs a restorecon afterwards);
* makes read-only game-data mounts (`../lbp1disc:/disc:ro`,
  `../lbp1.iso:/iso/lbp1.iso:ro`) accessible even on an SELinux-confined
  daemon without relabelling the source;
* costs SELinux confinement for the container. These are local, non-privileged
  developer tool containers; `label=disable` is an acceptable trade-off. If
  you want confinement, relabel only disposable writable trees (e.g.
  `out/`) with `:z` and keep `label=disable` for services that mount the ISO /
  disc read-only; never relabel `lbp1.iso`/`lbp1disc/` just to read them.

Other permission notes:

* **Files written to `/out` are owned by you** via `user: "${UID:-1000}:${GID:-1000}"`
  and the scripts exporting the real host `UID`/`GID`. If `out/` does not
  exist Docker would create it as root; the wrapper scripts `mkdir -p out`
  first (do the same if calling compose directly).
* **Named volume** `lbp1-rpcs3-config` is created by Docker; `/config` is
  populated by RPCS3 running as your UID. (No `lbp1-ccache`: ccache is not
  used; `make clean CLEAN_VOLUMES=1` removes an old one if present.)
* **`bwrap`/rootless Docker** may remap UIDs; set `UID=... GID=...` in the
  environment manually only if you know your mapping (`user:` reads
  `UID`/`GID`; the scripts export the real host values).
* **Wine on Linux** cannot create Windows symlinks without privileges; the
  smoke script creates a host-side `out/hdd/PS3_GAME -> /disc/PS3_GAME`
  symlink (Linux side) instead of a Windows one; `PS3_VFS_ROOT` points there.
* **Phase B (`switch-dev`)** is a stub only. `make images` skips it; build it
  explicitly (`make image-switch-dev`) only when Phase B starts (needs network
  access to pull `devkitpro/devkita64`).
