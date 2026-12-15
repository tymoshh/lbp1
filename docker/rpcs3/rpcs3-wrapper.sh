#!/usr/bin/env bash
# Stable launcher for the extracted official RPCS3 AppImage at /opt/rpcs3.
# The AppImage was unpacked with --appimage-extract (no FUSE in containers);
# AppRun sets up the bundled Qt plugins / library paths relative to itself.
set -euo pipefail
exec /opt/rpcs3/AppRun "$@"
