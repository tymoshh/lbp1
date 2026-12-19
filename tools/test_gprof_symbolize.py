#!/usr/bin/env python3
"""Synthetic tests for tools/gprof_symbolize.py (no game data)."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / 'tools' / 'gprof_symbolize.py'


def write(p, text):
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)


def run(args):
    r = subprocess.run([sys.executable, str(TOOL), *args],
                       capture_output=True, text=True, timeout=60)
    if r.returncode != 0:
        print(r.stdout)
        print(r.stderr)
        raise SystemExit('gprof_symbolize failed rc=%d' % r.returncode)
    return r.stdout


def main():
    fails = 0
    def check(cond, msg):
        nonlocal fails
        if cond:
            print('PASS:', msg)
        else:
            fails += 1
            print('FAIL:', msg)

    with tempfile.TemporaryDirectory(prefix='gprof-sym-') as td:
        t = Path(td)
        spu_gen = t / 'lift' / 'spu_gen'
        write(spu_gen / 'spu_workloads.c',
              'void x(void) {\n'
              '    spu_begin_image(4); spu_0003_at_007D8580_spu_recomp_register();\n'
              '}\n')
        write(spu_gen / 'spu_0003_at_007D8580' / 'spu_recomp.c',
              'static const spu_func_entry spu_function_table[] = {\n'
              '    { 0x00003900u, spu_f3900, "f3900" },\n'
              '    { 0x00003960u, spu_f3960, "f3960" },\n'
              '    { 0x0000A818u, spu_fcopy, "fcopy" },\n'
              '    { 0, NULL, NULL }\n};\n')
        write(spu_gen / 'fmod' / 'spu_0015_at_00820900' / 'spu_recomp.c',
              'static const spu_func_entry spu_function_table[] = {\n'
              '    { 0x00000800u, spu_lp, "lowpass_loop" },\n'
              '    { 0x000009D4u, spu_lp_tail, "lowpass_tail" },\n'
              '    { 0, NULL, NULL }\n};\n')
        log = t / 'errors.log'
        write(log, '\n'.join([
            '[FMODLIFT] spu_0015_at_00820900 image 79 loaded at LS 0x253E0 (base 0x25360): signature + full-segment hash match, base registered for ctx 0x1',
            '[GPROF2] t=1s th=spu-task img=4 tid=- n=500 lr=0x00000000 top=0x00003900:20.0%,0x00025B60:10.0%,0x00003920:5.0%,0x0000A818:2.0%',
            '[GPROF2] t=2s th=spu-task img=4 tid=- n=500 lr=0x00000000 top=0x00003900:10.0%,0x0000A818:4.0%',
            '[GPROF2] t=2s th=main tid=1 n=500 lr=0x00486044 top=0x00003900:99.0%',
        ]) + '\n')
        out = run([str(log), '--lifted', str(t / 'lift'), '--json'])
        d = json.loads(out)
        check(d['rows'] == 2, 'thread filter selects only spu-task img=4 rows')
        check(abs(d['residual_pct'] - (100.0 - (37.0 + 14.0) / 2.0)) < 1e-6,
              'residual is 100 - mean(top shares) (got %.1f)' % d['residual_pct'])
        funcs = {(f['kind'], f['func_addr']): f for f in d['funcs']}
        check(('static', '0x03900') in funcs and abs(funcs[('static', '0x03900')]['avg_pct'] - 17.5) < 1e-6,
              'static PC 0x3900 mapped to enclosing lifted function (avg 17.5%)')
        ip = [p for p in d["pcs"] if p["pc"] == "0x03920"]
        check(ip and '0x03900+0x20' in ip[0]['mapped'],
              'interior PC 0x3920 reports offset +0x20 inside 0x3900')
        lp = [f for f in d['funcs'] if f['kind'] == 'plugin' and f['image'] == 79]
        check(lp and abs(lp[0]['avg_pct'] - 5.0) < 1e-6 and 'lowpass_loop' in lp[0]['func'],
              'plugin PC 0x25B60 mapped via runtime base (0x25360) to natural 0x800 (avg 5%)')
        cp = [p for p in d['pcs'] if p['pc'] == '0x0A818']
        check(cp and 'fcopy' in cp[0]['mapped'] and abs(cp[0]['avg_pct'] - 3.0) < 1e-6, 'copy-loop PC mapped to fcopy (avg 3%)')
        txt = run([str(log), '--lifted', str(t / 'lift'), '--by', 'func'])
        check('residual=' in txt and 'spu_0015_at_00820900 0x00800+0x0' in txt,
              'text output shows residual and symbolised plugin function')
        # Without --lifted every PC is unknown but parsing works.
        out2 = json.loads(run([str(log), '--json']))
        check(out2['rows'] == 2 and all(p['mapped'] == '??' for p in out2['pcs']),
              'without lifted tables PCs are reported as ??')
        # A log with no matching thread fails cleanly.
        r = subprocess.run([sys.executable, str(TOOL), str(log), '--thread', 'nope'],
                           capture_output=True, text=True, timeout=60)
        check(r.returncode != 0 and 'no matching' in r.stderr,
              'empty thread selection exits non-zero with a clear message')

    print('test_gprof_symbolize: %s' % ('PASS' if not fails else 'FAIL (%d)' % fails))
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
