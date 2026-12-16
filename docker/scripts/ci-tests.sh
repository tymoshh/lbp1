#!/usr/bin/env bash
# Host wrapper for `make ci-tests`: run every tools/test_*.py with CI=1 against
# the patched ps3recomp/LittleBigRecomp tree built by `make patch-check` (the
# same cached tree; it is rebuilt automatically when stale). Prints pass/fail/
# skip counts. No Docker involved.
#
# Optional: LBP_DRY_RUN=1 prints the plan and runs nothing.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"
# shellcheck source=docker/scripts/patchstack-lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/patchstack-lib.sh"

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  echo "DRY RUN: make ci-tests would:"
  echo "  1. build/refresh the patched tree via patchstack_build_tree (out/patch-check/)"
  echo "  2. run: for t in tools/test_*.py; do CI=1 python3 \"\$t\"; done"
  echo "     (with LBP_PS3RECOMP_TREE / LBP_LBR_TREE pointing at the patched tree)"
  echo "  3. print pass/fail/skip counts"
  exit 0
fi

rc=0
echo "==> Ensuring the patched tree is up to date"
tree_out="$(patchstack_build_tree)" || rc=1
tree="$(printf '%s\n' "$tree_out" | sed -n 's/^TREE=//p' | tail -1)"
if [ -z "$tree" ]; then
  echo "ci-tests: FAIL (patched tree unavailable)" >&2
  exit 1
fi

shopt -s nullglob
tests=("$ROOT_DIR"/tools/test_*.py)
shopt -u nullglob
if [ ${#tests[@]} -eq 0 ]; then
  echo "ci-tests: no tools/test_*.py found; 0 tests run (nothing to do)."
  [ "$rc" -eq 0 ] && echo "ci-tests: PASS" || echo "ci-tests: FAIL (patched tree)" >&2
  exit "$rc"
fi

pass=0 fail=0 skip=0
export CI=1
export LBP_PS3RECOMP_TREE="$tree/ps3recomp"
export LBP_LBR_TREE="$tree/littlebigrecomp"
for t in "${tests[@]}"; do
  name="$(basename "$t")"
  echo "---- $name"
  set +e
  if timeout "${LBP_CI_TEST_TIMEOUT:-300}" python3 "$t"; then
    r=$?
  else
    r=$?
  fi
  set -e
  case "$r" in
    0)   pass=$((pass + 1)); printf '%-6s %s\n' "PASS" "$name" ;;
    77)  skip=$((skip + 1)); printf '%-6s %s\n' "SKIP" "$name" ;;
    124) fail=$((fail + 1)); printf '%-6s %s (timeout)\n' "FAIL" "$name" ;;
    *)   fail=$((fail + 1)); printf '%-6s %s (rc=%s)\n' "FAIL" "$name" "$r" ;;
  esac
  [ "$r" -eq 0 ] || [ "$r" -eq 77 ] || rc=1
done

echo "ci-tests: $pass passed, $fail failed, $skip skipped (${#tests[@]} total)"
if [ "$rc" -eq 0 ]; then
  echo "ci-tests: PASS"
else
  echo "ci-tests: FAIL" >&2
fi
exit "$rc"
