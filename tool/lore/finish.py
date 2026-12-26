"""All that is left, one after another, without anyone waiting in between.

    pythonw finish.py BLEACH COMMIT [CLIPS]

COMMIT "-": only cuts, to be looked at before the pack is built. CLIPS: names
of the clips to lay out in pictures (strips.py), by commas.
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
with open(f'{top}/build_crops.txt', 'w', encoding='utf-8') as f:
    subprocess.run([sys.executable, f'{top}/cut2/crop_covers.py',
                    f'{top}/cut2', f'{top}/cut2/crops.json'], env=env,
                   stdout=f, stderr=subprocess.STDOUT, creationflags=QUIET)
with open(f'{top}/cut2/night.txt', encoding='utf-8') as f:
    last = f.read().split('\n')[-2]
say('finish: ' + last)
# The sheets to look at: made here, so nobody has to ask for them.
LOOK = ('e42_0303,e43_0427,e44_1401,e44_1458,e44_2238,e45_2155,e45_2252,'
        'e46_1801,e48_1510,e48_1604,e48_0534,e50_1258,e04_0424,e18_0457,'
        'e01_0613,e01_1830,e07_0516,e10_1151')
if len(sys.argv) > 3:
    LOOK = sys.argv[3]
c = f'{top}/cut2'
with open(f'{top}/build_sheets.txt', 'w', encoding='utf-8') as f:
    for a in ([f'{c}/bleach_cover_sheet.py', f'{c}/covers.json',
               f'{c}/all/files', f'{c}/covers_sheet'],
              [f'{c}/strips.py', c, LOOK]):
        subprocess.run([sys.executable, *a], env=env, stdout=f,
                       stderr=subprocess.STDOUT, creationflags=QUIET)
say('finish: sheets')
if commit == '-':
    # Everybody's pictures and the new voices, as they came out.
    subprocess.run([sys.executable, f'{c}/look.py', c, f'{c}/look_plan2.json',
                    f'{c}/media_look.json'], env=env, creationflags=QUIET)
    say('finish: cut, not built')
elif last.endswith('all done'):
    subprocess.run([sys.executable, '-X', 'utf8', f'{top}/build_here.py', top,
                    commit], env=env, creationflags=QUIET)
