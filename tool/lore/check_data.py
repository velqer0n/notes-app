"""Everything that must hold before a pack is built; any line stops it.

    python3 -I tool/lore/check_data.py tool/lore/bleach [MEDIA]

Without MEDIA only the texts and links are checked.
"""
import collections, json, os, re, sys

d = sys.argv[1]
media = sys.argv[2] if len(sys.argv) > 2 else None


def load(n, default=None):
    p = os.path.join(d, n + '.json')
    return json.load(open(p, encoding='utf-8')) if os.path.exists(p) else default


C, T, E, O = (load(n) for n in ('characters', 'techniques', 'events', 'orgs'))
M = load('media', {})
char, tech, org = ({x['id']: x for x in l} for l in (C, T, O))
bad = collections.defaultdict(list)

for l, n in ((C, 'characters'), (T, 'techniques'), (E, 'events'), (O, 'orgs')):
    for i, k in collections.Counter(x['id'] for x in l).items():
        if k > 1:
            bad['one id twice'].append(f'{n} {i}')
seen = {}
for x in C:
    for a in {x['name'], *x.get('aliases', [])}:
        if a in seen and seen[a] != x['id']:
            bad['two cards for one name'].append(f'{a}: {seen[a]}, {x["id"]}')
        seen[a] = x['id']
names = collections.Counter(t['name'] for t in T)
bad['two cards for one technique'] += [n for n, k in names.items() if k > 1]

# Links: nobody is both the teacher and the pupil, the parent and the child.
back = {'mentor': 'student', 'student': 'mentor', 'parent': 'child', 'child': 'parent'}
rel = {(c['id'], r[0], r[1]) for c in C for r in c.get('rel', [])}
for a, t, b in sorted(rel):
    if b not in char:
        bad['link to nobody'].append(f'{a} {t} {b}')
    if t in back and (a, back[t], b) in rel:
        bad['both ways at once'].append(f'{a} {t} {b}')
    if t in back and (b, t, a) in rel:
        bad['both ways at once'].append(f'{a} {t} {b} and back')
for c in C:
    mine = [c['org'][0]] if c.get('org') else []
    for o in mine + [m['org'] for m in c.get('orgs', [])]:
        if o not in org:
            bad['no such organisation'].append(f"{c['id']} {o}")
for o in O:
    inside = [c for c in C if c.get('org') and c['org'][0] == o['id']]
    if re.match(r'sq\d', o['id']) and not any(len(c['org']) > 2 for c in inside):
        bad['squad without a captain'].append(o['id'])
for t in T:
    if not t.get('owner') or any(o not in char for o in t['owner']):
        bad['technique without an owner'].append(t['id'])
for e in E:
    for k in ('s1', 's2'):
        for p in e.get(k, []):
            if p not in char:
                bad['stranger in a battle'].append(f"{e['id']} {p}")
    if set(e.get('s1', [])) & set(e.get('s2', [])):
        bad['on both sides'].append(e['id'])
    there = e.get('s1', []) + e.get('s2', [])
    helped = e.get('help', [])
    for k in ('help', 'notes', 'roles'):
        for p in e.get(k, []):
            if p not in there:
                bad[f'{k} of someone not there'].append(f"{e['id']} {p}")
    up = {x['id'] for x in E if x['id'] == e.get('part_of') and x['kind'] == 'Битва'}
    if e.get('part_of') and not up:
        bad['part of no battle'].append(e['id'])
    if e['kind'] == 'Битва':
        main = [len([p for p in e[k] if p not in helped]) for k in ('s1', 's2')]
        if 0 in main:
            bad['a side of helpers only'].append(e['id'])
        # One against one is by those who carried it; dolls and crowds are
        # nobody's side at all.
        if (e.get('format') == '1×1') != (main == [1, 1]) and not (
                main == [1, 1] and helped):
            bad['format says otherwise'].append(f"{e['id']} {main}")
        if e.get('format') == '1×1' and 'Групповой' in e.get('tags', []):
            bad['format says otherwise'].append(f"{e['id']} tag")
        # In a crowd each has a word on what he did.
        if len(there) > 5:
            for p in there:
                if p not in e.get('notes', {}):
                    bad['crowd, and no word on'].append(f"{e['id']} {p}")
    for t in e.get('tech', []):
        if t not in tech:
            bad['no such technique'].append(f"{e['id']} {t}")
        elif not set(tech[t]['owner']) & set(e.get('s1', []) + e.get('s2', [])):
            bad['technique of someone not there'].append(f"{e['id']} {t}")

# A relation is seen from both cards: a custom one has a word for each side,
# any other note must read the same from either.
ONE = ('дядя', 'тётя', 'племянник', 'племянница', 'бабушка', 'прадед', 'убил')
for c in C:
    for r in c.get('rel') or []:
        if (r[0] == 'custom') != (len(r) == 4) or r[-1] in ONE:
            bad['one-sided relation'].append((c['id'], r[1]))

# Every battle is to be watched, not only read, and rated like the others.
for e in E:
    if e['kind'] == 'Битва' and not (e.get('rating') and e.get('why')
                                     and e.get('outcome')):
        bad['battle without an opinion'].append(e['id'])
shown = {f for m in load('moments', []) if 'clip' in m for f in m['fight']}
groups = load('fight_groups', {})
by_photos = groups.get('photos', {}).get('fights', [])
for e in E:
    if e['kind'] == 'Битва' and e['id'] not in shown and e['id'] not in by_photos:
        bad['battle with no clip'].append(e['id'])
for i in by_photos:
    if not any(i in m['fight'] and m.get('frames') for m in load('moments', [])):
        bad['battle with neither clip nor photo'].append(i)

# Its name spoken by its owner, or a word on why there is none.
ALIAS = load('aliases', {}).get('tech', {})
real = lambda x: ALIAS[x] if isinstance(ALIAS.get(x), list) else [ALIAS.get(x, x)]
said = set()
for v in load('voices', []):
    for t in (y for x in v['tech'] for y in real(x)):
        said.add(t)
        if t not in tech:
            bad['voice of no such technique'].append(f"{v['name']} {t}")
        elif not set(v['who']) & {
                *tech[t]['owner'], *tech[t].get('voice_by', [])}:
            bad["technique in a stranger's voice"].append(f"{v['name']} {t}")
# A technique in a scene its owner is not in is most likely someone else's: the
# god of thunder is Yoruichi's, whatever Soi Fon wears. Common ones and those
# seen without their owner aside.
_WHO = load('aliases', {}).get('who', {})
_SKIP = load('aliases', {}).get('skip_tech', [])
_alone = {'tenchuren', 'medallion'}
for m in load('moments', []):
    here = {
        y
        for w in [*m['who'], *(x for v in m.get('seen', {}).values() for x in v)]
        for y in (
            _WHO[w] if isinstance(_WHO.get(w), list) else [_WHO.get(w, w)]
        )
    }
    names = {
        *m['tech'],
        *(
            x[5:]
            for v in m.get('seen', {}).values()
            for x in v
            if x.startswith('tech:') and x != 'tech:-'
        ),
    } - {*_SKIP}
    for t in (y for x in names for y in real(x)):
        if t not in tech:
            bad['scene of no such technique'].append(f"e{m['ep']} {m['from']} {t}")
        elif t not in _alone and tech[t]['owner'] and not here & {
                *tech[t]['owner'], *tech[t].get('voice_by', [])}:
            bad['technique without its owner'].append(
                f"e{m['ep']} {m['from']} {t}")

for t in T:
    if t['id'] not in said and not t.get('audio') and not t.get('no_voice'):
        bad['technique without a voice or a reason'].append(t['id'])

for l, k in ((C, 'text'), (T, 'text'), (E, 'text')):
    for x in l:
        s = x.get(k) or ''
        if len(s) < 60:
            bad['text too short'].append(x['id'])
        if s.rstrip()[-1:] not in '.!?»…)':
            bad['text cut off'].append(x['id'])

# A clip that names a technique also shows what came of it: it goes on after
# the last word, or the next clip takes over at once.
def _sec(t):
    m, s = t.split(':')
    return int(m) * 60 + float(s)


# Looked at: the episode itself cuts away to another fight there.
_cut_away = {'v42_1848.mp3'}

_clips = [
    (k['ep'], _sec(a), _sec(b))
    for k in json.load(open(f'{d}/clips.json'))
    for a, b in k['cut']
]
for v in json.load(open(f'{d}/voices.json')):
    if not v['tech'] or v['name'] in _cut_away:
        continue
    a, b = _sec(v['from']), _sec(v['to'])
    ends = [y for e, x, y in _clips if e == v['ep'] and x <= b and y >= a]
    if ends and max(ends) - b < 1.4 and not any(
        e == v['ep'] and -0.1 <= x - max(ends) <= 1.5 for e, x, y in _clips
    ):
        bad['clip ends on the name, no result'].append(v['name'])

# A clip that stops a moment before the name is called, or starts right after
# it: fifty of them did. The whole name goes in, or the clip is elsewhere.
for v in json.load(open(f'{d}/voices.json')):
    a, b = _sec(v['cut'][0][0]), _sec(v['cut'][-1][1])
    here = [(x, y) for e, x, y in _clips if e == v['ep']]
    if not any(x <= a + .6 and y >= b - .8 for x, y in here) and any(
        x - 12 < b and y + 12 > a for x, y in here
    ):
        bad['the name is just outside the clip'].append(v['name'])

if media:
    for key, x in M.items():
        for f in x.get('imgs', []):
            g = re.match(r'^e(\d\d)@(\d+):(\d+(?:\.\d+)?)$', f)
            if g and not os.path.exists(f'{media}/files/e{g[1]}_{g[2]}-{g[3]}.jpg'):
                bad['no frame'].append(f'{key} {f}')
        for c in x.get('clips', []):
            if not os.path.exists(f'{media}/video/{c}.mp4'):
                bad['no clip'].append(f'{key} {c}')
    for t in T:
        if not M.get('te:' + t['id'], {}).get('imgs') and not t.get('noimg'):
            bad['technique without a picture'].append(t['id'])
    for c in C:
        if not M.get('ch:' + c['id'], {}).get('imgs') and not c.get('noimg'):
            bad['person without a picture'].append(c['id'])

# A sound that is not among the voices of the episodes is on no disk.
VOICES = {v['name'] for v in load('voices', [])}
for l in (C, T, load('events', [])):
    for x in l:
        for a in x.get('audio') or []:
            if VOICES and a['name'] not in VOICES:
                bad['no such sound'].append(f'{x["id"]} {a["name"]}')

n = 0
for k, l in bad.items():
    if l:
        n += len(l)
        print(f'{k}: {len(l)}\n   ' + ', '.join(map(str, l)))
print('ok' if not n else f'{n} to fix')
sys.exit(1 if n else 0)
