#!/usr/bin/env bash
# Smoke test for lbp1:rpcs3.  Does not need /disc, firmware, a GPU or /out.
# Verifies: non-root user, RPCS3 version/help (headless), lavapipe Vulkan,
# Xvfb + xdotool, and that the oracle scripts/config templates are installed.
set -euo pipefail

fail() { echo "SMOKE FAIL: $*" >&2; exit 1; }
ok()   { echo "SMOKE OK: $*"; }

[ "$(id -u)" -ne 0 ] || fail "running as root (expected non-root user 'dev')"
ok "user=$(id -un) uid=$(id -u) gid=$(id -g)"

for f in /usr/local/bin/rpcs3 /usr/local/bin/install-firmware.sh \
         /usr/local/bin/run-lbp.sh /usr/local/bin/dev-flash-path.sh \
         /usr/local/share/rpcs3-oracle/config/config.yml \
         /usr/local/share/rpcs3-oracle/config/vfs.yml \
         /usr/local/share/rpcs3-oracle/config/GuiConfigs/CurrentSettings.ini; do
    [ -e "$f" ] || fail "missing $f"
done
ok "oracle scripts and config templates present"

ver="$(rpcs3 --headless --version 2>&1 | tr -d '\r' | tail -n 1)"
echo "$ver" | grep -q 'RPCS3' || fail "unexpected rpcs3 --version output: $ver"
ok "rpcs3 --headless --version: $ver"

help="$(rpcs3 --headless --help 2>&1)"
for flag in --headless --no-gui --installfw --config --rsx-capture --savestate; do
    echo "$help" | grep -q -- "$flag" || fail "rpcs3 --help lacks $flag"
done
ok "rpcs3 CLI flags (--headless, --no-gui, --installfw, --config, --rsx-capture, --savestate) present"

# Software Vulkan: lavapipe must be enumerated without /dev/dri.
if [ -e /dev/dri ]; then
    echo "NOTE: /dev/dri exists in this container; GPU may be available"
fi
venv="$(vulkaninfo --summary 2>&1 || true)"
echo "$venv" | grep -qiE 'llvmpipe|lavapipe' || fail "no software Vulkan (lavapipe/llvmpipe) device found:\n$venv"
ok "software Vulkan device: $(echo "$venv" | grep -iE 'deviceName|driverName' | head -n 2 | tr '\n' ' ')"

# Xvfb + xdotool (used by run-lbp.sh --no-gui for Vulkan + F12/Alt+C hotkeys).
xvfb-run -a -s "-screen 0 1280x720x24" sh -c '
    xdpyinfo >/dev/null 2>&1 || exit 1
    xdotool getdisplaygeometry
' >/dev/null || fail "Xvfb / xdotool smoke failed"
ok "Xvfb + xdotool works ($(xvfb-run -a -s '-screen 0 1280x720x24' xdotool getdisplaygeometry 2>/dev/null))"

mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/rpcs3" "${XDG_CACHE_HOME:-$HOME/.cache}/rpcs3"
ok "smoke test passed"
