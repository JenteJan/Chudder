"""Reads a soak run (tool/soak/soak.py): what grew from round to round.

    python tool/soak/analyze.py <run folder> [--skip 2] [--top 40] [--paths]

Prints, for the per-round numbers (memory, GPU, handles, elements, resize
timings ...), the first measured round, the last, the change per round (least
squares) and how often it rose; then the Dart classes whose instance count
grew the most and most steadily. --paths asks the still-running app (the run's
VM service) for the retaining path of a few live instances of each top
grower: who holds them. Writes growth.csv and paths.txt into the run folder.
"""
import argparse
import collections
import csv
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

# Instances of these come and go with any work; their counts say little alone.
NOISE = {'_OneByteString', '_TwoByteString', '_List', '_GrowableList', '_Double', '_Mint', '_Closure',
         '_ImmutableList', '_Uint8List', '_Int32List', '_Float64List', '_Uint32List', '_Map', '_Set',
         '_ExternalOneByteString', '_ByteBuffer', '_Record', 'Closure', 'Context', 'Code', 'Function',
         'ObjectPool', 'TypeArguments', 'ICData', 'Field', 'Class', 'Library', 'Script', 'Instructions',
         'PcDescriptors', 'CodeSourceMap', 'CompressedStackMaps', 'ExceptionHandlers', 'Array', 'WeakArray',
         'UnlinkedCall', 'MegamorphicCache', 'SubtypeTestCache', 'LoadingUnit', 'KernelProgramInfo'}


def slope(xs, ys):
    n = len(xs)
    if n < 2:
        return 0.0
    mx, my = sum(xs) / n, sum(ys) / n
    den = sum((x - mx) ** 2 for x in xs)
    return sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / den if den else 0.0


def rises(ys):
    steps = [b - a for a, b in zip(ys, ys[1:])]
    return sum(1 for d in steps if d > 0) / len(steps) if steps else 0


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def rounds_table(run, skip):
    rows = list(csv.DictReader(open(os.path.join(run, 'rounds.csv'))))
    rows = [r for r in rows if int(r['round']) >= skip]
    out = []
    if not rows:
        return out
    for key in rows[0].keys():
        if key in ('round',):
            continue
        pts = [(int(r['round']), num(r[key])) for r in rows if num(r.get(key)) is not None]
        if len(pts) < 2:
            continue
        xs, ys = zip(*pts)
        out.append({'metric': key, 'first': ys[0], 'last': ys[-1], 'per_round': slope(xs, ys),
                    'rises': rises(ys), 'n': len(ys)})
    return out


def class_growth(run, skip):
    series = collections.defaultdict(dict)
    for r, name, lib, n, b in csv.reader(open(os.path.join(run, 'classes.csv'))):
        r = int(r)
        if r < skip:
            continue
        series[(name, lib)][r] = (int(n), int(b))
    rounds = sorted({r for s in series.values() for r in s})
    out = []
    for (name, lib), s in series.items():
        xs = [r for r in rounds if r in s]
        if len(xs) < 3:
            continue
        ns = [s[r][0] for r in xs]
        bs = [s[r][1] for r in xs]
        out.append({'class': name, 'lib': lib, 'first': ns[0], 'last': ns[-1], 'per_round': slope(xs, ns),
                    'bytes_first': bs[0], 'bytes_last': bs[-1], 'bytes_per_round': slope(xs, bs),
                    'rises': rises(ns), 'n': len(xs)})
    out.sort(key=lambda c: -c['per_round'])
    return out


def describe(element):
    value = element.get('value') or {}
    cls = (value.get('class') or {}).get('name') or value.get('type') or value.get('kind')
    where = ''
    if 'parentField' in element:
        f = element['parentField']
        where = '.' + (f.get('name') if isinstance(f, dict) else str(f))
    elif 'parentListIndex' in element:
        where = f"[{element['parentListIndex']}]"
    elif 'parentMapKey' in element:
        key = element['parentMapKey']
        where = '[key ' + ((key.get('class') or {}).get('name') or key.get('valueAsString') or '?') + ']'
    extra = value.get('valueAsString')
    return f"{cls}{where}" + (f" ({extra[:40]})" if extra else '')


def retaining_paths(run, growers, per_class=2):
    from soak import Vm, main_isolate, allocation_profile
    uri = open(os.path.join(run, 'bench.json.vmservice')).read().strip()
    vm = Vm(uri)
    iso = main_isolate(vm)
    _, classes = allocation_profile(vm, iso)
    ids = {(c['class'], c['lib']): c['class_id'] for c in classes}
    lines = []
    for g in growers:
        cid = ids.get((g['class'], g['lib']))
        if not cid:
            continue
        lines.append(f"== {g['class']} ({g['lib']}): {g['first']} -> {g['last']} instances, "
                     f"{g['per_round']:+.1f}/round")
        try:
            inst = vm.call('getInstances', isolateId=iso, objectId=cid, limit=50)
        except RuntimeError as e:
            lines.append(f'   getInstances failed: {e}')
            continue
        refs = inst.get('instances', [])
        # The newest are the likeliest leaked ones; the oldest are often
        # the app's own long-lived ones. One of each end.
        picks = refs[-per_class:] + refs[:1] if len(refs) > per_class else refs
        seen = set()
        for ref in picks:
            if ref['id'] in seen:
                continue
            seen.add(ref['id'])
            try:
                path = vm.call('getRetainingPath', isolateId=iso, targetId=ref['id'], limit=60)
            except RuntimeError as e:
                lines.append(f'   path failed: {e}')
                continue
            chain = ' <- '.join(describe(e) for e in path.get('elements', []))
            lines.append(f"   [{path.get('gcRootType')}] {chain}")
    return lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('run')
    ap.add_argument('--skip', type=int, default=2, help='warm-up rounds left out')
    ap.add_argument('--top', type=int, default=40)
    ap.add_argument('--paths', action='store_true')
    ap.add_argument('--path-classes', type=int, default=15)
    args = ap.parse_args()

    print('== per round (first measured round -> last, least-squares change per round, share of rounds it rose)')
    for m in rounds_table(args.run, args.skip):
        print(f"{m['metric']:<28} {m['first']:>10.1f} -> {m['last']:>10.1f}  {m['per_round']:+9.2f}/round  rose {m['rises']:.0%}")

    growth = class_growth(args.run, args.skip)
    with open(os.path.join(args.run, 'growth.csv'), 'w', newline='') as f:
        w = csv.DictWriter(f, list(growth[0].keys()) if growth else ['class'])
        w.writeheader()
        w.writerows(growth)
    print(f'\n== top {args.top} Dart classes by instances gained per round')
    for g in growth[:args.top]:
        print(f"{g['class']:<44} {g['first']:>8} -> {g['last']:>8}  {g['per_round']:+8.1f}/round  "
              f"{(g['bytes_last'] - g['bytes_first']) / 2**10:+9.0f} KB  rose {g['rises']:.0%}  {g['lib'][:60]}")
    if args.paths:
        growers = [g for g in growth if g['class'] not in NOISE and g['per_round'] > 0.5 and g['rises'] >= 0.5]
        lines = retaining_paths(args.run, growers[:args.path_classes])
        open(os.path.join(args.run, 'paths.txt'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
        print('\n== retaining paths')
        print('\n'.join(lines))


if __name__ == '__main__':
    main()
