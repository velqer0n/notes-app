"""Frames and clips for the notes, from the episode marks.

    python3 -I tool/lore/moments.py tool/lore/bleach SCAN

Reads DIR/moments/eNN.tsv (time, tags, what) and writes
  DIR/clips.json    clips with sound for tool/lore/ep_media.py
  DIR/moments.json  every marked moment with its frames and clip, for the
                    notes (who and which fight or technique it belongs to)

A clip is the moment itself, not the whole marked stretch: a time inside
the description ("12:02-12:11", "07:45") or the frames asked for point at
it; without one, ep_media.py takes the loudest 20 s of the stretch (the
shout of a bankai, the blow). A frame without a time is put in the middle
of the longest shot without a subtitle (SCAN/eNN: shots.tsv, subs.tsv
from tool/lore/scan_episode.py).
"""

import glob
import json
import os
import re
import sys

d, scan = sys.argv[1:3]
TIME = r'\d{1,2}:\d\d(?:\.\d)?'
SPAN = re.compile(rf'({TIME})(?:-({TIME}))?')
MARKS = {'clip', 'frame', 'epic', 'bankai', 'shikai', 'vollstandig',
         'beauty', 'full'}
LONGEST = 25  # a clip never runs longer than this, in seconds
AUTO = 20  # the loudest stretch taken when nothing points at the moment


def sec(t):
    m, s = t.split(':')
    return int(m) * 60 + float(s)


def mmss(x):
    return f'{int(x // 60):02d}:{x % 60:04.1f}'


def shots(ep):
    p = f'{scan}/e{ep:02d}/shots.tsv'
    return [float(x) for x in open(p).read().split()] if os.path.exists(p) else []


def subs(ep):
    p = f'{scan}/e{ep:02d}/subs.tsv'
    rows = []
    if os.path.exists(p):
        for line in open(p):
            a, b, _ = line.rstrip('\n').split('\t', 2)
            rows.append((sec(a) - 0.3, sec(b) + 0.8))
    return rows


def free_frame(ep, a, b):
    """The middle of the longest stretch in [a, b] with no cut and no
    subtitle: a still, clean picture."""
    cuts = sorted({a, b, *[s for s in shots(ep) if a < s < b]})
    best, at = 0, (a + b) / 2
    taken = subs(ep)
    for x, y in zip(cuts, cuts[1:]):
        # Split the shot further by the subtitles over it.
        free = [(x + 0.4, y - 0.4)]
        for p, q in taken:
            free = [part for f, g in free
                    for part in ((f, min(g, p)), (max(f, q), g)) if part[1] - part[0] > 0.3]
        for f, g in free:
            if g - f > best:
                best, at = g - f, (f + g) / 2
    return round(at, 1)


moments, clips = [], []
for path in sorted(glob.glob(f'{d}/moments/e*.tsv')):
    ep = int(re.search(r'e(\d+)\.tsv', path).group(1))
    for line in open(path):
        if line.startswith('#') or not line.strip():
            continue
        when, tags, what = (line.rstrip('\n').split('\t') + ['', ''])[:3]
        m = SPAN.fullmatch(when.strip())
        a = sec(m.group(1))
        b = sec(m.group(2)) if m.group(2) else a + 4
        words = what.split()
        marks = {w for w in words if w in MARKS}
        # "frame 12:01 12:11": the frames asked for.
        asked = []
        if 'frame' in words:
            for w in words[words.index('frame') + 1:]:
                if re.fullmatch(TIME, w):
                    asked.append(sec(w))
                else:
                    break
        # Times written inside the description point at the moment itself.
        inner = [(sec(x), sec(y) if y else None)
                 for x, y in SPAN.findall(what)]
        inner = [(x, y) for x, y in inner if a - 1 <= x <= b + 1]
        text = ' '.join(w for w in words if w not in MARKS
                        and not re.fullmatch(TIME, w)).replace('(sub)', '').strip()
        text = re.sub(r'\s+', ' ', text)
        tag = tags.split()
        item = {
            'ep': ep, 'from': mmss(a), 'to': mmss(b), 'what': text,
            'fight': [t[6:] for t in tag if t.startswith('fight:')],
            'tech': [t[5:] for t in tag if t.startswith('tech:')],
            'who': [t for t in tag if ':' not in t],
            'marks': sorted(marks), 'sub': '(sub)' in what,
        }
        if 'frame' in marks:
            times = asked or [free_frame(ep, a, b)]
            item['frames'] = [f'e{ep:02d}@{mmss(t)}' for t in times]
        if 'clip' in marks:
            name = f'e{ep:02d}_{int(a // 60):02d}{int(a % 60):02d}'
            spans = [(x, y) for x, y in inner if y]
            points = asked or [x for x, y in inner if not y]
            if spans:
                x, y = spans[0][0], spans[-1][1]
                cut = [max(a, x - 1.5), min(b, y + 1.5)]
            elif points:
                cut = [max(a, points[0] - 6), min(b, points[-1] + 8)]
            elif b - a <= LONGEST:
                cut = [a, b]
            else:
                cut = None
            spec = {'name': name, 'title': text[:80], 'ep': ep}
            if cut:
                if cut[1] - cut[0] > LONGEST:
                    cut[1] = cut[0] + LONGEST
                spec['cut'] = [[mmss(cut[0]), mmss(cut[1])]]
            else:
                spec['auto'] = [mmss(a), mmss(b)]
                spec['len'] = AUTO
            clips.append(spec)
            item['clip'] = name
        moments.append(item)

json.dump(clips, open(f'{d}/clips.json', 'w'), ensure_ascii=False, indent=1)
json.dump(moments, open(f'{d}/moments.json', 'w'), ensure_ascii=False, indent=1)
print(len(moments), 'moments,', len(clips), 'clips,',
      sum(len(m.get('frames', [])) for m in moments), 'frames,',
      sum(1 for c in clips if 'auto' in c), 'clips by loudness')
