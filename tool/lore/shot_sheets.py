"""Contact sheets of episodes: one frame per shot, its time under it, so a
person (or Claude) can find characters the wiki's screenshots miss.

    python -X utf8 shot_sheets.py 35 36 37

Episodes are looked up like match_wiki.py does (Drive, then the laptop's
own copies). Sheets go to shots/eNN_K.jpg next to this script, 8 x 6 frames
each; shots/log.txt says what was done.
"""
import os
import re
import subprocess
import sys
import time

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HOME = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HOME, 'shots')
os.makedirs(OUT, exist_ok=True)
W, H = 256, 144
FPS = 2
COLS, ROWS = 8, 6
CUT = 14.0  # mean grey difference that counts as a new shot


def log(*a):
    with open(os.path.join(OUT, 'log.txt'), 'a', encoding='utf-8') as f:
        f.write(time.strftime('%H:%M ') + ' '.join(str(x) for x in a) + '\n')


eps = {}
for root in [r'G:\Мой диск', r'H:\Мой диск', r'I:\Мой диск', r'J:\Мой диск']:
    for r, ds, fs in os.walk(root):
        if 'нарезка' in r:
            continue
        for n in fs:
            h = re.match(r'(\d+)', n)
            if n.lower().endswith('.mp4') and h:
                eps.setdefault(int(h[1]), os.path.join(r, n))
for n in os.listdir(HOME):
    h = re.match(r'(\d+)\D*\.mp4$', n)
    if h:
        eps[int(h[1])] = os.path.join(HOME, n)

try:
    font = ImageFont.truetype('arial.ttf', 18)
except OSError:
    font = ImageFont.load_default()

for ep in [int(a) for a in sys.argv[1:]]:
    src = eps.get(ep)
    if not src:
        log('episode', ep, 'not found')
        continue
    t0 = time.time()
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', src, '-vf',
                          f'fps={FPS},scale={W}:{H}:flags=area', '-f', 'rawvideo',
                          '-pix_fmt', 'rgb24', '-'], capture_output=True, check=True).stdout
    fr = np.frombuffer(raw, np.uint8).reshape(-1, H, W, 3)
    grey = fr.mean(axis=3)
    keep, last = [], None
    for i in range(len(fr)):
        if last is None or np.abs(grey[i] - grey[last]).mean() > CUT:
            keep.append(i)
            last = i
    per = COLS * ROWS
    for k in range(0, len(keep), per):
        sheet = Image.new('RGB', (COLS * W, ROWS * (H + 22)), 'black')
        d = ImageDraw.Draw(sheet)
        for j, i in enumerate(keep[k:k + per]):
            x, y = j % COLS * W, j // COLS * (H + 22)
            sheet.paste(Image.fromarray(fr[i]), (x, y))
            s = i / FPS
            d.text((x + 4, y + H + 1), '%02d:%04.1f' % (s // 60, s % 60), fill='yellow', font=font)
        sheet.save(os.path.join(OUT, 'e%02d_%d.jpg' % (ep, k // per + 1)), quality=88)
    log('episode', ep, len(keep), 'shots,', (len(keep) + per - 1) // per, 'sheets in',
        int(time.time() - t0), 's')
log('done')
