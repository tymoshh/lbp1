#!/usr/bin/env bash
# lift-selftest.sh — run ps3recomp's static test suites inside lbp1:tools.
#
# Not run during the image build. Mount the repo at /work:
#
#   docker run --rm -v "$PWD":/work lbp1:tools /usr/local/bin/lift-selftest.sh
#
# Mirrors the Linux CI "lifter test suites" step (ps3recomp/.github/workflows/
# linux.yml): with CI=1, run every ps3recomp/tools/test_*.py from the ps3recomp/
# directory, then the self-contained SPU helper test, then check_ppu_scaffold.py.
# No PS3 SDK, game data or Windows toolchain is required for that part.
#
# Optional PS3-SDK lifter self-tests (lift_selftest.py / spu_lift_selftest.py)
# are run ONLY when PPU_GCC / SPU_GCC are set (env or options below). If unset
# they are reported as SKIP; see docker/tools/README.md for the open-source
# ps3dev/ps3toolchain alternative (untested).
#
# Options (or env): --ppu-gcc PATH (PPU_GCC), --spu-gcc PATH (SPU_GCC),
#                   --host-cxx PATH (HOST_CXX, default clang++),
#                   --host-cc PATH (HOST_CC, default clang),
#                   --keep (keep per-test logs; passed to the python scripts).
set -uo pipefail

ROOT="${REPO_ROOT:-/work}"
PJROOT="$ROOT/ps3recomp"
export PYTHONDONTWRITEBYTECODE=1
export CI=1

PPU_GCC="${PPU_GCC:-}"
SPU_GCC="${SPU_GCC:-}"
HOST_CXX="${HOST_CXX:-clang++}"
HOST_CC="${HOST_CC:-clang}"
EXTRA_ARGS=()
KEEP=0

while [ $# -gt 0 ]; do
  case "$1" in
    --ppu-gcc)  PPU_GCC="$2"; shift 2 ;;
    --spu-gcc)  SPU_GCC="$2"; shift 2 ;;
    --host-cxx) HOST_CXX="$2"; shift 2 ;;
    --host-cc)  HOST_CC="$2"; shift 2 ;;
    --keep)     EXTRA_ARGS+=(--keep); KEEP=1; shift ;;
    -h|--help)  sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ ! -d "$PJROOT/tools" ]; then
  echo "ERROR: $PJROOT/tools not found; mount the repo at /work" >&2
  exit 2
fi

cd "$PJROOT"

LOGDIR="$(mktemp -d /tmp/lift_selftest_logs.XXXXXX)"
if [ "$KEEP" -eq 0 ]; then
  trap 'rm -rf "$LOGDIR"' EXIT
else
  echo "[kept] logs in $LOGDIR"
fi

total=0
passed=0
failed=0
skipped=0
declare -a failed_names=()
declare -a skipped_names=()
declare -a skip_note_names=()

record_pass() {
  total=$((total + 1)); passed=$((passed + 1))
}
record_fail() {
  total=$((total + 1)); failed=$((failed + 1)); failed_names+=("$1")
}
record_skip() {
  total=$((total + 1)); skipped=$((skipped + 1)); skipped_names+=("$1")
}

echo "== ps3recomp/tools/test_*.py (CI=1, cwd=$PJROOT) =="
loop_total=0; loop_passed=0; loop_failed=0; loop_skipped=0
for t in tools/test_*.py; do
  [ -f "$PJROOT/$t" ] || continue
  name="$(basename "$t")"
  log="$LOGDIR/$name.log"
  loop_total=$((loop_total + 1))
  if (cd "$PJROOT" && python3 "$t") >"$log" 2>&1; then
    # A test may exit 0 while reporting that it skipped (e.g. no Windows host).
    if grep -qiE '^[[:space:]]*SKIP([:[:space:]]|$)' "$log"; then
      echo "PASS $t (skip note: $(grep -iEm1 '^[[:space:]]*SKIP([:[:space:]]|$)' "$log" | head -c 140))"
      loop_passed=$((loop_passed + 1)); loop_skipped=$((loop_skipped + 1))
      record_pass
      skip_note_names+=("$t")
    else
      echo "PASS $t"
      loop_passed=$((loop_passed + 1))
      record_pass
    fi
  else
    echo "FAIL $t"
    loop_failed=$((loop_failed + 1))
    record_fail "$t"
    tail -n 15 "$log" | sed 's/^/    | /'
  fi
done
echo "-- python tests: $loop_total total, $loop_passed passed ($loop_skipped with skip note), $loop_failed failed --"

echo
echo "== self-contained SPU helper tests =="
log="$LOGDIR/test_spu_helpers.log"
if (cd "$PJROOT" && clang -std=gnu17 -I include -I runtime/spu \
      -o /tmp/test_spu_helpers runtime/spu/tests/test_spu_helpers.c -lm \
      && /tmp/test_spu_helpers) >"$log" 2>&1; then
  echo "PASS runtime/spu/tests/test_spu_helpers.c"
  record_pass
else
  echo "FAIL runtime/spu/tests/test_spu_helpers.c"
  record_fail "runtime/spu/tests/test_spu_helpers.c"
  tail -n 20 "$log" | sed 's/^/    | /'
fi

echo
echo "== check_ppu_scaffold.py =="
log="$LOGDIR/check_ppu_scaffold.log"
if (cd "$PJROOT" && python3 tools/check_ppu_scaffold.py) >"$log" 2>&1; then
  echo "PASS check_ppu_scaffold.py"
  tail -n 4 "$log" | sed 's/^/    | /'
  record_pass
else
  echo "FAIL check_ppu_scaffold.py"
  record_fail "check_ppu_scaffold.py"
  tail -n 20 "$log" | sed 's/^/    | /'
fi

echo
echo "== PS3-SDK lifter self-tests (optional) =="
SDK_SKIP_MSG="SKIP (needs PS3-SDK-compatible ppu/spu gcc; see docker/tools/README note)"
if [ -z "$PPU_GCC" ] && [ -z "$SPU_GCC" ]; then
  echo "lift_selftest.py: $SDK_SKIP_MSG"
  echo "spu_lift_selftest.py: $SDK_SKIP_MSG"
  record_skip "lift_selftest.py"; record_skip "spu_lift_selftest.py"
else
  if [ -n "$PPU_GCC" ]; then
    log="$LOGDIR/lift_selftest.log"
    if (cd "$PJROOT" && python3 tools/lift_selftest.py \
          --ppu-gcc "$PPU_GCC" --host-cxx "$HOST_CXX" "${EXTRA_ARGS[@]}") >"$log" 2>&1; then
      echo "PASS lift_selftest.py"
      record_pass
    else
      echo "FAIL lift_selftest.py"
      record_fail "lift_selftest.py"
      tail -n 20 "$log" | sed 's/^/    | /'
    fi
  else
    echo "lift_selftest.py: $SDK_SKIP_MSG"
    record_skip "lift_selftest.py"
  fi
  if [ -n "$SPU_GCC" ]; then
    log="$LOGDIR/spu_lift_selftest.log"
    if (cd "$PJROOT" && python3 tools/spu_lift_selftest.py \
          --spu-gcc "$SPU_GCC" --host-cc "$HOST_CC" "${EXTRA_ARGS[@]}") >"$log" 2>&1; then
      echo "PASS spu_lift_selftest.py"
      record_pass
    else
      echo "FAIL spu_lift_selftest.py"
      record_fail "spu_lift_selftest.py"
      tail -n 20 "$log" | sed 's/^/    | /'
    fi
  else
    echo "spu_lift_selftest.py: $SDK_SKIP_MSG"
    record_skip "spu_lift_selftest.py"
  fi
fi

echo
echo "== summary =="
echo "total=$total pass=$passed fail=$failed skip=$skipped"
if [ "${#failed_names[@]}" -gt 0 ]; then
  echo "failures: ${failed_names[*]}"
fi
if [ "${#skipped_names[@]}" -gt 0 ]; then
  echo "skips: ${skipped_names[*]}"
fi
if [ "${#skip_note_names[@]}" -gt 0 ]; then
  echo "tests that passed with an environment-skip note: ${skip_note_names[*]}"
fi
if [ "$failed" -eq 0 ]; then
  echo "lift-selftest: PASS"
  exit 0
else
  echo "lift-selftest: FAIL"
  exit 1
fi
