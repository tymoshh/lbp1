#!/usr/bin/env python3
"""Repo-level checks for the Windows launcher in docker/dist-win/.

The Windows package ships a single launcher, Launcher.bat (the former FAST and
EXPERIMENTAL knobs are the defaults). Pure text checks, no Windows/cmd needed:

  - CRLF-only line endings and valid cmd syntax (with a mutation check that a
    comment continuation line missing its "rem " prefix is caught)
  - every PS3_*/PS3RECOMP_* knob it sets is guarded with "if not defined" and
    carries the expected default value
  - knob names are known knobs in docs/PATCH_STACK.md / docker/patches (typo
    guard with a mutation check)
  - the LBP_LAUNCHER_KNOBS banner + quiet-mode [launcher] log wiring
  - dist-win.sh / pkg.sh ship Launcher.bat and check its CRLF endings; old
    wrapper launchers are gone
  - README-WIN.txt documents the single launcher and its opt-outs
"""

import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "docker" / "dist-win"
LAUNCHER = DIST / "Launcher.bat"
README = DIST / "README-WIN.txt"
OLD_LAUNCHERS = (
    DIST / "LittleBigRecomp.bat",
    DIST / "LittleBigRecomp-FAST.bat",
    DIST / "LittleBigRecomp-EXPERIMENTAL.bat",
)

EXPECTED = {
    "PS3_FMOD_LIFT": "1",
    "PS3_FMOD_LIFT_VERIFY": "64",
    "PS3_FMOD_LIFT_DUMP": "16",
    "PS3_FMOD_LIFT_REVERIFY": "4096",
    "PS3RECOMP_VK_BATCH_FAST": "1",
    "PS3_SPURS_WK_ARG9": "1",
    "PS3_USLEEP_PRECISE": "1",
    "PS3_VK_GPU_TIME": "1",
    "PS3RECOMP_VK_STATS": "1",
    "PS3_VK_DRAW_PHASES": "1",
    "PS3_PM_NATIVE": "1",
    "PS3_PM_NATIVE_VERIFY": "64",
    "PS3_FMOD_KERNELS": "1",
    "PS3RECOMP_VK_TEX_DEFER": "1",
    "PS3RECOMP_VK_ASYNC_PRESENT": "1",
    "PS3_AUDIO_STRETCH": "1",
    "PS3_FMOD_GATE_COPY": "1",
    "PS3RECOMP_RSX_SAMPLE_MASK": "1",
    "PS3_FPS_CAP": "30",
    "PS3_VBLANK_HZ": "60",
    "PS3_PRESENT_ONCE": "1",
    "PS3RECOMP_VK_OVERLAY": "1",
    "PS3_PPU_RIP": "1",
    "PS3_CORE_BUDGET": "4",
    "PS3_PM_SLOTCACHE": "1",
    "PS3_PM_NOWAKE_GUARD": "1",
    "PS3_SPU_FASTJMP": "1",
    "PS3_GPROF_TOP": "64",
    "PS3_SPU_INTERP_FAST": "1",
    "PS3_NET_SOCKETS": "1",
    "PS3RECOMP_VK_SHADER_CACHE": "1",
    "PS3_FRAMETIME": "1",
    "PS3_GUEST_PROF": "1",
    "PS3_SCBLOCK_PROF": "1",
    "PS3RECOMP_LOG_ASYNC": "1",
    "PS3_USLEEP_BACKOFF_US": "20",
    "PS3_USLEEP0_YIELD": "1",
    "PS3_USLEEP_HIST": "1",
    "PS3_PACE_STATS": "1",
    "PS3_THREAD_PROF": "1",
    "PS3_SPUJOB_PROF": "1",
    "PS3_THREADS_MAX": "48",
    "PS3_HOSTPROF": "1",
    "PS3_GPROF_HZ": "500",
    "PS3_PMWAIT_PROF": "1",
    "PS3_PMWAIT_SITES": "0",
    # ---- 91 ----
    # ---- 92 ----
    "PS3_SPU_RIP": "1",
    # ---- 93 ----
    # ---- 94 ----
    # ---- 95 ----
    # ---- end 91-95 ----
}
BANNER_KNOBS = [
    "PS3_FMOD_LIFT", "PS3_FMOD_LIFT_VERIFY", "PS3_FMOD_LIFT_DUMP",
    "PS3_FMOD_LIFT_REVERIFY", "PS3RECOMP_VK_BATCH_FAST", "PS3_SPURS_WK_ARG9",
    "PS3_USLEEP_PRECISE", "PS3_VK_GPU_TIME", "PS3RECOMP_VK_STATS",
    "PS3_VK_DRAW_PHASES", "PS3_PM_NATIVE", "PS3_PM_NATIVE_VERIFY",
    "PS3_FMOD_KERNELS", "PS3RECOMP_VK_TEX_DEFER", "PS3RECOMP_VK_ASYNC_PRESENT",
    "PS3_AUDIO_STRETCH", "PS3_FMOD_GATE_COPY", "PS3RECOMP_RSX_SAMPLE_MASK",
    "PS3_FPS_CAP", "PS3_VBLANK_HZ", "PS3_PRESENT_ONCE", "PS3RECOMP_VK_OVERLAY",
    "PS3_PPU_RIP",
    "PS3_CORE_BUDGET", "PS3_PM_SLOTCACHE", "PS3_PM_NOWAKE_GUARD",
    "PS3_SPU_FASTJMP",
    "PS3_GPROF_TOP",
]

GUARDED_SET_RE = re.compile(
    r'^if not defined ((?:PS3RECOMP|PS3)_[A-Z0-9_]+) set "\1=([^"]*)"$'
)
# Path variables computed unconditionally by the launcher (not tunable knobs).
ALLOWED_RAW_SETS = {"PS3_VFS_ROOT", "PS3_DEV_FLASH"}

failures = []
passes = 0


def check(cond, msg):
    global passes
    if cond:
        passes += 1
        print("PASS:", msg)
    else:
        failures.append(msg)
        print("FAIL:", msg)


def read_bytes(path):
    check(path.is_file(), "%s exists" % path.relative_to(ROOT))
    return path.read_bytes() if path.is_file() else b""


MAIN_VERBS = {
    "echo", "setlocal", "set", "if", "call", "exit", "goto", "for", "title",
    "cd", "pushd", "popd", "mkdir", "mklink", "findstr", "where", "powershell",
    "del", "pause",
}


def batch_syntax_errors(data, verbs, allow_blocks):
    errors = []
    text = data.decode("ascii", errors="replace")
    depth = 0
    for lineno, raw in enumerate(text.split("\r\n"), 1):
        line = raw.strip()
        if not line:
            continue
        low = line.lower()
        if low.startswith("rem ") or low == "rem" or line.startswith("::"):
            continue
        body = line[1:].strip() if line.startswith("@") else line
        if body in (")", ") else ("):
            if not allow_blocks:
                errors.append((lineno, line))
                continue
            if depth <= 0:
                errors.append((lineno, line))
            elif body == ")":
                depth -= 1
            continue
        if re.match(r"^:[A-Za-z0-9_]+$", body):
            continue
        opener = False
        if body.endswith("(") and not body.endswith("^("):
            opener = True
            body_cmd = body[:-1].rstrip()
        else:
            body_cmd = body
        m = re.match(r"^([A-Za-z]+)(?:\b|[.(\s])", body_cmd)
        token = m.group(1).lower() if m else ""
        if opener and not allow_blocks:
            errors.append((lineno, line))
            continue
        if token in verbs or re.match(r'^"[^"]+\.exe"', body_cmd, re.I):
            if opener:
                depth += 1
            continue
        if body_cmd.startswith(">") or body_cmd.startswith("<"):
            rm = re.match(r'^[<>]+\s*("[^"]*"|\S+)\s+(.*)$', body_cmd)
            if rm:
                rtok = re.match(r"^([A-Za-z]+)(?:\b|[.(\s])", rm.group(2))
                if rtok and rtok.group(1).lower() in verbs:
                    continue
        errors.append((lineno, line))
    if allow_blocks and depth != 0:
        errors.append((len(text.split("\r\n")), "<unbalanced parentheses: depth %d>" % depth))
    return errors


def active_lines(data):
    out = []
    for raw in data.decode("ascii", errors="replace").split("\r\n"):
        line = raw.strip()
        if not line:
            continue
        low = line.lower()
        if low.startswith("rem ") or low == "rem" or line.startswith("::"):
            continue
        out.append(line)
    return out


def extract_knobs(data):
    knobs = {}
    bad = []
    for line in active_lines(data):
        m = GUARDED_SET_RE.match(line)
        if m:
            knob, val = m.group(1), m.group(2)
            knobs.setdefault(knob, set()).add(val)
            continue
        raw = re.match(r'^set\s+"?((?:PS3RECOMP|PS3)_[A-Z0-9_]+)=', line)
        if raw:
            if raw.group(1) not in ALLOWED_RAW_SETS:
                bad.append("unguarded knob set: %r" % line)
        elif re.search(r'\bset\s+"?(?:PS3RECOMP|PS3)_[A-Z0-9_]+=', line):
            if not line.startswith("if not defined "):
                bad.append("unexpected knob assignment: %r" % line)
    return knobs, bad


def knob_in_corpus(knob, corpus):
    return re.search(r"(?<![A-Za-z0-9_])%s(?![A-Za-z0-9_])" % re.escape(knob), corpus) is not None


def main():
    check(not any(p.exists() for p in OLD_LAUNCHERS),
          "old wrapper launchers are gone from docker/dist-win/")
    launcher_b = read_bytes(LAUNCHER)
    readme_b = read_bytes(README)
    check(b"\r\n" in launcher_b and b"\n" not in launcher_b.replace(b"\r\n", b"")
          and b"\r" not in launcher_b.replace(b"\r\n", b""),
          "Launcher.bat is CRLF-only")
    check(b"\r\n" in readme_b and b"\n" not in readme_b.replace(b"\r\n", b"")
          and b"\r" not in readme_b.replace(b"\r\n", b""),
          "README-WIN.txt is CRLF-only")

    # ---- cmd syntax --------------------------------------------------------
    errs = batch_syntax_errors(launcher_b, MAIN_VERBS, allow_blocks=True)
    for lineno, line in errs:
        check(False, "Launcher.bat line %d: not a known cmd construct: %r" % (lineno, line))
    check(not errs, "Launcher.bat: every non-blank line starts with a known cmd construct")

    unremmed = launcher_b.replace(
        b"rem escaped the plugin segment; fixed in patch 56.",
        b"escaped the plugin segment; fixed in patch 56.")
    check(unremmed != launcher_b, "mutation check removed the rem prefix line")
    mut = batch_syntax_errors(unremmed, MAIN_VERBS, allow_blocks=True)
    check(len(mut) == 1 and "escaped the plugin segment" in mut[0][1],
          "mutation check: comment line missing rem is flagged (%r)" % mut)

    # ---- knobs -------------------------------------------------------------
    knobs, bad = extract_knobs(launcher_b)
    for b in bad:
        check(False, "Launcher.bat: %s" % b)
    check(not bad, "every PS3_*/PS3RECOMP_* assignment is guarded by if not defined")
    for knob, val in EXPECTED.items():
        check(val in knobs.get(knob, set()),
              "Launcher.bat sets %s=%s by default (got %r)" % (knob, val, sorted(knobs.get(knob, set()))))
    # PS3RECOMP_LOG is set per LBP_LOG branch (trace/quiet), both guarded.
    check(knobs.get("PS3RECOMP_LOG") == {"trace", "quiet"},
          "Launcher.bat sets PS3RECOMP_LOG per LBP_LOG branch (trace/quiet)")

    lines = active_lines(launcher_b)
    knob_list_line = next((l for l in lines if l.startswith('set "LBP_LAUNCHER_KNOBS=')), "")
    check(bool(knob_list_line), "Launcher.bat exports LBP_LAUNCHER_KNOBS")
    for knob in BANNER_KNOBS:
        check("%%%s%%" % knob in knob_list_line, "knob banner list includes %s" % knob)
    check('echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"' in lines,
          "Launcher.bat prints the quoted [launcher] knobs banner")

    # ---- typo guard --------------------------------------------------------
    corpus_parts = []
    for p in sorted((ROOT / "docs").glob("*.md")):
        corpus_parts.append(p.read_text(encoding="utf-8", errors="replace"))
    for p in sorted((ROOT / "docker" / "patches").glob("*.patch")):
        corpus_parts.append(p.read_text(encoding="utf-8", errors="replace"))
    for sub in ("runtime", "libs", "include"):
        d = ROOT / "ps3recomp" / sub
        if d.is_dir():
            for p in d.rglob("*"):
                if p.is_file() and p.suffix in (".c", ".cpp", ".h", ".hpp"):
                    try:
                        corpus_parts.append(p.read_text(encoding="utf-8", errors="replace"))
                    except OSError:
                        pass
    corpus = "\n".join(corpus_parts)
    all_knobs = sorted(knobs)
    for knob in all_knobs:
        check(knob_in_corpus(knob, corpus),
              "knob %s is a known knob in docs/PATCH_STACK.md / patches / ps3recomp" % knob)
    mutated = launcher_b.replace(b"PS3RECOMP_VK_BATCH_FAST", b"PS3RECOMP_VK_BATCH_FASTS")
    check(mutated != launcher_b, "mutation check changed the knob name")
    with tempfile.TemporaryDirectory() as td:
        tp = Path(td) / "Launcher-mutant.bat"
        tp.write_bytes(mutated)
        m_knobs, m_bad = extract_knobs(tp.read_bytes())
    unknown = [k for k in m_knobs if not knob_in_corpus(k, corpus)]
    check(not m_bad and unknown == ["PS3RECOMP_VK_BATCH_FASTS"],
          "typo'd knob PS3RECOMP_VK_BATCH_FASTS is flagged as unknown (mutation check)")

    # ---- log wiring --------------------------------------------------------
    text = launcher_b.decode("ascii")
    check("if not defined LBP_LAUNCHER_KNOBS goto :quiet_no_knobs" in text,
          "Launcher.bat has the LBP_LAUNCHER_KNOBS quiet-log branch")
    check('> "%ERRLOG%" echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"' in text,
          "Launcher.bat writes the quoted [launcher] knobs line to ERRLOG first")
    quiet_exe = [l for l in text.split("\r\n")
                 if l.startswith('"%ROOT%LittleBigRecomp.exe"') and "NUL" in l]
    check(len(quiet_exe) == 1 and '2>> "%ERRLOG%"' in quiet_exe[0],
          "quiet-mode exe appends (2>>) after the [launcher] header")
    findstr = [l for l in text.split("\r\n") if "findstr /v" in l and "[launcher]" in l]
    check(len(findstr) == 2,
          "stats-only filter and launcher-only classifier both use [launcher] findstr")
    check(any('findstr /v /c:"[launcher]" "%ERRLOG%"' in l for l in findstr),
          "launcher-only log classifier (no [launcher]-only content) present")
    no_diag = text.split('if not exist "%ERRLOG%" goto :quiet_after_nodiag', 1)
    no_diag_body = no_diag[1].split("\r\n:quiet_after_nodiag", 1)[0] if len(no_diag) == 2 else ""
    check(len(no_diag) == 2 and 'del "%ERRLOG%" >nul 2>&1' in no_diag_body,
          "[launcher]-only log is deleted like an empty log")

    # ---- README ------------------------------------------------------------
    check('set "EXPECTED=71735b56261f58d5bb38c71e44fb51191d5a8356b4c2affc75cc71e6ebb639ab"' in text
          and "EBOOT.elf.sha256" not in text,
          "Launcher.bat checks EBOOT.elf against the hard-coded SHA-256 (no sha file)")
    readme_text = readme_b.decode("ascii", errors="replace")
    check("WHICH LAUNCHER TO USE" in readme_text,
          "README-WIN.txt has the WHICH LAUNCHER TO USE section")
    check("EBOOT.elf.sha256" not in readme_text
          and "hash built into Launcher.bat" in readme_text,
          "README-WIN.txt documents the built-in hash (no EBOOT.elf.sha256 file)")
    check("Launcher.bat" in readme_text, "README-WIN.txt names Launcher.bat")
    for old in ("LittleBigRecomp.bat", "LittleBigRecomp-FAST.bat", "LittleBigRecomp-EXPERIMENTAL.bat"):
        check(old not in readme_text, "README-WIN.txt does not mention old %s" % old)
    for knob in all_knobs:
        check(knob in readme_text, "README-WIN.txt mentions %s" % knob)
    check('set "PS3_FMOD_LIFT=0"' in readme_text
          and 'set "PS3_PM_NATIVE=0"' in readme_text,
          "README-WIN.txt documents the FMOD lift and PM_NATIVE opt-out")

    # ---- packaging ---------------------------------------------------------
    dist_win = (ROOT / "docker" / "scripts" / "container" / "dist-win.sh").read_text()
    check('cp "$DIST_SRC/Launcher.bat" "$PKG/Launcher.bat"' in dist_win,
          "dist-win.sh copies Launcher.bat into the package")
    check('[ -f "$DIST_SRC/Launcher.bat" ]' in dist_win,
          "dist-win.sh preflight requires Launcher.bat")
    check('python3 - "$PKG/Launcher.bat" <<' in dist_win,
          "dist-win.sh CRLF check covers Launcher.bat")
    check('cp "$DIST_SRC/README-WIN.txt"' not in dist_win
          and "EBOOT.elf.sha256" not in dist_win,
          "dist-win.sh does not ship README-WIN.txt or EBOOT.elf.sha256")
    pkg_sh = (ROOT / "docker" / "scripts" / "pkg.sh").read_text()
    check('for f in LittleBigRecomp.exe Launcher.bat; do' in pkg_sh
          and 'for f in Launcher.bat; do' in pkg_sh,
          "pkg.sh verifies only LittleBigRecomp.exe + Launcher.bat")
    for old in ("LittleBigRecomp-FAST.bat", "LittleBigRecomp-EXPERIMENTAL.bat"):
        check(old not in dist_win, "dist-win.sh no longer references %s" % old)
    check("LittleBigRecomp.bat" not in dist_win, "dist-win.sh no longer references LittleBigRecomp.bat")
    check("Launcher.bat" in pkg_sh, "pkg.sh verifies Launcher.bat in the package")
    for old in ("LittleBigRecomp.bat", "LittleBigRecomp-FAST.bat", "LittleBigRecomp-EXPERIMENTAL.bat"):
        check(old not in pkg_sh, "pkg.sh no longer references %s" % old)

    if failures:
        print("test_launchers: FAIL (%d failed, %d passed)" % (len(failures), passes))
        for f in failures:
            print("  -", f)
        return 1
    print("test_launchers: PASS (%d checks)" % passes)
    return 0


if __name__ == "__main__":
    sys.exit(main())
