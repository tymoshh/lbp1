#!/usr/bin/env bash
# Run ps3recomp's static audit scripts in lbp1:tools. Failures are non-fatal
# and summarised at the end by container/static-audit.sh.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image tools
prepare_out
compose_p static run --rm -T --pull never tools bash /work/docker/scripts/container/static-audit.sh
