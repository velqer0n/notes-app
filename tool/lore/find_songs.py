"""Where the opening and the ending are, found by sound: two episodes of one
part play the same song, so the long stretch that sounds the same in both
is it.

    python3 -I tool/lore/find_songs.py AUDIO_DIR EP_A EP_B

AUDIO_DIR holds eNN.m4a (ep_media.py with KEEP_AUDIO). Prints each long
stretch the two share: its start and end in both episodes.
"""

import subprocess
import sys

import numpy as np

HOP = 0.25  # seconds a step
RATE = 8000


def bands(path):
    raw = subprocess.run(
        ['ffmpeg', '-nostdin', '-loglevel', 'error', '-i', path, '-ac', '1',
         '-ar', str(RATE), '-f', 's16le', '-'],
        check=True, capture_output=True).stdout
    x = np.frombuffer(raw, np.int16).astype(np.float32)
    n = int(RATE * HOP)
    k = len(x) // n
    frames = x[:k * n].reshape(k, n) * np.hanning(n)
    spec = np.abs(np.fft.rfft(frames, axis=1))[:, 1:]
    # 24 bands spaced like hearing, log energy, each step on its own scale.
    edges = np.unique(np.geomspace(1, spec.shape[1], 25).astype(int))
    b = np.stack([spec[:, a:z].sum(axis=1) for a, z in zip(edges, edges[1:])],
                 axis=1)
    b = np.log1p(b)
    b -= b.mean(axis=1, keepdims=True)
    b /= np.linalg.norm(b, axis=1, keepdims=True) + 1e-6
    return b


def shared(a, b, min_len=40):
    """Long stretches where a and b sound the same: (a0, a1, b0, b1) in s."""
    sim = a @ b.T
    hit = sim > 0.8
    need = int(min_len / HOP)
    out = []
    n, m = hit.shape
    for d in range(-n + 1, m):
        diag = np.diagonal(hit, offset=d)
        # Runs of matches, a few misses allowed inside.
        run, start, miss = 0, 0, 0
        for i, h in enumerate(np.append(diag, [False] * 9)):
            if h:
                if run == 0:
                    start = i
                run = i - start + 1
                miss = 0
            elif run:
                miss += 1
                if miss > 8:
                    if run >= need:
                        ia = start + max(0, -d)
                        ib = start + max(0, d)
                        out.append((ia * HOP, (ia + run) * HOP,
                                    ib * HOP, (ib + run) * HOP))
                    run, miss = 0, 0
    # One per song: the longest of overlapping finds.
    out.sort(key=lambda r: r[1] - r[0], reverse=True)
    keep = []
    for r in out:
        if all(r[1] <= k[0] or r[0] >= k[1] for k in keep):
            keep.append(r)
    return sorted(keep)


def mmss(s):
    return f'{int(s // 60):02d}:{s % 60:04.1f}'


if __name__ == '__main__':
    d, ea, eb = sys.argv[1:4]
    a = bands(f'{d}/e{int(ea):02d}.m4a')
    b = bands(f'{d}/e{int(eb):02d}.m4a')
    for a0, a1, b0, b1 in shared(a, b):
        print(f'e{int(ea):02d} {mmss(a0)}–{mmss(a1)}  '
              f'e{int(eb):02d} {mmss(b0)}–{mmss(b1)}  {a1 - a0:.0f}s')
