#!/usr/bin/env bash
# Build/test ps3recomp's Linux Vulkan backend in lbp1:linux-vk.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image linux-vk
prepare_out
ensure_ccache_volume linux-vk
compose_p linux run --rm -T --pull never linux-vk bash /work/docker/scripts/container/linux-vk-test.sh "$@"
