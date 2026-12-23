"""Goes on with night.py after the computer was switched on again.

    pythonw resume.py            (from DIR/.., started when the user logs in)

Started by bleach_resume.cmd in the user's Startup folder; once everything is
cut and heard it deletes that file, so nothing stays behind. A computer that
goes down soon after the start three times in a row is left alone: delete
DIR/resume_starts.txt to let it try again.
"""
import os
import subprocess
import sys
import threading
import time

d = os.path.dirname(os.path.abspath(__file__))
starts = os.path.join(d, 'resume_starts.txt')
QUIET = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
SOON = 20 * 60


def say(t):
    with open(f'{d}/night.txt', 'a', encoding='utf-8') as f:
        f.write(time.strftime('%d.%m %H:%M ') + t + '\n')


def running():
    r = subprocess.run(['wmic', 'process', 'where', "name like 'python%'",
                        'get', 'commandline'], stdout=subprocess.PIPE,
                       creationflags=QUIET)
    return b'night.py' in r.stdout


def last():
    try:
        with open(f'{d}/night.txt', encoding='utf-8') as f:
            return f.read().split('\n')[-2]
    except (OSError, IndexError):
        return ''


def main(own, wait=180):
    bad = 0
    if os.path.exists(starts):
        with open(starts) as f:
            bad = int(f.read() or 0)
    if bad >= 3:
        say('resume: went down three times in a row, left alone')
        return
    time.sleep(wait)  # the drives and the clock come first
    if running():
        return
    with open(starts, 'w') as f:
        f.write(str(bad + 1))

    def held():
        with open(starts, 'w') as f:
            f.write('0')
    t = threading.Timer(SOON, held)
    t.daemon = True
    t.start()
    say('resume: started with the computer')
    env = dict(os.environ, PYTHONIOENCODING='utf-8')
    subprocess.run([sys.executable, f'{d}/night.py', d], env=env,
                   creationflags=QUIET)
    # It ended by itself: the computer has not gone down.
    held()
    if not last().endswith('all done'):
        return
    with open(f'{d}/run_hear_voices.txt', 'w', encoding='utf-8') as f:
        r = subprocess.run([sys.executable, f'{d}/hear_voices.py', d,
                            f'{d}/voices_heard.tsv'], stdout=f,
                           stderr=subprocess.STDOUT, env=env,
                           creationflags=QUIET)
    say(f'done hear_voices.py {r.returncode}')
    if r.returncode == 0 and os.path.exists(own):
        os.remove(own)
        say('resume: no longer needed, taken out of Startup')


if __name__ == '__main__':
    main(os.path.join(os.environ['APPDATA'], 'Microsoft', 'Windows',
                      'Start Menu', 'Programs', 'Startup',
                      'bleach_resume.cmd'))
