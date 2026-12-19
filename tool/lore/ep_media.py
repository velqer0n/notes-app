"""Frames, clips and sounds cut from the episodes themselves (1080p).

    python3 -I tool/lore/ep_media.py tool/lore/bleach OUT EPS.json SCAN

EPS.json: [{ep, id}] — Google Drive ids of the episodes; each episode
that something is cut from is downloaded once, cut and deleted.
SCAN: tool/lore/scan_episode.py's output (eNN/subs.tsv), to list what is
cut from a moment with burned-in subtitles (DIR/subtitled.md).

What the lore JSON asks for:
  "imgs": ["e07@12:31.5", …]    a frame        -> OUT/files/e07_12-31.5.jpg
  clips.json [{name, title, ep, cut: [["12:01", "12:40"], …]}]
                                 a clip with sound -> OUT/video/<name>.mp4;
                                 several cuts are joined (a fight without
                                 the talk)
  sounds.json {name, ep, from, to}
                                 a line or a technique's name
                                                    -> OUT/audio/<name>
"""

import json
import os
import re
import subprocess
import sys
import urllib.request

d, out, eps_file, scan = sys.argv[1:5]
UA = {'User-Agent': 'notes-lore-builder/1.0'}
FRAME = re.compile(r'^e(\d\d)@(\d+):(\d+(?:\.\d+)?)$')


def sec(t):
    """'12:31.5' -> 751.5"""
    m, s = str(t).split(':')
    return int(m) * 60 + float(s)


def frame_name(i):
    m = FRAME.match(i)
    return f'e{m.group(1)}_{m.group(2)}-{m.group(3)}.jpg'


def load(name):
    p = f'{d}/{name}.json'
    return json.load(open(p)) if os.path.exists(p) else []


# ------------------------------------------------------------ what is needed
need = {}  # ep -> list of jobs


def job(ep, kind, **kw):
    need.setdefault(int(ep), []).append(dict(kind=kind, **kw))


def walk(x):
    if isinstance(x, dict):
        for v in x.values():
            walk(v)
    elif isinstance(x, list):
        for v in x:
            walk(v)
    elif isinstance(x, str) and FRAME.match(x):
        m = FRAME.match(x)
        job(m.group(1), 'frame', at=sec(f'{m.group(2)}:{m.group(3)}'),
            dst=f'{out}/files/{frame_name(x)}', what=x)


for f in ['orgs', 'characters', 'techniques', 'events', 'moments']:
    walk(load(f))
for c in load('clips'):
    # "auto": [from, to] with "len": no time points at the moment, so the
    # loudest "len" seconds of that stretch are taken (the shout, the blow).
    job(c['ep'], 'clip',
        cut=[(sec(a), sec(b)) for a, b in c.get('cut', [])],
        auto=[sec(x) for x in c['auto']] if 'auto' in c else None,
        len=c.get('len', 20),
        dst=f'{out}/video/{c["name"]}.mp4', what=c['name'])
for s in load('sounds'):
    if 'ep' in s:
        job(s['ep'], 'sound', cut=[(sec(s['from']), sec(s['to']))],
            dst=f'{out}/audio/{s["name"]}', what=s['name'])

for sub in ['files', 'video', 'audio', 'src']:
    os.makedirs(f'{out}/{sub}', exist_ok=True)


# ------------------------------------------------------------ cutting
def run(args):
    subprocess.run(['ffmpeg', '-nostdin', '-y', '-loglevel', 'error', *args],
                   check=True)


W, H = 480, 270


def score(img):
    """How good a still is: sharp and lit, and above all without a
    burned-in subtitle (white letters with a dark outline at the bottom)."""
    import numpy as np
    g = img.mean(axis=2)
    band = g[int(H * 0.78):int(H * 0.97)]
    white = band > 215
    dark = band < 70
    # White next to dark, a pixel or two apart: the outline of letters.
    edge = (white[:, 2:] & dark[:, :-2]) | (white[:, :-2] & dark[:, 2:])
    letters = int(edge.sum())
    lap = np.abs(4 * g[1:-1, 1:-1] - g[:-2, 1:-1] - g[2:, 1:-1]
                 - g[1:-1, :-2] - g[1:-1, 2:]).mean()
    light = g.mean()
    return (lap - (1000 if letters > 60 else 0)
            - (200 if light < 22 else 0)), letters


def best_time(src, at, reach=1.5):
    """The best still within [reach] seconds of the asked time; when all of
    them carry a subtitle, a wider look."""
    import numpy as np
    a = max(0, at - reach)
    raw = subprocess.run(
        ['ffmpeg', '-nostdin', '-loglevel', 'error', '-ss', f'{a:.3f}',
         '-i', src, '-t', f'{2 * reach}', '-vf', f'fps=6,scale={W}:{H}',
         '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'],
        check=True, capture_output=True).stdout
    n = len(raw) // (W * H * 3)
    if not n:
        return at
    imgs = np.frombuffer(raw[:n * W * H * 3], np.uint8).reshape(n, H, W, 3)
    scored = [score(i.astype(np.float64)) for i in imgs]
    scores = [x for x, _ in scored]
    if reach < 4 and all(letters > 60 for _, letters in scored):
        return best_time(src, at, 4)
    # Ties go to the time closest to the one asked for.
    k = max(range(n), key=lambda i: (scores[i], -abs(a + i / 6 - at)))
    return a + k / 6 + 1 / 12


def frame(src, j):
    raw = j['dst'] + '.png'
    at = best_time(src, j['at'])
    run(['-ss', f'{at:.3f}', '-i', src, '-frames:v', '1', raw])
    subprocess.run(['convert', raw, '-quality', '92', j['dst']], check=True)
    os.remove(raw)


def loudest(src, a, b, n):
    """Start of the loudest n seconds between a and b."""
    import numpy as np
    raw = subprocess.run(
        ['ffmpeg', '-nostdin', '-loglevel', 'error', '-ss', f'{a:.3f}',
         '-i', src, '-t', f'{b - a:.3f}', '-vn', '-ac', '1', '-ar', '8000',
         '-f', 's16le', '-'], check=True, capture_output=True).stdout
    x = np.frombuffer(raw, dtype=np.int16).astype(np.float64)
    step = 2000  # a quarter of a second
    k = len(x) // step
    if k * step / 8000 <= n:
        return a
    rms = np.sqrt((x[:k * step].reshape(k, step) ** 2).mean(axis=1))
    w = int(n * 4)
    sums = np.convolve(rms, np.ones(w), 'valid')
    return a + int(sums.argmax()) / 4


def clip(src, j):
    if j.get('auto'):
        a, b = j['auto']
        n = min(j['len'], b - a)
        start = loudest(src, a, b, n)
        j['cut'] = [(start, start + n)]
    parts = []
    for k, (a, b) in enumerate(j['cut']):
        part = f'{j["dst"]}.{k}.mp4'
        # Re-encoded, so a cut starts on the asked frame, not a keyframe.
        run(['-ss', f'{a:.3f}', '-i', src, '-t', f'{b - a:.3f}',
             '-map', '0:v:0', '-map', '0:a:0',
             '-c:v', 'libx264', '-preset', 'medium', '-crf', '21',
             '-tune', 'animation', '-pix_fmt', 'yuv420p',
             '-c:a', 'aac', '-b:a', '160k', '-ar', '48000', part])
        parts.append(part)
    if len(parts) == 1:
        os.replace(parts[0], j['dst'])
    else:
        lst = j['dst'] + '.txt'
        open(lst, 'w').write(''.join(f"file '{p}'\n" for p in parts))
        run(['-f', 'concat', '-safe', '0', '-i', lst, '-c', 'copy', j['dst']])
        os.remove(lst)
        for p in parts:
            os.remove(p)
    run(['-i', j['dst'], '-c', 'copy', '-movflags', '+faststart',
         j['dst'] + '.fs.mp4'])
    os.replace(j['dst'] + '.fs.mp4', j['dst'])


def sound(src, j):
    a, b = j['cut'][0]
    run(['-ss', f'{a:.3f}', '-i', src, '-t', f'{b - a:.3f}', '-vn',
         '-af', 'loudnorm=I=-16:TP=-1.5', '-ar', '44100', '-ac', '2',
         '-c:a', 'libmp3lame', '-b:a', '192k', j['dst']])


ids = {int(e['ep']): e['id'] for e in json.load(open(eps_file))}


def episode(ep):
    src = f'{out}/src/e{ep:02d}.mp4'
    if os.path.exists(src) and os.path.getsize(src) > 100_000_000:
        return src
    url = ('https://drive.usercontent.google.com/download?id='
           f'{ids[ep]}&export=download&confirm=t')
    # Drive sometimes ends a big download early: check the file plays to
    # its end and fetch it again if not.
    for attempt in range(5):
        subprocess.run(['curl', '-sS', '-L', '-C', '-', '--retry', '5',
                        '-A', UA['User-Agent'], '-o', src + '.part', url])
        head = open(src + '.part', 'rb').read(200) if os.path.exists(
            src + '.part') else b''
        if head.lstrip().startswith(b'<'):
            # A page instead of the video: Drive's daily limit for this
            # file ("Quota exceeded"). Left for another day.
            os.remove(src + '.part')
            return None
        ok = subprocess.run(
            ['ffprobe', '-v', 'error', '-show_entries', 'format=duration',
             '-of', 'csv=p=0', src + '.part'],
            capture_output=True, text=True).stdout.strip()
        if ok:
            os.replace(src + '.part', src)
            return src
    raise RuntimeError(f'e{ep:02d}: download broken')


# The sound of every episode is kept (small): openings, endings and lines
# are found and cut from it later without fetching the video again.
AUD = os.environ.get('KEEP_AUDIO')
if AUD:
    os.makedirs(AUD, exist_ok=True)

done = 0
for ep in sorted((set(need) | (set(ids) if AUD else set())) & set(ids)):
    todo = [j for j in need.get(ep, []) if not os.path.exists(j['dst'])]
    aud = f'{AUD}/e{ep:02d}.m4a' if AUD else None
    if not todo and (not aud or os.path.exists(aud)):
        continue
    src = episode(ep)
    if src is None:
        print(f'e{ep:02d}: Drive limit, later', flush=True)
        continue
    if aud and not os.path.exists(aud):
        run(['-i', src, '-vn', '-map', '0:a:0', '-c:a', 'copy', aud])
    for j in todo:
        {'frame': frame, 'clip': clip, 'sound': sound}[j['kind']](src, j)
        done += 1
    if os.environ.get('KEEP_EPISODES') != '1':
        os.remove(src)
    print(f'e{ep:02d}: {len(todo)}', flush=True)
print('cut', done)


# ------------------------------------------------------------ subtitled
def subs(ep):
    p = f'{scan}/e{ep:02d}/subs.tsv'
    if not os.path.exists(p):
        return []
    rows = []
    for line in open(p):
        a, b, t = line.rstrip('\n').split('\t', 2)
        rows.append((sec(a), sec(b) + 0.5, t))
    return rows


report = ['# Кадры и клипы с вшитыми субтитрами',
          '',
          'Серии с русскими хардсабами; эти куски потом заменить из версии без',
          'субтитров. Собирается tool/lore/ep_media.py по тексту субтитров',
          '(распознан с кадра, может быть с ошибками).',
          '']
for ep in sorted(need):
    rows = subs(ep)
    lines = []
    for j in need[ep]:
        spans = j.get('cut') or ([j['auto']] if j.get('auto')
                                 else [(j['at'], j['at'])] if 'at' in j
                                 else [])
        hit = [t for a, b, t in rows
               if any(a <= y and x <= b for x, y in spans)]
        if hit:
            when = ', '.join(f'{int(x // 60):02d}:{x % 60:04.1f}'
                             + (f'–{int(y // 60):02d}:{y % 60:04.1f}' if y != x else '')
                             for x, y in spans)
            what = j['what']
            lines.append(f'- {when} · {j["kind"]} `{what}` · «{hit[0][:60]}»'
                         + (f' и ещё {len(hit) - 1}' if len(hit) > 1 else ''))
    if lines:
        report += [f'## Серия {ep}', ''] + lines + ['']
open(f'{d}/subtitled.md', 'w').write('\n'.join(report))
