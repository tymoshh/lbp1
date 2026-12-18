#!/usr/bin/env bash
# Host wrapper for `make fmod-gate-test`: build and run the synthetic gate
# test for the opt-in FMOD plugin lift path (patch 34 fmodlift2, PS3_FMOD_LIFT=1;
# patch 39 fmodreplay GET/GETLLAR/PUTLLC replay included in the verify pass).
#
# It uses the patched tree from `make patch-check` (same cached tree, rebuilt when
# stale), compiles tools/fmod_gate_test.c against runtime/spu on the host with
# ${CC:-clang} (fallback cc/gcc) and -DSPU_LS_NO_PROBES (the shipped lifted-TU
# configuration: proves direct LS-store invalidation survives patch 33's probe
# compile-out), and runs it in eight passes:
#   1 PS3_FMOD_LIFT unset          (hooks must be inert)
#   2 PS3_FMOD_LIFT=0              (must be off, like every other knob)
#   3 PS3_FMOD_LIFT=1              (content-signature registration at any base,
#                                    full-segment gate, partial/PUT/LS invalidation,
#                                    content-resolved overlaps, per-context
#                                    no-serve/no-poison, real spu_ls_write128 /
#                                    spu_ls_write32 direct stores incl. unaligned
#                                    range-boundary straddle; patch 34 round-2 B1)
#   4 + PS3_FMOD_LIFT_ONLY=65      (the allowlist: only the listed image is served)
#   5 + PS3_FMOD_LIFT_MAX=1        (the cap: at most one lifted dispatch)
#   6 + PS3_FMOD_LIFT_CONFIRM=0    (content scan without a confirming GET)
#   7 + PS3_FMOD_LIFT_HEARTBEAT=5  (the quiet-line interval is read once and cached)
#   8 + PS3_FMOD_LIFT_VERIFY=1     (self-check: match passes, wrong lifted function
#                                    disabled permanently + mismatch counter;
#                                    GET/GETLLAR/PUTLLC replay avoids a false
#                                    mismatch after guest RAM changes yet a
#                                    corrupted replayed consumer is still caught;
#                                    extra/missing/reordered/mis-sized GET,
#                                    wrong EA/LSA/tag and extra/reordered RdDec
#                                    reads are rejected; RdDec/EventStat replay
#                                    supplies the reference's time inputs)
# No Docker, no game data, no game run.
#
# Only spu_workload_fingerprint() and the gate itself are exercised, so the link
# ignores unresolved symbols (the rest of spu_workload.c needs the whole runtime);
# nothing unresolved is ever called. win32_compat.c IS linked so a non-replayed
# shadow GET's shadow_ea_readable() -> VirtualQuery works on Linux (the pairing-
# guard negative controls intentionally exercise that live fallback). The
# --unresolved-symbols trick needs GNU ld or lld, so this runner is a Linux host
# test; the Windows build is validated by the normal build (`make dist-win`),
# not here.
#
# Optional: LBP_DRY_RUN=1 prints the plan and runs nothing.
#           LBP_FMOD_TEST_OUT= (default out/fmod-gate-test) where the binary goes.
#           LBP_PS3RECOMP_SRC= / LBP_LBR_SRC= as for `make patch-check`.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"
# shellcheck source=docker/scripts/patchstack-lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/patchstack-lib.sh"

CC_BIN="${CC:-clang}"
if ! command -v "$CC_BIN" >/dev/null 2>&1; then
  for c in cc gcc; do
    if command -v "$c" >/dev/null 2>&1; then CC_BIN="$c"; break; fi
  done
fi
if ! command -v "$CC_BIN" >/dev/null 2>&1; then
  echo "ERROR: no C compiler found (set CC=clang, CC=cc or CC=gcc)." >&2
  echo "       clang is required for the rest of this project anyway." >&2
  exit 2
fi

test_src="$ROOT_DIR/tools/fmod_gate_test.c"
[ -f "$test_src" ] || { echo "ERROR: missing $test_src" >&2; exit 2; }

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  echo "DRY RUN: make fmod-gate-test would:"
  echo "  1. build/refresh the patched tree via patchstack_build_tree (out/patch-check/)"
  echo "  2. $CC_BIN -std=gnu11 -Wall -Wextra -DSPU_LS_NO_PROBES -I include -I runtime/spu tools/fmod_gate_test.c \\"
  echo "       runtime/spu/spu_fmod_lift.c runtime/spu/spu_workload.c -o out/fmod-gate-test/fmod_gate_test"
  echo "  3. run it in eight passes: knob unset, knob 0, knob 1, +ONLY=65, +MAX=1, +CONFIRM=0, +HEARTBEAT=5, +VERIFY=1 (incl. replay checks)"
  exit 0
fi

echo "==> Ensuring the patched tree is up to date (patches applied AND verified)"
br=0
tree_out="$(patchstack_build_tree 2>&1)" || br=$?
printf '%s\n' "$tree_out"
tree="$(printf '%s\n' "$tree_out" | sed -n 's/^TREE=//p' | tail -1)"
if [ "$br" -ne 0 ] || [ -z "$tree" ]; then
  echo "fmod-gate-test: FAIL: the patched tree could not be built/verified. Run: make patch-check" >&2
  exit 1
fi

tree="$tree/ps3recomp"          # the patched ps3recomp root (the tree root is out/patch-check)
gate_src="$tree/runtime/spu/spu_fmod_lift.c"
[ -f "$gate_src" ] || {
  echo "ERROR: $gate_src not found -- the FMOD gate patch is not in the stack." >&2
  echo "       Run: make patch-check" >&2
  exit 2
}

out_dir="${LBP_FMOD_TEST_OUT:-$ROOT_DIR/out/fmod-gate-test}"
mkdir -p "$out_dir"
bin="$out_dir/fmod_gate_test"

echo "==> Compiling the synthetic gate test ($CC_BIN, tree: $tree)"
if ! "$CC_BIN" -std=gnu11 -Wall -Wextra -DSPU_LS_NO_PROBES -I "$tree/include" -I "$tree/runtime/spu" \
      -I "$tree/runtime" -I "$tree/libs" \
      "$test_src" "$gate_src" "$tree/runtime/spu/spu_workload.c" \
      "$tree/runtime/platform/win32_compat.c" -lpthread -lm -o "$bin" 2>/dev/null; then
  # Only the fingerprint is linked from spu_workload.c; the rest of that
  # translation unit's dependencies are never called, so ignore them.
  # -DSPU_LS_NO_PROBES mirrors the shipped lifted-TU configuration and proves
  # the direct-LS-store invalidation hook survives patch 33's probe compile-out.
  # win32_compat.c supplies the Linux VirtualQuery shim used by the live
  # fallback of non-replayed shadow GETs in the pairing-guard tests.
  "$CC_BIN" -std=gnu11 -Wall -Wextra -DSPU_LS_NO_PROBES -I "$tree/include" -I "$tree/runtime/spu" \
      -I "$tree/runtime" -I "$tree/libs" \
      "$test_src" "$gate_src" "$tree/runtime/spu/spu_workload.c" \
      "$tree/runtime/platform/win32_compat.c" -lpthread -lm \
      -Wl,--unresolved-symbols=ignore-all -o "$bin" || {
    echo "ERROR: the gate test did not compile or link on this host." >&2
    exit 2
  }
fi

echo "==> Running ($CC_BIN, no game data, no game run)"
rc=0
"$bin" || rc=1                                          # pass 1: knob unset
PS3_FMOD_LIFT=0 "$bin" || rc=1                          # pass 2: knob explicitly off (flag helper: "0" = off)
PS3_FMOD_LIFT=1 "$bin" || rc=1                          # pass 3: the gate decisions
PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_ONLY=65 "$bin" || rc=1   # pass 4: the allowlist
PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_MAX=1 "$bin" || rc=1      # pass 5: the lifted-dispatch cap
PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_CONFIRM=0 "$bin" || rc=1  # pass 6: confirmed-base rule off
PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_HEARTBEAT=5 "$bin" || rc=1 # pass 7: heartbeat knob parsed
PS3_FMOD_LIFT=1 PS3_FMOD_LIFT_VERIFY=1 "$bin" || rc=1    # pass 8: self-check match/mismatch
[ "$rc" = 0 ] || echo "fmod-gate-test: FAIL" >&2
exit "$rc"
