"""The long work on the laptop, one after another and unattended: waits for
what cut_local.py is cutting, makes the sheets and the numbers to look at, then
cuts the clips of the rest and checks them too.

    python night.py DIR        (DIR holds the scripts, the data, out, ph, all)

Reports: DIR/report_*.txt, progress in DIR/night.txt.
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


def ended(sub):
    """Whether the cutting into DIR/sub has come to its end."""
    try:
        with open(f'{d}/{sub}/log.txt', encoding='utf-8') as f:
            return f.read().rstrip().endswith('END')
    except OSError:
        return False


def wait(sub):
    say('wait ' + sub)
    while not ended(sub):
        time.sleep(20)


say('begin')
py('report_ph.txt', 'check_cut.py', f'{d}/ph', f'{d}/sheets_ph')
wait('out')
py('report_out.txt', 'check_cut.py', f'{d}/out', f'{d}/sheets_out')
wait('all')
py('report_all.txt', 'check_cut.py', f'{d}/all', f'{d}/sheets_all')
rest = ','.join(str(n) for n in range(1, 51) if n not in (26, 49))
py('j4.json', 'cut_local.py', 'jobs', d, rest, 'clip')
py('run_clips.txt', 'cut_local.py', 'run', f'{d}/j4.json', f'{d}/clips')
py('report_clips.txt', 'check_cut.py', f'{d}/clips', f'{d}/sheets_clips')
say('all done')
