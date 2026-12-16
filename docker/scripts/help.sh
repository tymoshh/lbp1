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
                            in a RAM (tmpfs) work tree.
  make dist-win-d3d12       Legacy D3D12 package (opt-in, unmaintained).
  make linux-vk-test        Build + ctest ps3recomp Vulkan backend in lbp1:linux-vk.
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

Build knobs (see docker/README.md):
  LBP_TMPFS=1               (default) build in a tmpfs work tree at /tmp
                            inside the container; only outputs go to out/.
  LBP_TMPFS=0               explicit opt-out: build on disk (old behaviour).
  LBP_TMPFS_SIZE=10g        tmpfs size (must hold sources + lifted tree +
                            build objects).
  BUILD_JOBS=8              parallel compile jobs; the RAM guard reserves
                            2.2 GB per job on top of LBP_TMPFS_SIZE.
  LBP_DIST_REUSE=1          reuse the previous lift from out/dist-win-work
                            (opt-in, NOT reproducible; for developers).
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
  BUILD_JOBS=4 LBP_TMPFS_SIZE=6g make dist-win
  LBP_RPCS3_TARGET=/disc make rpcs3-run

See docker/README.md for mounts, UID mapping, SELinux notes and conventions.
EOF
