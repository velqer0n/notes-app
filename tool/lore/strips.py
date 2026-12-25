"""How each clip begins, goes and ends, many clips on one sheet.

  python3 -I strips.py CUT        CUT/strips/NN.jpg, out of the sheets there
  python3 -I strips.py CUT e01_0613,...   only these

Four pictures of a clip in a row: the first, two between, the last. Names
are already written on them by check_cut.py.
"""
import glob
import os
import subprocess
import sys

cut = sys.argv[1]
ROWS, TILE = 11, (480, 270)
PICK = ((0, 0), (1, 1), (2, 2), (2, 3))  # places in the 3x4 of one sheet

sheets = sorted(glob.glob(os.path.join(cut, 'sheets_clips_*', 'clip_*.jpg')),
                key=os.path.basename)
if len(sys.argv) > 2:  # only these clips
    sheets = [s for s in sheets
              if os.path.basename(s)[5:-4] in sys.argv[2].split(',')]
out = os.path.join(cut, 'strips')
os.makedirs(out, exist_ok=True)
per = ROWS * 2
for k in range(0, len(sheets), per):
    part = sheets[k:k + per]
    a, f, names = ['ffmpeg', '-v', 'error', '-y'], '', ''
    for i, p in enumerate(part):
        a += ['-i', p]
        w, h = TILE
        f += f'[{i}:v]split=4' + ''.join(f'[a{i}{j}]' for j in range(4)) + ';'
        for j, (x, y) in enumerate(PICK):
            f += f'[a{i}{j}]crop={w}:{h}:{x * w}:{y * h},scale=240:135[b{i}{j}];'
        f += ''.join(f'[b{i}{j}]' for j in range(4)) + f'hstack=4[c{i}];'
        names += f'[c{i}]'
    grid = '|'.join(f'{i % 2 * 968}_{i // 2 * 137}' for i in range(len(part)))
    f += (f'{names}xstack=inputs={len(part)}:layout={grid}:fill=white'
          if len(part) > 1 else f'{names}null')
    subprocess.run(a + ['-filter_complex', f, '-q:v', '3',
                        os.path.join(out, f'{k // per:02d}.jpg')], check=True)
print(len(sheets), 'clips on', -(-len(sheets) // per), 'sheets')
