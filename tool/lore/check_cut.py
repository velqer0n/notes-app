"""Looks at what cut_local.py made: sheets for the eye, numbers for the rest.

    python check_cut.py OUT SHEETS [e26]

Sheets: every photo with its time; of every clip the first three frames,
six from inside and the last three (a piece of a neighbour shot shows).
Printed: black or frozen stretches, silence, uneven loudness, sound cut
short at the very end, clips not of the asked height or codec.
"""

import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

out, sheets = sys.argv[1:3]
only = sys.argv[3] if len(sys.argv) > 3 else ''
QUIET = 0x08004000 if os.name == 'nt' else 0
FONT = ('C\\:/Windows/Fonts/arial.ttf' if os.name == 'nt'
        else '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')


def ff(args, tool='ffmpeg'):
    r = subprocess.run([tool, *args], stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, creationflags=QUIET)
    return (r.stdout + r.stderr).decode('utf-8', 'replace')


def listed(sub, ext):
    d = os.path.join(out, sub)
    return [os.path.join(d, f) for f in sorted(os.listdir(d))
            if f.endswith(ext) and '.part' not in f and only in f]


def fresh(dst, srcs):
    return os.path.exists(dst) and os.path.getmtime(dst) >= max(
        os.path.getmtime(s) for s in srcs)


def name(p):
    return os.path.splitext(os.path.basename(p))[0]


def label(p):
    return (f"drawtext=fontfile='{FONT}':text='{name(p)}':x=6:y=6:"
            'fontsize=20:fontcolor=white:box=1:boxcolor=black@0.7')


def photos(batch):
    dst = os.path.join(sheets, f'photos_{name(batch[0])}.jpg')
    if fresh(dst, batch):
        return
    args, f = [], ''
    for i, p in enumerate(batch):
        args += ['-i', p]
        f += f'[{i}:v]scale=480:270,setsar=1,{label(p)}[v{i}];'
    f += ''.join(f'[v{i}]' for i in range(len(batch)))
    f += f'concat=n={len(batch)}:v=1,tile=4x5'
    e = ff(['-nostdin', '-y', '-v', 'error', *args, '-filter_complex', f,
            '-frames:v', '1', '-q:v', '4', dst])
    if e.strip():
        print(name(batch[0]), e[-300:])


def alike(pics):
    """Pairs of nearly the same picture among the neighbours in time."""
    import numpy as np
    w, h = 48, 27

    def small(p):
        raw = subprocess.run(
            ['ffmpeg', '-nostdin', '-v', 'error', '-i', p, '-vf',
             f'crop=iw:ih*0.8:0:0,scale={w}:{h}', '-f', 'rawvideo', '-pix_fmt',
             'rgb24', '-'], stdout=subprocess.PIPE, creationflags=QUIET).stdout
        return np.frombuffer(raw, np.uint8).astype(float)

    with ThreadPoolExecutor(3) as pool:
        x = np.array(list(pool.map(small, pics)))
    for i, a in enumerate(x):
        if a.mean() < 6 or a.std() < 4:
            print('EMPTY', name(pics[i]))
        d = np.abs(x[i + 1:] - a).mean(axis=1)
        for k in np.nonzero(d < 7)[0]:
            print('SAME', name(pics[i]), name(pics[i + 1 + k]), f'{d[k]:.1f}')


def media(p):
    video = p.endswith('.mp4')
    probe = ff(['-v', 'error', '-show_entries',
                'stream=codec_name,height,nb_frames:format=duration', '-of',
                'default=nw=1', p], 'ffprobe')
    long = re.search(r'duration=([\d.]+)', probe)
    if not long:
        return f'{name(p)} BROKEN'
    long = float(long[1])
    a = ['-nostdin', '-hide_banner', '-i', p, '-af',
         'silencedetect=n=-45dB:d=1.2,ebur128=peak=true']
    a += (['-vf', 'scale=320:-2,blackdetect=d=0.4:pix_th=0.08,'
           'freezedetect=n=0.001:d=3'] if video else ['-vn'])
    s = ff([*a, '-f', 'null', '-'])
    loud = re.findall(r'I:\s+(-?[\d.]+) LUFS', s)
    # The last tenth against the whole: a word is cut if it is still loud.
    tail = ff(['-nostdin', '-hide_banner', '-ss', f'{max(0, long - .35):.3f}',
               '-i', p, '-t', '0.25', '-vn', '-af', 'volumedetect', '-f',
               'null', '-'])
    end = re.search(r'mean_volume: (-?[\d.]+)', tail)
    notes = []
    for a, b in re.findall(r'silence_start: (-?[\d.]+)[\s\S]*?silence_duration: ([\d.]+)', s):
        notes.append(f'silent {float(a):.1f}+{float(b):.1f}')
    for a, b in re.findall(r'black_start:([\d.]+) black_end:([\d.]+)', s):
        notes.append(f'black {float(a):.1f}-{float(b):.1f}')
    for a in re.findall(r'freeze_start: ([\d.]+)', s):
        notes.append(f'still {float(a):.1f}')
    h = re.search(r'height=(\d+)', probe)
    line = (f'{name(p)} {long:.1f}s {h[1] + "p " if h else ""}'
            f'{loud[-1] if loud else "?"} LUFS, end {end[1] if end else "?"} dB; '
            + ', '.join(notes))
    if video:
        dst = os.path.join(sheets, f'clip_{name(p)}.jpg')
        n = int(re.search(r'nb_frames=(\d+)', probe)[1])
        if not fresh(dst, [p]):
            pick = [0, 1, 2] + [round(n * k / 7) for k in range(1, 7)] + [
                n - 3, n - 2, n - 1]
            sel = '+'.join(f'eq(n,{k})' for k in pick)
            ff(['-nostdin', '-y', '-v', 'error', '-i', p, '-vf',
                f"select='{sel}',scale=480:270,setsar=1,{label(p)},tile=3x4",
                '-frames:v', '1', '-q:v', '4', dst])
    return line


os.makedirs(sheets, exist_ok=True)
pics = listed('files', '.jpg')
with ThreadPoolExecutor(3) as pool:
    list(pool.map(photos, [pics[i:i + 20] for i in range(0, len(pics), 20)]))
    if pics:
        alike(pics)
    for line in pool.map(media, listed('video', '.mp4') + listed('audio', '.mp3')):
        print(line)
