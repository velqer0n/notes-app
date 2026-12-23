"""Who is seen on the photos of one episode, written into its marks.

    python3 -I mark.py bleach EP < list

The list has every photo of the episode: "12:14.8=ichigo+ebern", "12:19=" (shows
the technique or the fight, nobody by name) or "12:19-" (not taken). A photo
forgotten or unknown, or an unknown name, stops it and nothing is written.
"""
import json
import re
import sys

d, ep = sys.argv[1], int(sys.argv[2])


def load(n):
    return json.load(open(f'{d}/{n}.json', encoding='utf-8'))


def key(t):
    m, s = t.split(':')
    return f'{int(m):02d}:{float(s):04.1f}'


want = {}
for w in sys.stdin.read().split():
    m = re.fullmatch(r'(\d+:\d\d(?:\.\d)?)(-|=(\S*))', w)
    if not m or key(m[1]) in want:
        sys.exit('not understood or twice: ' + w)
    want[key(m[1])] = None if m[2] == '-' else m[3]

people = {x['id'] for x in load('characters')} | set(load('aliases')['who'])
techs = {x['id'] for x in load('techniques')} | set(
    load('aliases')['tech'])
bad = [i for v in want.values() for i in (v or '').split('+') if i and
       (i[5:] not in techs | {'-'} if i.startswith('tech:') else i not in people)]
if bad:
    sys.exit('unknown: ' + ' '.join(bad))

items = [m for m in load('moments') if m['ep'] == ep]
have = {f[4:] for m in items for f in m.get('frames', [])}
# Marked when written and not cut yet: stays as it is.
now, n = {}, 0
for line in open(f'{d}/moments/e{ep:02d}.tsv', encoding='utf-8'):
    cells = line.rstrip('\n').split('\t')
    if line.startswith('#') or not line.strip() or (
            len(cells) > 2 and 'voice' in cells[2].split()):
        continue
    m, n = items[n], n + 1
    got = re.search(r'\bframe\b((?:\s+\d+:\d\d(?:\.\d)?(?:=\S*)?)*)', cells[2])
    got = got[1].split() if got else []
    if len(got) == len(m.get('frames', [])):
        for f, w in zip(m.get('frames', []), got):
            if '=' in w and f[4:] not in want:
                now[f[4:]] = w.split('=', 1)[1]
if now:
    print('kept:', ' '.join(f'{k}={v}' for k, v in now.items()))
want.update(now)
if have != set(want):
    sys.exit(f'forgotten: {" ".join(sorted(have - set(want)))}\n'
             f'no such: {" ".join(sorted(set(want) - have))}')

path = f'{d}/moments/e{ep:02d}.tsv'
out, i = [], 0
for line in open(path, encoding='utf-8'):
    cells = line.rstrip('\n').split('\t')
    if line.startswith('#') or not line.strip() or (
            len(cells) > 2 and 'voice' in cells[2].split()):
        out.append(line)
        continue
    m, i = items[i], i + 1
    if m.get('frames'):
        got = [f'{f[4:]}={want[f[4:]]}' for f in m['frames']
               if want[f[4:]] is not None]
        cells[2] = re.sub(r'\s*\bframe\b(\s+\d+:\d\d(\.\d)?(=\S*)?)*',
                          ' frame ' + ' '.join(got) if got else '',
                          cells[2]).strip()
    out.append('\t'.join(cells) + '\n')
assert i == len(items)
open(path, 'w', encoding='utf-8').writelines(out)
print(ep, len(want), 'photos,', sum(v is None for v in want.values()), 'dropped')
