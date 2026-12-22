"""One spelling for every name of the lore: names.json maps the spelling
used on the cards to the others met in the texts. Rewrites the JSON files
and the marks of the episodes in place; the other spellings stay findable
as `aliases` of the character.

    python3 -I tool/lore/names.py tool/lore/bleach [--check]
"""
import json, os, re, sys


def table(d):
    t = json.load(open(os.path.join(d, 'names.json')))
    pairs = [(v, k) for k, l in t.items() for v in l]
    pairs.sort(key=lambda p: -len(p[0]))
    # A name starts a word; its ending (падеж) stays as it is.
    # A trailing $ asks for the whole word («Вайзол$»).
    return [
        (
            re.compile(
                r'(?<![А-Яа-яЁё])'
                + re.escape(v.rstrip('$'))
                + (r'(?![а-яё])' if v.endswith('$') else '')
            ),
            k,
        )
        for v, k in pairs
    ]


def fix(s, pairs):
    for r, k in pairs:
        s = r.sub(k, s)
    return s


def walk(x, pairs, key=''):
    if key == 'aliases':
        return x
    if isinstance(x, str):
        return fix(x, pairs)
    if isinstance(x, list):
        return [walk(e, pairs, key) for e in x]
    if isinstance(x, dict):
        return {fix(k, pairs): walk(v, pairs, k) for k, v in x.items()}
    return x


def files(d):
    for f in ('characters', 'techniques', 'events', 'orgs', 'tiers', 'moments', 'clips'):
        yield os.path.join(d, f + '.json')
    m = os.path.join(d, 'moments')
    for f in sorted(os.listdir(m)):
        if f.endswith('.tsv'):
            yield os.path.join(m, f)


def dump(p, x):
    with open(p, 'w', encoding='utf-8') as f:
        json.dump(x, f, ensure_ascii=False, indent=1)
        f.write('\n')


def main():
    d, check = sys.argv[1], '--check' in sys.argv
    pairs, bad = table(d), 0
    for p in files(d):
        s = open(p, encoding='utf-8').read()
        if p.endswith('.json'):
            old = json.loads(s)
            new = walk(old, pairs)
            if new != old:
                bad += 1
                if not check:
                    dump(p, new)
        else:
            t = fix(s, pairs)
            if t != s:
                bad += 1
                if not check:
                    open(p, 'w', encoding='utf-8').write(t)
        if check and bad:
            print('spelling:', p)
    print(('differ' if check else 'rewritten') + ':', bad)
    if check and bad:
        sys.exit(1)


if __name__ == '__main__':
    main()
