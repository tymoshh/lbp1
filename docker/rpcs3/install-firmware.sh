#!/usr/bin/env bash
# Install PS3 firmware from the user's own disc PUP into RPCS3's dev_flash
# (inside the persistent lbp1-rpcs3-config volume; with the compose layout
# XDG_CONFIG_HOME=/config, dev_flash is /config/rpcs3/dev_flash).
#
# Usage:
#   install-firmware.sh [PATH_TO_PS3UPDAT.PUP]
# Default PUP path: /disc/PS3_UPDATE/PS3UPDAT.PUP
#
# Notes:
#  - This is done at RUN time, never at image build time (no firmware is baked
#    into lbp1:rpcs3).
#  - RPCS3 --headless --installfw works without a display/GUI (QCoreApplication);
#    no firmware is needed to run this command.
#  - The PUP on an original 2010 LBP1 disc is old (probably 3.x): RPCS3 warns
#    about old firmware only in GUI mode, so headless installs it as-is.
#    Some games requiring newer firmware modules may still need a newer PUP.
set -uo pipefail

FW_TIMEOUT="${FW_TIMEOUT:-600}"
case "$FW_TIMEOUT" in (*[!0-9]*|'') echo "ERROR: FW_TIMEOUT must be an integer number of seconds: '$FW_TIMEOUT'" >&2; exit 2;; esac

PUP="${1:-/disc/PS3_UPDATE/PS3UPDAT.PUP}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rpcs3"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/rpcs3"
DEV_FLASH="$CONFIG_DIR/dev_flash"
SEED_DIR="/usr/local/share/rpcs3-oracle/config"
LOG_FILE="$CACHE_DIR/RPCS3.log"

if ! mkdir -p "$CONFIG_DIR/GuiConfigs" "$CACHE_DIR"; then
    echo "ERROR: could not create config/cache directories under $CONFIG_DIR and $CACHE_DIR" >&2
    exit 1
fi
if [ ! -f "$CONFIG_DIR/vfs.yml" ] && [ -f "$SEED_DIR/vfs.yml" ]; then
    if ! cp "$SEED_DIR/vfs.yml" "$CONFIG_DIR/vfs.yml"; then
        echo "ERROR: failed to copy $SEED_DIR/vfs.yml to $CONFIG_DIR/vfs.yml" >&2
        exit 1
    fi
    if [ ! -s "$CONFIG_DIR/vfs.yml" ]; then
        echo "ERROR: seeded $CONFIG_DIR/vfs.yml is missing or empty" >&2
        exit 1
    fi
fi

if [ ! -f "$PUP" ]; then
    echo "ERROR: firmware PUP not found: $PUP" >&2
    echo "Mount the game disc read-only at /disc (PS3_UPDATE/PS3UPDAT.PUP), or pass the PUP path." >&2
    exit 2
fi
if ! PUP_SIZE=$(stat -c %s "$PUP" 2>/dev/null) || [ -z "$PUP_SIZE" ] || [ "$PUP_SIZE" -le 0 ]; then
    echo "ERROR: cannot stat firmware PUP or file is empty: $PUP" >&2
    exit 2
fi

echo "==> Installing PS3 firmware from: $PUP ($PUP_SIZE bytes)"
echo "==> RPCS3 config dir: $CONFIG_DIR (dev_flash -> $DEV_FLASH)"

# RPCS3 --headless aborts (SIGABRT) on fatal errors instead of returning a
# useful exit code, and installs successfully by returning 0; do not use
# `set -e` around it.  Capture combined output for the report.
OUTPUT_FILE="$CACHE_DIR/firmware-install-$(date +%Y%m%d_%H%M%S).log"
set +e
timeout "$FW_TIMEOUT" rpcs3 --headless --installfw "$PUP" 2>&1 | tee "$OUTPUT_FILE"
rc=${PIPESTATUS[0]}
echo "==> rpcs3 --headless --installfw exit code: $rc"
if [ "$rc" -eq 124 ]; then
    echo "ERROR: firmware installation timed out after ${FW_TIMEOUT}s (FW_TIMEOUT=$FW_TIMEOUT); partial dev_flash may exist under $DEV_FLASH" >&2
    echo "--- last 40 lines of installer output ($OUTPUT_FILE) ---" >&2
    tail -n 40 "$OUTPUT_FILE" >&2 || true
    exit 124
fi
if ! stat -c %s "$OUTPUT_FILE" >/dev/null 2>&1; then
    echo "ERROR: installer output log missing after rpcs3 run: $OUTPUT_FILE" >&2
    exit 1
fi

# Success is defined by the installed firmware tree, not the exit code.
VERSION_FILE="$DEV_FLASH/vsh/etc/version.txt"
VERSION_SIZE=0
[ -f "$VERSION_FILE" ] && VERSION_SIZE=$(stat -c %s "$VERSION_FILE" 2>/dev/null || echo 0)
if [ -f "$VERSION_FILE" ] && [ "${VERSION_SIZE:-0}" -gt 0 ] && [ -d "$DEV_FLASH/sys/external" ] && [ -f "$DEV_FLASH/sys/external/liblv2.sprx" ]; then
    RAW_VERSION="$(head -n 1 "$VERSION_FILE" 2>/dev/null | tr -d '\r')"
    if [ -z "$RAW_VERSION" ]; then
        echo "ERROR: $VERSION_FILE is empty" >&2
        exit 1
    fi
    echo "==> Firmware install succeeded."
    echo "==> version.txt: $RAW_VERSION"
    if command -v rpcs3 >/dev/null 2>&1; then
        FWVER="$(rpcs3 --headless --version 2>&1 >/dev/null | grep -m1 'Firmware version' || true)"
        [ -n "$FWVER" ] && echo "==> $FWVER"
    fi
    echo "==> dev_flash: $DEV_FLASH ($(find "$DEV_FLASH" -type f 2>/dev/null | wc -l) files, $(du -sh "$DEV_FLASH" 2>/dev/null | cut -f1))"
    echo "==> key file: $DEV_FLASH/sys/external/liblv2.sprx $([ -f "$DEV_FLASH/sys/external/liblv2.sprx" ] && echo present || echo MISSING)"
    echo "==> To expose this dev_flash to another container:"
    echo "      docker run --rm -v lbp1-rpcs3-config:/config:ro -e PS3_DEV_FLASH=/config/rpcs3/dev_flash ..."
    echo "==> container dev_flash path: $(dev-flash-path.sh 2>/dev/null || echo "$DEV_FLASH")"
    echo "==> (RPCS3 aborts during headless teardown after a successful install; that SIGABRT is expected/harmless.)"
    exit 0
fi

echo "ERROR: firmware installation did not produce $VERSION_FILE" >&2
if [ -f "$LOG_FILE" ]; then
    echo "--- last 60 lines of $LOG_FILE ---" >&2
    tail -n 60 "$LOG_FILE" >&2
fi
echo "--- last 40 lines of installer output ($OUTPUT_FILE) ---" >&2
tail -n 40 "$OUTPUT_FILE" >&2
exit 1
