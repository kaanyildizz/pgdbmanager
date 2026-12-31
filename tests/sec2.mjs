import { yanitla, kapat } from './pencere.mjs';
import fs from 'fs'; import { spawnSync } from 'child_process';
const PORT = process.env.PGPORT_TEST || '55432', A = ['-h', '127.0.0.1', '-p', PORT, '-U', 'demo', '-d', 'demo'];
const psql = sql => { fs.writeFileSync('x.sql', sql); const r = spawnSync(`${process.env.PGBIN || 'C:/Program Files/PostgreSQL/17/bin'}/psql`, [...A, '-qAt', '-v', 'ON_ERROR_STOP=1', '-f', 'x.sql'], { encoding: 'utf8', env: { ...process.env, PGCLIENTENCODING: 'UTF8' } }); return { ok: r.status === 0, out: r.stdout.trim(), err: r.stderr }; };
const pwned = () => (fs.readFileSync('pg.log', 'latin1').match(/PWNED/g) || []).length;
const w = ms => new Promise(r => setTimeout(r, ms));
const t = (await (await fetch(`http://127.0.0.1:${process.env.DEVTOOLS_TEST || 9333}/json`)).json()).find(x => x.type === 'page');
const s = new WebSocket(t.webSocketDebuggerUrl); await new Promise(r => s.onopen = r);
let n = 0, bad = 0; const p = {}, errs = [];
s.onmessage = m => { const d = JSON.parse(m.data); if (d.id) p[d.id](d.result ?? d.error); else if (d.method === 'Runtime.exceptionThrown') errs.push(d.params.exceptionDetails.exception?.description); else if (d.method === 'Log.entryAdded') errs.push(d.params.entry.text.slice(0, 160)); };
const c = (method, params = {}) => new Promise(r => { p[++n] = r; s.send(JSON.stringify({ id: n, method, params })); });
const js = async e => { const r = await c('Runtime.evaluate', { expression: `(async()=>{const ww=ms=>new Promise(r=>setTimeout(r,ms));${e}})()`, awaitPromise: true, returnByValue: true }); return r.exceptionDetails ? 'EXC ' + r.exceptionDetails.exception.description : r.result.value; };
const api = async (a, b = {}) => JSON.parse(await js(`try{return JSON.stringify(await api(${JSON.stringify(a)},${JSON.stringify(b)}))}catch(e){return JSON.stringify({error:e.message})}`));
const ok = (name, v, more = '') => { if (!v) bad++; console.log(v ? 'OK  ' : 'FAIL', name, more); };
await c('Runtime.enable'); await c('Log.enable');
console.log(t.url, await js(`try{tok=(await api('connect',{host:'127.0.0.1',port:${PORT},user:'okur',password:'okur-parolasi-1',db:'demo',ssl:'prefer'})).token;await load();return $('#info').textContent}catch(e){return e.message}`));

const s0 = Date.now(), S = await api('schema'), T = x => S.tables.find(y => y.name === x);
ok('tablo kilitliyken şema beklemeden okunur', Date.now() - s0 < 1500 && !!T('kilitli'), `${Date.now() - s0} ms`);
for (const g of ['canli','perf','bakim','guv','gis','ayar']) for (const r of await api('reports',{group:g})) if (r.error) console.log('  rapor', r.title, '->', r.error);
console.log('health', Object.keys(await api('health')).length, 'objs', (await api('objs')).length);
const r = await api('impact',{table:T('customers').oid,keys:[['10']]}); console.log('okur impact', r.verdict ?? r.error);
const a = Date.now(), k = await api('rows',{table:T('kilitli').oid}); ok('kilitli tablo beklemeden döner', Date.now()-a < 5000 && /kilitli/.test(k.error||''), `${Date.now()-a} ms ${k.error}`);
const pr = await js(`show('er');let hit=0;const ap=document.body.append.bind(document.body);document.body.append=f=>{ap(f);const o=f.onload;f.onload=()=>{f.contentWindow.print=()=>{hit=f.contentDocument.querySelectorAll('svg .t').length+' '+getComputedStyle(f.contentDocument.querySelector('.top')).display};o()}};$('#print').click();await ww(1500);return 'yazdır '+hit`); ok('yazdır sayfası hazırlanır', /^yazdır [1-9]\d* flex$/.test(pr), pr);
// Exercise the file picker on the diagram, then inspect the same relationships in the index report.
await js("show('er')");
const dom=await c('DOM.getDocument');
const input=await c('DOM.querySelector',{nodeId:dom.root.nodeId,selector:'#meta-file'});
const {fileURLToPath}=await import('node:url');
const config=process.env.PGDB_TEST_META || fileURLToPath(new URL('./metadata.config',import.meta.url));
await c('DOM.setFileInputFiles',{nodeId:input.nodeId,files:[config]});
const checks=await js(`for(let i=0;i<150&&!metadata.file;i++)await ww(100);
  const samples=metadata.links.filter(f=>T[f.child].schema==='kurum_ornek'&&T[f.parent].schema==='kurum_ornek');
  const edges=erModel().L.filter(l=>l.act==='meta');
  const onDiagram=samples.every(f=>edges.some(l=>l.c===f.child&&l.p===f.parent));
  openHealthIndexes();
  const reportRows=Array.from(document.querySelectorAll('#ix-doc tbody tr'),r=>Array.from(r.cells,c=>c.textContent));
  const has=(table,col,status='Yok')=>reportRows.some(r=>r[0]===table&&r[1]===col&&r[3]===status);
  return [samples.length>=3,onDiagram,has('kurum_ornek.sozlesme_tebligat','sozlesme_id'),
    has('kurum_ornek.lojman','mulk_id','Var'),has('kurum_ornek.hisse','arsa_id'),
    has('kurum_ornek.sozlesme_tebligat','konum'),has('kurum_ornek.lojman','sinir','Var'),samples.length,metadata.skipped]`);
ok('metadata bağları, ilişki indeksi ve GiST kontrolü',Array.isArray(checks)&&checks.slice(0,7).every(Boolean),checks);

const scope=await js(`$('#ixstate').value='Yok';$('#ixstate').dispatchEvent(new Event('change'));$('#ixtype').value='GIST';$('#ixtype').dispatchEvent(new Event('change'));const rows=Array.from(document.querySelectorAll('#ix-doc tbody tr'));const filtered=rows.length>0&&rows.every(r=>r.cells[2].textContent==='GIST'&&r.cells[3].textContent==='Yok');show('er');$('#choose').click();$('#lq').value='orders';$('#lq').dispatchEvent(new Event('input'));$('#li button[data-o]').click();return filtered&&er.hops===1&&T[er.focus].name==='orders'&&$('#list').hidden`);
ok('İndeks durum filtresi ve seçili tablonun diyagramı',scope===true,scope);
const catalogFlow=await js(`show('dict');const input=$('#catalog-query');input.value='orders';input.dispatchEvent(new Event('input'));const row=$('#doc tbody tr');row.click();return [Array.from(document.querySelectorAll('#doc th'),x=>x.textContent),row.cells[1].textContent,row.isConnected]`);
ok('katalog üç sütun gösterir ve satıra tıklanınca liste açık kalır',JSON.stringify(catalogFlow)===JSON.stringify([['Şema','Tablo','Tahmini kayıt sayısı'],'orders',true]),catalogFlow);
const fl = await js(`sel=S.tables.find(t=>t.name==='orders').oid;im=newIm(sel);show('imp');await fetchRows();const filter=async(col,op,val)=>{document.querySelector('[data-col="'+im.rows.cols.indexOf(col)+'"]').click();$('#rules select').value=op;$('#rules input').value=val;$('#column-filter form').requestSubmit();for(let i=0;i<100&&!im.rows;i++)await ww(100)};await filter('id','<=','9');await filter('staff_id','=','2');const n=im.rows.rows.length;$('#grid tr[data-i]').click();$('#ig').click();await ww(1200);return n+' satır; '+$('#doc h2').innerText+' | '+$('#doc .dim').innerText`); ok('filtre ile seçim', String(fl).startsWith('3 satır'), fl);
const catalogPages=await js(`await api('switch',{db:'big'});show('dict');await load();const first=$('#doc tbody tr').textContent;$('#doc [data-page="1"]').click();const second=$('#doc tbody tr').textContent;const count=document.querySelectorAll('#doc tbody tr').length;$('#doc [data-page="-1"]').click();return first!==second&&count===50&&$('#doc tbody tr').textContent===first`);
ok('250 tabloluk katalogda sayfalama',catalogPages===true,catalogPages);
const ixp=await js(`openHealthIndexes();await ww(300);const n=IXR.length,d=new DOMParser().parseFromString(report(),'text/html');return [n>200,document.querySelectorAll('#ix-doc tbody tr').length,d.querySelectorAll('tbody tr').length===n,!!d.querySelector('button')]`);
ok('indeks listesinin PDF\'inde ekrandaki sayfa değil bütün satırlar var',JSON.stringify(ixp)==='[true,200,true,false]',JSON.stringify(ixp));
// the report of an upgrade: from the lines of the server, on the screen and for the PDF
const RAPOR=`sayim\tkbs\ttablo\t2\t2
sayim\tkbs\tview\t2\t2
sayim\tkbs\tforeign table\t1\t1
sayim\t(sunucu)\trol\t4\t4
satir\tkbs\ttablo\tpublic.<b>yapi</b>\t20000\t20000
satir\tkbs\tmaterialized view\tpublic.ozet\t7\t9
satir\tkbs\teklenti satırı\tpublic.spatial_ref_sys\t2\t2
satir\tkbs\tlarge object\thepsi\t0\t0
satir\tkbs\tsequence\tpublic.yapi_id_seq\t9223372036854775807\t9223372036854775807
uzanti\tkbs\tpostgis\t3.6.4\t3.7.1
gorunum\tkbs\tpublic.v_ayni\t5\t5\taynı
gorunum\tkbs\tpublic.v_uzak\t\t\tçalıştırılmadı, yönetici olarak çalıştırılamaz: public.f
beklenen\tkbs\tmaterialized view\tpublic.ozet\tEski sunucudaki içeriği güncel değildi
ozet\tkbs\t2\t20000\t1\t0`;
const rap=await js(`const eski=yk;yk=newYk();yk.hedef=ykHedef({host:'127.0.0.1'});yk.is={is:'20261229-100000',d:{durum:'tamam',eski:'14.25',yeni:'18.7',v:'14',yv:'18',sunucu:'deneme',port:'5432',basladi:'1798526000',kesinti_basladi:'1798527000',acildi:'1798527090',bitti:'1798527100',yedek_boyut:'1048576',kim:'A (Windows), b (Linux), dbmanager_user (PostgreSQL)',simdi:'1798527200'},adim:[['1798526000','yedek','basla',''],['1798526060','yedek','tamam',''],['1798527010','dogrula','basla',''],['1798527050','dogrula','tamam','']],log:[]};yk.rapor=ykOku(${JSON.stringify('XX')}.replace('XX',${JSON.stringify(RAPOR)}));
  tab='yukselt';ykDraw();const m=$('#doc').innerText.replace(/\\s+/g,' '),dd=$('#doc details');dd.open=!dd.open;const o=dd.open;ykDraw();const kalir=$('#doc details')===dd&&dd.open===o;const h=report(),d=new DOMParser().parseFromString(h,'text/html');
  yk.rapor.fark.push(['kbs','tablo','x','satır sayısı']);yk.rapor={...yk.rapor};ykDraw();const kotu=$('#doc .verdict').innerText;
  // functions taken away on request are no "exactly the same"; a job that went back says what runs now
  const duz=x=>x.innerText.replace(/\\s+/g,' ');yk.rapor={...yk.rapor,fark:[],sayim:[...yk.rapor.sayim,['kbs','fonksiyon','10','10']],beklenen:[...yk.rapor.beklenen,['kbs','kaldırılan fonksiyon','public.eski(int)','çalışmıyordu']]};ykDraw();const kalk=duz($('#doc'));
  yk.is={...yk.is,d:{...yk.is.d,durum:'geri_alindi'}};yk.rapor={...yk.rapor};ykDraw();const geri=duz($('#doc'));yk.is={...yk.is,d:{...yk.is.d,durum:'calisiyor',acildi:''}};yk.rapor={...yk.rapor};ykDraw();const ara=duz($('#doc'));yk=eski;show('dict');return {m,kalir,acik:[...d.querySelectorAll('details')].every(x=>x.open),b:d.querySelectorAll('button,.yapi b').length,ad:d.title,kotu,kalk,geri,ara,pdf:(await api('pdf',{html:h},1)).size}`);
ok('Yükseltme raporu: sürümler, satırlar, sıralar, eklentiler, view sonuçları ve süreler',['Açıklanamayan fark yok','14.25 18.7','PostGIS 3.6.4 3.7.1','Kesinti 1 dk 30 sn','1 MB ·','Tablo 2 2 Aynı','public.<b>yapi</b> Tablo 20.000 20.000 Aynı','public.ozet Materialized view 7 9 Farklı','9.223.372.036.854.775.807 9.223.372.036.854.775.807 Aynı','public.v_uzak – – Çalıştırılmadı','Foreign table\'ların tanımı taşınır','Sunucunun tamamı','Satır sayıları (2 tablo ve materialized view)','Eklenti tablosuna eklenenler 2 2 Aynı','Tam yedek 1 dk 0 sn Tamam','güncel değildi'].filter(x=>!(rap.m||'').includes(x)).length===0&&!/large object/i.test(rap.m),JSON.stringify([rap,['Açıklanamayan fark yok','14.25 18.7','PostGIS 3.6.4 3.7.1','Kesinti 1 dk 30 sn','Tablo 2 2 Aynı'].filter(x=>!(rap.m||'').includes(x))]).slice(0,2500));
ok('Yükseltme raporu PDF olur, listeler kâğıtta açıktır, ekranda açılan liste kapanmaz; fark varsa öyle yazar',rap.kalir===true&&rap.acik===true&&rap.b===0&&rap.pdf>5000&&/1 fark bulundu/.test(rap.kotu||''),JSON.stringify({...rap,m:0}));
ok('Yükseltme raporu: istenerek kaldırılan fonksiyon ayrı sayılır; geri dönen ya da süren işte çalışan sürüm doğru yazar',/Açıklanamayan fark yok/.test(rap.kalk)&&/onksiyon 10 9 1 kaldırıldı/.test(rap.kalk)&&/14\.25 \(18\.7 denendi\)/.test(rap.geri)&&/3\.6\.4 \(3\.7\.1 denendi\)/.test(rap.geri)&&/18\.7 \(henüz geçilmedi\)/.test(rap.ara),JSON.stringify([rap.kalk,rap.geri,rap.ara].map(x=>(x||'').slice(0,700))));
const tiles=await js(`paper='A4';sel=0;er.hops=99;er.vb=null;show('er');await ww(500);const d=new DOMParser().parseFromString(report(),'text/html');paper='A1';const e=new DOMParser().parseFromString(report(),'text/html');paper='A4';return [d.querySelectorAll('.part').length,e.querySelectorAll('.part').length]`);
ok('büyük diyagram A4 baskıda parçalara bölünür, A1 tek sayfa',tiles?.[0]>1&&tiles[0]<=60&&tiles[1]===0,JSON.stringify(tiles));
// SSH with a password: the program answers ssh.exe itself, and only the question for the password
const exe=fileURLToPath(new URL('../target/debug/pgdbmanager.exe',import.meta.url));
// the environment carries it encrypted for this Windows user; in the clear it is not accepted
const ps=(cmd,x)=>spawnSync('powershell',['-NoProfile','-Command',`Add-Type -AssemblyName System.Security;${cmd}`],{encoding:'utf8',env:{...process.env,X:x}}).stdout.trim();
const b64=x=>Buffer.from(x).toString('base64'),sifreli=ps(`[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Convert]::FromBase64String($env:X),$null,'CurrentUser'))`,b64("gizli ş$'5"));
const duz=spawnSync(exe,["a@b's password: "],{encoding:'utf8',timeout:20000,env:{...process.env,PGDBM_SSH_PAROLA:"gizli ş$'5"}});
ok('SSH parolası ortam değişkeninde şifreli taşınır',sifreli.length>200&&duz.status!==0&&!duz.stdout,[sifreli.length,duz.status,duz.stdout]);
const sor=q=>{const r=spawnSync(exe,[q],{encoding:'utf8',timeout:20000,env:{...process.env,PGDBM_SSH_PAROLA:sifreli}});return r.status===0?r.stdout:`-${r.stdout}`};
const cevap=["newton@sunucu's password: ","(a@b) Password: ","(a@b) Parola: ","Enter a@b's new password: ","(a@b) New password: ","(a@b) Verification code: ","Are you sure you want to continue connecting (yes/no/[fingerprint])? "].map(sor);
ok('SSH parolası yalnız parola sorusuna verilir',JSON.stringify(cevap)===JSON.stringify([...Array(3).fill("gizli ş$'5\n"),...Array(4).fill('-')]),JSON.stringify(cevap));
const H={host:'127.0.0.1',port:1,user:'deneme',key:'',parolali:true}, once=(await api('yuk/komut',{hedef:H,komut:'durum'})).error;
let sorulan=yanitla('','',false); const vaz=await api('yuk/parola',{hedef:H}); sorulan=[await sorulan,vaz.vazgecti,(await api('yuk/komut',{hedef:H,komut:'durum'})).error];
const w1=yanitla('','cok-gizli-9431'); await api('yuk/parola',{hedef:H}); sorulan.push((await w1).includes('cok-gizli')); const kapali=(await api('yuk/komut',{hedef:H,komut:'durum'})).error;
// the button asks for it when it is not known (another user name here), and the page never has it
const w2=yanitla('','cok-gizli-9431'), ekran=await js(`show('yukselt');await ww(400);yk.hedef={host:'127.0.0.1',port:1,user:'deneme2',key:'',parolali:true};ykDraw();document.querySelector('[data-y=baglan]').click();await ww(200);for(let k=0;k<80&&yk.work;k++)await ww(250);ykMem().hedef=yk.hedef;memSave();await ww(1500);return [document.querySelectorAll('#main [type=password]').length,yk.err,document.documentElement.outerHTML.includes('cok-gizli-9431')]`);
await w2; kapat();
const ham=fs.readFileSync('lad/pgdbmanager/ayar.bin'),ayar=Buffer.from(ps(`[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($env:X),$null,'CurrentUser'))`,fs.realpathSync('lad/pgdbmanager/ayar.bin')),'base64').toString();
ok('ayar dosyası diskte okunamaz',!ham.includes('127.0.0.1')&&!ham.includes('parolali')&&!fs.existsSync('lad/pgdbmanager/ayar.json'));
ok('SSH parolası ayrı pencerede sorulur, sayfada ve ayarlarda kalmaz',once==='PAROLA_GEREK'&&/ulaşılamadı/.test(kapali)&&ekran[0]===0&&/ulaşılamadı/.test(ekran[1])&&ekran[2]===false&&/^Sunucu girişi\|Linux kullanıcısı: deneme@127/.test(sorulan[0])&&sorulan[1]===true&&sorulan[2]==='PAROLA_GEREK'&&sorulan[3]===false&&ayar.includes('"parolali":true')&&!ayar.includes('cok-gizli'),JSON.stringify([once,kapali,ekran,sorulan]));
console.log(bad ? `\n${bad} HATA` : '\nHEPSİ GEÇTİ'); process.exitCode = bad ? 1 : 0; s.close();
