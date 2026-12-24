"""Finds clips with one picture too many and sets them aside, to be cut anew.

    python leaks.py DIR [--look]

The log of a part says from when to when each clip was cut, so how many
pictures it must have is known exactly. One with more ends with a picture of
the next scene. It goes to DIR/stale; --look only names them.
"""
import glob
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

FPS = 24000 / 1001
QUIET = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
d, look = sys.argv[1], '--look' in sys.argv


def pictures(p):
    r = subprocess.run(['ffprobe', '-v', 'error', '-select_streams', 'v:0',
                        '-show_entries', 'stream=nb_frames', '-of',
                        'default=nw=1:nk=1', p], stdout=subprocess.PIPE,
                       creationflags=QUIET)
    return int(r.stdout.strip() or 0)


jobs = []
for log in sorted(glob.glob(f'{d}/clips_*/log.txt')):
    cut = {}
    with open(log, encoding='utf-8') as f:
        for line in f:
            m = re.match(r'ok (video/\S+\.mp4) ((?:[\d.]+-[\d.]+ )+)', line)
            if m:
                cut[m[1]] = [[float(t) for t in x.split('-')]
                             for x in m[2].split()]
    for name, parts in cut.items():
        p = f'{os.path.dirname(log)}/{name}'
        if os.path.exists(p):
            jobs.append((p, sum(round((b - a) * FPS) for a, b in parts)))

with ThreadPoolExecutor(4) as pool:
    have = list(pool.map(pictures, [p for p, _ in jobs]))
bad = 0
for (p, want), n in zip(jobs, have):
    if n == want:
        continue
    bad += 1
    print(os.path.basename(p), 'has', n, 'instead of', want, flush=True)
    if not look:
        os.makedirs(f'{d}/stale', exist_ok=True)
        os.replace(p, f'{d}/stale/{time.time():.0f}_{os.path.basename(p)}')
print(len(jobs), 'clips,', bad, 'to cut anew')
