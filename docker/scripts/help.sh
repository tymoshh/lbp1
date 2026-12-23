#!/usr/bin/env bash
# Print `make help` (static; no Docker daemon needed).
set -euo pipefail

cat <<'EOF'
lbp1 Docker orchestration -- make targets

  make help                 Show this help.
  make images               Build all Phase A images (profiles static/windows/
                            windows-fallback/linux/oracle; excludes Phase B).
                            Always --no-cache (fresh, predictable images).
  make image-<name>         Build one image, e.g. make image-tools,
                            make image-win-builder, make image-win-builder-mingw.
  make shell-<name>         Interactive shell in lbp1:<name> with all mounts.
  make lift                 Run LittleBigRecomp/tools/relift.sh in lbp1:tools
                            (stage/overlay paths; outputs to LittleBigRecomp/).
  make win-build            Cross-build for Windows in lbp1:win-builder
                            (placeholder: runs build-ps3recomp-win.sh if found,
                            else prints intended steps).
  make dist-win             Fresh Vulkan Windows package in ./dist/win: lift +
                            cross-build + package inside lbp1:win-builder-vk,
                            in a RAM (tmpfs) work tree. Lifted SPU per-LS
                            diagnostic probes are compiled out by default;
                            LBP_SPU_PROBES=1 keeps them in lifted code.
  make dist-win-d3d12       Legacy D3D12 package (opt-in, unmaintained).
  make linux-vk-test        Build + ctest the UNPATCHED ps3recomp submodule's
                            Vulkan backend in lbp1:linux-vk.
  make linux-vk-patched [MODE=full|compile] [BUILD_JOBS=10]
                            Compile (and, MODE=full default, ctest) the PATCHED
                            ps3recomp tree from `make patch-check` with the
                            Vulkan RSX backend in lbp1:linux-vk (lavapipe,
                            read-only tree at /work/ps3recomp, 3 cpus, nice).
                            MODE=compile builds ps3recomp_runtime only: fast
                            compile gate for Vulkan-side patches (logs in
                            out/vk-patched/).
  make wine-smoke           Run the Windows exe under Wine (smoke only).
  make rpcs3-firmware       Install /disc/PS3_UPDATE/PS3UPDAT.PUP into the
                            shared lbp1-rpcs3-config volume.
  make rpcs3-run            Run RPCS3 (PS3 oracle) on /iso/lbp1.iso.
  make static-audit         Run ps3recomp static audits in lbp1:tools
                            (lift_audit, disasm_audit, endian_audit,
                            hle_abi_audit, audit_guest_ptrs; non-fatal summary).
  make clean                Remove generated host artefacts (out/, lifted
                            trees, build dirs). CLEAN_VOLUMES=1 / CLEAN_IMAGES=1
                            also remove named volumes / lbp1:* images.

Developer workflow (zero-argument defaults; see docker/README.md cheat sheet):
  make doctor               Environment checklist: docker reachable, images,
                            free disk, RAM, disc present. Run this first.
  make pkg [OUT=out/pkg-build] [REUSE=1] [BUILD_JOBS=10]
                            Build the Windows Vulkan package into
                            OUT/pkg (6 files: exe, baseline + FAST +
                            EXPERIMENTAL launchers, README-WIN.txt,
                            EBOOT.elf.sha256) + OUT/logs in the RAM work
                            tree; prints exe sha256/size, checks CRLF and
                            marker strings. Never touches dist/.
  make wine-test [PKG=<dir>] [MINUTES=5] [ENV='A=1 B=2']
                            Wine/lavapipe smoke run of the package (lbp1:
                            wine-runner, 4 cpus): fresh hdd, CROSS held via
                            PAD_FILE, timeout MINUTES*60, prints a VERDICT
                            block + PASS/FAIL (out/wine-test/<stamp>/).
                            Default PKG: out/pkg-build/pkg if present, else
                            dist/win.
  make host-tests           ps3recomp Vulkan build + ctest + the 14 host
                            Vulkan modes (lavapipe, lbp1:linux-vk) in the
                            RAM build tree; compact pass/fail table.
  make linux-vk-patched [MODE=full|compile] [BUILD_JOBS=10]
                            Compile the PATCHED tree (from make patch-check,
                            patches applied + verified) with the Vulkan RSX
                            backend in lbp1:linux-vk; MODE=full (default) also
                            runs its ctest suite on lavapipe, MODE=compile is
                            the compile-only gate (rsx_vulkan_backend.c /
                            rsx_draw_engine.c / ps3recomp_runtime). 3 cpus max,
                            nice -n 19; logs + summary in out/vk-patched/.
  make patch-check          Apply the docker/patches stack (parsed from the
                            dist-win.sh apply_patch list) to a fresh
                            origin/lbp snapshot; per-patch OK/FAIL + checks
                            docs/PATCH_STACK.md completeness. No docker.
  make ci-tests             Run the ps3recomp tools/test_*.py + tests/test_*.py
                            suites from the patched tree (built by
                            `make patch-check`) plus the repo tools/test_*.py
                            (e.g. test_launchers.py) with CI=1; prints `N pass,
                            M fail, K skip` (0 tests = FAIL). Also host-only
                            -fsyntax-only check of the
                            patched rsx_vulkan_backend.c + rsx_draw_engine.c
                            when the host has Vulkan + SDL2 headers (SKIP
                            otherwise; linux-vk-patched is the full gate).
                            No docker.
  make fmod-gate-test       Compile and run the synthetic FMOD plugin gate test
                            (tools/fmod_gate_test.c) against the patched tree:
                            byte-equality gate decisions, knob-off inertness, the
                            confirmed-base rule, the allowlist and the cap. Seven passes
                            (knob unset, 0, 1, +ONLY=65, +MAX=1, +CONFIRM=0, +HEARTBEAT=5).
                            No docker, no game data, no game run.

Build knobs (see docker/README.md):
  LBP_TMPFS=1               (default) build in a tmpfs work tree at /tmp
                            inside the container; only outputs go to out/.
  LBP_TMPFS=0               explicit opt-out: build on disk (old behaviour).
  LBP_TMPFS_SIZE=4g        tmpfs size (must hold sources + lifted tree +
                            build objects).
  BUILD_JOBS=10              parallel compile jobs; the RAM guard reserves
                            2.2 GB per job on top of LBP_TMPFS_SIZE.
  LBP_DIST_REUSE=1          reuse the previous lift from out/dist-win-work
                            (opt-in, NOT reproducible; for developers).
  LBP_SPU_PROBES=1          keep the per-LS-access SPU diagnostics (LS watch/
                            lowread/SMC, WWS policy probes) in the lifted SPU
                            TUs; default 0 compiles them out of lifted code
                            (runtime interpreter/channels/DMA keep them).
  LBP_DRY_RUN=1             print the exact docker command, run nothing.

Image / service names (image = lbp1:<name>, build context = docker/<name>):
  tools               lbp1:tools               profile static
  ghidra              lbp1:ghidra              profiles static, oracle
  win-builder         lbp1:win-builder         profile windows   (xwin + clang-cl)
  win-builder-vk      lbp1:win-builder-vk      profile windows   (default dist-win)
  win-builder-mingw   lbp1:win-builder-mingw   profile windows-fallback (llvm-mingw)
  linux-vk            lbp1:linux-vk            profile linux
  wine-runner         lbp1:wine-runner         profile windows
  rpcs3               lbp1:rpcs3               profile oracle
  switch-dev          lbp1:switch-dev          profile phaseB    (PHASE B stub)

Examples:
  docker compose -f docker/compose.yml --profile windows build --no-cache
  docker compose -f docker/compose.yml --profile static build --no-cache tools
  BUILD_JOBS=4 LBP_TMPFS_SIZE=4g make dist-win
  LBP_RPCS3_TARGET=/disc make rpcs3-run
  make doctor && make pkg && make wine-test
  make patch-check && make ci-tests
  LBP_DRY_RUN=1 make pkg wine-test host-tests

See docker/README.md for mounts, UID mapping, SELinux notes and conventions.
EOF
