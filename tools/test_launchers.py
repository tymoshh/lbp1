#!/usr/bin/env python3
"""Repo-level checks for the Windows launcher scripts in docker/dist-win/.

Guards (no Windows/cmd needed; pure text checks):
  - CRLF-only with no bare LF/CR in the launchers and README-WIN.txt
  - LittleBigRecomp-FAST.bat and LittleBigRecomp-EXPERIMENTAL.bat use
    setlocal, call "%~dp0LittleBigRecomp.bat" %* and propagate its exit code
  - every PS3_*/PS3RECOMP_* knob a wrapper sets is guarded with
    "if not defined NAME set ..." (so a pre-set value wins) and its name is a
    known knob in docs/PATCH_STACK.md / baseline bat / docker/patches (the
    wrappers themselves are NOT in the corpus) - typo guard, with a mutation
    check that a typo'd knob name is flagged
  - the baseline LittleBigRecomp.bat never unconditionally overrides a wrapper
    knob (only commented lines or "if not defined" lines)
  - the wrapper knob list reaches the quiet-mode log as the first line
    (LBP_LAUNCHER_KNOBS -> [launcher] knobs, excluded from the stats-only
    findstr filter)
  - FAST/EXPERIMENTAL carry exactly the expected knob sets/values
  - dist-win.sh / pkg.sh ship both wrappers and check their CRLF endings
  - README-WIN.txt has "WHICH LAUNCHER TO USE" naming the wrappers and knobs
"""

import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "docker" / "dist-win"
MAIN_BAT = DIST / "LittleBigRecomp.bat"
FAST_BAT = DIST / "LittleBigRecomp-FAST.bat"
EXP_BAT = DIST / "LittleBigRecomp-EXPERIMENTAL.bat"
README = DIST / "README-WIN.txt"

FAST_EXPECTED = {
    "PS3_FMOD_LIFT": "1",
    "PS3_FMOD_LIFT_VERIFY": "64",
    "PS3_FMOD_LIFT_DUMP": "16",
    "PS3_FMOD_LIFT_REVERIFY": "4096",
    "PS3RECOMP_VK_BATCH_FAST": "1",
}
EXP_EXTRA = {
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
    "PS3_GPROF_TOP": "64",
}
EXPERIMENTAL_EXPECTED = dict(FAST_EXPECTED, **EXP_EXTRA)

KNOB_RE = re.compile(r"(?:PS3RECOMP|PS3)_[A-Z0-9_]+")
GUARDED_SET_RE = re.compile(
    r'^if not defined ((?:PS3RECOMP|PS3)_[A-Z0-9_]+) set "\1=([^"]*)"$'
)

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


WRAPPER_VERBS = {
    "echo", "setlocal", "set", "if", "call", "exit", "goto",
}
MAIN_VERBS = WRAPPER_VERBS | {
    "for", "title", "cd", "pushd", "popd", "mkdir", "mklink", "findstr",
    "where", "powershell", "del", "pause",
}


def batch_syntax_errors(data, verbs, allow_blocks):
    """Return [(lineno, line)] for lines that are not a known cmd construct.

    Every non-blank, non-rem/:: line must start with a known command word
    (or be a :label). Parenthesised-block bookkeeping is only accepted when
    allow_blocks is True (the baseline launcher uses if(...) blocks; the
    wrappers must not, keeping their check strict). A comment continuation
    line that lost its "rem " prefix (e.g. "calls against ...") has no known
    command word and is reported - cmd would try to execute it.
    """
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
        m_label = re.match(r"^:[A-Za-z0-9_]+$", body)
        if m_label:
            continue
        # A line opening a parenthesised block ("if ... (") must still start
        # with a known command, then is counted as a block opener.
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
            # Redirection-prefixed command: the redirect target then a known
            # command word (e.g. > "%ERRLOG%" echo [launcher] ...).
            rm = re.match(r'^[<>]+\s*("[^"]*"|\S+)\s+(.*)$', body_cmd)
            if rm:
                rtok = re.match(r"^([A-Za-z]+)(?:\b|[.(\s])", rm.group(2))
                if rtok and rtok.group(1).lower() in verbs:
                    continue
        errors.append((lineno, line))
    if allow_blocks and depth != 0:
        errors.append((len(text.split("\r\n")), "<unbalanced parentheses: depth %d>" % depth))
    return errors


def check_batch_syntax(label, data, verbs, allow_blocks):
    errors = batch_syntax_errors(data, verbs, allow_blocks)
    for lineno, line in errors:
        check(False, "%s line %d: not a known cmd construct: %r" % (label, lineno, line))
    check(not errors,
          "%s: every non-blank line starts with a known cmd construct%s"
          % (label, " (no parenthesised blocks)" if not allow_blocks else ""))


def check_crlf(path, data):
    rel = path.relative_to(ROOT)
    check(b"\r\n" in data, "%s has CRLF line endings" % rel)
    rest = data.replace(b"\r\n", b"")
    check(b"\n" not in rest, "%s has no bare LF" % rel)
    check(b"\r" not in rest, "%s has no bare CR" % rel)


def active_lines(data):
    text = data.decode("ascii", errors="replace")
    out = []
    for raw in text.split("\r\n"):
        line = raw.strip()
        if not line:
            continue
        low = line.lower()
        if low.startswith("rem ") or low == "rem" or low.startswith("::"):
            continue
        out.append(line)
    return out


def extract_wrapper_knobs(data):
    """Return ({knob: value}, [bad assignment lines]) from active batch lines.

    Pure helper (no global check() side effects) so the same parser can be used
    for the mutation check on a temporary copy.
    """
    knobs = {}
    bad = []
    for line in active_lines(data):
        m = GUARDED_SET_RE.match(line)
        if m:
            knob, val = m.group(1), m.group(2)
            if knob in knobs:
                bad.append("duplicate set of %s: %r" % (knob, line))
            knobs[knob] = val
            continue
        # Any other active assignment to a PS3*/PS3RECOMP* variable must not
        # exist (it would overwrite a user value or bypass the guard).
        m2 = re.match(r'^set\s+"?((?:PS3RECOMP|PS3)_[A-Z0-9_]+)=', line)
        if m2:
            bad.append("unguarded set of %s: %r" % (m2.group(1), line))
            continue
        # And an "if ... set PS3..." form other than "if not defined" is bad.
        if re.search(r"\bset\s+\"?(?:PS3RECOMP|PS3)_[A-Z0-9_]+=", line):
            if not line.startswith("if not defined "):
                bad.append("unexpected knob assignment: %r" % line)
    return knobs, bad


def parse_wrapper(path, data):
    """Return {knob: value} from guarded sets; report unguarded knob sets."""
    rel = path.relative_to(ROOT)
    knobs, bad = extract_wrapper_knobs(data)
    for b in bad:
        check(False, "%s: %s" % (rel, b))
    for knob in knobs:
        check(sum(1 for line in active_lines(data)
                  if GUARDED_SET_RE.match(line) and GUARDED_SET_RE.match(line).group(1) == knob) == 1,
              "%s sets %s once" % (rel, knob))
    return knobs


def knob_in_corpus(knob, corpus):
    return re.search(r"(?<![A-Za-z0-9_])%s(?![A-Za-z0-9_])" % re.escape(knob), corpus) is not None


def main():
    # ---- files + CRLF ------------------------------------------------------
    main_b = read_bytes(MAIN_BAT)
    fast_b = read_bytes(FAST_BAT)
    exp_b = read_bytes(EXP_BAT)
    readme_b = read_bytes(README)
    for p, b in ((MAIN_BAT, main_b), (FAST_BAT, fast_b), (EXP_BAT, exp_b), (README, readme_b)):
        if b:
            check_crlf(p, b)

    # ---- cmd syntax: every non-blank line starts with a known construct -----
    # Guards the merged EXPERIMENTAL bug class: a comment continuation line
    # that lost its "rem " prefix (e.g. "calls against ...") would make cmd
    # try to execute "calls". Wrappers are strict (no parenthesised blocks);
    # the baseline launcher is checked with its block syntax allowed.
    check_batch_syntax("LittleBigRecomp-FAST.bat", fast_b, WRAPPER_VERBS, allow_blocks=False)
    check_batch_syntax("LittleBigRecomp-EXPERIMENTAL.bat", exp_b, WRAPPER_VERBS, allow_blocks=False)
    check_batch_syntax("LittleBigRecomp.bat", main_b, MAIN_VERBS, allow_blocks=True)

    # ---- cmd syntax mutation self-checks -----------------------------------
    # (a) drop "rem " from the real EXPERIMENTAL comment continuation line;
    # (b) insert a bare continuation line into a temp copy. Both must
    # be flagged, so the syntax guard above cannot silently rot.
    unremmed = exp_b.replace(b"rem escaped the plugin segment; fixed in patch 56.",
                             b"escaped the plugin segment; fixed in patch 56.")
    check(unremmed != exp_b, "mutation check removed the rem prefix line")
    mut_errs = batch_syntax_errors(unremmed, WRAPPER_VERBS, allow_blocks=False)
    check(any("escaped the plugin segment" in l for _, l in mut_errs)
          and len(mut_errs) == 1,
          "mutation check: EXPERIMENTAL with un-remed comment line is flagged (%r)" % mut_errs)
    with tempfile.TemporaryDirectory() as td:
        tp = Path(td) / "LittleBigRecomp-EXPERIMENTAL-mutant.bat"
        tp.write_bytes(exp_b.replace(
            b"@echo off\r\n",
            b"@echo off\r\nescaped the plugin segment; fixed in patch 56.\r\n",
            1))
        bare_errs = batch_syntax_errors(tp.read_bytes(), WRAPPER_VERBS, allow_blocks=False)
    check(any("escaped the plugin segment" in l for _, l in bare_errs),
          "mutation check: bare comment continuation line in a temp copy is flagged (%r)" % bare_errs)

    # ---- wrapper shape -----------------------------------------------------
    for p, b in ((FAST_BAT, fast_b), (EXP_BAT, exp_b)):
        rel = p.relative_to(ROOT)
        lines = active_lines(b)
        check(any(l.startswith("setlocal") for l in lines),
              "%s uses setlocal" % rel)
        call_line = 'call "%~dp0LittleBigRecomp.bat" %*'
        check(call_line in lines, "%s calls the main launcher (%s)" % (rel, call_line))
        check('set "RC=%ERRORLEVEL%"' in lines,
              "%s captures the main launcher exit code" % rel)
        check(lines and lines[-1] == "exit /b %RC%",
              "%s returns the main launcher exit code (exit /b %%RC%%)" % rel)
        check(any(l.startswith('set "LBP_LAUNCHER_KNOBS=') for l in lines),
              "%s exports LBP_LAUNCHER_KNOBS" % rel)
        check(any(l.startswith("echo [launcher] knobs:") for l in lines),
              "%s prints the [launcher] knobs banner" % rel)
        check('echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"' in lines,
              "%s quotes the knob list echo (cmd metachar safe)" % rel)
        # setlocal must precede the call and all knob sets (no leak into caller).
        if any(l.startswith("setlocal") for l in lines) and call_line in lines:
            check(lines.index(next(l for l in lines if l.startswith("setlocal")))
                  < lines.index(call_line),
                  "%s setlocal precedes the call" % rel)

    # ---- knob sets ---------------------------------------------------------
    fast_knobs = parse_wrapper(FAST_BAT, fast_b)
    exp_knobs = parse_wrapper(EXP_BAT, exp_b)
    check(fast_knobs == FAST_EXPECTED,
          "LittleBigRecomp-FAST.bat knob set/values match expectation (got %r)" % fast_knobs)
    check(exp_knobs == EXPERIMENTAL_EXPECTED,
          "LittleBigRecomp-EXPERIMENTAL.bat knob set/values match expectation (got %r)" % exp_knobs)

    # Knob list string must mention every knob the wrapper sets.
    for p, b, knobs in ((FAST_BAT, fast_b, fast_knobs), (EXP_BAT, exp_b, exp_knobs)):
        rel = p.relative_to(ROOT)
        line = next((l for l in active_lines(b) if l.startswith('set "LBP_LAUNCHER_KNOBS=')), "")
        for knob in knobs:
            check("%%%s%%" % knob in line,
                  "%s knob list includes %s" % (rel, knob))

    # ---- typo guard: knob names must be known ------------------------------
    # Known-knob corpus: docs/PATCH_STACK.md, the baseline launcher and the
    # patch files (plus ps3recomp sources if checked out). The two wrapper
    # files under test are deliberately NOT in the corpus, otherwise any typo
    # in a wrapper knob name would "find itself" and the typo guard would be
    # vacuous.
    corpus_parts = []
    for p in [ROOT / "docs" / "PATCH_STACK.md", MAIN_BAT]:
        if p.is_file():
            corpus_parts.append(p.read_text(encoding="utf-8", errors="replace"))
    for p in sorted((ROOT / "docker" / "patches").glob("*.patch")):
        corpus_parts.append(p.read_text(encoding="utf-8", errors="replace"))
    # ps3recomp runtime sources if the submodule is checked out (optional).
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
    all_knobs = sorted(set(fast_knobs) | set(exp_knobs))
    check(len(all_knobs) == len(fast_knobs) + len(EXP_EXTRA),
          "wrapper knob names are unique across both wrappers")
    for knob in all_knobs:
        check(knob_in_corpus(knob, corpus),
              "knob %s is a known knob in docs/PATCH_STACK.md / baseline bat / patches" % knob)

    # ---- typo-guard mutation check -----------------------------------------
    # A temp copy of the FAST wrapper with a one-letter knob typo must be
    # parsed as an unknown knob (so the guard above cannot silently rot).
    mutated = fast_b.replace(b"PS3RECOMP_VK_BATCH_FAST", b"PS3RECOMP_VK_BATCH_FASTS")
    check(mutated != fast_b, "mutation check changed the knob name")
    with tempfile.TemporaryDirectory() as td:
        tp = Path(td) / "LittleBigRecomp-FAST-mutant.bat"
        tp.write_bytes(mutated)
        mutant_bytes = tp.read_bytes()
    m_knobs, m_bad = extract_wrapper_knobs(mutant_bytes)
    unknown = [k for k in m_knobs if not knob_in_corpus(k, corpus)]
    check(not m_bad, "mutant wrapper has no unguarded-set noise")
    check("PS3RECOMP_VK_BATCH_FASTS" in m_knobs and unknown == ["PS3RECOMP_VK_BATCH_FASTS"],
          "typo'd knob PS3RECOMP_VK_BATCH_FASTS is flagged as unknown (mutation check)")

    # ---- baseline launcher must not override wrapper knobs -----------------
    main_text = main_b.decode("ascii", errors="replace")
    for knob in all_knobs:
        for raw in main_text.split("\r\n"):
            line = raw.strip()
            if not line or line.lower().startswith("rem ") or line.lower() == "rem" \
                    or line.startswith("::"):
                continue
            if re.search(r'\bset\s+"?%s=' % re.escape(knob), line):
                # Allowed only if guarded with "if not defined KNOB".
                ok = re.match(r'if not defined %s set "%s=' % (re.escape(knob), re.escape(knob)), line)
                check(ok is not None,
                      "LittleBigRecomp.bat does not unconditionally override %s (line: %r)" % (knob, line))

    # ---- log wiring --------------------------------------------------------
    check("if not defined LBP_LAUNCHER_KNOBS goto :quiet_no_knobs" in main_text,
          "LittleBigRecomp.bat has the LBP_LAUNCHER_KNOBS quiet-log branch")
    check('> "%ERRLOG%" echo [launcher] knobs: "%LBP_LAUNCHER_KNOBS%"' in main_text,
          "LittleBigRecomp.bat writes the quoted [launcher] knobs line to ERRLOG first")
    quiet_exe = [l for l in main_text.split("\r\n")
                 if l.startswith('"%ROOT%LittleBigRecomp.exe"') and "NUL" in l]
    check(len(quiet_exe) == 1 and '2>> "%ERRLOG%"' in quiet_exe[0],
          "quiet-mode exe appends (2>>) after the [launcher] header")
    findstr = [l for l in main_text.split("\r\n") if "findstr /v" in l and "[launcher]" in l]
    check(len(findstr) == 2,
          "stats-only filter and wrapper-only classifier both use [launcher] findstr")
    check(any('findstr /v /c:"[launcher]" "%ERRLOG%"' in l for l in findstr),
          "wrapper-only log classifier (no [launcher]-only content) present")
    no_diag = main_text.split("if not exist \"%ERRLOG%\" goto :quiet_after_nodiag", 1)
    no_diag_body = no_diag[1].split("\r\n:quiet_after_nodiag", 1)[0] if len(no_diag) == 2 else ""
    check(len(no_diag) == 2 and "del \"%ERRLOG%\" >nul 2>&1" in no_diag_body,
          "wrapper-only log ([launcher] line only) is deleted like an empty baseline log")

    # ---- README section ----------------------------------------------------
    readme_text = readme_b.decode("ascii", errors="replace")
    check("WHICH LAUNCHER TO USE" in readme_text,
          "README-WIN.txt has the WHICH LAUNCHER TO USE section")
    first_run = readme_text.split("FIRST RUN", 1)[1].split("WHICH LAUNCHER TO USE", 1)[0] \
        if "FIRST RUN" in readme_text and "WHICH LAUNCHER TO USE" in readme_text else ""
    check("LittleBigRecomp-FAST.bat" in first_run,
          "README-WIN.txt FIRST RUN recommends LittleBigRecomp-FAST.bat after the baseline run")
    for name in ("LittleBigRecomp-FAST.bat", "LittleBigRecomp-EXPERIMENTAL.bat",
                 "LittleBigRecomp.bat"):
        check(name in readme_text, "README-WIN.txt mentions %s" % name)
    for knob in all_knobs:
        check(knob in readme_text, "README-WIN.txt mentions %s" % knob)
    check('set "PS3_FMOD_LIFT=0"' in readme_text
          and 'set "PS3_PM_NATIVE=0"' in readme_text,
          "README-WIN.txt documents the FMOD lift and PM_NATIVE opt-out")

    # ---- packaging ---------------------------------------------------------
    dist_win = (ROOT / "docker" / "scripts" / "container" / "dist-win.sh").read_text()
    for name in ("LittleBigRecomp-FAST.bat", "LittleBigRecomp-EXPERIMENTAL.bat"):
        check('cp "$DIST_SRC/%s" "$PKG/%s"' % (name, name) in dist_win,
              "dist-win.sh copies %s into the package" % name)
        check('[ -f "$DIST_SRC/%s" ]' % name in dist_win,
              "dist-win.sh preflight requires %s" % name)
    check("CRLF-only" in dist_win and "LittleBigRecomp-EXPERIMENTAL.bat" in dist_win
          and "CRLF-only" in dist_win.split("LittleBigRecomp-EXPERIMENTAL.bat", 1)[1],
          "dist-win.sh CRLF check covers the wrapper launchers")
    pkg_sh = (ROOT / "docker" / "scripts" / "pkg.sh").read_text()
    for name in ("LittleBigRecomp-FAST.bat", "LittleBigRecomp-EXPERIMENTAL.bat"):
        check(name in pkg_sh, "pkg.sh verifies %s in the package" % name)

    # ---- summary -----------------------------------------------------------
    if failures:
        print("test_launchers: FAIL (%d failed, %d passed)" % (len(failures), passes))
        for f in failures:
            print("  -", f)
        return 1
    print("test_launchers: PASS (%d checks)" % passes)
    return 0


if __name__ == "__main__":
    sys.exit(main())
