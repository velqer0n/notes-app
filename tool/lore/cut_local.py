"""Frames, clips and voices cut from the episodes on the user's own computer.

    python3 -I cut_local.py jobs bleach 26,49 [frame voice clip] > jobs.json
    python cut_local.py run jobs.json OUT                     (there)
    python cut_local.py strip 49 05:08 05:14 OUT.jpg          (a look at a place)

Can be stopped and run again: a file gets its name only when it is whole.
Episodes are found by folder and number: drive letters change after a
restart. Clips start and end exactly where the picture changes, so no piece
of a neighbour shot is seen. Needs python 3.8, numpy and ffmpeg.
"""

import json
import math
import os
import re
import shutil
import string
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stills  # noqa: E402

FPS = 24000 / 1001
QUIET = 0x08004000 if os.name == 'nt' else 0  # no window, low priority


def sec(t):
    m, s = str(t).split(':')
    return int(m) * 60 + float(s)


# ------------------------------------------------------------ the list
def jobs(d, eps, kinds):
    r, seen = [], set()

    def walk(x):
        if isinstance(x, dict):
            for v in x.values():
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
        elif isinstance(x, str):
            m = re.fullmatch(r'e(\d\d)@(\d+):(\d+(?:\.\d+)?)', x)
            if m and int(m[1]) in eps and x not in seen:
                seen.add(x)
                r.append({'kind': 'frame', 'ep': int(m[1]),
                          'at': sec(f'{m[2]}:{m[3]}'),
                          'out': f'files/e{m[1]}_{m[2]}-{m[3]}.jpg'})

    def load(n):
        return json.load(open(f'{d}/{n}.json', encoding='utf-8'))

    for n in ['orgs', 'characters', 'techniques', 'events', 'moments']:
        walk(load(n))
    for v in load('voices'):
        if v['ep'] in eps:
            r.append({'kind': 'voice', 'ep': v['ep'], 'out': f'audio/{v["name"]}',
                      'cut': [[sec(a), sec(b)] for a, b in v['cut']]})
    for c in load('clips'):
        if c['ep'] in eps:
            r.append({'kind': 'clip', 'ep': c['ep'], 'h': c.get('height', 720),
                      'crf': 21 if c.get('height') == 1080 else 20,
                      'out': f'video/{c["name"]}.mp4',
                      'cut': [[sec(a), sec(b)] for a, b in c['cut']]})
    return [j for j in r if j['kind'] in kinds]


# ------------------------------------------------------------ cutting
def run(args):
    r = subprocess.run(['ffmpeg', '-nostdin', '-y', '-v', 'error', *args],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       creationflags=QUIET)
    err = r.stderr.decode('utf-8', 'replace')
    if r.returncode or torn(err):
        raise RuntimeError(err[-400:])
    return r.stdout


def torn(err):
    """The episode stopped being read halfway (Google Drive was gone):
    ffmpeg calls that a success and gives what it had."""
    return 'Error during demuxing' in err or 'partial file' in err


def readable(src):
    try:
        with open(src, 'rb') as f:
            size = f.seek(0, 2)
            for part in (0, .35, .7):
                f.seek(int(size * part))
                if len(f.read(1 << 20)) < 1 << 20:
                    return False
            f.seek(size - (1 << 20))
            return len(f.read(1 << 20)) == 1 << 20
    except OSError:
        return False


def wait_for(ep, hours=12):
    """The path of episode [ep] once it can be read; drives come back after a
    lost connection, at times under another letter."""
    end = time.time() + hours * 3600
    while True:
        src = episodes().get(ep)
        if src and readable(src):
            return src
        if time.time() > end:
            raise RuntimeError(f'episode {ep} cannot be read')
        time.sleep(60)


def length(p):
    o = subprocess.run(['ffprobe', '-v', 'error', '-show_entries',
                        'format=duration', '-of', 'csv=p=0', p],
                       stdout=subprocess.PIPE, creationflags=QUIET).stdout
    try:
        return float(o)
    except ValueError:
        return 0


def episodes():
    r = {}
    for l in string.ascii_uppercase:
        root = l + ':\\Мой диск'
        if not os.path.isdir(root):
            continue
        for d in os.listdir(root):
            p = os.path.join(root, d)
            if not (d.lower().startswith('блич') and os.path.isdir(p)):
                continue
            for f in os.listdir(p):
                m = re.match(r'^(\d+)( серия)?\.mp4$', f)
                if m and os.path.getsize(os.path.join(p, f)) > 2e8:
                    r[int(m[1])] = os.path.join(p, f)
    return r


def turns(raw, n0):
    """The pictures that begin a new scene, in groups: a flash or a blow
    changes the picture several times in a row, and that is one turn. Each is
    (its first new picture, the first one after it is over)."""
    import numpy as np
    w, h = 96, 54
    n = len(raw) // (w * h)
    x = np.frombuffer(raw[:n * w * h], np.uint8).reshape(n, -1).astype(float)
    step = np.abs(np.diff(x, axis=0)).mean(axis=1)
    dev = x - x.mean(axis=1, keepdims=True)
    norm = np.sqrt((dev ** 2).sum(axis=1)) + 1e-6
    alike = (dev[1:] * dev[:-1]).sum(axis=1) / (norm[1:] * norm[:-1])
    around = np.median(step) if len(step) else 0
    r = []
    for i in range(len(step)):
        if step[i] > max(6, around * 4) and alike[i] < .75:
            k = n0 + i + 1
            if r and k - r[-1][1] <= 4 and k - r[-1][0] <= 8:
                r[-1][1] = k
            else:
                r.append([k, k])
    return r


def shot_change(src, t, back, on, end):
    """Where the picture changes near t, at most [back] before or [on] after;
    None when it does not. The closest one of all. An [end] is where the turn
    begins, a start where it is over. Always the same stretch is looked at,
    so two clips that meet at t agree about the place."""
    n0 = max(0, round((t - 1.4) * FPS))
    raw = run(['-ss', f'{max(0, (n0 - .25) / FPS):.4f}', '-i', src,
               '-t', '2.8', '-vf', 'scale=96:54', '-fps_mode', 'passthrough',
               '-f', 'rawvideo', '-pix_fmt', 'gray', '-'])
    hits = [(abs(a / FPS - t), a if end else b) for a, b in turns(raw, n0)
            if t - back <= a / FPS <= t + on]
    return (min(hits)[1] - .25) / FPS if hits else None


def after_black(src, t):
    """The first picture from t on, when there is only black at t."""
    import numpy as np
    n0 = math.ceil(t * FPS)
    raw = run(['-ss', f'{max(0, (n0 - .25) / FPS):.4f}', '-i', src, '-t', '3',
               '-vf', 'scale=96:54', '-fps_mode', 'passthrough', '-f',
               'rawvideo', '-pix_fmt', 'gray', '-'])
    n = len(raw) // (96 * 54)
    x = np.frombuffer(raw[:n * 96 * 54], np.uint8).reshape(n, -1)
    dark = np.percentile(x, 99, axis=1) < 26
    if not n or not dark[0] or dark.all():
        return t
    return (n0 + int(np.argmin(dark)) - .25) / FPS


def louder(src, cut):
    """How many dB bring the clip to -17 LUFS, like all the others: one step
    for the whole of it, so quiet stays quieter than loud inside. Raised only
    so far that the limiter takes no more than 5 dB off the loudest places."""
    args, f = [], ''
    for i, (a, b) in enumerate(cut):
        args += ['-ss', f'{a:.4f}', '-t', f'{b - a:.4f}', '-vn', '-i', src]
        f += f'[{i}:a:0]'
    f += f'concat=n={len(cut)}:v=0:a=1,ebur128=peak=true'
    e = subprocess.run(['ffmpeg', '-nostdin', '-hide_banner', *args,
                        '-filter_complex', f, '-f', 'null', '-'],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       creationflags=QUIET).stderr.decode('utf-8', 'replace')
    if torn(e):
        raise RuntimeError(e[-400:])
    loud = re.findall(r'I:\s+(-?[\d.]+) LUFS', e)
    peak = re.findall(r'Peak:\s+(-?[\d.]+) dBFS', e)
    if not loud or not peak or float(loud[-1]) < -60:
        return 0
    return max(-12, min(-17 - float(loud[-1]), 3.5 - float(peak[-1]), 12))


def clip(src, j, part):
    cut = []
    for a, b in j['cut']:
        # Rather a little more of the scene than a word lost.
        a = shot_change(src, a, 1.0, .4, False) or a
        b = shot_change(src, b, .4, 1.0, True) or b
        a = after_black(src, a)
        # On the grid of pictures: ffmpeg counts the length from the first one
        # taken, and from a start between two it would end one too late.
        a, b = ((math.ceil(t * FPS - .01) - .25) / FPS
                if abs((t * FPS + .25) % 1) > .02 and
                abs((t * FPS + .25) % 1 - 1) > .02 else t for t in (a, b))
        cut.append((a, b))
    gain = louder(src, cut)
    args, f = [], ''
    for i, (a, b) in enumerate(cut):
        # Half a picture less: times in a file are whole milliseconds, and the
        # first picture of the next scene would slip in at every eighth cut.
        long = b - a - .5 / FPS
        args += ['-ss', f'{a:.4f}', '-t', f'{long:.4f}', '-i', src]
        sc = '' if j['h'] == 1080 else f'scale=-2:{j["h"]}:flags=lanczos,'
        f += f'[{i}:v:0]{sc}fps=24000/1001,setsar=1[v{i}];'
        # A hair of a fade, so a cut never clicks.
        f += (f'[{i}:a:0]aresample=48000,afade=t=in:d=0.04,'
              f'afade=t=out:st={long - .08:.3f}:d=0.08[a{i}];')
    n = len(cut)
    f += ''.join(f'[v{i}][a{i}]' for i in range(n))
    f += f'concat=n={n}:v=1:a=1[v][c];'
    f += (f'[c]volume={gain:.2f}dB,alimiter=limit=0.84:level=0:latency=1,'
          'aresample=48000[a]')
    run([*args, '-filter_complex', f, '-map', '[v]', '-map', '[a]',
         '-map_metadata', '-1', '-c:v', 'libx265', '-preset', 'medium',
         '-crf', str(j['crf']), '-pix_fmt', 'yuv420p10le', '-tag:v', 'hvc1',
         '-x265-params', 'log-level=error', '-c:a', 'aac', '-b:a', '160k',
         '-movflags', '+faststart', part])
    want = sum(b - a for a, b in cut)
    if abs(length(part) - want) > .5:
        raise RuntimeError(f'{length(part)} s instead of {want}')
    return ' '.join(f'{a:.2f}-{b:.2f}' for a, b in cut) + f' {gain:+.1f}dB'


def frame(src, j, part):
    at, subtitled = stills.best_time(src, j['at'])
    run(['-ss', f'{at:.3f}', '-i', src, '-frames:v', '1', '-q:v', '2',
         '-update', '1', part])
    if not os.path.getsize(part):
        raise RuntimeError('empty')
    return f'{at - j["at"]:+.2f}' + (' SUBTITLE' if subtitled else '')


def voice(src, j, part):
    args, f = [], ''
    n = len(j['cut'])
    for i, (a, b) in enumerate(j['cut']):
        args += ['-ss', f'{a:.3f}', '-t', f'{b - a:.3f}', '-i', src]
        f += (f'[{i}:a:0]afade=t=in:d=0.05,afade=t=out:st={b - a - .12:.3f}'
              f':d=0.12,apad=pad_dur=0.15[s{i}];')
    f += ''.join(f'[s{i}]' for i in range(n)) + (
        f'concat=n={n}:v=0:a=1,loudnorm=I=-16:TP=-1.5,aresample=44100,'
        'asetpts=N/SR/TB[out]')
    run([*args, '-filter_complex', f, '-map', '[out]', '-ac', '2',
         '-c:a', 'libmp3lame', '-b:a', '192k', part])
    return ''


def strip(ep, a, b, dst):
    """Every fifth picture from a to b on one sheet, six in a row."""
    a, b = sec(a), sec(b)
    rows = math.ceil((b - a) * FPS / 5 / 6)
    run(['-ss', f'{a:.3f}', '-t', f'{b - a:.3f}', '-i', episodes()[ep], '-vf',
         f"select='not(mod(n,5))',scale=320:180,tile=6x{rows}",
         '-frames:v', '1', '-q:v', '4', dst])


def sound(path):
    """The file is there and holds what was written: a computer that goes down
    leaves files of the right size with nothing but zeros from some place on."""
    try:
        size = os.path.getsize(path)
        with open(path, 'rb') as f:
            head = f.read(4096)
            f.seek(max(0, size - 4096))
            return any(head) and any(f.read(4096))
    except OSError:
        return False


def main(listed, out):
    todo = json.load(open(listed, encoding='utf-8'))
    log = open(os.path.join(out, 'log.txt'), 'a', encoding='utf-8',
               buffering=1)

    def one(j):
        dst = os.path.join(out, *j['out'].split('/'))
        if sound(dst):
            return
        base, ext = os.path.splitext(dst)
        part, t = base + '.part' + ext, time.time()
        make = {'clip': clip, 'frame': frame, 'voice': voice}[j['kind']]
        try:
            for left in (2, 1, 0):
                if shutil.disk_usage(out).free < 2e9:
                    raise RuntimeError('no room left')
                try:
                    note = make(found.get(j['ep']) or wait_for(j['ep']), j,
                                part)
                    break
                except Exception:
                    if not left:
                        raise
                    found[j['ep']] = wait_for(j['ep'])
            with open(part, 'rb+') as f:
                os.fsync(f.fileno())  # on the disk before it counts as cut
            os.replace(part, dst)
            log.write(f'ok {j["out"]} {note} {time.time() - t:.0f}s '
                      f'{os.path.getsize(dst) / 1e6:.1f}MB\n')
        except Exception as e:  # the others still have to be cut
            log.write(f'FAILED {j["out"]} {e!r}\n')

    found = episodes()
    for sub in ['files', 'video', 'audio']:
        os.makedirs(os.path.join(out, sub), exist_ok=True)
    # Small things three at a time; one clip takes the whole processor.
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(one, [j for j in todo if j['kind'] != 'clip']))
    for j in todo:
        if j['kind'] == 'clip':
            one(j)
    log.write('END\n')


if __name__ == '__main__':
    if sys.argv[1] == 'jobs':
        kinds = sys.argv[4:] or ['frame', 'voice', 'clip']
        json.dump(jobs(sys.argv[2], {int(x) for x in sys.argv[3].split(',')},
                       kinds), sys.stdout, ensure_ascii=False)
    elif sys.argv[1] == 'strip':
        strip(int(sys.argv[2]), *sys.argv[3:6])
    else:
        os.makedirs(sys.argv[3], exist_ok=True)
        main(sys.argv[2], sys.argv[3])
