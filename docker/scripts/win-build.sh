#!/usr/bin/env bash
# Cross-build for Windows in lbp1:win-builder (xwin + clang-cl).
# Placeholder that runs the generic build-ps3recomp-win.sh if present, else
# prints the intended steps. Runs in the RAM (tmpfs) work tree by default;
# LBP_TMPFS=0 builds on disk.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

build_container_run win-builder -- bash /work/docker/scripts/container/win-build.sh "$@"
