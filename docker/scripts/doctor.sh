#!/usr/bin/env bash
# Host wrapper for `make doctor`: environment checklist for the other targets.
# Read-only; safe to run anywhere. Exits non-zero when a blocking check fails.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

fail=0
warn=0

ok()   { printf '  [OK]   %s\n' "$*"; }
bad()  { printf '  [FAIL] %s\n' "$*"; fail=$((fail + 1)); }
note() { printf '  [WARN] %s\n' "$*"; warn=$((warn + 1)); }

echo "==> lbp1 doctor"

# ---- docker reachable ---------------------------------------------------------
if docker info >/dev/null 2>&1; then
  ok "docker daemon reachable"
else
  bad "docker daemon not reachable (is Docker running? On this host: systemctl --user status docker / see docker/README.md)"
fi

# ---- images -------------------------------------------------------------------
for img in win-builder-vk wine-runner linux-vk tools; do
  if docker image inspect "lbp1:$img" >/dev/null 2>&1; then
    ok "image lbp1:$img present"
  else
    bad "image lbp1:$img missing -- build it: make image-$img (or: make images)"
  fi
done

# ---- free disk ----------------------------------------------------------------
MIN_FREE_BYTES=$((10 * 1024 * 1024 * 1024))
avail_bytes="$(df -B1 --output=avail "$ROOT_DIR" 2>/dev/null | tail -1 | tr -d ' ')"
case "$avail_bytes" in
  ''|*[!0-9]*) note "cannot read free disk space for $ROOT_DIR (df failed); skipping" ;;
  *)
    avail_gb=$((avail_bytes / 1073741824))
    if [ "$avail_bytes" -ge "$MIN_FREE_BYTES" ]; then
      ok "free disk ${avail_gb} GB (>= 10 GB required for out/, lift trees, packages)"
    else
      bad "free disk ${avail_gb} GB < 10 GB -- clean up with: make clean (CLEAN_VOLUMES=1 for volumes)"
    fi
    ;;
esac

# ---- RAM ----------------------------------------------------------------------
if avail="$(mem_available_bytes)"; then
  avail_gb=$((avail / 1073741824))
  need="$(build_memory_limit_bytes)"
  need_gb=$((need / 1073741824))
  if [ "$avail" -ge "$need" ]; then
    ok "RAM: ${avail_gb} GB available (>= ${need_gb} GB for the default pkg RAM build)"
  else
    note "RAM: ${avail_gb} GB available < ${need_gb} GB for the default 'make pkg' RAM build (tmpfs ${LBP_TMPFS_SIZE} + ${BUILD_JOBS} jobs x 2.2 GB); use BUILD_JOBS=4 or LBP_TMPFS_SIZE=6g, or LBP_TMPFS=0"
  fi
else
  note "cannot read MemAvailable; skipping the RAM check"
fi

# ---- disc ---------------------------------------------------------------------
if [ -f "$ROOT_DIR/lbp1disc/PS3_GAME/USRDIR/EBOOT.elf" ]; then
  ok "disc present: lbp1disc/PS3_GAME/USRDIR/EBOOT.elf"
else
  bad "disc missing: lbp1disc/PS3_GAME/USRDIR/EBOOT.elf not found -- extract the ISO first (see PROJECT.md section 4; never commit lbp1disc/)"
fi

echo
if [ "$fail" -eq 0 ]; then
  if [ "$warn" -gt 0 ]; then
    echo "doctor: PASS ($warn warning(s))"
  else
    echo "doctor: PASS"
  fi
  exit 0
fi
echo "doctor: FAIL ($fail blocking problem(s), $warn warning(s)) -- fix the [FAIL] items above." >&2
exit 1
