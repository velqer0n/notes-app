"""Shortens the marked clips to the lengths the user agreed to.

    python3 -I tool/lore/trim_clips.py tool/lore/bleach SCAN [--write]

fight_groups.json says how long a fight may be on video. A long scene keeps
its best stretch: the spoken name of a technique with what comes of it, the
frames marked as photos, quick cutting (blows) rather than talk. A clip starts
and ends at a change of picture and never inside a spoken line. Only adds
"cut A-B" to the marks or takes "clip" away; what already has a "cut" set by
hand, and the episodes in KEEP, stay as they are.
"""

import glob
import json
import os
import re
import sys

d, scan = sys.argv[1:3]
write = '--write' in sys.argv
KEEP = {26, 49}  # cut by hand
TIME = r'\d+:\d+(?:\.\d+)?'
MIN = {'main_1080': 330, 'main_720': 330, 'strong': 120, 'usual': 50,
       'photos': 0}
OWN = {'ichigo_yhwach_final': 500, 'ichibe_yhwach': 440, 'e25': 380,
       'yhwach_seireitei': 500, 'rukia_asnodt': 250, 'hitsugaya_gerard': 240,
       'kenpachi_gerard': 200, 'kenpachi_gremmy': 300, 'e19': 300,
       'ichigo_yhwach_palace': 270}
SCENE = 14  # a scene outside fights
TECH = 13  # a technique seen nowhere else


def sec(t):
    m, s = str(t).split(':')
    return int(m) * 60 + float(s)


def mmss(x):
    return f'{int(x // 60):02d}:{x % 60:04.1f}'


groups = json.load(open(f'{d}/fight_groups.json'))
group = {f: k for k, v in groups.items() if isinstance(v, dict)
         for f in v.get('fights', [])}
whole = set(groups['whole']) | set(groups['whole_scenes'])

rows, voices = [], {}
for path in sorted(glob.glob(f'{d}/moments/e*.tsv')):
    ep = int(re.search(r'e(\d+)\.tsv', path)[1])
    for n, line in enumerate(open(path).read().split('\n')):
        if line.startswith('#') or not line.strip():
            continue
        when, tags, what = (line.split('\t') + ['', ''])[:3]
        a, _, b = when.partition('-')
        words = what.split()
        r = {'path': path, 'n': n, 'ep': ep, 'a': sec(a),
             'b': sec(b) if b else sec(a) + 4, 'what': what,
             'fight': re.findall(r'fight:(\S+)', tags),
             'tech': re.findall(r'tech:(\S+)', tags),
             'marks': set(words) & {'epic', 'bankai', 'shikai', 'beauty',
                                    'vollstandig', 'resurreccion'}}
        if 'voice' in words:
            also = [(sec(x), sec(y)) for x, y in
                    re.findall(rf'\balso ({TIME})-({TIME})', what)]
            voices.setdefault(ep, []).extend(also or [(r['a'], r['b'])])
        elif 'clip' in words:
            own = re.search(rf'\bcut ({TIME})-({TIME})', what)
            r['own'] = bool(own)
            if own:
                r['a'], r['b'] = sec(own[1]), sec(own[2])
            r['photos'] = [sec(t) for t in re.findall(rf'(?<= )({TIME})=', what)]
            rows.append(r)


def shots(ep):
    p = f'{scan}/e{ep:02d}/shots.tsv'
    return [float(x) for x in open(p).read().split()]


def lines(ep):
    p = f'{scan}/e{ep:02d}/subs.tsv'
    if not os.path.exists(p):
        return []
    return [(sec(x[0]), sec(x[1]) + 0.6) for x in
            (l.rstrip('\n').split('\t', 2) for l in open(p))
            if len(re.findall('[а-яё]', x[2])) > 3]


def best(r, want):
    a, b, ep = r['a'], r['b'], r['ep']
    if b - a <= want * 1.15 and not r['taken']:
        return a, b
    cuts = [s for s in shots(ep) if a < s < b]
    said = lines(ep)
    names = [(x, y) for x, y in voices.get(ep, []) if x >= a - 1 and y <= b + 1]
    edges = [a] + [s for s in cuts if not any(p < s < q for p, q in said)] + [b]
    top, res = -1e9, (a, b)
    for i, x in enumerate(edges):
        for y in edges[i + 1:]:
            n = y - x
            if n < min(want * .6, 8) or n > want * 1.35:
                continue
            blows = sum(x <= s < y for s in cuts)
            talk = sum(max(0, min(q, y) - max(p, x)) for p, q in said)
            # The same seconds are not shown twice.
            twice = sum(max(0, min(q, y) - max(p, x)) for p, q in r['taken'])
            v = (6 * sum(x <= p - .5 and q + 2 <= y for p, q in names)
                 - 4 * sum(p < x < q or p < y < q for p, q in names)
                 + 1.2 * sum(x <= p < y for p in r['photos'])
                 + .35 * blows - .12 * talk - 1.5 * twice - .12 * abs(n - want)
                 + 1.5 * ((y - a) / (b - a)))
            if v > top:
                top, res = v, (x, y)
    return res


# A short scene marked inside a longer one is a clip of its own.
for r in rows:
    r['taken'] = [(x['a'], x['b']) for x in rows if x is not r
                  and x['ep'] == r['ep'] and x['b'] - x['a'] < r['b'] - r['a']
                  and min(x['b'], r['b']) - max(x['a'], r['a']) > 1.5]
edits = {}
seen_tech = {}
for r in rows:
    for t in r['tech']:
        seen_tech[t] = seen_tech.get(t, 0) + 1


def set_clip(r, span):
    r['new'] = span
    if r['ep'] in KEEP or r['own']:
        return
    s = edits.setdefault(r['path'], open(r['path']).read().split('\n'))
    line = s[r['n']]
    if span is None:
        # Not on video, so at least a photo of it.
        line = re.sub(r' clip\b', '' if re.search(r' frame\b', line)
                      else ' frame', line, count=1)
        for t in r['tech']:
            seen_tech[t] -= 1
    elif span != (r['a'], r['b']):
        line = re.sub(r' clip\b',
                      f' clip cut {mmss(span[0])}-{mmss(span[1])}', line,
                      count=1)
    s[r['n']] = line


def weight(r):
    n = sum(x >= r['a'] - 1 and y <= r['b'] + 1 for x, y in voices.get(r['ep'], []))
    end = r is by_fight[r['fight'][0]][-1]
    return 1 + 1.0 * end + 2.0 * (r['ep'] == 36 and int(r['a']) == 888) + .5 * len(r['marks'] - {'beauty'}) + .5 * n + .2 * len(r['tech'])


def rare(r):
    return any(seen_tech[t] == 1 for t in r['tech'])


by_fight = {}
for r in rows:
    by_fight.setdefault(r['fight'][0] if r['fight'] else '', []).append(r)
for f, rs in by_fight.items():
    if f in whole:
        for r in rs:
            set_clip(r, (r['a'], r['b']))
        continue
    if not f:
        for r in rs:
            good = r['marks'] or r['tech'] or rare(r)
            set_clip(r, best(r, SCENE) if good else None)
        continue
    g = group[f]
    budget = OWN.get(f, MIN[g])
    if not budget:
        for r in rs:
            set_clip(r, best(r, TECH) if rare(r) else None)
        continue
    fixed = [r for r in rs if r['ep'] in KEEP or r['own']]
    for r in fixed:
        set_clip(r, (r['a'], r['b']))
        budget -= r['b'] - r['a']
    free = sorted((r for r in rs if r not in fixed), key=weight, reverse=True)
    # Fewer clips worth watching rather than many scraps.
    least = {'usual': 14, 'strong': 18}.get(g, 22)
    keep = []
    for r in free:
        if (len(keep) + 1) * least <= max(budget, least) or rare(r):
            keep.append(r)
        else:
            set_clip(r, None)
    left, todo = budget, sorted(keep, key=lambda r: (r['b'] - r['a']) / weight(r))
    for i, r in enumerate(todo):
        share = left * weight(r) / sum(weight(x) for x in todo[i:])
        span = best(r, max(least, share))
        set_clip(r, span)
        left -= span[1] - span[0]

tot = {}
for f, rs in by_fight.items():
    n = sum(r['new'][1] - r['new'][0] for r in rs if r['new'])
    g = group.get(f, 'whole' if f in whole else 'scenes')
    tot[g] = tot.get(g, 0) + n
    print(g, f or '-', f'{n / 60:.1f} min,', sum(1 for r in rs if r['new']),
          'of', len(rs))
print({k: round(v / 60, 1) for k, v in tot.items()}, round(sum(tot.values()) / 60, 1))
if '--list' in sys.argv:
    for r in rows:
        t = r['new']
        print(f"e{r['ep']:02d} {mmss(r['a'])}-{mmss(r['b'])} ->",
              f'{mmss(t[0])}-{mmss(t[1])} {t[1] - t[0]:.0f}s' if t else 'photos',
              '|', (r['fight'] or ['-'])[0], '|', re.sub(r' (\(sub\)|frame) .*', '', r['what'])[:110])
if write:
    for p, s in edits.items():
        open(p, 'w').write('\n'.join(s))
