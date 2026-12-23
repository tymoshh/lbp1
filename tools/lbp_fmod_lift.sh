#!/bin/sh
# Scripted lift step for the opt-in FMOD DSP plugin path (PS3_FMOD_LIFT=1).
#
# Patch 34: every runtime-streamed plugin ELF (executable PT_LOAD at vaddr
# 0x80) is lifted ONCE at its natural ELF addresses with
# `spu_lifter.py --plugin-base-rel`, which emits every baked LS constant as
# `ctx->ls_base + <natural address>`. One lifted copy therefore serves the
# plugin at ANY runtime LS base; the runtime registers the base from the MFC
# GET that matches the plugin's content signature + full-segment hash.
#
# Function discovery runs `find_spu_functions.py` on the NATURAL ELF. The old
# step rebased the ELF first; the rebase shifted the code range while the PIC
# immediates and data function-pointer tables kept their link-time values, so
# seven of the fifteen observed entry points (five PIC thunks and two real
# prologues) were not seeded. At natural addresses the same detector finds
# every observed entry (including the thunks, whose `br` targets are lifted
# functions reached through the trampoline).
#
# Emits src/spu_gen/fmod_register.c (metadata + registration calls) and
# src/spu_gen/fmod/<elf>/spu_recomp.{c,h}. The generated registration returns
# early unless PS3_FMOD_LIFT=1, so a build without the knob is unaffected.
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

# Patch 71: merge the blocks of each plugin (spu_lifter --inline-hops);
# LBP_FMOD_INLINE_HOPS=0 keeps one function per block. The addresses are the
# entry and exits of each plugin's native kernel (s_kernels[] in
# runtime/spu/spu_fmod_kernels.c): the kernel runs at the hop to its entry and its
# self-check stops at the hop to an exit. A new kernel must be added here.
hop_args() {
    [ "${LBP_FMOD_INLINE_HOPS:-1}" != "0" ] || return 0
    case "$1" in
        69) echo "--inline-hops --keep-hop 0x3270,0x3864,0x3878,0x3888,0x3C24,0x3DC8" ;;
        72) echo "--inline-hops --keep-hop 0x218,0x298" ;;
        79) echo "--inline-hops --keep-hop 0x800,0x9D4" ;;
        *)  echo "--inline-hops" ;;
    esac
}

while read -r iid name code_va code_size sig gate; do
    [ -n "$name" ] || continue
    rm -rf "$OUT/$name"
    mkdir -p "$OUT/$name"
    # Natural-address function discovery: data function-pointer tables and
    # PIC `br` thunks are all in the ELF's own address range, so every
    # observed entry point is seeded (no rebase_spu_elf.py).
    "$PY" "$T/find_spu_functions.py" "$ANALYSIS/$name.elf" \
        --out "analysis/fmod/${name}_funcs.json"
    "$PY" "$T/spu_lifter.py" --auto-functions "$ANALYSIS/$name.elf" \
        --functions "analysis/fmod/${name}_funcs.json" \
        --plugin-base-rel $(hop_args "$iid") --symbol-prefix "fmod_${name}_" -o "$OUT/$name"
    # Normalise includes the same way build_spu_workloads.py does (debase_includes):
    # CMake puts runtime/spu on the include path, so a relative "../../runtime/spu/"
    # prefix in a file that now lives one level deeper would not resolve.
    sed -i -e 's|#include "\(\.\./\)*runtime/spu/|#include "|' "$OUT/$name/spu_recomp.h" "$OUT/$name/spu_recomp.c"
done < "$LIST"

"$PY" "$BASES" --analysis "$ANALYSIS" --emit-reg > "src/spu_gen/fmod_register.c"
n=$(grep -c "^    spu_fmod_register_plugin" "src/spu_gen/fmod_register.c" || true)
echo "lbp_fmod_lift: $n plugin(s) lifted at natural ELF addresses (base-relative; runtime base from content signature; gate active only with PS3_FMOD_LIFT=1)"
