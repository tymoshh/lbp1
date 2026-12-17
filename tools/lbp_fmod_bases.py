#!/usr/bin/env python3
"""FMOD DSP plugin runtime LS bases (R1 evidence) for the opt-in lift path.

LBP's FMOD mixer SPU streams each DSP plugin ELF into local store and applies the
SCE .fixup itself, so the base a plugin runs at is chosen at load time. The lifter
bakes absolute local-store addresses into the generated functions, so a plugin can
only be served by its lifted code when the base it was lifted at is the base the
game loads it at.

The bases below are the ones measured from runtime LS dumps in logs/ (the
interpreter's per-miss diagnostic, ps3recomp/runtime/spu/spu_channels.c), matched
against the recovered ELFs through the ELF32 program headers (file offset -> vaddr;
the section-header fields on these ELFs are scrambled, so program headers are the
authority). D is the LS base for ELF vaddr 0.

Honest status: the ranges these bases imply OVERLAP inside a single run (spu_0022's
code at 0x25180 spans 0x25200-0x26FD0 while spu_0015's probe at 0x25428 puts it at
0x25360), so a base is a load-time choice, not a game constant. Every base here is
unproven until the byte-equality gate confirms it on a real run; a plugin whose gate
fails stays on the interpreter, so a wrong base costs performance, never correctness.

Usage:
    python3 tools/lbp_fmod_bases.py                      # print the evidence table
    python3 tools/lbp_fmod_bases.py --analysis DIR       # table + gate hash per plugin
    python3 tools/lbp_fmod_bases.py --emit-reg DIR       # C registration for lift step
Prints addresses, sizes and hashes only -- never game bytes.

Image ids: FMOD_ID_BASE + extract index (64+), NOT the runtime's own ids 1..63, so the
plugin lift's lookup namespace cannot be confused with a task-management image.
"""
import argparse
import os
import struct
import sys

# Image ids 1..63 are the runtime's own namespace (build_spu_workloads.py assigns them,
# and 22/23 carry runtime-side taskset/resolver semantics for task-management images), so
# the plugin lift uses its own range; runtime/spu/spu_fmod_lift.c refuses anything below
# 64. Two programs under one id cannot be told apart by spu_lookup (issue #59 class).
FMOD_ID_BASE = 64

# (elf name, D = LS base for ELF vaddr 0, agreeing probes, evidence note)
EVIDENCE = [
    ("spu_0001_at_007D6B00", 0x252E0, 1, "single probe"),
    ("spu_0005_at_00809E80", 0x262B0, 3, "3 agreeing probes"),
    ("spu_0006_at_00810C80", 0x2A500, 3, "3 agreeing probes"),
    ("spu_0007_at_00814000", 0x25330, 1, "single probe, prologue shared by 9 blobs"),
    ("spu_0008_at_00816F80", 0x25330, 2, "2 agreeing probes"),
    ("spu_0015_at_00820900", 0x25360, 2, "2 agreeing probes"),
    ("spu_0021_at_0082CA00", 0x35B80, 1, "single probe"),
    ("spu_0022_at_00830B00", 0x25180, 3, "3 agreeing probes"),
]

def fnv1a64(b):
    h = 1469598103934665603
    for x in b:
        h = ((h ^ x) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return h

def code_segment(d):
    """(file offset, vaddr, filesz, memsz) of the executable PT_LOAD, ELF32 layout."""
    entry, phoff, shoff = struct.unpack_from(">III", d, 24)
    phes, phnum = struct.unpack_from(">HH", d, 42)
    for k in range(phnum):
        po = phoff + phes * k
        t, off, va, pa, fs, ms, fl, al = struct.unpack_from(">8I", d, po)
        if t == 1 and (fl & 1):
            return entry, off, va, fs, ms
    return None

def rows(analysis):
    out = []
    for i, (name, d, probes, note) in enumerate(sorted(EVIDENCE)):
        path = os.path.join(analysis, name + ".elf")
        if not os.path.exists(path):
            continue
        raw = open(path, "rb").read()
        got = code_segment(raw)
        if not got:
            continue
        entry, off, va, fs, ms = got
        # Image id the plugin's lifted functions are registered under. It is NOT the
        # runtime's own image id: build_spu_workloads.py assigns ids 1..N in extract
        # order, and some of those (22 = CRI task runner, 23 = SPU_RESOLVER_ONLY_IMAGE_ID)
        # belong to task-management images whose taskset/event-flag semantics live in the
        # runtime's HLE. Two programs under one id cannot be told apart by spu_lookup, so
        # plugins get their own namespace: FMOD_ID_BASE + extract index. The gate hook
        # looks up through this id only, which is what makes the namespace safe.
        out.append((FMOD_ID_BASE + int(name.split("_")[1]), name, d, va, fs,
                    fnv1a64(raw[off:off + fs]), probes, note))
    return out

def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--analysis", default="analysis/spu",
                    help="directory of recovered SPU ELFs (relift_spu.sh output)")
    ap.add_argument("--emit-reg", action="store_true",
                    help="print the C registration file the lift step compiles")
    ap.add_argument("--machine", action="store_true",
                    help="print 'image elf base size hash' for lift-base entries only")
    args = ap.parse_args()

    r = rows(args.analysis)
    if not r:
        sys.stderr.write("lbp_fmod_bases: no plugin ELFs under %s\n" % args.analysis)
        return 1

    if args.machine:
        for iid, name, d, va, fs, h, _, _ in r:
            print("%d %s 0x%X 0x%X 0x%X" % (iid, name, d, fs, h))
        return 0

    if args.emit_reg:
        print("/* GENERATED by tools/lbp_fmod_lift.sh from tools/lbp_fmod_bases.py. */")
        print("#include \"spu_workload.h\"")
        print("#include \"spu_fmod_lift.h\"")
        print("extern void spu_begin_image(int image_id);")
        for _, name, d, va, fs, _, _, _ in r:
            print('extern void fmod_%s_spu_recomp_register(void);' % name)
        print("__attribute__((constructor)) static void lbp_fmod_lift_register(void)")
        print("{")
        print("    if (!spu_fmod_lift_on()) return;   /* off by default: no behaviour change */")
        for iid, name, d, va, fs, h, _, _ in r:
            print("    spu_begin_image(%d);" % iid)
            print("    fmod_%s_spu_recomp_register();" % name)
            print("    spu_fmod_register_plugin(%d, 0x%X, 0x%X, 0x%XULL, \"%s\");"
                  % (iid, d + va, fs, h, name))
        print("}")
        return 0

    print("image  elf                      LS base   code size  gate hash (FNV-1a-64)   evidence")
    for iid, name, d, va, fs, h, probes, note in r:
        print("%5d    %-24s 0x%-7X  0x%-8X   0x%016X   %d probe: %s"
              % (iid, name, d, fs, h, probes, note))
    return 0

if __name__ == "__main__":
    sys.exit(main())
