#!/usr/bin/env bash
# Install PS3 firmware into the shared lbp1-rpcs3-config volume using the
# user's own disc PUP (lbp1disc/PS3_UPDATE/PS3UPDAT.PUP).
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image rpcs3
prepare_out
compose_p oracle run --rm -T --pull never rpcs3 bash /work/docker/scripts/container/rpcs3-firmware.sh "$@"
