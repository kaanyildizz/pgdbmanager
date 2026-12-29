// Veri aktarımı: every file kind through the real screen (file input, "Kontrol et", "Aktar"), then the table is read back with psql.
// Runs only against the temporary cluster of run.ps1. PGPORT_TEST lets a scratch cluster stand in while developing.
import fs from 'fs'; import zlib from 'zlib'; import path from 'path'; import { spawnSync } from 'child_process'; import { fileURLToPath } from 'node:url';
import { yanitla, kapat } from './pencere.mjs';
const PORT = process.env.PGPORT_TEST || '55432', FX = fileURLToPath(new URL('./fx/', import.meta.url));
const A = ['-h', '127.0.0.1', '-p', PORT, '-U', 'demo', '-d', 'demo'];
const psql = sql => { fs.writeFileSync('x.sql', sql); const r = spawnSync(`${process.env.PGBIN || 'C:/Program Files/PostgreSQL/17/bin'}/psql`, [...A, '-qAt', '-F', '|', '-v', 'ON_ERROR_STOP=1', '-f', 'x.sql'], { encoding: 'utf8', env: { ...process.env, PGCLIENTENCODING: 'UTF8' } }); return { ok: r.status === 0, out: r.stdout.replace(/\r\n/g, '\n').trim(), err: r.stderr }; };
const q = sql => { const r = psql(sql); return r.ok ? r.out : 'HATA ' + r.err; };
const t = (await (await fetch(`http://127.0.0.1:${process.env.DEVTOOLS_TEST || 9333}/json`)).json()).find(x => x.type === 'page' && x.url.startsWith('http://app.localhost'));
const s = new WebSocket(t.webSocketDebuggerUrl); await new Promise(r => s.onopen = r);
let n = 0, bad = 0; const p = {}, errs = [];
s.onmessage = m => { const d = JSON.parse(m.data); if (d.id) p[d.id](d.result ?? d.error); else if (d.method === 'Runtime.exceptionThrown') errs.push(d.params.exceptionDetails.exception?.description); };
const c = (method, params = {}) => new Promise(r => { p[++n] = r; s.send(JSON.stringify({ id: n, method, params })); });
const js = async e => { const r = await c('Runtime.evaluate', { expression: `(async()=>{const ww=ms=>new Promise(r=>setTimeout(r,ms));const until=async(f,ms=30000)=>{const t=Date.now();while(!(await f())){if(Date.now()-t>ms)throw Error('zaman aşımı: '+f);await ww(40)}};${e}})()`, awaitPromise: true, returnByValue: true }); return r.exceptionDetails ? 'EXC ' + r.exceptionDetails.exception.description : r.result.value; };
const api = async (a, b = {}) => JSON.parse(await js(`try{return JSON.stringify(await api(${JSON.stringify(a)},${JSON.stringify(b)}))}catch(e){return JSON.stringify({error:e.message})}`));
const ok = (name, v, more = '') => { if (!v) bad++; console.log(v ? 'OK  ' : 'FAIL', name, v ? '' : typeof more === 'string' ? more : JSON.stringify(more)); };
const YON = process.env.PGPASSWORD, OKU = 'okuyan-parola-12', YAZ = 'yazan-parola-1234';
const connect = (db = 'demo') => js(`try{tok=(await api('connect',{host:'127.0.0.1',port:${PORT},user:'dbmanager_user',password:'${OKU}',db:'${db}',ssl:'prefer'})).token;await api('yetki/gir',{password:'${YAZ}'});INF=null;await load();return 'ok'}catch(e){return e.message}`);
await c('Runtime.enable');

/* ---- files, written here: only the shapefile parts are kept in tests/fx ---- */
const TR = { ç: 0xe7, ğ: 0xf0, ı: 0xfd, ö: 0xf6, ş: 0xfe, ü: 0xfc, Ç: 0xc7, Ğ: 0xd0, İ: 0xdd, Ö: 0xd6, Ş: 0xde, Ü: 0xdc };
const cp1254 = str => Buffer.from([...str].map(ch => TR[ch] ?? ch.charCodeAt(0)));
function zip(files, deflate = true) {
  const parts = [], dir = []; let off = 0;
  for (const [name, data] of files) {
    const nm = Buffer.from(name), body = deflate ? zlib.deflateRawSync(data) : data, h = Buffer.alloc(26);
    h.writeUInt16LE(20, 0); h.writeUInt16LE(0x800, 2); h.writeUInt16LE(deflate ? 8 : 0, 4); h.writeUInt32LE(zlib.crc32(data), 10); h.writeUInt32LE(body.length, 14); h.writeUInt32LE(data.length, 18); h.writeUInt16LE(nm.length, 22);
    const l = Buffer.alloc(4); l.writeUInt32LE(0x04034b50); const d = Buffer.alloc(6); d.writeUInt32LE(0x02014b50); d.writeUInt16LE(20, 4);
    const tail = Buffer.alloc(14); tail.writeUInt32LE(off, 10);
    parts.push(l, h, nm, body); dir.push(d, h, tail, nm); off += 30 + nm.length + body.length;
  }
  const size = dir.reduce((a, b) => a + b.length, 0), e = Buffer.alloc(22); e.writeUInt32LE(0x06054b50); e.writeUInt16LE(files.length, 8); e.writeUInt16LE(files.length, 10); e.writeUInt32LE(size, 12); e.writeUInt32LE(off, 16);
  return Buffer.concat([...parts, ...dir, e]);
}
const put = (name, data) => { fs.writeFileSync(name, data); return path.resolve(name); };
const shp = k => path.join(FX, 'poly.' + k);
const F = {
  kisi: put('kisiler.csv', cp1254('No;Adı Soyadı;Doğum Tarihi;Maaş;Boylam;Enlem;Telefon\r\n1;Çağrı Şahin;05.03.1990;12.345,50;32,85;39,92;05321234567\r\n2;"Işıl; Öztürk";31.12.1985;9.000,00;27,14;38,42;05329876543\r\n3;Ümit "Uzun" Ğ;;;;;\r\n')),
  yx: put('yxtm.csv', 'id,ad,y,x\n1,A,512345.67,4412345.89\n2,B,512400.00,4412400.00\n'),
  ek: put('ek.csv', 'ad;deger\nBursa;7\nKonya;8,5\n'),
  ek2: put('ek2.csv', 'id;ad;deger\n100;Yüz;1\n101;Yüz bir;2\n'),
  ek3: put('ek3.csv', 'id;ad;deger\n100;Yüz yeni;10\n102;Yüz iki;3\n'),
  bozuk: put('bozuk.csv', 'ad;deger\nİyi;1\nKötü;elma\n'),
  cift: put('cift.csv', 'kod;ad\nA;bir\nB;iki\nA;yine\n'),
  cocuk: put('cocuk.csv', 'ust_id;ad\n1;a\n5;b\n'),
  bos: put('bos.csv', 'ad;deger\nyeni 1;3\nyeni 2;9\n'),
  bos2: put('bos2.csv', 'ad;deger\nyeni 1;3\nyeni 2;4\n'),
  gj: put('pt.geojson', '{"type":"FeatureCollection","features":[{"type":"Feature","properties":{"no":1,"ad":"Ankara","etiket":{"a":1}},"geometry":{"type":"Point","coordinates":[32.85,39.92,870]}},{"type":"Feature","properties":{"no":2,"ad":"İzmir"},"geometry":{"type":"MultiPolygon","coordinates":[[[[27,38],[27,38.1],[27.1,38.1],[27.1,38],[27,38]]]]}},{"type":"Feature","properties":{"no":3,"ad":"yok"},"geometry":null}]}'),
  kml: put('yer.kml', '<?xml version="1.0" encoding="UTF-8"?><kml xmlns="http://www.opengis.net/kml/2.2"><Document><Placemark><name>Kızılay</name><description>Meydan</description><ExtendedData><Data name="tur"><value>meydan</value></Data></ExtendedData><Point><coordinates>32.8541,39.9208,0</coordinates></Point></Placemark><Placemark><name>Park</name><Polygon><outerBoundaryIs><LinearRing><coordinates>32.85,39.92,0 32.86,39.92,0 32.86,39.93,0 32.85,39.93,0 32.85,39.92,0</coordinates></LinearRing></outerBoundaryIs><innerBoundaryIs><LinearRing><coordinates>32.853,39.923,0 32.857,39.923,0 32.857,39.927,0 32.853,39.927,0 32.853,39.923,0</coordinates></LinearRing></innerBoundaryIs></Polygon></Placemark></Document></kml>'),
  zip: put('poly.zip', zip(['shp', 'dbf', 'prj', 'cpg', 'shx'].map(k => ['veri/poly.' + k, fs.readFileSync(shp(k))]))),
  // a workbook as Excel writes it: shared strings, a date kept as a day number with a date style
  xlsx: put('liste.xlsx', zip([
    ['[Content_Types].xml', '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/></Types>'],
    ['_rels/.rels', '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'],
    ['xl/workbook.xml', '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Boş" sheetId="1" r:id="rId1"/><sheet name="Liste" sheetId="2" r:id="rId2"/></sheets></workbook>'],
    ['xl/_rels/workbook.xml.rels', '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="x/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="x/worksheet" Target="/xl/worksheets/sheet2.xml"/></Relationships>'],
    ['xl/styles.xml', '<?xml version="1.0"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>'],
    ['xl/sharedStrings.xml', '<?xml version="1.0"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Ürün</t></si><si><t>Adet</t></si><si><t>Tarih</t></si><si><r><t>Çay </t></r><r><t>bardağı</t></r></si><si><t>Şeker</t></si></sst>'],
    ['xl/worksheets/sheet1.xml', '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>tek</t></is></c></row></sheetData></worksheet>'],
    ['xl/worksheets/sheet2.xml', '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row><row r="2"><c r="A2" t="s"><v>3</v></c><c r="B2"><v>12</v></c><c r="C2" s="1"><v>45356</v></c></row><row r="3"><c r="A3" t="s"><v>4</v></c><c r="C3" s="1"><v>45357.5</v></c></row></sheetData></worksheet>'],
  ].map(([k, v]) => [k, Buffer.from(v)]))),
};
for (const k of ['shp', 'dbf', 'cpg', 'shx']) fs.copyFileSync(shp(k), 'yok.' + k);// the same shapes with no .prj beside them
F.kmz = put('yer.kmz', zip([['doc.kml', fs.readFileSync(F.kml)]]));

/* ---- the screen ---- */
async function open(files) {
  await js(`iaDrop(ia);ia=newIa();show('aktar');await until(()=>INF&&$('#ia-file'))`);
  const dom = await c('DOM.getDocument'), input = await c('DOM.querySelector', { nodeId: dom.root.nodeId, selector: '#ia-file' });
  await c('DOM.setFileInputFiles', { nodeId: input.nodeId, files });
  return js(`await until(()=>ia.src||ia.err);if(ia.err)return ia.err;await until(()=>!ia.g||!ia.g.kind||ia.g.sure||ia.g.note||ia.g.cand);return ''`);
}
// set: script run first (choices on the screen). go: also press "Aktar" and say yes.
// izin: what the button "Yetki ver" does, without its dialog (yetki.mjs goes through that)
const press = async (set = '', go = true, izin = true) => { const e = await js(`${set};aktarDraw();return ${izin}&&iaEksik().length>0`); if (typeof e === 'string') return e; if (e) { const w = yanitla('demo', YON), x = await js(IZIN); await w; if (x) return x; } return js(BAS(go)); };
const IZIN = `const u=ia.mode==='old';await api('yetki/ver',{yonetici:{},...(u?{table:ia.table,update:ia.conflict==='update'||ia.fill_key,truncate:ia.truncate}:{schema:ia.schema})});INF=await api('imp/info',u?{table:ia.table}:{});if(INF.target)ia.tgt=INF.target;aktarDraw()`;
const BAS = go => `const o={ready:iaReady()};if(o.ready)return{...o,not:ia.g?.note,sure:ia.g?.sure};$('#msg').hidden=true;$('#ia-check').click();await until(()=>ia.work);await until(()=>!ia.work);o.chk=ia.chk;o.msg=$('#msg').hidden?'':$('#msg').textContent;
  if(!${go}||!ia.chk||ia.chk.errors.length)return o;if($('#ia-run').disabled)return{...o,msg:'Aktar kapalı'};$('#msg').hidden=true;$('#ia-run').click();await until(()=>$('dialog.dlg'));o.dlg=$('dialog.dlg').innerText.replace(/\\s+/g,' ');$('dialog.dlg .go').click();
  await until(()=>ia.res||(!ia.work&&!$('dialog.dlg')&&!$('#msg').hidden));o.res=ia.res;o.msg=$('#msg').hidden?'':$('#msg').textContent;o.done=$('.ia-done')?.innerText||'';return o`;
const old = name => `iaAct('mode:old');iaSet('table',${JSON.stringify(name)});await until(()=>ia.tgt||ia.terr)`;

yanitla('demo', YON); console.log(t.url, JSON.stringify(await api('yetki/kur', { host: '127.0.0.1', port: +PORT, db: 'demo', ssl: 'prefer', yonetici: {}, okuyan: OKU, yazan: YAZ })).slice(0, 80), await connect());
psql(`drop table if exists ak_kisi, ak_poly, ak_poly3, ak_yok, ak_yx, ak_gj, ak_kml, ak_xl, ak_seri, ak_elle, ak_tek, ak_ham, ak_hedef, ak_okur, ak_cocuk, ak_ust, ak_bos, ak_kmz, ak_birak, ak_izinsiz, ak_duz, ak_bolum, ak_sys_tek, ak_sys_bos, ak_sys_kar, ak_sys_sifir, ak_sys_geog, ak_sys_kural, ak_sys_yeni, ak_sys_uzak cascade;
create table ak_seri(id serial primary key, ad text not null, deger numeric(10,2));
insert into ak_seri(id, ad) select g, 'eski ' || g from generate_series(1, 5) g;  -- ids by hand: the sequence stays behind
create table ak_elle(id int primary key, ad text); insert into ak_elle values (7, 'yedi');
create table ak_tek(id int generated always as identity primary key, kod text unique, ad text);
create table ak_hedef(gid serial primary key, ad text, geom geometry(MultiPolygon, 5254));
create table ak_ust(id int primary key); insert into ak_ust values (1), (2);
create table ak_cocuk(id serial primary key, ust_id int references ak_ust, ad text);
-- the same table twice, plain and partitioned; one partition keeps its columns in another order
create table ak_duz(id int primary key, ad text, deger numeric);
create table ak_bolum(id int primary key, ad text, deger numeric) partition by range (id);
create table ak_bolum1(deger numeric, ad text, id int not null); alter table ak_bolum attach partition ak_bolum1 for values from (0) to (102);
create table ak_bolum2 partition of ak_bolum for values from (102) to (1000);
-- geometry columns that do not say their coordinate system
create table ak_sys_tek(id serial primary key, ad text, geom geometry); insert into ak_sys_tek(ad, geom) values ('eski', st_setsrid(st_makepoint(32, 39), 4326)), ('şekilsiz', null);
create table ak_sys_bos(id serial primary key, ad text, geom geometry);
create table ak_sys_kar(id serial primary key, ad text, geom geometry); insert into ak_sys_kar(ad, geom) values ('a', st_setsrid(st_makepoint(32, 39), 4326)), ('b', st_setsrid(st_makepoint(500000, 4400000), 32636));
create table ak_sys_sifir(id serial primary key, ad text, geom geometry); insert into ak_sys_sifir(ad, geom) values ('eski', st_makepoint(500000, 4400000));
create table ak_sys_geog(id serial primary key, ad text, geom geography);
create table ak_sys_kural(id serial primary key, ad text, geom geometry, constraint enforce_srid_geom check (st_srid(geom) = 0));
create table ak_sys_yeni(id serial primary key, ad text, geom geometry);
create extension if not exists postgres_fdw; create server if not exists baska foreign data wrapper postgres_fdw options (host '127.0.0.1', port '1');
create table ak_sys_uzak(id int, ad text, geom geometry) partition by range (id); create table ak_sys_uzak1 partition of ak_sys_uzak for values from (0) to (1000);
create foreign table ak_sys_uzak2 partition of ak_sys_uzak for values from (1000) to (2000) server baska;
create table ak_izinsiz(id serial primary key, ad text, deger numeric); insert into ak_izinsiz(ad) values ('duran');
create table ak_bos(id serial primary key, ad text not null, deger numeric check (deger < 8)); insert into ak_bos(ad, deger) values ('eski 1', 1), ('eski 2', 2);`);

// 1) text file as Excel in Turkey saves it
let e = await open([F.kisi]);
let st = await js(`return {enc:ia.opts.enc,delim:ia.opts.delim,fmt:ia.fmt,g:[ia.g.kind,ia.g.x,ia.g.y,ia.g.srid],cols:ia.cols.map(c=>c.name+':'+c.ty+(c.on?'':'-'))}`);
ok('CSV: Türkçe karakter kodu, ayırıcı, ondalık virgül ve tarih sırası kendiliğinden bulunur', !e && st.enc === 'windows-1254' && st.delim === ';' && st.fmt.decimal === ',' && st.fmt.dates === 'DMY', st);
ok('CSV: tipler tahmin edilir, baştaki sıfır korunur (telefon metin kalır)', st.cols.join() === 'no:integer,adi_soyadi:text,dogum_tarihi:date,maas:numeric,boylam:numeric-,enlem:numeric-,telefon:text', st.cols);
ok('CSV: Boylam / Enlem kolonları geometri olarak önerilir, derece ise 4326', st.g.join() === 'xy,5,6,4326', st.g);
let r = await press(`ia.name='ak_kisi'`);
ok('CSV: onay penceresi veritabanını, tabloyu ve satır sayısını söyler', /demo veritabanında "public"\."ak_kisi" .* 3 satır/.test(r.dlg || ''), r);
ok('CSV: yeni tabloya 3 satır', r.res?.inserted === 3 && r.res.created, r);
ok('CSV: değerler doğru yazıldı', q(`select no, adi_soyadi, dogum_tarihi, maas, telefon, st_astext(geom), st_srid(geom) from ak_kisi order by id`) === '1|Çağrı Şahin|1990-03-05|12345.50|05321234567|POINT(32.85 39.92)|4326\n2|Işıl; Öztürk|1985-12-31|9000.00|05329876543|POINT(27.14 38.42)|4326\n3|Ümit "Uzun" Ğ|||||', q(`select * from ak_kisi`));
ok('CSV: anahtar kolonu ve mekânsal indeks eklendi', q(`select count(*) from pg_indexes where tablename = 'ak_kisi'`) === '2' && q(`insert into ak_kisi(no) values (9) returning id`) === '4');

// files that lie about their own size or shape are refused before they fill the memory
const kirik = (ad, src, f) => { const b = Buffer.from(fs.readFileSync(src)); f(b); return put(ad, b); }, xl = zip([['xl/workbook.xml', '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="A" sheetId="1" r:id="rId1"/></sheets></workbook>'], ['xl/_rels/workbook.xml.rels', '<Relationships><Relationship Id="rId1" Type="x/worksheet" Target="worksheets/sheet1.xml"/></Relationships>'], ['xl/worksheets/sheet1.xml', '<worksheet><sheetData><row r="1"><c r="A1"><v>1</v></c><c r="XFD1"><v>2</v></c></row></sheetData></worksheet>']].map(([k, v]) => [k, Buffer.from(v)]));
e = [await open([put('uzak.xlsx', xl)])];
fs.copyFileSync(shp('dbf'), 'parca.dbf'); fs.copyFileSync(shp('prj'), 'parca.prj'); kirik('parca.shp', shp('shp'), b => b.writeInt32LE(-5, 100 + 8 + 44)); e.push(await open(['shp', 'dbf', 'prj'].map(k => path.resolve('parca.' + k))));
e.push(await open([kirik('yalan.zip', F.zip, b => { let i = -1; while ((i = b.indexOf(Buffer.from([0x50, 0x4b, 1, 2]), i + 1)) >= 0) b.writeUInt32LE(9, i + 24); })]));
ok('Boyu ya da biçimi yalan söyleyen dosya reddedilir', /1000 kolondan/.test(e[0]) && /parça sınırları/.test(e[1]) && /yazdığı boydan büyük/.test(e[2]), e);

// 2) shapefile in a zip: projected, with Z, one ring with a hole, one shape of two parts
e = await open([F.zip]);
st = await js(`return {srid:ia.g.srid,name:ia.g.name,why:ia.g.why,land:ia.g.land,z:ia.src.geom.z,kinds:ia.src.geom.kinds,enc:ia.opts.enc,idcol:ia.idcol,sample:ia.src.sample.map(r=>r[2])}`);
ok('SHP: .prj dosyasından koordinat sistemi tanınır', !e && st.srid === 5254 && /TM30/.test(st.name) && st.land?.[0] > 29 && st.land[0] < 31, st);
ok('SHP: .cpg ile Türkçe öznitelikler doğru okunur', st.sample.join() === 'Çiğdem Şükrü İğne,İki parça,Düz' && st.z === true, st);
r = await press(`ia.name='ak_poly'`);
ok('SHP: kontrol raporu MultiPolygon, 4326 ve Türkiye içinde bir alan gösterir', r.chk?.geom?.type === 'MultiPolygon' && r.chk.geom.to === 4326 && r.chk.geom.box[0] > 29.9 && r.chk.geom.box[3] < 39.8 && !r.chk.warns.length, r.chk);
ok('SHP: Z atılır, 4326 olarak yazılır', q(`select string_agg(distinct st_srid(geom) || ' ' || st_ndims(geom) || ' ' || geometrytype(geom), ',') from ak_poly`) === '4326 2 MULTIPOLYGON', q(`select st_asewkt(geom) from ak_poly limit 1`));
ok('SHP: delikli alan ve iki parçalı şekil bozulmaz', q(`select string_agg(st_numgeometries(geom) || '/' || st_nrings(geom) || '/' || round(st_area(geom::geography)) || '/' || st_isvalid(geom), ' ' order by id) from ak_poly`) === '1/2/9600/true 2/2/5000/true 1/1/100/true', q(`select st_numgeometries(geom), st_nrings(geom), st_area(geom::geography) from ak_poly`));
ok('SHP: öznitelikler ve tipler', q(`select id, ad, alan, tarih from ak_poly order by id`) === '1|Çiğdem Şükrü İğne|123.45|2024-03-05\n2|İki parça|9.50|2023-12-31\n3|Düz||', q(`select * from ak_poly`));

// 3) the same shapes as loose files, kept in their own system with Z
e = await open(['shp', 'dbf', 'prj', 'cpg'].map(shp));
r = await press(`ia.name='ak_poly3';iaSet('g.dims','');iaSet('g.to','src')`);
ok('SHP: istenirse kendi sisteminde ve Z ile kalır', !e && r.res?.inserted === 3 && q(`select string_agg(distinct st_srid(geom) || ' ' || st_ndims(geom), ',') || ' ' || min(st_zmin(geom)) || ' ' || max(st_zmax(geom)) || ' ' || round(sum(st_area(geom))) from ak_poly3`) === '5254 3 0 950 14700', r);

// 4) no .prj: nothing is written until the system is chosen; the list says where each would put the data
e = await open(['shp', 'dbf', 'cpg', 'shx'].map(k => path.resolve('yok.' + k)));
st = await js(`return {sure:ia.g.sure,ready:iaReady(),cand:(ia.g.cand||[]).filter(c=>inTR(c.land)).map(c=>c.srid),out:(ia.g.cand||[]).filter(c=>!inTR(c.land)).map(c=>c.srid),notes:ia.src.notes}`);
ok('SHP .prj yoksa: sistem seçilmeden kontrol başlamaz', !e && st.sure === false && /koordinat sistemini seç/.test(st.ready) && st.notes.some(x => /\.prj yok/.test(x)), st);
ok('SHP .prj yoksa: adaylar ilk noktanın düştüğü yerle listelenir', st.cand.includes(5254) && st.cand.includes(32636) && st.out.includes(3857), st);
r = await press(`ia.name='ak_yok';$('input[name=ia-srid][value="5254"]').click();await until(()=>ia.g.sure)`);
ok('SHP .prj yoksa: seçilen sistemle doğru yere yazılır', r.res?.inserted === 3 && q(`select round(st_x(st_centroid(geom))::numeric, 3) || ' ' || round(st_y(st_centroid(geom))::numeric, 3) from ak_yok where id = 1`) === q(`select round(st_x(st_centroid(geom))::numeric, 3) || ' ' || round(st_y(st_centroid(geom))::numeric, 3) from ak_poly where id = 1`), r);

// 5) X and Y in metres with the national habit (X is north)
e = await open([F.yx]);
st = await js(`return [ia.g.kind,ia.cols[ia.g.x-1].file,ia.cols[ia.g.y-1].file,ia.g.sure]`);
ok('CSV X/Y: büyük olan değer kuzey sayılır, sistem sorulur', !e && st.join() === 'xy,y,x,false', st);
r = await press(`ia.name='ak_yx';iaSet('g.pick','5254')`);
ok('CSV X/Y: 5254 → 4326', q(`select string_agg(st_astext(geom, 5), ' ' order by id) from ak_yx`) === 'POINT(30.14425 39.84515) POINT(30.14488 39.84564)', r);

// 6) GeoJSON and KML
e = await open([F.gj]);
r = await press(`ia.name='ak_gj'`);
ok('GeoJSON: nokta, çoklu alan ve geometrisiz satır', !e && q(`select string_agg(coalesce(st_asewkt(geom, 3), 'yok'), ' ' order by no) || ' ' || max(etiket) from ak_gj`) === 'SRID=4326;POINT(32.85 39.92) SRID=4326;MULTIPOLYGON(((27 38,27 38.1,27.1 38.1,27.1 38,27 38))) yok {"a":1}', q(`select no, st_asewkt(geom), etiket from ak_gj`));
e = await open([F.kml]);
r = await press(`ia.name='ak_kml'`);
ok('KML: ad, açıklama, ek veri ve delikli alan', !e && q(`select string_agg(ad || '/' || coalesce(aciklama, '') || '/' || coalesce(tur, '') || '/' || geometrytype(geom) || '/' || st_nrings(geom) || '/' || st_ndims(geom), ' ' order by id) from ak_kml`) === 'Kızılay/Meydan/meydan/POINT/0/2 Park///POLYGON/2/2', q(`select * from ak_kml`));
e = await open([F.kmz]);
r = await press(`ia.name='ak_kmz'`);
ok('KMZ: içindeki KML okunur', !e && r.res?.inserted === 2 && q(`select string_agg(ad || '/' || geometrytype(geom), ' ' order by id) from ak_kmz`) === 'Kızılay/POINT Park/POLYGON', r);

// 6b) a file dropped on the window
r = await js(`iaDrop(ia);ia=newIa();show('aktar');await until(()=>INF&&$('#drop'));const d=new DataTransfer();d.items.add(new File(['kod;ad\\nB1;bırakıldı\\n'],'birak.csv'));$('#drop').dispatchEvent(new DragEvent('drop',{dataTransfer:d,bubbles:true,cancelable:true}));await until(()=>ia.src||ia.err);return ia.err||ia.src.name`);
ok('Pencereye bırakılan dosya açılır', r === 'birak.csv', r);
r = await press(`ia.name='ak_birak'`);
ok('Bırakılan dosya aktarılır', r.res?.inserted === 1 && q(`select kod || ':' || ad from ak_birak`) === 'B1:bırakıldı', r);

// 7) Excel: second sheet, shared strings, dates
e = await open([F.xlsx]);
st = await js(`return {sheets:ia.opts.sheets,sheet:ia.opts.sheet}`);
r = await js(`iaSet('opt.sheet','Liste');await until(()=>ia.src&&ia.opts.sheet==='Liste'&&!ia.work);return ia.cols.map(c=>c.name+':'+c.ty)`);
ok('Excel: sayfa seçilir, başlıklar ve tipler okunur', !e && st.sheets.join() === 'Boş,Liste' && r.join() === 'urun:text,adet:integer,tarih:timestamp', [st, r]);
r = await press(`ia.name='ak_xl'`);
ok('Excel: tarih gün sayısından çevrilir, parçalı metin birleşir', q(`select string_agg(urun || '/' || coalesce(adet::text, '') || '/' || tarih, ' ' order by id) from ak_xl`) === 'Çay bardağı/12/2024-03-05 00:00:00 Şeker//2024-03-06 12:00:00', q(`select * from ak_xl`));

// 8) existing table whose sequence fell behind its rows
e = await open([F.ek]);
r = await press(old('ak_seri') + `;iaSet('fix_seq',false)`, false);
st = await js(`return ia.cols.map(c=>c.file+'>'+c.to)`);
ok('Var olan tablo: kolonlar adına göre eşlenir, sıradan gelen anahtar eşlenmez', st.join() === 'ad>ad,deger>deger', st);
ok('Geride kalan sıra: düzeltme kapalıysa aktarım durdurulur', r.chk?.errors.some(x => /sırası geride/.test(x)) && r.chk.key.seqs[0].behind === true, r.chk);
r = await press(`iaSet('fix_seq',true)`);
ok('Geride kalan sıra: düzeltilir ve satırlar sıradaki numaraları alır', r.res?.inserted === 2 && r.res.seqs[0]?.to === 5 && q(`select string_agg(id || ':' || ad || ':' || deger, ' ' order by id) from ak_seri where id > 5`) === '6:Bursa:7.00 7:Konya:8.50', [r.res, q(`select * from ak_seri`)]);
ok('Aktarımdan sonra elle ekleme çakışmaz', q(`insert into ak_seri(ad) values ('sonra') returning id`) === '8');

// 9) key values from the file: the sequence follows them
e = await open([F.ek2]);
r = await press(old('ak_seri') + `;iaSet('col.0.to','id')`);
ok('Anahtar dosyadan gelirse sıra en büyük değere çekilir', r.res?.inserted === 2 && r.res.seqs.some(x => x.to === 101) && q(`insert into ak_seri(ad) values ('yüz iki olmalı') returning id`) === '102', r);
e = await open([F.ek3]);
r = await press(old('ak_seri') + `;iaSet('col.0.to','id')`, false);
ok('Aynı anahtar: varsayılan davranış durmak', r.chk?.errors.some(x => /anahtarı tabloda zaten var/.test(x)), r.chk);
r = await press(`iaSet('conflict','skip')`);
ok('Aynı anahtar: atla', r.res?.inserted === 0 && r.res.skipped === 2 && q(`select ad from ak_seri where id = 100`) === 'Yüz', r.res);
e = await open([F.ek3]);
r = await press(old('ak_seri') + `;iaSet('col.0.to','id');iaSet('conflict','update')`);
ok('Aynı anahtar: güncelle', /güncellenecek/.test(r.dlg || '') && r.res?.updated === 2 && q(`select string_agg(ad || ':' || deger, ' ' order by id) from ak_seri where id in (100, 102)`) === 'Yüz yeni:10.00 Yüz iki:3.00', r.res);

// 10) a key with no sequence and no default
e = await open([F.ek]);
r = await press(old('ak_elle'), false);
ok('Sırasız anahtar: değer yoksa aktarım durur', r.chk?.errors.some(x => /Zorunlu kolonlar/.test(x) && /id/.test(x)), r.chk);
r = await press(`iaSet('fill_key',true)`);
ok('Sırasız anahtar: istenirse en büyük değerden devam eder', r.res?.inserted === 2 && q(`select string_agg(id || ':' || ad, ' ' order by id) from ak_elle`) === '7:yedi 8:Bursa 9:Konya', q(`select * from ak_elle`));

// 10b) the same keys again, into a plain and into a partitioned table: what is new and what is updated is counted right
for (const [tablo, ad] of [['ak_duz', 'Düz tablo'], ['ak_bolum', 'Bölümlü tablo']]) {
  const yaz = async (f, set, anahtar = `iaSet('col.0.to','id')`) => { await open([f]); const x = await press(`${old(tablo)};${anahtar};${set}`); return [x.res?.inserted, x.res?.updated, x.res?.skipped].join() + (x.msg || ''); };
  const ne = () => q(`select string_agg(id || ':' || ad || ':' || deger, ' ' order by id) from ${tablo}`);
  r = [await yaz(F.ek2, ''), ne(), await yaz(F.ek3, `iaSet('conflict','skip')`), ne(), await yaz(F.ek2, `iaSet('conflict','update')`)];
  psql(`delete from ${tablo} where id = 102`); r.push(await yaz(F.ek3, `iaSet('conflict','update')`), ne(), await yaz(F.ek2, `iaSet('truncate',true)`), ne(), await yaz(F.ek, `iaSet('fill_key',true)`, ''), ne());
  ok(ad + ': dur, atla, güncelle, boşalt ve anahtarı doldur yazar, eklenen / güncellenen / atlanan doğru sayılır', JSON.stringify(r) === JSON.stringify(['2,0,0', '100:Yüz:1 101:Yüz bir:2', '1,0,1', '100:Yüz:1 101:Yüz bir:2 102:Yüz iki:3', '0,2,0', '1,1,0', '100:Yüz yeni:10 101:Yüz bir:2 102:Yüz iki:3', '2,0,0', '100:Yüz:1 101:Yüz bir:2', '2,0,0', '100:Yüz:1 101:Yüz bir:2 102:Bursa:7 103:Konya:8.5']), r);
}

// 11) a cell that does not fit: found before anything is written
e = await open([F.bozuk]);
r = await press(old('ak_seri'), false);
ok('Uymayan hücre: satır numarası ve değerle raporlanır, Aktar kapalı kalır', r.chk?.errors.some(x => /"deger" kolonunda 1 hücre/.test(x)) && r.chk.cols.find(x => x.name === 'deger').sample[0].join() === '2,elma' && await js(`return $('#ia-run').disabled`), r.chk);
let rowsBefore = q(`select count(*) from ak_seri`);
r = await js(`try{await api('imp/run',iaPlan());return 'yazdı'}catch(e){return e.message}`);
ok('Uymayan hücre: sunucu da yazmayı reddeder, tablo değişmez', r !== 'yazdı' && q(`select count(*) from ak_seri`) === rowsBefore, r);

// 12) all or nothing: the third row breaks a unique rule the check can not see
e = await open([F.cift]);
r = await press(old('ak_tek'));
ok('Hata olursa hiçbir satır yazılmaz ve neden söylenir', !r.res && /zaten var/.test(r.msg) && q(`select count(*) from ak_tek`) === '0', r);

// 13) existing geometry column decides: system, dimension, multi
e = await open([F.zip]);
r = await press(old('ak_hedef'));
ok('Var olan geometri kolonu: kendi sistemine ve tipine çevrilir', r.res?.inserted === 3 && q(`select string_agg(distinct st_srid(geom) || ' ' || st_ndims(geom) || ' ' || geometrytype(geom), ',') || ' ' || round(sum(st_area(geom))) from ak_hedef`) === '5254 2 MULTIPOLYGON 14700', [r, q(`select st_asewkt(geom) from ak_hedef limit 1`)]);

// 13a) a column that does not say its system: the rows already there decide, else the file's own; the report says which
const sys = async (tablo, set = '', f = [F.zip]) => { await open(f); const x = await press(old(tablo) + ';' + set); return { to: x.chk?.geom?.to, w: (x.chk?.warns || []).join(' '), sayi: x.res?.inserted, hata: x.trim ? x : x.ready || x.msg || x.chk?.errors, tablo: q(`select string_agg(distinct st_srid(geom::geometry)::text, ',') || ' ' || round(st_xmin(st_extent(geom::geometry)) ) from ${tablo} where ad in ('İki parça', 'Düz')`) }; };
r = await sys('ak_sys_tek');
ok('Sistemi yazmayan kolon: tablodaki kayıtlar tek sistem kullanıyorsa şekiller ona dönüştürülür', r.sayi === 3 && r.to === 4326 && r.tablo === '4326 30' && /EPSG:4326/.test(r.w), r);
ok('Sistemi yazmayan kolon: ekran "EPSG:0" demez, kararın Kontrol et\'te çıkacağını söyler', await (async () => { await open([F.zip]); await press(old('ak_sys_tek'), false); const x = await js(`return $('#main').innerText`); return !/EPSG:0/.test(x) && /koordinat sistemi tanımlı değil/.test(x); })());
r = await sys('ak_sys_bos');
ok('Sistemi yazmayan boş tablo: dosyanın sistemi kaybolmaz', r.sayi === 3 && r.to === 5254 && /^5254 5/.test(r.tablo) && /EPSG:5254/.test(r.w), r);
r = await sys('ak_sys_kar');
ok('Sistemi yazmayan kolon: kayıtlar karışıksa dosyanın sistemi yazılır ve söylenir', r.sayi === 3 && r.to === 5254 && /^5254 5/.test(r.tablo) && /birden çok/.test(r.w), r);
r = await sys('ak_sys_sifir');
ok('Kayıtları da sistemsiz tablo: karıştırılmaz, sistemin yazılmayacağı söylenir', r.sayi === 3 && r.to === 0 && /^0 5/.test(r.tablo) && /SRID 0/.test(r.w), r);
r = await sys('ak_sys_sifir', `iaSet('truncate',true)`);
ok('Kayıtları sistemsiz tablo boşaltılıyorsa dosyanın sistemi yazılır', r.sayi === 3 && r.to === 5254 && /^5254 5/.test(r.tablo), r);
r = await sys('ak_sys_geog');
ok('Sistemi yazmayan geography kolonu: 4326 olarak yazılır', r.sayi === 3 && r.to === 4326 && r.tablo === '4326 30', r);
r = await sys('ak_sys_kural');
ok('Kuralı SRID 0 isteyen eski tablo: boş da olsa kurala uyulur', r.sayi === 3 && r.to === 0 && /^0 5/.test(r.tablo) && /kuralı/.test(r.w), r);
r = await sys('ak_sys_uzak', `iaSet('col.0.to','id')`);
ok('Okunamayan uzak bölüm aktarımı durdurmaz, söylenir', r.sayi === 3 && r.to === 5254 && /okunamadı/.test(r.w) && q(`select string_agg(distinct st_srid(geom)::text, ',') || count(*) from only ak_sys_uzak1`) === '52543', r);
// a .prj that fits no EPSG code
for (const k of ['shp', 'dbf', 'cpg', 'shx']) fs.copyFileSync(shp(k), 'ozel.' + k);
put('ozel.prj', fs.readFileSync(shp('prj'), 'utf8').trim().replace('TUREF / TM30', 'Yerel').replace('"central_meridian",30', '"central_meridian",31.25').replace(/,AUTHORITY\["EPSG","5254"\]\]$/, ']'));
const ozel = ['shp', 'dbf', 'prj', 'cpg', 'shx'].map(k => path.resolve('ozel.' + k));
psql('truncate ak_sys_sifir; insert into ak_sys_sifir(ad, geom) values (\'eski\', st_makepoint(500000, 4400000))');
r = await sys('ak_sys_sifir', '', ozel);
ok('EPSG kodu olmayan .prj, kayıtları sistemsiz tablo: koordinatlar olduğu gibi yazılır', r.sayi === 3 && r.to === 0 && /^0 5/.test(r.tablo) && /SRID 0/.test(r.w), r);
r = await sys('ak_sys_yeni', '', ozel);
ok('EPSG kodu olmayan .prj, boş tablo: sistem kaybolacağına kod istenir', r.sayi === undefined && /EPSG koduyla seç/.test(r.hata) && q('select count(*) from ak_sys_yeni') === '0', r);
await open([F.zip]); r = await press(old('ak_sys_yeni'), false); psql(`insert into ak_sys_yeni(ad, geom) values ('araya giren', st_setsrid(st_makepoint(32, 39), 4326))`);
r = [r.chk?.geom?.to, await js(`$('#msg').hidden=true;$('#ia-run').click();await until(()=>$('dialog.dlg'));$('dialog.dlg .go').click();await until(()=>ia.res||!$('#msg').hidden);return ia.res?'yazdı':$('#msg').textContent`), q('select count(*) from ak_sys_yeni')];
ok('Tablo kontrolden sonra değişir de sistem kayarsa yazılmaz, yeniden kontrol istenir', r[0] === 5254 && /Yeniden kontrol et/.test(r[1]) && r[2] === '1', r);

// 13b) a parent row that is not there: said before writing
e = await open([F.cocuk]);
r = await press(old('ak_cocuk'), false);
ok('Üst kaydı olmayan satır kontrolde satır numarasıyla çıkar', r.chk?.errors.some(x => /ust_id değeri public\.ak_ust tablosunda yok/.test(x)) && r.chk.fks[0].rows.join() === '2', r.chk);
r = await js(`try{await api('imp/run',iaPlan());return 'yazdı'}catch(e){return e.message}`);
ok('Üst kaydı olmayan satır yazılmaz', /Hiçbir satır yazılmadı/.test(r) && q(`select count(*) from ak_cocuk`) === '0', r);

// 13c) "Önce tabloyu boşalt": the dialog says so, and a failed import leaves the old rows where they were
e = await open([F.bos]);
r = await press(old('ak_bos') + `;iaSet('truncate',true)`);
ok('Boşalt: onay penceresi kayıtların silineceğini söyler', /Tablodaki bütün kayıtlar önce silinecek/.test(r.dlg || ''), r.dlg);
ok('Boşalt: aktarım hata verirse eski kayıtlar durur', !r.res && /Hiçbir satır yazılmadı/.test(r.msg) && q(`select string_agg(ad, ',' order by id) from ak_bos`) === 'eski 1,eski 2', [r.msg, q(`select * from ak_bos`)]);
e = await open([F.bos2]);
r = await press(old('ak_bos') + `;iaSet('truncate',true)`);
ok('Boşalt: başarılı aktarımda yalnız yeni kayıtlar kalır', r.res?.inserted === 2 && q(`select string_agg(ad, ',' order by id) from ak_bos`) === 'yeni 1,yeni 2', r.res);

// 14) names are data: quotes and SQL in them create nothing but an oddly named object, or are refused
const evil = `x"; drop table customers; --`, id = (await api('imp/begin', { cols: 1 })).id;
await api('imp/rows', { id, rows: [[null, 'a'], [null, 'b']] });
const base = { id, schema: 'public', name: 'ak_ham', idcol: 'id', decimal: '.', dates: 'YMD', trim: true, empty_null: true, cols: [{ src: 1, name: 'ad', ty: 'text' }] };
const tries = [{ name: evil }, { schema: evil }, { idcol: evil }, { cols: [{ src: 1, name: evil, ty: 'text' }] }, { cols: [{ src: 1, name: 'ad', ty: 'text); drop table customers; --' }] }, { cols: [{ src: 99, name: 'ad', ty: 'text' }] },
  { geom: { kind: 'wkt', wkt: 1, col: evil, from: 4326, to: 4326 } }, { geom: { kind: 'wkt', wkt: 1, col: 'g', from: 0, prj: `'); drop table customers; --`, to: 4326 } }, { decimal: `'; drop table customers; --` }, { dates: `MDY'; drop table customers; --` }, { conflict: `skip; drop table customers` }];
const seen = [];
for (const x of tries) for (const step of ['imp/check', 'imp/run']) { const a = await api(step, { ...base, ...x }); seen.push(a.error ? 'red' : step === 'imp/run' ? 'yazdı' : a.errors.length ? 'hata' : 'tamam'); if (step === 'imp/run' && !a.error) { psql(`drop table if exists "${evil.replace(/"/g, '""')}", ak_ham cascade`); const b = await api('imp/begin', { cols: 1 }); base.id = b.id; await api('imp/rows', { id: b.id, rows: [[null, 'a']] }); } }
ok('Adlar ve seçenekler veri olarak kalır: customers tablosu yerinde', q(`select count(*) from customers`) !== '' && !/HATA/.test(q(`select count(*) from customers`)) && q(`select count(*) from pg_tables where tablename = 'customers'`) === '1', seen);
const ty = await api('imp/check', { ...base, cols: [{ src: 1, name: 'ad', ty: 'text[]' }] });
ok('Tip adı yalnız listeden olabilir', !!ty.error || ty.errors?.length > 0, ty);
const srs = await api('imp/srs', { q: `'; drop table customers; --`, pts: [[1, 2]] });
ok('Koordinat sistemi araması metni parametre olarak geçirir', Array.isArray(srs.list) && srs.list.length === 0 && q(`select count(*) from pg_tables where tablename = 'customers'`) === '1', srs);
ok('Başkasının aktarım oturumuna satır eklenemez', /oturumu kapanmış/.test((await api('imp/rows', { id: 'ffffffffffffffffffffffffffffffff', rows: [[null, 'a']] })).error || ''));
await api('imp/cancel', { id: base.id });

// 15) a table without the right: the screen says so, and the server refuses whatever the page sends
e = await open([F.ek]);
r = await press(old('ak_izinsiz'), false, false);
ok('Yetkisiz tablo: ekran eksik yetkiyi söyler ve kontrole başlamaz', /yazma yetkisi ver/.test(r.ready || '') && /eksik yetki: ekleme, anahtar sırası/.test(await js(`return $('#main').innerText`)), r);
r = await api('imp/check', await js(`return iaPlan()`));
const r2 = await api('imp/run', await js(`return iaPlan()`));
ok('Yetkisiz tablo: istek elle gönderilse de sunucu yazdırmaz', (!!r.error || r.errors.length > 0) && !!r2.error && q(`select string_agg(ad, ',') from ak_izinsiz`) === 'duran', [r, r2]);
psql(`create schema kapali; create table kapali.t(id int)`);
const r3 = await api('imp/run', { ...(await js(`return iaPlan()`)), table: undefined, schema: 'kapali', name: 'ak_okur', idcol: 'id', cols: [{ src: 1, name: 'ad', ty: 'text' }] });
ok('Yetkisiz şema: yeni tablo oluşturulamaz', !!r3.error && q(`select count(*) from pg_tables where tablename = 'ak_okur'`) === '0', r3);
r = await js(`await api('logout');tok=(await api('connect',{host:'127.0.0.1',port:${PORT},user:'dbmanager_user',password:'${OKU}',db:'demo',ssl:'prefer'})).token;try{await api('imp/begin',{cols:1});return 'açıldı'}catch(e){return e.message}`);
ok('Okuyan kullanıcı aktarım yapamaz', /Aktarım kullanıcısı gerekli/.test(r), r);
console.log('demo', await connect());
// what is written is exactly what was checked and confirmed, whatever happens on the screen meanwhile
psql('create table ak_bir(id serial primary key, ad text, deger numeric); create table ak_iki(id serial primary key, ad text, deger numeric)'); await js('await load()');
for (const x of ['ak_bir', 'ak_iki']) { const w = yanitla('demo', YON); await js(`await api('yetki/ver',{yonetici:{},table:S.tables.find(t=>t.name==='${x}').oid})`); await w; }
e = await open([F.ek]);
r = await js(`const o={},b=S.tables.find(t=>t.name==='ak_bir').oid,i=S.tables.find(t=>t.name==='ak_iki').oid;iaAct('mode:old');iaSet('table','ak_bir');await until(()=>ia.tgt);await iaCheck();o.kontrol=ia.chk?.errors;
  const q=iaRun();await until(()=>$('dialog.dlg'));palette();o.pal=!!$('#pal');ia.table=i;$('dialog.dlg .go').click();await q;o.ad=ia.res?.table;
  iaDrop(ia);return o`);
ok('Onay penceresi açıkken seçim değişse de yalnız onaylanan tabloya yazılır; hızlı bul onun üstüne açılmaz', r.kontrol?.length === 0 && r.pal === false && /ak_bir/.test(r.ad) && q('select (select count(*) from ak_bir) || $$ $$ || (select count(*) from ak_iki)') === '2 0', r);
e = await open([F.ek]);
r = await js(`const o={},b=S.tables.find(t=>t.name==='ak_bir').oid,i=S.tables.find(t=>t.name==='ak_iki').oid;iaAct('mode:old');iaSet('table','ak_bir');await until(()=>ia.tgt);await iaCheck();ia.table=i;await iaRun();o.not=$('#msg').textContent;o.dlg=!!$('dialog.dlg');o.chk=ia.chk;
  show('dict');tabloIs('aktar',i);await until(()=>ia.tgt?.name==='ak_iki'||ia.terr||ia.table===i&&ia.tgt);o.hedef=T[ia.table]?.name;o.dosya=!!ia.src;return o`);
ok('Kontrolden sonra değişen seçim yazılmaz, yeniden kontrol istenir; hızlı bulda seçilen tablo hedef olur, dosya kalır', /Seçim kontrolden sonra değişti/.test(r.not) && r.dlg === false && r.chk === null && r.hedef === 'ak_iki' && r.dosya === true, r);
psql('drop table ak_bir, ak_iki'); await js('await load()');
ok('İnceleme ekranları yeni tabloları görür', (await api('schema')).tables.some(x => x.name === 'ak_poly'));

// 16) a database without PostGIS: text files as usual, shapes are left out and the screen says so
console.log('big', await connect('big'));
A[A.length - 1] = 'big'; psql('drop table if exists ak_ek, ak_sekilsiz cascade');
e = await open([F.ek]);
r = await press(`ia.name='ak_ek'`);
ok('PostGIS yoksa: CSV aktarılır', !e && r.res?.inserted === 2 && q(`select count(*) || ' ' || sum(deger) from ak_ek`) === '2 15.5', r);
e = await open([F.zip]);
st = await js(`return {gis:INF.gis,g:ia.g,text:$('#main').innerText}`);
r = await press(`ia.name='ak_sekilsiz'`);
ok('PostGIS yoksa: Shapefile özniteliklerle aktarılır, ekran şekillerin yazılmayacağını söyler', !e && st.gis === false && /PostGIS kurulu değil/.test(st.text) && r.res?.inserted === 3 && q(`select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'ak_sekilsiz'`) === 'gid,id,ad,alan,tarih', [st.gis, r]);
psql('drop table if exists ak_ek, ak_sekilsiz cascade'); A[A.length - 1] = 'demo';
if (errs.length) { bad++; console.log('SAYFA HATASI', [...new Set(errs)]); }
console.log(bad ? `\n${bad} HATA` : '\nHEPSİ GEÇTİ'); process.exitCode = bad ? 1 : 0; s.close(); kapat();
