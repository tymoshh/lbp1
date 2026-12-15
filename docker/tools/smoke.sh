#!/usr/bin/env bash
# Smoke test for lbp1:tools. Runs inside the container; exits 0 only if the
# key python packages and CLI tools work. /work is optional (only used to run
# ps3recomp/tools/elf_parser.py --help when the repo is bind-mounted there).
# ALLOW_UNICORN_SKIP=1 downgrades the Unicorn PPC64 emulation check from a
# hard failure to a WARN (for environments where Unicorn lacks PPC64 support).
set -uo pipefail

fail=0
pass() { echo "PASS: $*"; }
bad()  { echo "FAIL: $*"; fail=1; }

echo "== python =="
echo "python3: $(command -v python3) ($(python3 --version 2>&1))"
python3 - <<'PY'
import importlib, sys

mods = ["Crypto", "capstone", "construct", "tabulate", "tqdm", "unicorn"]
missing = []
for m in mods:
    try:
        mod = importlib.import_module(m)
        ver = getattr(mod, "__version__", getattr(mod, "version", "?"))
        print(f"  import {m}: ok ({ver})")
    except Exception as e:
        missing.append((m, repr(e)))
if missing:
    print("FAIL: python imports:", missing, file=sys.stderr)
    sys.exit(1)

# capstone: decode a tiny PPC64 BE sequence (li r3,42 ; blr)
import capstone
md = capstone.Cs(capstone.CS_ARCH_PPC, capstone.CS_MODE_64 | capstone.CS_MODE_BIG_ENDIAN)
md.detail = False
insns = list(md.disasm(bytes.fromhex("3860002a4e800020"), 0x1000))
if len(insns) != 2 or insns[0].mnemonic not in ("li", "addi"):
    print("FAIL: capstone PPC64 disasm unexpected:", [(i.mnemonic, i.op_str) for i in insns], file=sys.stderr)
    sys.exit(1)
print("  capstone PPC64 disasm:", "; ".join(f"{i.mnemonic} {i.op_str}" for i in insns))

# unicorn: try to emulate a trivial PPC64 BE snippet:
#   0x1000: addi r3, r0, 42   (0x3860002a)
# Unicorn 2.1.4 needs an explicit PPC64 CPU model (POWER7) before emulating;
# the default model raises UC_ERR_EXCEPTION.
try:
    import unicorn
    from unicorn import Uc, UcError
    from unicorn import UC_ARCH_PPC, UC_MODE_PPC64, UC_MODE_BIG_ENDIAN, UC_PROT_ALL
    from unicorn.ppc_const import (
        UC_PPC_REG_3, UC_CPU_PPC64_POWER7_V2_3,
    )

    mu = Uc(UC_ARCH_PPC, UC_MODE_PPC64 | UC_MODE_BIG_ENDIAN)
    mu.ctl_set_cpu_model(UC_CPU_PPC64_POWER7_V2_3)
    mu.mem_map(0x1000, 0x1000, UC_PROT_ALL)
    mu.mem_write(0x1000, bytes.fromhex("3860002a4e800020"))
    mu.reg_write(UC_PPC_REG_3, 0)
    mu.emu_start(0x1000, 0x1004, count=1)
    val = mu.reg_read(UC_PPC_REG_3)
    if val != 42:
        raise RuntimeError(f"r3={val}, expected 42")
    print(f"  unicorn PPC64 emulation: ok (POWER7 CPU model, r3={val})")
except Exception as e:
    import os
    if os.environ.get("ALLOW_UNICORN_SKIP") == "1":
        print(f"  WARN: unicorn PPC64 emulation skipped (ALLOW_UNICORN_SKIP=1): {type(e).__name__}: {e}")
    else:
        print(f"FAIL: unicorn PPC64 emulation ({type(e).__name__}: {e})", file=sys.stderr)
        sys.exit(1)
PY
if [ $? -eq 0 ]; then pass "python packages (pycryptodome, capstone, construct, tabulate, tqdm, unicorn)"; else bad "python packages"; fi

if [ -f /work/ps3recomp/tools/elf_parser.py ]; then
  echo "== ps3recomp elf_parser (from /work) =="
  if python3 /work/ps3recomp/tools/elf_parser.py --help >/dev/null; then
    pass "elf_parser.py --help"
  else
    bad "elf_parser.py --help"
  fi
else
  echo "SKIP: /work/ps3recomp/tools/elf_parser.py not mounted"
fi

echo "== toolchain =="
check_cmd() {
  local desc="$1"; shift
  local out
  if out="$("$@" 2>&1)"; then
    local first
    first="$(printf '%s\n' "$out" | grep -m1 . || true)"
    echo "PASS: $desc -> $first"
  else
    bad "$desc"
  fi
}

check_cmd "clang --version" clang --version
check_cmd "clang-tidy --version" clang-tidy --version
check_cmd "clang-format --version" clang-format --version
check_cmd "ld.lld --version" ld.lld --version
check_cmd "llvm-objdump --version" llvm-objdump --version
check_cmd "scan-build --help" scan-build --help
# Prove scan-build actually drives clang on a trivial translation unit.
if (cd /tmp && printf 'int main(void){int x=0; return x;}\n' > _smoke_sb.c \
      && scan-build -o /tmp/_smoke_sbout clang -c /tmp/_smoke_sb.c -o /tmp/_smoke_sb.o >/dev/null 2>&1); then
  pass "scan-build compile"
else
  bad "scan-build compile"
fi
rm -rf /tmp/_smoke_sb.c /tmp/_smoke_sb.o /tmp/_smoke_sbout
check_cmd "powerpc64-linux-gnu-objdump --version" powerpc64-linux-gnu-objdump --version
check_cmd "powerpc64-linux-gnu-readelf --version" powerpc64-linux-gnu-readelf --version
check_cmd "qemu-ppc64 --version" qemu-ppc64 --version
check_cmd "cppcheck --version" cppcheck --version
check_cmd "cmake --version" cmake --version
check_cmd "ninja --version" ninja --version
check_cmd "git --version" git --version
check_cmd "file --version" file --version
check_cmd "xxd -v" xxd -v
check_cmd "ripgrep --version" rg --version
check_cmd "jq --version" jq --version
check_cmd "7z i" 7z i
check_cmd "zstd --version" zstd --version

if [ "$fail" -ne 0 ]; then
  echo "SMOKE: FAIL"
  exit 1
fi
echo "SMOKE: PASS"
exit 0
