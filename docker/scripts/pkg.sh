#!/usr/bin/env bash
# Host wrapper for `make pkg`: build the Windows Vulkan package into
# OUT/pkg (OUT=out/pkg-build by default) + OUT/logs, in the RAM (tmpfs) build
# tree with the memory guard. Never writes dist/ (that stays `make dist-win`).
#
# Usage: make pkg [OUT=out/pkg-build] [REUSE=1] [BUILD_JOBS=8] [LBP_SPU_PROBES=1]
#   REUSE=1  reuse a previous lift from OUT/logs (same stage dir); NOT
#            reproducible, developer opt-in only (default 0 = fresh lift).
# LBP_DRY_RUN=1 prints the exact docker command and runs nothing.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

OUT_REL="${OUT:-out/pkg-build}"
if [[ "$OUT_REL" == out/* && ${#OUT_REL} -gt 4 ]]; then
  : # relative under out/: fine
elif [[ "$OUT_REL" == /* ]]; then
  OUT_ABS="$(readlink -m -- "$OUT_REL")"
  case "$OUT_ABS" in
    "$ROOT_DIR/out") OUT_REL="" ;;
    "$ROOT_DIR/out"/*) OUT_REL="${OUT_ABS#"$ROOT_DIR/out"/}" ;;
    *)
      echo "ERROR: OUT must be under $ROOT_DIR/out (the only directory mounted into the build container); got '$OUT_REL'." >&2
      exit 1
      ;;
  esac
else
  cat >&2 <<EOF
ERROR: OUT '$OUT_REL' is not valid.
OUT must be a directory under out/ (e.g. OUT=out/pkg-build, the default).
Nothing else is mounted into the build container.
EOF
  exit 1
fi

REUSE="${REUSE:-0}"
case "$REUSE" in
  0|1) ;;
  *) echo "ERROR: REUSE must be 0 or 1 (got '$REUSE'). REUSE=1 reuses the previous lift from OUT/logs (not reproducible)." >&2; exit 1 ;;
esac

# Container path: /out is the bind mount of <repo>/out, so OUT_REL (which
# starts with "out/") maps to /out/<rest>.
OUT_SUB="${OUT_REL#out/}"
CONT_PKG="/out/$OUT_SUB/pkg"
CONT_STAGE="/out/$OUT_SUB/logs"

build_container_run win-builder-vk \
  -e "LBP_RSX_BACKEND=vulkan" \
  -e "LBP_DIST_PKG=$CONT_PKG" \
  -e "LBP_DIST_OUT_STAGE=$CONT_STAGE" \
  -e "LBP_DIST_REUSE=$REUSE" \
  -e "BUILD_JOBS=$BUILD_JOBS" \
  -e "LBP_TMPFS=$LBP_TMPFS" \
  -e "LBP_TMPFS_SIZE=$LBP_TMPFS_SIZE" \
  -e "LBP_SPU_PROBES=${LBP_SPU_PROBES:-0}" \
  -- bash /work/docker/scripts/container/dist-win.sh

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  exit 0
fi

# ---- post-build verification (host side) ------------------------------------
PKG="$ROOT_DIR/out/$OUT_SUB/pkg"
HOST_OUT="$ROOT_DIR/out/$OUT_SUB"
fail=0

echo "==> Verifying package in ${PKG#$ROOT_DIR/}"
for f in LittleBigRecomp.exe LittleBigRecomp.bat LittleBigRecomp-FAST.bat LittleBigRecomp-EXPERIMENTAL.bat README-WIN.txt EBOOT.elf.sha256; do
  if [ -s "$PKG/$f" ]; then
    printf '  OK      %s (%s bytes)\n' "$f" "$(stat -c%s "$PKG/$f")"
  else
    printf '  MISSING %s\n' "$f" >&2
    fail=1
  fi
done

# CRLF-only line endings for the Windows text files.
for f in LittleBigRecomp.bat LittleBigRecomp-FAST.bat LittleBigRecomp-EXPERIMENTAL.bat README-WIN.txt; do
  [ -s "$PKG/$f" ] || continue
  bad_lines="$(awk '{ if ($0 !~ /\r$/) print NR }' "$PKG/$f" | head -5 | tr '\n' ',')"
  if [ -n "$bad_lines" ]; then
    echo "  FAIL    $f has LF-only lines (first offenders: ${bad_lines%,})" >&2
    fail=1
  else
    echo "  OK      $f is CRLF-only"
  fi
done

# Patch marker strings must be present in the exe (proves the patch stack
# landed in this binary).
EXE="$PKG/LittleBigRecomp.exe"
if [ -s "$EXE" ]; then
  for m in PS3RECOMP_VK_BATCH PS3RECOMP_LOG_ASYNC PS3_GUEST_PROF PS3_USLEEP_BACKOFF_US; do
    if grep -aq -- "$m" "$EXE"; then
      echo "  OK      marker $m"
    else
      echo "  FAIL    marker $m not found in exe" >&2
      fail=1
    fi
  done
  echo "==> exe sha256: $(sha256sum "$EXE" | awk '{print $1}')"
  echo "==> exe size:   $(stat -c%s "$EXE") bytes"
fi

echo "==> logs/build info: ${HOST_OUT#$ROOT_DIR/}/logs/ (build-info.txt)"
if [ "$fail" -ne 0 ]; then
  echo "make pkg: FAIL (see messages above)" >&2
  exit 1
fi
echo "make pkg: PASS"
