import json,sys,os,urllib.request,urllib.parse,time,re
d=sys.argv[1]; out=sys.argv[2]; os.makedirs(out,exist_ok=True)
titles=set()
# A person on a shared wiki page (the first captains, Nimaiya's helpers):
# their own picture from their block there, not the page's one for all.
own={}
for f in ['characters','techniques','orgs']:
    for x in json.load(open(f'{d}/{f}.json')):
        if x.get('wiki'):
            if x.get('portrait'): own[x['wiki']]=x['portrait']
            else: titles.add(x['wiki'])
titles=sorted(titles); found={}
def get(p):
    p.update(format='json',formatversion='2')
    u='https://bleach.fandom.com/api.php?'+urllib.parse.urlencode(p)
    return json.load(urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'notes-lore-builder/1.0'}),timeout=30))
for i in range(0,len(titles),40):
    r=get(dict(action='query',titles='|'.join(titles[i:i+40]),redirects=1,prop='pageimages',piprop='thumbnail',pithumbsize=600))
    norm={n['to']:n['from'] for n in r['query'].get('redirects',[])}
    nm={n['to']:n['from'] for n in r['query'].get('normalized',[])}
    for p in r['query']['pages']:
        t=p['title']; src=norm.get(t,t); src=nm.get(src,src)
        if 'thumbnail' in p: found[src]=p['thumbnail']['source']
missing=[t for t in titles if t not in found]
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); os.chdir(os.path.dirname(os.path.abspath(__file__)))
from wiki_fetch import wikitext
for t in missing:
    w=wikitext(t)
    m=re.search(r'\|\s*image\s*=\s*(?:\[\[(?:File|Image):)?([^|\]\n<]+\.(?:png|jpe?g|gif|webp))',w,re.I) or re.search(r'\[\[(?:File|Image):([^|\]]+)',w)
    if not m: continue
    r=get(dict(action='query',titles='File:'+m.group(1).strip(),prop='imageinfo',iiprop='url',iiurlwidth=600))
    for p in r['query']['pages']:
        ii=p.get('imageinfo')
        if ii: found[t]=ii[0].get('thumburl') or ii[0]['url']
for t,f in own.items():
    r=get(dict(action='query',titles='File:'+f,prop='imageinfo',iiprop='url',iiurlwidth=600))
    for p in r['query']['pages']:
        ii=p.get('imageinfo')
        if ii: found[t]=ii[0].get('thumburl') or ii[0]['url']
titles=sorted(set(titles)|set(own))
print('found',len(found),'missing',[t for t in titles if t not in found])
idx={}
for t,u in found.items():
    m=re.search(r'\.(png|jpe?g|gif|webp)',u,re.I)
    fn=re.sub(r'[^A-Za-z0-9]+','_',t)+'.'+(m.group(1).lower() if m else 'png')
    path=os.path.join(out,fn)
    if not os.path.exists(path):
        urllib.request.urlretrieve(u,path) if False else open(path,'wb').write(urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'notes-lore-builder/1.0'}),timeout=60).read())
    idx[t]=fn
json.dump(idx,open(os.path.join(out,'index.json'),'w'),ensure_ascii=False,indent=1)
print('saved',len(idx))
