#!/usr/bin/env bash
# Smoke-run the Windows build under Wine in lbp1:wine-runner (never the
# validation authority; real Windows validates).
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image wine-runner
prepare_out
compose_p windows run --rm -T --pull never wine-runner bash /work/docker/scripts/container/wine-smoke.sh "$@"
