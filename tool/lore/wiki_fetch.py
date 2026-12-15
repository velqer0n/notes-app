import json,sys,urllib.request,urllib.parse,os,time
API='https://bleach.fandom.com/api.php'
def get(params):
    params.update(format='json',formatversion='2')
    u=API+'?'+urllib.parse.urlencode(params)
    for i in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'notes-lore-builder/1.0'}),timeout=30) as r: return json.load(r)
        except Exception as e: time.sleep(2*(i+1)); err=e
    raise err
def wikitext(title):
    fn='pages/'+title.replace('/','_')+'.wiki'
    if os.path.exists(fn): return open(fn).read()
    d=get(dict(action='parse',page=title,redirects=1,prop='wikitext'))
    t=d.get('parse',{}).get('wikitext','')
    os.makedirs('pages',exist_ok=True); open(fn,'w').write(t); return t
if __name__=='__main__':
    for t in sys.argv[1:]: print(t, len(wikitext(t)))
