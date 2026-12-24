"""Clips whose title quotes a line that is not in the clip but is close by.

    python quotes.py SCAN      (SCAN/eNN/subs.tsv, run in tool/lore)
"""
import json
import re
import sys
import difflib
S = sys.argv[1] + '/'
sec=lambda s:sum(float(x)*60**i for i,x in enumerate(reversed(s.split(':'))))
n=lambda s:re.sub(r'[^а-я]','',s.lower().replace('ё','е'))
M={m['clip']:m for m in json.load(open('bleach/moments.json')) if m.get('clip')}
C=json.load(open('bleach/clips.json'));sub={}
def score(q,t):
    if not t or not q: return 0
    s=difflib.SequenceMatcher(None,q,t,autojunk=False)
    return sum(b.size for b in s.get_matching_blocks() if b.size>2)/len(q)
for c in C:
    e=c['ep']
    if e not in sub: sub[e]=[(sec(p[0]),sec(p[1]),p[2]) for p in (l.rstrip('\n').split('\t') for l in open(f'{S}e{e:02d}/subs.tsv'))]
    a,b=sec(c['cut'][0][0]),sec(c['cut'][-1][1]); m=M[c['name']]; fa,fb=sec(m['from'])-5,sec(m['to'])+8
    for q in re.findall('«([^«»]{5,})',c['title']):
      for part in re.split(r'…|\.\.\.|! |\? ',q):
        k=n(part)
        if len(k)<6: continue
        r=[(score(k,n(x[2])),x) for x in sub[e] if x[1]>fa and x[0]<fb]
        ins=max([v for v,x in r if x[0]<b-.3 and x[1]>a+.3] or [0]); 
        out=max([(v,x) for v,x in r if not(x[0]<b-.3 and x[1]>a+.3)] or [(0,0)],key=lambda z:z[0])
        if out[0]>.6 and out[0]>ins+.15: print(c['name'],c['cut'][0],round(b-a),'|',part,'|',round(ins,2),round(out[0],2),out[1][0],out[1][1])
