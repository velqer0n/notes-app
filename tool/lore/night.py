"""The long work on the laptop, one part after another and unattended.

    python night.py DIR        (DIR holds the scripts and the data)

Photos and voices go to DIR/all, clips to DIR/clips_NN, a few episodes at a
time, and every part is checked at once, so it can be looked at while the next
one is cut. Started again it goes on from where it was: what is cut stays.
Reports: DIR/report_*.txt, sheets: DIR/sheets_*, progress: DIR/night.txt.
"""
import json
import os
import re
import subprocess
import sys
import time

from cut_local import sound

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


def load(name):
    try:
        with open(f'{d}/{name}', encoding='utf-8') as f:
            return json.load(f)
    except (OSError, ValueError):
        return []


def part(name, eps, *kinds):
    """One part: cut, then check; True when it is whole. A part that is whole
    is not begun again until its list changes; what the list wants otherwise
    now is cut anew (the old file goes to DIR/stale)."""
    out = 'all' if 'frame' in kinds else name
    mark, jobs = f'{d}/{name}.whole', f'jobs_{name}.json'
    # Photos were once cut in several parts, each with a list of its own.
    lists = sorted(f for f in os.listdir(d)
                   if re.fullmatch(rf'jobs_{name}(_\d\d)?\.json', f))
    if jobs in lists:
        lists = [jobs]
    old = {j['out']: j for f in lists for j in load(f)}
    py(jobs, 'cut_local.py', 'jobs', d, ','.join(map(str, eps)), *kinds)
    now = load(jobs)
    for j in now:
        f = f'{d}/{out}/{j["out"]}'
        if old.get(j['out'], j) != j and os.path.exists(f):
            os.makedirs(f'{d}/stale', exist_ok=True)
            os.replace(f, f'{d}/stale/{time.time():.0f}_{os.path.basename(f)}')

    def missing():
        return [j['out'] for j in now
                if not sound(f'{d}/{out}/{j["out"]}')]

    if os.path.exists(mark) and not missing():
        return True
    if os.path.exists(mark):
        os.remove(mark)
    py(f'run_{name}.txt', 'cut_local.py', 'run', f'{d}/{jobs}', f'{d}/{out}')
    py(f'report_{out}.txt', 'check_cut.py', f'{d}/{out}', f'{d}/sheets_{out}')
    gone = missing()
    if gone or not now:
        say(f'{name}: {len(gone)} missing')
        return False
    open(mark, 'w').close()
    return True


def heard(eps):
    if all(sound(f'{d}/speech/e{n:02d}.tsv') for n in eps):
        return True
    py(f'run_speech_{eps[0]:02d}.txt', 'listen.py', f'{d}/speech',
       ','.join(map(str, eps)))
    return all(sound(f'{d}/speech/e{n:02d}.tsv') for n in eps)


if os.name == 'nt':
    # The computer does not fall asleep while this runs (the screen may).
    import ctypes
    ctypes.windll.kernel32.SetThreadExecutionState(0x80000001)

say('begin')
rest = [n for n in range(1, 51) if n not in (26, 49)]
groups = [('00', [26, 49])] + [(f'{rest[i]:02d}', rest[i:i + 8])
                               for i in range(0, len(rest), 8)]
# Clips cut before that was put right, with a picture of the next scene at the
# end: set aside, and so cut anew below.
if not os.path.exists(f'{d}/leaks.done'):
    py('leaks.txt', 'leaks.py', d)
    if sound(f'{d}/leaks.txt'):
        open(f'{d}/leaks.done', 'w').close()
for go in range(6):
    # The words first: voices are checked by them while clips are cut.
    ok = [part('photos', range(1, 51), 'frame', 'voice')]
    for name, eps in groups:
        ok += [heard(eps), part(f'clips_{name}', eps, 'clip')]
    if all(ok):
        say('all done')
        break
    say('something is missing: again in five minutes')
    time.sleep(300)
