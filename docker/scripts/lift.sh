#!/usr/bin/env bash
# Run LittleBigRecomp/tools/relift.sh inside lbp1:tools.
# All staging/path-overlay logic lives in docker/scripts/container/relift.sh.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

require_image tools

if [ ! -f "$ROOT_DIR/lbp1disc/PS3_GAME/USRDIR/EBOOT.elf" ]; then
  cat >&2 <<EOF
ERROR: decrypted EBOOT not found at lbp1disc/PS3_GAME/USRDIR/EBOOT.elf.
This host-side file is bind-mounted read-only at /disc. Supply your own
extracted/decrypted disc tree (see LittleBigRecomp/README.md).
EOF
  exit 1
fi

prepare_out
compose_p static run --rm -T --pull never tools bash /work/docker/scripts/container/relift.sh
