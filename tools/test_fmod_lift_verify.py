#!/usr/bin/env python3
"""Regression test for the FMOD plugin self-check escape (patch 56 liftfreeze).

Compiles the patched ps3recomp SPU runtime with tools/fmod_lift_verify_test.c
and runs synthetic cases that need no game data:

  fence    a plugin block entered by a computed jump after a helper call (gpr[0]
           = inner return inside the plugin segment, verify_left > 0). Before
           the fix verify_entry used that inner address as the reference
           interpreter stop, ran past the plugin's real return into a synthetic
           image-4 br 0xA70 stub, executed the zero word at LS 0xA70 as stop 0,
           left the real context STOPPED at pc=0xA74 and killed the task via
           spu_restart_dispatch -> spu_indirect_branch(0xA74) ("synthesised
           stop 0x0000 at LS 0x00A74"). After the fix the inner-stop gate skips
           verification and the lifted block returns cleanly.
  outer    an ordinary outer plugin call (gpr[0] = caller return) still runs
           the self-check (verified == 1) and stays alive.
  ground   gpr[0] = an address outside the plugin that is NOT the real return:
           the dispatch gate cannot classify it, so the interpreter fence must
           stop the reference pass at the plugin's executable-segment boundary
           (kept interpreted result, no synthesised stop, task alive).
  reverify PS3_FMOD_LIFT_VERIFY=1 PS3_FMOD_LIFT_REVERIFY=2 over five outer
           calls: verified must advance on calls 1, 3 and 5 (3 total).
  shadowrefund  like refund but the mid call's shadow lifted function overflows
           the shadow channel log (shadow-only inconclusive); the reverify slot
           must not be refunded on that path either.
  refund   PS3_FMOD_LIFT_VERIFY=1 PS3_FMOD_LIFT_REVERIFY=2, an inner loop block
           (iteration count in r3): call 0 verifies normally, call 2 is an
           inconclusive periodic re-check (reference exceeds the verify step
           budget). Its slot must NOT be refunded: call 3 must stay lifted
           (verified unchanged). Mutation restoring the unconditional refund
           fails here (verified+1 on call 3).
"""
import concurrent.futures
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HERE = Path(__file__).resolve().parent
SRC = HERE / 'fmod_lift_verify_test.c'

if os.name == 'nt':
    print('SKIP: fixture requires a POSIX host compiler')
    raise SystemExit(0)

TREE = os.environ.get('LBP_PS3RECOMP_TREE')
if not TREE:
    cand = ROOT / 'out' / 'patch-check' / 'ps3recomp'
    if cand.exists():
        TREE = str(cand)
# Allow pointing at a scratch patched tree (e.g. before/after comparison).
TREE = os.environ.get('LBP_VERIFY_TEST_TREE', TREE)
if not TREE or not Path(TREE, 'runtime', 'spu', 'spu_fmod_lift.c').exists():
    print('SKIP: patched ps3recomp tree not built (run make patch-check)')
    raise SystemExit(0)
TREE = Path(TREE)
CC = os.environ.get('CC', 'clang')
if shutil.which(CC) is None:
    alt = shutil.which('cc') or shutil.which('gcc')
    if not alt:
        print('SKIP: no host C compiler')
        raise SystemExit(0)
    CC = alt

RUNTIME = [
    'runtime/spu/spu_channels.c', 'runtime/spu/spu_drain.c',
    'runtime/spu/spu_lockstep.c', 'runtime/spu/spu_coherency.c',
    'runtime/spu/spu_workload.c', 'runtime/spu/spurs_policy.c',
    'runtime/spu/spurs_job.c', 'runtime/spu/spu_tsp_weak.c',
    'runtime/spu/spu_vm_pagemap.c', 'runtime/spu/spurs_policy_blob_weak.c',
    'runtime/spu/spu_interp.c', 'runtime/spu/spu_fmod_lift.c', 'runtime/spu/spu_fmod_kernels.c',
    'runtime/spu/spu_job_prof.c', 'runtime/spu/spu_pm_native.c',
    'runtime/platform/ps3_thread_prof.c',
    'runtime/diag/hostprof.c', 'runtime/ps3_log.c',
    'runtime/platform/win32_compat.c',
]
CFLAGS = ['-std=gnu11', '-O2', '-msse4.1', '-w',
          f'-I{TREE}/include', f'-I{TREE}/runtime', f'-I{TREE}/runtime/spu',
          f'-I{TREE}/runtime/platform', f'-I{TREE}/runtime/diag', f'-I{TREE}/libs']

with tempfile.TemporaryDirectory(prefix='fmod_verify_') as td:
    td = Path(td)
    objs = []
    def compile_one(spec):
        src, out = spec
        r = subprocess.run([CC] + CFLAGS + ['-c', str(src), '-o', str(out)],
                           capture_output=True, text=True)
        return src, out, r
    jobs = [(TREE / rel, td / (Path(rel).stem + '.o')) for rel in RUNTIME]
    jobs.append((SRC, td / 'fmod_lift_verify_test.o'))
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, os.cpu_count() or 2)) as ex:
        for src, out, r in ex.map(compile_one, jobs):
            if r.returncode != 0:
                print(f'FAIL: compile {src}:\n{r.stderr[-1500:]}')
                raise SystemExit(1)
            objs.append(str(out))
    binary = td / 'fmod_lift_verify_test'
    r = subprocess.run([CC] + objs + ['-pthread', '-lm', '-o', str(binary)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print('FAIL: link fmod_lift_verify_test:\n' + r.stderr[-1500:])
        raise SystemExit(1)

    def run(mode, extra_env=None):
        env = dict(os.environ)
        if extra_env:
            env.update(extra_env)
        r = subprocess.run([str(binary), mode], capture_output=True, text=True,
                           timeout=120, env=env)
        return r

    def field(line, key):
        for tok in line.split():
            if tok.startswith(key + '='):
                v = tok.split('=', 1)[1]
                try:
                    return int(v, 0)
                except ValueError:
                    return int(v, 16)   # %05X fields without 0x prefix
        return None

    fails = []
    # fence: before fix rc=1 hlt_pc=0xA74 + "synthesised stop ... 00A74";
    # after fix rc=0 hlt_pc=0x800, lifted>=1, verified==0.
    r = run('fence')
    line = [l for l in r.stdout.splitlines() if l.startswith('RESULT ')][-1:] or ['']
    print('fence :', r.stdout.strip().splitlines()[-1] if r.stdout.strip() else '(no output)')
    if r.returncode != 0 or not line[0]:
        fails.append(f'fence fixture rc={r.returncode}: {r.stderr[-400:]}')
    else:
        rc, pc = field(line[0], 'rc'), field(line[0], 'hlt_pc')
        lifted, ver = field(line[0], 'lifted'), field(line[0], 'verified')
        if rc != 0 or pc != 0x800 or lifted is None or lifted < 1 or ver != 0:
            fails.append(f'fence: expected rc=0 pc=0x800 lifted>=1 verified=0, got: {line[0]}')
        if 'synthesised stop' in r.stderr:
            fails.append('fence: unexpected synthesised stop diagnostic')

    # outer: self-check must still run and pass (verified == 1, rc == 0).
    r = run('outer')
    line = [l for l in r.stdout.splitlines() if l.startswith('RESULT ')][-1:] or ['']
    print('outer :', line[0])
    if r.returncode != 0 or not line[0]:
        fails.append(f'outer fixture rc={r.returncode}: {r.stderr[-400:]}')
    else:
        rc, pc, ver = field(line[0], 'rc'), field(line[0], 'hlt_pc'), field(line[0], 'verified')
        if rc != 0 or pc != 0x800 or ver != 1:
            fails.append(f'outer: expected rc=0 pc=0x800 verified=1, got: {line[0]}')
        if 'MISMATCH' in r.stderr:
            fails.append('outer: unexpected MISMATCH')

    # ground: fence must keep the reference inside the plugin segment.
    r = run('ground')
    line = [l for l in r.stdout.splitlines() if l.startswith('RESULT ')][-1:] or ['']
    print('ground:', line[0])
    if r.returncode != 0 or not line[0]:
        fails.append(f'ground fixture rc={r.returncode}: {r.stderr[-400:]}')
    else:
        rc, pc, ver = field(line[0], 'rc'), field(line[0], 'hlt_pc'), field(line[0], 'verified')
        if rc != 0 or pc != 0x800 or ver != 0:
            fails.append(f'ground: expected rc=0 pc=0x800 verified=0, got: {line[0]}')
        if 'synthesised stop' in r.stderr:
            fails.append('ground: unexpected synthesised stop diagnostic')

    # reverify: verify calls 1, 3, 5 => verified == 3 after 5 calls.
    r = run('reverify')
    calls = [l for l in r.stdout.splitlines() if l.startswith('call ')]
    print('reverify:', '; '.join(calls))
    if r.returncode != 0 or len(calls) != 5:
        fails.append(f'reverify fixture rc={r.returncode}: {r.stderr[-400:]}')
    else:
        last_ver = field(calls[-1], 'verified')
        if last_ver != 3:
            fails.append(f'reverify: expected verified=3 after 5 calls (VERIFY=1 REVERIFY=2), got: {calls[-1]}')
        for c in calls:
            if field(c, 'rc') != 0:
                fails.append(f'reverify: call failed: {c}')

    # refund: an inconclusive periodic re-check must not re-arm its slot.
    r = run('refund')
    calls = [l for l in r.stdout.splitlines() if l.startswith('call ')]
    print('refund  :', '; '.join(calls))
    if r.returncode != 0 or len(calls) != 5:
        fails.append(f'refund fixture rc={r.returncode}: {r.stderr[-400:]}')
    else:
        ver = [field(c, 'verified') for c in calls]
        ip = [field(c, 'interp') for c in calls]
        lf = [field(c, 'lifted') for c in calls]
        if ver[0] != 1 or ip[0] != 1:
            fails.append(f'refund: initial verify expected verified=1 interp=1 on call 0, got {calls[0]}')
        if ver[1] != 1 or ip[1] != 1 or lf[1] != 1:
            fails.append(f'refund: call 1 expected lifted, got {calls[1]}')
        if ver[2] != 1 or ip[2] != 2 or lf[2] != 1:
            fails.append('refund: call 2 (reverify, budget exceeded) expected an '
                         f'inconclusive check (verified=1 interp=2), got {calls[2]}')
        if ver[3] != 1 or ip[3] != 2 or lf[3] != 2:
            fails.append('refund: reverify slot re-armed after an inconclusive '
                         f're-check (expected verified=1 interp=2 lifted=2 on call 3, got {calls[3]})')
        if ver[4] != 2 or ip[4] != 3:
            fails.append(f'refund: next periodic reverify expected verified=2 interp=3 on call 4, got {calls[4]}')
        for c in calls:
            if field(c, 'rc') != 0 or field(c, 'pc') != 0x800:
                fails.append(f'refund: call did not return cleanly: {c}')
        if 'MISMATCH' in r.stderr or 'synthesised stop' in r.stderr:
            fails.append('refund: unexpected MISMATCH/synthesised stop')

    # shadowrefund: the shadow-only inconclusive path must not re-arm a
    # reverify slot either.
    r = run('shadowrefund')
    calls = [l for l in r.stdout.splitlines() if l.startswith('call ')]
    print('shadowrefund:', '; '.join(calls))
    if r.returncode != 0 or len(calls) != 5:
        fails.append(f'shadowrefund fixture rc={r.returncode}: {r.stderr[-400:]}')
    else:
        ver = [field(c, 'verified') for c in calls]
        ip = [field(c, 'interp') for c in calls]
        lf = [field(c, 'lifted') for c in calls]
        if ver[0] != 1 or ip[0] != 1:
            fails.append(f'shadowrefund: initial verify expected verified=1 interp=1 on call 0, got {calls[0]}')
        if ver[1] != 1 or lf[1] != 1:
            fails.append(f'shadowrefund: call 1 expected lifted, got {calls[1]}')
        if ip[2] != 2 or ver[2] != 1:
            fails.append('shadowrefund: call 2 expected a shadow-inconclusive '
                         f'check (verified=1 interp=2), got {calls[2]}')
        if ip[3] != 2 or ver[3] != 1 or lf[3] != 2:
            fails.append('shadowrefund: reverify slot re-armed after a '
                         f'shadow-inconclusive re-check, got {calls[3]}')
        if ver[4] != 2 or ip[4] != 3:
            fails.append(f'shadowrefund: next periodic reverify expected verified=2 interp=3, got {calls[4]}')
        for c in calls:
            if field(c, 'rc') != 0 or field(c, 'pc') != 0x800:
                fails.append(f'shadowrefund: call did not return cleanly: {c}')
        if 'MISMATCH' in r.stderr or 'synthesised stop' in r.stderr:
            fails.append('shadowrefund: unexpected MISMATCH/synthesised stop')

    # standalone: the interpreter's 0xA70 standalone task-syscall gate must
    # match spu_indirect_branch (HLE/halt at 0xA70, not execute the zero word
    # as stop 0 -> pc=0xA74). Check both interpreter loops.
    for fast in ('0', '1'):
        r = run('standalone', {'PS3_SPU_INTERP_FAST': fast})
        line = [l for l in r.stdout.splitlines() if l.startswith('STANDALONE ')]
        print(f'standalone[FAST={fast}]:', line[0] if line else '(no output)')
        if r.returncode != 0 or not line:
            fails.append(f'standalone[FAST={fast}] rc={r.returncode}: {r.stderr[-400:]}')
        else:
            rc = field(line[0], 'rc')
            pc = field(line[0], 'pc')
            st = field(line[0], 'status')
            if rc != 1 or pc != 0xA70 or st != 2:
                fails.append(f'standalone[FAST={fast}]: expected HLE halt rc=1 '
                             f'pc=0xA70 status=2 (STOPPED_BY_STOP), got: {line[0]}')

    # diagnostics source guards for diff 01 (hang monitor + lwm-stuck + dump).
    rt = Path(TREE) / 'runtime'
    guards = [
        (rt / 'ppu' / 'ppu_sysprx.cpp', ['[LWM-STUCK]', 'waiter-bt', 'ms > 1000']),
        (rt / 'ppu' / 'tests' / 'boot_main.cpp', ['int secs = 12;', '[HANG] note: the FMOD mixer SPU task']),
        (rt / 'spu' / 'spu_channels.c', ['word=0x%08X lr/r0=0x%05X', 'spu_fmod_mixer_exit_note']),
        (rt / 'spu' / 'spu_workload.c', ['WARNING: taskset task ended']),
    ]
    for path, pats in guards:
        txt = path.read_text(errors='replace') if path.exists() else ''
        for pat in pats:
            if pat not in txt:
                fails.append(f'guard: {pat!r} missing in {path}')

    if fails:
        for f in fails:
            print('FAIL:', f)
        raise SystemExit(1)
    print('PASS: verify escape fixed (inner-stop gate + interpreter fence), '
          'periodic re-verify works, diagnostics present')
