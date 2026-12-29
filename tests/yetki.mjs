// Kullanıcılar, yetkiler, parolalar: ilk kurulum ekrandan yapılır, sonuç psql ile okunur. İkinci açılışta (arg 2) ne hatırlandığına bakılır.
import fs from 'fs'; import net from 'net'; import { spawnSync } from 'child_process'; import { yanitla, kapat } from './pencere.mjs';
const PORT = process.env.PGPORT_TEST || '55432', ASAMA = process.argv[2] || '1', YON = process.env.PGPASSWORD;
const psql = (sql, user = 'demo', pw = YON) => { fs.writeFileSync('x.sql', sql); const r = spawnSync(`${process.env.PGBIN || 'C:/Program Files/PostgreSQL/17/bin'}/psql`, ['-h', '127.0.0.1', '-p', PORT, '-U', user, '-d', 'demo', '-qAt', '-F', '|', '-v', 'ON_ERROR_STOP=1', '-f', 'x.sql'], { encoding: 'utf8', env: { ...process.env, PGPASSWORD: pw, PGCLIENTENCODING: 'UTF8' } }); return r.status === 0 ? r.stdout.replace(/\r\n/g, '\n').trim() : 'HATA ' + r.stderr; };
const t = (await (await fetch(`http://127.0.0.1:${process.env.DEVTOOLS_TEST || 9333}/json`)).json()).find(x => x.type === 'page' && x.url.startsWith('http://app.localhost'));
const s = new WebSocket(t.webSocketDebuggerUrl); await new Promise(r => s.onopen = r);
let n = 0, bad = 0; const p = {}, errs = [];
s.onmessage = m => { const d = JSON.parse(m.data); if (d.id) p[d.id](d.result ?? d.error); else if (d.method === 'Runtime.exceptionThrown') errs.push(d.params.exceptionDetails.exception?.description); };
const c = (method, params = {}) => new Promise(r => { p[++n] = r; s.send(JSON.stringify({ id: n, method, params })); });
const js = async e => { const r = await c('Runtime.evaluate', { expression: `(async()=>{const ww=ms=>new Promise(r=>setTimeout(r,ms));const until=async(f,ms=30000)=>{const t=Date.now();while(!(await f())){if(Date.now()-t>ms)throw Error('zaman aşımı: '+f);await ww(40)}};${e}})()`, awaitPromise: true, returnByValue: true }); return r.exceptionDetails ? 'EXC ' + r.exceptionDetails.exception.description : r.result.value; };
const api = async (a, b = {}) => JSON.parse(await js(`try{return JSON.stringify(await api(${JSON.stringify(a)},${JSON.stringify(b)}))}catch(e){return JSON.stringify({error:e.message})}`));
const ok = (name, v, more = '') => { if (!v) bad++; console.log(v ? 'OK  ' : 'FAIL', name, v ? '' : typeof more === 'string' ? more : JSON.stringify(more)); };
const OKU = 'okuyan-parola-12', YAZ = 'yazan-parola-1234', YER = { host: '127.0.0.1', port: +PORT, db: 'demo', ssl: 'prefer' }, Y = { user: 'demo', password: YON };
const son = () => { if (errs.length) { bad++; console.log('SAYFA HATASI', [...new Set(errs)]); } console.log(bad ? `\n${bad} HATA` : '\nHEPSİ GEÇTİ'); process.exitCode = bad ? 1 : 0; s.close(); kapat(); };
await c('Runtime.enable'); await js(`await until(()=>$('#login form'))`);

asil: {
if (ASAMA === '2') {
  const mem = await js(`return JSON.stringify([MEM.conn?.user,MEM.conn?.db,'password' in (MEM.conn||{}),$('#login form').user.value,$('#login form').password.value])`);
  ok('son bağlantı uygulama kapanıp açılınca hatırlanır, parola saklanmaz', mem === '["dbmanager_user","demo",false,"dbmanager_user",""]', mem);
  son(); break asil;
}
// what an older version left in a readable file is taken over, encrypted, and the file goes
let r = await js(`await until(()=>MEM.conn);return [MEM.conn.port,$('#login form').user.value]`);
ok('Eski açık ayar dosyası devralınır ve silinir; kullanıcı olarak postgres önerilmez', r?.[0] === +PORT && r[1] === 'dbmanager_user' && !fs.existsSync('lad/pgdbmanager/ayar.json') && !fs.readFileSync('lad/pgdbmanager/ayar.bin').includes('127.0.0.1'), r);

// 1) who may not log in
const gir = (user, password, ek = {}) => api('connect', { ...YER, user, password, ...ek });
r = await gir('demo', YON); ok('Yönetici günlük kullanıma giremez', /yönetici yetkisi taşıyor/.test(r.error), r);
psql(`create role yazabilen login password 'yazabilen-parola'; grant insert on customers to yazabilen; create role gizli_yonetici login password 'gizli-parola-12'; grant demo to gizli_yonetici; alter role gizli_yonetici noinherit; create role dosyaci login password 'dosyaci-parola'; grant pg_read_server_files to dosyaci`);
r = await gir('yazabilen', 'yazabilen-parola'); ok('Bir tabloya bile yazabilen giremez', /1 tabloya yazabiliyor/.test(r.error), r);
r = await gir('gizli_yonetici', 'gizli-parola-12'); ok('Yöneticiye dönüşebilen giremez', /yönetici yetkisi/.test(r.error), r);
r = await gir('dosyaci', 'dosyaci-parola'); ok('Sunucunun dosyalarını okuyabilen giremez', /yönetici yetkisi/.test(r.error), r);
r = await gir('okur', 'okur-parolasi-1'); ok('Kurumun kendi salt okur kullanıcısı girebilir', !!r.token, r);

// ... by any way to write or to become somebody else, not only by the right on a whole table
psql(`create role y_kolon login password 'y-kolon-parola'; grant update (name) on customers to y_kolon; create role y_sema login password 'y-sema-parola'; create schema y_acik; grant create on schema y_acik to y_sema;
create role y_ozet login noinherit password 'y-ozet-parola'; grant pg_read_all_data to y_ozet`);
r = [await gir('y_kolon', 'y-kolon-parola'), await gir('y_sema', 'y-sema-parola'), await gir('y_ozet', 'y-ozet-parola')];
ok('Yalnız bir kolona yazabilen, tablo oluşturabilen ve özetlere geçebilen de giremez', /yazabiliyor/.test(r[0].error) && /oluşturabiliyor/.test(r[1].error) && /parola özetlerini/.test(r[2].error), r);
r = psql(`select count(*) from pg_stat_activity where application_name = 'pgdbmanager' and usename <> 'okur'`); ok('Reddedilen girişten açık bağlantı kalmaz', r === '0', r);
r = await js(`const f=$('#login form');f.user.value='postgres';f.password.value='yonetici-gizli';const A=api;let n=0;api=async(...a)=>{n++;return A(...a)};f.requestSubmit();await ww(200);api=A;return [n,f.password.value,f.user.value,$('#login .err').textContent,$('#login .surum').textContent]`);
ok('Sayfada postgres yazılınca parola hiç gönderilmez; sürüm giriş ekranında yazar', r?.[0] === 0 && r[1] === '' && r[2] === 'dbmanager_user' && /postgres ile girilmez/.test(r[3]) && /pgdbmanager 1\.\d+\.\d+/.test(r[4]), r);

// 2) setup: refused without effect, then through the dialog
// what needs an admin, with the answer to the window that asks for one
const yonet = async (yol, o, y = Y) => { const p = yanitla(y.user, y.password), r = await api(yol, { ...o, yonetici: {} }); r.pencere = await p; return r; };
const kur = (okuyan, yazan, y = Y) => yonet('yetki/kur', { ...YER, okuyan, yazan }, y);
const ret = [await api('yetki/kur', { ...YER, yonetici: {}, okuyan: 'kisa', yazan: YAZ }), await api('yetki/kur', { ...YER, yonetici: {}, okuyan: OKU, yazan: OKU }), await kur(YON, YAZ), await kur('', ''), await kur(OKU, YAZ, { user: 'demo', password: 'yanlis' }), await kur(OKU, YAZ, { user: 'okur', password: 'okur-parolasi-1' })];
ok('Kurulum: kısa, aynı, yöneticininkiyle aynı ya da boş parola ve yetkisiz giriş reddedilir, hiçbir şey oluşmaz', ret.every(x => x.error) && psql(`select count(*) from pg_roles where rolname like 'dbmanager%'`) === '0', ret);
r = await js(`$('#ilk').click();await until(()=>$('dialog form'));const f=$('dialog form');f.okuyan.value='${OKU}';f.yazan.value='${YAZ}';f.requestSubmit();await ww(300);return [f.querySelector('.go').disabled,document.querySelectorAll('dialog [type=password]').length]`);
let w = await yanitla('demo', YON, false);
r = [r, await js(`await until(()=>!$('dialog .go').disabled);return [$('dialog .err').hidden,$('dialog .go').textContent]`)];
ok('Yönetici girişi ayrı pencerede sorulur, vazgeçince hiçbir şey olmaz', /^Yönetici girişi\|İlk kurulum.*demo · 127\.0\.0\.1/s.test(w) && !w.includes(YON) && JSON.stringify(r) === '[[true,2],[true,"Kullanıcıları oluştur"]]' && psql(`select count(*) from pg_roles where rolname like 'dbmanager%'`) === '0', [w, r]);
w = yanitla('demo', YON);
r = await js(`const f=$('dialog form');f.requestSubmit();await until(()=>/Kurulum tamam/.test($('dialog h2')?.textContent)||$('dialog .err')&&!$('dialog .err').hidden);const m=$('dialog').innerText;$('dialog .go').click();await until(()=>!$('dialog'));
  const g=$('#login form'),u=[g.user.value,g.password.value];g.requestSubmit();await until(()=>!$('#app').hidden||!$('#login .err').hidden);await ww(700);return {m,u,ad:$('#info').textContent,sayfa:document.documentElement.outerHTML.includes(${JSON.stringify(YON)})}`);
ok('Kurulum ekrandan yapılır, ardından okuyan kullanıcıyla girilir; yönetici parolası sayfada kalmaz', /Kurulum tamam/.test(r.m || '') && r.u?.join() === `dbmanager_user,${OKU}` && /tablo/.test(r.ad) && r.sayfa === false, r);
ok('İki kullanıcı da yetkisiz ve SCRAM parolalı', psql(`select string_agg(rolname || ':' || (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls) || ':' || left(rolpassword, 13), ' ' order by rolname) from pg_authid where rolname like 'dbmanager%'`) === 'dbmanager_aktarim:false:SCRAM-SHA-256 dbmanager_user:false:SCRAM-SHA-256');
const yazilan = `select coalesce(string_agg(c.oid::regclass || ':' || p, ' ' order by c.oid::regclass::text, p), '') from (select oid from pg_class where relkind in ('r', 'p', 'v', 'm') and relnamespace::regnamespace::text !~ '^pg_|^information') c, unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) p where has_table_privilege('ROL', c.oid, p) and not has_table_privilege('public', c.oid, p)`;
ok('Kurulumdan sonra ikisi de hiçbir tabloya yazamaz', psql(yazilan.replace('ROL', 'dbmanager_user')) + psql(yazilan.replace('ROL', 'dbmanager_aktarim')) === '');
ok('Okuyan her tabloyu okur, yazmayı denerse sunucu reddeder', psql('select count(*) from customers', 'dbmanager_user', OKU) === '50' && /HATA/.test(psql('begin read write; delete from customers', 'dbmanager_user', OKU)));
// the reading user reads every database, but not the password hashes; a wider right given by an older version is taken back
const ozet = `select has_table_privilege('dbmanager_user', 'pg_authid', 'select')::text`, big = psql('\\c big\nselect count(*) from tablo_7', 'dbmanager_user', OKU);
ok('Okuyan, parola özetlerini okuyamaz; sunucunun öteki veritabanını da okur', psql(ozet) === 'false' && big === '5', [psql(ozet), big]);
psql('create table yt_sonra(id int); insert into yt_sonra values (1)'); ok('Sonradan açılan tablo da okunur', psql('select count(*) from yt_sonra', 'dbmanager_user', OKU) === '1');
psql('grant pg_read_all_data to dbmanager_user, dbmanager_aktarim'); r = [await gir('dbmanager_user', OKU), await api('yetki/gir', { password: YAZ })];
ok('Parola özetlerini okuyabilen kullanıcı giremez, ne yapılacağı söylenir', psql(ozet) === 'true' && /parola özetlerini/.test(r[0].error) && /İlk kurulum.*yeniden çalıştır/.test(r[0].error) && /parola özetlerini/.test(r[1].error), r);
psql('revoke pg_read_all_data from dbmanager_aktarim'); r = await kur('', ''); ok('Kurulum yeniden çalışınca o yetki geri alınır, giriş açılır', !r.error && /geri alındı/.test(r.yapilan?.join()) && psql(ozet) === 'false' && (await js(`tok=(await api('connect',${JSON.stringify({ ...YER, user: 'dbmanager_user', password: OKU })})).token;await load();return S.tables.length`)) > 0, r);
// an admin who is no superuser gives what is theirs to give and says what is not
psql(`create role kurucu login createrole password 'kurucu-parola-12'; create role baskasi; create table yt_baskasi(id int); alter table yt_baskasi owner to baskasi; revoke all on yt_baskasi from public, dbmanager_user; alter default privileges in schema public grant select on tables to dbmanager_user; grant dbmanager_user, dbmanager_aktarim to kurucu with admin option`);
r = await kur('', '', { user: 'kurucu', password: 'kurucu-parola-12' });
ok('Süper kullanıcı olmayan yönetici: veremediği yetki söylenir, verilmiş yetkiler kalır', !r.error && /okuyamıyor \(public\.yt_baskasi\)/.test(r.uyari?.join()) && psql('select count(*) from customers', 'dbmanager_user', OKU) === '50' && /HATA/.test(psql('select * from yt_baskasi', 'dbmanager_user', OKU)), r);
r = await api('rows', { table: +psql('select $$yt_baskasi$$::regclass::oid::int') }); ok('Okunamayan tablo için ilk kurulumun yinelenmesi söylenir', /yt_baskasi.*okuma yetkisi verilmemiş.*kurulumu yeniden/.test(await js(`return why(${JSON.stringify(r.error || '')})`)) || /kurulumu yeniden/.test(r.error || ''), r);
await kur('', ''); ok('Süper kullanıcıyla yinelenince o tablo da okunur', psql('select count(*) from yt_baskasi', 'dbmanager_user', OKU) === '0');
// a table that came later belongs to somebody without any right on roles: with the passwords left empty the setup still gives the reading
psql(`create role sahibi login password 'sahibi-parola-12'; create schema yt_sahip authorization sahibi; create table yt_sahip.yeni(id int); alter table yt_sahip.yeni owner to sahibi`);
r = [psql('select count(*) from yt_sahip.yeni', 'dbmanager_user', OKU), await kur('', '', { user: 'sahibi', password: 'sahibi-parola-12' }), psql('select count(*) from yt_sahip.yeni', 'dbmanager_user', OKU)];
ok('Rol yetkisi olmayan tablo sahibi de kurulumu yineleyip kendi tablosunu okutabilir', /HATA/.test(r[0]) && !r[1].error && r[2] === '0', r);
psql('revoke temporary on database demo from public; revoke temporary on database demo from dbmanager_aktarim'); r = await kur('', '', { user: 'sahibi', password: 'sahibi-parola-12' });
ok('Aktarım kullanıcısının eksik geçici tablo yetkisi söylenir', !r.error && /dbmanager_aktarim.*(TEMP|geçici)/i.test(r.uyari?.join(' ')), r); psql('grant temporary on database demo to public'); await kur('', '');
ok('Yazan, yetki verilmeden hiçbir tabloyu okuyamaz da', /HATA/.test(psql('select count(*) from customers', 'dbmanager_aktarim', YAZ)));
r = await kur('', 'yeni-yazan-parola'); await kur('', YAZ); ok('Kurulum yinelenebilir: boş bırakılan parola değişmez', !r.error && /parolası değişmedi/.test(r.yapilan?.join()) && psql('select 1', 'dbmanager_user', OKU) === '1' && psql('select 1', 'dbmanager_aktarim', YAZ) === '1', r);

// 3) the right to write, one table at a time
r = await api('imp/info'); ok('Aktarım, okuyan kullanıcıyla açılmaz', /Aktarım kullanıcısı gerekli/.test(r.error), r);
r = await api('yetki/gir', { password: OKU }); ok('Yazan kullanıcının parolası ayrı sorulur ve denenir', /parola yanlış/.test(r.error) && /gerekli/.test((await api('imp/info')).error), r);
psql(`create table yt_ust(id int primary key, gizli text); create table yt_a(id serial primary key, ust int references yt_ust, ad text); create table yt_b(id serial primary key, ad text); create view yt_v as select 1 a;
create table yt_log(ad text); create function yt_yaz() returns trigger language plpgsql as 'begin insert into yt_log values (new.ad); return new; end'; create trigger yt after insert on yt_b for each row execute function yt_yaz();
create table yt_rls(id int); alter table yt_rls enable row level security`);
r = await api('yetki/gir', { password: YAZ }); await js('await load()');
const oid = await js(`const o={};for(const t of S.tables)if(/^yt_/.test(t.name))o[t.name]=t.oid;return o`), v = +psql('select $$yt_v$$::regclass::oid::int');
const ver = (table, ek = {}, y = Y) => yonet('yetki/ver', { table, ...ek }, y);
w = [yanitla('demo', 'yanlis-parola'), yanitla('', YON)];
r = await js(`show('aktar');await until(()=>$('#ia-file'));const d=new DataTransfer;d.items.add(new File(['ad\\nBir\\nİki\\n'],'yt.csv'));await iaOpen(d.files);iaAct('mode:old');iaSet('table','yt_a');await until(()=>ia.tgt);$('[data-a=yetki]').click();await until(()=>$('dialog form'));const f=$('dialog form'),m=$('dialog').innerText;f.requestSubmit();await until(()=>!f.querySelector('.err').hidden);const e=f.querySelector('.err').textContent;f.requestSubmit();await until(()=>!$('dialog')&&!iaEksik().length);
  const g=iaRun;await iaCheck();const h=ia.chk?.errors;const q=iaRun();await until(()=>$('dialog.dlg'));$('dialog.dlg .go').click();await q;return {m,e,h,res:ia.res}`);
w = await Promise.all(w);
ok('Yetki ekrandan verilir: yanlış parola pencerede söylenir, doğrusuyla aktarım biter; yönetici adı yeniden önerilir', w[1].split('|')[2] === 'demo' && /yt_a/.test(r.m || '') && /parola yanlış/.test(r.e) && r.h?.length === 0 && r.res?.inserted === 2, r);
ok('Yetki yalnız o tabloda: ekleme var; güncelleme, silme, boşaltma yok', psql(yazilan.replace('ROL', 'dbmanager_aktarim')) === 'yt_a:INSERT', psql(yazilan.replace('ROL', 'dbmanager_aktarim')));
ok('Üst tablonun yalnız anahtar kolonu okunur', psql(`select has_column_privilege('dbmanager_aktarim', 'yt_ust', 'id', 'SELECT') || ' ' || has_column_privilege('dbmanager_aktarim', 'yt_ust', 'gizli', 'SELECT')`) === 'true false');
ret.length = 0; for (const x of [await ver(v), await ver(oid.yt_rls), await ver(1259), await ver(oid.yt_b, {}, { user: 'dbmanager_user', password: OKU }), await yonet('yetki/ver', { schema: 'pg_catalog' }), await yonet('yetki/ver', { schema: 'x"; drop table customers; --' })]) ret.push(x.error);
ok('View, sistem tablosu, sistem şeması, satır güvenlikli tablo ve yetkisiz giriş reddedilir', ret.every(Boolean) && psql(yazilan.replace('ROL', 'dbmanager_aktarim')) === 'yt_a:INSERT', ret);
w = yanitla('demo', YON);
r = await js(`iaDrop(ia);ia=newIa();INF=null;show('aktar');await until(()=>$('#ia-file'));const d=new DataTransfer;d.items.add(new File(['ad\\nBir\\n'],'yt.csv'));await iaOpen(d.files);iaAct('mode:old');iaSet('table','yt_b');await until(()=>ia.tgt);await api('yetki/ver',{yonetici:{},table:ia.table});INF=await api('imp/info',{table:ia.table});ia.tgt=INF.target;await iaCheck();const q=iaRun();await until(()=>$('dialog.dlg'));$('dialog.dlg .go').click();await q;await ww(200);return [INF.yaz,$('#msg').textContent,[...document.querySelectorAll('.warnline')].map(x=>x.textContent).join('|'),ia.ek===${oid.yt_log}]`);
ok('İkinci tablo eklenir, ilki kalır; tetikleyicinin yazdığı tablo adıyla söylenir', r?.[0]?.join() === 'public.yt_a,public.yt_b' && /başka bir tabloya yazıyor/.test(r[1]) && /yt_log tablosuna da yazıyor/.test(r[2]) && r[3] === true && psql('select count(*) from yt_b') === '0', r);
r = await ver(oid.yt_b, { update: true, truncate: true, geri: true });
ok('"Öncekileri geri al" ile yalnız seçilen tablo kalır', psql(yazilan.replace('ROL', 'dbmanager_aktarim')) === 'yt_b:INSERT yt_b:TRUNCATE yt_b:UPDATE' && psql(`select has_table_privilege('dbmanager_aktarim', 'yt_a', 'SELECT') || ' ' || has_column_privilege('dbmanager_aktarim', 'yt_ust', 'id', 'SELECT')`) === 'false false', [r, psql(yazilan.replace('ROL', 'dbmanager_aktarim'))]);
ok('Yönetici bağlantısı açık kalmaz', psql(`select count(*) from pg_stat_activity where usename = 'demo' and application_name = 'pgdbmanager'`) === '0');

// 4) a server that is not one asks for the password in the clear, then for its md5
const gelen = [], sunucu = net.createServer(k => k.on('data', b => { gelen.push(Buffer.from(b)); if (b.length === 8) k.write('N'); else k.write(Buffer.from([0x52, 0, 0, 0, 8, 0, 0, 0, 3])); }).on('error', () => {}));
await new Promise(x => sunucu.listen(0, '127.0.0.1', x));
r = await gir('dbmanager_user', 'CokGizliParola', { port: sunucu.address().port });
ok('Parolayı açık isteyen sunucuya parola gönderilmez', /açık metin istiyor/.test(r.error) && !Buffer.concat(gelen).includes('CokGizli'), r); sunucu.close();
// ... and one that asks for a proof the password could be guessed from
const adim = (tur, b) => { const h = Buffer.alloc(9); h[0] = 0x52; h.writeInt32BE(8 + b.length, 1); h.writeInt32BE(tur, 5); return Buffer.concat([h, b]); }; let kanit = 0;
const zayif = net.createServer(k => k.on('data', b => { const m = /r=([^,]+)$/.exec(b.toString('latin1')); if (b.length === 8) k.write('N'); else if (b[0] !== 0x70) k.write(adim(10, Buffer.from('SCRAM-SHA-256\0\0'))); else if (m && !/p=/.test(b.toString('latin1').slice(5))) k.write(adim(11, Buffer.from(`r=${m[1]}x,s=${Buffer.from('tuztuztuz').toString('base64')},i=1`))); else kanit++; }).on('error', () => {}));
await new Promise(x => zayif.listen(0, '127.0.0.1', x)); r = await gir('dbmanager_user', 'CokGizliParola', { port: zayif.address().port });
ok('Parola kanıtını zayıf ayarla isteyen sunucuya kanıt gönderilmez', /zayıf ayarla/.test(r.error) && kanit === 0, [r, kanit]); zayif.close();

// 5) nothing is left behind
await js(`$('#bye').click();await ww(600)`);
const dosya = f => fs.readFileSync(f).toString('latin1'), arananlar = [YON, OKU, YAZ], yer = 'lad/pgdbmanager/', log = dosya('pg.log');
ok('Parolalar sunucunun günlüğünde ve diskteki dosyalarda yok', !arananlar.some(x => log.includes(x)) && /CREATE ROLE dbmanager_user/.test(log) && fs.readdirSync(yer).filter(f => fs.statSync(yer + f).isFile()).every(f => ![...arananlar, 'dbmanager', '127.0.0.1'].some(x => dosya(yer + f).includes(x))), fs.readdirSync(yer));
son();
}
