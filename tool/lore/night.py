"""The long work on the laptop, one part after another and unattended.

    python night.py DIR        (DIR holds the scripts and the data)

Photos and voices go to DIR/all, clips to DIR/clips_NN, a few episodes at a
time, and every part is checked at once, so it can be looked at while the next
one is cut. Started again it goes on from where it was: what is cut stays.
Reports: DIR/report_*.txt, sheets: DIR/sheets_*, progress: DIR/night.txt.
"""
import os
import subprocess
import sys
import time

d = sys.argv[1]
QUIET = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
ENV = dict(os.environ, PYTHONIOENCODING='utf-8')


def say(t):
    with open(f'{d}/night.txt', 'a', encoding='utf-8') as f:
        f.write(time.strftime('%d.%m %H:%M ') + t + '\n')


def py(out, *args):
    say('start ' + ' '.join(args))
    with open(f'{d}/{out}', 'w', encoding='utf-8') as f:
        r = subprocess.run([sys.executable, f'{d}/{args[0]}', *args[1:]],
                           stdout=f, stderr=subprocess.STDOUT, env=ENV,
                           creationflags=QUIET)
    say(f'done {args[0]} {r.returncode}')


def part(name, eps, *kinds):
    """One part: cut, then check. A part that is over is not begun again."""
    out = 'all' if 'frame' in kinds else name
    mark = f'{d}/{name}.done'
    if os.path.exists(mark):
        return
    py(f'jobs_{name}.json', 'cut_local.py', 'jobs', d,
       ','.join(map(str, eps)), *kinds)
    py(f'run_{name}.txt', 'cut_local.py', 'run', f'{d}/jobs_{name}.json',
       f'{d}/{out}')
    py(f'report_{out}.txt', 'check_cut.py', f'{d}/{out}', f'{d}/sheets_{out}')
    open(mark, 'w').close()


if os.name == 'nt':
    # The computer does not fall asleep while this runs (the screen may).
    import ctypes
    ctypes.windll.kernel32.SetThreadExecutionState(0x80000001)

say('begin')
rest = [n for n in range(1, 51) if n not in (26, 49)]
groups = [rest[i:i + 8] for i in range(0, len(rest), 8)]
for g in groups:
    part(f'photos_{g[0]:02d}', g, 'frame', 'voice')
if not os.path.exists(f'{d}/speech.done'):
    py('run_speech.txt', 'listen.py', f'{d}/speech')
    if len([x for x in os.listdir(f'{d}/speech') if x.endswith('.tsv')]) == 50:
        open(f'{d}/speech.done', 'w').close()
part('clips_00', [26, 49], 'clip')
for g in groups:
    part(f'clips_{g[0]:02d}', g, 'clip')
say('all done')
