"""How the women of the episodes speak: height, spread, speed, pauses, press.

    python manner.py            the episodes, to manner.tsv and manner/*.wav
    python manner.py FILE ...   any other sound, the same measures
"""
import os
import subprocess
import sys
import wave

here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(here, 'pylib'), here]
import numpy as np

SR = 16000
# who, how, episode, from, to: only lines the subtitles and pictures give to her
LINES = '''unohana calm 6 5:38 6:06
unohana calm 8 0:42 1:00
unohana calm 8 1:06 1:22
unohana calm 8 13:52 14:10
unohana fight 9 19:11 19:22.5
unohana fight 9 19:40.5 19:47
unohana fight 9 20:07 20:10.5
unohana fight 9 20:24 20:32
unohana fight 10 3:31.5 4:12
unohana fight 10 4:23 5:24
unohana fight 10 5:39 6:53
senjumaru before 24 9:20 9:30.5
senjumaru before 24 9:54 10:18
senjumaru before 24 10:21 10:51
senjumaru before 25 13:24 13:31
senjumaru before 26 5:15 5:30
senjumaru bankai 26 12:42 13:10
senjumaru bankai 26 13:39 14:19.5
senjumaru bankai 26 14:23 14:58.5
senjumaru bankai 26 15:05 16:20
senjumaru uryu 27 10:57 11:12
senjumaru uryu 27 11:39 11:59
senjumaru uryu 27 12:25 12:33
bambietta mock 4 8:40 8:50
bambietta mock 16 17:53 18:00
bambietta mock 17 7:38 7:48
bambietta angry 16 16:54 17:26
bambietta angry 16 17:29 17:48
bambietta angry 17 2:57 3:09.5
bambietta proud 16 21:01 21:35
bambietta pleads 17 15:38 15:55
bambietta pleads 17 16:04.5 16:09
candice angry 21 5:38 5:55.5
candice angry 21 9:42 9:57.5
candice angry 21 10:08 10:21
yoruichi talk 22 10:13 10:28
rangiku tease 15 10:30 10:47
rangiku tease 15 11:09 11:36
'''


def sec(s):
    m, x = s.split(':')
    return int(m) * 60 + float(x)


def sound(src, a=None, d=None):
    """The middle of the stereo picture: speech stands there, music is wide."""
    cut = [] if a is None else ['-ss', f'{a}', '-t', f'{d}']
    raw = subprocess.run(['ffmpeg', '-v', 'error', *cut, '-i', src, '-ac', '2',
                          '-ar', str(SR), '-f', 'f32le', '-'],
                         stdout=subprocess.PIPE).stdout
    x = np.frombuffer(raw, np.float32).reshape(-1, 2)
    if len(x) < SR // 2:
        return np.zeros(0)
    n, hop = 1024, 256
    w = np.hanning(n + 1)[:n]
    pad = np.concatenate([np.zeros((n, 2)), x, np.zeros((n, 2))])
    out, norm = np.zeros(len(pad)), np.zeros(len(pad))
    for i in range(0, len(pad) - n, hop):
        l, r = np.fft.rfft(pad[i:i+n].T * w)
        m, s = (l + r) / 2, (l - r) / 2
        g = np.clip(1 - 1.6 * abs(s) / (abs(m) + 1e-9), .05, 1)
        out[i:i+n] += np.fft.irfft(m * g) * w
        norm[i:i+n] += w * w
    return (out / np.maximum(norm, 1e-3))[n:-n]


def frames(x):
    n, hop, out = 640, 160, []
    win = np.hanning(n)
    fr = np.fft.rfftfreq(2048, 1 / SR)
    for i in range(0, len(x) - n, hop):
        f = (x[i:i+n] - x[i:i+n].mean()) * win
        P = abs(np.fft.rfft(f, 2048)) ** 2
        a = np.fft.irfft(P)[:n]
        e = P[(fr > 150) & (fr < 4000)].sum() ** .5 + 1e-9
        tilt = 10 * np.log10((P[(fr > 1000) & (fr < 4000)].sum() + 1e-12) /
                             (P[(fr > 100) & (fr < 1000)].sum() + 1e-12))
        a = a / (a[0] + 1e-12) / (1 - np.arange(n) / n * .9)
        lo, hi = SR // 550, SR // 140
        k = lo + int(np.argmax(a[lo:hi]))
        # The first strong peak, or an octave below is taken.
        for q in (k // 3, k // 2):
            if q >= lo and a[max(lo, q-2):q+3].max() > .85 * a[k]:
                k = max(lo, q-2) + int(np.argmax(a[max(lo, q-2):q+3]))
                break
        out.append((SR / k, a[k], e, tilt))
    return np.array(out)


def measure(x):
    p = frames(x)
    db = 20 * np.log10(p[:, 2])
    top = np.percentile(db, 95)
    v = (p[:, 1] > .6) & (db > top - 24)
    if v.sum() < 25:
        return None
    f0 = p[v, 0]
    st = 12 * np.log2(f0 / np.median(f0))
    ok = abs(st) < 12
    # Pieces of speech: what is louder than the rest, short holes closed.
    on = db > top - 20
    idx = np.where(on)[0]
    runs = []
    for i in idx:
        if runs and i - runs[-1][1] <= 18:
            runs[-1][1] = i
        else:
            runs.append([i, i])
    runs = [r for r in runs if r[1] - r[0] >= 20]
    gaps = [(b[0] - a[1]) / 100 for a, b in zip(runs, runs[1:])]
    talk = sum(r[1] - r[0] for r in runs) / 100
    # Vowels: tops of the smoothed loudness at least 90 ms apart.
    sm = np.convolve(db, np.ones(5) / 5, 'same')
    tops, last = 0, -9
    for i in range(2, len(sm) - 2):
        if on[i] and v[i] and sm[i] == sm[max(0, i-4):i+5].max() and i - last > 8 \
                and sm[i] - sm[max(0, i-8):i+9].min() > 1.5:
            tops, last = tops + 1, i
    ends, starts = [], []
    for a, b in runs:
        q = [i for i in range(a, b + 1) if v[i]]
        if len(q) < 24:
            continue
        g = 12 * np.log2(p[q, 0])
        mid = np.median(g)
        ends.append(np.median(g[-8:]) - mid)
        starts.append(np.median(g[:8]) - mid)
    d = np.abs(np.diff(p[:, 0]))[v[1:] & v[:-1]]
    d = d[d < 40]
    m = lambda z: float(np.median(z)) if len(z) else float('nan')
    return dict(f0=m(f0), span=np.percentile(st[ok], 95) - np.percentile(st[ok], 5),
                move=float(d.mean() * 100), rate=tops / max(talk, .1),
                gap=m(gaps), gaps=len(gaps) / (len(x) / SR) * 60,
                start=m(starts), end=m(ends),
                swing=np.percentile(db[v], 90) - np.percentile(db[v], 20),
                clean=m(p[v, 1]), press=m(p[v, 3]), voice=v.sum() / 100)


def line(name, r):
    if not r:
        return name + '\tno voice'
    return name + '\t' + '\t'.join(f'{k} {v:.2f}' if k == 'clean' else
                                   f'{k} {v:.1f}' for k, v in r.items())


def main():
    if len(sys.argv) > 1:
        for f in sys.argv[1:]:
            print(line(os.path.basename(f), measure(sound(f))), flush=True)
        return
    d = os.path.join(here, 'manner')
    os.makedirs(d, exist_ok=True)
    whole = {}
    with open(os.path.join(here, 'manner.tsv'), 'w', encoding='utf-8',
              buffering=1) as out:
        for l in LINES.split('\n'):
            if not l:
                continue
            who, how, ep, a, b = l.split()
            src = os.path.join(here, '..', 'pack_img', 'audio', f'e{int(ep):02d}.m4a')
            x = sound(src, sec(a), sec(b) - sec(a))
            name = f'{who} {how} e{int(ep):02d} {a}'
            out.write((line(name, measure(x)) if len(x) else name + '\tno sound') + '\n')
            if len(x):
                whole.setdefault((who, how), []).append(x)
        for (who, how), xs in whole.items():
            x = np.concatenate(xs)
            out.write(line(f'ALL {who} {how}', measure(x)) + '\n')
            with wave.open(os.path.join(d, f'{who}_{how}.wav'), 'wb') as w:
                w.setnchannels(1), w.setsampwidth(2), w.setframerate(SR)
                w.writeframes((np.clip(x / max(.01, abs(x).max()) * .9, -1, 1)
                               * 32767).astype('<i2').tobytes())
        out.write('whole\n')


main()
