#!/usr/bin/env bash
# Host wrapper for `make patch-check`: verify the docker/patches stack applies
# cleanly to a fresh ps3recomp origin/lbp snapshot (+ LittleBigRecomp copy) and
# that every patch is documented in docs/PATCH_STACK.md. No Docker involved.
#
# Optional: LBP_DRY_RUN=1 prints the plan (patch list) and runs nothing.
set -euo pipefail
# shellcheck source=docker/scripts/_common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"
# shellcheck source=docker/scripts/patchstack-lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/patchstack-lib.sh"

if [ "${LBP_DRY_RUN:-0}" = "1" ]; then
  echo "DRY RUN: make patch-check would:"
  echo "  1. git archive origin/lbp of ${LBP_PS3RECOMP_SRC:-$ROOT_DIR/ps3recomp} into out/patch-check/ps3recomp"
  echo "  2. copy ${LBP_LBR_SRC:-$ROOT_DIR/LittleBigRecomp} into out/patch-check/littlebigrecomp"
  echo "  3. apply this ordered list (parsed from $LBP_DISTWIN_SH):"
  patchstack_apply_list | while read -r target patch; do
    printf '     [%s] %s\n' "$target" "$patch"
  done
  echo "  4. check every docker/patches/*.patch is listed in docs/PATCH_STACK.md"
  exit 0
fi

rc=0
echo "==> Building/refreshing the patched tree under ${PATCHSTACK_TREE#$ROOT_DIR/}"
if ! patchstack_build_tree; then
  rc=1
fi

echo "==> Checking patch documentation (docs/PATCH_STACK.md)"
if ! patchstack_doc_check; then
  rc=1
fi

if [ "$rc" -eq 0 ]; then
  echo "patch-check: PASS (all patches applied; documentation complete)"
else
  echo "patch-check: FAIL (see messages above)" >&2
fi
exit "$rc"
