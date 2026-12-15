#!/usr/bin/env bash
# Print the extracted dev_flash path produced by install-firmware.sh.
#
# With the compose environment (XDG_CONFIG_HOME=/config, named volume
# lbp1-rpcs3-config mounted at /config) the firmware lives at
#   /config/rpcs3/dev_flash        (volume-relative: rpcs3/dev_flash)
# Other containers mounting the same volume at /config use:
#   docker run --rm -v lbp1-rpcs3-config:/config:ro \
#       -e PS3_DEV_FLASH=/config/rpcs3/dev_flash my-other-image
# On a host with the docker CLI, this script prints the volume's host
# Mountpoint path instead (prefer the named-volume mount for portability).
set -euo pipefail

VOL="${1:-lbp1-rpcs3-config}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rpcs3"
DEV_FLASH="$CONFIG_DIR/dev_flash"

# Inside a container with the config/cache volume mounted (or image defaults).
if [ -d "$CONFIG_DIR" ] && [ ! -d "/var/lib/docker/volumes/$VOL" ]; then
    echo "$DEV_FLASH"
    exit 0
fi

if command -v docker >/dev/null 2>&1; then
    mp="$(docker volume inspect -f '{{.Mountpoint}}' "$VOL" 2>/dev/null || true)"
    if [ -n "$mp" ]; then
        # Compose layout: XDG_CONFIG_HOME=/config -> volume/rpcs3/dev_flash.
        if [ -d "$mp/rpcs3/dev_flash" ]; then
            echo "$mp/rpcs3/dev_flash"
            exit 0
        fi
        # Standalone layout with the volume mounted as XDG_CONFIG_HOME/rpcs3.
        if [ -d "$mp/dev_flash" ]; then
            echo "$mp/dev_flash"
            exit 0
        fi
        echo "$mp/rpcs3/dev_flash"
        exit 0
    fi
fi

if [ -d "$DEV_FLASH" ]; then
    echo "$DEV_FLASH"
    exit 0
fi

echo "dev_flash not found yet (run install-firmware.sh first)." >&2
echo "Expose lbp1-rpcs3-config to another container with:" >&2
echo "  docker run --rm -v ${VOL}:/config:ro -e PS3_DEV_FLASH=/config/rpcs3/dev_flash <image> <cmd>" >&2
exit 1
