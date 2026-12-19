"""Scan one episode: shots as contact sheets with times, burned-in
subtitles as text with times.

    python3 -I tool/lore/scan_episode.py VIDEO OUTDIR [TESSDATA]

OUTDIR/shots.tsv      start time of each shot (scene change)
OUTDIR/sheet_NN.jpg   36 shots a sheet (6×6), each labelled mm:ss
OUTDIR/subs.tsv       from, to, text — each subtitle line once
"""

import hashlib
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'


def run(args, **kw):
    return subprocess.run(args, check=True, **kw)


def mmss(t):
    t = int(t)
    return f'{t // 60:02d}:{t % 60:02d}'


def shots(video, out):
    """Scene changes (and one shot every 6 s of a long one)."""
    res = subprocess.run(
        ['ffmpeg', '-nostdin', '-hide_banner', '-i', video, '-vf',
         "select='gt(scene,0.35)',showinfo", '-an', '-f', 'null', '-'],
        capture_output=True, text=True)
    times = [0.0]
    for m in re.finditer(r'pts_time:([0-9.]+)', res.stderr):
        t = float(m.group(1))
        # Flashes and quick cuts: one thumb per 1.5 s is enough to find
        # the moment; exact frames are cut later from the full video.
        if t - times[-1] >= 1.5:
            times.append(t)
    dur = float(subprocess.run(
        ['ffprobe', '-v', 'error', '-show_entries', 'format=duration',
         '-of', 'csv=p=0', video], capture_output=True, text=True).stdout)
    filled = []
    for i, t in enumerate(times):
        nxt = times[i + 1] if i + 1 < len(times) else dur
        filled.append(t)
        x = t + 6
        while x < nxt - 2:
            filled.append(x)
            x += 6
    with open(os.path.join(out, 'shots.tsv'), 'w') as f:
        for t in filled:
            f.write(f'{t:.2f}\n')
    return filled


def thumb(video, t, path):
    run(['ffmpeg', '-nostdin', '-loglevel', 'error', '-y', '-ss', f'{t + 0.4:.2f}',
         '-i', video, '-frames:v', '1', '-vf',
         f"scale=256:-1,drawtext=fontfile={FONT}:text='{mmss(t + 0.4).replace(':', chr(92) + ':')}'"
         ':x=6:y=6:fontsize=18:fontcolor=yellow:box=1:boxcolor=black@0.6',
         path])


def sheets(video, times, out):
    tdir = os.path.join(out, 'th')
    os.makedirs(tdir, exist_ok=True)
    paths = [os.path.join(tdir, f'{i:04d}.jpg') for i in range(len(times))]
    with ThreadPoolExecutor(8) as ex:
        list(ex.map(lambda p: thumb(video, p[0], p[1]), zip(times, paths)))
    # A shot right at the end of the file can yield no frame.
    paths = [p for p in paths if os.path.exists(p)]
    for n in range(0, len(paths), 36):
        run(['montage', *paths[n:n + 36], '-tile', '6x6', '-geometry',
             '+2+2', '-background', 'black', '-quality', '80',
             os.path.join(out, f'sheet_{n // 36:02d}.jpg')])


def text_mask(gray):
    """Subtitle letters: white pixels next to the dark outline."""
    import numpy as np
    from PIL import Image, ImageFilter
    white = gray > 200
    dark = Image.fromarray(((gray < 70) * 255).astype('uint8'))
    dark = np.asarray(dark.filter(ImageFilter.MaxFilter(7))) > 0
    return white & dark


def subs(video, out, tessdata):
    """Bottom band twice a second; OCR once per distinct line."""
    import numpy as np
    from PIL import Image
    w, h = 1400, 190
    proc = subprocess.Popen(
        ['ffmpeg', '-nostdin', '-loglevel', 'error', '-i', video, '-vf',
         f'fps=2,crop={w}:{h}:260:885,format=gray', '-f', 'rawvideo', '-'],
        stdout=subprocess.PIPE)
    groups = []  # [first, last, mask]
    i = -1
    while True:
        buf = proc.stdout.read(w * h)
        if len(buf) < w * h:
            break
        i += 1
        m = text_mask(np.frombuffer(buf, np.uint8).reshape(h, w))
        if m.sum() < 400:
            continue
        if groups and groups[-1][1] == i - 1:
            prev = groups[-1][2]
            diff = (prev ^ m).sum() / max(1, (prev | m).sum())
            if diff < 0.35:
                groups[-1][1] = i
                continue
        groups.append([i, i, m])
    proc.wait()
    sdir = os.path.join(out, 'sub')
    os.makedirs(sdir, exist_ok=True)
    env = dict(os.environ, OMP_THREAD_LIMIT='1')

    def ocr(k):
        path = os.path.join(sdir, f'{k:05d}.png')
        Image.fromarray(np.where(groups[k][2], 0, 255).astype('uint8')).save(path)
        txt = subprocess.run(
            ['tesseract', path, '-', '-l', 'rus', '--psm', '6',
             '--tessdata-dir', tessdata],
            capture_output=True, text=True, env=env, timeout=60).stdout
        os.remove(path)
        return ' / '.join(l.strip() for l in txt.splitlines() if l.strip())

    with ThreadPoolExecutor(4) as ex:
        texts = list(ex.map(ocr, range(len(groups))))
    os.rmdir(sdir)
    with open(os.path.join(out, 'subs.tsv'), 'w') as f:
        for g, t in zip(groups, texts):
            if len(re.sub(r'[^А-Яа-яЁё]', '', t)) < 3:
                continue
            f.write(f'{mmss(g[0] / 2)}\t{mmss((g[1] + 1) / 2)}\t{t}\n')


def main():
    video, out = sys.argv[1], sys.argv[2]
    tessdata = sys.argv[3] if len(sys.argv) > 3 else 'assets/tessdata'
    os.makedirs(out, exist_ok=True)
    if 'subs' not in sys.argv[4:]:
        sheets(video, shots(video, out), out)
    if 'sheets' not in sys.argv[4:]:
        subs(video, out, tessdata)


if __name__ == '__main__':
    main()
