#!/usr/bin/env python3
"""Журнал полных проверок: что смотреть тщательно, а что мельком.

  checks.py plan [коммит]        план: по журналу и переменам с прошлой проверки
                                 (с коммитом — ещё и что менялось после него)
  checks.py ok <область>…        проверено, ошибок нет
  checks.py bug <область> "что"  при проверке нашлась ошибка (её исправили)
"""
import datetime, fnmatch, json, pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[4]
LOG = ROOT / '.claude/skills/notty/references/checks.json'
CLEAN = 3  # столько чистых проверок подряд, чтобы дальше смотреть мельком


def git(*a):
    return subprocess.run(['git', '-C', str(ROOT), *a], capture_output=True,
                          text=True, check=True).stdout


def changed(since, globs):
    if not since:
        return None
    try:
        files = set(git('diff', '--name-only', since, '--', 'lib', 'android').split('\n'))
    except subprocess.CalledProcessError:
        # Короткая история без этого коммита: считать изменённым.
        return ['?']
    files |= {l[3:] for l in git('status', '--porcelain', '-uall', '--', 'lib', 'android').split('\n')}
    return sorted(f for f in files if f and any(fnmatch.fnmatch(f, g) for g in globs))


def judge(a, extra):
    """(уровень, почему): 0 — тщательно, 1 — обычно, 2 — мельком."""
    if a.get('always'):
        return 0, 'важное, всегда'
    if extra:
        return 0, f'менялось в этой версии: {len(extra)}'
    if not a['last']:
        return 0, 'ещё не проверялось по журналу'
    ch = changed(a['last'], a['files'])
    if ch:
        return 0, f'менялось с прошлой проверки: {len(ch)}'
    if a['clean'] == 0:
        return 0, 'в прошлый раз была ошибка'
    # Где ошибки повторялись, чистых проверок нужно больше.
    need = CLEAN + max(0, len(a['bugs']) - 1)
    if a['clean'] >= need:
        return 2, f"чисто подряд: {a['clean']}"
    return 1, f"чисто подряд: {a['clean']} из {need}"


def main():
    log = json.loads(LOG.read_text())
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'plan'
    if cmd == 'plan':
        base = sys.argv[2] if len(sys.argv) > 2 else None
        rows = sorted((*judge(a, changed(base, a['files'])), n) for n, a in log.items())
        for level, name in enumerate(('ТЩАТЕЛЬНО', 'ОБЫЧНО', 'МЕЛЬКОМ')):
            print(f'\n{name}')
            for lv, why, n in rows:
                if lv == level:
                    b = log[n]['bugs']
                    print(f'  {n} — {why}' + (f'; ошибок было {len(b)}' if b else ''))
        every = [g for a in log.values() for g in a['files']]
        lost = [f for f in git('ls-files', 'lib').split('\n')
                if f and not any(fnmatch.fnmatch(f, g) for g in every)]
        if lost:
            print('\nНи в одной области (дописать в checks.json):', *lost, sep='\n  ')
        return
    day = datetime.date.today().isoformat()
    head = git('rev-parse', '--short', 'HEAD').strip()
    names = sys.argv[2:] if cmd == 'ok' else sys.argv[2:3]
    if cmd not in ('ok', 'bug') or not names or (cmd == 'bug' and len(sys.argv) < 4):
        sys.exit(__doc__)
    for n in names:
        if n not in log:
            sys.exit(f'нет области «{n}»: {", ".join(log)}')
    for n in names:
        a = log[n]
        a['last'] = head
        a['day'] = day
        if cmd == 'ok':
            a['clean'] += 1
        else:
            a['clean'] = 0
            a['bugs'].append(f'{day}: {sys.argv[3]}')
    LOG.write_text(json.dumps(log, ensure_ascii=False, indent=1) + '\n')


main()
