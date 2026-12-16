#!/usr/bin/env bash
# Host wrapper for `make wine-test`: Wine/lavapipe smoke run of a Windows
# package in lbp1:wine-runner (4 cpus, fixed). Fresh hdd per run, disc mounted
# read-only, CROSS held via PAD_FILE, timeout MINUTES*60; prints a VERDICT
# block and writes out/wine-test/<stamp>/verdict.txt. The heavy per-run game
# cache lives in the container's /tmp and is deleted when the run ends.
#
# Usage: make wine-test [PKG=<dir>] [MINUTES=5] [ENV='A=1 B=2']
#   PKG     package directory (default: out/pkg-build/pkg if present, else
#           dist/win; the choice is printed). Must contain LittleBigRecomp.exe
#           and live under the repo (the only tree mounted into the container).
#   MINUTES run timeout in minutes (positive integer, default 5).
#   ENV     extra/overriding environment, e.g. ENV='PS3RECOMP_LOG=all AUDIO_WAV=1'
# LBP_DRY_RUN=1 prints the exact docker command and runs nothing.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

# ---- PKG ---------------------------------------------------------------------
if [ -n "${PKG:-}" ]; then
  PKG_DIR="$PKG"
  [ -d "$PKG_DIR" ] || { echo "ERROR: PKG '$PKG_DIR' is not a directory. Point PKG= at a package dir (e.g. PKG=out/pkg-build/pkg or PKG=dist/win)." >&2; exit 1; }
else
  if [ -f "$ROOT_DIR/out/pkg-build/pkg/LittleBigRecomp.exe" ]; then
    PKG_DIR="$ROOT_DIR/out/pkg-build/pkg"
  elif [ -f "$ROOT_DIR/dist/win/LittleBigRecomp.exe" ]; then
    PKG_DIR="$ROOT_DIR/dist/win"
  else
    cat >&2 <<EOF
ERROR: no package found to test.
Looked for LittleBigRecomp.exe in:
  out/pkg-build/pkg  (built by: make pkg)
  dist/win           (built by: make dist-win)
Build one first, e.g. 'make pkg', or point PKG= at a package directory.
EOF
    exit 1
  fi
fi
[ -f "$PKG_DIR/LittleBigRecomp.exe" ] || {
  echo "ERROR: $PKG_DIR does not contain LittleBigRecomp.exe (is it a package directory?). Build it first: make pkg" >&2
  exit 1
}
echo "==> wine-test using package: ${PKG_DIR#$ROOT_DIR/}"

# PKG must be under the repo root (mounted as /work).
PKG_ABS="$(readlink -m -- "$PKG_DIR")"
case "$PKG_ABS" in
  "$ROOT_DIR"/*) PKG_REL="${PKG_ABS#"$ROOT_DIR"/}" ;;
  *) echo "ERROR: PKG '$PKG_DIR' is not under the repo root; only the repo tree is mounted into the test container." >&2; exit 1 ;;
esac
CONT_PKG="/work/$PKG_REL"

# ---- MINUTES -----------------------------------------------------------------
MINUTES="${MINUTES:-5}"
case "$MINUTES" in
  ''|*[!0-9]*|0) echo "ERROR: MINUTES must be a positive integer (got '$MINUTES'), e.g. MINUTES=5." >&2; exit 1 ;;
esac
TIMEOUT_S=$((MINUTES * 60))

# ---- ENV ----------------------------------------------------------------------
ENV_VARS=()
if [ -n "${ENV:-}" ]; then
  for kv in $ENV; do
    case "$kv" in
      *=*) key="${kv%%=*}" ;;
      *) echo "ERROR: ENV token '$kv' is not KEY=VALUE. Usage: make wine-test ENV='A=1 B=2'" >&2; exit 1 ;;
    esac
    case "$key" in
      ''|*[!A-Za-z0-9_]*) echo "ERROR: ENV token '$kv' has an invalid key (letters/digits/underscore only)." >&2; exit 1 ;;
    esac
    ENV_VARS+=(-e "$kv")
  done
fi

# ---- run ---------------------------------------------------------------------
STAMP="$(date +%Y%m%d-%H%M%S)"
RUNOUT_REL="wine-test/$STAMP"
mkdir -p "$ROOT_DIR/out/$RUNOUT_REL"

rc=0
build_container_run wine-runner \
  -e "WINEDEBUG=-all" \
  -e "PS3RECOMP_LOG=quiet" \
  -e "PS3RECOMP_VK_STATS=1" \
  -e "PS3RECOMP_VK_SHADER_CACHE=1" \
  -e "PS3_GUEST_PROF=1" \
  -e "PS3_SCBLOCK_PROF=1" \
  -e "PS3RECOMP_LOG_ASYNC=1" \
  ${ENV_VARS[@]+"${ENV_VARS[@]}"} \
  -- bash /work/docker/scripts/container/wine-test.sh \
     "$CONT_PKG" "$TIMEOUT_S" "/out/$RUNOUT_REL" || rc=$?

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  exit 0
fi

VERDICT="$ROOT_DIR/out/$RUNOUT_REL/verdict.txt"
if [ -f "$VERDICT" ]; then
  echo
  cat "$VERDICT"
  echo "==> verdict + run log: out/$RUNOUT_REL/"
else
  echo "WARN: no verdict.txt produced (container failed early?); see out/$RUNOUT_REL/" >&2
  rc=1
fi
if [ "$rc" -eq 0 ]; then
  echo "make wine-test: PASS"
else
  echo "make wine-test: FAIL (rc=$rc)" >&2
fi
exit "$rc"
