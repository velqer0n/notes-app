"""Frames and clips for the notes, from the episode marks.

    python3 -I tool/lore/moments.py tool/lore/bleach SCAN

Reads DIR/moments/eNN.tsv (time, tags, what) and writes
  DIR/clips.json    clips with sound for tool/lore/ep_media.py
  DIR/voices.json   lines marked "voice": a technique's name or a phrase in
                    its owner's voice, cut as sound
  DIR/moments.json  every marked moment with its frames and clip, for the
                    notes (who and which fight or technique it belongs to)

A clip is the whole marked scene, or exactly "cut 12:02-12:31" when the
description says so.  A frame without a time is put in the middle
of the longest shot without a subtitle (SCAN/eNN: shots.tsv, subs.tsv
from tool/lore/scan_episode.py).

"frame 07:44=ichibe+yhwach 07:46=" names who is seen on a frame: only they
get it ("=" alone: nobody, it shows the technique or the fight). With
"07:44=ichibe+tech:ichimonji" it goes to that technique alone. A frame
without "=" belongs to everybody the line is about.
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
         'beauty', 'full', 'voice'}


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


def tidy(text):
    """The words for the note, without my own remarks on the times."""
    def bracket(m):
        b = m.group(1)
        if not re.search(r'\bsub\b|суба|\d\d:\d\d|\bкадр|\?$|флешбек|надпис', b):
            return m.group(0)
        b = re.sub(r'\bsub\b( «[^»]*»)?|(\d\d:\d\d(-\d\d:\d\d)?,? ?)+'
                   r'( ?без суба)?|без суба|кадр|надписи|исп\. надпись', '', b)
        b = b.strip(' ;,?-')
        return f' ({b})' if len(b) > 3 else ''
    text = re.sub(r' ?\(([^()]*)\)', bracket, text)
    text = re.sub(r',? ?\b\d\d:\d\d(-\d\d:\d\d)?( без суба)?', '', text)
    text = re.sub(r'\s+([;,.:!?])', r'\1', re.sub(r'\s+', ' ', text))
    text = re.sub(r'^(БОЙ|БАНКАЙ|ВОЗВРАЩЕНИЕ ИЧИГО)\b',
                  lambda m: m.group(1).capitalize().replace('ичиго', 'Ичиго'),
                  text).strip(' ;,—+')
    return text[:1].upper() + text[1:]


def short(text, n=110):
    if len(text) <= n:
        return text
    t = text[:n].rsplit(' ', 1)[0].rstrip(' ,;:—«')
    return t + '…' + ('»' if t.count('«') > t.count('»') else '')


def on_sheet(ep, t):
    """The time of the very picture that was marked. A sheet names the second
    its picture is in, and the picture is taken 0.4 s into a shot: "08:49" may
    be 08:49.8, when at 08:49.0 somebody else is still on."""
    if t != int(t):
        return t
    for s in shots(ep):
        if int(s + 0.4) == t:
            return round(s + 0.4, 1)
    return t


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


moments, clips, voices = [], [], []
# Fights the user wants in 1080p; the rest is 720p.
FULL = {f for g in json.load(open(f'{d}/fight_groups.json')).values()
        if isinstance(g, dict) and g.get('height') == 1080 for f in g['fights']}
_spoken = {}


def spoken(ep):
    """The subtitle lines of an episode, without what was misread from the
    picture: a line of real words, long enough to have been said."""
    if ep not in _spoken:
        r = []
        for l in open(f'{scan}/e{ep:02d}/subs.tsv'):
            f, t, say = (l.rstrip('\n').split('\t') + ['', ''])[:3]
            words = re.findall(r'[А-Яа-яЁё]{3,}', say)
            if words and sum(map(len, words)) > .6 * len(say.replace(' ', '')):
                r.append((sec(f), sec(t)))
        _spoken[ep] = r
    return _spoken[ep]


def whole_lines(ep, x, y):
    """The clip x-y with its ends moved off a line being said: to the nearer
    end of the line, and rather a little more than a word lost."""
    for a, b in spoken(ep):
        if a + .2 < x < b - .3 and b - a < 9:
            x = a - .15 if x - a <= b - x else b + .1
            break
    for a, b in spoken(ep):
        if a + .3 < y < b - .1 and b - a < 9:
            y = b + .15 if b - y <= max(2.5, y - a) else a - .1
            break
    return x, y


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
        asked, seen = [], {}
        if 'frame' in words:
            for w in words[words.index('frame') + 1:]:
                w, eq, ids = w.partition('=')
                if not re.fullmatch(TIME, w):
                    break
                at = on_sheet(ep, sec(w))
                asked.append(at)
                if eq:
                    seen[f'e{ep:02d}@{mmss(at)}'] = [
                        i for i in ids.split('+') if i]
        # A clip is often one piece of a longer scene: "called {...}" is its own
        # title, so that it never promises a line that is not in it.
        named = re.search(r' called \{([^{}]+)\}', what)
        if named:
            what = what.replace(named.group(0), '')
        text = ' '.join(w for w in re.sub(rf'\b(cut|also) {TIME}-{TIME}', '', what).split()
                        if w not in MARKS
                        and not re.fullmatch(TIME + r'(=\S*)?', w)).replace('(sub)', '').strip()
        text = tidy(re.sub(r' also\b', '', text))
        tag = tags.split()
        # "clip" one column too early was once left out without a word, and
        # five bankai stayed without their clips.
        lost = [w for w in tag if w in MARKS - {'bankai', 'shikai'}
                or re.match(TIME, w) or w == 'cut']
        lost += re.findall(r'\((?:clip|epic|frame|beauty)\b[^)]*\)', what)
        if lost:
            sys.exit(f'{path}: {when} has {lost} among the tags')
        item = {
            'ep': ep, 'from': mmss(a), 'to': mmss(b), 'what': text,
            'fight': [t[6:] for t in tag if t.startswith('fight:')],
            'tech': [t[5:] for t in tag if t.startswith('tech:')],
            'who': [t for t in tag if ':' not in t],
            'marks': sorted(marks), 'sub': '(sub)' in what,
        }
        if 'voice' in marks:
            # "also A-B" pieces: a word and, much later, the name itself.
            also = re.findall(rf'\balso ({TIME})-({TIME})', what)
            voices.append({
                'name': f'v{ep:02d}_{int(a // 60):02d}{int(a % 60):02d}.mp3',
                'title': text, 'ep': ep, 'from': mmss(a), 'to': mmss(b),
                'cut': [[mmss(sec(x)), mmss(sec(y))] for x, y in also]
                or [[mmss(a), mmss(b)]],
                'fight': item['fight'], 'tech': item['tech'],
                'who': item['who']})
            continue
        if seen:
            item['seen'] = seen
        if 'frame' in marks:
            times = asked or [free_frame(ep, a, b)]
            item['frames'] = [f'e{ep:02d}@{mmss(t)}' for t in times]
        if 'clip' in marks:
            name = f'e{ep:02d}_{int(a // 60):02d}{int(a % 60):02d}'
            # "cut 12:02-12:31" says where the clip starts and ends; without it
            # the whole marked scene is taken: a clip never stops halfway.
            own = re.search(rf'\bcut ({TIME})-({TIME})', what)
            x, y = (sec(own.group(1)), sec(own.group(2))) if own else (a, b)
            x, y = whole_lines(ep, x, y)
            spec = {'name': name, 'title': named.group(1) if named else short(text),
                    'ep': ep, 'cut': [[mmss(x), mmss(y)]]}
            if FULL & set(item['fight']):
                spec['height'] = 1080
            clips.append(spec)
            item['clip'] = name
        moments.append(item)

json.dump(clips, open(f'{d}/clips.json', 'w'), ensure_ascii=False, indent=1)
json.dump(voices, open(f'{d}/voices.json', 'w'), ensure_ascii=False, indent=1)
json.dump(moments, open(f'{d}/moments.json', 'w'), ensure_ascii=False, indent=1)
print(len(moments), 'moments,', len(clips), 'clips,',
      sum(len(m.get('frames', [])) for m in moments), 'frames,',
      round(sum(sec(c['cut'][0][1]) - sec(c['cut'][0][0]) for c in clips) / 60),
      'minutes of clips,', len(voices), 'voices')
