"""How the women of the episodes speak, phrase by phrase.

    python manner.py            the scenes, to manner.tsv and manner/*.wav
    python manner.py FILE ...   any other clean speech, the same measures

The voices are first taken out of the music and the noise (UVR MDX-Net), then
every phrase is measured alone: height, spread, speed, ends, press, and how
much louder than the rest of the sound it was. What was said is heard too, so
that the lines of others can be thrown out.
"""
import os
import subprocess
import sys
import wave

here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(here, 'pylib'), here]
import numpy as np

LOW = 16000
SCENES = [(int(a), b, c) for a, b, c in (l.split() for l in """
6 5:36 6:07
8 0:40 1:23
9 19:10 20:33
10 3:30 6:54
24 9:18 10:52
26 5:13 5:31
26 12:40 14:20
26 14:20 16:21
27 10:55 12:02
27 12:23 13:02
4 8:38 8:51
14 6:50 8:10
16 16:53 18:01
16 21:00 21:35
17 2:56 3:10
17 7:36 9:15
17 15:36 16:10
21 5:20 5:56
21 9:40 10:22
15 10:28 11:38
""".strip().split('\n'))]

SR, N, HOP, F, T = 44100, 7680, 1024, 3072, 256
_s = None


def net(path):
    global _s
    if _s is None:
        import onnxruntime as o
        k = o.SessionOptions()
        k.intra_op_num_threads = 3
        _s = o.InferenceSession(path, k, providers=['CPUExecutionProvider'])
    return _s


def load(src, a=None, d=None):
    cut = [] if a is None else ['-ss', f'{a}', '-t', f'{d}']
    raw = subprocess.run(['ffmpeg', '-v', 'error', *cut, '-i', src, '-ac', '2',
                          '-ar', str(SR), '-f', 'f32le', '-'], stdout=subprocess.PIPE).stdout
    return np.frombuffer(raw, np.float32).reshape(-1, 2).T.copy()


def voices(x, model):
    s = net(model)
    name = s.get_inputs()[0].name
    w = np.hanning(N + 1)[:N].astype(np.float32)
    size = HOP * (T - 1)
    trim = N // 2
    step = size - 2 * trim
    n = x.shape[1]
    pad = step - n % step
    y = np.concatenate([np.zeros((2, trim)), x, np.zeros((2, pad + trim))], 1).astype(np.float32)
    out = []
    for i in range(0, n + pad, step):
        c = y[:, i:i + size]
        if c.shape[1] < size:
            c = np.pad(c, ((0, 0), (0, size - c.shape[1])))
        c = np.pad(c, ((0, 0), (N // 2, N // 2)), 'reflect')
        fr = np.stack([c[:, k * HOP:k * HOP + N] * w for k in range(T)], 1)
        S = np.fft.rfft(fr, axis=-1)[:, :, :F]
        a = np.stack([S[0].real, S[0].imag, S[1].real, S[1].imag]).transpose(0, 2, 1)[None].astype(np.float32)
        a[:, :, :3] = 0
        r = s.run(None, {name: a})[0][0]
        Z = np.zeros((2, T, N // 2 + 1), np.complex64)
        Z[0, :, :F] = (r[0] + 1j * r[1]).T
        Z[1, :, :F] = (r[2] + 1j * r[3]).T
        g = np.fft.irfft(Z, axis=-1) * w
        o, m = np.zeros((2, size + N)), np.zeros(size + N)
        for k in range(T):
            o[:, k * HOP:k * HOP + N] += g[:, k]
            m[k * HOP:k * HOP + N] += w * w
        o = (o / np.maximum(m, 1e-6))[:, N // 2:-(N // 2)]
        out.append(o[:, trim:trim + step])
    return (np.concatenate(out, 1)[:, :n] * 1.021).astype(np.float32)


def frames(x):
    n, hop, out = 640, 160, []
    win = np.hanning(n)
    fr = np.fft.rfftfreq(2048, 1 / LOW)
    for i in range(0, len(x) - n, hop):
        f = (x[i:i+n] - x[i:i+n].mean()) * win
        P = abs(np.fft.rfft(f, 2048)) ** 2
        a = np.fft.irfft(P)[:n]
        e = P[(fr > 150) & (fr < 4000)].sum() ** .5 + 1e-9
        tilt = 10 * np.log10((P[(fr > 1000) & (fr < 4000)].sum() + 1e-12) /
                             (P[(fr > 100) & (fr < 1000)].sum() + 1e-12))
        a = a / (a[0] + 1e-12) / (1 - np.arange(n) / n * .9)
        lo, hi = LOW // 550, LOW // 140
        k = lo + int(np.argmax(a[lo:hi]))
        # The first strong peak, or an octave below is taken.
        for q in (k // 3, k // 2):
            if q >= lo and a[max(lo, q-2):q+3].max() > .85 * a[k]:
                k = max(lo, q-2) + int(np.argmax(a[max(lo, q-2):q+3]))
                break
        out.append((LOW / k, a[k], e, tilt))
    return np.array(out)


def measure(x):
    p = frames(x)
    db = 20 * np.log10(p[:, 2])
    top = np.percentile(db, 95)
    v = (p[:, 1] > .6) & (db > top - 24)
    if v.sum() < 15:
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
                gap=m(gaps), gaps=len(gaps) / (len(x) / LOW) * 60,
                start=m(starts), end=m(ends),
                swing=np.percentile(db[v], 90) - np.percentile(db[v], 20),
                clean=m(p[v, 1]), press=m(p[v, 3]), voice=v.sum() / 100)


def line(name, r):
    if not r:
        return name + '\tno voice'
    return name + '\t' + '\t'.join(f'{k} {v:.2f}' if k == 'clean' else
                                   f'{k} {v:.1f}' for k, v in r.items())


def low(x):
    """To one channel of 16 kHz."""
    m = x.mean(0) if x.ndim == 2 else x
    n = 441 * 8
    m = np.pad(m, (0, -len(m) % n))
    F = np.fft.rfft(np.pad(m, (0, 0)))
    k = len(m) * 160 // 441
    return np.fft.irfft(F[:k // 2 + 1], k) * k / len(m)


def phrases(x):
    """Pieces of speech with no hole of a quarter of a second in them."""
    n = 320
    e = np.array([np.sqrt((x[i:i+n] ** 2).mean()) for i in range(0, len(x)-n, 160)])
    db = 20 * np.log10(e + 1e-7)
    on = np.where(db > max(np.percentile(db, 97) - 28, -58))[0]
    out = []
    for i in on:
        if out and i - out[-1][1] <= 25:
            out[-1][1] = i
        else:
            out.append([i, i])
    return [(a / 100, b / 100 + .02) for a, b in out if b - a >= 40]


def save(path, x):
    with wave.open(path, 'wb') as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(LOW)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype('<i2').tobytes())


def sec(s):
    m, x = s.split(':')
    return int(m) * 60 + float(x)


def scene(src, a, b, model, hear=None):
    x = load(src, a, b - a)
    if x.shape[1] < SR:
        return None
    v = voices(x, model)
    y, rest = low(v), low(x - v)
    words = []
    if hear:
        segs, _ = hear.transcribe(y.astype(np.float32), language='ja', beam_size=5,
                                  word_timestamps=True, vad_filter=False,
                                  condition_on_previous_text=False)
        words = [w for s in segs for w in s.words or []]
    rows = []
    for p, q in phrases(y):
        c = y[int(p * LOW):int(q * LOW)]
        r = rest[int(p * LOW):int(q * LOW)]
        m = measure(c)
        said = ''.join(w.word for w in words
                       if p - .15 <= (w.start + w.end) / 2 <= q + .15)
        over = 20 * np.log10((c.std() + 1e-7) / (r.std() + 1e-7))
        rows.append((p + a, q + a, over, m, said))
    return y, rows


def main():
    model = os.path.join(here, 'voc.onnx')
    if len(sys.argv) > 1:
        for f in sys.argv[1:]:
            x = low(load(f))
            for p, q in phrases(x):
                print(line(f'{os.path.basename(f)} {p:.1f}-{q:.1f}',
                           measure(x[int(p * LOW):int(q * LOW)])), flush=True)
            print(line(f'ALL {os.path.basename(f)}', measure(x)), flush=True)
        return
    from faster_whisper import WhisperModel
    hear = WhisperModel('small', device='cpu', compute_type='int8', cpu_threads=3,
                        download_root=os.path.join(here, 'speech_model'))
    d = os.path.join(here, 'manner')
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(here, 'manner.tsv'), 'w', encoding='utf-8',
              buffering=1) as out:
        for ep, a, b in SCENES:
            src = os.path.join(here, '..', 'pack_img', 'audio', f'e{ep:02d}.m4a')
            try:
                got = scene(src, sec(a), sec(b), model, hear)
            except Exception as e:
                out.write(f'e{ep:02d} {a}\tFAIL {e!r}\n')
                continue
            if not got:
                out.write(f'e{ep:02d} {a}\tno sound\n')
                continue
            y, rows = got
            save(os.path.join(d, f"scene_e{ep:02d}_{a.replace(':', '-')}.wav"), y)
            for p, q, over, m, said in rows:
                name = f'e{ep:02d} {int(p // 60):02d}:{p % 60:04.1f} {q-p:.1f}s over {over:.0f}'
                out.write(line(name, m) + '\t' + said + '\n')
        out.write('whole\n')


if __name__ == '__main__':
    main()
