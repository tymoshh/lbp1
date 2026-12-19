#!/usr/bin/env bash
# Host wrapper for `make ci-tests`: run every ps3recomp tools/test_*.py AND
# tests/test_*.py (the CMake test fixtures include tests/test_spu_fnms_zero_extended.py)
# from the PATCHED tree built by `make patch-check` (same cached tree; rebuilt
# automatically when stale) with CI=1, cwd = the patched ps3recomp root (the
# tests locate runtime sources relative to their own location), PLUS the
# farm-repo tools/test_*.py tests (tools/test_launchers.py: Windows launcher
# CRLF/knob guards) run from the repo root. Prints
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
  echo "  2. run: cd <tree>/ps3recomp && for t in tools/test_*.py tests/test_*.py; do CI=1 timeout ${LBP_CI_TEST_TIMEOUT:-300} python3 \"\$t\"; done"
  echo "  2b. run the repo tools/test_*.py (e.g. tools/test_launchers.py) from the repo root"
  echo "  3. host compile-only syntax check of the patched libs/video/rsx_vulkan_backend.c + rsx_draw_engine.c (SKIP when the host lacks vulkan/vulkan.h or SDL2/SDL.h)"
  echo "  4. print 'ci-tests: N pass, M fail, K skip' (0 tests found = FAIL)"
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
# tools/ holds the ps3recomp tool tests; tests/ holds the standalone CMake
# fixtures (tests/test_spu_fnms_zero_extended.py is registered in CMakeLists.txt
# add_test, so the old tools/-only glob silently missed it).
TEST_DIRS=("$PS3_TREE/tools" "$PS3_TREE/tests")

shopt -s nullglob
tests=()
for d in "${TEST_DIRS[@]}"; do
  for t in "$d"/test_*.py; do
    tests+=("${t#$PS3_TREE/}")
  done
done
shopt -u nullglob
echo "ci-tests: found ${#tests[@]} test files in tools/ + tests/ (pristine origin/lbp has 63 tools/ + 1 tests/; the patch stack adds more)"
if [ ${#tests[@]} -eq 0 ]; then
  echo "ci-tests: FAIL: no tests found in ${TEST_DIRS[*]#"$PS3_TREE/"}: the patched tree is wrong." >&2
  echo "        (expected ps3recomp tools/test_*.py and tests/test_*.py; check LBP_PS3RECOMP_SRC and the patch stack)" >&2
  exit 1
fi

export CI=1
export LBP_PS3RECOMP_TREE="$PS3_TREE"
export LBP_LBR_TREE="$tree/littlebigrecomp"
# Default to clang when the caller did not set CC: it is the repo's reference
# host compiler and tests/test_spu_fnms_zero_extended.py builds with
# -fsanitize=undefined (some hosts have gcc but no libubsan runtime).
if [ -z "${CC:-}" ] && command -v clang >/dev/null 2>&1; then
  export CC=clang
fi
TIMEOUT="${LBP_CI_TEST_TIMEOUT:-300}"
pass=0 fail=0 skip=0
logs="$ROOT_DIR/out/ci-tests"
mkdir -p "$logs"
rm -f "$logs"/*.log

for t in "${tests[@]}"; do
  log="$logs/${t//\//__}.log"
  set +e
  (cd "$PS3_TREE" && timeout "$TIMEOUT" python3 "$t") > "$log" 2>&1
  r=$?
  set -e
  if [ "$r" -eq 77 ] || grep -q '^SKIP' "$log"; then
    skip=$((skip + 1)); printf 'SKIP   %s\n' "$t"
  elif [ "$r" -eq 0 ]; then
    pass=$((pass + 1)); printf 'PASS   %s\n' "$t"
  else
    fail=$((fail + 1))
    reason="rc=$r"; [ "$r" -eq 124 ] && reason="timeout"
    printf 'FAIL   %s (%s)\n' "$t" "$reason"
    tail -5 "$log" | sed 's/^/       | /'
    rc=1
  fi
done

# ---- repo-level tests (farm repo tools/test_*.py, e.g. test_launchers.py) ---
# These live in the superproject (the repo checked out at $ROOT_DIR), not in
# the patched ps3recomp tree; they need no game data and no patched sources.
shopt -s nullglob
repo_tests=("$ROOT_DIR"/tools/test_*.py)
shopt -u nullglob
echo "ci-tests: repo tests in tools/: ${#repo_tests[@]} file(s)"
for t in "${repo_tests[@]}"; do
  rel="${t#"$ROOT_DIR"/}"
  log="$logs/repo__${rel//\//__}.log"
  set +e
  (cd "$ROOT_DIR" && timeout "$TIMEOUT" python3 "$rel") > "$log" 2>&1
  r=$?
  set -e
  if [ "$r" -eq 77 ] || grep -q '^SKIP' "$log"; then
    skip=$((skip + 1)); printf 'SKIP   repo/%s\n' "$rel"
  elif [ "$r" -eq 0 ]; then
    pass=$((pass + 1)); printf 'PASS   repo/%s\n' "$rel"
  else
    fail=$((fail + 1))
    reason="rc=$r"; [ "$r" -eq 124 ] && reason="timeout"
    printf 'FAIL   repo/%s (%s)\n' "$rel" "$reason"
    tail -5 "$log" | sed 's/^/       | /'
    rc=1
  fi
done

# ---- host-only compile gate for the patched Vulkan backend -----------------
# `make linux-vk-patched MODE=compile` is the authoritative gate (lbp1:linux-vk
# has the Vulkan + SDL2 headers). Do the same cheap -fsyntax-only compile on
# the host when it has those headers, so a broken Vulkan patch cannot pass CI
# without Docker. When the host lacks the headers, SKIP with a clear message
# (never a silent pass). No Vulkan SDK is required to build the rest of the
# runtime, so this is the only part of the Vulkan backend that can be checked
# on a bare host.
vk_src="$PS3_TREE/libs/video/rsx_vulkan_backend.c"
eng_src="$PS3_TREE/libs/video/rsx_draw_engine.c"
if [ ! -f "$vk_src" ] || [ ! -f "$eng_src" ]; then
  fail=$((fail + 1)); rc=1
  printf 'FAIL   vk-patched-compile (patched tree lacks libs/video/rsx_vulkan_backend.c or rsx_draw_engine.c)\n'
else
  CC_BIN="${CC:-clang}"
  if ! command -v "$CC_BIN" >/dev/null 2>&1; then
    CC_BIN=""
    for c in cc gcc; do
      if command -v "$c" >/dev/null 2>&1; then CC_BIN="$c"; break; fi
    done
  fi
  vk_inc=()
  vk_missing=()
  if [ -n "${LBP_VULKAN_INCLUDE:-}" ]; then
    if [ -f "$LBP_VULKAN_INCLUDE/vulkan/vulkan.h" ]; then
      vk_inc+=("-I$LBP_VULKAN_INCLUDE")
    else
      vk_missing+=("$LBP_VULKAN_INCLUDE/vulkan/vulkan.h")
    fi
  else
    vk_found=""
    for d in /usr/include /usr/local/include ${VULKAN_SDK:+"$VULKAN_SDK/include"}; do
      if [ -f "$d/vulkan/vulkan.h" ]; then vk_inc+=("-I$d"); vk_found=1; break; fi
    done
    if [ -z "$vk_found" ] && command -v pkg-config >/dev/null 2>&1; then
      pc_inc="$(pkg-config --cflags-only-I vulkan 2>/dev/null || true)"
      if [ -n "$pc_inc" ]; then
        # shellcheck disable=SC2206
        inc_arr=($pc_inc)
        vk_inc+=("${inc_arr[@]}")
        for d in "${inc_arr[@]}"; do
          d="${d#-I}"
          [ -f "$d/vulkan/vulkan.h" ] && vk_found=1
        done
      fi
    fi
    [ -n "$vk_found" ] || vk_missing+=("vulkan/vulkan.h")
  fi
  # rsx_vulkan_backend.c includes <SDL2/SDL.h> + <SDL2/SDL_vulkan.h> on POSIX.
  sdl_found=""
  for d in /usr/include /usr/local/include ${SDL2_INCLUDE:+"$SDL2_INCLUDE"}; do
    if [ -f "$d/SDL2/SDL.h" ] && [ -f "$d/SDL2/SDL_vulkan.h" ]; then sdl_found=1; break; fi
  done
  [ -n "$sdl_found" ] || vk_missing+=("SDL2/SDL.h")
  if [ -z "$CC_BIN" ]; then
    skip=$((skip + 1))
    printf 'SKIP   vk-patched-compile (no host C compiler; run: make linux-vk-patched MODE=compile)\n'
  elif [ ${#vk_missing[@]} -ne 0 ]; then
    skip=$((skip + 1))
    missing_text="$(printf '%s, ' "${vk_missing[@]}")"
    missing_text="${missing_text%, }"
    printf 'SKIP   vk-patched-compile (host lacks %s; run: make linux-vk-patched MODE=compile in lbp1:linux-vk)\n' "$missing_text"
  else
    log="$logs/vk-patched-compile.log"
    set +e
    ( cd "$PS3_TREE" && "$CC_BIN" -fsyntax-only -std=gnu17 \
        -Wall -Wextra -Wno-unused-parameter \
        -D_GNU_SOURCE -DPS3RECOMP_RSX_VULKAN \
        "${vk_inc[@]}" -I include -I libs/video -I runtime -I runtime/spu \
        libs/video/rsx_vulkan_backend.c libs/video/rsx_draw_engine.c ) > "$log" 2>&1
    r=$?
    set -e
    if [ "$r" -eq 0 ]; then
      pass=$((pass + 1))
      printf 'PASS   vk-patched-compile (rsx_vulkan_backend.c + rsx_draw_engine.c, -fsyntax-only, %s)\n' "$CC_BIN"
    else
      fail=$((fail + 1)); rc=1
      printf 'FAIL   vk-patched-compile (rsx_vulkan_backend.c + rsx_draw_engine.c, -fsyntax-only, %s rc=%s)\n' "$CC_BIN" "$r"
      tail -8 "$log" | sed 's/^/       | /'
    fi
  fi
fi

checks=$((pass + fail + skip))
echo "ci-tests: $pass pass, $fail fail, $skip skip ($checks total; logs: ${logs#$ROOT_DIR/}/)"
if [ "$rc" -ne 0 ]; then
  echo "ci-tests: FAIL" >&2
  exit 1
fi
echo "ci-tests: PASS"
