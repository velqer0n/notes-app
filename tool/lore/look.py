"""Everything there is to look at before the lists are corrected, in one go.

    pythonw look.py CUT PLAN.json MEDIA.json      (CUT holds the scripts)

PLAN.json: {"strips": [[ep, "mm:ss", "mm:ss", step, name], ...],
            "hear": [[ep, "mm:ss", "mm:ss", name], ...],
            "people": 1, "voices": 1, "files": ["v01_0807.mp3"], "to": "x.txt"}
Writes to CUT/look: strips NAME_N.jpg (a picture every step, its time on it);
heard.txt - the voice alone, taken out of the music: every phrase with its
edges, how far above the rest it is, the words; people_N.jpg - all pictures
of everybody by MEDIA.json, to find somebody else's. Progress: look/log.txt.
"""
import json
import os
import subprocess
import sys
import time

cut = os.path.abspath(sys.argv[1])
sys.path[:0] = [os.path.join(cut, 'pylib'), cut]
import numpy as np  # noqa: E402
from PIL import Image, ImageDraw, ImageFont  # noqa: E402

import cut_local  # noqa: E402

plan = json.load(open(sys.argv[2], encoding='utf-8'))
out = os.path.join(cut, 'look')
os.makedirs(out, exist_ok=True)
sec = cut_local.sec
try:
    FONT = ImageFont.truetype('arial.ttf', 15)
except OSError:
    FONT = ImageFont.load_default()


def say(t):
    with open(f'{out}/log.txt', 'a', encoding='utf-8') as f:
        f.write(time.strftime('%d.%m %H:%M ') + t + '\n')


def clock(t, n=1):
    return f'{int(t // 60):02d}:{t % 60:0{n + 3}.{n}f}'


def sheets(tiles, name, w, h, cols, rows):
    for k in range(0, len(tiles), cols * rows):
        part = tiles[k:k + cols * rows]
        page = Image.new('RGB', (cols * w, -(-len(part) // cols) * h))
        d = ImageDraw.Draw(page)
        for i, (im, text) in enumerate(part):
            x, y = i % cols * w, i // cols * h
            page.paste(im, (x, y))
            box = d.textbbox((x + 2, y + 1), text, font=FONT)
            d.rectangle(box, fill='black')
            d.text((x + 2, y + 1), text, fill='yellow', font=FONT)
        page.save(f'{out}/{name}_{k // (cols * rows)}.jpg', quality=82)


def strips(src):
    w, h = 320, 180
    for ep, a, b, step, name in plan.get('strips', []):
        try:
            raw = cut_local.run([
                '-ss', f'{sec(a)}', '-t', f'{sec(b) - sec(a)}', '-i', src[ep],
                '-vf', f'fps=1/{step}:round=down:start_time=0,scale={w}:{h}',
                '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'])
        except Exception as e:
            say(f'strip {name} FAIL {e!r}'[:300])
            continue
        n = len(raw) // (w * h * 3)
        x = np.frombuffer(raw[:n * w * h * 3], np.uint8).reshape(n, h, w, 3)
        sheets([(Image.fromarray(x[i]), clock(sec(a) + (i + 1) * step - .04))
                for i in range(n)], name, w, h, 6, 9)
        say(f'strip {name} {n}')


def hear(src):
    import manner
    from faster_whisper import WhisperModel
    ear = WhisperModel('small', device='cpu', compute_type='int8',
                       cpu_threads=3,
                       download_root=os.path.join(cut, 'speech_model'))
    todo = list(plan.get('hear', []))
    if plan.get('voices'):
        for v in json.load(open(f'{cut}/voices.json', encoding='utf-8')):
            for a, b in v['cut']:
                todo.append([v['ep'], clock(max(0, sec(a) - 2)),
                             clock(sec(b) + 2), f'{v["name"]} {a}-{b}'])
    # What is cut already, as it sounds: only the voices of the plan.
    for name in plan.get('files', []):
        f = f'{cut}/all/audio/{name}'
        todo.append([f, '00:00', clock(cut_local.length(f)), name])
    with open(f'{out}/{plan.get("to", "heard.txt")}', 'a', encoding='utf-8', buffering=1) as f:
        for ep, a, b, name in todo:
            try:
                x = manner.load(src.get(ep, ep), sec(a), sec(b) - sec(a))
                v = manner.voices(x, os.path.join(cut, 'voc.onnx'))
                y, rest = manner.low(v), manner.low(x - v)
                segs, _ = ear.transcribe(
                    y.astype(np.float32), language='ja', beam_size=5,
                    word_timestamps=True, vad_filter=False,
                    condition_on_previous_text=False)
                words = [q for s in segs for q in s.words or []]
                f.write(f'## {name} {ep if isinstance(ep, int) else "cut"} '
                        f'{sec(b) - sec(a):.1f}s\n')
                for p, q in manner.phrases(y):
                    c = slice(int(p * 16000), int(q * 16000))
                    over = 20 * np.log10((y[c].std() + 1e-7) /
                                         (rest[c].std() + 1e-7))
                    said = ''.join(t.word for t in words
                                   if p - .2 <= (t.start + t.end) / 2 <= q + .2)
                    f.write(f'{clock(p + sec(a), 2)}-{clock(q + sec(a), 2)} '
                            f'{over:+.0f}dB {said}\n')
            except Exception as e:
                f.write(f'## {name} FAIL {e!r}\n'[:300])
    say('heard')


def people(media):
    names = {}
    pics = []
    for k, m in json.load(open(media, encoding='utf-8')).items():
        if not k.startswith('ch:'):
            continue
        for p in m.get('imgs') or []:
            f = f'{cut}/all/files/' + str(p).replace('@', '_').replace(
                ':', '-') + '.jpg'
            if os.path.exists(f):
                pics.append((k[3:], str(p), f))
                names[k] = names.get(k, 0) + 1
    pics.sort()
    say(f'people: {len(pics)} pictures of {len(names)}')
    for n in range(0, len(pics), 100):
        t = []
        for who, p, f in pics[n:n + 100]:
            with Image.open(f) as i:
                t.append((i.convert('RGB').resize((192, 108)), f'{who} {p[1:]}'))
        sheets(t, f'people_{n // 100:02d}', 192, 108, 10, 10)
    say('people done')


if __name__ == '__main__':
    say('start')
    found = cut_local.episodes()
    say(f'episodes {len(found)}: no {sorted({*range(1, 51)} - {*found})}')
    if plan.get('people'):
        people(sys.argv[3])
    strips(found)
    hear(found)
    say('END')
