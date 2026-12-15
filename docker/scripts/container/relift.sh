#!/usr/bin/env bash
# Runs INSIDE lbp1:tools (mounted at /work, /disc, /out).
# Runs the unmodified LittleBigRecomp/tools/relift.sh against a staging tree
# because the upstream script expects, relative to its cwd:
#   ps3recomp/       -- LittleBigRecomp/ps3recomp is an empty nested submodule;
#                       we symlink it to the top-level /work/ps3recomp.
#   game/EBOOT.elf   -- we symlink it to /disc/PS3_GAME/USRDIR/EBOOT.elf.
#   disc/            -- we symlink it to /disc (for relift_spu.sh jobmods).
# No submodule files are edited; outputs are then moved into the git-ignored
# LittleBigRecomp/src/{recomp,gen,spu_gen} and LittleBigRecomp/analysis/.
set -euo pipefail

STAGE=/work/out/relift-stage
SRC_ROOT=/work/LittleBigRecomp
DISC="${PS3_DISC:-/disc}"
EBOOT="$DISC/PS3_GAME/USRDIR/EBOOT.elf"

log() { printf '==> %s\n' "$*"; }

[ -f "$EBOOT" ] || {
  echo "ERROR: decrypted EBOOT not found at $EBOOT (expected via lbp1disc/ -> /disc:ro)." >&2
  exit 1
}
[ -f "$SRC_ROOT/tools/relift.sh" ] || {
  echo "ERROR: $SRC_ROOT/tools/relift.sh not found (is LittleBigRecomp checked out?)." >&2
  exit 1
}
[ -d /work/ps3recomp/tools ] || {
  echo "ERROR: /work/ps3recomp/tools not found (is the ps3recomp submodule present?)." >&2
  exit 1
}
[ -f "$DISC/PS3_GAME/USRDIR/data.sdat" ] || {
  echo "WARNING: $DISC/PS3_GAME/USRDIR/data.sdat not found; relift_spu.sh jobmod extraction may fail." >&2
}

log "Preparing staging tree $STAGE (symlinks only; submodules untouched)"
rm -rf "$STAGE"
mkdir -p "$STAGE/game" "$STAGE/src"
ln -s /work/ps3recomp "$STAGE/ps3recomp"
ln -s "$SRC_ROOT/tools" "$STAGE/tools"
ln -s "$DISC" "$STAGE/disc"
ln -s "$EBOOT" "$STAGE/game/EBOOT.elf"

log "Running LittleBigRecomp/tools/relift.sh"
(
  cd "$STAGE" || exit 1
  PYTHON="${PYTHON:-python3}" sh tools/relift.sh
)

# Publish generated outputs where LittleBigRecomp/CMakeLists.txt expects them.
# These directories are already ignored by LittleBigRecomp/.gitignore and the
# superproject .gitignore; no tracked files change.
for rel in src/recomp src/gen src/spu_gen analysis; do
  if [ ! -e "$STAGE/$rel" ]; then
    echo "WARNING: expected output $STAGE/$rel was not produced; skipping publish." >&2
    continue
  fi
  mkdir -p "$(dirname "$SRC_ROOT/$rel")"
  rm -rf "${SRC_ROOT:?}/$rel"
  mv "$STAGE/$rel" "$SRC_ROOT/$rel"
  log "Published $SRC_ROOT/$rel"
done

rm -rf "$STAGE"
log "Relift complete: LittleBigRecomp/src/{recomp,gen,spu_gen} and LittleBigRecomp/analysis updated."
