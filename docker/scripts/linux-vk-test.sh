#!/usr/bin/env bash
# Build/test ps3recomp's Linux Vulkan backend in lbp1:linux-vk.
# The build tree lives in the RAM (tmpfs) work tree by default; LBP_TMPFS=0
# builds on disk.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

build_container_run linux-vk -- bash /work/docker/scripts/container/linux-vk-test.sh "$@"
