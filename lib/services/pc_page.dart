/// The page a computer's browser shows (see pc_link.dart). All in one
/// piece: it works without internet.
const pcPage = r'''<!DOCTYPE html>
<html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Notty</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#15171c;color:#e8eaed;font:16px/1.45 system-ui,"Segoe UI",sans-serif}
main{max-width:720px;margin:0 auto;padding:32px 20px 64px}
h1{font-size:26px;margin:0 0 4px}h2{font-size:18px;margin:36px 0 8px}
.dim{color:#9aa0a6}[hidden]{display:none!important}
input[type=text]{font-size:30px;letter-spacing:8px;width:220px;padding:10px 14px;border-radius:10px;border:1px solid #4a4f59;background:#1f2229;color:inherit}
button,.btn{font:inherit;font-weight:600;padding:10px 18px;border-radius:10px;border:0;background:#8ab4f8;color:#10131a;cursor:pointer;text-decoration:none;display:inline-block}
button.flat{background:none;color:#8ab4f8;padding:6px 8px}
:focus-visible{outline:3px solid #fff;outline-offset:2px}
#drop{border:2px dashed #4a4f59;border-radius:16px;padding:44px 20px;text-align:center;margin-top:20px}
#drop.over{border-color:#8ab4f8;background:#1d2430}
.f{padding:12px 0;border-bottom:1px solid #2a2e36}
.r{display:flex;gap:12px;align-items:center}.r>span:first-child{flex:1;min-width:0;overflow-wrap:anywhere}
progress{width:100%;height:8px;margin-top:8px;accent-color:#8ab4f8}
#err{color:#f28b82}
</style></head><body><main>
<h1>Notty</h1>
<section id="enter"><p class="dim">Введите код, который показан на телефоне.</p>
<form id="form"><input id="code" type="text" inputmode="numeric" maxlength="7" autocomplete="off" aria-label="Код с телефона" autofocus>
<p><button>Войти</button></p></form><p id="err" role="alert"></p></section>
<section id="work" hidden>
<p class="dim">Файлы идут прямо на телефон по вашему Wi-Fi, не через интернет. Не закрывайте эту страницу, пока идёт передача.</p>
<div id="drop"><p>Перетащите сюда файлы или папки</p><button id="pick">Выбрать файлы</button> <button id="pickdir">Выбрать папку</button><input id="files" type="file" multiple hidden><input id="dir" type="file" webkitdirectory multiple hidden></div>
<div id="up"></div>
<h2>С телефона на компьютер</h2><div id="down"></div>
</section>
<section id="gone" hidden><p>Связь с телефоном закрыта. Откройте её на телефоне снова и обновите эту страницу.</p></section>
</main><script>
const $=i=>document.getElementById(i),PIECE=8<<20,wait=ms=>new Promise(r=>setTimeout(r,ms));
const mb=n=>n>=1073741824?(n/1073741824).toFixed(1).replace('.',',')+' ГБ':n>=1048576?Math.round(n/1048576)+' МБ':Math.max(1,Math.round(n/1024))+' КБ';
const left=s=>s<60?'меньше минуты':s<3600?Math.ceil(s/60)+' мин':Math.floor(s/3600)+' ч '+Math.round(s%3600/60)+' мин';
let queue=[],busy=false,misses=0,shown='';
function show(id){for(const s of['enter','work','gone'])$(s).hidden=s!==id}
async function list(){
 let r;try{r=await fetch('/list')}catch(e){if(++misses>5&&!busy&&!$('work').hidden)show('gone');return}
 misses=0;
 if(r.status===401){show('enter');return}
 if($('work').hidden)show('work');
 const t=await r.text();if(t===shown)return;shown=t;
 const box=$('down');box.textContent='';const fs=JSON.parse(t).files;
 if(!fs.length){const p=document.createElement('p');p.className='dim';p.textContent='Пока ничего. На телефоне нажмите «Отдать на компьютер».';box.append(p)}
 for(const f of fs){const d=document.createElement('div');d.className='f r';
  const n=document.createElement('span');n.textContent=f.name+' · '+mb(f.size);
  const a=document.createElement('a');a.className='btn';a.href='/get/'+f.id;a.textContent='Скачать';a.download=f.name;d.append(n,a);box.append(d)}
}
$('form').onsubmit=async e=>{e.preventDefault();$('err').textContent='';
 try{const r=await fetch('/enter',{method:'POST',body:$('code').value});
  if(r.ok){show('work');list()}else{$('err').textContent='Код не подошёл. Посмотрите на телефон: он мог смениться.';$('code').select()}
 }catch(e){$('err').textContent='Телефон не отвечает'}};
// The folder a file lay in, without its name.
const dirOf=f=>f.dir||(f.webkitRelativePath||'').split('/').slice(0,-1).join('/');
function add(files){for(const f of files){if(f.name==='.DS_Store'||f.name==='Thumbs.db'||f.name==='desktop.ini')continue;
 const d=document.createElement('div');d.className='f';const r=document.createElement('div');r.className='r';
 const n=document.createElement('span');n.textContent=(dirOf(f)?dirOf(f)+'/':'')+f.name+' · '+mb(f.size);
 const s=document.createElement('span');s.className='dim';s.textContent='в очереди';
 const x=document.createElement('button');x.className='flat';x.textContent='Отменить';
 const p=document.createElement('progress');p.max=1;p.value=0;
 const u={f,s,p,x,off:false};x.onclick=()=>{u.off=true;s.textContent='отменено';x.remove();p.remove();if(u.q)u.q.abort()};
 r.append(n,s,x);d.append(r,p);$('up').append(d);queue.push(u)}
 run()}
function put(u,id,from,part,step){return new Promise((ok,no)=>{const q=u.q=new XMLHttpRequest();
 q.open('PUT','/put/'+id+'?from='+from);q.timeout=120000;
 q.upload.onprogress=e=>step(from+e.loaded);
 q.onload=()=>q.status===200||q.status===409?ok(JSON.parse(q.responseText).have):no(q.status);
 q.onerror=q.ontimeout=q.onabort=()=>no(0);q.send(part)})}
async function send(u){const f=u.f;let t0=0,b0=0;
 while(!u.off){try{
  const r=await fetch('/have',{method:'POST',body:JSON.stringify({name:f.name,size:f.size,time:f.lastModified,folder:dirOf(f)})});
  if(r.status===507){u.s.textContent='на телефоне не хватает места';u.x.remove();return}
  if(r.status===401){show('enter');await wait(2000);continue}
  if(!r.ok)throw 0;
  let{id,have}=await r.json();t0=Date.now();b0=have;
  const step=n=>{if(u.off)return;u.p.value=f.size?n/f.size:1;const s=(Date.now()-t0)/1000,v=(n-b0)/s;
   u.s.textContent=Math.floor(n/f.size*100)+'%'+(s>2&&v>0?' · '+mb(v)+'/с · осталось '+left((f.size-n)/v):'')};
  while(have<f.size&&!u.off)have=await put(u,id,have,f.slice(have,have+PIECE),step);
  if(u.off)return;
  u.p.value=1;u.s.textContent='готово, продолжайте на телефоне';u.x.remove();return
 }catch(e){if(u.off)return;
  // The file itself may be gone or changed on the computer.
  try{if(f.size)await f.slice(0,1).arrayBuffer()}catch(_){u.s.textContent='файл не читается, выберите его снова';u.x.remove();return}
  u.s.textContent='связь прервалась, продолжу сам…';await wait(1500)}}
}
async function run(){if(busy)return;busy=true;while(queue.length){const u=queue.shift();if(!u.off)await send(u)}busy=false}
$('pick').onclick=()=>$('files').click();$('files').onchange=e=>{add([...e.target.files]);e.target.value=''};
$('pickdir').onclick=()=>$('dir').click();$('dir').onchange=$('files').onchange;
// Folders dropped are gone through whole.
async function walk(e,dir,out){
 if(e.isFile){try{const f=await new Promise((a,b)=>e.file(a,b));f.dir=dir;out.push(f)}catch(_){}return}
 const r=e.createReader(),at=(dir?dir+'/':'')+e.name;
 for(;;){const l=await new Promise((a,b)=>r.readEntries(a,b)).catch(()=>[]);if(!l.length)return;for(const x of l)await walk(x,at,out)}}
async function dropped(t){
 const es=[...t.items||[]].map(i=>i.webkitGetAsEntry&&i.webkitGetAsEntry()).filter(Boolean);
 if(!es.length)return add([...t.files]);
 const out=[];for(const e of es)await walk(e,'',out);add(out)}
for(const t of['dragover','dragleave','drop'])addEventListener(t,e=>{e.preventDefault();$('drop').classList.toggle('over',t==='dragover');
 if(t==='drop'&&!$('work').hidden)dropped(e.dataTransfer)});
addEventListener('beforeunload',e=>{if(busy)e.preventDefault()});
list();setInterval(list,3000);
</script></body></html>
''';
