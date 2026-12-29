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
const OKU = 'okuyan-parola-12', YER = { host: '127.0.0.1', port: +PORT, db: 'demo', ssl: 'prefer' };
yanitla('demo', process.env.PGPASSWORD); const kur = await api('yetki/kur', { ...YER, yonetici: {}, okuyan: OKU, yazan: 'yazan-parola-1234' }); kapat(); if (kur.error) ok('ilk kurulum', false, kur.error);
console.log(t.url, await js(`try{tok=(await api('connect',{host:'127.0.0.1',port:${PORT},user:'dbmanager_user',password:'${OKU}',db:'demo',ssl:'prefer'})).token;await load();return $('#info').textContent}catch(e){return e.message}`));
const S = await api('schema'), T = x => S.tables.find(y => y.name === x) || S.tables.find(y => y.name.startsWith(x));
const logs = () => psql('select count(*) from logs').out;
// traps are live for a normal session
const c0 = pwned(); psql("select lower(v), left(v,3) from tuzak; select id::text from tuzak; select * from pg_stat_statements"); const c1 = pwned();
ok('kontrol: tuzaklar normal oturumda çalışıyor', c1 > c0, `${c1 - c0} kez`);
// 1 injection into each input
const P = ["' OR 1=1 --", "1; DROP TABLE logs; --", "'); DELETE FROM logs; --", '"; DROP TABLE logs; --', "\\'; DROP TABLE logs; --", "$1", "1) OR (1=1", "{a},{b}", "\u0000x", "%s%I%L"], L = T('logs').oid, C = T('customers').oid, before = logs();
let leak = 0, calls = 0;
for (const x of P) for (const [a, b] of [['rows', { table: L, search: x }], ['rows', { table: C, conds: [{ col: 'name', op: '=', val: x }] }], ['rows', { table: C, conds: [{ col: 'id', op: '=', val: x }] }], ['rows', { table: C, conds: [{ col: x, op: '=', val: '1' }] }], ['rows', { table: C, conds: [{ col: 'id', op: x, val: '1' }] }], ['rows', { table: C, conds: [{ col: 'name', op: 'has', val: x }] }], ['rows', { table: C, keys: [[x]] }], ['rows', { table: L, keys: [[x, x]] }], ['impact', { table: C, keys: [[x]] }], ['impact', { table: C, conds: [{ col: x, op: x, val: x }] }], ['script', { table: C, keys: [[x]] }], ['orphans', { child: L, col: x, parent: C, pcol: x }], ['geo', { table: T('mahalle').oid, col: x }], ['files', { table: C, keys: [[x]] }], ['files', { table: C, conds: [{ col: x, op: x, val: x }] }], ['reports', { group: x }], ['switch', { db: x }], ['objs', { db: x }], ['rows', { table: C, among: { cols: [x], vals: [[x]] } }], ['rows', { table: C, among: { cols: ['id', 'name'], vals: [[x, x]] }, full: true }], ['imp/srs', { q: x, pts: [[1, 2]] }], ['imp/srs', { prj: x, pts: [[500000, 4400000]] }], ['imp/info', { table: x }], ['imp/check', { id: x, table: L, cols: [{ src: 1, name: x }] }], ['imp/run', { id: x, schema: x, name: x, cols: [{ src: 1, name: x, ty: x }] }], ['imp/rows', { id: x, rows: [[x, x]] }]]) { calls++; const r = await api(a, b); if (r.rows?.length || r.selected || r.delete || r.total) { leak++; console.log('LEAK', a, JSON.stringify(b), JSON.stringify(r).slice(0, 120)); } }
ok(`injection: ${calls} deneme, veri sızmadı`, leak === 0); ok('logs tablosu duruyor', logs() === before && before === '3', before);
ok('eski /api/sql yok', /404|error/.test(JSON.stringify(await api('sql', { sql: 'select 1', limit: 1 }))));
ok('eski filter alanı etkisiz', !!(await api('impact', { table: L, filter: '1=1' })).error);
ok('boş seçim reddedilir', !!(await api('impact', { table: C })).error && !!(await api('files', { table: C })).error);
const Y = S.tables.find(y => y.name === 'yapi'), fz = await api('files', { table: Y.oid, keys: [['1']] }), fr = (fz.hits || []).flatMap(h => h.rows || []).map(r => r[r.length - 1]).sort().join(',');
ok('bağlı dosyalar: yalnız yapi/YAPI ve doğru kod; kod metin de tamsayı da olabilir', fr === 'dogru-1,dogru-2,tam-1' && !(fz.hits || []).some(h => h.error), JSON.stringify(fz).slice(0, 160));
const fc = await api('files', { table: Y.oid, conds: [{ col: 'objectid', op: '<=', val: '2' }] }); ok('bağlı dosyalar: filtre ile seçim', (fc.hits || []).map(h => h.count).sort().join() === '2,3', JSON.stringify(fc).slice(0, 160));
ok('tokensız istek reddedilir', (await js(`const r=await fetch('/api/schema',{method:'POST',headers:{'content-type':'application/json','x-token':'x'},body:'{}'});return r.status`)) === 400);
ok('tokensız aktarım isteği reddedilir', (await js(`const o=[];for(const [p,b] of [['begin','{"cols":1}'],['info','{}'],['srs','{"q":"4326"}'],['run','{"id":"x","cols":[]}']]){const r=await fetch('/api/imp/'+p,{method:'POST',headers:{'content-type':'application/json','x-token':'x'},body:b});o.push(r.status)}return o.join()`)) === '400,400,400,400');
// 2 planted functions, casts, views
const b0 = pwned(), all = {};
for (const x of S.tables) { for (const b of [{ search: 'a' }, {}]) { const r = await api('rows', { table: x.oid, ...b }); if (r.error) console.log('  rows', x.name.slice(0, 20), r.error); if (!b.search) all[x.oid] = r; } const k = all[x.oid].rows?.[0]?.key; if (k) { const back = await api('rows', { table: x.oid, keys: [k] }); ok('anahtar tek kaydı bulur: ' + JSON.stringify(x.name).slice(0, 24), back.rows?.length === 1, back.error || ''); for (const a of ['impact', 'script']) { const r = await api(a, { table: x.oid, keys: [k] }); if (r.error) console.log('  ' + a, x.name, r.error); } } }
for (const v of ['=', '<>', 'has']) await api('rows', { table: T('tuzak').oid, conds: [{ col: 'id', op: v, val: 'a' }, { col: 'd', op: '=', val: '1' }, { col: 'v', op: v, val: 'elma' }] });
for (const g of ['canli', 'perf', 'bakim', 'guv', 'gis', 'ayar']) for (const r of await api('reports', { group: g })) if (r.error) console.log('  rapor', r.title, '->', r.error);
await api('health'); await api('objs');
ok('tuzak kod hiç çalışmadı', pwned() === b0, `${pwned() - b0} kez`);
console.log('geo', JSON.stringify(await api('geo', { table: T('mahalle').oid, col: 'geom' })));
// 3 page: poisoned names and values
const hit=await js(`grpSet('tapu',true);for(const t of Object.keys(TABS)){show(t);await ww(700)}sel=S.tables.find(t=>t.name.startsWith('x"')).oid;im=newIm(sel);show('imp');await fetchRows();const text=$('#grid').textContent;$('#grid tr[data-i]').click();$('#ig').click();await ww(800);return text`);
ok('zehirli kayıt ekranda yazı olarak duruyor',hit.includes('<script>window.PWN=1</script>'),JSON.stringify(hit.slice(-90)));
const x = await js(`catalog.query='x"';show('dict');const b=await api('pdf',{html:report()},1);return {pwn:window.PWN,img:document.querySelectorAll('#main img').length,pdf:b.size}`);
ok('XSS çalışmadı', x.pwn === undefined && x.img === 0, JSON.stringify(x));
ok('tablo numarası yerine gelen yazı da yazı kalır', (await js(`const z='"><i class="zehir"></i>';T[z]={...T[sel],oid:z};const h=hbar([{o:z,label:'x',v:[1]}],['a'],String)+B('<i class="zehir">');delete T[z];return h.includes('<i class="zehir"')`)) === false);
ok('CSP sonradan eklenen kodu durdurur', (await js(`document.body.insertAdjacentHTML('beforeend','<img src=x onerror="window.PWN2=1">');const q=document.createElement('script');q.textContent='window.PWN2=1';document.body.append(q);await ww(500);return window.PWN2===undefined`)) === true);
ok('dış ağa istek çıkamaz', (await js(`try{await fetch('https://example.com');return false}catch{return true}`)) === true);
ok('başka sayfaya gidemez', (await js(`location.href='https://example.com/';await ww(1500);return location.host`)) === 'app.localhost');
const vd = await js(`sel=S.tables.find(t=>t.name==='customers'&&t.schema==='public').oid;im=newIm(sel);show('imp');await fetchRows();const k=im.rows.rows.find(r=>r.v[0]==='1').key;await impact({keys:[k]},'customers 1');return [$('.verdict')?.firstChild?.textContent,[...document.querySelectorAll('.impact-item summary')].find(s=>s.innerText.startsWith('invoices'))?.querySelector('.tag')?.textContent]`);
ok('bağımlılık kararı ekranda: silinemez, engelleyen tablo', vd?.[0] === 'Silinemez' && vd?.[1] === 'Silmeyi engeller', JSON.stringify(vd));
// pages and sort: no overlap, safe on any type, names checked
const oi = T('order_items').oid, pg0 = await api('rows', { table: oi }), pg1 = await api('rows', { table: oi, page: 1 }), pg3 = await api('rows', { table: oi, page: 3 });
const k0 = new Set(pg0.rows.map(x => JSON.stringify(x.key)));
ok('kayıtlar sayfa sayfa gelir, sayfalar çakışmaz', pg0.more && pg1.rows.length === 100 && !pg1.rows.some(x => k0.has(JSON.stringify(x.key))) && pg3.more === false && pg3.rows.length === 100, `${pg0.rows.length} ${pg1.rows.length} ${pg3.rows.length} ${pg3.more}`);
const sd = await api('rows', { table: C, sort: { col: 'id', desc: true } }), ids = sd.rows.map(x => +x.v[0]);
ok('kolona göre sıralar', ids.length && ids.every((v, i) => !i || ids[i - 1] >= v), ids.slice(0, 3).join(','));
const st = [['customers', 'email'], ['payments', 'j'], ['events', 'info'], ['logs', 'msg']].map(([t, col]) => api('rows', { table: T(t).oid, sort: { col } }));
const sr = await Promise.all(st);
ok('citext, jsonb, dizi ve anahtarsız tabloda sıralama hata vermez', sr.every(x => !x.error && x.rows.length), sr.map(x => x.error || x.rows.length).join(' '));
const bx = await api('rows', { table: T('payments').oid, sort: { col: 'raw' } }), ij = await api('rows', { table: C, sort: { col: 'id; DROP TABLE logs; --' } });
ok('bytea ve olmayan kolon sıralanmaz', /sıralanmaz/.test(bx.error) && /Kolon bulunamadı/.test(ij.error) && logs() === before, `${bx.error} | ${ij.error}`);
// rows the picked one hangs on, all the way up
const up = await api('parents', { table: T('payments').oid, keys: [['2']] }), lv = n => (up.edges || []).filter(e => e.to === T(n).oid).map(e => e.level);
ok('üst kayıtlar: ödeme → fatura → sipariş → müşteri', lv('invoices').includes(1) && lv('orders').includes(2) && lv('customers').includes(3) && !up.truncated, JSON.stringify(up.error || (up.edges || []).map(e => e.level + ':' + e.to)));
// the kept table and FK lists notice a new FK at once
const P1 = T('products').oid, i1 = await api('impact', { table: P1, keys: [['1']] });
psql('create table zz_yeni(id int primary key, product_id int references products); insert into zz_yeni values (1, 1)');
const i2 = await api('impact', { table: P1, keys: [['1']] }); psql('drop table zz_yeni');
const i3 = await api('impact', { table: P1, keys: [['1']] });
ok('yeni FK önbellekten kaçmaz', i2.edges?.length === i1.edges?.length + 1 && i3.edges?.length === i1.edges?.length, `${i1.edges?.length} ${i2.edges?.length} ${i3.edges?.length}`);
const ui = await js(`show('dict');catalog.query='email';catalogList();const a=catalogTables().filter(t=>t.hit).map(t=>t.name);const u=new Uint8Array(await xlsx(await sheets()).arrayBuffer());catalog.query='';
  sel=S.tables.find(t=>t.name==='order_items').oid;im=newIm(sel);show('imp');await fetchRows();$$('#grid tbody tr')[0].click();$('#pg-next').click();while(!im.rows)await ww(50);const pg=[im.page,im.keys.size,$('#act').innerText.includes('101–200')];$('#clr').click();pg.push(im.keys.size,im.page,$('#ig').disabled,!document.querySelector('#grid tr.on'));
  const c=S.tables.find(t=>t.name==='orders'),p=S.tables.find(t=>t.name==='staff');metadata={links:[{child:c.oid,parent:p.oid,cc:['note'],pc:['name'],act:'meta'}],file:'kayit.config',skipped:0};keepMeta();erMem.set('x',{[c.oid]:{x:5,y:6}});keepLayout();
  await load();const m=[metadata.file,metadata.links.length,erMem.get('x')?.[c.oid]?.x];metadata={links:[],file:'',skipped:0};erMem.clear();keepMeta();keepLayout();
  return [a.includes('customers'),u[0]===0x50&&u[1]===0x4b&&u.length>500,...pg,...m]`);
// Excel of the record list: every row the filter leaves, whole cells; metadata links asked once for all selected rows
psql(`create table zz_uzun(id int primary key, t text); insert into zz_uzun select g, case g when 1 then repeat('x', 500) when 2 then '1' when 3 then 'abc' when 4 then '2' else 'k' || g end from generate_series(1, 50010) g;
create table zz_dev(id int primary key, t text); insert into zz_dev select g, repeat(md5(g::text), 625) from generate_series(1, 2000) g`);
const xl = await js(`await load();const tb=n=>S.tables.find(t=>t.name===n),o={};
  sel=tb('order_items').oid;im=newIm(sel);show('imp');await fetchRows();let sh=await sheets();o.all=[sh.length,sh[0][1].length,im.rows.rows.length];
  im.conds=[{col:'order_id',op:'<=',val:'75'}];im.sort={col:'order_id',desc:true};await fetchRows();sh=await sheets();o.filt=[sh[0][1].length,sh[0][1][1][0],sh[0][1][150][0]];
  sel=tb('zz_uzun').oid;im=newIm(sel);show('imp');await fetchRows();sh=await sheets();o.big=[sh.length,sh[0][1].length,sh[0][1][1][1].length,im.rows.rows[0].v[1].length,sh[1][0],/ilk 50\\.000 kayıt yazıldı/.test(sh[1][1][0][0])];
  const u=new Uint8Array(await xlsx(sh).arrayBuffer());o.zip=u[0]===0x50&&u.length>1e6;
  sel=tb('zz_dev').oid;im=newIm(sel);show('imp');await fetchRows();sh=await sheets();o.dev=[sh[0][1].length-1,sh[0][1][1][1].length,sh[1]?.[0]];sh=null;
  let n=0;const A=api;api=async(a,b)=>{if(a==='rows')n++;return A(a,b)};
  const st=tb('staff');metadata={links:[{child:tb('orders').oid,parent:st.oid,cc:['staff_id'],pc:['id'],act:'meta'}],file:'x',skipped:0};
  sel=tb('orders').oid;im=newIm(sel);show('imp');await fetchRows();n=0;for(const r of im.rows.rows.slice(0,40))selRow(r,true);let h=await metadataHits(im);o.meta=[n,h.length,h[0]?.rows.length,Object.keys(h[0]||{}).join()];
  metadata={links:[{child:tb('zz_uzun').oid,parent:st.oid,cc:['t'],pc:['id'],act:'meta'}],file:'x',skipped:0};
  sel=tb('zz_uzun').oid;im=newIm(sel);show('imp');await fetchRows();n=0;for(const r of im.rows.rows.slice(0,6))selRow(r,true);h=await metadataHits(im);o.misfit=[n,h.length,h[0]?.rows.map(r=>r[0]).join()];
  metadata={links:[{child:tb('zz_uzun').oid,parent:st.oid,cc:['t'],pc:['yok_kolon'],act:'meta'}],file:'x',skipped:0};n=0;h=await metadataHits(im);o.other=[n,h.length,!!h[0]?.error];
  api=A;metadata={links:[],file:'',skipped:0};return o`);
ok('Excel: kayıt listesinin tamamı gider (sayfa değil), filtre ve sıra korunur', JSON.stringify([xl.all, xl.filt]) === '[[1,401,100],[151,"75","1"]]', JSON.stringify(xl));
ok('Excel: hücreler kısaltılmaz; 50.000 kayıttan fazlası Not sayfasında söylenir', JSON.stringify(xl.big) === '[2,50001,500,120,"Not",true]' && xl.zip, JSON.stringify(xl.big));
ok('metadata eşleşmeleri seçili kayıtların hepsi için tek istekle sorulur', JSON.stringify(xl.meta) === '[1,1,4,"to,cols,rows,more"]', JSON.stringify(xl.meta));
ok('Excel: uzun metinli liste 32 MB\'ta durur ve bunu söyler', xl.dev[0] > 1500 && xl.dev[0] < 1800 && xl.dev[1] === 20000 && xl.dev[2] === 'Not', JSON.stringify(xl.dev));
ok('metadata: tipe uymayan değer öbür eşleşmeleri düşürmez; başka hata tek tek yinelenmez, söylenir', JSON.stringify([xl.misfit, xl.other]) === '[[7,1,"1,2"],[1,1,true]]', JSON.stringify([xl.misfit, xl.other]));
const am = await api('rows', { table: T('staff').oid, among: { cols: ['id'], vals: [['1'], ['3'], ['1']] } }), am2 = await api('rows', { table: T('staff').oid, among: { cols: ['id', 'name'], vals: [['1']] } });
ok('değer kümesiyle seçim: yalnız uyan kayıtlar, kolon sayısı tutmazsa reddedilir', am.rows?.map(r => r.key[0]).join() === '1,3' && !!am2.error, JSON.stringify([am, am2]).slice(0, 200));
psql('drop table zz_uzun, zz_dev');
const ndv = await js(`await load();const n=()=>VT().filter(t=>t.schema==='netdash').length,a=[n(),VT().some(t=>t.schema==='public'&&t.name==='columns'),(show('dict'),$('[data-grp=nd]').parentElement.textContent.match(/\\(.*\\)/)[0]),!!document.querySelector('#side [type=checkbox]')];$('[data-grp=nd]').click();a.push(n(),nd);$('[data-grp=nd]').click();a.push(n(),nd);
  const d=S.tables.find(t=>t.schema==='netdash'&&t.name==='dashboard');im=newIm(d.oid);const r=await api('impact',{table:d.oid,keys:[['1']]});im.rows={rows:[],cols:[],pk:[]};im.res=r;im.label='id = 1';sel=d.oid;show('imp');const msg=$('#shw')?.dataset.g;
  const say=r.edges.reduce((x,e)=>x+e.count,0),x=(await sheets())[0][1].at(-1);return [...a,r.edges.some(e=>T[e.to].name==='charts'),msg,say>0&&$('.impact-total').textContent===nf(say)+' etkilenen kayıt',x[0]==='Gizlenen tablolar'&&x[3]===say]`);
// quick find: everything that can be done with a table, however it is typed
const ar = await js(`await load();const o={},ac=t=>{$('#pal')?.remove();palette();const i=$('#pal input');i.value=t;i.oninput();return [...document.querySelectorAll('#palr b')].map(b=>b.textContent)},enter=async(k={})=>{$('#pal').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,...k}));await ww(400)};
  const Y=tn(S.tables.find(t=>t.name==='yapi').oid);o.ayni=['yapi','YAPI','yapı','Yapı'].map(t=>JSON.stringify(ac(t))).every((x,_,a)=>x===a[0]);o.is=ac('yapı').slice(0,5).map(x=>x.replace(Y,'T'));
  o.iki=ac('yapı diyagram')[0].replace(Y,'T');await enter();o.er=[tab,T[sel]?.name,!!M.N[sel],er.hops];
  ac('yapi – indeks');await enter();o.idx=[tab,$('#ixq').value===Y];ac('orders katalog');await enter();o.kat=[tab,catalog.query];
  ac('customers');await enter({ctrlKey:true});o.ctrl=[tab,T[sel]?.name];ac('yapı aktarım');await enter();o.akt=[tab,ia?.mode,T[ia?.table]?.name];ia=null;
  o.ekran=ac('indeks').includes('İndeksler');show('dict');o.excel=ac('excel');ac('eksik indeks');await enter();o.eksik=[tab,$('#ixstate').value];
  o.kolon=[...ac('customer_id'),...[...document.querySelectorAll('#palr small')].map(b=>b.textContent)].some(x=>/^Kolon/.test(x));o.yok=ac('olmayan_bir_ad').length;
  o.gizli=ac('dashboard')[0];await enter();o.acik=[nd,$('#pal input')?.value,document.querySelector('#palr b')?.textContent];$('#pal')?.close();grpSet('nd',false);
  const v=S.views[0];if(v){ac(tn(v.oid));const i=[...document.querySelectorAll('#palr b')].findIndex(b=>b.textContent===tn(v.oid));document.querySelectorAll('#palr button')[i]?.click();await ww(300);o.view=[tab,er.v]}
  // a few letters and Enter open a table, never a command; a command needs three letters
  o.kisa=ac('çı').some(x=>/^Çıkış/.test(x));ac('cust');await enter();o.on=[tab,T[sel]?.name];o.cik=!$('#app').hidden;return o`);
ok('Hızlı bul: tabloyla yapılabilen her şey, harf farkı gözetmeden', ar.ayni === true && JSON.stringify(ar.is) === '["T – Diyagram","T – Kayıtlar","T – Katalog","T – İndeksler","T – Veri aktarımı"]' && ar.iki === 'T – Diyagram', JSON.stringify(ar));
ok('Hızlı bul: seçilen işe doğrudan gider', JSON.stringify([ar.er, ar.idx, ar.kat, ar.ctrl, ar.akt, ar.eksik]) === '[["er","yapi",true,1],["idx",true],["dict","orders"],["er","customers"],["aktar","old","yapi"],["idx","Yok"]]', JSON.stringify(ar));
ok('Hızlı bul: ekran, işlem, kolon ve view bulunur; gizli gruptaki eşleşme söylenir ve açılır', ar.ekran && ar.excel?.[0] === 'Excel indir' && ar.kolon && ar.yok === 0 && /^Netcad Dashboards tablolarında \d eşleşme/.test(ar.gizli) && ar.acik?.[0] === true && ar.acik[1] === 'dashboard' && /dashboard/.test(ar.acik[2]) && JSON.stringify(ar.view) === '["er",true]', JSON.stringify(ar));
ok('Hızlı bul: birkaç harf ve Enter tabloyu açar, komut çalıştırmaz', ar.kisa === false && ar.on?.[1] === 'customers' && ar.cik === true, JSON.stringify([ar.kisa, ar.on, ar.cik]));
ok('Netcad Dashboards tabloları baştan gizli, kutuyla açılır, bağımlılık onları sayar', JSON.stringify(ndv) === JSON.stringify([1, true, '(5)', false, 6, true, 1, false, true, 'nd', true, true]), JSON.stringify(ndv));
ok('kolon adıyla arama, Excel, sayfa geçişinde seçim, seçimi temizle, metadata ve yerleşim hatırlanır', JSON.stringify(ui) === JSON.stringify([true, true, 1, 1, true, 0, 1, true, true, 'kayit.config', 1, 5]), JSON.stringify(ui));
// 4 real delete against forecast, then undo
const names = psql(`select format('%I.%I',n.nspname,relname) from pg_class c join pg_namespace n on n.oid=relnamespace where relkind in('r','p') and not relispartition and nspname !~ '^pg_|^info' and relname !~ '^(spatial_ref|sil)'`).out.split(/\r?\n/);
const snap = () => psql(names.map(q => `select '${q.replace(/'/g, "''")}', t::text from ${q} t order by 2;`).join('\n')).out, cnt = () => +psql('select ' + names.map(q => `(select count(*) from ${q})`).join('+')).out;
const q = x => `"${x.schema}"."${x.name.replace(/"/g, '""')}"`, e = (col, val, op = '=') => ({ conds: [{ col, op, val }] });
psql('alter domain dm drop constraint c; drop cast (kotu as text); drop cast (text as kotu);drop operator public.=(varchar,varchar)');
for (const [nm, f, b] of [['customers', 'id=10', { keys: [['10']] }], ['customers', 'id=1', { keys: [['1']] }], ['customers', 'id in (1,2,3,4)', e('id', '4', '<=')], ['customers', 'id=3', e('id', '3')], ['staff', 'id=1', e('id', '1')], ['products', 'id=1', e('id', '1')], ['orders', 'id=5', e('id', '5')], ['Müşteri Notu', 'true', e('Not ID', '', 'notnull')], ['logs', 'true', e('customer_id', '', 'notnull')], ['events', 'id<40', e('id', '40', '<')], ['grp', "b='x''y'", { keys: [['1', "x'y"]] }], ['ch', 'true', e('k', '', 'notnull')], ['comp', 'true', e('id', '', 'notnull')], ['tuzak', "id='a'", { keys: [['a']] }], ['x"', 'true', e('id', '1')]]) {
  const x = T(nm), r = await api('impact', { table: x.oid, ...b }), z = await api('script', { table: x.oid, ...b }); if (r.error || z.error) { ok(nm + ' ' + f, false, r.error || z.error); continue; }
  const a = snap(), c = cnt(), d = psql(`delete from ${q(x)} where ${f}`), v = d.ok === (r.verdict === 'ok'); let de = ''; if (!d.ok) { const k = psql(z.delete.replace('\nROLLBACK;', '\nCOMMIT;')); if (!k.ok) de = k.err; }
  const lost = c - cnt(), want = r.selected + r.deleted + r.manual, u = psql(z.undo), same = a === snap();
  ok(`silme ${nm} ${f}`, v && lost === want && u.ok && same && !de, `${r.verdict}, giden ${lost}, tahmin ${want}, değişen ${r.updated}, geri alma ${same ? 'tam' : 'BOZUK'} ${de}${u.err}`);
}
const z = await api('script', { table: T('sil').oid, keys: [['1']] }); psql(z.delete); psql(z.undo); ok('zehirli tablo adı betikten kaçamadı', logs() === '3');
console.log('sayfa hataları', [...new Set(errs)]); console.log(bad ? `\n${bad} HATA` : '\nHEPSİ GEÇTİ'); process.exit(bad ? 1 : 0);
