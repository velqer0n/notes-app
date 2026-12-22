"""The best still near a moment: sharp, lit, without a subtitle, and of
the very shot asked for. Used by ep_media.py and cut_local.py."""

import subprocess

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
    return (lap - (1000 if letters > LETTERS else 0)
            - (200 if light < 22 else 0)), letters


FPS = 12


LETTERS = 25  # outline pixels of a subtitle, down to a single letter


def same_shot(imgs, k, jump=26.0, alike=0.6):
    """The run of frames around imgs[k] with no cut in it. Looking for a
    better still past a cut used to bring somebody else's picture."""
    import numpy as np
    small = imgs[:, ::6, ::6].astype(np.float64)
    flat = small.reshape(len(small), -1)
    step = np.abs(np.diff(flat, axis=0)).mean(axis=1)
    # Between two dark shots the brightness hardly moves: the pattern does.
    dev = flat - flat.mean(axis=1, keepdims=True)
    norm = np.sqrt((dev ** 2).sum(axis=1)) + 1e-6
    corr = (dev[1:] * dev[:-1]).sum(axis=1) / (norm[1:] * norm[:-1])
    same = (step < jump) & (corr > alike)
    a = b = k
    while a > 0 and same[a - 1]:
        a -= 1
    while b < len(imgs) - 1 and same[b]:
        b += 1
    return a, b


def best_time(src, at, reach=0.5):
    """(time, subtitled): the best still of the very shot asked for, within
    [reach] seconds; a wider look, in the same shot, when all of them carry
    a subtitle."""
    import numpy as np
    a = max(0, at - reach)
    raw = subprocess.run(
        ['ffmpeg', '-nostdin', '-loglevel', 'error', '-ss', f'{a:.3f}',
         '-i', src, '-t', f'{2 * reach}', '-vf', f'fps={FPS},scale={W}:{H}',
         '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'],
        check=True, capture_output=True).stdout
    n = len(raw) // (W * H * 3)
    if not n:
        return at, False
    imgs = np.frombuffer(raw[:n * W * H * 3], np.uint8).reshape(n, H, W, 3)
    lo, hi = same_shot(imgs, min(n - 1, max(0, round((at - a) * FPS))))
    # The very edge of a shot may be blended with the next one.
    if hi - lo >= 4:
        lo, hi = lo + 1, hi - 1
    scored = {i: score(imgs[i].astype(np.float64)) for i in range(lo, hi + 1)}
    subtitled = all(letters > LETTERS for _, letters in scored.values())
    if reach < 6 and subtitled:
        return best_time(src, at, 1.5 if reach < 1.5 else 6)
    # Ties go to the time closest to the one asked for.
    k = max(scored, key=lambda i: (scored[i][0], -abs(a + i / FPS - at)))
    return a + k / FPS, subtitled
