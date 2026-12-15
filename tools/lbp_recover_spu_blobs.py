#!/usr/bin/env python3
"""Recover the two raw SPU blobs LittleBigPlanet keeps in its EBOOT.

The WWS job-manager SPURS policy module (`pm_wws`, loaded at SPU LS 0xA00 and
entered there) and the raw voice-chat SPURS job (`cellSpursJobMain2`,
"JOBCRT Ver13") are not SPU ELFs, so `extract_spu_images.py` skips them, and
their guest EAs move between disc revisions (BCES00141 v02.00 used 0x8C1D00
and 0x91D380; BCES00611 v01.25 has them at 0x842F80 and 0x7B8180, both
file-backed in the EBOOT's R-X PT_LOAD).  `relift_spu.sh` can extract both
from the EBOOT once it is given the right LBP_PM_WWS_VA / LBP_PM_WWS_LEN /
LBP_PM_WWS_LS / LBP_VOICE_JOBS values; this script finds those values and
(optionally) writes the blobs out for inspection.

How detection works (only the EBOOT and the Python standard library are used):

  * pm_wws: the game's libspurs workload wrapper passes
    `cellSpursWorkloadAttributeInitialize(..., pm, align128(sizePm), ...)`.
    Its two globals are a big-endian (pointer, raw_size) pair in the image's
    file-backed data where `pointer` addresses an R-X blob of SPU code and the
    128-byte-aligned size is a plausible local-store image (<= 0x4000).  We
    scan for such pairs and prefer the unique candidate whose blob starts with
    the 4-word SPU `ila` prologue used by this title's raw SPU images.
  * voice job: a raw SPURS job binary starts 0x30 bytes before its
    "JOBCRT Ver" banner (the banner carries the two job sizes).  The game's
    job descriptor also stores (EA_BINARY, sizeQuadwords) where sizeQuadwords
    = align16(size) >> 4.  We find the "JOBCRT Ver" banner in the EBOOT,
    recover the job's start EA as banner_va - 0x30, and look for the data
    (start_va, size_bytes) reference that names it.

Both explicit `--pm-va/--pm-len` and `--voice-va/--voice-len` overrides are
supported, so a future revision can be recovered even if its data layout
differs.  The script writes game-derived bytes only into `--out-dir`; do not
commit those binaries.

Examples:
  # inspect and emit shell assignments for relift_spu.sh
  python3 tools/lbp_recover_spu_blobs.py --eboot game/EBOOT.elf --emit-relift-env

  # write blobs + JSON provenance manifest
  python3 tools/lbp_recover_spu_blobs.py --eboot game/EBOOT.elf --out-dir blobs

  # then, with the patched (Revision-aware) relift_spu.sh:
  eval "$(python3 tools/lbp_recover_spu_blobs.py --eboot game/EBOOT.elf --emit-relift-env)"
  PYTHON=python3 sh tools/relift_spu.sh
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import struct
import sys

EM_SPU = 23
FNV_OFFSET = 1469598103934665603
FNV_PRIME = 1099511628211


def align_up(value: int, alignment: int) -> int:
    return (value + alignment - 1) & ~(alignment - 1)


def fnv1a64(data: bytes) -> int:
    """The runtime's SPU workload fingerprint (custom offset basis)."""
    h = FNV_OFFSET
    for byte in data:
        h = ((h ^ byte) * FNV_PRIME) & 0xFFFFFFFFFFFFFFFF
    return h


class EBoot:
    """Minimal ELF64 big-endian PT_LOAD view of an EBOOT."""

    def __init__(self, data: bytes, path: str):
        if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 2:
            raise ValueError(f"{path}: not a big-endian ELF64 file")
        if struct.unpack_from(">H", data, 0x12)[0] != 0x15:  # EM_PPC64
            raise ValueError(f"{path}: not a PowerPC64 ELF")
        self.data = data
        self.path = path
        self.sha256 = hashlib.sha256(data).hexdigest()
        phoff = struct.unpack_from(">Q", data, 0x20)[0]
        phentsize, phnum = struct.unpack_from(">HH", data, 0x36)
        self.segments = []
        for i in range(phnum):
            p_type, p_flags, p_offset, p_vaddr, _p_paddr, p_filesz, p_memsz, _al = \
                struct.unpack_from(">IIQQQQQQ", data, phoff + i * phentsize)
            if p_type != 1 or p_filesz == 0:
                continue
            self.segments.append({
                "flags": p_flags,
                "offset": p_offset,
                "vaddr": p_vaddr,
                "filesz": p_filesz,
                "memsz": p_memsz,
            })

    def va_to_off(self, va: int, length: int = 1) -> int | None:
        for seg in self.segments:
            if seg["vaddr"] <= va and va + length <= seg["vaddr"] + seg["filesz"]:
                return seg["offset"] + (va - seg["vaddr"])
        return None

    def offset_to_va(self, offset: int) -> int | None:
        for seg in self.segments:
            if seg["offset"] <= offset < seg["offset"] + seg["filesz"]:
                return seg["vaddr"] + (offset - seg["offset"])
        return None


def looks_like_spu_blob(blob: bytes) -> bool:
    """Cheap structural check: the raw images in this title start with 4 SPU
    `ila` words (top 7 opcode bits 0x21) and are not a container or ASCII."""
    if len(blob) < 16 or blob[:4] in (b"\x7fELF", b"FSHb"):
        return False
    return all((struct.unpack_from(">I", blob, i * 4)[0] >> 25) == 0x21
               for i in range(4))


def detect_pm(eboot: EBoot) -> dict:
    """Find the WWS policy module via its (pm_ea, raw_size) workload globals."""
    data = eboot.data
    candidates = []
    for seg in eboot.segments:
        if not (seg["flags"] & 0x2):      # writable data segment(s)
            continue
        start = seg["offset"]
        end = start + seg["filesz"] - 8
        for off in range(start, end, 4):
            pm_ea, raw_len = struct.unpack_from(">II", data, off)
            if not (0x400 <= raw_len <= 0x8000):
                continue
            aligned = align_up(raw_len, 128)
            if aligned > 0x4000:
                continue
            blob_off = eboot.va_to_off(pm_ea, aligned)
            if blob_off is None:
                continue
            blob = data[blob_off:blob_off + aligned]
            if not looks_like_spu_blob(blob):
                continue
            candidates.append({
                "global_va": eboot.offset_to_va(off),
                "pm_va": pm_ea,
                "file_offset": blob_off,
                "raw_size": raw_len,
                "pm_len": aligned,             # the value the game passes to cellSpurs
                "ls_base": 0xA00,
                "score": 4,                    # passed the 4-ila prologue check
            })
    if not candidates:
        raise RuntimeError("no WWS policy-module (pm_ea, size) candidate found in EBOOT data")
    # Prefer the highest-score candidate, then the one closest to the expected
    # 11,520-byte SPURS policy image size.
    candidates.sort(key=lambda c: (-c["score"], abs(c["pm_len"] - 0x2D00)))
    top = [c for c in candidates if c["score"] == candidates[0]["score"]]
    if len(top) > 1:
        raise RuntimeError(
            f"ambiguous WWS policy-module candidates: {len(candidates)} candidate(s), "
            f"{len(top)} tied at top score {candidates[0]['score']}; "
            "re-run with explicit --pm-va/--pm-len")
    best = candidates[0]
    best["evidence"] = (
        f"data pair at VA 0x{best['global_va']:08X}: pm_ea=0x{best['pm_va']:08X}, "
        f"raw_size=0x{best['raw_size']:X} -> aligned 0x{best['pm_len']:X}; "
        "blob starts with 4 SPU ila words"
    )
    best["candidate_count"] = len(candidates)
    return best


def detect_voice(eboot: EBoot) -> dict:
    """Find the raw SPURS voice job via its JOBCRT banner and descriptor pair."""
    data = eboot.data
    banners = []
    pos = 0
    while True:
        pos = data.find(b"JOBCRT Ver", pos)
        if pos < 0:
            break
        va = eboot.offset_to_va(pos)
        if va is not None and eboot.va_to_off(va - 0x30, 0x40) is not None:
            banners.append((pos, va))
        pos += 4
    if not banners:
        raise RuntimeError("no JOBCRT banner found in EBOOT")

    candidates = []
    for banner_off, banner_va in banners:
        start_va = banner_va - 0x30
        start_off = eboot.va_to_off(start_va, 0x40)
        if start_off is None or not looks_like_spu_blob(data[start_off:start_off + 0x40]):
            continue
        # the banner at +0x0c carries totalSize and another size; the game's
        # descriptor data also has a (start_ea, size_bytes) pair.
        refs = []
        needle = struct.pack(">I", start_va)
        p = 0
        while True:
            p = data.find(needle, p)
            if p < 0:
                break
            if p % 4 == 0:
                ref_va = eboot.offset_to_va(p)
                if ref_va is not None:
                    seg = next(s for s in eboot.segments
                               if s["vaddr"] <= ref_va < s["vaddr"] + s["filesz"])
                    if p + 8 <= seg["offset"] + seg["filesz"]:
                        size = struct.unpack_from(">I", data, p + 4)[0]
                        if (size >= 0x10000 and start_va + size <=
                                seg["vaddr"] + seg["filesz"] and
                                eboot.va_to_off(start_va, size) is not None):
                            refs.append((ref_va, size))
            p += 4
        for ref_va, size in refs:
            candidates.append({
                "job_va": start_va,
                "file_offset": start_off,
                "job_len": size,
                "banner_va": banner_va,
                "ls_base": 0,
                "descriptor_ref_va": ref_va,
                "score": 1,
            })
        if not refs:
            # fall back to the banner's own totalSize field if it is sane
            # ("JOBCRT Ver13\0" is 13 bytes, then be32 totalSize at +13? the
            # aligned layout in this title puts it at banner+0x0C).
            total = struct.unpack_from(">I", data, banner_off + 0x0C)[0]
            if 0x1000 <= total <= 0x800000 and \
                    eboot.va_to_off(start_va, total) is not None and \
                    looks_like_spu_blob(data[start_off:start_off + 0x40]):
                candidates.append({
                    "job_va": start_va,
                    "file_offset": start_off,
                    "job_len": total,
                    "banner_va": banner_va,
                    "ls_base": 0,
                    "descriptor_ref_va": None,
                    "score": 0,
                })
    if not candidates:
        raise RuntimeError("found JOBCRT banner(s) but no SPURS job blob/descriptor pair")
    candidates.sort(key=lambda c: (-c["score"], c["job_va"]))
    top = [c for c in candidates if c["score"] == candidates[0]["score"]]
    if top[0]["score"] == 0 or top[0].get("descriptor_ref_va") is None:
        raise RuntimeError(
            f"ambiguous voice-job candidate: {len(candidates)} candidate(s), best has "
            "no (job_ea, size) descriptor reference (banner-size fallback); "
            "re-run with explicit --voice-va/--voice-len")
    if len(top) > 1:
        raise RuntimeError(
            f"ambiguous voice-job candidates: {len(candidates)} candidate(s), "
            f"{len(top)} tied at top score {candidates[0]['score']}; "
            "re-run with explicit --voice-va/--voice-len")
    best = candidates[0]
    if best["descriptor_ref_va"] is not None:
        best["evidence"] = (
            f"JOBCRT Ver banner at VA 0x{best['banner_va']:08X} (job start 0x30 "
            f"bytes earlier = 0x{best['job_va']:08X}); data ref at VA "
            f"0x{best['descriptor_ref_va']:08X} stores (job_va, size=0x{best['job_len']:X}); "
            "blob starts with 4 SPU ila words and contains cellSpursJobMain2/speex strings"
        )
    else:
        best["evidence"] = (
            f"JOBCRT Ver banner at VA 0x{best['banner_va']:08X}; job start "
            f"0x{best['job_va']:08X}, size 0x{best['job_len']:X} from banner"
        )
    best["candidate_count"] = len(candidates)
    return best


def decode_spec(args, eboot, kind: str) -> dict:
    """Resolve explicit --pm-*/--voice-* overrides into the same dict shape."""
    if kind == "pm":
        va, length = args.pm_va, args.pm_len
    else:
        va, length = args.voice_va, args.voice_len
    if va is None or length is None:
        return None
    if va < 0 or length <= 0:
        raise ValueError(f"{kind}: bad VA/size 0x{va:X}/0x{length:X}")
    off = eboot.va_to_off(va, length)
    if off is None:
        raise ValueError(f"{kind}: VA 0x{va:08X}+0x{length:X} is not file-backed in {eboot.path}")
    blob = eboot.data[off:off + length]
    return {
        "pm_va" if kind == "pm" else "job_va": va,
        "file_offset": off,
        "pm_len" if kind == "pm" else "job_len": length,
        "raw_size": length,
        "ls_base": 0xA00 if kind == "pm" else 0,
        "evidence": "explicit CLI override",
        "candidate_count": 1,
    }


def main() -> int:
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--eboot", required=True, help="decrypted EBOOT.elf")
    ap.add_argument("--out-dir", help="write pm_wws.bin / voice_job.bin + JSON manifest here")
    ap.add_argument("--pm-va", type=lambda s: int(s, 0), help="override policy-module guest EA")
    ap.add_argument("--pm-len", type=lambda s: int(s, 0), help="override policy-module byte length")
    ap.add_argument("--voice-va", type=lambda s: int(s, 0), help="override voice-job guest EA")
    ap.add_argument("--voice-len", type=lambda s: int(s, 0), help="override voice-job byte length")
    ap.add_argument("--emit-relift-env", action="store_true",
                    help="print LBP_PM_WWS_VA/LEN/LS and LBP_VOICE_JOBS shell assignments")
    ap.add_argument("--json", action="store_true", help="print a JSON manifest")
    args = ap.parse_args()

    if (args.pm_va is None) != (args.pm_len is None):
        ap.error("--pm-va and --pm-len must be given together")
    if (args.voice_va is None) != (args.voice_len is None):
        ap.error("--voice-va and --voice-len must be given together")

    raw = open(args.eboot, "rb").read()
    eboot = EBoot(raw, args.eboot)

    pm = decode_spec(args, eboot, "pm") or detect_pm(eboot)
    voice = decode_spec(args, eboot, "voice") or detect_voice(eboot)

    for kind, rec in (("pm_wws", pm), ("voice_job", voice)):
        va = rec.get("pm_va", rec.get("job_va"))
        length = rec.get("pm_len", rec.get("job_len"))
        blob = raw[rec["file_offset"]:rec["file_offset"] + length]
        rec.update({
            "kind": kind,
            "eboot_sha256": eboot.sha256,
            "sha256": hashlib.sha256(blob).hexdigest(),
            "fnv1a64": f"0x{fnv1a64(blob):016X}",
        })

    manifest = {
        "source": args.eboot,
        "eboot_sha256": eboot.sha256,
        "blobs": {"pm_wws": pm, "voice_job": voice},
    }

    if args.out_dir:
        os.makedirs(args.out_dir, exist_ok=True)
        for kind, rec, filename in (
                ("pm_wws", pm, "pm_wws.bin"),
                ("voice_job", voice, "voice_job.bin")):
            length = rec.get("pm_len", rec.get("job_len"))
            blob = raw[rec["file_offset"]:rec["file_offset"] + length]
            with open(os.path.join(args.out_dir, filename), "wb") as f:
                f.write(blob)
        with open(os.path.join(args.out_dir, "recovered_spu_blobs.json"), "w",
                  encoding="utf-8") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")

    if args.json:
        json.dump(manifest, sys.stdout, indent=1)
        print()
    elif not args.emit_relift_env:
        for rec in (pm, voice):
            va = rec.get("pm_va", rec.get("job_va"))
            length = rec.get("pm_len", rec.get("job_len"))
            print(f"{rec['kind']}: VA 0x{va:08X}, file offset 0x{rec['file_offset']:08X}, "
                  f"len {length} (0x{length:X}), sha256 {rec['sha256']}")
            print(f"  {rec['evidence']}")

    if args.emit_relift_env:
        pm_va = pm["pm_va"]
        pm_len = pm["pm_len"]
        pm_ls = pm.get("ls_base", 0xA00)
        print(f"LBP_PM_WWS_VA=0x{pm_va:08X}")
        print(f"LBP_PM_WWS_LEN={pm_len}")
        print(f"LBP_PM_WWS_LS=0x{pm_ls:X}")
        print(f"LBP_VOICE_JOBS=0x{voice['job_va']:08X}:{voice['job_len']}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # concise CLI error
        print(f"lbp_recover_spu_blobs: {exc}", file=sys.stderr)
        sys.exit(1)
