#!/usr/bin/env bash
# Shared helpers for `make patch-check` and `make ci-tests`.
# Source this AFTER docker/scripts/_common.sh (needs ROOT_DIR).
#
# Single source of truth for the patch series: the `apply_patch` lines in
# docker/scripts/container/dist-win.sh. This library parses that list, builds
# a fresh ps3recomp snapshot (`git archive origin/lbp`) plus a LittleBigRecomp
# copy under out/patch-check/, applies every patch in order and reports
# per-patch OK/FAIL. No Docker needed.
#
# Env overrides:
#   LBP_PS3RECOMP_SRC  ps3recomp checkout to archive from (default: <repo>/ps3recomp)
#   LBP_LBR_SRC        LittleBigRecomp checkout to copy    (default: <repo>/LittleBigRecomp)
#   LBP_PATCHES        patch directory                    (default: <repo>/docker/patches)
#   LBP_DISTWIN_SH     the script whose apply_patch list is parsed
#                      (default: <repo>/docker/scripts/container/dist-win.sh)

PATCHSTACK_TREE="${LBP_PATCH_CHECK_TREE:-$ROOT_DIR/out/patch-check}"
PATCH_STACK="$ROOT_DIR/docs/PATCH_STACK.md"
LBP_DISTWIN_SH="${LBP_DISTWIN_SH:-$ROOT_DIR/docker/scripts/container/dist-win.sh}"

# patchstack_apply_list -> prints "<PS3|LBC> <patch-file>" lines in apply order.
patchstack_apply_list() {
  sed -nE 's/^[[:space:]]*apply_patch[[:space:]]+"\$(PS3|LBC)"[[:space:]]+"\$PATCHES\/([^"]+)".*/\1 \2/p' \
    "$LBP_DISTWIN_SH"
}

# Patch files that exist but are never applied by the pipeline (e.g. retired
# makefile-dist-win.patch). Reported by patch-check, never applied.
patchstack_unapplied() {
  local applied p
  applied="$(patchstack_apply_list | awk '{print $2}' | sort -u)"
  for p in "$ROOT_DIR"/docker/patches/*.patch; do
    [ -f "$p" ] || continue
    echo "$applied" | grep -qxF -- "$(basename "$p")" || basename "$p"
  done
}

# Fingerprint of everything the built tree depends on; the cached tree is
# rebuilt when any of it changes.
patchstack_fingerprint() {
  local ps3ref lbrhead f p
  ps3ref="$(git -C "${LBP_PS3RECOMP_SRC:-$ROOT_DIR/ps3recomp}" rev-parse origin/lbp 2>/dev/null || echo NOREF)"
  lbrhead="$(git -C "${LBP_LBR_SRC:-$ROOT_DIR/LittleBigRecomp}" rev-parse HEAD 2>/dev/null || echo NOHEAD)"
  {
    printf 'ps3ref=%s\nlbrhead=%s\ndistwin=%s\n' \
      "$ps3ref" "$lbrhead" "$(sha256sum "$LBP_DISTWIN_SH" | awk '{print $1}')"
    for p in "$ROOT_DIR"/docker/patches/*.patch; do
      [ -f "$p" ] && printf '%s %s\n' "$(sha256sum "$p")"
    done
  } | sha256sum | awk '{print $1}'
}

# patchstack_build_tree: builds/refreshes the patched tree; prints per-patch
# OK/FAIL. Returns non-zero if any patch fails or a source tree is missing.
# The tree lands in $PATCHSTACK_TREE/{ps3recomp,littlebigrecomp} (under the
# git-ignored out/) and is reused by `make ci-tests` while the fingerprint
# matches.
patchstack_build_tree() {
  local ps3="${LBP_PS3RECOMP_SRC:-$ROOT_DIR/ps3recomp}"
  local lbr="${LBP_LBR_SRC:-$ROOT_DIR/LittleBigRecomp}"
  local patches="${LBP_PATCHES:-$ROOT_DIR/docker/patches}"
  local tree="$PATCHSTACK_TREE"
  local marker="$tree/.fingerprint"
  local fp fail=0 rc=0 target patch base

  fp="$(patchstack_fingerprint)"
  if [ -f "$marker" ] && [ "$(cat "$marker" 2>/dev/null)" = "$fp" ] && \
     [ -d "$tree/ps3recomp" ]; then
    echo "Patched tree is up to date ($tree); skipping rebuild."
    echo "TREE=$tree"
    return 0
  fi

  # --- sources ---------------------------------------------------------------
  if ! git -C "$ps3" rev-parse --git-dir >/dev/null 2>&1; then
    echo "ERROR: '$ps3' is not a git checkout (ps3recomp submodule empty?)." >&2
    echo "       Run: git submodule update --init ps3recomp" >&2
    echo "       Or point LBP_PS3RECOMP_SRC at a checkout of ps3recomp." >&2
    return 1
  fi
  if [ ! -f "$lbr/CMakeLists.txt" ]; then
    echo "ERROR: '$lbr' does not look like a LittleBigRecomp checkout." >&2
    echo "       Run: git submodule update --init LittleBigRecomp" >&2
    echo "       Or point LBP_LBR_SRC at a LittleBigRecomp checkout." >&2
    return 1
  fi

  rm -rf -- "$tree"
  mkdir -p "$tree/ps3recomp" "$tree/littlebigrecomp"

  # ps3recomp: fresh archive of origin/lbp (read-only git command, never
  # touches the submodule checkout -- same as the dist-win pipeline).
  echo "==> Archiving $ps3 @ origin/lbp into $tree/ps3recomp"
  git -C "$ps3" archive origin/lbp | tar -x -C "$tree/ps3recomp" || return 1

  # LittleBigRecomp: working-tree copy without .git / nested ps3recomp /
  # generated trees (mirrors the dist-win staging rules).
  echo "==> Copying $lbr into $tree/littlebigrecomp"
  tar -C "$lbr" \
      --exclude=.git --exclude=ps3recomp \
      --exclude=src/recomp --exclude=src/gen --exclude=src/spu_gen \
      --exclude=build --exclude=build-win \
      -cf - . | tar -xf - -C "$tree/littlebigrecomp" || return 1

  # --- apply the ordered list (single source of truth: dist-win.sh) ----------
  while read -r target patch; do
    [ -n "$target" ] || continue
    base="$tree/ps3recomp"
    [ "$target" = "LBC" ] && base="$tree/littlebigrecomp"
    if [ ! -f "$patches/$patch" ]; then
      printf '%-6s %-45s MISSING (%s)\n' "FAIL" "$patch" "no such file in $patches"
      fail=$((fail + 1)); continue
    fi
    if (cd "$base" && git apply --whitespace=nowarn -p1 "$patches/$patch") 2>/dev/null; then
      printf '%-6s %-45s\n' "OK" "$patch"
    else
      printf '%-6s %-45s FAILED (git apply -p1 in %s)\n' "FAIL" "$patch" "${base#$ROOT_DIR/}"
      fail=$((fail + 1))
    fi
  done < <(patchstack_apply_list)

  if [ "$fail" -gt 0 ]; then
    echo "patch-check: $fail patch(es) failed." >&2
    return 1
  fi
  echo "$fp" > "$marker"
  echo "TREE=$tree"
  return 0
}

# patchstack_doc_check: every docker/patches/*.patch must be mentioned in
# docs/PATCH_STACK.md. Applied-but-undocumented patches FAIL; patches that
# are neither applied nor documented only WARN (retire to docker/patches/parked/
# or document them).
patchstack_doc_check() {
  local p name fail=0 warn=0
  if [ ! -f "$PATCH_STACK" ]; then
    echo "WARN: $PATCH_STACK missing; cannot check patch documentation." >&2
    return 0
  fi
  local applied
  applied="$(patchstack_apply_list | awk '{print $2}' | sort -u)"
  for p in "$ROOT_DIR"/docker/patches/*.patch; do
    [ -f "$p" ] || continue
    name="$(basename "$p")"
    if grep -qF -- "$name" "$PATCH_STACK"; then
      continue
    fi
    if echo "$applied" | grep -qxF -- "$name"; then
      echo "FAIL: $name is applied by the pipeline but has no entry in docs/PATCH_STACK.md" >&2
      fail=$((fail + 1))
    else
      echo "WARN: $name is neither applied by dist-win.sh nor listed in docs/PATCH_STACK.md" >&2
      echo "      (retired patch? move it to docker/patches/parked/ or document it)" >&2
      warn=$((warn + 1))
    fi
  done
  [ "$fail" -eq 0 ] || return 1
  return 0
}
