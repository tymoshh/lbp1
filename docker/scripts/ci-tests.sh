#!/usr/bin/env bash
# Host wrapper for `make ci-tests`: run every ps3recomp tools/test_*.py from
# the PATCHED tree built by `make patch-check` (same cached tree; rebuilt
# automatically when stale) with CI=1, cwd = the patched ps3recomp root (the
# tests locate runtime sources relative to their own location). Prints
# `ci-tests: N pass, M fail, K skip`; exits non-zero if anything failed or if
# ZERO tests were found (never a false green). No Docker involved.
#
# Skip signalling: a test counts as SKIP when it exits 77 OR prints a line
# starting with SKIP (these tests print "SKIP: ..." and exit 0 on platforms
# without the optional fixture toolchain).
#
# Optional: LBP_DRY_RUN=1 prints the plan and runs nothing.
#           LBP_CI_TEST_TIMEOUT=300 per-test timeout (seconds).
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"
# shellcheck source=docker/scripts/patchstack-lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/patchstack-lib.sh"

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  echo "DRY RUN: make ci-tests would:"
  echo "  1. build/refresh the patched tree via patchstack_build_tree (out/patch-check/)"
  echo "  2. run: cd <tree>/ps3recomp && for t in tools/test_*.py; do CI=1 timeout ${LBP_CI_TEST_TIMEOUT:-300} python3 \"\$t\"; done"
  echo "  3. print 'ci-tests: N pass, M fail, K skip' (0 tests found = FAIL)"
  exit 0
fi

rc=0
echo "==> Ensuring the patched tree is up to date (patches applied AND verified: reverse-check, target files, sentinels)"
br=0
tree_out="$(patchstack_build_tree 2>&1)" || br=$?
printf '%s\n' "$tree_out"
tree="$(printf '%s\n' "$tree_out" | sed -n 's/^TREE=//p' | tail -1)"
if [ "$br" -ne 0 ] || [ -z "$tree" ]; then
  echo "ci-tests: FAIL: the patched tree could not be built/verified (a patch or a sentinel check failed); refusing to run tests." >&2
  exit 1
fi
PS3_TREE="$tree/ps3recomp"
TESTS_DIR="$PS3_TREE/tools"

shopt -s nullglob
tests=("$TESTS_DIR"/test_*.py)
shopt -u nullglob
echo "ci-tests: found ${#tests[@]} test files in ${TESTS_DIR#$ROOT_DIR/} (pristine origin/lbp has 63; the patch stack adds more)"
if [ ${#tests[@]} -eq 0 ]; then
  echo "ci-tests: FAIL: no tests found in $TESTS_DIR: the patched tree is wrong." >&2
  echo "        (expected ps3recomp tools/test_*.py; check LBP_PS3RECOMP_SRC and the patch stack)" >&2
  exit 1
fi

export CI=1
export LBP_PS3RECOMP_TREE="$PS3_TREE"
export LBP_LBR_TREE="$tree/littlebigrecomp"
TIMEOUT="${LBP_CI_TEST_TIMEOUT:-300}"
pass=0 fail=0 skip=0
logs="$ROOT_DIR/out/ci-tests"
mkdir -p "$logs"
rm -f "$logs"/*.log

for t in "${tests[@]}"; do
  name="$(basename "$t")"
  log="$logs/$name.log"
  set +e
  (cd "$PS3_TREE" && timeout "$TIMEOUT" python3 "tools/$name") > "$log" 2>&1
  r=$?
  set -e
  if [ "$r" -eq 77 ] || grep -q '^SKIP' "$log"; then
    skip=$((skip + 1)); printf 'SKIP   %s\n' "$name"
  elif [ "$r" -eq 0 ]; then
    pass=$((pass + 1)); printf 'PASS   %s\n' "$name"
  else
    fail=$((fail + 1))
    reason="rc=$r"; [ "$r" -eq 124 ] && reason="timeout"
    printf 'FAIL   %s (%s)\n' "$name" "$reason"
    tail -5 "$log" | sed 's/^/       | /'
    rc=1
  fi
done

echo "ci-tests: $pass pass, $fail fail, $skip skip (${#tests[@]} total; logs: ${logs#$ROOT_DIR/}/)"
if [ "$rc" -ne 0 ]; then
  echo "ci-tests: FAIL" >&2
  exit 1
fi
echo "ci-tests: PASS"
