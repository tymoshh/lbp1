#!/usr/bin/env python3
"""Steady-state regression test for the FMOD lift interpreted-step cost (patch 47).

Compiles the patched ps3recomp SPU runtime with the new tools/fmod_steady_test.c
harness and checks that with PS3_FMOD_LIFT=1 an interpreted plugin loop does
no generation bumps and (near) no rejoin lookups once a stale overlapping
plugin instance has been dropped; ns/step is printed relative to the lift-OFF
baseline measured in the same run as an informational metric (absolute timing
is load-dependent and not a pass/fail condition). Before the
patch 47 exact-range invalidation + stale-instance drop the same synthetic
stream (plugins 65/72/79/70/85/86 sizes/bases, stale image 70, stores into its
old executable range) measured ~3 us/step, 1 lookup/step and 109k bumps/400k
steps; this test FAILS there.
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
SRC = HERE / 'fmod_steady_test.c'

if os.name == 'nt':
    print('SKIP: fixture requires a POSIX host compiler')
    raise SystemExit(0)

TREE = os.environ.get('LBP_PS3RECOMP_TREE')
if not TREE:
    cand = ROOT / 'out' / 'patch-check' / 'ps3recomp'
    if cand.exists():
        TREE = str(cand)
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

with tempfile.TemporaryDirectory(prefix='fmod_steady_') as td:
    td = Path(td)
    objs = []
    def compile_one(spec):
        src, out = spec
        r = subprocess.run([CC] + CFLAGS + ['-c', str(src), '-o', str(out)],
                           capture_output=True, text=True)
        return src, out, r
    jobs = []
    for rel in RUNTIME:
        jobs.append((TREE / rel, td / (Path(rel).stem + '.o')))
    jobs.append((SRC, td / 'fmod_steady_test.o'))
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, os.cpu_count() or 2)) as ex:
        for src, out, r in ex.map(compile_one, jobs):
            if r.returncode != 0:
                print(f'FAIL: compile {src}:\n{r.stderr[-1500:]}')
                raise SystemExit(1)
            objs.append(str(out))
    binary = td / 'fmod_steady_test'
    r = subprocess.run([CC] + objs + ['-Wl,--wrap=spu_lifted_lookup', '-pthread',
                                      '-lm', '-o', str(binary)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print('FAIL: link fmod_steady_test:\n' + r.stderr[-1500:])
        raise SystemExit(1)

    def metric(args):
        r = subprocess.run([str(binary)] + args, capture_output=True, text=True,
                           timeout=120)
        line = [l for l in r.stdout.splitlines() if l.startswith('METRIC ')]
        return r, (line[-1] if line else '')

    # Lift OFF baseline (no instances).
    r0, m0 = metric(['0', '0', '0x2A900', '0x2C7B0', '600000'])
    if r0.returncode != 0 or not m0:
        print('FAIL: lift-off baseline run:\n' + r0.stdout[-1000:] + r0.stderr[-500:])
        raise SystemExit(1)
    # Lift ON, stale overlapping image-70 instance, interpreted loop whose PC is
    # inside the stale range and stores into its old executable segment.
    r1, m1 = metric(['1', '1', '0x2A900', '0x2C7B0', '600000'])
    # Lift ON, same stale instance, loop PC outside the instance range.
    r2, m2 = metric(['1', '1', '0x28000', '0x2C7B0', '600000'])
    print('baseline (lift OFF):', m0)
    print('stale in-range  (ON):', m1, 'rc=' + str(r1.returncode))
    print('stale out-range (ON):', m2, 'rc=' + str(r2.returncode))
    if r1.returncode != 0 or r2.returncode != 0:
        print(r1.stdout[-1500:] + r2.stdout[-1500:])
        print('FAIL: steady-state regression assertion failed')
        raise SystemExit(1)
    def field(line, key):
        for tok in line.split():
            if tok.startswith(key + '='):
                return float(tok.split('=', 1)[1])
        return None
    ns0 = field(m0, 'ns_step')
    for tag, line in (('in-range', m1), ('out-range', m2)):
        ns = field(line, 'ns_step'); bumps = field(line, 'bumps'); lookups = field(line, 'lookups')
        if bumps != 0:
            print(f'FAIL: {tag}: {int(bumps)} generation bumps in steady state (want 0)')
            raise SystemExit(1)
        if lookups is None or lookups > 600 + 64:
            print(f'FAIL: {tag}: {lookups} rejoin lookups over 600000 steps (want ~0)')
            raise SystemExit(1)
        # Timing is reported relative to the lift-OFF baseline measured in the
        # same run but is NOT a failure condition: ns/step is wall-clock over a
        # ~3 ms loop and host contention (e.g. 12 CPU hogs) can preempt it
        # arbitrarily. The real semantic regression guards are the zero
        # generation-bump and near-zero rejoin-lookup counters above (the
        # pre-47 behaviour fails those with 163k bumps / 600k lookups).
        if ns0:
            print(f'NOTE: {tag}: {ns:.1f} ns/step vs {ns0:.1f} ns/step lift OFF '
                  f'({ns / max(ns0, 1e-9):.2f}x; informational under load)')
    print('PASS: no steady-state generation bumps/lookups (timing printed relative to lift OFF, informational)')
