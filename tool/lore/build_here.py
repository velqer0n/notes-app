"""Builds the pack on the computer that cut the episodes.

    python -X utf8 build_here.py BLEACH COMMIT [only-gather | only-import]

BLEACH is the folder with cut2/ (what was cut), pack_img/ (pictures of the
wiki) and build_env/ (Flutter and git). Takes the project as COMMIT has it,
gathers what the lists name into one folder by links (nothing is copied, no
space is taken), stops if a file is missing, and writes out/Блич_ТКВ.notty (the whole)
and out/Блич_ТКВ_дополнение.notty (only what the pack before it, BLEACH/
Блич_ТКВ.notty, had not). Then puts the small one over that pack on a copy:
nothing of the user's may be lost; and the whole one on a clean one.
only-import: the packs are ready, only the trial of putting it over is run,
with the app of COMMIT.
Progress: BLEACH/build.txt.
"""
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request
import zipfile

top, commit = os.path.abspath(sys.argv[1]), sys.argv[2]
# Newer lists that came while finish.py was still cutting: their commit.
only_import = sys.argv[3:] == ['only-import']
if os.path.exists(f'{top}/build_commit.txt') and not only_import:
    with open(f'{top}/build_commit.txt', encoding='utf-8-sig') as f:
        commit = f.read().strip() or commit
env_dir, cut = f'{top}/build_env', f'{top}/cut2'
src = f'{env_dir}/src/notes-app-{commit}'
media = f'{top}/pack_media'
QUIET = getattr(subprocess, 'CREATE_NO_WINDOW', 0)


def say(t):
    with open(f'{top}/build.txt', 'a', encoding='utf-8') as f:
        f.write(time.strftime('%d.%m %H:%M ') + t + '\n')


def run(cmd, log, **kw):
    say(f'start {log}, free {shutil.disk_usage(top).free / 1e9:.1f} GB')
    with open(f'{top}/{log}', 'w', encoding='utf-8') as f:
        r = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT,
                           stdin=subprocess.DEVNULL, creationflags=QUIET, **kw)
    say(f'done {log} {r.returncode}')
    if r.returncode:
        sys.exit(1)


def put(a, b):
    """The file under another name; the newer cut takes the old one's place."""
    if os.path.exists(b):
        if os.path.samefile(a, b):
            return
        os.remove(b)
    os.link(a, b)


def without_pdf(src, flutter, env):
    """The library that shows PDF files is made by a C compiler when a test
    starts, and there is none here. A pack has no PDF: a copy of the package
    without that step takes its place, in this folder of the project only."""
    own = f'{src}/no_pdf/pdfium_dart'
    if os.path.exists(f'{src}/pubspec_overrides.yaml'):
        return
    run([flutter, 'pub', 'get'], 'build_get.txt', cwd=src, env=env)
    with open(f'{src}/.dart_tool/package_config.json', encoding='utf-8') as f:
        at = [p['rootUri'] for p in json.load(f)['packages']
              if p['name'] == 'pdfium_dart']
    if not at:
        return
    shutil.rmtree(own, ignore_errors=True)
    shutil.copytree(
        urllib.request.url2pathname(urllib.parse.urlparse(at[0]).path), own,
        ignore=shutil.ignore_patterns('hook', 'test', 'example'))
    with open(f'{own}/pubspec.yaml', encoding='utf-8') as f:
        spec = f.read()
    with open(f'{own}/pubspec.yaml', 'w', encoding='utf-8') as f:
        f.write(spec.replace('resolution: workspace\n', ''))
    with open(f'{src}/pubspec_overrides.yaml', 'w', encoding='utf-8') as f:
        f.write('dependency_overrides:\n  pdfium_dart:\n'
                '    path: no_pdf/pdfium_dart\n')
    # A test does not look at the overrides by itself.
    run([flutter, 'pub', 'get'], 'build_get.txt', cwd=src, env=env)
    with open(f'{src}/.dart_tool/package_config.json', encoding='utf-8') as f:
        if 'no_pdf/pdfium_dart' not in f.read():
            say('the package without PDF did not take its place')
            sys.exit(1)


if not os.path.isdir(src):
    os.makedirs(f'{env_dir}/src', exist_ok=True)
    z = f'{env_dir}/src/{commit}.zip'
    urllib.request.urlretrieve(
        f'https://github.com/velqer0n/notes-app/archive/{commit}.zip', z)
    with zipfile.ZipFile(z) as f:
        f.extractall(f'{env_dir}/src')
    os.remove(z)
    say('project ' + commit)

if only_import:
    env = dict(os.environ)
    env['PATH'] = os.pathsep.join(
        [os.path.normpath(f'{env_dir}/git/cmd'),
         os.path.normpath(f'{env_dir}/flutter/bin'), env['PATH']])
    env['OLD_PACK'] = f'{top}/Блич_ТКВ.notty'
    env['NEW_PACK'] = f'{top}/out/Блич_ТКВ_дополнение.notty'
    without_pdf(src, os.path.normpath(f'{env_dir}/flutter/bin/flutter.bat'),
                env)
    run([os.path.normpath(f'{env_dir}/flutter/bin/flutter.bat'), 'test',
         'tool/bleach_import_test.dart'], 'build_import.txt', cwd=src, env=env)
    say('import: all is kept')
    sys.exit(0)

data = f'{src}/tool/lore/bleach'


def load(n):
    with open(f'{data}/{n}.json', encoding='utf-8') as f:
        return json.load(f)


for x in ('files', 'video', 'audio', 'anim'):
    os.makedirs(f'{media}/{x}', exist_ok=True)
missing = []
for m in load('moments'):
    for x in m.get('frames', []):
        n = x.replace('@', '_').replace(':', '-') + '.jpg'
        a = f'{cut}/all/files/{n}'
        put(a, f'{media}/files/{n}') if os.path.exists(a) else missing.append(n)
for x in load('crops'):
    n = x.replace('@', '_').replace(':', '-') + '.jpg'
    a = f'{cut}/all/files/{n}'
    put(a, f'{media}/files/{n}') if os.path.exists(a) else missing.append(n)
for v in load('voices'):
    a = f'{cut}/all/audio/{v["name"]}'
    if os.path.exists(a):
        put(a, f'{media}/audio/{v["name"]}')
    else:
        missing.append(v['name'])
where = {}
for g in os.listdir(cut):
    p = f'{cut}/{g}/video'
    if g.startswith('clips_') and os.path.isdir(p):
        for n in os.listdir(p):
            where.setdefault(n, f'{p}/{n}')
for c in load('clips'):
    n = c['name'] + '.mp4'
    put(where[n], f'{media}/video/{n}') if n in where else missing.append(n)

# The rest comes from the wiki: a note with nothing cut shows it still.
old = f'{top}/pack_img'
for n in os.listdir(old):
    if os.path.isfile(f'{old}/{n}'):
        put(f'{old}/{n}', f'{media}/{n}')
for sub in ('files', 'anim', 'audio'):
    for n in os.listdir(f'{old}/{sub}') if os.path.isdir(f'{old}/{sub}') else ():
        b = f'{media}/{sub}/{n}'
        if os.path.isfile(f'{old}/{sub}/{n}') and not os.path.exists(b):
            put(f'{old}/{sub}/{n}', b)

# Wiki pictures a note still shows: the same frames of the user's episodes,
# found by the match, stand in for the ones never downloaded.
for n in ('characters', 'techniques', 'events', 'orgs'):
    for x in load(n):
        for i in x.get('imgs') or []:
            if i == 'wiki' or i.startswith('anim:') or '@' in i:
                continue
            i = i.rsplit('.', 1)[0] + '.jpg'
            a, b = f'{top}/match/frames/{i}', f'{media}/files/{i}'
            if not os.path.exists(b) and os.path.exists(a):
                put(a, b)

size = sum(os.path.getsize(f'{media}/video/{c["name"]}.mp4')
           for c in load('clips') if c['name'] + '.mp4' in where)
say(f'gathered, clips {size / 1e9:.2f} GB, missing {len(missing)}: '
    + ' '.join(missing[:40]))
if len(sys.argv) > 3:
    sys.exit(0)
if missing:
    sys.exit(1)

env = dict(os.environ)
env['PATH'] = os.pathsep.join(
    [os.path.normpath(f'{env_dir}/git/cmd'),
     os.path.normpath(f'{env_dir}/flutter/bin'), env['PATH']])
env['BLEACH_IMG'] = media
env['PACK_OUT'] = f'{top}/out/Блич_ТКВ.notty'
os.makedirs(f'{top}/out', exist_ok=True)
run([sys.executable, '-X', 'utf8', f'{src}/tool/lore/attach_media.py', data,
     media], 'build_attach.txt')
# Known before the long packing, not in the middle of it.
new, gone = load('media'), []
for n, key in (('characters', 'ch'), ('techniques', 'te'), ('events', 'ev'),
               ('orgs', '')):
    for x in load(n):
        if key and any((new.get(f'{key}:{x["id"]}') or {}).get(k)
                       for k in ('imgs', 'clips')):
            continue
        for i in x.get('imgs') or []:
            if i != 'wiki':
                p = (f'anim/{i[5:]}.webp' if i.startswith('anim:')
                     else f'files/{i.rsplit(".", 1)[0]}.jpg')
                if '@' not in i and not os.path.exists(f'{media}/{p}'):
                    gone.append(p)
    for x in load(n):
        for a in x.get('audio') or []:
            if not os.path.exists(f'{media}/audio/{a["name"]}'):
                gone.append(f'audio/{a["name"]}')
if gone:
    say('no file: ' + ' '.join(sorted(set(gone))))
    sys.exit(1)
run([sys.executable, '-X', 'utf8', f'{src}/tool/lore/check_data.py', data],
    'build_check.txt', cwd=f'{src}/tool/lore')
# What the user has: the small pack corrects that one. The new pack takes its
# place in out/, so it is set aside first, and stays until the next is taken.
old_pack = f'{top}/Блич_ТКВ.notty'
if not os.path.exists(old_pack) and os.path.exists(env['PACK_OUT']):
    os.replace(env['PACK_OUT'], old_pack)
    say('the pack before this one: set aside')
fix = f'{top}/out/Блич_ТКВ_дополнение.notty'
env['OLD_PACK'], env['NEW_PACK'], env['FIX_OUT'] = old_pack, fix, fix
flutter = os.path.normpath(f'{env_dir}/flutter/bin/flutter.bat')
without_pdf(src, flutter, env)
for t in ('names', 'pack', 'import'):
    run([flutter, 'test', f'tool/bleach_{t}_test.dart'], f'build_{t}.txt',
        cwd=src, env=env)
    if t == 'pack':
        for x in (env['PACK_OUT'], fix):
            say(f'{os.path.basename(x)} {os.path.getsize(x) / 1e9:.2f} GB')
# The whole pack by itself, as on a phone that has none.
env['OLD_PACK'] = env['NEW_PACK'] = env['PACK_OUT']
run([flutter, 'test', 'tool/bleach_import_test.dart'], 'build_whole.txt',
    cwd=src, env=env)
say('all done')
