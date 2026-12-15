#!/usr/bin/env bash
# Cross-build for Windows in lbp1:win-builder (xwin + clang-cl).
# Placeholder that runs the generic build-ps3recomp-win.sh if present, else
# prints the intended steps.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image win-builder
prepare_out
ensure_ccache_volume win-builder
compose_p windows run --rm -T --pull never win-builder bash /work/docker/scripts/container/win-build.sh "$@"
