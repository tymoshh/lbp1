#!/usr/bin/env bash
# Runs INSIDE lbp1:wine-runner.
set -euo pipefail

EXE="${LBP_WIN_EXE:-}"
if [ -z "$EXE" ]; then
  for cand in \
    /work/LittleBigRecomp/build-win/LittleBigRecomp.exe \
    /work/LittleBigRecomp/build/LittleBigRecomp.exe \
    /work/out/build-win/LittleBigRecomp.exe \
    /work/out/win-build/LittleBigRecomp.exe \
    /work/out/LittleBigRecomp.exe; do
    if [ -f "$cand" ]; then
      EXE="$cand"
      break
    fi
  done
fi

if [ -z "$EXE" ] || [ ! -f "$EXE" ]; then
  cat >&2 <<'EOF'
ERROR: Windows executable not found (expected LittleBigRecomp.exe).
Build it first with: make win-build
or point LBP_WIN_EXE at the .exe (path inside the container, e.g.
/work/out/build-win/LittleBigRecomp.exe).
EOF
  exit 1
fi

EBOOT="${LBP_EBOOT_ELF:-/disc/PS3_GAME/USRDIR/EBOOT.elf}"
if [ ! -f "$EBOOT" ]; then
  echo "ERROR: decrypted EBOOT not found at $EBOOT (mounted from lbp1disc/)." >&2
  exit 1
fi

export WINEPREFIX="${WINEPREFIX:-/work/out/wineprefix}"
export WINEARCH="${WINEARCH:-win64}"
mkdir -p "$WINEPREFIX"

# Guest-writable root with PS3_GAME symlink to the read-only disc tree,
# mirroring LittleBigRecomp/run.sh.
mkdir -p /work/out/hdd
if [ ! -e /work/out/hdd/PS3_GAME ]; then
  ln -s /disc/PS3_GAME /work/out/hdd/PS3_GAME
fi
export PS3_VFS_ROOT="${PS3_VFS_ROOT:-/work/out/hdd}"
export PS3_DEV_FLASH="${PS3_DEV_FLASH:-/config/rpcs3/dev_flash}"
export SPU_INTERP_UNLIFTED="${SPU_INTERP_UNLIFTED:-1}"
export PS3_NET_SOCKETS="${PS3_NET_SOCKETS:-1}"

WORKDIR=/work/LittleBigRecomp
[ -d "$WORKDIR" ] || WORKDIR="$(dirname "$EXE")"
cd "$WORKDIR" || exit 1

if command -v winepath >/dev/null 2>&1; then
  EXE_ARG="$(winepath -w "$EXE")"
  EBOOT_ARG="$(winepath -w "$EBOOT")"
else
  EXE_ARG="$EXE"
  EBOOT_ARG="$EBOOT"
fi

echo "==> WINEPREFIX=$WINEPREFIX"
echo "==> running: wine $EXE_ARG $EBOOT_ARG $*"
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
  RUN=(xvfb-run -a wine "$EXE_ARG" "$EBOOT_ARG" "$@")
else
  RUN=(wine "$EXE_ARG" "$EBOOT_ARG" "$@")
fi

TIMEOUT="${LBP_WINE_TIMEOUT:-60}"
rc=0
set +e
if command -v timeout >/dev/null 2>&1; then
  timeout "$TIMEOUT" "${RUN[@]}"
  rc=$?
else
  "${RUN[@]}"
  rc=$?
fi
set -e

if [ "$rc" -eq 124 ]; then
  echo "==> wine-smoke: process still alive after ${TIMEOUT}s (timeout); treating as smoke OK."
  echo "    (set LBP_WINE_TIMEOUT=0 for no timeout, or pass a shorter scenario via PAD_FILE.)"
  exit 0
fi
exit "$rc"
