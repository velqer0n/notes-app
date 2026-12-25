"""Covers cut out of a wider frame: one person, no subtitle, nothing enlarged.

    python crop_covers.py CUT2 CROPS.json

crops.json: {"e50@13:34.51": {"from": "e50@13:34.5", "box": [x, y, w, h]}}.
The new picture stands beside the whole frame, which stays as it is. "from"
is a frame of all/files or, cut for a trial, of try2/files (a time ending in
"!" there is a lossless one). A box already cut the same way is skipped."""
import json
import os
import sys

from PIL import Image

cut, spec = sys.argv[1], json.load(open(sys.argv[2], encoding='utf-8'))
log = f'{cut}/crops_done.json'
done = json.load(open(log)) if os.path.exists(log) else {}


def name(t):
    return t.replace('@', '_').replace(':', '-')


bad = 0
for t, c in sorted(spec.items()):
    out = f'{cut}/all/files/{name(t)}.jpg'
    if done.get(t) == c and os.path.exists(out):
        continue
    src = [p for p in (f'{cut}/try2/files/{name(c["from"])}.png',
                       f'{cut}/all/files/{name(c["from"])}.jpg',
                       f'{cut}/try2/files/{name(c["from"])}.jpg')
           if os.path.exists(p)]
    if not src:
        print('no frame', t, c['from'])
        bad += 1
        continue
    x, y, w, h = c['box']
    i = Image.open(src[0]).convert('RGB')
    if x < 0 or y < 0 or x + w > i.width or y + h > i.height:
        print('box outside', t)
        bad += 1
        continue
    i.crop((x, y, x + w, y + h)).save(out, quality=96, subsampling=0)
    done[t] = c
    print('ok', t, w, h)
json.dump(done, open(log, 'w'))
sys.exit(1 if bad else 0)
