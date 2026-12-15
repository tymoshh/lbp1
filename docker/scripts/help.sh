#!/usr/bin/env bash
# Print `make help` (static; no Docker daemon needed).
set -euo pipefail

cat <<'EOF'
lbp1 Docker orchestration -- make targets

  make help                 Show this help.
  make images               Build all Phase A images (profiles static/windows/
                            windows-fallback/linux/oracle; excludes Phase B).
  make image-<name>         Build one image, e.g. make image-tools,
                            make image-win-builder, make image-win-builder-mingw.
  make shell-<name>         Interactive shell in lbp1:<name> with all mounts.
  make lift                 Run LittleBigRecomp/tools/relift.sh in lbp1:tools
                            (stage/overlay paths; outputs to LittleBigRecomp/).
  make win-build            Cross-build for Windows in lbp1:win-builder
                            (placeholder: runs build-ps3recomp-win.sh if found,
                            else prints intended steps).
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

Image / service names (image = lbp1:<name>, build context = docker/<name>):
  tools               lbp1:tools               profile static
  ghidra              lbp1:ghidra              profiles static, oracle
  win-builder         lbp1:win-builder         profile windows   (xwin + clang-cl)
  win-builder-mingw   lbp1:win-builder-mingw   profile windows-fallback (llvm-mingw)
  linux-vk            lbp1:linux-vk            profile linux
  wine-runner         lbp1:wine-runner         profile windows
  rpcs3               lbp1:rpcs3               profile oracle
  switch-dev          lbp1:switch-dev          profile phaseB    (PHASE B stub)

Examples:
  docker compose -f docker/compose.yml --profile windows build
  docker compose -f docker/compose.yml --profile static build tools
  LBP_RPCS3_TARGET=/disc make rpcs3-run

See docker/README.md for mounts, UID mapping, SELinux notes and conventions.
EOF
