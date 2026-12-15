#!/usr/bin/env bash
# Runs INSIDE lbp1:tools. Runs the five static audits from ps3recomp/tools,
# logs each to /work/out/static-audit/, and prints a summary. Failures are
# non-fatal (always exits 0 after the summary).
set -uo pipefail

PS3=/work/ps3recomp
LBP=/work/LittleBigRecomp
DISC="${PS3_DISC:-/disc}"
EBOOT="$DISC/PS3_GAME/USRDIR/EBOOT.elf"
FUNCS="$LBP/analysis/functions.json"
RECOMP="$LBP/src/recomp"
BASELINE="$PS3/scratch/lift_audit_baseline.txt"
OUT=/work/out/static-audit

mkdir -p "$OUT"

declare -a NAMES=()
declare -a CODES=()
declare -a NOTES=()

run_audit() {
  local name="$1"
  shift
  local log="$OUT/$name.log"
  printf '\n===== %s =====\n' "$name"
  "$@" 2>&1 | tee "$log"
  local rc=${PIPESTATUS[0]}
  NAMES+=("$name")
  CODES+=("$rc")
  if [ "$rc" -eq 0 ]; then
    NOTES+=("PASS")
  else
    NOTES+=("FAIL (exit $rc) -- see out/static-audit/$name.log")
  fi
}

# 1. lift_audit.py: PPU lift-structure census + relift regression diff.
if [ ! -d "$RECOMP" ]; then
  echo "NOTE: $RECOMP missing -- run 'make lift' first (lift_audit will report an error)."
fi
run_audit lift_audit \
  python3 "$PS3/tools/lift_audit.py" \
    --elf "$EBOOT" \
    --functions "$FUNCS" \
    --recomp-dir "$RECOMP" \
    --baseline "$BASELINE"

# 2. disasm_audit.py: our PPU decoder vs Capstone (positional ELF arg).
run_audit disasm_audit \
  python3 "$PS3/tools/disasm_audit.py" "$EBOOT"

# 3. endian_audit.py: HLE out-param endianness heuristic (advisory, exit 0).
run_audit endian_audit \
  python3 "$PS3/tools/endian_audit.py" \
    --libs-root "$PS3/libs" \
    --whitelist "$PS3/tools/endian_audit_whitelist.txt" \
    --top 20

# 4. hle_abi_audit.py: HLE signatures vs RPCS3 module oracle (read-only).
run_audit hle_abi_audit \
  python3 "$PS3/tools/hle_abi_audit.py" \
    --libs "$PS3/libs" \
    --oracle /work/rpcs3/rpcs3/Emu/Cell/Modules \
    --whitelist "$PS3/tools/hle_abi_audit_whitelist.txt" \
    --json "$OUT/hle_abi_audit.json"

# 5. audit_guest_ptrs.py: HLE functions dereferencing guest pointers as host ptrs.
run_audit audit_guest_ptrs \
  python3 "$PS3/tools/audit_guest_ptrs.py" "$PS3/libs"

printf '\n===== static-audit summary =====\n'
fail=0
for i in "${!NAMES[@]}"; do
  printf '  %-18s %s\n' "${NAMES[$i]}" "${NOTES[$i]}"
  [ "${CODES[$i]}" -eq 0 ] || fail=$((fail + 1))
done
printf 'Logs: /work/out/static-audit/ (host: out/static-audit/)\n'
if [ "$fail" -gt 0 ]; then
  printf '%d audit(s) reported issues (non-fatal).\n' "$fail"
else
  printf 'All audits exited 0.\n'
fi
# Advisory only: failures are summarised, never fatal.
exit 0
