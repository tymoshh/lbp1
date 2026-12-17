#!/bin/sh
# Scripted lift step for the opt-in FMOD DSP plugin path (PS3_FMOD_LIFT=1).
#
# Run inside the lift stage after tools/relift_spu.sh. For every plugin whose runtime
# local-store base is recorded in tools/lbp_fmod_bases.py, lift that ELF AT THAT BASE
# (rebase_spu_elf.py first, so the generated addresses are the addresses the FMOD mixer
# actually branches to) under an fmod_ symbol prefix, then emit
# src/spu_gen/fmod_register.c, which registers those functions and hands the runtime the
# base and the byte-equality gate hash.
#
# Plugins with no recorded base are left on the interpreter: nothing is lifted for them
# and the generated registration returns early unless PS3_FMOD_LIFT=1, so a build
# without the knob is unaffected.
#
# Nothing here is a correctness fix: lifting at a base that the game does not use
# produces functions that can never be reached, and the gate refuses them.
set -e
PY="${PYTHON:-python3}"
T=ps3recomp/tools
BASES="${1:-${LBP_BASES_TOOL:-../../tools/lbp_fmod_bases.py}}"
ANALYSIS="${LBP_ANALYSIS:-analysis/spu}"
OUT="src/spu_gen/fmod"

[ -d "$ANALYSIS" ] || { echo "lbp_fmod_lift: no $ANALYSIS (run relift_spu.sh first)" >&2; exit 0; }
[ -f "$BASES" ] || { echo "lbp_fmod_lift: missing $BASES" >&2; exit 0; }

mkdir -p "$OUT" analysis/fmod
LIST=analysis/fmod_bases.txt
"$PY" "$BASES" --analysis "$ANALYSIS" --machine > "$LIST"

while read -r iid name base size hash; do
    [ -n "$name" ] || continue
    "$PY" "$T/rebase_spu_elf.py" "$ANALYSIS/$name.elf" "analysis/fmod/$name.elf" "$base"
    "$PY" "$T/find_spu_functions.py" "analysis/fmod/$name.elf" \
        --out "analysis/fmod/${name}_funcs.json"
    mkdir -p "$OUT/$name"
    "$PY" "$T/spu_lifter.py" --auto-functions "analysis/fmod/$name.elf" \
        --symbol-prefix "fmod_${name}_" -o "$OUT/$name"
    # Normalise includes the same way build_spu_workloads.py does (debase_includes):
    # CMake puts runtime/spu on the include path, so a relative "../../runtime/spu/"
    # prefix in a file that now lives one level deeper would not resolve.
    sed -i -e 's|#include "\(\.\./\)*runtime/spu/|#include "|' "$OUT/$name/spu_recomp.h" "$OUT/$name/spu_recomp.c"
done < "$LIST"

"$PY" "$BASES" --analysis "$ANALYSIS" --emit-reg > "src/spu_gen/fmod_register.c"
n=$(grep -c "^    spu_fmod_register_plugin" "src/spu_gen/fmod_register.c" || true)
echo "lbp_fmod_lift: $n plugin(s) lifted at their recorded LS base (gate active only with PS3_FMOD_LIFT=1)"
