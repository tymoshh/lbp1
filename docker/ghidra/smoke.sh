#!/usr/bin/env bash
# Smoke test for lbp1:ghidra. Runs inside the container; exits 0 only if
# Ghidra headless works, the PowerPC/SPU languages are installed, and a
# synthetic PPC64 ELF can be imported + auto-analysed.
set -uo pipefail

fail=0
pass() { echo "PASS: $*"; }
bad()  { echo "FAIL: $*"; fail=1; }

echo "== java =="
if out="$(java -version 2>&1)"; then
  echo "$out" | head -n 3
  pass "java"
else
  bad "java"
fi

echo "== ghidra install =="
echo "GHIDRA_HOME=$GHIDRA_HOME GHIDRA_INSTALL_DIR=${GHIDRA_INSTALL_DIR:-} PATH_HEADLESS=$(command -v analyzeHeadless || true)"
if [ -x "$GHIDRA_HOME/support/analyzeHeadless" ] && command -v analyzeHeadless >/dev/null 2>&1; then
  pass "analyzeHeadless on PATH"
else
  bad "analyzeHeadless on PATH"
fi

# analyzeHeadless with no args prints usage (exit code may be non-zero).
usage_out="$(analyzeHeadless 2>&1 || true)"
if printf '%s\n' "$usage_out" | grep -q "analyzeHeadless" && printf '%s\n' "$usage_out" | grep -qi "usage"; then
  echo "  $(printf '%s\n' "$usage_out" | grep -m1 "analyzeHeadless")"
  pass "analyzeHeadless prints usage"
else
  echo "$usage_out" | head -n 10
  bad "analyzeHeadless prints usage"
fi

echo "== PowerPC languages =="
PPC_LDEFS="$GHIDRA_HOME/Ghidra/Processors/PowerPC/data/languages/ppc.ldefs"
if [ -f "$PPC_LDEFS" ]; then
  ppc_ids="$(grep -o 'id="PowerPC:[^"]*"' "$PPC_LDEFS" | sed 's/^id="//; s/"$//' | sort -u)"
  printf '%s\n' "$ppc_ids" | sed 's/^/  /'
  if printf '%s\n' "$ppc_ids" | grep -qx "PowerPC:BE:64:64-32addr"; then
    pass "PowerPC:BE:64:64-32addr present"
  else
    bad "PowerPC:BE:64:64-32addr missing"
  fi
else
  bad "ppc.ldefs missing"
fi

echo "== Cell SPU extension =="
SPU_LDEFS="$GHIDRA_HOME/Ghidra/Extensions/SPU/data/languages/spu.ldefs"
if [ -f "$SPU_LDEFS" ]; then
  spu_ids="$(grep -o 'id="SPU:[^"]*"' "$SPU_LDEFS" | sed 's/^id="//; s/"$//' | sort -u)"
  printf '%s\n' "$spu_ids" | sed 's/^/  /'
  if printf '%s\n' "$spu_ids" | grep -qx "SPU:BE:32:default"; then
    pass "SPU:BE:32:default present"
  else
    bad "SPU:BE:32:default missing"
  fi
else
  bad "SPU extension ldefs missing"
fi

echo "== headless PPC64 import + analysis =="
SMOKE_ELF=/usr/local/share/ghidra-smoke/smoke-ppc64.elf
PROJ="$(mktemp -d /tmp/ghidra_smoke_proj.XXXXXX)"
LOG="$(mktemp /tmp/ghidra_smoke_log.XXXXXX)"
if [ -f "$SMOKE_ELF" ]; then
  if analyzeHeadless "$PROJ" SmokeProj \
        -import "$SMOKE_ELF" \
        -processor PowerPC:BE:64:64-32addr \
        -analysisTimeoutPerFile 60 \
        -deleteProject >"$LOG" 2>&1; then
    if grep -q "Analysis succeeded" "$LOG"; then
      echo "  analyzed: $(basename "$SMOKE_ELF") with PowerPC:BE:64:64-32addr"
      grep -E "INFO  (STARTED|ANALYZING|REPORT)|Analysis" "$LOG" | tail -n 3 | sed 's/^/  /'
      pass "headless PPC64 import + analysis"
    else
      tail -n 20 "$LOG"
      bad "headless PPC64 analysis produced no success marker"
    fi
  else
    tail -n 30 "$LOG"
    bad "headless PPC64 import + analysis"
  fi
else
  bad "synthetic ELF missing: $SMOKE_ELF"
fi
rm -rf "$PROJ" "$LOG"

echo "== headless SPU language import =="
SPU_BIN="$(mktemp /tmp/ghidra_spu.XXXXXX)"
printf '\x40\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00' > "$SPU_BIN"
PROJ="$(mktemp -d /tmp/ghidra_spu_proj.XXXXXX)"
LOG="$(mktemp /tmp/ghidra_spu_log.XXXXXX)"
if analyzeHeadless "$PROJ" SpuSmoke \
      -import "$SPU_BIN" \
      -processor SPU:BE:32:default \
      -loader BinaryLoader -noanalysis -deleteProject >"$LOG" 2>&1 \
   && grep -q "SPU:BE:32:default" "$LOG"; then
  echo "  imported raw local-store snippet with SPU:BE:32:default"
  pass "headless SPU language selection (no analysis)"
else
  tail -n 20 "$LOG"
  bad "headless SPU language selection"
fi
rm -rf "$PROJ" "$LOG" "$SPU_BIN"

if [ "$fail" -ne 0 ]; then
  echo "SMOKE: FAIL"
  exit 1
fi
echo "SMOKE: PASS"
exit 0
