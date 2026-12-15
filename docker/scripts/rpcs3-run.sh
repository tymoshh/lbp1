#!/usr/bin/env bash
# Run the PS3 oracle (RPCS3) in lbp1:rpcs3 against the disc image/tree.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image rpcs3
prepare_out
compose_p oracle run --rm -T --pull never rpcs3 bash /work/docker/scripts/container/rpcs3-run.sh "$@"
