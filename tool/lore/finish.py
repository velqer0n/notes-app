"""All that is left, one after another, without anyone waiting in between.

    pythonw finish.py BLEACH COMMIT

Waits until the cutting that goes on now ends, cuts what the newer lists
added (night.py), then builds the pack and tries it (build_here.py).
Progress: BLEACH/build.txt.
"""
import os
import subprocess
import sys
import time

top, commit = os.path.abspath(sys.argv[1]), sys.argv[2]
QUIET = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
env = dict(os.environ, PYTHONIOENCODING='utf-8')


def say(t):
    with open(f'{top}/build.txt', 'a', encoding='utf-8') as f:
        f.write(time.strftime('%d.%m %H:%M ') + t + '\n')


def busy():
    r = subprocess.run(['wmic', 'process', 'where', "name like 'python%'",
                        'get', 'commandline'], stdout=subprocess.PIPE,
                       creationflags=QUIET)
    return b'night.py' in r.stdout or b'resume.py' in r.stdout


say('finish: waits for the cutting')
while busy():
    time.sleep(20)
say('finish: cuts what is new')
subprocess.run([sys.executable, f'{top}/cut2/night.py', f'{top}/cut2'],
               env=env, creationflags=QUIET)
with open(f'{top}/cut2/night.txt', encoding='utf-8') as f:
    last = f.read().split('\n')[-2]
say('finish: ' + last)
if last.endswith('all done'):
    subprocess.run([sys.executable, '-X', 'utf8', f'{top}/build_here.py', top,
                    commit], env=env, creationflags=QUIET)
