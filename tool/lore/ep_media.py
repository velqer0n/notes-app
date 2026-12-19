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


for f in ['orgs', 'characters', 'techniques', 'events']:
    walk(load(f))
for c in load('clips'):
    job(c['ep'], 'clip', cut=[(sec(a), sec(b)) for a, b in c['cut']],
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


def frame(src, j):
    raw = j['dst'] + '.png'
    run(['-ss', f'{j["at"]:.3f}', '-i', src, '-frames:v', '1', raw])
    subprocess.run(['convert', raw, '-quality', '92', j['dst']], check=True)
    os.remove(raw)


def clip(src, j):
    parts = []
    for k, (a, b) in enumerate(j['cut']):
        part = f'{j["dst"]}.{k}.mp4'
        # Re-encoded, so a cut starts on the asked frame, not a keyframe.
        run(['-ss', f'{a:.3f}', '-i', src, '-t', f'{b - a:.3f}',
             '-map', '0:v:0', '-map', '0:a:0',
             '-c:v', 'libx264', '-preset', 'slow', '-crf', '21',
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
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=120) as r, open(src + '.part', 'wb') as f:
        while True:
            b = r.read(1 << 22)
            if not b:
                break
            f.write(b)
    os.replace(src + '.part', src)
    return src


done = 0
for ep in sorted(need):
    todo = [j for j in need[ep] if not os.path.exists(j['dst'])]
    if not todo:
        continue
    src = episode(ep)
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
        spans = j.get('cut') or [(j['at'], j['at'])]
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
