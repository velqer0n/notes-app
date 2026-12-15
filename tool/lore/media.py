# Downloads every picture the lore JSON names in "imgs" into OUT:
#   wiki files (Ep367….png)  -> OUT/files/<name>.jpg, at most 1280 px wide
#   "anim:<name>"            -> OUT/anim/<name>.webp, cut from anim.json
# anim.json: [{name, src, start, dur}], src = mp4 URL or "sakuga:<post id>".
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


wanted = []
for f in ['orgs', 'characters', 'techniques', 'events']:
    for x in json.load(open(f'{d}/{f}.json')):
        wanted += [i for i in x.get('imgs') or [] if i not in wanted]

files = [i for i in wanted if not i.startswith('anim:')]
os.makedirs(f'{out}/files', exist_ok=True)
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
        raw = f'{out}/files/_raw'
        open(raw, 'wb').write(fetch(ii[0]['url']))
        dst = f'{out}/files/{name.rsplit(".", 1)[0]}.jpg'
        subprocess.run(['convert', raw + '[0]', '-resize', '1280x1280>', '-quality', '85', dst], check=True)
        os.remove(raw)
print('files', len(files))

spec = {a['name']: a for a in json.load(open(f'{d}/anim.json'))}
os.makedirs(f'{out}/anim/src', exist_ok=True)
for i in wanted:
    if not i.startswith('anim:'):
        continue
    a = spec[i[5:]]
    dst = f'{out}/anim/{a["name"]}.webp'
    if os.path.exists(dst):
        continue
    src = a['src']
    if src.startswith('sakuga:'):
        post = json.loads(fetch('https://www.sakugabooru.com/post.json?tags=id:' + src[7:]))
        src = post[0]['file_url']
    mp4 = f'{out}/anim/src/{a["name"]}.mp4'
    if not os.path.exists(mp4):
        open(mp4, 'wb').write(fetch(src))
    cut = ['-ss', str(a['start'])] + (['-t', str(a['dur'])] if a['dur'] else [])
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', *cut, '-i', mp4,
                    '-vf', 'fps=15,scale=540:-2:flags=lanczos', '-an',
                    '-c:v', 'libwebp_anim', '-q:v', '55', '-compression_level', '6',
                    '-loop', '0', dst], check=True)
print('anim', len(spec))
