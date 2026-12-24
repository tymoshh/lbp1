#!/usr/bin/env bash
# Runs INSIDE lbp1:win-builder (xwin + clang-cl + Ninja; mounts /work, /disc:ro,
# /out; the build work tree lives on a tmpfs at /tmp unless LBP_TMPFS=0).
#
# Reproducible Windows distribution build (no ccache, fresh lift by default):
#   1. Stage a work tree under $LBP_BUILD_ROOT/dist-win-work (default
#      /tmp/lbp-build/dist-win-work, i.e. the tmpfs mounted by the host
#      wrapper; with LBP_TMPFS=0 it is /out/dist-win-work on disk):
#        ps3recomp/  <- `git archive $LBP_PS3RECOMP_REF` (default origin/lbp) of
#                       /work/ps3recomp -- read-only git command, never touches
#                       the submodule checkout or its branches.
#        LittleBigRecomp/ <- copy of /work/LittleBigRecomp (no .git, no nested
#                       ps3recomp/, no generated trees).
#      Both trees get the portability patches from /work/docker/patches/.
#   2. Lift if missing (or always with LBP_FORCE_LIFT=1): PPU+SPU lift using
#      the staged ps3recomp snapshot (same revision as the runtime that links
#      against it), EBOOT from /disc.
#   3. Cross-compile LittleBigRecomp.exe (Release, Ninja, static CRT /MT).
#   4. Package /out/dist-win with ONLY the exe, required DLLs, launcher,
#      Launcher.bat only (never game files).
#
# Environment overrides:
#   LBP_PS3RECOMP_REF  ps3recomp ref to archive (default: origin/lbp)
#   LBP_CODE_END       override computed .text end
#   LBP_CHUNKS         ppu_lifter --chunks (default 48)
#   LBP_PM_WWS_VA / LBP_PM_WWS_LEN / LBP_PM_WWS_LS
#                      WWS policy blob address in EBOOT (default BCES00141;
#                      auto-detected via tools/lbp_recover_spu_blobs.py when any
#                      of the four SPU blob vars is unset)
#   LBP_VOICE_JOBS     VA:length pairs for raw SPURS jobs (default 0x91D380:175744;
#                      auto-detected via tools/lbp_recover_spu_blobs.py when any
#                      of the four SPU blob vars is unset)
#   LBP_DIST_REUSE=1   OPT-IN reuse of /out/dist-win-work/lifted, and only if
#                      its lift-info marker matches the current EBOOT sha256,
#                      ps3recomp commit and patch-set hash; otherwise re-lift.
#                      Not reproducible (a stale lift can be picked up); for
#                      developers only. Default 0: every build lifts fresh in
#                      its own work tree and writes no marker.
#   LBP_FORCE_LIFT=1   ignore any existing lifted tree and lift again
#   LBP_TMPFS          1 (default) build in the tmpfs work tree, 0 = on disk;
#                      auto (unset) uses /tmp only when it is a real tmpfs
#   LBP_BUILD_ROOT     tmpfs work root (default /tmp/lbp-build)
#   BUILD_JOBS         parallel compile jobs (default 10)
#   LBP_RSX_BACKEND    vulkan (default; the project builds Vulkan only) or d3d12 (legacy): which single RSX backend the
#                      exe is compiled with. d3d12 keeps the existing patch list
#                      and build untouched; vulkan applies the vkwin patches and
#                      configures -DPS3RECOMP_RSX_BACKEND=vulkan
#   LBP_VULKAN=1       shorthand for LBP_RSX_BACKEND=vulkan when the latter is unset
#   LBP_SPU_PROBES     0 (default) = compile the per-LS-access diagnostic probes/
#                      watchpoints (SPU_LS_WATCH, SPU_LS_LOWREAD, SPU_SMC_WATCH,
#                      WWS policy buffer probes) OUT of the lifted SPU TUs only
#                      (runtime interpreter/channels/DMA keep them; see
#                      ps3recomp-lbp-lsnoprobe + littlebigrecomp-win-lsnoprobe);
#                      1 = keep them in lifted code (debugging builds)
#   LBP_FN_PROBES      0 (default) = compile the FN_PROBE/FN_DUMP_AT hooks out of
#                      the lifted PPU functions (littlebigrecomp-win-ppufast);
#                      1 = keep them (debugging builds)
set -euo pipefail

WORK=${LBP_WORK:-/work}
OUT_ROOT=${LBP_OUT:-/out}
DISC=${PS3_DISC:-/disc}
PS3RECOMP_SRC=${PS3RECOMP_SRC:-$WORK/ps3recomp}
PS3RECOMP_REF=${LBP_PS3RECOMP_REF:-origin/lbp}
RSX_BACKEND=${LBP_RSX_BACKEND:-vulkan}
case "$RSX_BACKEND" in
  d3d12|vulkan) ;;
  *) echo "ERROR: LBP_RSX_BACKEND must be d3d12 or vulkan (got '$RSX_BACKEND')" >&2; exit 1 ;;
esac
SPU_PROBES=${LBP_SPU_PROBES:-0}
case "$SPU_PROBES" in
  0|1) ;;
  *) echo "ERROR: LBP_SPU_PROBES must be 0 or 1 (got '$SPU_PROBES')" >&2; exit 1 ;;
esac
FN_PROBES=${LBP_FN_PROBES:-0}
case "$FN_PROBES" in
  0|1) ;;
  *) echo "ERROR: LBP_FN_PROBES must be 0 or 1 (got '$FN_PROBES')" >&2; exit 1 ;;
esac
if [ "$RSX_BACKEND" = "vulkan" ]; then
  PKG_DEFAULT="$OUT_ROOT/dist-win-vulkan"
else
  PKG_DEFAULT="$OUT_ROOT/dist-win"
fi
PKG=${LBP_DIST_PKG:-$PKG_DEFAULT}
PATCHES=${LBP_PATCHES:-$WORK/docker/patches}
DIST_SRC=${LBP_DIST_SRC:-$WORK/docker/dist-win}
EBOOT="$DISC/PS3_GAME/USRDIR/EBOOT.elf"
JOBS=${BUILD_JOBS:-10}
TOOLCHAIN=${LBP_WIN_TOOLCHAIN:-/opt/toolchains/win64-clangcl.cmake}
REUSE=${LBP_DIST_REUSE:-0}

# No compiler cache, ever: builds are reproducible and must not be served from
# a cache. Images built before this policy may still carry the binary, so make
# sure a stray ccache cannot act even if some flag reintroduces it.
export CCACHE_DISABLE=1

log() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# Safe destructive cleanup: only paths strictly inside an allowed root (the /out
# tree), never empty, '/', '.'/'..', or a root itself.
safe_rm_rf_under() {
  local base="$1" target="$2" rb rt
  [ -n "$base" ] || die "refusing rm -rf: empty allowed root"
  [ -n "$target" ] || die "refusing rm -rf: empty path"
  rb=$(readlink -m -- "$base")
  rt=$(readlink -m -- "$target")
  case "$rb" in ""|"/"|"."|"..") die "refusing rm -rf: unsafe allowed root '$base'";; esac
  case "$rt" in ""|"/"|"."|"..") die "refusing rm -rf: unsafe path '$target'";; esac
  [ "$rt" != "$rb" ] || die "refusing rm -rf '$rt': equals allowed root '$rb'"
  case "$rt" in
    "$rb"/*) ;;
    *) die "refusing rm -rf '$rt': not under allowed root '$rb'";;
  esac
  rm -rf -- "$rt"
}

OUT_ROOT=$(readlink -m -- "$OUT_ROOT")
case "$OUT_ROOT" in ""|"/"|"."|"..") die "refusing unsafe LBP_OUT '$OUT_ROOT'";; esac
mkdir -p "$OUT_ROOT"

# Work tree location. LBP_TMPFS=1 (set by the host wrapper) -> tmpfs at /tmp;
# LBP_TMPFS=0 -> on disk under /out (old behaviour); unset/auto (e.g. a manual
# `docker compose run`) -> /tmp only when it really is a tmpfs.
TMPFS_MODE=${LBP_TMPFS:-auto}
case "$TMPFS_MODE" in
  1) BUILD_ROOT=${LBP_BUILD_ROOT:-/tmp/lbp-build} ;;
  0) BUILD_ROOT= ;;
  auto)
    BUILD_ROOT=
    if [ -d /tmp ] && { [ "$(stat -f -c %T /tmp 2>/dev/null)" = "tmpfs" ] || \
         grep -qE ' /tmp tmpfs ' /proc/mounts 2>/dev/null; }; then
      BUILD_ROOT=${LBP_BUILD_ROOT:-/tmp/lbp-build}
    fi
    ;;
  *) die "LBP_TMPFS must be 1 or 0 (got '$TMPFS_MODE')" ;;
esac

# Persistent /out stage: logs always live here; the reusable lifted tree only
# exists here with LBP_DIST_REUSE=1 (nothing stale can be picked up by default).
OUT_STAGE=${LBP_DIST_OUT_STAGE:-$OUT_ROOT/dist-win-work}
OUT_STAGE=$(readlink -m -- "$OUT_STAGE")
case "$OUT_STAGE" in
  "$OUT_ROOT"/*) ;;
  *) die "LBP_DIST_OUT_STAGE '$OUT_STAGE' must be under LBP_OUT '$OUT_ROOT'";;
esac
mkdir -p "$OUT_STAGE"

if [ -n "$BUILD_ROOT" ]; then
  BUILD_ROOT=$(readlink -m -- "$BUILD_ROOT")
  case "$BUILD_ROOT" in ""|"/"|"."|"..") die "refusing unsafe LBP_BUILD_ROOT '$BUILD_ROOT'";; esac
  mkdir -p "$BUILD_ROOT"
  STAGE=${LBP_DIST_STAGE:-$BUILD_ROOT/dist-win-work}
else
  STAGE=${LBP_DIST_STAGE:-$OUT_STAGE}
fi
STAGE=$(readlink -m -- "$STAGE")
STAGE_ROOT=
for _root in "$OUT_ROOT" ${BUILD_ROOT:+"$BUILD_ROOT"}; do
  case "$STAGE" in "$_root"/*) STAGE_ROOT="$_root"; break;; esac
done
[ -n "$STAGE_ROOT" ] || die "LBP_DIST_STAGE '$STAGE' must be under LBP_OUT '$OUT_ROOT'${BUILD_ROOT:+ or LBP_BUILD_ROOT '$BUILD_ROOT'}"
mkdir -p "$STAGE"

PKG=$(readlink -m -- "$PKG")
case "$PKG" in
  "$OUT_ROOT"/*) ;;
  *) die "LBP_DIST_PKG '$PKG' must be under LBP_OUT '$OUT_ROOT'";;
esac
LBC="$STAGE/LittleBigRecomp"
PS3="$STAGE/ps3recomp"
if [ "$REUSE" = "1" ]; then
  LIFT_OUT="$OUT_STAGE/lifted"
  LIFT_ROOT="$OUT_ROOT"
else
  LIFT_OUT="$STAGE/lifted"
  LIFT_ROOT="$STAGE_ROOT"
fi
LIFT_STAGE="$STAGE/lift-stage"
LIFT_MARKER="$LIFT_OUT/lift-info.txt"
BUILD="$STAGE/build-win"

if [ -n "$BUILD_ROOT" ]; then
  log "Build work tree: $STAGE (tmpfs; only the package and logs are written to $OUT_ROOT)"
else
  log "Build work tree: $STAGE (on disk; LBP_TMPFS=0)"
fi

[ -f "$WORK/LittleBigRecomp/tools/relift.sh" ] || die "LittleBigRecomp source not found at $WORK/LittleBigRecomp"
[ -d "$PS3RECOMP_SRC" ] || die "ps3recomp checkout not found at $PS3RECOMP_SRC (needed for git archive $PS3RECOMP_REF)"
[ -f "$EBOOT" ] || die "decrypted EBOOT not found at $EBOOT (mount lbp1disc at /disc:ro)"
[ -f "$DISC/PS3_GAME/USRDIR/data.sdat" ] || echo "WARNING: $DISC/PS3_GAME/USRDIR/data.sdat missing; WWS job modules cannot be lifted" >&2
[ -f "$PATCHES/littlebigrecomp-win.patch" ] || die "missing $PATCHES/littlebigrecomp-win.patch"
[ -f "$PATCHES/littlebigrecomp-win-spusimd.patch" ] || die "missing $PATCHES/littlebigrecomp-win-spusimd.patch"
[ -f "$PATCHES/littlebigrecomp-win-lsnoprobe.patch" ] || die "missing $PATCHES/littlebigrecomp-win-lsnoprobe.patch"
[ -f "$PATCHES/littlebigrecomp-win-spufast.patch" ] || die "missing $PATCHES/littlebigrecomp-win-spufast.patch"
[ -f "$PATCHES/littlebigrecomp-win-ppufast.patch" ] || die "missing $PATCHES/littlebigrecomp-win-ppufast.patch"
[ -f "$PATCHES/ps3recomp-lbp-win.patch" ] || die "missing $PATCHES/ps3recomp-lbp-win.patch"
[ -f "$PATCHES/ps3recomp-lbp-storefast.patch" ] || die "missing $PATCHES/ps3recomp-lbp-storefast.patch"
for _p in ps3recomp-lbp-asynclog.patch ps3recomp-lbp-statsv2.patch ps3recomp-lbp-usleepbackoff.patch ps3recomp-lbp-usleepyield.patch ps3recomp-lbp-fmodlift.patch ps3recomp-lbp-fmodtestfix.patch ps3recomp-lbp-diagcounters.patch ps3recomp-lbp-paceknobs.patch ps3recomp-lbp-audiointerp.patch ps3recomp-lbp-hostprof.patch ps3recomp-lbp-spuinterpfast.patch ps3recomp-lbp-pmwait.patch ps3recomp-lbp-spusimd.patch ps3recomp-lbp-spumon.patch ps3recomp-lbp-lsnoprobe.patch ps3recomp-lbp-spufast.patch ps3recomp-lbp-spufp.patch ps3recomp-lbp-spufp2.patch ps3recomp-lbp-fmodlift2.patch ps3recomp-lbp-negrejoin.patch ps3recomp-lbp-spursarg9.patch ps3recomp-lbp-spuchan.patch ps3recomp-lbp-fmodreplay.patch ps3recomp-lbp-usleepprecise.patch ps3recomp-lbp-metrics.patch ps3recomp-lbp-lift86.patch ps3recomp-lbp-vblankbeat.patch ps3recomp-lbp-profhot.patch ps3recomp-lbp-pmnative.patch ps3recomp-lbp-pmnfix.patch ps3recomp-lbp-gcmclock.patch ps3recomp-lbp-liftfreeze.patch ps3recomp-lbp-dmafast.patch ps3recomp-lbp-audiokern2.patch ps3recomp-lbp-spudisc.patch ps3recomp-lbp-spufp3.patch ps3recomp-lbp-spuint.patch ps3recomp-lbp-spumerge.patch ps3recomp-lbp-spudma.patch ps3recomp-lbp-spushufb.patch ps3recomp-lbp-spucall.patch ps3recomp-lbp-spuins.patch ps3recomp-lbp-audiostretch.patch ps3recomp-lbp-fmodgate.patch ps3recomp-lbp-fmodmerge.patch ps3recomp-lbp-ppuvmx.patch ps3recomp-lbp-hlefast.patch ps3recomp-lbp-ppugate.patch ps3recomp-lbp-spufma.patch ps3recomp-lbp-aamask.patch ps3recomp-lbp-fpscap.patch ps3recomp-lbp-presentonce.patch ps3recomp-lbp-pipecap.patch ps3recomp-lbp-vkfpsui.patch ps3recomp-lbp-clearscissor.patch ps3recomp-lbp-texwindow.patch ps3recomp-lbp-ppurip.patch ps3recomp-lbp-pmnative2.patch ps3recomp-lbp-corebudget.patch ps3recomp-lbp-spufastjmp.patch ps3recomp-lbp-ecowait.patch ps3recomp-lbp-spuregs.patch ps3recomp-lbp-avx2.patch; do
  [ -f "$PATCHES/$_p" ] || die "missing $PATCHES/$_p"
done
if [ "$RSX_BACKEND" = "vulkan" ]; then
  [ -f "$PATCHES/ps3recomp-lbp-vkwin.patch" ] || die "missing $PATCHES/ps3recomp-lbp-vkwin.patch (required for LBP_RSX_BACKEND=vulkan)"
  [ -f "$PATCHES/ps3recomp-lbp-vkwin-m3.patch" ] || die "missing $PATCHES/ps3recomp-lbp-vkwin-m3.patch (required for LBP_RSX_BACKEND=vulkan)"
  [ -f "$PATCHES/littlebigrecomp-win-vkcond.patch" ] || die "missing $PATCHES/littlebigrecomp-win-vkcond.patch (required for LBP_RSX_BACKEND=vulkan)"
  for _p in ps3recomp-lbp-wposfix.patch ps3recomp-lbp-vksnap.patch ps3recomp-lbp-shadercache.patch ps3recomp-lbp-vkbatch.patch ps3recomp-lbp-bisect.patch ps3recomp-lbp-bisecttestfix.patch ps3recomp-lbp-vkbatchfast.patch ps3recomp-lbp-snaprelease.patch ps3recomp-lbp-rsxbind.patch ps3recomp-lbp-snaprel2.patch ps3recomp-lbp-rsxwait.patch; do
    [ -f "$PATCHES/$_p" ] || die "missing $PATCHES/$_p (required for LBP_RSX_BACKEND=vulkan)"
  done
fi
[ -f "$DIST_SRC/Launcher.bat" ] || die "missing $DIST_SRC/Launcher.bat"

EBOOT_SHA=$(sha256sum "$EBOOT" | awk '{print $1}')
# Lift cache key: the base patch list, identical for both RSX backends, so
# `make dist-win` marker semantics are unchanged and a Vulkan build reuses the
# same lifted tree as D3D12. storefast changes tools/ppu_lifter.py, so it IS in
# this list (lift-hashed). The RSX-backend-only patches (vkwin, vkwin-m3,
# littlebigrecomp-win-vkcond, wposfix, vksnap, shadercache) do not touch the
# lifter or lifted-output tooling; they are recorded in VK_PATCH_HASH /
# build-info.txt instead.
PATCH_HASH=$(cat "$PATCHES/littlebigrecomp-win.patch" "$PATCHES/ps3recomp-lbp-win.patch" "$PATCHES/ps3recomp-lbp-gfxfix.patch" "$PATCHES/ps3recomp-lbp-paths.patch" "$PATCHES/ps3recomp-lbp-crashdiag.patch" "$PATCHES/ps3recomp-lbp-inputfix.patch" "$PATCHES/ps3recomp-lbp-micstub.patch" "$PATCHES/ps3recomp-lbp-storefast.patch" "$PATCHES/ps3recomp-lbp-spudisc.patch" "$PATCHES/ps3recomp-lbp-spumerge.patch" "$PATCHES/ps3recomp-lbp-spucall.patch" "$PATCHES/ps3recomp-lbp-spuins.patch" "$PATCHES/ps3recomp-lbp-fmodmerge.patch" "$PATCHES/ps3recomp-lbp-ppugate.patch" "$PATCHES/ps3recomp-lbp-spufma.patch" "$PATCHES/ps3recomp-lbp-pmnative2.patch" "$PATCHES/ps3recomp-lbp-spuregs.patch" "$PATCHES/littlebigrecomp-win-paths.patch" "$PATCHES/littlebigrecomp-win-ppufast.patch" | sha256sum | awk '{print $1}')
# LBP_JOBMOD_INLINE_HOPS=0 (patch 64 off) lifts different job-module code.
if [ "${LBP_JOBMOD_INLINE_HOPS:-1}" = "0" ]; then PATCH_HASH="$PATCH_HASH-nohops"; fi
# LBP_FMOD_INLINE_HOPS=0 (patch 71 off) lifts different FMOD mixer/plugin code.
if [ "${LBP_FMOD_INLINE_HOPS:-1}" = "0" ]; then PATCH_HASH="$PATCH_HASH-nofmodhops"; fi
# LBP_SPU_BLOCK_REGS=0 (patch 89 off) lifts different merged SPU code.
if [ "${LBP_SPU_BLOCK_REGS:-1}" = "0" ]; then PATCH_HASH="$PATCH_HASH-noblockregs"; fi
# Lifted-output changes of patches 91 to 95, one marker each.
# ---- lift hash 91 ----
PATCH_HASH="$PATCH_HASH-pm$(sha256sum < "$PATCHES/littlebigrecomp-win-pmmerge.patch" | cut -c1-16)"
if [ "${LBP_PM_INLINE_HOPS:-1}" = "0" ]; then PATCH_HASH="$PATCH_HASH-nopmhops"; fi
# ---- lift hash 92 ----
# ---- lift hash 93 ----
# ---- lift hash 94 ----
PATCH_HASH="$PATCH_HASH-fl$(sha256sum < "$PATCHES/ps3recomp-lbp-spuscalar.patch" | cut -c1-16)"
if [ "${LBP_SPU_FAST_LOOPS:-1}" = "0" ]; then PATCH_HASH="$PATCH_HASH-nofastloops"; fi
# ---- lift hash 95 ----
# ---- end lift hash 91-95 ----
if [ "$RSX_BACKEND" = "vulkan" ]; then
  VK_PATCH_HASH=$(cat "$PATCHES/ps3recomp-lbp-vkwin.patch" "$PATCHES/ps3recomp-lbp-vkwin-m3.patch" "$PATCHES/littlebigrecomp-win-vkcond.patch" "$PATCHES/ps3recomp-lbp-spufix.patch" "$PATCHES/ps3recomp-lbp-logfix.patch" "$PATCHES/ps3recomp-lbp-vkstats.patch" "$PATCHES/ps3recomp-lbp-wposfix.patch" "$PATCHES/ps3recomp-lbp-vksnap.patch" "$PATCHES/ps3recomp-lbp-shadercache.patch" "$PATCHES/ps3recomp-lbp-vkbatch.patch" "$PATCHES/ps3recomp-lbp-bisect.patch" "$PATCHES/ps3recomp-lbp-bisecttestfix.patch" "$PATCHES/ps3recomp-lbp-fmodtestfix.patch" "$PATCHES/ps3recomp-lbp-vkbatchfast.patch" "$PATCHES/ps3recomp-lbp-snaprelease.patch" "$PATCHES/ps3recomp-lbp-rsxbind.patch" "$PATCHES/ps3recomp-lbp-snaprel2.patch" "$PATCHES/ps3recomp-lbp-rsxwait.patch" | sha256sum | awk '{print $1}')
else
  VK_PATCH_HASH=none
fi
PS3_REV=$(git -C "$PS3RECOMP_SRC" rev-parse "$PS3RECOMP_REF") || die "cannot resolve $PS3RECOMP_REF in $PS3RECOMP_SRC"


# The WWS policy module (pm_wws) and the raw voice SPURS job ("JOBCRT Ver13")
# are raw blobs in the EBOOT, not SPU ELFs, and their guest EAs move between
# disc revisions (BCES00141: 0x8C1D00 / 0x91D380; BCES00611: 0x842F80 /
# 0x7B8180).  If the caller did not supply all four SPU-blob variables,
# auto-detect them from this EBOOT with tools/lbp_recover_spu_blobs.py.
# Caller-set values are preserved; tool failures or unexpected output are
# fatal; a missing tool is fatal for BCES00611 because its built-in defaults
# point into BSS there.
if [ -z "${LBP_PM_WWS_VA:-}" ] || [ -z "${LBP_PM_WWS_LEN:-}" ] || \
   [ -z "${LBP_PM_WWS_LS:-}" ] || [ -z "${LBP_VOICE_JOBS:-}" ]; then
  RECOVER_TOOL="$WORK/tools/lbp_recover_spu_blobs.py"
  PYTHON_BIN="${PYTHON:-python3}"
  if [ ! -f "$RECOVER_TOOL" ]; then
    if [ -f "$DISC/PS3_GAME/PARAM.SFO" ] && grep -aq 'BCES00611' "$DISC/PS3_GAME/PARAM.SFO"; then
      die "missing $RECOVER_TOOL: cannot auto-detect the BCES00611 raw SPU blobs; the script defaults (pm 0x8C1D00, voice 0x91D380) are BSS on this disc. Place tools/lbp_recover_spu_blobs.py at repo-root tools/ or pass LBP_PM_WWS_* / LBP_VOICE_JOBS explicitly."
    fi
    printf 'WARNING: missing %s; falling back to the built-in BCES00141 blob addresses — those are WRONG (BSS) for BCES00611 and other layouts. Pass LBP_PM_WWS_* / LBP_VOICE_JOBS explicitly.\n' "$RECOVER_TOOL" >&2
  else
    if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
      die "auto-detection tool $RECOVER_TOOL needs $PYTHON_BIN, which was not found; pass LBP_PM_WWS_* / LBP_VOICE_JOBS explicitly."
    fi
    if ! RECOVER_ENV=$("$PYTHON_BIN" "$RECOVER_TOOL" --eboot "$EBOOT" --emit-relift-env); then
      die "SPU blob auto-detection failed ($RECOVER_TOOL --eboot $EBOOT); pass LBP_PM_WWS_* / LBP_VOICE_JOBS explicitly."
    fi
    [ -n "$RECOVER_ENV" ] || die "SPU blob auto-detection returned empty output; pass LBP_PM_WWS_* / LBP_VOICE_JOBS explicitly."
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      case "$line" in
        LBP_PM_WWS_VA=0x[0-9A-Fa-f]*) ;;
        LBP_PM_WWS_LEN=[0-9]*) ;;
        LBP_PM_WWS_LS=0x[0-9A-Fa-f]*) ;;
        LBP_VOICE_JOBS=0x[0-9A-Fa-f]*:[0-9]*) ;;
        *) die "SPU blob auto-detection returned unexpected output: $line" ;;
      esac
    done <<< "$RECOVER_ENV"
    for _key in LBP_PM_WWS_VA LBP_PM_WWS_LEN LBP_PM_WWS_LS LBP_VOICE_JOBS; do
      _count=$(printf '%s\n' "$RECOVER_ENV" | grep -c "^${_key}=" || true)
      [ "$_count" -eq 1 ] || die "SPU blob auto-detection returned $_count '${_key}=' line(s), expected 1"
    done
    _old_pm_wws_va="${LBP_PM_WWS_VA:-}"
    _old_pm_wws_len="${LBP_PM_WWS_LEN:-}"
    _old_pm_wws_ls="${LBP_PM_WWS_LS:-}"
    _old_voice_jobs="${LBP_VOICE_JOBS:-}"
    eval "$RECOVER_ENV"
    if [ -n "$_old_pm_wws_va" ]; then LBP_PM_WWS_VA="$_old_pm_wws_va"; fi
    if [ -n "$_old_pm_wws_len" ]; then LBP_PM_WWS_LEN="$_old_pm_wws_len"; fi
    if [ -n "$_old_pm_wws_ls" ]; then LBP_PM_WWS_LS="$_old_pm_wws_ls"; fi
    if [ -n "$_old_voice_jobs" ]; then LBP_VOICE_JOBS="$_old_voice_jobs"; fi
    export LBP_PM_WWS_VA LBP_PM_WWS_LEN LBP_PM_WWS_LS LBP_VOICE_JOBS
    log "Auto-detected raw SPU blobs: pm=$LBP_PM_WWS_VA len=$LBP_PM_WWS_LEN ls=$LBP_PM_WWS_LS voice=$LBP_VOICE_JOBS"
  fi
fi

mkdir -p "$STAGE"
apply_patch() {
  local dir="$1" patch="$2"
  ( cd "$dir" && git apply --whitespace=nowarn -p1 "$patch" ) || die "failed to apply $patch in $dir"
}

log "Staging ps3recomp from $PS3_REV ($PS3RECOMP_REF)"
safe_rm_rf_under "$STAGE_ROOT" "$PS3"
safe_rm_rf_under "$STAGE_ROOT" "$LBC"
mkdir -p "$PS3" "$LBC"
git -C "$PS3RECOMP_SRC" archive "$PS3RECOMP_REF" | tar -x -C "$PS3"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-win.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-gfxfix.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-paths.patch"
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkwin.patch"
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkwin-m3.patch"
fi
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-crashdiag.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-inputfix.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufix.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-logfix.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkstats.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-micstub.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-storefast.patch"
# Vulkan-only runtime patches (WPOS window conversion, GPU snapshots, shader
# variant cache/pack). Runtime only: they must NOT enter the lift PATCH_HASH.
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-wposfix.patch"
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vksnap.patch"
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-shadercache.patch"
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkbatch.patch"
fi
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-asynclog.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-statsv2.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-usleepbackoff.patch"
# usleep(0) as a scheduler yield + usleep request histogram
# (PS3_USLEEP0_YIELD / PS3_USLEEP_HIST). Runtime-only, all backends: it must
# NOT enter the lift PATCH_HASH (it changes no lifter or lift-output tooling).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-usleepyield.patch"
# PS3RECOMP_BISECT diagnostics (skipdraw/skiptex/skipengine cuts + eng=/vrec=/
# drain= STATS fields). Runtime-only, Vulkan-only: the cuts and the STATS line
# it extends live in the Vulkan path, so it must NOT enter the lift PATCH_HASH.
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-bisect.patch"
  # CI fix for the patch above: tools/test_rsx_immediate_vertices.py compiles
  # rsx_draw_engine.c on its own, so it must also compile libs/video/rsx_bisect.c
  # now that the engine calls rsx_bisect_on(). Tooling only, no runtime effect;
  # it must NOT enter the lift PATCH_HASH.
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-bisecttestfix.patch"
fi
# Opt-in FMOD DSP plugin lift path (PS3_FMOD_LIFT=1): byte-equality gate + counters
# in the shared SPU dispatch layer. Runtime-only, all backends, off by default, so it
# must NOT enter the lift PATCH_HASH.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fmodlift.patch"
# CI fix for 23, like 22 for 21: the SPU fixtures in tools/ compile runtime/spu/
# spu_channels.c with a hand-written source list, so they must also compile the gate
# TU that list does not know about (was: undefined reference spu_fmod_resolve,
# 63 pass / 5 fail). Tooling only, no runtime effect, so it is not in the lift
# PATCH_HASH; recorded in VK_PATCH_HASH the same way patch 22 is.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fmodtestfix.patch"
# Frame-pacing/thread/SPU-job diagnostics (PS3_PACE_STATS / PS3_THREAD_PROF /
# PS3_SPUJOB_PROF, all default OFF; the Windows launcher turns them on). Pure
# diagnostic, runtime-only, all backends: it changes no lifter or lift-output
# tooling, so it must NOT enter the lift PATCH_HASH (and, like usleepyield and
# fmodlift, it is not in VK_PATCH_HASH either).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-diagcounters.patch"
# Frame-pacing experiment knobs (PS3_SETWAITFLIP=legacy|pump|block,
# PS3_VBLANK_HZ, PS3_FLIP_IMMEDIATE, PS3_USLEEP0_NAP_US; all legacy/off by
# default; launcher only documents them). Runtime-only, all backends: no
# lifter or lift-output tooling change, so it must NOT enter the lift
# PATCH_HASH (nor VK_PATCH_HASH, like diagcounters). Extends the same
# functions as 25; keep 25 in the stack if this one is applied. Slot 26, before
# audiointerp (27) -- the two touch disjoint files.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-paceknobs.patch"
# Truthful unlifted-LS log, SPU_INTERP_UNLIFTED semantics (unset = interpret,
# =0 = old loud stop) and the [mfc0] zero-size MFC rejection tally. Runtime-only,
# all backends, not lift-hashed (changes no lifter or lifted-output tooling).
# Applied after diagcounters (25) and paceknobs (26) -- 25 and 27 edit the
# unlifted-LS block in runtime/spu/spu_channels.c, so these hunks are generated
# on top of 25; 26 touches cellGcmSys.c/boot_main.cpp/sys_timer.c only.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-audiointerp.patch"
# Second-wave host profiling (PS3_HOSTPROF / PS3_GPROF_HZ, default OFF in the
# runtime; the Windows launcher turns them on): [GPROF2] per-thread sampled
# top-8, [SPUJOBS] per-job-binary stage/compute/wait table, [AUDIO] health +
# interpreter buckets, [FRAMEBRK] frame split, [HOSTINFO] startup line.
# Runtime-only, all backends (changes no lifter or lifted-output tooling), so
# it must NOT enter the lift PATCH_HASH (nor VK_PATCH_HASH, like 25/27).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-hostprof.patch"
# Fast SPU interpreter behind PS3_SPU_INTERP_FAST (default OFF in the runtime;
# the Windows launcher turns it on): predecoded per-LS-address decode cache
# owned by the platform slot (Windows FLS per fiber, POSIX pthread key per OS
# thread; freed by its destructor), exact per-step rejoin probe (no cached
# answer), inlined threaded-dispatch execute switch, fast LS quadword accessors.
# Legacy loop
# unchanged and byte-identical when off (diagnostics/LS probes force it).
# Runtime-only, all backends; slot 29 after hostprof (28) and before pmwait (30).
# It changes no lifter or lift-output tooling, so it must NOT enter the lift
# PATCH_HASH (nor VK_PATCH_HASH, like 23/25-28). It only modifies
# runtime/spu/spu_interp.c and adds tools/test_spu_interp_fast.py (extends
# tools/test_spu_interpreter_handoff.py); no fixture source lists change.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spuinterpfast.patch"
# SLOT 30: ps3recomp-lbp-pmwait -- PS3_PMWAIT_PROF=1 SPURS policy-module
# wall-vs-CPU split + [PMWAIT] site/counter table, plus three A/B knobs that
# default to LEGACY (PS3_PM_NOWAKE_GUARD=1, PS3_PM_SLOTCACHE=1,
# PS3_LOCKLINE_BACKOFF=<n>). Runtime-only, all backends, not lift-hashed.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-pmwait.patch"
# SLOT 31: ps3recomp-lbp-spusimd -- x86 SSSE3/SSE4.1 forms (one pshufb) of the
# quadword byte rotate/shift helpers rotqbyi/rotqby/rotqbybi/shlqbyi/shlqby/
# shlqbybi in runtime/spu/spu_helpers.h, scalar fallback kept (NEON untouched),
# kill switch -DSPU_NO_X86_SIMD, plus the host test tools/test_spu_simd.py.
# Runtime-only, all backends, not lift-hashed (changes no lifter or lifted
# output, so NOT in PATCH_HASH; not in VK_PATCH_HASH either, like 25-28/30).
# The lift cache stays valid: only the compile flags / header helper change.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spusimd.patch"
# SLOT 32: ps3recomp-lbp-spumon -- [THREADS] 128-row cap / CPU-sorted rows /
# PS3_THREADS_MAX (main always shown; cpu_total over ALL threads), spu-task
# thread names with their SPU image id, active-run accounting for persistent
# SPU tasks in the per-image and per-binary [SPUJOBS] tables (active=1,
# wall+thread CPU ms/s), SPU PC publication via hostprof_spu_set_pc at
# trampoline/channel paths for [GPROF2], and per-second [SPUTASK] lines.
# Runtime-only, all backends, not lift-hashed. No LittleBigRecomp half.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spumon.patch"
# SLOT 33: ps3recomp-lbp-lsnoprobe -- gate the per-LS-access diagnostic
# probes/watchpoints (SPU_LS_WATCH / SPU_LS_LOWREAD / SPU_SMC_WATCH / WWS
# policy buffer probes) in spu_context.h under SPU_LS_NO_PROBES, and print
# one startup line from the runtime when a compiled-out knob is set
# (SPU_LIFTED_NO_PROBES). Runtime-only diagnostics gating, all backends;
# the macro is defined only by littlebigrecomp-win-lsnoprobe on the lifted
# SPU TUs, so runtime TUs keep full diagnostics; NOT in PATCH_HASH or
# VK_PATCH_HASH (no lifter/lifted-output/tooling change, no relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-lsnoprobe.patch"
# SLOT 35: ps3recomp-lbp-spufast -- monitoring-cost fast paths (runtime +
# headers only, no lifter/lifted-output change): PS3_PMWAIT_SITES per-op site
# clocks opt-in (default OFF under PS3_PMWAIT_PROF=1: keeps run wall/CPU split
# + counters), per-context mfc_engine cache (ctx->mfc_cache, cleared in
# spu_mfc_release), inline SPU_DRAIN/spu_drain_call gate fast paths (flags
# init from spu_run_with_halt; exact steps/stack-reset/LS0 semantics; full
# hooks whenever functional or diagnostic work exists) and -fno-ms-tls-guards
# for the SPU runtime C TUs on Windows/clang-cl. All backends; runtime-only,
# so NOT in PATCH_HASH or VK_PATCH_HASH (no relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufast.patch"
# SLOT 36: ps3recomp-lbp-spufp -- x86 SSE4.1/SSE2 vector fast paths (four
# lanes at once) for the SPU single-precision FP helpers in
# runtime/spu/spu_helpers.h (fa/fs/fm/fma/fms/fnms fast path + scalar lane
# fix-up, fceq/fcgt/fcmeq/fcmgt, cflts/cfltu/csflt/cuflt, fi,
# frest/frsqest), guarded by __SSE4_1__ with the scalar helpers as fallback
# (NEON path untouched), kill switch -DSPU_NO_X86_FP_SIMD, plus host test
# tools/test_spu_fp_simd.py + runtime/spu/tests/test_spu_fp_simd.c.
# Header-inline only: no lifted-output change, no compile-flag change (the
# lifted SPU TUs already get -msse4.1 from slot 31 spusimd), so NOT in
# PATCH_HASH or VK_PATCH_HASH and the lift cache stays valid. Slot 36,
# applied after slot 35 spufast. Slot 40 spufp2 applies right after 36; patch
# 34 fmodlift2 applies after 40 (authoritative order 33 -> 35 -> 36 -> 40 ->
# 34 -> 38 -> 41; order is disjoint because 36/40 touch only
# runtime/spu/spu_helpers.h + their own tests, while 34 touches other SPU
# runtime files).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufp.patch"
# SLOT 40: ps3recomp-lbp-spufp2 -- follow-up to slot 36 spufp in
# runtime/spu/spu_helpers.h: out-of-line FP wrappers take/return a 16-byte
# vector_size(16) type (SysV x86-64 XMM; Windows/clang __vectorcall) while the
# public spu_fa/fs/fm/fma/fms/fnms stay ~4-instruction inline wrappers
# (non-clang Windows keeps the old aggregate wrappers; non-x86 hosts stay on
# NEON/scalar), slimmer FP
# fast-path admission (reject only denormal operands; exp-255 fails the
# result-range check) and double-compare normal-range test in spu__x86_trunc0,
# host-byte-order spu_shufb (no byte swaps, pshufb table specials) and SSE
# spu_selb. Adds the 13-op differential host test tools/test_spu_fp_diff.py +
# runtime/spu/tests/test_spu_fp_diff.c (bits vs scalar *_ref refs, small CI
# default, SPU_FP_DIFF_ITERS/argv for heavy runs). Header-inline only: no
# lifted-output or compile-flag change (the lifted SPU TUs already get
# -msse4.1 from slot 31 spusimd), so NOT in PATCH_HASH or VK_PATCH_HASH and
# the lift cache stays valid. Slot 40, applied after slot 36 spufp and before
# slot 34 fmodlift2.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufp2.patch"
# SLOT 34: ps3recomp-lbp-fmodlift2 -- corrected FMOD DSP plugin lift
# (APPLY ORDER: after slot 40 spufp2; patch numbers are labels, apply order is
# 33 lsnoprobe -> 35 spufast -> 36 spufp -> 40 spufp2 -> 34 fmodlift2 -> 38
# negrejoin -> 41 spursarg9; 34 is
# rebased on 35's context/drain; slots 36/40 only touch spu_helpers.h + their
# own tests, so no source overlap) (replaces
# the body of patch 23's spu_fmod_lift.c/.h): natural-base base-relative lift
# (spu_lifter.py --plugin-base-rel + ctx->ls_base; plugin-only heqi halt
# helper for pc/stop_code parity, main lifted tree unchanged), content-signature
# registration at any runtime base in the CALLING CONTEXT's own instance
# table (per-context ownership/token, no cross-context serve/poison),
# full-executable-segment gate with GET/PUT/atomic/direct-LS invalidation and
# a central spu_fmod_ls_dirty(ctx,lsa,len) span guard covering direct stores,
# LV2 write_ls/image loads/group start, policy KBE32/PM image, jobdrain and
# thread/image copies (packed global range guard + page mask/generation; hook
# outside SPU_LS_NO_PROBES; unaligned straddles caught), content-resolved
# overlapping instances, gated spu_drain_call resume, and PS3_FMOD_LIFT_VERIFY
# self-check on a side-effect-isolated context+LS shadow copy (first N
# invocations per entry, MFC command/PUT-byte/channel/GPR/LS/pc/status/stop_code
# compare; TLS shadow interpreter mode suppresses event/global/trace/HLE/
# profiler/print side effects; no 64-hop cap, budget exhaustion is inconclusive
# and refunds the verify slot; any real mismatch including abort-path pc/
# stop_code disables that plugin).
# Runtime/tool patch, off by default (PS3_FMOD_LIFT=1). The Windows launcher
# also ships it OFF (commented rem set lines) until a real Windows audio run
# demonstrates it; PS3_FMOD_LIFT_VERIFY=64 is the suggested opt-in for a
# developer test. Not in the lift PATCH_HASH; not in VK_PATCH_HASH either (all
# backends), following patch 23. The generated plugin sources come from the
# lift step (tools/lbp_fmod_lift.sh), not the main relift; a developer
# LBP_DIST_REUSE=1 tree from before this patch must relift (registration and
# halt-helper ABI changed).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fmodlift2.patch"
# SLOT 38: ps3recomp-lbp-negrejoin -- negative rejoin cache for the fast SPU
# interpreter (PS3_SPU_INTERP_FAST): a per-fiber/thread 256-entry direct-mapped
# table caches PCs that have NO lifted function for the current
# registry/residency generation (g_spu_lifted_gen) and ctx->image_id, so the
# fast loop stops paying a full spu_lifted_lookup() probe every step (measured
# 11.10 -> 5.92 ns/step on the real FMOD plugin loop, ~0.18-0.20 core saved).
# Every mutator that can change a lookup answer bumps the generation:
# spu_register_function, overlay source/sig/region registration, overlay
# note_get + resident_code/ovl/task residency in spu_channels.c, and FMOD
# plugin/function/instance registration, gate invalidation and disable in
# spu_fmod_lift.c. Kill switch PS3_SPU_NEGREJOIN=0 (default ON; bit-exact
# differential test runs both). Runtime-only, all backends, not lift-hashed
# (not in PATCH_HASH or VK_PATCH_HASH). APPLY ORDER: after slot 34 fmodlift2
# (33 -> 35 -> 36 -> 40 -> 34 -> 38); patch 34 rewrites spu_fmod_lift.c and updates
# spu_interp.c/.h + tools/test_spu_interp_fast.py, so a pre-34 slot would
# conflict with it. See docs/PATCH_STACK.md.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-negrejoin.patch"
# SLOT 41: ps3recomp-lbp-spursarg9 -- SPURS workload maxContention recovery
# (9th arg at guest SP+0x70, big-endian doubleword) behind the default-OFF
# knobs PS3_SPURS_WK_ARG9=1, PS3_SPURS_PM_MAXCONT=1..8, PS3_SPURS_PM_PRIO_ALL=1
# and the [SPURSLANES] per-lane diagnostic (PS3_SPURS_LANES=1 or implied by
# PS3_SPUJOB_PROF/PS3_HOSTPROF). Also fixes the non-underscore attr-init NID
# 0xFD4204D7 same dropped-arg9 class. Runtime-only, all backends: it changes
# no lifter or lifted-output tooling, so it must NOT enter the lift
# PATCH_HASH (nor VK_PATCH_HASH, like 23/25-36/34/38). Applied after slot 38
# negrejoin (order 33 -> 35 -> 36 -> 40 -> 34 -> 38 -> 41 -> 42; patch 38 applies after 34
# and touches spu_interp/spu_channels/spu_fmod_lift; patch 41 touches
# cellSpurs/ppu_sysprx/tests, disjoint hunks; patch 42 spuchan is applied last).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spursarg9.patch"
# SLOT 42: ps3recomp-lbp-spuchan -- SPU hot-channel/DMA/profile fast paths,
# runtime-only (three separable parts in one patch, each with its own
# sentinel in patchstack-lib.sh):
#   A. spu_channels.c: out-of-line noinline spu_wrch_mfc_op for MFC_Cmd /
#      WrTagUpdate / stall-ack / other MFC channels and an early inline
#      switch for the six plain MFC parameter registers (MFC_LSA, MFC_EAH,
#      MFC_EAL, MFC_Size, MFC_TagID masked 0x1F, MFC_WrTagMask) after the
#      unchanged fmod-verify / SPU_CHHIST / hostprof / pmwait hooks.
#      Removes the ~1.2 KB frame/6-register save from every channel write.
#   B. spu_dma.h: spu_dma_has_poison() SIMD POISON-DMA scan (SSE2 16 B per
#      compare + scalar tail; identical result/log) and g_spu_ls_watch_n
#      fast gate skipping spu_ls_watch_list on ordinary GETs.
#   C. hostprof.[ch] + boot_main.cpp: PS3_GPROF_TOP=<1..64> (default 8)
#      knob for [GPROF2] top-N rows, HOSTPROF_TOP_MAX 8 -> 64, and
#      hostprof_gprof_top() (garbage warns once and uses 8).
# Runtime-only, all backends, no lifter/lifted-output/compile-flag change:
# NOT in PATCH_HASH or VK_PATCH_HASH (no relift). APPLY ORDER: last, after
# slots 38 negrejoin and 41 spursarg9 (33 -> 35 -> 36 -> 34 -> 38 -> 41 ->
# 42; 38 also edits spu_channels.c; hunks disjoint, regenerated against the
# post-38 stack). See docs/PATCH_STACK.md.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spuchan.patch"
# SLOT 39: ps3recomp-lbp-fmodreplay -- FMOD self-check input replay
# (applied AFTER patch 42 spuchan, i.e. 36 spufp -> 40 spufp2 ->
# 34 fmodlift2 -> 38 negrejoin -> 41 spursarg9 -> 42 spuchan -> 39 fmodreplay; touches spu_fmod_lift.c/.h, spu_dma.h and
# spu_channels.c). The PS3_FMOD_LIFT_VERIFY shadow now replays the exact GET
# bytes the reference interpreter pass read post-transfer (incl. GETLLAR
# lines) + the reference GETLLAR/PUTLLC atomic outcome, and records/replays
# spu_rdch SPU_RdDec + SPU_RdEventStat time/host-state inputs with a
# channel-sequence pairing guard (rdch_count / rdch@i mismatches), with
# EventStat pre-read event/reservation state compared against the reference
# plus WrEventAck/WrEventMask wrch log compare (evw_count/evw@i/rdch_state)
# so a wrong ack cannot be erased by the post-state replay. Proven
# case: image 65 GET bounce buffer (ls@0x258FD); image 70 is an SPU_RdDec
# time-accumulator divergence (ls@0x2D101); image 86 (ls@0x27035, no DMA,
# lifted==interp in random differentials) remains unexplained - the dump
# knob PS3_FMOD_LIFT_DUMP=<N> prints pre-entry GPR args + first N differing
# LS bytes on mismatch for the next real run. 128 KiB GET cap/overflow and
# list-element GETs are inconclusive, never a mismatch; op-log compare also
# fixes the old `!bad_reg` bug that hid mfc/rdch log diffs on a clean GPR
# compare. Runtime only, off by default (PS3_FMOD_LIFT unset/0, VERIFY 0);
# not in PATCH_HASH or VK_PATCH_HASH (no lifter/lifted output change, no
# relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fmodreplay.patch"
# SLOT 45: ps3recomp-lbp-usleepprecise -- precise timed usleep(>=1 ms)
# behind PS3_USLEEP_PRECISE=1 (runtime default OFF, byte-identical old path
# when off) + o1000n/o1000p50/o1000p99 overshoot fields on the [USLEEP]
# histogram line (PS3_USLEEP_HIST=1 only). Touches runtime/syscalls/
# sys_timer.c and adds tests/test_usleep_precise.c + tools/test_usleep_precise.py.
# Runtime-only, all backends, no lifter/lifted-output/compile-flag change:
# NOT in PATCH_HASH or VK_PATCH_HASH (no relift). APPLY ORDER: after slot 39
# fmodreplay and before slot 43 metrics (39 -> 45 -> 43 -> 44 vkbatchfast); all other ps3recomp slots leave sys_timer.c unchanged since slot
# 26 paceknobs; disjoint source files from 39 and 43.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-usleepprecise.patch"
# SLOT 43: ps3recomp-lbp-metrics -- runtime diagnostics (applied after 45
# usleepprecise, last on main: ... fmodreplay -> 45 usleepprecise -> 43
# metrics; 44 vkbatchfast will follow): (1) PS3_FRAMETIME=1 (runtime default OFF; Windows launcher ON)
# records the frame (present/flip) interval and the game-frame time (guest
# flip-request interval) at the existing pacing hooks and prints one compact
# [FRAMETIME] line per second on the existing 1 Hz reporter thread (p50/p95/
# p99/max over a sliding window of the last 512 samples) plus one
# [FRAMETIME][TOTAL] whole-run line at exit; (2) PS3_VK_GPU_TIME=1 (default
# OFF; requires PS3_FRAMETIME=1) adds per-frame GPU ms from Vulkan
# VK_QUERY_TYPE_TIMESTAMP pairs (resolved after the previous submission's
# fence wait, no stalls) as a gpu(...) field to those lines; (3) vkstats
# per-draw phase sub-timers behind PS3_VK_DRAW_PHASES=1 (default OFF;
# requires PS3RECOMP_VK_STATS=1): one [RSX vulkan][DRAW] line per second with
# the per-draw recording phases named in .tmp/n5/rsx/report.md (vrec/other/
# res/alloc/prep/upd/mem/bar/rp/bind/draw, call counters, per-draw vrec
# log2-us p50/p90/p99/max, b_other, tslot counters). All off by default: cached int checks,
# no clocks, no new threads, no spinning. Pure percentile logic + synthetic
# host test tools/test_frametime.py; tools/test_gcm_map_flags.py links the new
# runtime/diag/frametime.c like pace_stats.c. Runtime-only, all backends (the
# Vulkan halves sit in rsx_vulkan_backend.c); no lifter or lifted-output
# tooling change, so NOT in PATCH_HASH or VK_PATCH_HASH (no relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-metrics.patch"
# SLOT 44 (Vulkan only): ps3recomp-lbp-vkbatchfast -- batched-draw fast path
# behind the default-OFF knob PS3RECOMP_VK_BATCH_FAST=1 (requires the patch-16
# PS3RECOMP_VK_BATCH master, default on): dynamic-UBO descriptor set cache
# (bounded, never rewritten while in use), persistent render pass across
# same-target draws with pass-close hooks before every non-draw command and
# feedback draws, pipeline/viewport/scissor/stencil-ref/depth-bounds bind
# elision, unchanged OFF path; fast-path counters appended to the shutdown
# [RSX vulkan][BATCH] vkstats line. Adds the lavapipe ctest vk_batch_stream
# (libs/video/tests/test_vk_batch_stream.c + CMake). Runtime/test only, no
# lifted-output change: NOT in PATCH_HASH, in VK_PATCH_HASH; no relift.
# Applied after 39 fmodreplay -> 45 usleepprecise -> 43 metrics
# (final order 39 -> 45 -> 43 -> 44).
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkbatchfast.patch"
fi
# SLOT 46 (Vulkan only, applied last): ps3recomp-lbp-snaprelease -- deferred
# colour-feedback snapshot release + bounded snapshot-image recycle pool in
# libs/video/rsx_vulkan_backend.c behind PS3RECOMP_VK_SNAP_DEFER (default ON,
# "0" restores the old synchronous quiesce-and-destroy release path) with
# PS3RECOMP_VK_SNAP_POOL (default 4), PS3RECOMP_VK_SNAP_RETIRE (default 16)
# and PS3RECOMP_VK_SNAP_POOL_MB (default 96 MB across pool+retire) caps and
# stale-target eviction. Adds the lavapipe ctest vk_snap_stream and stats
# fields ([STATS] snnew/snrec/sndef/snfw/snpool/snret, shutdown [SNAP] line).
# Runtime/test only, no lifter or lifted-output change: NOT in PATCH_HASH,
# in VK_PATCH_HASH; no relift. Final order ... 39 -> 45 -> 43 -> 44 -> 46.
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-snaprelease.patch"
fi
# SLOT 47 (all backends, applied last): ps3recomp-lbp-lift86 -- FMOD DSP plugin
# lift correctness + steady-state performance (patch 34/39 follow-up), runtime
# only, no lifted-output change. (1) multi-GET plugin load accumulation: a
# plugin whose executable segment exceeds one MFC DMA (image 69 / spu_0005
# code_size 0x6430 > 16 KiB) is registered once its GET chunks cover the whole
# segment and the content signature + full-segment gate hash match; any non-GET
# LS write or invalid overlapping GET resets the partial tracker. (2) exact-
# range gate invalidation (no 4 KiB-page false invalidation on plugin data in a
# shared page) + drop an instance whose gate hash fails instead of keeping it
# invalidating/rehashing forever (fixes interpreted plugin ~50 ns/step ->
# ~10 ns/step with PS3_FMOD_LIFT=1). (3) self-check shadow status normalized to
# SPU_STATUS_RUNNING like the reference interpreter, fixing the owner-log
# image 86 entry 0x252F8 ls@0x27035 false MISMATCH (trampoline target skipped).
# Runtime-only: NOT in PATCH_HASH or VK_PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-lift86.patch"
# SLOT 50 (Vulkan only, applied after 47 and before 52/53): ps3recomp-lbp-rsxbind -- GPU depth
# sampling extension (cleared-only zeta, linear top-left crop with matching
# row stride, Z16/format reject counters; PS3RECOMP_RSX_DEPTH_GPU default ON,
# "0" restores the old decision rules) plus exact engine memoisation
# (texture-slot hash index, pipeline-key hash table, bind-textures state memo
# and pipeline result memo; PS3RECOMP_RSX_MEMO default ON, "0" disables the
# memos, PS3RECOMP_RSX_MEMO_VERIFY=1 recomputes and asserts equality), the
# depth rejection + memo counters on the [STATS] line, engine tests
# (tools/test_rsx_engine_opt.py) and the lavapipe ctest vk_rsxbind. Runtime
# and test only, no lifter or lifted-output change: NOT in PATCH_HASH, in
# VK_PATCH_HASH; no relift. Final order ... 43 -> 44 -> 46 -> 47 -> 50 -> 52 -> 53.
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-rsxbind.patch"
fi
# SLOT 52 (all backends, applied after 47): ps3recomp-lbp-vblankbeat --
# PS3_VBLANK_BEAT=1 (runtime default OFF; owner A/B) moves the 60 Hz
# cellGcmTickVBlank/TickFlip beat generation out of vblank_ticker into a
# dedicated high-resolution-timer-sleeping vblank/beat thread, so a long FIFO
# drain no longer postpones the guest's flip (owner log ultra phase: drain
# 982-1100 ms/s, beats/s collapsed 60 -> 9-11, main 63% in the flip poll).
# Ticker keeps present + drain; OFF keeps the original in-ticker loop
# byte-identical. Adds tools/test_vblank_beat.py. Runtime-only: no lifter,
# lifted-output or compile-flag change, so NOT in PATCH_HASH or VK_PATCH_HASH
# (no relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vblankbeat.patch"
# SLOT 53 (all backends, applied after 52): ps3recomp-lbp-profhot -- knob-free
# micro-optimisation in runtime/ppu/ppu_loader.cpp: per-thread last-RA cache
# in ppu_prof_resolve_host() (called on every lv2 syscall/HLE call: binary search (<= 18
# steps over the 4 MiB inverse table) -> one compare on repeat) and
# skip the timed lv2_syscall path for usleep(0) (syscall 141 r3==0, the guest
# yield: no two QPC reads, no SCBLOCK/trow accounting; non-zero usleeps and
# every other syscall unchanged; [USLEEP] b0 counts unaffected). Adds
# tools/test_profhot.py. Runtime-only: NOT in PATCH_HASH or VK_PATCH_HASH.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-profhot.patch"
# SLOT 51 (all backends, applied after 47/50/52/53):
# ps3recomp-lbp-pmnative -- opt-in native (SSE4.1/optional FMA3 + plain-C
# fallback) replacements of jobmod_a091e6316980_eC798 image 229 functions
# 0x6940/0xA9E0/0x88D8,
# keyed by (module signature, function entry), guarded by a runtime hash of
# the function's LS code bytes, hooked at the lifted-function dispatch.
# Knobs default OFF: PS3_PM_NATIVE=1 enables; PS3_PM_NATIVE_VERIFY=N shadow-
# checks the first N calls and disables permanently on mismatch. Runtime +
# host tests only, no lifter/lifted-output/compile-flag change: NOT in
# PATCH_HASH or VK_PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-pmnative.patch"
# SLOT 55 (all backends, applied right after 51 pmnative, before 49 snaprel2):
# ps3recomp-lbp-pmnfix -- fixes the pmnative verify path with several armed
# entries: lld-link /OPT:ICF folds the identical *_verify wrappers to one
# address, so spu_pm_find_verify(verify_fn) always returned the first entry
# (0x6940); once its budget was spent, 0xA9E0/0x88D8 verify calls ran the
# 0x6940 native kernel on their state (real-game PM state corruption ->
# pm_wws 0xA60 interrupt-handler recursion/stack overflow). find_verify now
# prefers the entry matching ctx->pc. Also hardens the verify shadow
# (per-thread marker; spu_halt/spu_restart_dispatch/spu_check_stack_reset/
# spu_irq_regs_maybe_restore suppress non-local exits for it, inherited
# irq_saved/srr0/host_depth/module_img_a00 cleared, nested shadow dispatch
# stays lifted), adds PS3_PM_NATIVE_SKIP= entry-list bisect knob + "verify
# begin" log, and host regression tests in tools/test_spu_pm_native.py and
# tools/test_spuchan.py. Runtime/test only, NOT in PATCH_HASH or
# VK_PATCH_HASH (no lifter/lifted-output/compile-flag change, no relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-pmnfix.patch"
# SLOT 49 (Vulkan only, applied last after 51 pmnative):
# ps3recomp-lbp-snaprel2 -- snapshot ultra-heavy phase: adaptive pool sizing
# (PS3RECOMP_VK_SNAP_POOL/RETIRE unset = grow on demand, 256 MB default cap
# capped at 1/16 device-local VRAM (1/32 UMA), PS3RECOMP_VK_SNAP_POOL_MB
# override, PS3RECOMP_VK_SNAP_IDLE_FRAMES idle shrink), bounded snapshot copies
# (PS3RECOMP_SNAP_PARTIAL, statically proven sampled texel rect,
# color_snapshot_rect backend seam), colour-target write serial + snapshot
# reuse (PS3RECOMP_SNAP_REUSE, all writers via eng_surface_wrote), stable cut
# views across recycle, merged colour-copy pre-barriers, per-snapshot CPU
# stats and snapshot counters on [STATS]/[SNAP]. Adds the lavapipe ctests
# vk_snap_workload (60 snapshots/frame at 1280x720) and vk_snap_cert
# (29-case adversarial certificate/wrap/reuse guard) and extends
# vk_snap_stream. Runtime/test only, no lifter or lifted-output change: NOT in
# PATCH_HASH, in VK_PATCH_HASH; no relift. Final order ... 46 -> 47 -> 50 -> 52 -> 53 -> 51 -> 55 -> 49 -> 57 -> 56.
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-snaprel2.patch"
fi
# SLOT 57 (all backends, applied last): ps3recomp-lbp-gcmclock --
# (A) cellGcmGetVBlankCount is read-only (returns s_vblank_count without the
# post-increment; the count advances only on the vblank beat) -- latent bug
# fix for titles that time off it, no LBP behaviour change (LBP does not
# import it). (C) PS3_HOSTPROF-only audio guest-producer miss counters in
# libs/audio/cellAudio.c: per-mixed-port-block all-zero slot -> guest_zero,
# same hash as the slot's previous read -> guest_stale, appended to the
# [AUDIO] line as guest_zero/s= guest_stale/s= (hostprof_audio_snap fields
# guest_zero/guest_stale; default OFF = no hash, output unchanged). Adds
# tools/test_audio_guest_miss.py (real cellAudio.c + fake producer + fake
# hostprof switch + SDL2 shim; counter correctness, PortOpen reset, hostprof
# gate, overhead print). Runtime/test only, no lifter/lifted-output/compile-
# flag change: NOT in PATCH_HASH or VK_PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-gcmclock.patch"
# SLOT 56 (all backends, applied last after 57): ps3recomp-lbp-liftfreeze --
# root-cause fix for the FMOD mixer task death ("[spu] img=4 exit:
# synthesised stop 0x0000 at LS 0x00A74" -> PPU FMOD mixer lwmutex deadlock)
# with the plugin lift ON: the self-check reference interpreter used gpr[0]
# as stop, but a computed jump (bi $rX switch table) inside a plugin can run
# with gpr[0] = an inner helper return address inside the plugin segment; the
# no-rejoin reference pass then ran past the plugin's real return into caller
# code and executed the image-4 taskset syscall wrapper at LS 0xA70 (the
# interpreter did not HLE it for image 4) whose zero word decoded as
# `stop 0`, leaving the real context STOPPED at pc=0xA74. Fix: skip
# self-check for inner-stop entries + fence reference/shadow interpreter
# passes to the plugin executable segment + align the interpreter's
# standalone 0xA70 task-syscall HLE gate with spu_indirect_branch. Also adds
# the hang monitoring diagnostics ([LWM-STUCK], PS3RECOMP_HANG_SECS default
# 12, synthesised-stop PC/word/LS dump, async RETURNED taskset warning), the
# opt-in PS3_FMOD_LIFT_REVERIFY=N periodic re-check (no refund loop on
# inconclusive re-checks), and the mixer-death safety net (loud log + disable
# the lift for the rest of the run + [HANG] note). Runtime/test only, not in
# PATCH_HASH or VK_PATCH_HASH, no relift. See docs/PATCH_STACK.md.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-liftfreeze.patch"
# SLOT 58 (all backends, applied last after 56): ps3recomp-lbp-dmafast --
# MFC DMA fast path (PS3_SPU_DMA_FAST default ON, =0 restores the exact legacy
# path): clean-run fast path for plain synchronous GET/PUT (skips the
# diagnostic-env maze, inline fixed-size copies for common small sizes, inline
# lock-line reserved-line scan, shared repeat/poison/zero-tick state), inline
# selected-PM gate for the per-channel pmwait hooks, and the FMOD GET-hook
# optimization (one shared 256-byte-window FNV signature per GET plus a
# content-prefix fast reject recorded only after the full signature+gate
# proof, instead of hashing every plugin's signature per aligned GET). Mass-
#ively cuts the mixer's per-block DMA cost (measured registered-plugin 2 KiB
# GET 2111 -> 127 ns, PUT 206 -> 141 ns, 16 B GET 76 -> 62 ns) with an exact
# differential host test (tools/test_spu_dma_fast.py). Runtime/test only, not
# in PATCH_HASH or VK_PATCH_HASH, no relift. See docs/PATCH_STACK.md.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-dmafast.patch"
# SLOT 59 (all backends, applied last after 58 dmafast): ps3recomp-lbp-audiokern2
# -- consolidated native audio kernels (opt-in PS3_FMOD_KERNELS=1, default OFF;
# requires PS3_FMOD_LIFT=1): FMOD plugin lowpass (image 79 0x800..0x9D4, packed
# 4-lane) and IMA-ADPCM stereo/mono (image 69 0x3270/0x3888) run with the
# master knob; compressor (image 72 0x218..0x298) needs
# PS3_FMOD_KERNEL_COMPRESSOR=1 and the image-4 (spu_0003_at_007D8580) 16-byte
# copy loop 0xA818<->0xA828 (exits 0xA83C/0xAB0C) needs
# PS3_FMOD_KERNEL_COPY=1 (both default OFF and not set in EXPERIMENTAL:
# per-call dispatch overhead made them slower on host).  One shared
# dispatcher/hook in SPU_DRAIN + spu_drain_call: plugin kernels guarded by
# spu_fmod_kernel_resolve() with the exact lifted contract (lift on, real LS,
# confirm range, content/state_gen gate, disabled, ONLY/MAX, registered lifted
# entry) and lifted_fn equality (never hijacks spu_indirect_branch); image-4
# guarded by lifted_fn == spu_lookup(entry, 4) (static code, no hash gate);
# PS3_FMOD_LIFT_VERIFY=N shadow self-check per kernel (full GPRs+LS+pc or
# documented live contract) with permanent per-kernel disable on mismatch.
# Also makes PS3_GPROF_TOP=64 cheap: single-pass [GPROF2] top-N selection in
# runtime/diag/hostprof.c.  Runtime/test only: NOT in PATCH_HASH or
# VK_PATCH_HASH; no relift.  See docs/PATCH_STACK.md.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-audiokern2.patch"
# SLOT 60 (Vulkan only, applied after 59): ps3recomp-lbp-rsxwait -- fewer
# stalls on the RSX/vblank thread: engine constants are kept in an ordinary-RAM
# copy (never read back from the mapped UBO; always on),
# PS3RECOMP_VK_TEX_DEFER=1 (texture create/release join the open batch) and
# PS3RECOMP_VK_ASYNC_PRESENT=1 (batch + display blit + window blit in one
# submission, fence waited on by the next command buffer). Both knobs default
# OFF, ON in EXPERIMENTAL. Runtime only: NOT in PATCH_HASH, in VK_PATCH_HASH.
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-rsxwait.patch"
fi
# SLOT 61 (all backends, after 60): ps3recomp-lbp-spudisc -- SPU function
# discovery no longer turns the `brsl rX,.+4; ai rX,rX,8; bi rX` long-branch
# idiom into 17 bogus one-instruction functions per site (46 job modules:
# 18273 -> 6431 functions). Changes tools/find_spu_functions.py and so the
# lifted job modules: IN PATCH_HASH (relift). No knob.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spudisc.patch"
# SLOT 62 (all backends, after 61): ps3recomp-lbp-spufp3 -- cheaper bit-exact
# SPU fa/fs/fm/fma/fms/fnms: round-to-nearest single plus its exact error term
# instead of two double halves; FMA3/AVX2 bodies chosen by CPUID at startup
# (-DSPU_NO_X86_FMA3 removes them). Header/test only: NOT in PATCH_HASH or
# VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufp3.patch"
# SLOT 63 (all backends, after 62): ps3recomp-lbp-spuint -- vector forms of
# the SPU integer/convert helpers that wrote their result piecewise (store-
# forwarding stalls), cheaper fi/fcgt/csflt, and a per-context early-out for
# the FMOD-plugin check on every LS store. Compile kill switch
# -DSPU_NO_X86_INT_SIMD. Runtime/test only: NOT in PATCH_HASH or
# VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spuint.patch"
# SLOT 64 (all backends, after 63): ps3recomp-lbp-spumerge -- job modules are
# lifted with --inline-hops: contiguous basic blocks become one C function, a
# branch between them is a goto instead of a trampoline hop (interrupts are still
# taken there), and loops keep their registers in C locals. Native-kernel entries
# keep their hop. LBP_JOBMOD_INLINE_HOPS=0 at build time restores one function per
# block. Changes the lifted job modules: IN PATCH_HASH (relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spumerge.patch"
# SLOT 65 (all backends, after 64): ps3recomp-lbp-spudma -- the DMA repeat
# watchdog no longer writes shared state on every transfer, the POISON-DMA scan
# tests 64 bytes per step, and the runtime-stub interpreter decodes lqd/stqd
# first. Runtime/test only: NOT in PATCH_HASH or VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spudma.patch"
# SLOT 66 (all backends, after 65): ps3recomp-lbp-spushufb -- x86 shufb
# merges the constant selectors with an OR instead of compare + blend. Header
# only: NOT in PATCH_HASH or VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spushufb.patch"
# SLOT 67 (all backends, after 66): ps3recomp-lbp-spucall -- the return
# half of a lifted SPU call is inline in merged job modules; recursion guard on
# merged functions; 16 MB stack reservation for the SPU workers. Changes
# tools/spu_merge.py, so it is IN PATCH_HASH (relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spucall.patch"
# SLOT 68 (all backends, applied last): ps3recomp-lbp-spuins -- short shufb for
# insertion masks the lifter can prove, ctx->ls read once per merged function,
# one compare for the per-store FMOD gate. Lifter change: IN PATCH_HASH.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spuins.patch"
# SLOT 69 (all backends, after 68): ps3recomp-lbp-audiostretch -- cellAudio
# output pump that never laps a late guest mixer (PS3_AUDIO_STRETCH=1, default
# OFF, ON in EXPERIMENTAL): the read index stops one slot short of a block that
# is not written yet and the missing time is filled by pitch-preserving time
# expansion instead of 5.3 ms holes. Runtime/test only: NOT in PATCH_HASH or
# VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-audiostretch.patch"
# SLOT 70 (all backends, after 69): ps3recomp-lbp-fmodgate -- the FMOD plugin
# content gate compares with a proven private copy of the code segment instead
# of hashing it byte by byte on every overlay load (PS3_FMOD_GATE_COPY=1,
# default OFF, ON in EXPERIMENTAL). Runtime/test only: NOT in PATCH_HASH or
# VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fmodgate.patch"
# SLOT 71 (all backends, after 70): ps3recomp-lbp-fmodmerge -- --inline-hops
# (patch 64) for the FMOD mixer image and, with --plugin-base-rel, for the FMOD
# plugins. IN PATCH_HASH (relift). LBP_FMOD_INLINE_HOPS=0 at build time restores
# one function per block.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fmodmerge.patch"
# SLOT 72 (all backends, after 71):
# ps3recomp-lbp-ppuvmx -- SSE2/FMA3 forms of the PPU vector float, compare and
# convert helpers in runtime/ppu/ppu_vmx.h, which ran lane by lane with fmaf()
# calls. Header/test only: NOT in PATCH_HASH or VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-ppuvmx.patch"
# SLOT 73 (all backends, after 72): ps3recomp-lbp-hlefast -- firmware import
# calls remember where their NID was found instead of walking up to 1,300 table
# entries each time; 64-entry call-site cache for the profiler breadcrumb.
# Runtime/test only: NOT in PATCH_HASH or VK_PATCH_HASH; no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-hlefast.patch"
# SLOT 74 (all backends, after 73): ps3recomp-lbp-ppugate -- the inline guest
# load/store gate of ppu_recomp.h becomes one range compare for a port that
# defines PPU_VM_FULL_SPACE (slot 75 does), a store looks up one lock line
# instead of two, and scalar fused multiply-adds use FMA3 when CPUID reports it.
# Changes the generated header and preamble: IN PATCH_HASH (relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-ppugate.patch"
# SLOT 76 (all backends, after 74): ps3recomp-lbp-spufma -- SPU fma/fms/fnms
# skip the rounding-error calculation unless the sum lands on a 24-bit boundary
# (AVX2/FMA3 body only), and the MFC parameter channel writes of modules lifted
# with --inline-hops become plain stores. Changes tools/spu_merge.py: IN
# PATCH_HASH (relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufma.patch"
# SLOT 77 (all backends, after 76): ps3recomp-lbp-aamask -- honour the RSX sample
# mask (NV4097_SET_ANTI_ALIASING_CONTROL) on antialiased targets. LBP draws
# see-through layers into one of two samples; ignoring the mask made them hide
# the scene behind (Pod: only the controller visible). Behind
# PS3RECOMP_RSX_SAMPLE_MASK (default OFF, ON in EXPERIMENTAL). Runtime only,
# not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-aamask.patch"
# SLOT 78 (all backends, after 77): ps3recomp-lbp-fpscap -- PS3_FPS_CAP=<n>
# holds the guest in its own flip wait so LBP runs at the 30 fps its physics
# expects (its own limiter needs an RSX semaphore wait the runtime skips).
# Default OFF, 30 in EXPERIMENTAL together with PS3_VBLANK_HZ=60. Runtime only,
# not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-fpscap.patch"
# SLOT 79 (all backends, after 78): ps3recomp-lbp-presentonce -- present each guest
# flip once; the ticker could show the same frame twice, so FPS counters read up
# to double. PS3_PRESENT_ONCE (default OFF, ON in EXPERIMENTAL). Runtime only,
# not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-presentonce.patch"
# SLOT 80 (Vulkan; log line in the shared engine, after 79): ps3recomp-lbp-pipecap --
# the Vulkan backend kept at most 512 pipelines and silently dropped every draw
# of a new material after that; LBP reached 512 in its first level (missing
# objects, empty Pod). Now 8192, samplers 64 -> 512, and full tables are logged.
# No knob. Runtime only, not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-pipecap.patch"
# SLOT 81 (Vulkan; appended last, after 80): ps3recomp-lbp-vkfpsui -- display-only
# Dear ImGui v1.90.9 stats overlay (FPS, draws, 1% low / p95 / p99, 1 Hz graph)
# drawn into the offscreen RGBA8 frame before the window blit, plus the
# present-to-present stats module; the Win32 titlebar FPS suffix is removed
# (the static title stays). PS3RECOMP_VK_OVERLAY=0/false/no/off disables it
# (no ImGui calls, no stats). ImGui is vendored bit-identical upstream v1.90.9;
# the loader stays dynamic (IMGUI_IMPL_VULKAN_NO_PROTOTYPES, no vulkan-1.dll
# import). Runtime/tests only, NOT in PATCH_HASH, NOT in VK_PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-vkfpsui.patch"
# SLOT 82 (shared engine and Vulkan, after 81): ps3recomp-lbp-clearscissor -- a
# colour CLEAR_SURFACE obeys the guest scissor. LBP clears one 128x128 tile of its
# 2048x2048 sticker atlas at a time; the full clear erased every other sticker.
# Depth/stencil clears are unchanged. No knob. Runtime only, not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-clearscissor.patch"
# SLOT 83 (shared engine and Vulkan, after 82): ps3recomp-lbp-texwindow -- a
# linear texture smaller than the render target at its address (same pitch) samples a
# copy of its own size. The whole target was bound, so LBP's in-level TV video filled
# only a quarter of the screen. No knob. Runtime only, not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-texwindow.patch"
# SLOT 84 (all backends, after 83): ps3recomp-lbp-ppurip -- [PPURIP]: names the guest
# functions the PPU threads really run, from the sampled instruction pointer.
# PS3_PPU_RIP (default OFF, 1 in Launcher.bat; needs PS3_HOSTPROF=1). Runtime only,
# not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-ppurip.patch"
# SLOT 85 (all backends, after 84): ps3recomp-lbp-pmnative2 -- two more native SPU
# job kernels under PS3_PM_NATIVE (same self-check): the noise loop 0x6988 of job
# module 15ab and the relaxation loop 0x9780 of a091. tools/lift_jobmods.py keeps
# those two entries: IN PATCH_HASH (relift).
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-pmnative2.patch"
# SLOT 86 (all backends, after 85): ps3recomp-lbp-corebudget -- waiting and SPU
# lane limits that follow the number of usable CPUs (PS3_CORE_BUDGET, default OFF,
# 4 in Launcher.bat = the 4-CPU limits on every PC), and resv_lock gives the core
# away after a bounded spin (no knob). Runtime only, not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-corebudget.patch"
# SLOT 87 (all backends, after 86): ps3recomp-lbp-spufastjmp -- SPU run exits and
# interrupt returns use longjmp without the Windows stack unwinder.
# PS3_SPU_FASTJMP (default OFF, 1 in Launcher.bat). Runtime only, not in
# PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufastjmp.patch"
# SLOT 88 (all backends, after 87): ps3recomp-lbp-ecowait -- 4-CPU plan of patch
# 86: 4 SPU job lanes instead of 3, usleep(0) naps after 64 polls instead of
# 256. No new knob (PS3_CORE_BUDGET). Runtime only, not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-ecowait.patch"
# SLOT 89 (all backends, after 88): ps3recomp-lbp-spuregs -- merged SPU functions
# keep registers in C locals between labels and calls and drop writes nobody
# reads; every rewritten stretch is proved equal to its input during the lift.
# Changes tools/spu_merge.py: IN PATCH_HASH (relift). LBP_SPU_BLOCK_REGS=0 at
# build time leaves the pass out.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spuregs.patch"
# SLOT 90 (all backends, after 89): ps3recomp-lbp-avx2 -- C code (SPU runtime and
# lifted SPU code) built for AVX2 + FMA3, SPU multiply and multiply-add inlined
# instead of called through a pointer. CMake option PS3RECOMP_X86_AVX2, set by
# LBP_AVX2 (default 1). Not in PATCH_HASH, no relift.
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-avx2.patch"
# Patches 91 to 95 are one merge each, so that any of them can be reverted alone:
# each keeps its lines between its own markers, here and in the other files.
# ---- 91 ----
# SLOT 91 (all backends, after 90): ps3recomp-lbp-pmmerge -- the job manager's
# interrupt save/restore stub (76 stores or loads in a row, twice per interrupt)
# is tested for first in spu_smc_microstep. Runtime only. The LittleBigRecomp half
# below changes how the job manager is lifted.
[ -f "$PATCHES/ps3recomp-lbp-pmmerge.patch" ] || die "missing $PATCHES/ps3recomp-lbp-pmmerge.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-pmmerge.patch"
# ---- 92 ----
# SLOT 92 (all backends, after 91): ps3recomp-lbp-spurip -- [SPURIP]: where the
# SPU job threads really spend their time, from sampled instruction pointers.
# PS3_SPU_RIP (default OFF, 1 in Launcher.bat; needs PS3_HOSTPROF=1). Runtime only,
# no relift.
[ -f "$PATCHES/ps3recomp-lbp-spurip.patch" ] || die "missing $PATCHES/ps3recomp-lbp-spurip.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spurip.patch"
# ---- 93 ----
# SLOT 93 (all backends, after 92): ps3recomp-lbp-spufprz -- SPU single-precision
# operations as one x86 instruction in truncating mode. CMake option
# PS3RECOMP_SPU_FP_RZ, set by LBP_SPU_FP_RZ (default 1; needs LBP_AVX2). Not in
# PATCH_HASH, no relift.
[ -f "$PATCHES/ps3recomp-lbp-spufprz.patch" ] || die "missing $PATCHES/ps3recomp-lbp-spufprz.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spufprz.patch"
# ---- 94 ----
# SLOT 94 (all backends, after 93): ps3recomp-lbp-spuscalar -- loops that move
# single words get a cheaper copy for all but their last pass
# (tools/spu_fastloop.py, used by tools/spu_merge.py). IN PATCH_HASH (relift).
# LBP_SPU_FAST_LOOPS=0 at build time leaves the copies out.
[ -f "$PATCHES/ps3recomp-lbp-spuscalar.patch" ] || die "missing $PATCHES/ps3recomp-lbp-spuscalar.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-spuscalar.patch"
# ---- 95 ----
# SLOT 95 (all backends, after 94): ps3recomp-lbp-dmatrim -- two needless jobs per
# SPU transfer gone: the walk over all job module signatures and the debug scan of
# outgoing data (SPU_POISON_DMA=1 brings that back). Runtime only, no relift.
[ -f "$PATCHES/ps3recomp-lbp-dmatrim.patch" ] || die "missing $PATCHES/ps3recomp-lbp-dmatrim.patch"
apply_patch "$PS3" "$PATCHES/ps3recomp-lbp-dmatrim.patch"
# ---- end 91-95 ----
log "Staging LittleBigRecomp (without nested ps3recomp/.git/generated trees)"
tar -C "$WORK/LittleBigRecomp" \
    --exclude=./.git --exclude=./ps3recomp --exclude=./analysis \
    --exclude=./src/recomp --exclude=./src/gen --exclude=./src/spu_gen \
    --exclude='./build*' -cf - . | tar -C "$LBC" -xf -
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win.patch"
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-paths.patch"
if [ "$RSX_BACKEND" = "vulkan" ]; then
  apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-vkcond.patch"
fi
# SLOT 31 (LittleBigRecomp half): littlebigrecomp-win-spusimd -- add a probed
# -msse4.1 to the lifted SPU TUs' COMPILE_OPTIONS in CMakeLists.txt so the
# spu_helpers.h SSE4.1 paths (spu_shufb and the spusimd permutes) are live in
# all 76 SPU_SOURCES objects (75 under src/spu_gen + spu_dispatch_mt.c; the
# runtime TUs already build with -msse4.1). Flags only, no lifted-output
# change and no source-file list change: NOT in PATCH_HASH (no relift; CMake
# reconfigures and changed flags/header mtimes rebuild the affected lifted
# objects, also in a persisted LBP_TMPFS=0 build dir) and not in
# VK_PATCH_HASH (all backends, like 25-28/30).
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-spusimd.patch"
# SLOT 33 (LittleBigRecomp half): littlebigrecomp-win-lsnoprobe -- option
# LBP_SPU_PROBES (default OFF = probes compiled out) adds SPU_LS_NO_PROBES to
# the 76 SPU_SOURCES lifted SPU objects (set_property APPEND, independent of
# the COMPILE_OPTIONS block) and SPU_LIFTED_NO_PROBES to ps3recomp_runtime for
# the startup warning line. Compile definitions only: no lifted-output change
# and no source-file list change, so NOT in PATCH_HASH (no relift; CMake
# reconfigures and header/definition changes rebuild the affected objects,
# also in a persisted LBP_TMPFS=0 build dir) and not in VK_PATCH_HASH (all
# backends, like 25-28/30/31).
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-lsnoprobe.patch"
# SLOT 35 (LittleBigRecomp half): littlebigrecomp-win-spufast -- add
# /clang:-fno-ms-tls-guards to the lifted SPU TUs' COMPILE_OPTIONS on
# Windows/clang-cl (static-CRT exe; drops the per-extern-TLS-access on-demand
# init guard: lifted pm_wws 266 guards / 208 calls -> 0). Flags only, no
# lifted-output change and no source-file list change: NOT in PATCH_HASH or
# VK_PATCH_HASH (no relift; CMake reconfigures and changed flags rebuild the
# affected lifted objects, also in a persisted LBP_TMPFS=0 build dir).
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-spufast.patch"
# SLOT 75: littlebigrecomp-win-ppufast -- lifted PPU files: no on-demand TLS
# guards, PPU_VM_FULL_SPACE (see slot 74), and FN_PROBE/FN_DUMP_AT hooks only
# with LBP_FN_PROBES=1. tools/add_fn_trace.py writes into the lifted files, so
# this one is IN PATCH_HASH (relift).
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-ppufast.patch"
# ---- 91, LittleBigRecomp half ----
# littlebigrecomp-win-pmmerge -- tools/relift_spu.sh lifts the SPURS job manager
# (pm_wws) with --inline-hops, like the job modules, and seeds its interrupt entry
# LS 0xA2C. IN PATCH_HASH (relift). LBP_PM_INLINE_HOPS=0 at build time = as before.
[ -f "$PATCHES/littlebigrecomp-win-pmmerge.patch" ] || die "missing $PATCHES/littlebigrecomp-win-pmmerge.patch"
apply_patch "$LBC" "$PATCHES/littlebigrecomp-win-pmmerge.patch"
# ---- end 91, LittleBigRecomp half ----

# ---- lift (fresh by default; LBP_DIST_REUSE=1 opts into reuse) ---------------
need_lift=1
if [ "$REUSE" = "1" ] && [ "${LBP_FORCE_LIFT:-0}" != "1" ] && \
   [ -s "$LIFT_OUT/recomp/ppu_recomp_table.cpp" ] && \
   [ -s "$LIFT_OUT/gen/ppu_hle_nids.cpp" ] && \
   [ -s "$LIFT_OUT/spu_gen/spu_workloads.c" ] && \
   [ -s "$LIFT_MARKER" ] && \
   grep -qxF "eboot_sha256=$EBOOT_SHA" "$LIFT_MARKER" && \
   grep -qxF "ps3recomp_commit=$PS3_REV" "$LIFT_MARKER" && \
   grep -qxF "patch_set_sha256=$PATCH_HASH" "$LIFT_MARKER" && \
   grep -qxF "code_end=${LBP_CODE_END:-auto}" "$LIFT_MARKER" && \
   grep -qxF "chunks=${LBP_CHUNKS:-48}" "$LIFT_MARKER" && \
   grep -qxF "pm_wws_va=${LBP_PM_WWS_VA:-default}" "$LIFT_MARKER" && \
   grep -qxF "pm_wws_len=${LBP_PM_WWS_LEN:-default}" "$LIFT_MARKER" && \
   grep -qxF "pm_wws_ls=${LBP_PM_WWS_LS:-default}" "$LIFT_MARKER" && \
   grep -qxF "voice_jobs=${LBP_VOICE_JOBS:-default}" "$LIFT_MARKER"; then
  need_lift=0
  log "Reusing lifted tree $LIFT_OUT (LBP_DIST_REUSE=1; marker matches EBOOT/ps3recomp/patches)"
elif [ "$REUSE" = "1" ] && [ "${LBP_FORCE_LIFT:-0}" != "1" ]; then
  log "Existing lifted tree missing or lift-info marker does not match current EBOOT/ps3recomp/patches; re-lifting"
elif [ -d "$OUT_STAGE/lifted" ]; then
  log "LBP_DIST_REUSE not set: ignoring the previous lift at $OUT_STAGE/lifted; lifting fresh in the work tree"
fi

if [ "$need_lift" = "1" ]; then
  log "Lifting (PPU + SPU) against the staged ps3recomp snapshot"
  safe_rm_rf_under "$STAGE_ROOT" "$LIFT_STAGE"
  safe_rm_rf_under "$LIFT_ROOT" "$LIFT_OUT"
  mkdir -p "$LIFT_STAGE/game" "$LIFT_STAGE/src" "$LIFT_OUT"
  ln -s "$PS3" "$LIFT_STAGE/ps3recomp"
  ln -s "$LBC/tools" "$LIFT_STAGE/tools"
  ln -s "$DISC" "$LIFT_STAGE/disc"
  ln -s "$EBOOT" "$LIFT_STAGE/game/EBOOT.elf"
  set +e
  (
    cd "$LIFT_STAGE"
    # Patch 71: merge the blocks of the FMOD mixer image too. 0xA83C/0xAB0C are
    # the exits of its native copy kernel (spu_fmod_kernels.c).
    if [ "${LBP_FMOD_INLINE_HOPS:-1}" != "0" ]; then
      export SPU_INLINE_HOPS_IMAGES="spu_0003_at_007D8580=0xA83C,0xAB0C"
    fi
    PYTHON="${PYTHON:-python3}" sh tools/relift.sh
  ) 2>&1 | tee "$OUT_STAGE/lift.log"
  lift_rc=${PIPESTATUS[0]}
  set -e
  if [ "$lift_rc" -ne 0 ]; then
    tail -30 "$OUT_STAGE/lift.log" >&2 || true
    die "relift.sh failed (exit $lift_rc); see $OUT_STAGE/lift.log (host: out/dist-win-work/lift.log) and $LIFT_STAGE"
  fi
  for f in src/recomp/ppu_recomp_table.cpp src/gen/ppu_hle_nids.cpp src/spu_gen/spu_workloads.c; do
    [ -s "$LIFT_STAGE/$f" ] || die "lift did not produce $f (see $OUT_STAGE/lift.log; stage kept at $LIFT_STAGE)"
  done
  # Scripted FMOD plugin lift step: lift each plugin at its NATURAL ELF
  # addresses with base-relative LS constants and emit src/spu_gen/fmod_register.c
  # (content signature + full executable-segment gate hash; runtime base comes
  # from the MFC GET at load time). No game bytes in the repo; nothing here is
  # reached unless PS3_FMOD_LIFT=1.
  set +e
  (
    cd "$LIFT_STAGE"
    PYTHON="${PYTHON:-python3}" sh "$WORK/tools/lbp_fmod_lift.sh" "$WORK/tools/lbp_fmod_bases.py"
  ) 2>&1 | tee -a "$OUT_STAGE/lift.log"
  fmod_lift_rc=${PIPESTATUS[0]}
  set -e
  if [ "$fmod_lift_rc" -ne 0 ]; then
    tail -30 "$OUT_STAGE/lift.log" >&2 || true
    die "lbp_fmod_lift.sh failed (exit $fmod_lift_rc); see $OUT_STAGE/lift.log (host: out/dist-win-work/lift.log)"
  fi
  grep -E "relift_spu: WARNING|WARNING:" "$OUT_STAGE/lift.log" | sed 's/^/LIFT WARNING: /' >&2 || true
  mv "$LIFT_STAGE/src/recomp" "$LIFT_OUT/recomp"
  mv "$LIFT_STAGE/src/gen" "$LIFT_OUT/gen"
  mv "$LIFT_STAGE/src/spu_gen" "$LIFT_OUT/spu_gen"
  if [ -d "$LIFT_STAGE/analysis" ]; then mv "$LIFT_STAGE/analysis" "$LIFT_OUT/analysis"; fi
  if [ "$REUSE" = "1" ]; then
    {
      echo "eboot_sha256=$EBOOT_SHA"
      echo "ps3recomp_ref=$PS3RECOMP_REF"
      echo "ps3recomp_commit=$PS3_REV"
      echo "patch_set_sha256=$PATCH_HASH"
      echo "code_end=${LBP_CODE_END:-auto}"
      echo "chunks=${LBP_CHUNKS:-48}"
      echo "pm_wws_va=${LBP_PM_WWS_VA:-default}"
      echo "pm_wws_len=${LBP_PM_WWS_LEN:-default}"
      echo "pm_wws_ls=${LBP_PM_WWS_LS:-default}"
      echo "voice_jobs=${LBP_VOICE_JOBS:-default}"
      echo "lifted=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } > "$LIFT_MARKER"
  else
    # No marker by default: nothing stale can be picked up by a later
    # LBP_DIST_REUSE=1 run until that run lifts (and writes its own marker).
    log "Fresh lift complete (no lift marker written; LBP_DIST_REUSE is off)"
  fi
  safe_rm_rf_under "$STAGE_ROOT" "$LIFT_STAGE"
fi
safe_rm_rf_under "$STAGE_ROOT" "$LBC/src/recomp"
safe_rm_rf_under "$STAGE_ROOT" "$LBC/src/gen"
safe_rm_rf_under "$STAGE_ROOT" "$LBC/src/spu_gen"
mkdir -p "$LBC/src"
cp -a "$LIFT_OUT/recomp" "$LBC/src/recomp"
cp -a "$LIFT_OUT/gen" "$LBC/src/gen"
cp -a "$LIFT_OUT/spu_gen" "$LBC/src/spu_gen"

# ---- configure + build -------------------------------------------------------
if [ "$SPU_PROBES" = "1" ]; then
  log "SPU per-LS probes: kept in lifted TUs (LBP_SPU_PROBES=1)"
else
  log "SPU per-LS probes: compiled out of lifted TUs (default; LBP_SPU_PROBES=1 keeps them)"
fi
SPU_PROBES_CMAKE=OFF
[ "$SPU_PROBES" = "1" ] && SPU_PROBES_CMAKE=ON
FN_PROBES_CMAKE=OFF
[ "$FN_PROBES" = "1" ] && FN_PROBES_CMAKE=ON
log "Configuring LittleBigRecomp (clang-cl, Ninja, Release, static CRT; RSX backend=$RSX_BACKEND)"
# Patch 90: AVX2 + FMA3 build of the C code; LBP_AVX2=0 = SSE4.1 as before.
AVX2_CMAKE=ON
[ "${LBP_AVX2:-1}" = "0" ] && AVX2_CMAKE=OFF
RSX_CMAKE_ARGS=()
# Patch 93: SPU float operations in truncating mode; LBP_SPU_FP_RZ=0 = as before.
[ "${LBP_SPU_FP_RZ:-1}" = "0" ] || RSX_CMAKE_ARGS+=(-DPS3RECOMP_SPU_FP_RZ=ON)
if [ "$RSX_BACKEND" = "vulkan" ]; then
  RSX_CMAKE_ARGS+=(-DPS3RECOMP_RSX_BACKEND=vulkan)
fi
cmake -S "$LBC" -B "$BUILD" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" \
    -DCMAKE_BUILD_TYPE=Release \
    -DPS3RECOMP_DIR="$PS3" \
    -DLBP_SPU_PROBES="$SPU_PROBES_CMAKE" \
    -DLBP_FN_PROBES="$FN_PROBES_CMAKE" \
    -DPS3RECOMP_X86_AVX2="$AVX2_CMAKE" \
    -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
    ${RSX_CMAKE_ARGS[@]+"${RSX_CMAKE_ARGS[@]}"} 2>&1 | tee "$OUT_STAGE/configure.log"
if [ "$RSX_BACKEND" = "vulkan" ]; then
  grep -q "Vulkan:.*RSX backend enabled" "$OUT_STAGE/configure.log" \
    || die "CMake did not enable the Vulkan RSX backend (see $OUT_STAGE/configure.log)"
  grep -q "Vulkan:.*guest programs available" "$OUT_STAGE/configure.log" \
    || die "Vulkan build has no glslang guest programs; use lbp1:win-builder-vk built with win-builder-glslang.patch"
fi

log "Building LittleBigRecomp.exe (-j $JOBS; this takes a while: 48 lifted chunks)"
cmake --build "$BUILD" --target LittleBigRecomp --parallel "$JOBS"
EXE="$BUILD/LittleBigRecomp.exe"
[ -s "$EXE" ] || die "build finished without $EXE"

# ---- package -----------------------------------------------------------------
log "Packaging $PKG"
safe_rm_rf_under "$OUT_ROOT" "$PKG"
mkdir -p "$PKG"
cp "$EXE" "$PKG/LittleBigRecomp.exe"
cp "$DIST_SRC/Launcher.bat" "$PKG/Launcher.bat"
if [ "$RSX_BACKEND" = "vulkan" ]; then
  # The single Launcher.bat is common to both packages; the Vulkan package
  # additionally gets the guest-program default (needed by the Vulkan draw
  # engine), a Vulkan block numbered 6c, and the D3D12-only frame-dump knob
  # lines/stanza neutralised (they are dead in a Vulkan-only exe). CRLF line
  # endings and the apostrophe-safe PowerShell lines are preserved byte-for-byte.
  python3 - "$PKG/Launcher.bat" <<'PYEOF'
import sys
p = sys.argv[1]
d = open(p, "rb").read()
ps_prefix = b"powershell -NoProfile -ExecutionPolicy Bypass -Command"
ps_before = [l for l in d.split(b"\r\n") if l.startswith(ps_prefix)]
assert len(ps_before) == 1, "expected exactly one apostrophe-safe PowerShell run line"

# Neutralise the D3D12-only frame-dump knob lines and section 6b stanza.
inert = b"rem [vulkan-package: D3D12-only, inert] "
repls = [
    (b'rem set "PS3RECOMP_D3D12_FRAME_DUMP=%ROOT%dumps"\r\n',
     inert + b'set "PS3RECOMP_D3D12_FRAME_DUMP=%ROOT%dumps"\r\n'),
    (b'rem set "PS3RECOMP_D3D12_FRAME_DUMP_EVERY=30"\r\n',
     inert + b'set "PS3RECOMP_D3D12_FRAME_DUMP_EVERY=30"\r\n'),
    (b'rem --- 6b. Frame-dump folder: created only when the dump knob is set ---\r\n',
     inert + b'--- 6b. Frame-dump folder (D3D12-only; dead in this Vulkan exe) ---\r\n'),
    (b'if not defined PS3RECOMP_D3D12_FRAME_DUMP goto :dumps_ready\r\n',
     inert + b'if not defined PS3RECOMP_D3D12_FRAME_DUMP goto :dumps_ready\r\n'),
    (b'if exist "%PS3RECOMP_D3D12_FRAME_DUMP%." goto :dumps_ready\r\n',
     inert + b'if exist "%PS3RECOMP_D3D12_FRAME_DUMP%." goto :dumps_ready\r\n'),
    (b'mkdir "%PS3RECOMP_D3D12_FRAME_DUMP%"\r\n',
     inert + b'mkdir "%PS3RECOMP_D3D12_FRAME_DUMP%"\r\n'),
    (b'if errorlevel 1 echo [warn] Could not create frame dump directory "%PS3RECOMP_D3D12_FRAME_DUMP%".\r\n',
     inert + b'if errorlevel 1 echo [warn] Could not create frame dump directory "%PS3RECOMP_D3D12_FRAME_DUMP%".\r\n'),
    (b'\r\n:dumps_ready\r\n',
     b'\r\n' + inert + b':dumps_ready\r\n'),
]
for old, new in repls:
    assert d.count(old) == 1, "launcher anchor missing/ambiguous: %r" % old
    d = d.replace(old, new, 1)

anchor = b"rem --- 7. Run, logging stdout+stderr"
block = (
    b"rem --- 6c. Vulkan RSX backend ------------------------------------------\r\n"
    b"rem This exe contains only the Vulkan backend. Guest shader programs\r\n"
    b"rem (HLSL -> SPIR-V through glslang) are enabled by this Vulkan package's\r\n"
    b"rem launcher; the knobs below are optional diagnostics (uncomment to use).\r\n"
    b"if not defined PS3RECOMP_VK_GUEST_PROGRAMS set \"PS3RECOMP_VK_GUEST_PROGRAMS=1\"\r\n"
    b"rem set PS3RECOMP_VK_WINDOW=0\r\n"
    b"rem set PS3RECOMP_VK_DEVICE=0\r\n"
    b"rem set PS3RECOMP_VK_DUMP=logs\\frame.ppm\r\n"
    b"rem set PS3RECOMP_VK_DUMP_EVERY=30\r\n"
    b"\r\n"
)
assert d.count(anchor) == 1, "launcher anchor missing/ambiguous: %r" % anchor
d = d.replace(anchor, block + anchor, 1)
ps_after = [l for l in d.split(b"\r\n") if l.startswith(ps_prefix)]
assert ps_after == ps_before, "PowerShell launch line changed"
assert b"\r\n" in d and b"\n" not in d.replace(b"\r\n", b""), "CRLF not preserved"
open(p, "wb").write(d)
PYEOF
fi

# The shipped launcher must be CRLF-only with no bare LF/CR (it is shipped
# verbatim apart from the Vulkan post-processing above).
python3 - "$PKG/Launcher.bat" <<'PYEOF'
import sys
for p in sys.argv[1:]:
    d = open(p, "rb").read()
    assert b"\r\n" in d, "empty or non-CRLF text file: %s" % p
    rest = d.replace(b"\r\n", b"")
    assert b"\n" not in rest and b"\r" not in rest, "not CRLF-only: %s" % p
PYEOF

# Package non-system DLLs data-driven from the PE import table. The xwin build
# uses XInput/WASAPI/D3D12 and static CRT, so normally there are none; SDL2.dll
# is copied only if the exe actually imports it (and the file exists).
OBJDUMP=""
for c in llvm-objdump /usr/lib/llvm-20/bin/llvm-objdump; do
  if command -v "$c" >/dev/null 2>&1; then OBJDUMP="$c"; break; fi
  if [ -x "$c" ]; then OBJDUMP="$c"; break; fi
done
[ -n "$OBJDUMP" ] || die "llvm-objdump not found; cannot verify exe DLL imports"
IMPORTS=$("$OBJDUMP" -p "$PKG/LittleBigRecomp.exe" | sed -n 's/.*DLL Name: //p' | sort -u)
[ -n "$IMPORTS" ] || die "could not read imported DLLs from $PKG/LittleBigRecomp.exe"
log "Imported DLLs: $(echo "$IMPORTS" | tr '\n' ' ')"
if echo "$IMPORTS" | grep -Eiq '^(vcruntime|msvcp|ucrtbase|api-ms-win-crt)'; then
  die "exe imports the dynamic MSVC/UCRT runtime; static CRT (/MT) did not take effect"
fi
while IFS= read -r dll; do
  [ -n "$dll" ] || continue
  lower=$(printf '%s' "$dll" | tr '[:upper:]' '[:lower:]')
  case "$lower" in
    d3d12.dll|dxgi.dll|d3dcompiler_47.dll|gdi32.dll|user32.dll|kernel32.dll|\
    winmm.dll|ws2_32.dll|xinput1_4.dll|xinput9_1_0.dll|bcrypt.dll|ole32.dll|\
    advapi32.dll|shell32.dll|oleaut32.dll|uuid.dll|comdlg32.dll|winspool.drv)
      ;;
    sdl2.dll)
      SDL2_DLL=/opt/winsdk/SDL2/lib/x64/SDL2.dll
      [ -f "$SDL2_DLL" ] || die "exe imports SDL2.dll but $SDL2_DLL is missing"
      cp "$SDL2_DLL" "$PKG/SDL2.dll"
      log "Copied SDL2.dll (imported by exe)"
      ;;
    vulkan-1.dll)
      die "exe statically imports vulkan-1.dll; the Vulkan loader must be loaded at run time (check for a stray link)"
      ;;
    *)
      die "exe imports unexpected DLL '$dll' that is not a Windows system DLL and has no packaging rule"
      ;;
  esac
done <<< "$IMPORTS"

EXE_SHA=$(sha256sum "$PKG/LittleBigRecomp.exe" | awk '{print $1}')
{
  echo "ps3recomp_ref=$PS3RECOMP_REF"
  echo "ps3recomp_commit=$PS3_REV"
  echo "eboot_sha256=$EBOOT_SHA"
  echo "rsx_backend=$RSX_BACKEND"
  echo "spu_ls_probes=${SPU_PROBES}"
  echo "fn_probes=${FN_PROBES}"
  echo "patch_set_sha256=$PATCH_HASH"
  echo "vk_patch_sha256=$VK_PATCH_HASH"
  echo "exe_sha256=$EXE_SHA"
  echo "exe_bytes=$(stat -c%s "$PKG/LittleBigRecomp.exe")"
  echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} | tee "$OUT_STAGE/build-info.txt"

log "Package contents ($PKG):"
ls -l "$PKG"
log "dist-win complete."
