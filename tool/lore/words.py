"""assets/say/words.txt.gz: ordinary Russian words, so that «Сначала» at the
start of a sentence is not taken for somebody's name (lib/data/speech.dart).

    pip install pymorphy3 wordfreq && python3 -I words.py OUT DIR

DIR holds nouns.csv, verbs.csv, adjectives.csv, others.csv of
github.com/Badestrand/russian-dictionary: which vowel is stressed. The number
of that vowel, from 0, ends the line; none where it may be two («замок»).

A word that may be a first name (Роза, Лев) is left out. '!' after it = no thing or
quality at all (a verb, an adverb): never a nickname either."""
import collections
import csv
import gzip
import re
import sys

import pymorphy3
import wordfreq

morph = pymorphy3.MorphAnalyzer()
out = {}
for w in wordfreq.iter_wordlist('ru', wordlist='best'):
    if wordfreq.zipf_frequency(w, 'ru') < 1.8:
        break
    if not re.fullmatch('[а-яё]{2,}(?:-[а-яё]+)*', w) or not morph.word_is_known(w):
        continue
    ps = morph.parse(w)
    if any({'Name', 'Patr'} & set(p.tag.grammemes) for p in ps):
        continue
    thing = any(p.tag.POS in ('NOUN', 'ADJF', 'ADJS', 'PRTF') for p in ps)
    k = w.replace('ё', 'е')
    out[k] = out.get(k, False) or thing
V = 'аеиоуыэюя'
# Words of every page the dictionary lacks or gives two ways.
BY_HAND = '''
глаза1 руки0 ноги0 губы0 щеки0 рожу0 рожа0 вода1 двери0 полу1 волос1 минут1 большим1 села0 коротко0
сестры1 запах0 урок1 коробку1 слезы0 глубоко2 трусы1 подстерегало3 головы0 пряди0 кружку0 кружки0
него1 нее1 нему1 нечем0 одна1 одно1 одну1 одной1 одного2 одном1 одним1 одними1
одних1 буду0 будешь0 будет0 будут0 зачем1 обе0 обеими1 кого1 ваша0 ваше0
вашей0 вашем0 вашу0 наша0 наше0 наши0 нашу0 собой1 ею1 ними0 ими0 вами0 нами0
мною1 тобою1 тобой1 мной0 посреди2 нежнее1 крепче0 страшнее1 потуже1 пяти1
семи1 двадцати2 захотелось2 фыркнул0 потом1 уже1 после0 второй1 больно0 мало0
помочь1 начал0 поднял0 поднялся2 замер0 пошло1 пошли1 тупик1 мою1 мое1 моя1
твоя1 твое1 твою1 свою1 свое1 своя1 своей1 своего2 моего2 твоего2 самом0
сучка0 сучки0 сучку0 сучкой0 шалава1 шалавы1 шалаву1 потаскуха2 брехливая1
лицемерка2 врастопырку2 страпон1 шмара0 шмары0 шлюха0 шлюхи0 шлюху0 шлюхой0
дура0 дурочка0 мразь0 подстилка1 тварь0 тварина1 рабыня1 рабыни1 госпожа2
госпожу2 госпожой2 госпоже2 дрянь0 выебанная0 выеби0 ебаная1 блядина0 соска0
сосалка1 отстояла2 трусики0 трусиков0 чулок1 чулки1 анал1 оральный1
вульгарная1 похотливая1 послушная1 покорная1 течная0 грязная0 каштановые2
подъюбник1 обвязка1 обвязку1 придерживая1 проверяя2 открывая2 доспехов1
койотов1 когда1 чтобы0 если0 также0 тоже0 очень0 только0 просто0 опять1 меня1
тебя1 себя1 мне0 тебе1 себе1 она1 они1 оно1 его1 ее1 ему1 этого0 этому0 того1
тому1 самая0 такая1 такой1 такие1 какая1 какой1 какие1 сама1 сами0 само1
'''
stress = collections.defaultdict(set)
SKIP = ('bare', 'translations_en', 'translations_de', 'gender', 'partner', 'animate', 'aspect')
for name in ('nouns', 'verbs', 'adjectives', 'others'):
    with open(f'{sys.argv[2]}/{name}.csv', encoding='utf-8') as f:
        for row in csv.DictReader(f, delimiter='\t', quoting=csv.QUOTE_NONE):
            for k, cell in row.items():
                if k is None or k in SKIP or not isinstance(cell, str):
                    continue
                for x in re.split(r'[,;/ ]+', cell.lower()):
                    x = x.strip('*()!?.-')
                    if not re.fullmatch(r"[а-яё'-]+", x):
                        continue
                    b = x.replace("'", '')
                    at = [i for i, c in enumerate(b) if c in V + 'ё']
                    if len(at) < 2:
                        continue
                    if 'ё' in b:
                        n = at.index(b.index('ё'))
                    elif x.count("'") == 1 and x.index("'") - 1 in at:
                        n = at.index(x.index("'") - 1)
                    else:
                        continue
                    stress[b.replace('ё', 'е')].add(n)
for x in BY_HAND.split():
    stress[x[:-1]] = {int(x[-1])}
    out.setdefault(x[:-1], True)


def line(w, thing):
    n = stress.get(w, ())
    many = sum(c in V for c in w) > 1
    return w + ('' if thing else '!') + (str(min(n)) if many and len(n) == 1 else '')


text = '\n'.join(line(w, t) for w, t in sorted(out.items()))
with open(sys.argv[1], 'wb') as f:
    f.write(gzip.compress(text.encode(), 9, mtime=0))
print(len(out), 'words')
