"""Contact sheets of the chosen covers, cropped square as a card shows them.

    python bleach_cover_sheet.py COVERS.json FILES_DIR OUT_PREFIX

Prints the covers whose picture is not cut yet."""
import json
import os
import sys

from PIL import Image, ImageDraw

covers, files, out = sys.argv[1:4]
W, H, S = 12, 10, 160
items = sorted(json.load(open(covers)).items())
if items and isinstance(items[0][1], list):
    # {"ch:x": [pictures]}: a choice, each picture under its number.
    items = [('%s %d' % (k[3:], n), x) for k, v in items
             for n, x in enumerate(v)]
    W, H, S = 8, 7, 240
else:
    items = [(k + (' 2' if n else ''), x) for k, v in items
             for n, x in enumerate(v.split())]
missing = []
for a in range(0, len(items), W * H):
    page = Image.new('RGB', (W * S, H * S))
    d = ImageDraw.Draw(page)
    for n, (key, x) in enumerate(items[a:a + W * H]):
        px, py = n % W * S, n // W * S
        f = os.path.join(files, x.replace('@', '_').replace(':', '-') + '.jpg')
        if os.path.exists(f):
            i = Image.open(f)
            w, h = i.size
            i = i.crop(((w - h) // 2, 0, (w + h) // 2, h)).resize((S - 2, S - 2))
            page.paste(i, (px, py))
        else:
            missing.append(key + ' ' + x)
        d.rectangle((px, py + S - 14, px + 110, py + S - 2), fill='black')
        d.text((px + 2, py + S - 14), key[:18], fill='cyan')
    page.save('%s_%d.jpg' % (out, a // (W * H)), quality=85)
print(len(items), 'covers, not cut yet:', len(missing))
print('\n'.join(missing))
