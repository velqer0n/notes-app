"""Which notes get the frames and clips cut from the episodes.

    python3 -I tool/lore/attach_media.py tool/lore/bleach MEDIA

Reads DIR/moments.json (tool/lore/moments.py), DIR/aliases.json and the
notes' own json, looks into MEDIA (files/, video/ of tool/lore/ep_media.py)
and writes DIR/media.json, merged into the notes by the pack builder:

  {"ev:<id>" | "ch:<id>" | "te:<id>":
     {"imgs": [frame, ...], "clips": [name, ...],
      "audio": [{"name", "title"}, ...], "phases": [...]}}

Only what MEDIA already holds is listed, so the script is run again after
more episodes are cut. Clips and voices stand in the battle, the technique
and with their people alike: the builder keeps one file for all of them. A
frame goes to those seen on it ("seen" of a moment).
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
CLIP_CAP = 12


# Only the tags of a moment say who and what it shows. Names in its text do
# not: «банкай» there once put 52 scenes of other people into the card of
# Kenpachi's bankai, and whoever was merely talked about got the frames.
def who(m):
    return ids(m['who'])


def ids(ws):
    out = []
    for w in ws:
        # A group tag ("tres_bestias") names each of its members.
        ws = alias['who'].get(w, w)
        for w in ws if isinstance(ws, list) else [ws]:
            if w in chars and w not in out:
                out.append(w)
    return out


def tech(m):
    return tids(m['tech'])


def tids(ts):
    out = []
    for t in ts:
        if t in alias.get('skip_tech', []):
            continue
        t = alias['tech'].get(t, t)
        if t in techs and t not in out:
            out.append(t)
    return out


def span(e):
    # "48–49", or a single "26"
    last = re.split(r'[–-]', e.get('episodes') or '')[-1].strip()
    hi = int(last) if last.isdigit() else e['ep']
    return e['ep'], hi


def fight(m, people):
    """The battle a moment belongs to: marked, or the one in this episode
    with most of the people seen, from both sides."""
    for f in m['fight']:
        if f in fights:
            return f
    # Episodes gone through frame by frame say it themselves: a guess there
    # would only bring a clip of somebody else's battle.
    if m['ep'] in CHECKED:
        return None
    best, score = None, 0
    for id, e in fights.items():
        # A battle made of others gets theirs, never a guess of its own.
        if id in WHOLE:
            continue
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
    """The first thought of the line, whole: quotes stay closed, and a name
    alone ("Квилге: ...") says nothing without what he does."""
    deep, cuts = 0, []
    for i, c in enumerate(what):
        deep += (c == '«') - (c == '»')
        if deep > 0:
            continue
        if c == ';' or what[i:i + 3] == ' — ' or what[i:i + 2] == ' (' or (
                what[i:i + 2] in ('. ', '! ', '? ')):
            cuts.append((i + (c in '!?'), 1))
        elif what[i:i + 2] == ': ':
            cuts.append((i, 1 if i >= 24 else 3))
        elif what[i:i + 2] == ', ':
            cuts.append((i, 2))
    whole = [i for i, k in cuts if k == 1] + [len(what)]
    t = what[:whole[0]]
    # Too short: with what comes next; too long: up to a comma.
    for i in whole[1:]:
        if len(t) >= 12 or i > 64:
            break
        t = what[:i]
    if len(t) > 64:
        at = [i for i, k in cuts if 12 <= i <= 64]
        t = what[:at[-1]] if at else t[:61].rsplit(' ', 1)[0].rstrip(',') + '…'
    if t.count('«') > t.count('»'):
        t += '»'
    return t.strip().rstrip(',;:.')


out = {}


def add(key, imgs=(), clips=()):
    n = out.setdefault(key, {'imgs': [], 'clips': []})
    n['imgs'] += [i for i in imgs if i not in n['imgs']]
    n['clips'] += [c for c in clips if c not in n['clips']]


def seen(m, x, people, ts):
    """Who and which techniques a frame of the moment is of."""
    marked = m.get('seen', {}).get(x)
    if marked is None:
        return people, ts
    # "tech:-": a face or a view that shows no technique at all.
    if 'tech:-' in marked:
        ts = []
    own = tids([i[5:] for i in marked if i.startswith('tech:') and i != 'tech:-'])
    return ids([i for i in marked if ':' not in i]), own or ts


CHECKED = {m['ep'] for m in moments if 'seen' in m}
# "part_of" in events.json: a duel inside a big battle. What was cut for the
# duel stands in the big battle too, in its place among the stages.
WHOLE = {e['part_of'] for e in fights.values() if e.get('part_of')}



def at(x):
    a, b = x.split(':')
    return int(a) * 60 + float(b)


# When each battle goes on. A picture of its fighters taken in between belongs
# to it too, though its line speaks of the person alone.
GOES = {}
for m in moments:
    if m['fight'] and 'clip' in m or 'frames' in m and m['fight']:
        for f in m['fight']:
            if f in fights:
                GOES.setdefault((m['ep'], f), []).append((at(m['from']), at(m['to'])))


def amid(m, x, on):
    if m['fight']:
        return []
    t = at(x.split('@')[1])
    return [f for (ep, f), spans in GOES.items()
            if ep == m['ep'] and set(on) & {*fights[f]['s1'], *fights[f]['s2']}
            and any(a <= t <= b for a, b in spans)]


per_char, char_clips = {}, {}
for m in sorted(moments, key=lambda m: (m['ep'], m['from'])):
    people = who(m)
    ts = tech(m)
    f = fight(m, people)
    evs = [f'ev:{x}' for x in (f, f and fights[f].get('part_of')) if x]
    frames = [x for x in m.get('frames', []) if frame_ok(x)]
    clip = m.get('clip') if clip_ok(m.get('clip')) else None
    if clip:
        for key in evs + [f'te:{t}' for t in ts]:
            add(key, clips=[clip])
        for p in people:
            rank = 0 if {'epic', 'bankai', 'beauty'} & set(m['marks']) else 1
            char_clips.setdefault(p, []).append((rank, m['ep'], clip))
    for ev in evs:
        add(ev, imgs=frames)
        ph = out[ev].setdefault('phases', [])
        ph.append({'title': title(m['what']),
                   'when': f"серия {m['ep']}, {m['from'][:5]}",
                   'text': m['what'],
                   'media': frames + ([f'clip:{clip}'] if clip else [])})
    for x in frames:
        on, of = seen(m, x, people, ts)
        for f in amid(m, x, on):
            add(f'ev:{f}', imgs=[x])
        for t in of:
            add(f'te:{t}', imgs=[x])
        rank = (0 if 'beauty' in m['marks'] else 1 if 'epic' in m['marks']
                or 'bankai' in m['marks'] else 2)
        for p in on:
            per_char.setdefault(p, []).append((rank, m['ep'], x))

for p, fr in per_char.items():
    keep = fr if p in ALL else sorted(fr)[:CAP]
    keep = sorted(keep, key=lambda x: x[1])
    add(f'ch:{p}', imgs=[x for _, _, x in keep])

for p, cl in char_clips.items():
    keep = cl if p in ALL else sorted(cl)[:CLIP_CAP]
    add(f'ch:{p}', clips=[c for _, _, c in sorted(keep, key=lambda x: x[1:])])

for x in json.loads((d / 'voices.json').read_text()):
    if not (media / 'audio' / x['name']).exists():
        continue
    keys = [f'ev:{f}' for f in x['fight'] if f in fights]
    keys += [f'te:{t}' for t in tids(x['tech'])]
    keys += [f'ch:{p}' for p in ids(x['who'])]
    for key in keys:
        add(key)
        out[key].setdefault('audio', []).append(
            {'name': x['name'], 'title': x['title']})

# not_theirs.json {"te:iron": ["e15@20:57", ...]}: pictures that came with the
# scene but show another person or nothing of the technique; seen by eye.
wrong = d / 'not_theirs.json'
if wrong.exists():
    for key, xs in json.loads(wrong.read_text()).items():
        if key in out:
            out[key]['imgs'] = [i for i in out[key]['imgs'] if i not in xs]

# covers.json {"ch:yhwach": "e27@19:37", ...}: the picture checked by eye to
# stand first, as the card's face; without it the first in time does. Two of
# them ("e29@14:01.5 e50@15:38.2") are the war and ten years later.
covers = d / 'covers.json'
if covers.exists():
    for key, x in json.loads(covers.read_text()).items():
        xs = [i for i in x.split() if frame_ok(i)]
        if key in out and xs:
            out[key]['imgs'] = xs + [i for i in out[key]['imgs']
                                     if i not in xs]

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
