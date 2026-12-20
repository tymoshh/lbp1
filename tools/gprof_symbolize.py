#!/usr/bin/env python3
"""Symbolise [GPROF2] SPU PC buckets from an LBP ps3recomp log.

The defaults print only the top 8 sampled PCs per thread (PS3_GPROF_TOP in
docs/PATCH_STACK.md / patch 42).  Raising it to 64 names the scattered PCs but
still prints raw LS addresses; this tool aggregates them by enclosing lifted
function (using the lifted function tables in a gen/spu_gen tree) and reports
the hidden residual share.

Inputs:
  LOG                 errors-*.log containing [GPROF2] lines
  --lifted DIR        lifted output root containing spu_gen/ (or spu_gen itself)
                      with spu_*/spu_recomp.c and fmod/spu_*/spu_recomp.c;
                      optional: without it the tool prints PCs only
  --thread SUBSTR     [GPROF2] th= filter (default: "spu-task img=4")
  --image N           task image id for the static lifted table (default 4 =
                      spu_0003_at_007D8580; inferred from spu_workloads.c when
                      present)
  --top N             max PCs kept per row when parsing (default 64)
  --by pc|func|both   output table(s) (default both)
  --json              machine-readable JSON on stdout instead of text

Plugin tables: tools/lbp_fmod_lift.sh lifts each FMOD plugin at natural ELF
addresses (image id 64 + ELF index).  Runtime bases come from the log's
"[FMODLIFT] ... image N loaded at LS ... (base 0x...)" lines, so plugin PCs
in the mixer thread are resolved to the exact plugin function when the log
contains the registration line.  Overlapping plugin bases are reported with
all candidates; exact function-entry matches rank first.

No game data is read or written: only addresses/names from lifted sources and
the log's statistics.
"""
import argparse
import bisect
import json
import re
import sys
from pathlib import Path

FUNC_RE = re.compile(
    r'\{\s*0x([0-9A-Fa-f]+)u,\s*(\w+),\s*"([^"]+)"\s*\}')
GPROF_RE = re.compile(
    r'^\[GPROF2\]\s+t=(\d+)s\s+th=(.*?)\s+img=(\d+)\s+tid=\S+\s+n=(\d+)\s+'
    r'lr=0x[0-9A-Fa-f]+\s+top=(\S+)')
TOP_RE = re.compile(r'0x([0-9A-Fa-f]+):([0-9.]+)%')
FMOD_LOAD_RE = re.compile(
    r'^\[FMODLIFT\].*image\s+(\d+)\s+loaded at LS 0x[0-9A-Fa-f]+'
    r'\s+\(base 0x([0-9A-Fa-f]+)\)')
WORKLOAD_RE = re.compile(
    r'spu_begin_image\((\d+)\);\s*(spu_\d+_at_[0-9A-Fa-f]+)_spu_recomp_register')
FMOD_ID_BASE = 64


class Table:
    def __init__(self, name, entries):
        self.name = name
        self.entries = sorted(entries, key=lambda e: e[0])
        self.addrs = [e[0] for e in self.entries]

    def lookup(self, addr):
        """Return (entry, offset, exact) for the function containing addr."""
        if not self.entries:
            return None
        i = bisect.bisect_right(self.addrs, addr) - 1
        if i < 0:
            return None
        e = self.entries[i]
        return e, addr - e[0], addr == e[0]


def load_table(path, name):
    src = path.read_text(encoding='utf-8', errors='replace')
    entries = [(int(a, 16), fn, nm) for a, fn, nm in FUNC_RE.findall(src)]
    return Table(name, entries)


def discover_tables(lifted):
    """Build static (image id -> Table) and plugin (image id -> Table) maps."""
    root = Path(lifted)
    if (root / 'spu_gen').is_dir():
        root = root / 'spu_gen'
    static, plugins = {}, {}
    if not root.is_dir():
        return static, plugins
    workloads = root / 'spu_workloads.c'
    id_to_dir = {}
    if workloads.is_file():
        for m in WORKLOAD_RE.finditer(workloads.read_text(errors='replace')):
            id_to_dir[int(m.group(1))] = m.group(2)
    for d in sorted(root.glob('spu_*_at_*')):
        if not d.is_dir():
            continue
        m = re.match(r'spu_(\d+)_at_', d.name)
        if not m:
            continue
        idx = int(m.group(1))
        # spu_workloads.c assign ids explicitly; fallback image_id = idx + 1
        image_id = None
        for iid, dirname in id_to_dir.items():
            if dirname == d.name:
                image_id = iid
                break
        if image_id is None:
            image_id = idx + 1
        src = d / 'spu_recomp.c'
        if src.is_file():
            static[image_id] = load_table(src, d.name)
    fmod_dir = root / 'fmod'
    if fmod_dir.is_dir():
        for d in sorted(fmod_dir.glob('spu_*_at_*')):
            if not d.is_dir():
                continue
            m = re.match(r'spu_(\d+)_at_', d.name)
            if not m:
                continue
            idx = int(m.group(1))
            src = d / 'spu_recomp.c'
            if src.is_file():
                plugins[FMOD_ID_BASE + idx] = load_table(src, d.name)
    return static, plugins


def parse_log(path, thread_substr):
    rows = []
    plugin_bases = {}
    lines = Path(path).read_text(encoding='utf-8', errors='replace').splitlines()
    for line in lines:
        if line.startswith('[FMODLIFT]'):
            m = FMOD_LOAD_RE.search(line)
            if m:
                plugin_bases[int(m.group(1))] = int(m.group(2), 16)
            continue
        if not line.startswith('[GPROF2]'):
            continue
        m = GPROF_RE.match(line)
        if not m:
            continue
        th = m.group(2)
        img = int(m.group(3))
        label = 'th=%s img=%d' % (th, img)
        if thread_substr and thread_substr not in label:
            continue
        n = int(m.group(4))
        pcs = [(int(pc, 16), float(pct)) for pc, pct in TOP_RE.findall(m.group(5))]
        rows.append({'th': th, 'label': label, 'img': img, 'n': n, 'pcs': pcs})
    return rows, plugin_bases


def map_pc(pc, image, static, plugins, plugin_bases):
    """Return list of candidate dicts for a sampled LS pc."""
    cands = []
    # Plugin tables first when the PC maps inside a loaded plugin's natural
    # address range (tables are keyed by natural ELF address).
    for iid, table in sorted(plugins.items()):
        base = plugin_bases.get(iid)
        if base is None:
            continue
        nat = pc - base
        if nat < 0 or nat > 0x40000:
            continue
        hit = table.lookup(nat)
        if not hit:
            continue
        entry, off, exact = hit
        # function table max is not a code-size bound; accept entries within
        # one function-ish window only (natural code stays below 0x8000 here).
        if off > 0x4000:
            continue
        cands.append({
            'kind': 'plugin', 'image': iid, 'table': table.name,
            'func_addr': entry[0], 'func': entry[2], 'offset': off,
            'exact': exact, 'nat': nat, 'base': base,
        })
    if cands:
        # exact entry hits rank first; then smallest offset
        cands.sort(key=lambda c: (not c['exact'], c['offset'], c['image']))
        if any(c['exact'] for c in cands):
            return [c for c in cands if c['exact']]
        return cands[:3]
    table = static.get(image)
    if table:
        hit = table.lookup(pc)
        if hit:
            entry, off, exact = hit
            return [{
                'kind': 'static', 'image': image, 'table': table.name,
                'func_addr': entry[0], 'func': entry[2], 'offset': off,
                'exact': exact, 'nat': pc, 'base': 0,
            }]
    return [{'kind': 'unknown', 'image': image, 'table': None,
             'func_addr': None, 'func': '??', 'offset': 0, 'exact': False,
             'nat': pc, 'base': 0}]


def fmt_cand(c):
    if c['table'] is None:
        return '??'
    return '%s 0x%05X+0x%X %s' % (c['table'], c['func_addr'], c['offset'], c['func'])


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('log')
    ap.add_argument('--lifted', default=None)
    ap.add_argument('--thread', default='spu-task img=4')
    ap.add_argument('--image', type=int, default=4)
    ap.add_argument('--top', type=int, default=64)
    ap.add_argument('--by', choices=('pc', 'func', 'both'), default='both')
    ap.add_argument('--json', action='store_true')
    args = ap.parse_args(argv)

    static, plugins = ({}, {})
    if args.lifted:
        static, plugins = discover_tables(args.lifted)
    rows, plugin_bases = parse_log(args.log, args.thread)
    if not rows:
        print('gprof_symbolize: no matching [GPROF2] rows for thread %r' %
              args.thread, file=sys.stderr)
        return 1
    if args.lifted and not static and not plugins:
        print('gprof_symbolize: no lifted function tables under %s' % args.lifted,
              file=sys.stderr)
        return 1

    pc_stats = {}
    func_stats = {}
    top_sum = 0.0
    for r in rows:
        row_pcs = r['pcs'][:args.top]
        top_sum += sum(p for _, p in row_pcs)
        for pc, pct in row_pcs:
            ps = pc_stats.setdefault(pc, {'sum': 0.0, 'rows': 0, 'max': 0.0})
            ps['sum'] += pct
            ps['rows'] += 1
            ps['max'] = max(ps['max'], pct)
            cands = map_pc(pc, args.image, static, plugins, plugin_bases)
            c = cands[0]
            if c['table'] is None:
                key = ('unknown', args.image, 0, '??')
                disp = '??'
            else:
                key = (c['kind'], c['image'], c['func_addr'], c['func'])
                disp = fmt_cand(c)
                if len(cands) > 1:
                    disp += ' [ambig: ' + '; '.join(fmt_cand(x) for x in cands[1:]) + ']'
            fs = func_stats.setdefault(key, {
                'kind': c['kind'], 'image': c['image'],
                'func_addr': c['func_addr'], 'func': c['func'],
                'display': disp, 'sum': 0.0, 'rows': 0, 'pcs': set()})
            fs['sum'] += pct
            fs['rows'] += 1
            fs['pcs'].add(pc)

    nrows = len(rows)
    residual = 100.0 - top_sum / nrows
    pc_rows = []
    for pc, ps in sorted(pc_stats.items(), key=lambda kv: (-kv[1]['sum'], kv[0])):
        cands = map_pc(pc, args.image, static, plugins, plugin_bases)
        pc_rows.append({
            'pc': '0x%05X' % pc,
            'avg_pct': ps['sum'] / nrows,
            'max_pct': ps['max'],
            'rows': ps['rows'],
            'mapped': fmt_cand(cands[0]) + (
                ' [ambig: ' + '; '.join(fmt_cand(x) for x in cands[1:]) + ']'
                if len(cands) > 1 else ''),
        })
    func_rows = []
    for key, fs in sorted(func_stats.items(), key=lambda kv: (-kv[1]['sum'], kv[0])):
        func_rows.append({
            'kind': fs['kind'], 'image': fs['image'],
            'func_addr': ('0x%05X' % fs['func_addr']) if fs['func_addr'] is not None else None,
            'func': fs['func'], 'display': fs['display'],
            'avg_pct': fs['sum'] / nrows, 'sum_pct': fs['sum'],
            'rows': fs['rows'], 'pcs': len(fs['pcs']),
        })
    out = {
        'thread': args.thread, 'image': args.image, 'rows': nrows,
        'mean_top_sum_pct': top_sum / nrows, 'residual_pct': residual,
        'plugin_bases': {'%d' % k: '0x%05X' % v for k, v in plugin_bases.items()},
        'pcs': pc_rows, 'funcs': func_rows,
    }
    if args.json:
        json.dump(out, sys.stdout, indent=1, sort_keys=True)
        sys.stdout.write('\n')
        return 0
    print('thread=%r rows=%d image=%d mean_top%d_sum=%.1f%% residual=%.1f%%' % (
        args.thread, nrows, args.image, args.top,
        top_sum / nrows, residual))
    if args.by in ('func', 'both'):
        print('%-10s %-8s %s' % ('avg%', 'pcs', 'lifted function (sum% of rows)'))
        for f in func_rows:
            print('%-10.2f %-8d %s  [img=%d sum=%.1f%% rows=%d]' % (
                f['avg_pct'], f['pcs'], f['display'], f['image'],
                f['sum_pct'], f['rows']))
    if args.by in ('pc', 'both'):
        print('%-10s %-10s %s' % ('avg%', 'pc', 'mapping'))
        for p in pc_rows:
            print('%-10.2f %-10s %s  [max=%.1f%% rows=%d]' % (
                p['avg_pct'], p['pc'], p['mapped'], p['max_pct'], p['rows']))
    return 0


if __name__ == '__main__':
    sys.exit(main())
