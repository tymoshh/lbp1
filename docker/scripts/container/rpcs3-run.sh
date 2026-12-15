#!/usr/bin/env bash
# Runs INSIDE lbp1:rpcs3. Usage:
#   make rpcs3-run
#   LBP_RPCS3_TARGET=/disc LBP_RPCS3_ARGS="--no-gui" bash docker/scripts/rpcs3-run.sh
set -euo pipefail

find_rpcs3() {
  if [ -n "${RPCS3_BIN:-}" ] && [ -x "${RPCS3_BIN:-}" ]; then
    printf '%s\n' "$RPCS3_BIN"
    return 0
  fi
  local cand
  for cand in \
    /usr/local/bin/rpcs3 \
    /usr/bin/rpcs3 \
    /opt/rpcs3/rpcs3 \
    /opt/rpcs3/bin/rpcs3 \
    /opt/rpcs3/AppRun \
    /opt/rpcs3/rpcs3.AppImage \
    /opt/RPCS3/rpcs3 \
    /opt/RPCS3/AppRun; do
    if [ -x "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  if command -v rpcs3 >/dev/null 2>&1; then
    command -v rpcs3
    return 0
  fi
  return 1
}

if ! RPCS3="$(find_rpcs3)"; then
  echo "ERROR: rpcs3 binary not found in lbp1:rpcs3. Set RPCS3_BIN to its path." >&2
  exit 1
fi

if [ ! -d /config/rpcs3/dev_flash ] || [ -z "$(ls -A /config/rpcs3/dev_flash 2>/dev/null)" ]; then
  echo "WARNING: firmware not installed in /config/rpcs3/dev_flash; run 'make rpcs3-firmware' first." >&2
fi

TARGET="${LBP_RPCS3_TARGET:-/iso/lbp1.iso}"
if [ ! -e "$TARGET" ]; then
  echo "ERROR: RPCS3 target not found: $TARGET" >&2
  exit 1
fi

ARGS=()
if [ -n "${LBP_RPCS3_ARGS:-}" ]; then
  # Intentional word splitting of a user-supplied argument string.
  read -r -a ARGS <<< "$LBP_RPCS3_ARGS"
fi

echo "==> RPCS3: $RPCS3 ${ARGS[*]:-} $TARGET $*"
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
  exec xvfb-run -a "$RPCS3" "${ARGS[@]}" "$TARGET" "$@"
elif [ -z "${DISPLAY:-}" ]; then
  exec env QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" "$RPCS3" "${ARGS[@]}" "$TARGET" "$@"
else
  exec "$RPCS3" "${ARGS[@]}" "$TARGET" "$@"
fi
