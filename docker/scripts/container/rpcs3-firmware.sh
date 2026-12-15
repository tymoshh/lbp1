#!/usr/bin/env bash
# Runs INSIDE lbp1:rpcs3. Installs firmware from /disc/PS3_UPDATE/PS3UPDAT.PUP
# into /config/rpcs3/dev_flash (named volume lbp1-rpcs3-config).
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

PUP="${LBP_FIRMWARE_PUP:-/disc/PS3_UPDATE/PS3UPDAT.PUP}"
if [ ! -f "$PUP" ]; then
  cat >&2 <<EOF
ERROR: firmware PUP not found at $PUP.
Expected your own disc firmware at lbp1disc/PS3_UPDATE/PS3UPDAT.PUP
(bind-mounted read-only at /disc).
EOF
  exit 1
fi

mkdir -p /config
if [ -d /config/rpcs3/dev_flash ] && [ -n "$(ls -A /config/rpcs3/dev_flash 2>/dev/null)" ]; then
  echo "==> PS3 firmware already installed in /config/rpcs3/dev_flash; nothing to do."
  exit 0
fi

echo "==> Installing PS3 firmware from $PUP (into /config/rpcs3/dev_flash)"
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
  xvfb-run -a env QT_QPA_PLATFORM=xcb "$RPCS3" --installfw "$PUP"
else
  env QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" "$RPCS3" --installfw "$PUP"
fi

if [ ! -d /config/rpcs3/dev_flash ] || [ -z "$(ls -A /config/rpcs3/dev_flash 2>/dev/null)" ]; then
  echo "ERROR: firmware install did not populate /config/rpcs3/dev_flash." >&2
  exit 1
fi
echo "==> Firmware installed in /config/rpcs3/dev_flash."
