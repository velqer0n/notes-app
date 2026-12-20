"""Small in-app updates: for each APK of this build, a gzip copy (the full
download, about half the size) and bsdiff patches from the last releases
(the APK made from the installed one, a few MB), listed with their sizes
and SHA-256 in notty-<version>.json for the app.

    python3 tool/make_patches.py <build> <dir with notty-1.0.<build>-*.apk>

Old APKs come from the public notty-releases repository. A patch is kept
only when it is much smaller than the APK; whatever fails here only means
a bigger download, never a broken one: the app checks every SHA-256.
"""

import gzip
import hashlib
import json
import os
import sys
import urllib.request

import bsdiff4

REPO = 'velqer0n/notty-releases'
ABIS = ['arm64-v8a', 'armeabi-v7a', 'x86_64']
# How many earlier releases get a patch to this one: phones a version or
# two behind; older ones take the gzip copy.
BACK = 2


def sha(data):
    return hashlib.sha256(data).hexdigest()


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'notty-ci'})
    token = os.environ.get('GITHUB_TOKEN')
    if token and url.startswith('https://api.github.com/'):
        req.add_header('Authorization', f'Bearer {token}')
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def earlier(build):
    """Builds of the latest releases before this one, newest first."""
    rel = json.loads(get(f'https://api.github.com/repos/{REPO}/releases?per_page=20'))
    out = []
    for r in rel:
        tag = r.get('tag_name', '')
        try:
            n = int(tag.rsplit('.', 1)[1])
        except (IndexError, ValueError):
            continue
        if n < build:
            out.append(n)
    return sorted(set(out), reverse=True)


def main():
    build, where = int(sys.argv[1]), sys.argv[2]
    v = f'1.0.{build}'
    try:
        # PATCH_FROM=122,123: those builds, without asking GitHub (a check).
        given = os.environ.get('PATCH_FROM')
        old_builds = (
            [int(x) for x in given.split(',')] if given else earlier(build)[:BACK]
        )
    except Exception as e:  # no list: gzip copies only
        print('no release list:', e)
        old_builds = []
    manifest = {'build': build, 'apks': {}}
    for abi in ABIS:
        name = f'notty-{v}-{abi}.apk'
        path = os.path.join(where, name)
        if not os.path.exists(path):
            continue
        new = open(path, 'rb').read()
        entry = {'name': name, 'size': len(new), 'sha256': sha(new), 'patches': {}}
        gz = gzip.compress(new, compresslevel=9, mtime=0)
        if len(gz) < len(new) * 0.9:
            open(path + '.gz', 'wb').write(gz)
            entry['gz'] = {'name': name + '.gz', 'size': len(gz)}
        for ob in old_builds:
            ov = f'1.0.{ob}'
            url = f'https://github.com/{REPO}/releases/download/v{ov}/notty-{ov}-{abi}.apk'
            try:
                old = get(url)
            except Exception as e:
                print(f'{abi} {ov}: no old APK ({e})')
                continue
            patch = bsdiff4.diff(old, new)
            # Checked here as the app will: the patch must give this APK.
            if bsdiff4.patch(old, patch) != new:
                print(f'{abi} {ov}: patch does not give the APK, left out')
                continue
            if len(patch) > len(new) * 0.5:
                print(f'{abi} {ov}: patch {len(patch)} too big, left out')
                continue
            pname = f'notty-{v}-{abi}.from-{ob}.patch'
            open(os.path.join(where, pname), 'wb').write(patch)
            entry['patches'][str(ob)] = {
                'name': pname,
                'size': len(patch),
                'oldSize': len(old),
                'oldSha256': sha(old),
            }
            print(f'{abi} {ov} -> {v}: patch {len(patch)} of {len(new)}')
        manifest['apks'][abi] = entry
    out = os.path.join(where, f'notty-{v}.json')
    with open(out, 'w') as f:
        json.dump(manifest, f, indent=1)
    print(open(out).read())


if __name__ == '__main__':
    main()
