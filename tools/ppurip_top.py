#!/usr/bin/env python3
"""Add up the [PPURIP] rows of an errors-*.log (PS3_PPU_RIP=1, patch 84).

  python3 -I tools/ppurip_top.py LOG [--thread main] [--from S] [--to S] [--top N]

"run" names the lifted functions that cost time: the thread was in the function
itself, or in runtime/driver code called from it. "wait" names those that had
called into the kernel, mostly to wait. "hostfn" is the runtime code itself
(exe+RVA or DLL). Shares are of all samples in the chosen seconds.
"""
import argparse
import re
from collections import Counter

ROW = re.compile(r'^\[PPURIP\] t=(\d+)s th=(.*?) tid=(\d+) n=(\d+) guest=([\d.]+)% '
                 r'host=([\d.]+)% sys=([\d.]+)% unnamed=([\d.]+)% stop_us=([\d.]+)/([\d.]+) '
                 r'run=(\S+) wait=(\S+) hostfn=(\S+)')


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('log')
    ap.add_argument('--thread', default='main', help='part of the thread name (default: main)')
    ap.add_argument('--from', dest='t0', type=int, default=0, help='first second')
    ap.add_argument('--to', dest='t1', type=int, default=1 << 30, help='last second')
    ap.add_argument('--top', type=int, default=30)
    a = ap.parse_args()
    total = rows = 0
    share, stop_max = Counter(), 0.0
    tabs = {'run': Counter(), 'wait': Counter(), 'hostfn': Counter()}
    with open(a.log, encoding='utf-8', errors='replace') as f:
        for line in f:
            m = ROW.match(line)
            if not m or a.thread not in m[2] or not a.t0 <= int(m[1]) <= a.t1:
                continue
            n = int(m[4])
            rows += 1
            total += n
            for k, g in (('guest', 5), ('host', 6), ('sys', 7), ('unnamed', 8), ('stop', 9)):
                share[k] += n * float(m[g])
            stop_max = max(stop_max, float(m[10]))
            for k, g in (('run', 11), ('wait', 12), ('hostfn', 13)):
                if m[g] == '-':
                    continue
                for item in m[g].split(','):
                    name, _, pct = item.rpartition(':')
                    tabs[k][name] += n * float(pct.rstrip('%'))
    if not total:
        raise SystemExit('no matching [PPURIP] rows (is PS3_PPU_RIP=1 and PS3_HOSTPROF=1?)')
    print('%d rows, %d samples: in lifted code %.1f%%, runtime/driver %.1f%%, kernel %.1f%% '
          '(caller unknown %.1f%%)' % (rows, total, *(share[k] / total for k in
                                       ('guest', 'host', 'sys', 'unnamed'))))
    print('thread stopped per sample: %.1f us average, %.1f us worst'
          % (share['stop'] / total, stop_max))
    for k, tab in tabs.items():
        print('\n%s (%% of all samples)' % k)
        for name, v in tab.most_common(a.top):
            print('  %6.2f%%  %s' % (v / total, name))


if __name__ == '__main__':
    main()
