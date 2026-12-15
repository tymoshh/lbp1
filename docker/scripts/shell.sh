#!/usr/bin/env bash
# Interactive shell inside an lbp1 image with the standard mounts.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

if [ $# -lt 1 ] || [ -z "${1:-}" ]; then
  echo "Usage: $(basename "$0") <service>" >&2
  echo "Services: $(known_services | tr '\n' ' ')" >&2
  exit 2
fi

service="$1"
profile="$(service_profile "$service")" || {
  echo "ERROR: unknown service '$service'. Known: $(known_services | tr '\n' ' ')" >&2
  exit 2
}

require_image "$service"
prepare_out
ensure_ccache_volume "$service"

# Use bash if the image has it, else sh; --entrypoint avoids image entrypoints
# intended for batch commands.
shell_cmd='if command -v bash >/dev/null 2>&1; then exec bash -l; else exec sh -l; fi'
if [ -t 0 ] && [ -t 1 ]; then
  compose_p "$profile" run --rm --pull never --entrypoint /bin/sh "$service" -c "$shell_cmd"
else
  compose_p "$profile" run --rm -T --pull never --entrypoint /bin/sh "$service" -c "$shell_cmd"
fi
