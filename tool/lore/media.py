# Downloads every picture the lore JSON names in "imgs" into OUT:
#   wiki files (Ep367….png)  -> OUT/files/<name>.jpg, the original file,
#                               at most 1920 px wide, JPEG quality 92
#   names in extra.json      -> OUT/files/<name>.jpg too: {"name", "url"}
#                               (a picture elsewhere, e.g. a Shikimori
#                               screenshot), {"name", "file"} (a wiki
#                               file) or {"name", "clip", "at"} (one
#                               frame of a clip, at that second); "crop":
#                               "WxH+X+Y" cuts a part (a face) out of it
#   "anim:<name>"            -> OUT/anim/<name>.webp, cut from anim.json
# anim.json: [{name, src, start, dur}], src = mp4 URL or "sakuga:<post id>".
#   sounds.json              -> OUT/audio/<name>: [{name, url, start, dur}],
#                               cut (dur 0 = to the end) and evened in loudness
# Needs ffmpeg (libwebp_anim) and ImageMagick's convert.
#   python3 -I tool/lore/media.py tool/lore/bleach OUT
import json, os, subprocess, sys, urllib.parse, urllib.request

d, out = sys.argv[1], sys.argv[2]
UA = {'User-Agent': 'notes-lore-builder/1.0'}


def fetch(u):
    req = urllib.request.Request(u, headers=UA)
    return urllib.request.urlopen(req, timeout=60).read()


def api(p):
    p.update(format='json', formatversion='2')
    return json.loads(fetch('https://bleach.fandom.com/api.php?' + urllib.parse.urlencode(p)))


# A note with frames or clips cut from the user's own episodes (media.json,
# tool/lore/attach_media.py, run first) shows only those: nothing from the
# internet is fetched for it.
own = json.load(open(f'{d}/media.json')) if os.path.exists(f'{d}/media.json') else {}
KEY = {'characters': 'ch', 'techniques': 'te', 'events': 'ev'}
wanted, heard = [], set()
for f in ['orgs', 'characters', 'techniques', 'events']:
    for x in json.load(open(f'{d}/{f}.json')):
        m = own.get(f'{KEY.get(f)}:{x["id"]}') or {}
        if m.get('imgs') or m.get('clips'):
            continue
        wanted += [i for i in x.get('imgs') or [] if i not in wanted]
        heard |= {a['name'] for a in x.get('audio') or []}

extra = {}
if os.path.exists(f'{d}/extra.json'):
    extra = {x['name']: x for x in json.load(open(f'{d}/extra.json'))}


def to_jpg(raw, dst):
    subprocess.run(['convert', raw + '[0]', '-resize', '1920x1920>', '-quality', '92', dst],
                   check=True)


def clip_url(src):
    if src.startswith('sakuga:'):
        post = json.loads(fetch('https://www.sakugabooru.com/post.json?tags=id:' + src[7:]))
        return post[0]['file_url']
    return src


os.makedirs(f'{out}/anim/src', exist_ok=True)


def clip_file(key, src):
    mp4 = f'{out}/anim/src/{key}.mp4'
    if not os.path.exists(mp4):
        open(mp4, 'wb').write(fetch(clip_url(src)))
    return mp4


files = [i for i in wanted if not i.startswith('anim:')]
os.makedirs(f'{out}/files', exist_ok=True)
# A file the site cuts off halfway (Shikimori does) does not stop the rest:
# it is named at the end and the exit code is 3, so the caller can try again
# later; everything already made is skipped on the next run.
failed = []


def attempt(label, fn, *a):
    try:
        fn(*a)
    except Exception as e:  # noqa: BLE001
        failed.append(label)
        print('failed', label, repr(e)[:200])


def one_extra(name):
    dst = f'{out}/files/{name.rsplit(".", 1)[0]}.jpg'
    if os.path.exists(dst):
        return
    x = extra[name]
    raw = f'{out}/files/_raw'
    if 'file' in x:  # a wiki file, e.g. to crop a face out of it
        r = api(dict(action='query', titles='File:' + x['file'], prop='imageinfo', iiprop='url'))
        url = r['query']['pages'][0]['imageinfo'][0]['url']
        open(raw, 'wb').write(fetch(url + ('&' if '?' in url else '?') + 'format=original'))
    elif 'url' in x:
        open(raw, 'wb').write(fetch(x['url']))
    else:
        mp4 = clip_file(x['clip'].replace(':', '_'), x['clip'])
        subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-ss', str(x['at']), '-i', mp4,
                        '-frames:v', '1', '-f', 'image2', '-c:v', 'png', raw], check=True)
    if 'crop' in x:  # "WxH+X+Y" of the source: a face out of a wide shot
        subprocess.run(['convert', raw + '[0]', '-crop', x['crop'], '+repage', raw + '.png'],
                       check=True)
        os.replace(raw + '.png', raw)
    to_jpg(raw, dst)
    os.remove(raw)


for name in [f for f in files if f in extra]:
    attempt(name, one_extra, name)
files = [f for f in files if f not in extra]
os.makedirs(f'{out}/files', exist_ok=True)


def one_file(name, url):
    raw = f'{out}/files/_raw'
    # The file as uploaded: without format=original the wiki serves a
    # recompressed WebP.
    open(raw, 'wb').write(fetch(url + ('&' if '?' in url else '?') + 'format=original'))
    to_jpg(raw, f'{out}/files/{name.rsplit(".", 1)[0]}.jpg')
    os.remove(raw)


todo = [f for f in files if not os.path.exists(f'{out}/files/{f.rsplit(".", 1)[0]}.jpg')]
for i in range(0, len(todo), 40):
    r = api(dict(action='query', titles='|'.join('File:' + f for f in todo[i:i + 40]),
                 prop='imageinfo', iiprop='url'))
    for p in r['query']['pages']:
        ii = p.get('imageinfo')
        name = p['title'].split(':', 1)[1].replace(' ', '_')
        if not ii:
            print('missing', name)
            continue
        attempt(name, one_file, name, ii[0]['url'])
print('files', len(files))

spec = {a['name']: a for a in json.load(open(f'{d}/anim.json'))}


def one_anim(a):
    dst = f'{out}/anim/{a["name"]}.webp'
    if os.path.exists(dst):
        return
    mp4 = clip_file(a['src'].replace(':', '_').replace('/', '_')[-60:], a['src'])
    cut = ['-ss', str(a['start'])] + (['-t', str(a['dur'])] if a['dur'] else [])
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', *cut, '-i', mp4,
                    # The clip's own size (480p), smoother and cleaner than
                    # before (was 540 px wide, 15 fps, quality 55).
                    '-vf', 'fps=20,scale=-2:480:flags=lanczos', '-an',
                    '-c:v', 'libwebp_anim', '-q:v', '78', '-compression_level', '6',
                    '-loop', '0', dst], check=True)


for i in wanted:
    if i.startswith('anim:'):
        attempt(i, one_anim, spec[i[5:]])
print('anim', len(spec))

os.makedirs(f'{out}/audio', exist_ok=True)
snd = json.load(open(f'{d}/sounds.json')) if os.path.exists(f'{d}/sounds.json') else []
snd = [a for a in snd if a['name'] in heard]


def one_sound(a):
    dst = f'{out}/audio/{a["name"]}'
    if os.path.exists(dst):
        return
    raw = f'{out}/audio/_raw'
    open(raw, 'wb').write(fetch(a['url']))
    cut = ['-ss', str(a.get('start', 0))] + (['-t', str(a['dur'])] if a.get('dur') else [])
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', *cut, '-i', raw,
                    '-af', 'loudnorm=I=-16:TP=-1.5', '-ar', '44100', '-ac', '2',
                    '-c:a', 'libmp3lame', '-b:a', '160k', dst], check=True)
    os.remove(raw)


for a in snd:
    attempt(a['name'], one_sound, a)
print('audio', len(snd))
if failed:
    print('not downloaded yet:', ', '.join(failed))
    sys.exit(3)
