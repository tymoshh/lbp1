#!/usr/bin/env bash
# Runs INSIDE lbp1:wine-runner. Smoke-runs a Windows LittleBigRecomp package
# under Wine/lavapipe with CROSS held via PAD_FILE, then writes a VERDICT
# block. Never the validation authority (real Windows validates).
#
# Usage (host wrapper passes these):
#   $1  container path of the package dir (contains LittleBigRecomp.exe)
#   $2  timeout in seconds
#   $3  output dir under /out (verdict.txt + run.log land there)
#
# Staging: everything happens in /tmp/g (fresh per run, wiped at the end), so
# the heavy per-run game cache never survives the run. The disc is mounted
# read-only at /disc; PS3_GAME is symlinked into the VFS root and the hdd dir.
set -u

PKG="${1:?usage: wine-test.sh <pkg-dir> <timeout-seconds> <out-dir>}"
TIMEOUT_S="${2:-300}"
OUTD="${3:?missing output dir}"
G=/tmp/g

mkdir -p "$OUTD"

fail() { echo "wine-test: FAIL: $*" >&2; exit 1; }

[ -d "$PKG" ] || fail "package dir '$PKG' not mounted (is PKG under the repo?)"
[ -f "$PKG/LittleBigRecomp.exe" ] || fail "$PKG/LittleBigRecomp.exe not found"
[ -f /disc/PS3_GAME/USRDIR/EBOOT.elf ] || fail "disc not available: /disc/PS3_GAME/USRDIR/EBOOT.elf missing (mount lbp1disc/ read-only)"
command -v run-win >/dev/null 2>&1 || fail "run-win not found in this image"

# ---- fresh staging root ------------------------------------------------------
rm -rf -- "$G"
mkdir -p "$G/hdd" "$G/shcache" "$G/dumps"
cp "$PKG/LittleBigRecomp.exe" "$G/"
ln -s /disc/PS3_GAME "$G/PS3_GAME"
ln -s /disc/PS3_GAME "$G/hdd/PS3_GAME"

# PAD_FILE: hold CROSS (0x4000) for the whole run.
printf '0x4000\n' > "$G/pad.txt"
( while true; do printf '0x4000\n' > "$G/pad.txt"; sleep 4; done ) &
PAD_PID=$!
trap 'kill "$PAD_PID" 2>/dev/null' EXIT

export PS3_VFS_ROOT='Z:\tmp\g\hdd'
export SPU_INTERP_UNLIFTED=1
export PS3_NET_SOCKETS=1
export PS3RECOMP_VK_GUEST_PROGRAMS=1
export PAD_FILE='Z:\tmp\g\pad.txt'
export PS3RECOMP_VK_SHADER_CACHE_DIR='Z:\tmp\g\shcache'
# Defaults the host wrapper may override via -e (ENV='...'): nothing else here.
: "${PS3RECOMP_LOG:=quiet}"
: "${PS3RECOMP_VK_STATS:=1}"
: "${PS3RECOMP_VK_SHADER_CACHE:=1}"
export PS3RECOMP_LOG PS3RECOMP_VK_STATS PS3RECOMP_VK_SHADER_CACHE

LOG="$OUTD/run.log"
echo "==> run-win LittleBigRecomp.exe (timeout ${TIMEOUT_S}s, log: $LOG)"
rc=0
timeout -k 5 "$TIMEOUT_S" run-win 'Z:\tmp\g\LittleBigRecomp.exe' 'Z:\tmp\g\PS3_GAME\USRDIR\EBOOT.elf' > "$LOG" 2>&1 || rc=$?
kill "$PAD_PID" 2>/dev/null
wait "$PAD_PID" 2>/dev/null

# ---- verdict ------------------------------------------------------------------
COUNT_CRASH=$(grep -ac '\[CRASH]' "$LOG" 2>/dev/null || true)
COUNT_HANG=$(grep -ac '\[HANG]' "$LOG" 2>/dev/null || true)
COUNT_FATAL=$(grep -ac 'FATAL' "$LOG" 2>/dev/null || true)
COUNT_CRASH=${COUNT_CRASH:-0}; COUNT_HANG=${COUNT_HANG:-0}; COUNT_FATAL=${COUNT_FATAL:-0}

CRASH_DIR_FILES="(none)"
if [ -d "$G/crash" ]; then
  CRASH_DIR_FILES="$(cd "$G/crash" && ls -la 2>/dev/null | tail -n +4 | awk '{print $NF, "(" $5 " bytes)"}' | head -20)"
  [ -n "$CRASH_DIR_FILES" ] || CRASH_DIR_FILES="(empty)"
  mkdir -p "$OUTD/crash"
  cp -a "$G/crash/." "$OUTD/crash/" 2>/dev/null
fi

stats_first="$(grep -a 'STATS' "$LOG" 2>/dev/null | head -1 | cut -c1-120)"
stats_last="$(grep -a 'STATS' "$LOG" 2>/dev/null | tail -1 | cut -c1-120)"
t_first="$(printf '%s' "$stats_first" | grep -ao 't=[0-9.]*' | head -1)"
fr_first="$(printf '%s' "$stats_first" | grep -ao 'fr=[0-9.]*' | head -1)"
t_last="$(printf '%s' "$stats_last" | grep -ao 't=[0-9.]*' | head -1)"
fr_last="$(printf '%s' "$stats_last" | grep -ao 'fr=[0-9.]*' | head -1)"

guest_lines="$(grep -a '\[GUEST]' "$LOG" 2>/dev/null | head -3)"
has_pres=no;  grep -aq 'pres=' "$LOG" 2>/dev/null && has_pres=yes
has_fp50=no;  grep -aq 'fp50=' "$LOG" 2>/dev/null && has_fp50=yes

verdict=PASS
reason=""
if [ "$rc" -ne 124 ]; then
  verdict=FAIL; reason="exit code $rc (expected 124 = still alive at timeout)"
elif [ "$COUNT_CRASH" -gt 0 ]; then
  verdict=FAIL; reason="[CRASH] x$COUNT_CRASH"
elif [ "$COUNT_HANG" -gt 0 ]; then
  verdict=FAIL; reason="[HANG] x$COUNT_HANG"
elif [ "$COUNT_FATAL" -gt 0 ]; then
  verdict=FAIL; reason="FATAL x$COUNT_FATAL"
fi

{
  echo "==== wine-test verdict ===="
  echo "pkg=$PKG"
  echo "timeout_s=$TIMEOUT_S"
  echo "exit_code=$rc"
  echo "crash_lines=$COUNT_CRASH"
  echo "hang_lines=$COUNT_HANG"
  echo "fatal_lines=$COUNT_FATAL"
  echo "crash_dir_files:"
  printf '%s\n' "$CRASH_DIR_FILES" | sed 's/^/  /'
  echo "stats_first: ${stats_first:-(no STATS line)}"
  echo "  first t=${t_first:-(none)} fr=${fr_first:-(none)}"
  echo "  last  t=${t_last:-(none)} fr=${fr_last:-(none)}"
  echo "guest_lines (first 3):"
  if [ -n "$guest_lines" ]; then printf '%s\n' "$guest_lines" | sed 's/^/  /'; else echo "  (none)"; fi
  echo "pres_present=$has_pres"
  echo "fp50_present=$has_fp50"
  echo "VERDICT: $verdict${reason:+ ($reason)}"
} | tee "$OUTD/verdict.txt"

# ---- cleanup: wipe the heavy per-run game cache ------------------------------
rm -rf -- "$G"

[ "$verdict" = "PASS" ] || exit 1
exit 0
