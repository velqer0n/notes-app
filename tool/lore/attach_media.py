"""Which notes get the frames and clips cut from the episodes.

    python3 -I tool/lore/attach_media.py tool/lore/bleach MEDIA

Reads DIR/moments.json (tool/lore/moments.py), DIR/aliases.json and the
notes' own json, looks into MEDIA (files/, video/ of tool/lore/ep_media.py)
and writes DIR/media.json, merged into the notes by the pack builder:

  {"ev:<id>" | "ch:<id>" | "te:<id>":
     {"imgs": [frame, ...], "clips": [name, ...], "phases": [...]}}

Only what MEDIA already holds is listed, so the script is run again after
more episodes are cut. A clip is stored once (the videos are large): in its
battle, else its technique, else its first character. Frames go to every
note they show.
"""
import json
import re
import sys
from pathlib import Path

d, media = Path(sys.argv[1]), Path(sys.argv[2])
moments = json.loads((d / 'moments.json').read_text())
alias = json.loads((d / 'aliases.json').read_text())
events = json.loads((d / 'events.json').read_text())
chars = {c['id']: c for c in json.loads((d / 'characters.json').read_text())}
techs = {t['id']: t for t in json.loads((d / 'techniques.json').read_text())}
fights = {e['id']: e for e in events if e['kind'] not in ('Арка', 'Война')}

# Characters whose every moment is kept (all the women: their scenes are
# what the pack is opened for); the rest keep the best few.
# Child-looking characters keep the usual cap.
CHILDLIKE = {'karin', 'yuzu', 'liltotto', 'yachiru', 'ururu', 'mareyo', 'ichika', 'nemuri8'}
ALL = {'orihime'} | {i for i, c in chars.items()
                     if c.get('gender') == 'Женский' and i not in CHILDLIKE}
CAP = 14


def norm(t):
    t = t.lower().replace('ё', 'е').replace('э', 'е').replace('ō', 'о')
    return re.sub(r'[^а-яa-z ]+', ' ', t)


def core(name):
    name = re.sub(r'^(шикай|банкай|фолльштендиг|фольштендиг)\s*:\s*', '',
                  name, flags=re.I)
    return norm(name.split(' (')[0]).split()


# Names said in a moment's text count as marks: «Рычи, Хайнеко!» shows
# Haineko even where the tags missed it. Characters by the given name
# (surnames are shared by families), techniques by the first long word.
SAID_CH = {}
for c in chars.values():
    for n in [c['name']] + (c.get('aliases') or []):
        w = norm(n).split()
        if w and len(w[0]) >= 4:
            SAID_CH.setdefault(w[0], c['id'])
SAID_TE = {}
for t in techs.values():
    w = [x for x in core(t['name']) if len(x) >= 6]
    if w:
        SAID_TE.setdefault(w[0], t['id'])


def said(m, table):
    words = norm(m['what']).split()
    return [table[w] for w in words if w in table]


def who(m):
    out = []
    for w in m['who'] + said(m, SAID_CH):
        # A group tag ("tres_bestias") names each of its members.
        ws = alias['who'].get(w, w)
        for w in ws if isinstance(ws, list) else [ws]:
            if w in chars and w not in out:
                out.append(w)
    return out


def tech(m):
    out = []
    for t in m['tech'] + said(m, SAID_TE):
        if t in alias.get('skip_tech', []):
            continue
        t = alias['tech'].get(t, t)
        if t in techs and t not in out:
            out.append(t)
    return out


def span(e):
    last = e.get('episodes')
    hi = int(re.split(r'[–-]', last)[1]) if last and last[-1].isdigit() \
        else e['ep']
    return e['ep'], hi


def fight(m, people):
    """The battle a moment belongs to: marked, or the one in this episode
    with most of the people seen, from both sides."""
    for f in m['fight']:
        if f in fights:
            return f
    best, score = None, 0
    for id, e in fights.items():
        lo, hi = span(e)
        if not lo <= m['ep'] <= hi:
            continue
        a = len(set(e['s1']) & set(people))
        b = len(set(e['s2']) & set(people))
        if a and b and a + b > score:
            best, score = id, a + b
    return best


def frame_ok(f):
    m = re.match(r'^e(\d\d)@(\d+):(\d+(?:\.\d+)?)$', f)
    return (media / 'files' / f'e{m[1]}_{m[2]}-{m[3]}.jpg').exists()


def clip_ok(c):
    return c and (media / 'video' / f'{c}.mp4').exists()


def title(what):
    t = re.split(r'[:;—]| \(|, «', what)[0].strip(' «»')
    return t if len(t) <= 60 else t[:57].rstrip() + '…'


out = {}


def add(key, imgs=(), clips=()):
    n = out.setdefault(key, {'imgs': [], 'clips': []})
    n['imgs'] += [i for i in imgs if i not in n['imgs']]
    n['clips'] += [c for c in clips if c not in n['clips']]


per_char = {}
for m in sorted(moments, key=lambda m: (m['ep'], m['from'])):
    people = who(m)
    ts = tech(m)
    f = fight(m, people)
    frames = [x for x in m.get('frames', []) if frame_ok(x)]
    clip = m.get('clip') if clip_ok(m.get('clip')) else None
    if clip:
        home = (f'ev:{f}' if f else f'te:{ts[0]}' if ts else
                f'ch:{people[0]}' if people else None)
        if home:
            add(home, clips=[clip])
    if f:
        add(f'ev:{f}', imgs=frames)
        ph = out[f'ev:{f}'].setdefault('phases', [])
        ph.append({'title': title(m['what']),
                   'when': f"серия {m['ep']}, {m['from'][:5]}",
                   'text': m['what'],
                   'media': frames + ([f'clip:{clip}'] if clip
                                      and home == f'ev:{f}' else [])})
    for t in ts:
        add(f'te:{t}', imgs=frames)
    for p in people:
        rank = (0 if 'beauty' in m['marks'] else 1 if 'epic' in m['marks']
                or 'bankai' in m['marks'] else 2)
        per_char.setdefault(p, []).extend((rank, m['ep'], x) for x in frames)

for p, fr in per_char.items():
    keep = fr if p in ALL else sorted(fr)[:CAP]
    keep = sorted(keep, key=lambda x: x[1])
    add(f'ch:{p}', imgs=[x for _, _, x in keep])

# A phase without media and with nothing new to say is noise: one moment
# makes no stages.
for k, n in out.items():
    if len(n.get('phases', [])) < 2:
        n.pop('phases', None)

(d / 'media.json').write_text(
    json.dumps(out, ensure_ascii=False, indent=1) + '\n')
nc = sum(len(n['clips']) for n in out.values())
ni = sum(len(n['imgs']) for n in out.values())
print(f'{len(out)} notes, {nc} clips, {ni} frames')
