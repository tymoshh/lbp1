#!/usr/bin/env python3
"""FMOD DSP plugin metadata for the opt-in plugin lift path (patch 34).

The FMOD mixer SPU (image 4) streams each DSP plugin / codec ELF into local
store at a runtime-chosen LS base. Its lifted functions are position-dependent,
so patch 34 lifts every runtime-streamed plugin ONCE at its natural ELF
addresses with `spu_lifter.py --plugin-base-rel`; every baked LS constant is
`ctx->ls_base + <natural address>`, so one lifted copy serves the plugin at any
runtime base. At runtime the MFC GET that stages the plugin's executable
segment is matched by CONTENT (signature + full-segment hash) and a resident
instance at that base is recorded.

This tool reads the recovered SPU ELFs under `--analysis` (never prints game
bytes -- only addresses, sizes and FNV-1a-64 hashes) and for every FMOD
plugin-layout ELF (executable PT_LOAD at vaddr 0x80; the three system SPU
images Bink/SPURS mixer/SPURS decoder link at 0x3000 and are lifted at base 0
by build_spu_workloads.py instead) emits:

  - `--machine`: `image_id elf_name code_va code_size signature_fp gate_fp`
    consumed by tools/lbp_fmod_lift.sh; one line per plugin.
  - `--emit-reg`: the C registration file `src/spu_gen/fmod_register.c` that
    passes that metadata + the lifted functions to runtime/spu/spu_fmod_lift.c.
  - default: a human-readable table with the evidence notes of the eight
    runtime probes recorded in the investigation logs.

Fingerprints (matching runtime/spu/spu_fmod_lift.c and spu_workload.c):
  signature_fp = FNV-1a-64(first min(256, size) bytes of the executable
                 segment followed by the 4-byte big-endian code_size)
  gate_fp      = FNV-1a-64(entire executable PT_LOAD bytes as lifted)

The eight historical recorded LS bases are kept only as README/evidence notes:
patch 34 no longer lifts at a recorded base, because runtime bases are load-time
assignments (probes show the regions overlap inside one run).

Image ids: FMOD_ID_BASE + extract index (64+), NOT the runtime's own ids 1..63
(and not the job-module overlay ids 200+), so the plugin function table cannot
be confused with a runtime task-management image (issue #59 class).
"""
import argparse
import os
import struct
import sys

# Image ids 1..63 are the runtime's own namespace (build_spu_workloads.py assigns
# them) and 200+ are the WWS job-module overlay images; runtime/spu/
# spu_fmod_lift.c refuses anything below 64. Two programs under one id cannot be
# told apart by spu_lookup (issue #59 class).
FMOD_ID_BASE = 64
SIG_BYTES = 256
PLUGIN_CODE_VA = 0x80   # FMOD plugin/codec module executable segment vaddr

# Historical runtime LS-base probes (investigation logs only; no longer used as
# lift bases). (elf name, D = LS base for ELF vaddr 0, agreeing probes, note)
EVIDENCE = {
    "spu_0001_at_007D6B00": (0x252E0, 1, "single probe"),
    "spu_0005_at_00809E80": (0x262B0, 3, "3 agreeing probes"),
    "spu_0006_at_00810C80": (0x2A500, 3, "3 agreeing probes"),
    "spu_0007_at_00814000": (0x25330, 1, "single probe, prologue shared by 9 blobs"),
    "spu_0008_at_00816F80": (0x25330, 2, "2 agreeing probes"),
    "spu_0015_at_00820900": (0x25360, 2, "2 agreeing probes"),
    "spu_0021_at_0082CA00": (0x35B80, 1, "single probe"),
    "spu_0022_at_00830B00": (0x25180, 3, "3 agreeing probes"),
}


def fnv1a64(b):
    h = 1469598103934665603
    for x in b:
        h = ((h ^ x) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return h


def code_segment(d):
    """(entry, file offset, vaddr, filesz, memsz) of the executable PT_LOAD."""
    entry, phoff, shoff = struct.unpack_from(">III", d, 24)
    phes, phnum = struct.unpack_from(">HH", d, 42)
    for k in range(phnum):
        po = phoff + phes * k
        t, off, va, pa, fs, ms, fl, al = struct.unpack_from(">8I", d, po)
        if t == 1 and (fl & 1):
            return entry, off, va, fs, ms
    return None


def signature_fp(code_bytes, code_size):
    n = min(SIG_BYTES, code_size)
    return fnv1a64(bytes(code_bytes[:n]) + struct.pack(">I", code_size))


def rows(analysis):
    out = []
    try:
        names = sorted(os.listdir(analysis))
    except OSError:
        return out
    for name in names:
        if not (name.startswith("spu_") and name.endswith(".elf")):
            continue
        stem = name[:-4]
        parts = stem.split("_")
        try:
            idx = int(parts[1])
        except (IndexError, ValueError):
            continue
        raw = open(os.path.join(analysis, name), "rb").read()
        got = code_segment(raw)
        if not got:
            continue
        entry, off, va, fs, ms = got
        if va != PLUGIN_CODE_VA:
            continue                    # system SPU image (lifted at base 0 already)
        if fs == 0 or off + fs > len(raw):
            continue
        code = raw[off:off + fs]
        out.append((FMOD_ID_BASE + idx, stem, va, fs,
                    signature_fp(code, fs), fnv1a64(code)))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--analysis", default="analysis/spu",
                    help="directory of recovered SPU ELFs (relift_spu.sh output)")
    ap.add_argument("--emit-reg", action="store_true",
                    help="print the C registration file the lift step compiles")
    ap.add_argument("--machine", action="store_true",
                    help="print 'image name code_va size signature gate' lines")
    args = ap.parse_args()

    r = rows(args.analysis)
    if not r:
        sys.stderr.write("lbp_fmod_bases: no plugin ELFs (exec vaddr 0x%X) under %s\n"
                         % (PLUGIN_CODE_VA, args.analysis))
        return 1

    if args.machine:
        for iid, name, va, fs, sig, gate in r:
            print("%d %s 0x%X 0x%X 0x%016X 0x%016X"
                  % (iid, name, va, fs, sig, gate))
        return 0

    if args.emit_reg:
        print("/* GENERATED by tools/lbp_fmod_lift.sh from tools/lbp_fmod_bases.py. */")
        print("/* Patch 34: plugins are lifted at natural ELF addresses with")
        print(" * spu_lifter.py --plugin-base-rel; at runtime a content-signature")
        print(" * MFC GET registers the runtime base, so no recorded base is emitted. */")
        print("#include \"spu_workload.h\"")
        print("#include \"spu_fmod_lift.h\"")
        for _, name, _, _, _, _ in r:
            print("extern void fmod_%s_spu_recomp_register(void);" % name)
        print("__attribute__((constructor)) static void lbp_fmod_lift_register(void)")
        print("{")
        print("    if (!spu_fmod_lift_on()) return;   /* off by default: no behaviour change */")
        for iid, name, va, fs, sig, gate in r:
            print("    spu_fmod_register_plugin(%d, 0x%X, 0x%X, 0x%XULL, 0x%XULL, \"%s\");"
                  % (iid, va, fs, sig, gate, name))
            print("    spu_fmod_begin_register(%d);" % iid)
            print("    fmod_%s_spu_recomp_register();" % name)
        print("}")
        return 0

    print("image  elf                      code_va  size      signature (first %d+size)    gate hash (full exec)   evidence"
          % SIG_BYTES)
    for iid, name, va, fs, sig, gate in r:
        ev = EVIDENCE.get(name)
        if ev:
            d, probes, note = ev
            evs = "hist base 0x%05X (%d probe: %s)" % (d, probes, note)
        else:
            evs = "no runtime probe in logs (lifted; content-matched at runtime)"
        print("%5d    %-24s 0x%05X  0x%-6X  0x%016X   0x%016X   %s"
              % (iid, name, va, fs, sig, gate, evs))
    print("%d streamed plugin ELF(s); natural-base lift, runtime base from content signature"
          % len(r))
    return 0


if __name__ == "__main__":
    sys.exit(main())
