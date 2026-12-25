"""Real pictures to choose a cover from, before anything is put in the lists.

    python try_covers.py OUT CHOICE.json

CHOICE.json: {"ch:lisa": ["e43@11:54.8", ...], ...}. Cuts them the way the
pack does and lays them on sheets, OUT/sheet_N.jpg. A time that ends in "!"
is taken exactly, subtitle or not, and also kept without loss (.png): a
picture that is going to be retouched starts from that."""
import json
import os
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import cut_local  # noqa: E402

out, listed = sys.argv[1:3]
want = {x for v in json.load(open(listed, encoding='utf-8')).values()
        for x in v}
todo = []
for x in sorted(want):
    if x.endswith('!'):
        continue
    ep, at = x.split('@')
    todo.append({'kind': 'frame', 'ep': int(ep[1:]), 'at': cut_local.sec(at),
                 'out': 'files/%s_%s.jpg' % (ep, at.replace(':', '-'))})
os.makedirs(out, exist_ok=True)
with open(f'{out}/jobs.json', 'w') as f:
    json.dump(todo, f)
cut_local.main(f'{out}/jobs.json', out)
for x in sorted(want):
    if not x.endswith('!'):
        continue
    ep, at = x[:-1].split('@')
    dst = '%s/files/%s_%s!' % (out, ep, at.replace(':', '-'))
    if not os.path.exists(dst + '.jpg'):
        at = '%.3f' % cut_local.sec(at)
        src = cut_local.episodes()[int(ep[1:])]
        for end, more in (('.png', []), ('.jpg', ['-q:v', '2'])):
            cut_local.run(['-ss', at, '-i', src, '-frames:v', '1', *more,
                           '-update', '1', dst + end])
subprocess.run([sys.executable, f'{here}/bleach_cover_sheet.py', listed,
                f'{out}/files', f'{out}/sheet'], check=True)
