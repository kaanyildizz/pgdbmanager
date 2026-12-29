/* ---- Sürüm yükseltme: the screen ----
   The work itself runs on the database server and goes on without this window. The page asks for its
   state every two seconds; closing and opening the app only means asking again.
   The password of a Linux user is never in here: it goes to yuk.rs once and stays in its memory.
   MEM.yuk[host:port] = {hedef, liste:{gun, satir, resmi}}   MEM.yukIs = {hedef, is, yer}: the job to go back to */
let yk = null, ykT = 0;
const newYk = () => ({hedef: null, betik: '', bilgi: null, liste: null, surum: '', prova: true, temizle: false, is: null, rapor: null, gecmis: null, work: '', err: '', kur: false, parmak: '', guven: null, dene: false, sor: 0});
const ykHedef = h => h?.host !== undefined ? h : {host: MEM.conn?.host || '', port: 22, user: '', key: '', parolali: false}; // ssh, nothing else
const ykYer = () => { const l = MEM.conn || {}; return `${l.host}:${l.port}`; };
const ykMem = () => (MEM.yuk ??= {})[ykYer()] ??= {};
const ykBugun = () => new Date().toLocaleDateString('sv');
// tab separated lines of the server script -> one object
function ykOku(out) {
  const r = {is: '', d: {}, kunye: {}, adim: [], log: [], bulgu: [], db: [], eklenti: [], kalinti: [], surum: [], resmi: '', engel: [], ortak: [], yeni: [], disk: [], port: '', postgis: '', fark: [], beklenen: [], ozet: [], isler: [], sayim: [], satir: [], uzanti: [], gorunum: []};
  for (const l of out.split('\n')) {
    const [k, ...v] = l.replace(/\r$/, '').split('\t');
    if (k === 'd') r.d[v[0]] = v.slice(1).join(' '); else if (k === 'kunye') r.kunye[v[0]] = v[1] || '';
    else if (k === 'is') { r.is = v[0]; if (v.length > 1) r.isler.push(v); } else if (k === 'log') r.log.push(v.join(' ')); else if (['resmi', 'port', 'postgis'].includes(k)) r[k] = v[0];
    else if (['engel', 'ortak', 'yeni'].includes(k)) r[k].push(v[0]); else if (Array.isArray(r[k])) r[k].push(v);
  }
  return r;
}
// the answers that have a screen of their own keep their code in e.kod
const YK_KOD = {PAROLA_GEREK: 'Linux kullanıcısının parolası gerekiyor. Parola saklanmadığı için uygulama her açıldığında bir kez sorulur.', PAROLA_YANLIS: 'Linux kullanıcısı ya da parolası kabul edilmedi. Hesap kilitlenmesin diye kendiliğinden yeniden denenmez; parolayı yeniden gir.', BETIK_YOK: 'Sunucudaki yükseltme betiği bu uygulamanın sürümüyle aynı değil; yönetici yeni betiği kurmalı.', ANAHTAR_TANINMIYOR: 'Sunucunun SSH anahtarı onayladığından farklı, bu yüzden bağlanılmadı.'};
const ykApi = (yol, o) => api('yuk/' + yol, o).catch(e => { if (YK_KOD[e.message]) { e.kod = e.message; e.message = YK_KOD[e.kod]; if (yk && /^PAROLA/.test(e.kod)) yk.sor = e.kod === 'PAROLA_GEREK' ? 1 : 2; } throw e; });
const ykKomut = async (komut, o = {}) => ykOku((await ykApi('komut', {hedef: yk.hedef, komut, ...o})).out);
// The program asks for the Linux password in a window of its own and keeps it; this page never sees it. false = cancelled
async function ykParola() {
  const me = yk, r = await api('yuk/parola', {hedef: me.hedef}); if (r.vazgecti) return false; me.sor = 0; me.err = ''; return true;
}
// f again after the password, when that is all that was missing
const ykSorarak = async f => { try { return await f(); } catch (e) { if (e.kod !== 'PAROLA_GEREK' || !(await ykParola())) throw e; return f(); } };
// a job is followed but the password is not known (the app was opened again) or no longer right
const ykSorHtml = () => `<p><button type="button" class="go" data-y="surdur">Linux parolasını gir</button></p><p class="dim small">${esc(yk.hedef.user)}@${esc(yk.hedef.host)} · İş sunucuda sürüyor; burada yalnız izleniyor.</p>`;
const ykAktif = s => ['calisiyor', 'kesinti_onayi', 'gecis_onayi', 'dis_test', 'geri_aliniyor'].includes(s);
const ykSure = s => { s = Math.max(0, Math.round(s)); return s < 60 ? s + ' sn' : s < 3600 ? `${Math.floor(s / 60)} dk ${s % 60} sn` : `${Math.floor(s / 3600)} sa ${Math.floor(s % 3600 / 60)} dk`; };
const ykZaman = t => t ? new Date(t * 1000).toLocaleString('tr-TR') : '–';
const YK_YEDEK = {onkontrol: 'Ön kontrol', yedek: 'Tam yedek', yedek_dogrula: 'Yedek dosyalarını doğrulama', yedek_ac: 'Yedeği geçici kopyada açma'};
const YK_ADIM = {...YK_YEDEK, paket: 'Yeni sürümü kurma', yeni: 'Yeni cluster', prova: 'Prova', kapi: 'Son denetim', durdur: 'Erişimi kapatma', dok: 'Verileri dökme', yukle: 'Yeni sürüme yükleme', analiz: 'İstatistikler', dogrula: 'Birebir doğrulama', temizle: 'Çalışmayan eski fonksiyonları kaldırma', gecis: 'Port geçişi'};
// same major, newer minor: the data stays where it is, only the packages change
const YK_KUCUK = {...YK_YEDEK, eskipaket: 'Şimdiki paketleri saklama', kapi: 'Son denetim', guncelle: 'Yeni paketleri kurma', kdogrula: 'Yeni sürümle denetleme', gecis: 'Yeniden açma'};
const ykKucuk = d => !!d.v && d.v === d.yv;
const YK_DURUM = {calisiyor: ['update', 'Çalışıyor'], kesinti_onayi: ['block', 'Kesinti onayı bekliyor'], gecis_onayi: ['block', 'Geçiş onayı bekliyor'], dis_test: ['update', 'Dışarıdan deneniyor'], tamam: ['okb', 'Tamamlandı'], hata: ['delete', 'Yapılamadı, veritabanına dokunulmadı'], iptal: ['off', 'İptal edildi'], geri_aliniyor: ['update', 'İşlem öncesine dönülüyor'], geri_alindi: ['off', 'İşlem öncesine dönüldü'], eski_acilmadi: ['delete', 'Eski sunucu açılamadı']};

// what went wrong and what is being done about it, in words; empty while nothing did
const ykOlan = d => {
  if (!d.hata || d.hata === 'Kullanıcı durdurdu' || d.durum === 'calisiyor') return '';
  const n = d.hata.replace(/[\s.]+$/, '') + '.', v = `PostgreSQL ${d.eski}, ${d.port} portunda`;
  return {geri_aliniyor: `İşlem yapılamıyor: ${n} Bu yüzden veritabanı kendiliğinden işlem öncesindeki hâline döndürülüyor. Bir şey yapman gerekmiyor.`,
    geri_alindi: /önceki sürüme indirilemedi/.test(d.hata) ? `İşlem yapılamadı: ${n} Veriler olduğu gibi duruyor ve veritabanı ${d.port} portunda açık, ama önceki paketler geri kurulamadı.` : `İşlem yapılamadı: ${n} Veritabanı işlem öncesindeki hâline döndürüldü. ${v} açık, kullanıcılar eskisi gibi girebilir.`,
    hata: `İşlem yapılamadı: ${n} Veritabanına dokunulmadı. ${v} çalışmaya devam ediyor.`}[d.durum] || n;
};
async function yukseltView() {
  if (!yk) { yk = newYk(); const m = ykMem(); yk.hedef = ykHedef(m.hedef); if (yk.hedef === m.hedef) ykBaglan(); }
  const me = yk; ykDraw();
  if (me.bilgi && me.liste && me.liste.gun !== ykBugun() && !me.work && !ykAktif(me.is?.d.durum)) ykListe(false);// left open overnight
  if (!me.betik) { const k = await api('yuk/kurulum').catch(() => ({})); me.betik = k.betik || ''; if (k.windows) { me.windows = k.windows; if (yk === me) ykDraw(); } }
}
// the server: pre-check, the running job if there is one, then the version list of today
async function ykBaglan(sor) {// sor: the user pressed a button, so a window that asks for the password may open
  const me = yk; me.work = 'Sunucu kontrol ediliyor…'; me.err = ''; me.kur = false; me.parmak = ''; me.bilgi = me.is = me.rapor = null; ykDraw();
  try {
    const oku = () => ykKomut('bilgi'), b = await (sor ? ykSorarak(oku) : oku()); if (yk !== me) return;
    me.bilgi = b; ykMem().hedef = me.hedef; memSave();
    const d = await ykKomut('durum'); if (yk !== me) return;
    if (d.is) { me.is = d; if (ykAktif(d.d.durum)) { ykIzle(); me.work = ''; return ykDraw(); } }
    me.work = ''; ykDraw(); await ykListe(false);
  } catch (e) {
    if (yk !== me) return; me.work = '';
    if (e.kod === 'BETIK_YOK') { me.kur = true; me.kuramaz = ''; ykDraw(); try { me.kuramaz = (await ykApi('kur', {hedef: me.hedef, dene: true})).neden; } catch (x) { me.err = x.message; } if (yk !== me) return; }
    else if (e.kod === 'ANAHTAR_TANINMIYOR') { try { const g = await api('yuk/guven', {hedef: me.hedef, parmak: ''}); me.parmak = g.parmak; me.guven = g; } catch (x) { me.err = x.message; } }
    else me.err = e.message;
    ykDraw();
  }
}
// The official list and the server's own package repository are read once a day, or when asked.
async function ykListe(force) {
  const me = yk, m = ykMem(), now = me.bilgi?.kunye.surum;
  if (!now || me.bilgi.bulgu.some(x => x[0] === 'engel' && /depo|Cluster/.test(x[1]))) return;
  if (!force && m.liste?.gun === ykBugun() && m.liste.simdi === now) { me.liste = m.liste; return ykDraw(); }
  me.work = 'Sürümler resmi siteden ve paket deposundan okunuyor…'; ykDraw();
  try {
    const r = await ykKomut('surumler'); if (yk !== me) return;
    let resmi = []; try { resmi = JSON.parse(r.resmi).filter(x => +x.major >= 10).map(x => ({major: x.major, son: x.latestMinor, destek: x.supported, bitis: x.eolDate})); } catch {}
    me.liste = m.liste = {gun: ykBugun(), saat: new Date().toLocaleTimeString('tr-TR', {hour: '2-digit', minute: '2-digit'}), simdi: now, satir: r.surum, resmi}; memSave();
  } catch (e) { if (yk !== me) return; me.err = 'Sürüm listesi okunamadı: ' + e.message; }
  me.work = ''; ykDraw();
}

function ykIzle() { clearTimeout(ykT); ykT = setTimeout(ykYokla, 2000); }
async function ykYokla() {
  const me = yk; if (!me?.is) return;
  try {
    const d = await ykKomut('durum', {is: me.is.is}); if (yk !== me) return;
    const old = me.is.d.durum; me.is = d; me.err = '';
    const s = d.d.durum;
    if (s !== old && ['gecis_onayi', 'tamam', 'hata', 'geri_alindi'].includes(s)) me.rapor = await ykKomut('rapor', {is: d.is});
    if (s === 'dis_test' && !me.dene && tok) ykDene();
    if (!ykAktif(s)) { delete MEM.yukIs; memSave(); } else if (MEM.yukIs?.is !== d.is) { MEM.yukIs = {hedef: me.hedef, is: d.is, yer: ykYer()}; memSave(); }
    if (s !== old && tok && tab !== 'yukselt' && ykOlan(d.d)) msg(ykOlan(d.d), 1);// the user is looking at another page
    if (s === 'geri_alindi' && old !== s) { me.bilgi = me.liste = null; if (tok && !$('#app').hidden) refresh().catch(() => {}); }
  } catch (e) {
    if (yk !== me) return;
    if (me.sor) { me.err = e.message; return ykDraw(); }// asked again only with a new password
    me.err = 'Sunucuya ulaşılamıyor, yeniden deneniyor. İş sunucuda sürer; sunucu yeniden başlıyorsa kendiliğinden işlem öncesine döner. ' + e.message;
  }
  ykDraw(); if (ykAktif(me.is.d.durum)) ykIzle();
}
async function ykDene() {
  const me = yk; me.dene = true; me.testler = null;
  try {
    const r = await ykApi('dene', {hedef: me.hedef, is: me.is.is}); if (yk !== me) return;
    if (r.tamam) {
      me.testler = r.dbs; msg('Yükseltme tamamlandı'); ykMem().liste = null; me.bilgi = null; me.liste = null; memSave(); refresh().catch(() => {});
      const d = await ykKomut('durum', {is: me.is.is}), p = await ykKomut('rapor', {is: me.is.is}); if (yk === me) { me.is = d; me.rapor = p; ykDraw(); }// what became of the extensions is written after the end
    } else msg('İşlem yapılamadı: dışarıdan bağlantı denemesi başarısız. Veritabanı işlem öncesindeki hâline döndürüldü. ' + r.neden, 1);
  } catch (e) { msg(e.message, 1); } finally { me.dene = false; }
}

// a confirmation that is only given by writing the server's name
function ykYazdir(title, html, ad, ok) {
  return new Promise(done => {
    const d = document.createElement('dialog'); d.className = 'dlg';
    d.innerHTML = `<h2>${esc(title)}</h2><div class="dlg-body">${html}<label class="fld"><span>Onaylamak için sunucu adını yaz: <b>${esc(ad)}</b></span><input data-ad autocomplete="off" spellcheck="false"></label></div><div class="filter-actions"><button type="button" data-v="">Vazgeç</button><button type="button" class="go" data-v="1" disabled>${esc(ok)}</button></div>`;
    document.body.append(d); let v = '';
    const i = d.querySelector('[data-ad]'), b = d.querySelector('.go');
    i.oninput = () => b.disabled = i.value.trim() !== ad;
    i.onkeydown = e => { if (e.key === 'Enter' && !b.disabled) b.click(); };
    d.onclick = e => { const x = e.target.closest('[data-v]'); if (x && !x.disabled) { v = x.dataset.v && ad; d.close(); } };
    d.onclose = () => { d.remove(); done(v); };
    d.showModal(); i.focus();
  });
}
const ykSatir = r => `<table class="yk-kv"><tbody>${r.map(([k, v]) => `<tr><th>${esc(k)}</th><td>${v}</td></tr>`).join('')}</tbody></table>`;
const ykBaslat = run(async () => {
  const me = yk; if (me.work || !me.bilgi) return; if (me.liste?.gun !== ykBugun()) await ykListe(false);
  const s = me.liste?.satir.find(x => x[0] === me.surum), k = me.bilgi?.kunye; if (!s || me.work) return;
  me.work = 'Güncelleme planı hazırlanıyor…'; ykDraw(); let p;
  try { p = await ykKomut('plan', {surum: s[1]}); } finally { me.work = ''; ykDraw(); }
  const kucuk = s[0].split('.')[0] === k.surum.split('.')[0], boy = me.bilgi.db.reduce((a, x) => a + Number(x[1]), 0);
  const yeni = me.liste.resmi.find(x => x.major === s[0].split('.')[0]), eski = yeni && +yeni.son > +s[0].split('.')[1] ? `<p class="warnline">PostgreSQL ${esc(s[0])} bu ana sürümün son hâli değil: sonradan kapatılan güvenlik açıkları bunda açık. Bir nedeni yoksa ${esc(yeni.major)}.${esc(yeni.son)} seç.</p>` : '';
  const temizle = me.temizle && !kucuk && me.bilgi.kalinti.length, ek = kucuk ? [...new Set(me.bilgi.eklenti.filter(x => x[3] !== 'f').map(x => `${x[0]} ${x[1]} → ${x[2]}`))] : [];
  const html = `<div class="yk-iki"><div><h3>Varolan durum</h3>${ykSatir([['Sunucu', `${esc(k.sunucu)} · ${esc(k.dagitim)}`], ['PostgreSQL', `<b>${esc(k.surum)}</b> (${esc(k.cluster)}, port ${esc(k.port)})`], ['PostGIS', esc(k.postgis || 'yok')], ['Veritabanları', `${nf(me.bilgi.db.length)} · ${B(boy)}`]])}</div>
    <div><h3>Yapılacak güncelleme</h3>${ykSatir([['PostgreSQL', `<b>${esc(s[0])}</b>`], ['PostGIS', esc(!k.postgis ? 'yok' : kucuk ? `${k.postgis} (paketi değişmez)` : p.postgis || s[2])], ...(ek.length ? [['Eklentiler', `${esc(ek.join(', '))}<br><span class="dim small">güncelleme bitince kurulu paketin sürümüne çıkarılır</span>`]] : kucuk ? [] : [['Eklentiler', 'Yeni sürümün paketindeki sürümleriyle kurulur; değişenler raporda yazar']]), ['Kurulum yeri', kucuk ? `Aynı cluster, aynı veri, aynı port (${esc(k.port)}); yalnız paketler değişir` : `Aynı sunucu, geçici port ${esc(p.port)}; geçişten sonra ${esc(k.port)}`], ['Gereken alan', p.disk.map(x => `${B(Number(x[0]))} (boş: ${B(Number(x[1]))})${p.disk.length > 1 ? ` · <code>${esc(x[2])}</code>` : ''}`).join('<br>') || '?']])}</div></div>
    ${eski}${p.engel.map(x => `<p class="errline">${esc(x)}</p>`).join('')}
    ${p.ortak.length ? `<p class="warnline">Eski sürümle ortak kullanılan paketler de güncellenir: ${esc(p.ortak.join(', '))}</p>` : ''}
    ${p.engel.length ? '' : `${p.yeni.length ? `<details><summary>Kurulacak paketler (${p.yeni.length})</summary><p class="dim small">${p.yeni.map(esc).join('<br>')}</p></details>` : '<p class="dim">Gereken paketler sunucuda zaten kurulu.</p>'}
    ${temizle ? `<details open><summary>Yeni sunucudan kaldırılacak çalışmayan fonksiyonlar (${temizle})</summary><p class="dim small">${me.bilgi.kalinti.map(x => esc(x.join(': '))).join('<br>')}</p><p class="small">Eski sunucuda dururlar. Geri yükleme dosyaları yedeğin yanında saklanır.</p></details>` : ''}
    <p>Onaylayınca tam yedek alınır ve açılarak denenir${kucuk ? ', şimdiki paketler geri dönüş için saklanır' : `, yeni sürüm yanına kurulur${me.prova ? ' ve prova yapılır' : ''}`}. <b>Bu aşamada veritabanı açık kalır</b>; yedek alınırken biraz yavaşlayabilir. Kesinti başlamadan ${kucuk ? '' : 've port geçişinden önce '}ayrıca onayın istenir.${kucuk ? '' : ' Eski sürüm ve verisi silinmez.'}</p>
    <p class="dim">Herhangi bir adımda hata olursa, sunucu yeniden başlarsa ya da PostgreSQL paketleri bu sırada değişirse iş durur, nedeni burada yazar ve veritabanı kendiliğinden işlem öncesindeki hâline döner.</p>`}`;
  if (p.engel.some(x => /ile açılmıyor/.test(x))) { s[3] = 'postgis'; me.surum = ''; memSave(); ykDraw(); }// known until the list is read again
  if (p.engel.length) { await confirmBox('Bu güncelleme yapılamaz', html, 'Kapat'); return; }
  if (!await confirmBox(`PostgreSQL ${k.surum} → ${s[0]}`, html, 'Onayla ve başlat')) return;
  me.work = 'Başlatılıyor…'; ykDraw();
  try {
    const r = await ykKomut('baslat', {surum: s[1], prova: me.prova, temizle: !!temizle}); me.rapor = null; me.testler = null;
    me.is = await ykKomut('durum', {is: r.is}); MEM.yukIs = {hedef: me.hedef, is: r.is, yer: ykYer()}; memSave(); ykIzle();
  } finally { me.work = ''; ykDraw(); }
});
const ykIslem = run(async a => {
  const me = yk, j = me.is, d = j?.d; if ((!d && a !== 'gecmis') || me.work) return;
  if (a === 'surdur') { if (await ykParola()) ykYokla(); return; }
  const go = async (komut, o, w) => { me.work = w; ykDraw(); try { await ykKomut(komut, {is: j.is, ...o}); } finally { me.work = ''; } if (komut === 'devam') me.rapor = null; ykYokla(); };
  if (a === 'kesinti') {
    const t = Number(d.tahmin);
    if (await confirmBox('Kesinti başlıyor', ykKucuk(d) ? `<p>Bütün bağlantılar kapatılacak, hazır bekleyen paketler kurulacak ve aynı veritabanı PostgreSQL <b>${esc(d.yeni)}</b> ile yeniden açılacak. Kesinti, sunucunun kapanıp açılması ve paketin kurulması kadar sürer.</p><p class="dim">Bir hata olursa saklanan paketlerle ${esc(d.eski)} sürümüne kendiliğinden dönülür.</p>` : `<p>Bütün bağlantılar kapatılacak ve veritabanı <b>geçiş bitene kadar kimseye açık olmayacak</b>.</p><p>${t ? `Provaya göre taşıma ve doğrulama yaklaşık <b>${ykSure(t)}</b> sürer. Sonra geçiş onayın beklenir; bekleme de kesintiye dahildir.` : 'Prova yapılmadığı için süre tahmini yok.'}</p><p class="dim">Bir hata olursa ya da 60 dakika içinde geçişi onaylamazsan veritabanı kendiliğinden işlem öncesindeki hâline döner.</p>`, 'Kesintiyi başlat')) await go('kesinti', {}, 'Kesinti başlatılıyor…');
  } else if (a === 'gecis') {
    const ad = await ykYazdir('Port geçişi', `<p>Doğrulama temiz. PostgreSQL <b>${esc(d.yeni)}</b> şimdi <b>${esc(d.port)}</b> portuna alınacak; ${esc(d.eski)} kapalı ve olduğu gibi saklanacak.</p>${d.gorunum_farki ? `<p class="warnline">${ykGorunumNotu(d)}</p>` : ''}<p class="dim">Açılınca önce yalnız ${esc(d.kim?.match(/([^(,]+) \(PostgreSQL\)/)?.[1].trim() || 'yükseltmeyi başlatan kullanıcı')}, bu bilgisayardan girebilir; uygulama onunla bağlanıp dener. Deneme başarısızsa eski sunucuya kendiliğinden dönülür.</p>`, d.sunucu, 'Geçişi yap');
    if (ad) await go('gecis', {ad}, 'Geçiş başlatılıyor…');
  } else if (a === 'geri') {
    const ad = await ykYazdir('Eski sürüme dön', d.yarim || d.durum === 'eski_acilmadi' ? `<p>Yarım kalan geri dönüş sürdürülecek: yeni sürüm kapalı kalacak ve PostgreSQL <b>${esc(d.eski)}</b> yeniden açılacak.</p>` : ykKucuk(d) ? `<p>Saklanan paketlerle PostgreSQL <b>${esc(d.eski)}</b> sürümüne dönülecek. Veriler aynı yerde durduğu için güncellemeden sonra yazılanlar da korunur. Bu sırada kısa bir kesinti olur.</p>${d.eklenti ? `<p class="dim">Güncellenen eklentiler yeni sürümünde kalır (${esc(d.eklenti)}). Bu sürümler PostgreSQL ${esc(d.eski)} paketleriyle de kuruluydu, onunla da çalışırlar.</p>` : ''}` : d.acildi ? `<p class="errline">Erişim ${esc(ykZaman(d.acildi))} zamanında açıldı. O andan sonra yazılan veriler eski sunucuda <b>yok</b>.</p><p>Dönmeden önce yeni sunucunun tam dökümü alınır ve sunucuda saklanır; alınamazsa veriler yeni sürümün kapalı klasöründe kalır. Bu sürede veritabanı kapalıdır.</p>` : `<p>Yeni sürüm durdurulacak ve PostgreSQL <b>${esc(d.eski)}</b> yeniden açılacak. Veri kaybı olmaz.</p>`, d.sunucu, 'Geri dön');
    if (ad) await go('geri', {ad}, 'Eski sunucuya dönülüyor…');
  } else if (a === 'iptal') { if (await confirmBox('İşi iptal et', '<p>Veritabanına dokunulmadı. Alınan yedek ve kurulan paketler sunucuda kalır.</p>', 'İptal et')) await go('iptal', {}, 'İptal ediliyor…'); }
  else if (a === 'devam') await go('devam', {}, 'Kaldığı yerden sürdürülüyor…');
  else if (a === 'gecmis') { me.gecmis = me.gecmis ? null : (await ykKomut('gecmis')).isler; ykDraw(); }
  else if (a === 'yeniden') ykBaglan(true);
});

const ykGorunumNotu = d => `Tablolar iki sunucuda da aynı, ama şu view'ların sonucu yeni sunucuda farklı: <b>${esc(d.gorunum_farki)}</b>. İki taraftaki satır sayısı raporda, "View sonuçları" bölümünde. View kayıt tutmaz, bu yüzden kayıt kaybı değildir; önemliyse geçişi onaylamadan önce bak.`;
// step -> when it began and ended, and what stopped it
function ykAdimlar(j) {
  const st = {};
  for (const [t, k, s, x] of j.adim) { st[k] ??= {}; if (s === 'basla') Object.assign(st[k], {bas: +t, bit: 0, hata: '', ad: x}); else Object.assign(st[k], {bit: +t, hata: s === 'hata' ? x || 'Durdu' : ''}); }
  return st;
}
// ---- drawing: the job, on the screen or on the login page
function ykIsHtml() {
  const j = yk.is, d = j.d, [cls, ad] = YK_DURUM[d.durum] || ['off', d.durum], now = Number(d.simdi), st = ykAdimlar(j);
  const kucuk = ykKucuk(d), ADIM = kucuk ? YK_KUCUK : YK_ADIM, olan = ykOlan(d);
  const list = Object.keys(ADIM).filter(k => !['prova', 'temizle'].includes(k) || d[k] === '1');
  const adim = k => { const s = st[k], x = !s ? '' : s.hata ? 'x' : s.bit ? 'ok' : 'on'; return `<li class="${x}"><i>${x === 'ok' ? '✓' : x === 'x' ? '!' : ''}</i><span>${ADIM[k]}</span><small>${s ? ykSure((s.bit || now) - s.bas) : ''}</small></li>`; };
  const kes = d.kesinti_basladi && !d.acildi && d.durum !== 'geri_alindi' && !(kucuk && d.durum === 'dis_test') ? now - d.kesinti_basladi : 0;
  const b = (a, t, c = '') => `<button type="button" class="${c}" data-y="${a}"${yk.work ? ' disabled' : ''}>${t}</button>`;
  const geri = ['calisiyor', 'gecis_onayi', 'dis_test', 'tamam', 'eski_acilmadi'].includes(d.durum) && d.kesinti_basladi || d.yarim;
  if (yk.sor && !d.eski) return `<section class="card pad yk-is"><h3 style="margin-top:0">Süren bir yükseltme var</h3><p${yk.sor > 1 ? ' class="errline" role="alert"' : ''}>${esc(yk.err)}</p>${ykSorHtml()}</section>`;
  return `<section class="card pad yk-is"><div class="verdict ${cls}">${esc(ad)}<small>PostgreSQL ${esc(d.eski)} → ${esc(d.yeni)} · ${esc(d.sunucu)}:${esc(d.port)} · başladı ${ykZaman(d.basladi)}${d.kim ? ' · ' + esc(d.kim) : ''}</small></div>
    ${yk.err ? `<p class="warnline">${esc(yk.err)}</p>` : ''}${yk.sor ? ykSorHtml() : ''}${olan || d.hata && d.durum !== 'calisiyor' ? `<p class="errline" role="alert">${esc(olan || d.hata)}</p>` : ''}
    ${['hata', 'geri_alindi', 'iptal'].includes(d.durum) ? `<p class="dim small">Sunucuda kalanlar: yedek, günlük${st.dok ? ' ve taşıma için alınan döküm' : ''} (<code>/var/lib/pgdbm-yukselt/${esc(j.is)}</code>${d.yedek_boyut ? ', ' + B(Number(d.yedek_boyut)) : ''})${!kucuk && st.paket?.bit && !st.paket.hata ? `, PostgreSQL ${esc(d.yeni)} paketleri (çalışmıyor)` : ''}.</p>` : ''}
    ${kes > 0 ? `<p class="warnline">Veritabanı şu an kapalı: <b>${ykSure(kes)}</b>${d.bekci ? ` · onay gelmezse ${ykSure(d.bekci - now)} sonra işlem öncesine kendiliğinden dönülür` : ''}</p>` : ''}
    ${d.yarim ? '<p class="errline">Geri dönüş yarım kaldı ve şu an kimse sürdürmüyor. "Geri dön" ile kaldığı yerden bitir.</p>' : ''}
    ${d.durum === 'kesinti_onayi' ? `<p>Yedek alındı ve denendi, yeni ${kucuk ? 'paketler' : 'sürüm'} hazır${d.tahmin ? `, prova temiz. Beklenen kesinti yaklaşık <b>${ykSure(d.tahmin)}</b>` : ''}. Canlı sistem çalışıyor. Uygun bir zamanda kesintiyi başlat.</p>` : ''}
    ${d.durum === 'kesinti_onayi' && d.prova_belirsiz ? `<p class="warnline">Şu materialized view'lar eski sunucuda güncel görünmüyor: <b>${esc(d.prova_belirsiz)}</b>. Bu, veritabanı kapalıyken yeniden denenir; açıklanamazsa geçiş yapılmaz ve eski hâle dönülür. Boşuna kesinti olmasın diye önce veritabanında REFRESH MATERIALIZED VIEW ile yenilenmeleri iyi olur.</p>` : ''}
    ${d.durum === 'gecis_onayi' && d.gorunum_farki ? `<p class="warnline">${ykGorunumNotu(d)}</p>` : ''}
    ${d.durum === 'tamam' ? `<p>Adres, port, kullanıcılar ve parolalar aynı. Kesinti ${ykSure(d.acildi - d.kesinti_basladi)} sürdü. ${kucuk ? 'Önceki paketler ve yedek' : 'Eski sürüm kapalı duruyor; yedek'}: <code>/var/lib/pgdbm-yukselt/${esc(j.is)}</code></p>` : ''}
    ${d.eklenti ? `<p>Eklentiler kurulu paketin sürümüne çıkarıldı: ${esc(d.eklenti)}</p>` : ''}${d.eklenti_kaldi ? `<p class="warnline">Eklenti güncellenemedi, eski sürümüyle çalışmayı sürdürüyor: ${esc(d.eklenti_kaldi)}. Nedeni raporda yazıyor.</p>` : ''}
    ${d.durum === 'dis_test' && !tok ? kucuk ? '<p class="warnline">Yeni sürüm açıldı. Denemeyi bitirmek için yukarıdan giriş yap.</p>' : '<p class="warnline">Yeni sürüm açıldı, şimdilik yalnız yükseltmeyi başlatan kullanıcı bu bilgisayardan girebilir. Denemeyi bitirmek için yukarıdan o kullanıcıyla giriş yap.</p>' : ''}
    ${d.gecis_sonrasi ? `<p class="warnline">Geçişten sonra yazılan verilerin dökümü sunucuda: <code>${esc(d.gecis_sonrasi)}</code></p>` : ''}
    ${d.dokum_yok ? `<p class="errline">Geçişten sonra yazılan verilerin dökümü alınamadı. Veriler silinmedi, yeni sürümün kapalı klasöründe duruyor: <code>${esc(d.dokum_yok)}</code></p>` : ''}
    <div class="bar">${d.durum === 'kesinti_onayi' ? b('kesinti', 'Kesintiyi başlat', 'go') + b('iptal', 'İptal et') : ''}${d.durum === 'gecis_onayi' ? b('gecis', 'Geçişi onayla', 'go') : ''}${geri ? b('geri', 'Geri dön') : d.durum === 'calisiyor' ? b('iptal', 'İptal et') : ''}${d.durum === 'hata' && !d.kesinti_basladi && tok ? b('devam', 'Kaldığı yerden devam et', 'go') : ''}${ykAktif(d.durum) || !tok ? '' : b('yeniden', 'Sunucuyu yeniden kontrol et')}<span class="sp"></span>${yk.work ? `<span class="dim">${esc(yk.work)}</span>` : ''}</div>
    <div class="yk-iki"><ol class="yk-adim">${list.map(adim).join('')}</ol><pre class="yk-log" aria-label="Günlük">${esc(j.log.slice(-200).join('\n'))}</pre></div></section>${yk.rapor && (yk.rapor.ozet.length || yk.rapor.fark.length) ? '<section class="card pad yk-rapor" id="doc"></section>' : ''}`;
}
// One report for the owner of the server: what it was, what it is now and whether everything came over.
// Reports of older jobs have fewer lines; a part without lines is left out.
const YK_SIRA = ['tablo', 'view', 'materialized view', 'foreign table', 'sequence', 'index', 'constraint', 'fonksiyon', 'trigger', 'eklenti'];
const ykTur = t => t === 'index' ? 'İndeks' : t === 'eklenti satırı' ? 'Eklenti tablosuna eklenenler' : t.slice(0, 1).toLocaleUpperCase('tr') + t.slice(1);
const ykSayi = v => /^-?\d+$/.test(v ?? '') ? BigInt(v).toLocaleString('tr-TR') : v || '–';
function ykRapor() {
  const r = yk.rapor, j = yk.is, d = j.d, kucuk = ykKucuk(d), st = ykAdimlar(j), ADIM = kucuk ? YK_KUCUK : YK_ADIM, son = st[kucuk ? 'kdogrula' : 'dogrula'];
  // h: headings, one with # in front holds numbers; a cell that is an array is ready HTML
  const t = (rows, h) => `<div class="scroll"><table><thead><tr>${h.map(x => `<th${x[0] === '#' ? ' class="num"' : ''}>${x.replace('#', '')}</th>`).join('')}</tr></thead><tbody>${rows.map(x => `<tr>${x.map((v, i) => `<td${h[i][0] === '#' ? ' class="num"' : ''}>${Array.isArray(v) ? v[0] : esc(v ?? '')}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;
  const ayni = (a, b) => [a === b ? '<span class="tag okb">Aynı</span>' : '<span class="tag update">Farklı</span>'], dbler = a => [...new Set(a.map(x => x[0]))];
  // long lists are closed on the screen, open on paper
  const liste = (ad, rows, h, kotu) => rows.length ? `<details${rows.length <= 15 || kotu ? ' open' : ''}><summary>${ad}</summary>${t(rows, h)}</details>` : '';
  const gorunum = r.gorunum.filter(x => x[4] !== 'aynı'), yeniden = r.beklenen.filter(x => x[1] === 'materialized view'), farkli = gorunum.filter(x => /^farklı/.test(x[4])), kalk = r.beklenen.filter(x => x[1] === 'kaldırılan fonksiyon'), kesin = !farkli.length && !yeniden.length && !kalk.length;
  // what is not the same, although nothing is unexplained
  const ama = [farkli.length || yeniden.length ? 'sonucu yeniden hesaplanan ya da farklı olan view\'lar aşağıda yazıyor' : '', kalk.length ? `çalışmayan ${nf(kalk.length)} eski fonksiyon, istendiği gibi yeni sunucudan kaldırıldı` : ''].filter(Boolean).map(x => '; ' + x).join('');
  // is the new version the one that runs there, or was it only tried?
  const sonra = (e, y) => e === y || ['gecis_onayi', 'dis_test', 'tamam'].includes(d.durum) || d.acildi && d.durum === 'calisiyor' || /önceki sürüme indirilemedi/.test(d.hata || '') ? y : ['geri_aliniyor', 'eski_acilmadi', 'geri_alindi', 'hata', 'iptal'].includes(d.durum) ? `${e} (${y} denendi)` : `${y} (henüz geçilmedi)`;
  const pg = [...new Set(r.uzanti.filter(x => x[1] === 'postgis').map(x => x[2] + '\t' + x[3]))].map(x => x.split('\t')), kap = d.kesinti_basladi ? (d.acildi || (d.durum === 'geri_alindi' ? d.bitti : 0)) - d.kesinti_basladi : 0;
  const [cls, bas, alt] = r.fark.length ? ['delete', `${nf(r.fark.length)} fark bulundu`, 'Açıklanamayan fark olduğu için geçiş yapılamaz'] : !son?.bit || son.hata ? ['update', 'Denetim tamamlanmadı', 'Aşağıdakiler denetimin durduğu yere kadar olanlar'] :
    [ 'okb', kesin ? 'Birebir aynı' : 'Açıklanamayan fark yok', kucuk ? 'Şema, yetkiler, roller ve ayarlar güncellemeden önceki gibi. Veri dosyalarına dokunulmadı' : `Şema, yetkiler, satır sayıları ve içerik özetleri iki sunucuda da aynı${ama}`];
  const say = r.sayim.filter(x => !/metni|seçeneği/.test(x[1])).sort((a, b) => { const n = x => { const i = YK_SIRA.indexOf(x[1]); return i < 0 ? 99 : i; }; return n(a) - n(b) || a[1].localeCompare(b[1], 'tr'); });
  const blok = db => {
    const s = say.filter(x => x[0] === db), k = r.satir.filter(x => x[0] === db), asil = x => /^(tablo|materialized view)$/.test(x[1]), sat = k.filter(x => x[1] !== 'sequence' && (asil(x) || x[3] !== '0' || x[4] !== '0')), seq = k.filter(x => x[1] === 'sequence'), g = r.gorunum.filter(x => x[0] === db), ek = r.uzanti.filter(x => x[0] === db);
    const kt = a => a.some(x => x[3] !== x[4]), sira = a => [...a].sort((x, y) => (x[3] === x[4]) - (y[3] === y[4])), gs = [...g].sort((x, y) => (x[4] === 'aynı') - (y[4] === 'aynı')), ga = g.filter(x => x[4] === 'aynı').length;
    return `<h3>${db === '(sunucu)' ? 'Sunucunun tamamı' : `Veritabanı: ${esc(db)}`}</h3>${s.length ? t(s.map(x => { const n = x[1] === 'fonksiyon' ? kalk.filter(y => y[0] === db).length : 0; return [ykTur(x[1]), ykSayi(x[2]), n ? nf(x[3] - n) : ykSayi(x[3]), n && x[2] === x[3] ? [`<span class="tag off">${nf(n)} kaldırıldı</span>`] : ayni(x[2], x[3])]; }), ['Nesne', '#Önce', '#Sonra', 'Sonuç']) : ''}
      ${s.some(x => x[1] === 'foreign table') ? '<p class="dim small">Foreign table\'ların tanımı taşınır; kayıtları bağlı oldukları sunucuda durur.</p>' : ''}
      ${liste(`Satır sayıları (${nf(sat.filter(asil).length)} tablo ve materialized view)`, sira(sat).map(x => [x[2], ykTur(x[1]), ykSayi(x[3]), ykSayi(x[4]), ayni(x[3], x[4])]), ['Ad', 'Tür', '#Önce', '#Sonra', 'Sonuç'], kt(sat))}
      ${liste(`Sequence'lerin kaldığı yer (${nf(seq.length)})`, sira(seq).map(x => [x[2], ykSayi(x[3]), ykSayi(x[4]), ayni(x[3], x[4])]), ['Ad', '#Önce', '#Sonra', 'Sonuç'], kt(seq))}
      ${liste(`View sonuçları (${nf(g.length)} view: ${nf(ga)} aynı${g.length > ga ? `, ${nf(g.length - ga)} diğer` : ''})`, gs.map(x => [x[1], ykSayi(x[2]), ykSayi(x[3]), x[4] === 'aynı' ? ayni(1, 1) : x[4].slice(0, 1).toLocaleUpperCase('tr') + x[4].slice(1)]), ['Ad', '#Önce', '#Sonra', 'Sonuç'], g.length > ga)}
      ${liste(`Eklentiler (${nf(ek.length)})`, ek.map(x => [x[1], x[2] || 'yok', x[3], [x[2] === x[3] ? '<span class="tag okb">Aynı</span>' : '<span class="tag off">Yenilendi</span>']]), ['Ad', 'Önce', 'Sonra', 'Sonuç'])}`;
  };
  return `<div class="bar"><h2>Sürüm yükseltme raporu</h2><span class="sp"></span>${tok && tab === 'yukselt' ? '<button type="button" class="noprint" data-y="pdf">PDF indir</button>' : ''}</div>
    <div class="verdict ${cls}">${bas}<small>${alt}</small></div>
    ${t([['PostgreSQL', d.eski, sonra(d.eski, d.yeni)], ...pg.map(x => ['PostGIS', x[0], sonra(x[0], x[1])]), ['Adres ve port', `${d.sunucu}:${d.port}`, `${d.sunucu}:${d.port}`]], ['', 'Önce', 'Sonra'])}
    ${ykSatir([['Durum', esc((YK_DURUM[d.durum] || [0, d.durum])[1])], ['Başladı', ykZaman(d.basladi)], ...(d.bitti ? [['Bitti', ykZaman(d.bitti)]] : []), ...(kap > 0 ? [['Kesinti', ykSure(kap)]] : []), ...(d.kim ? [['Yapan', esc(d.kim)]] : []), ['Yedek', `${d.yedek_boyut ? B(Number(d.yedek_boyut)) + ' · ' : ''}<code>/var/lib/pgdbm-yukselt/${esc(j.is)}</code>`]])}
    ${r.fark.length ? '<h3>Farklar</h3>' + t(r.fark, ['Veritabanı', 'Tür', 'Nesne', 'Açıklama']) : ''}
    ${dbler(say.concat(r.satir)).sort((a, b) => (a === '(sunucu)') - (b === '(sunucu)') || a.localeCompare(b, 'tr')).map(blok).join('')}
    ${kucuk || !r.ozet.length ? '' : `<h3>Karşılaştırılan içerik</h3>${t(r.ozet.map(x => [x[0], ...x.slice(1).map(ykSayi)]), ['Veritabanı', '#Tablo', '#Satır', '#Sequence', '#Mekânsal sorgu'])}`}
    ${r.beklenen.length ? '<h3>Beklenen farklar</h3>' + t(r.beklenen, ['Veritabanı', 'Tür', 'Nesne', 'Neden']) : ''}
    <h3>Adımlar</h3>${t(Object.keys(ADIM).filter(k => st[k]?.bit).map(k => [ADIM[k], ykSure(st[k].bit - st[k].bas), st[k].hata || 'Tamam']), ['Adım', 'Süre', 'Sonuç'])}`;
}
function ykDraw() {
  const box = tok && !$('#app').hidden ? (tab === 'yukselt' ? $('#main') : null) : $('#yk-giris'); if (!box || !yk) return;
  if (document.querySelector('dialog[open]')) return;// nothing moves behind an open question
  const lg = box.querySelector('.yk-log'), alt = !lg || lg.scrollTop + lg.clientHeight > lg.scrollHeight - 30, y = lg?.scrollTop, eski = box.querySelector('.yk-rapor');
  box.innerHTML = yk.is && (ykAktif(yk.is.d.durum) || yk.is.d.durum) && (ykAktif(yk.is.d.durum) || !yk.bilgi || yk.rapor || !tok) ? ykIsHtml() : ykKurHtml();
  // drawn once for each state: the lists somebody has opened stay open
  const doc = box.querySelector('.yk-rapor'); if (doc) { const [r, d] = [yk.rapor, yk.is.d.durum + !!tok]; if (eski && eski.rapor === r && eski.durum === d) doc.replaceWith(eski); else { doc.innerHTML = ykRapor(); doc.rapor = r; doc.durum = d; } }
  const l2 = box.querySelector('.yk-log'); if (l2) l2.scrollTop = alt ? l2.scrollHeight : y;
}
const YK_BULGU = {engel: ['delete', 'Engel'], uyari: ['update', 'Uyarı'], bilgi: ['off', 'Bilgi']};
function ykKurHtml() {
  const h = yk.hedef, b = yk.bilgi, k = b?.kunye, dis = yk.work ? ' disabled' : '', l = yk.liste;
  const fld = (n, i, t) => `<label class="fld"><span>${n}${t ? ' ' + q(t) : ''}</span>${i}</label>`, inp = (n, v, x = '') => `<input data-h="${n}" value="${esc(v ?? '')}" spellcheck="false" autocomplete="off"${x}>`;
  const sec = (n, t, body, note = '') => `<section class="card ia-sec"><h3><i>${n}</i>${t}${note ? `<small>${note}</small>` : ''}</h3>${body}</section>`;
  const sunucu = `<p class="dim">Paket kurmak ve servis yönetmek için PostgreSQL bağlantısı yetmez; veritabanının çalıştığı Linux sunucusuna da erişmek gerekir.</p>
    ${yk.windows ? `<p class="warnline">Bu bilgisayarın Windows'u (${esc(yk.windows)}) güncel değil: SSH programında kapatılmış bir güvenlik açığı (CVE-2026-83923) burada hâlâ açık. Bağlanmadan önce Windows güncellemelerini yükle.</p>` : ''}
    <div class="ia-row">${fld('Sunucu', inp('host', h.host)) + fld('SSH portu', inp('port', h.port, ' inputmode="numeric"')) + fld('Linux kullanıcısı', inp('user', h.user)) + fld('Giriş', `<select data-h="giris"><option value="">SSH anahtarı</option><option value="1"${h.parolali ? ' selected' : ''}>Parola</option></select>`, 'SSH anahtarı daha güvenlidir; sunucu yöneticisi sana kullanıcı adı ve parola verdiyse Parola\'yı seç.') + (h.parolali ? fld('Parola', '<input placeholder="bağlanırken sorulur" disabled>', 'Ayrı bir pencerede sorulur. Yalnız uygulama açıkken, şifreli bellekte durur; dosyaya, günlüğe ya da ayarlara yazılmaz. Sunucuda sudo parola isterse aynı parola verilir.') : fld('Anahtar dosyası', inp('key', h.key, ' placeholder="boşsa varsayılan anahtar"'), 'Dosyanın yolu saklanır, içeriği saklanmaz. Bu bilgisayardaki .ssh/config okunmaz: gerçek adresi, portu ve anahtar dosyasını buraya yaz.'))}
    <button type="button" class="${b ? '' : 'go'}" data-y="baglan"${dis}>${b ? 'Yeniden kontrol et' : 'Bağlan ve kontrol et'}</button></div>
    ${yk.parmak ? `<div class="warnline">${yk.guven.degisti ? '<b>Sunucunun anahtarı değişmiş.</b> Sunucu yeniden kurulmuş olabilir ya da araya başka bir bilgisayar girmiş olabilir. Yöneticiyle doğrulamadan onaylama. Yeni' : 'Bu sunucuya ilk kez bağlanılıyor. Anahtar'} parmak izi: <code>${esc(yk.parmak)}</code><br>Sunucuda <code>ssh-keygen -lf /etc/ssh/ssh_host_${esc(yk.guven.tur)}_key.pub</code> komutunun gösterdiği değerle aynıysa onayla. <button type="button" data-y="guven">Aynı, güven</button></div>` : ''}
    ${yk.kur ? `<div class="warnline"><p>Sunucuda yükseltme betiği yok ya da bu uygulamanın sürümüyle aynı değil.</p>${yk.kuramaz ? `<p>Buradan kurulamıyor: ${esc(yk.kuramaz)}</p>` : `<p><button type="button" class="go" data-y="kur"${dis}>Betiği sunucuya kur</button></p><p class="dim small">${esc(h.user || 'Bu kullanıcı')} kullanıcısının sudo yetkisiyle yalnız <code>/usr/local/sbin/pgdbm-yukselt</code> dosyası yazılır. PostgreSQL'e ve veritabanlarına dokunulmaz.</p>`}<details${yk.kuramaz ? ' open' : ''}><summary>Sunucu yöneticisi elle kurmak isterse</summary><p>1. <button type="button" data-y="betik">Betiği kaydet</button> ve sunucuya kopyala.</p><p>2. Sunucuda çalıştır:</p><code>sudo install -o root -g root -m 755 pgdbm-yukselt.sh /usr/local/sbin/pgdbm-yukselt<br>echo '${esc(h.user)} ALL=(root) NOPASSWD: /usr/local/sbin/pgdbm-yukselt' | sudo install -m 440 /dev/stdin /etc/sudoers.d/pgdbm-yukselt</code><p class="dim small">İkinci satır bu kullanıcıya yalnız bu betik için parola sorulmayan sudo yetkisi verir; başka sudo yetkisi varsa ona dokunmaz.</p></details></div>` : ''}
    ${yk.err ? `<p class="${yk.sor === 1 ? 'dim' : 'err'}" role="alert">${esc(yk.err)}</p>` : ''}`;
  let out = sec(1, 'Sunucu', sunucu, b ? esc(`${k.sunucu} · ${k.dagitim}`) : '');
  if (b) {
    const eng = b.bulgu.filter(x => x[0] === 'engel').length, sira = Object.keys(YK_BULGU);
    out += sec(2, 'Ön kontrol', `<div class="verdict ${eng ? 'delete' : 'okb'}">${eng ? 'Yükseltme yapılamaz' : 'Yükseltmeye uygun'}<small>PostgreSQL ${esc(k.surum || '?')}${k.postgis ? ' · PostGIS ' + esc(k.postgis) : ''} · ${esc(k.cluster || '')} · ${nf(b.db.length)} veritabanı · ${B(b.db.reduce((a, x) => a + Number(x[1]), 0))}${k.bos_alan ? ` · boş alan ${B(Number(k.bos_alan))}` : ''}</small></div>
      ${[...b.bulgu].sort((x, y) => sira.indexOf(x[0]) - sira.indexOf(y[0])).map(x => `<p><span class="tag ${YK_BULGU[x[0]][0]}">${YK_BULGU[x[0]][1]}</span> <b>${esc(x[1])}</b> <span class="dim">${esc(x[2])}</span></p>`).join('')}
      <details><summary>Veritabanları</summary><div class="scroll"><table><thead><tr><th>Ad</th><th class="num">Boyut</th><th>Kodlama</th><th>Sıralama</th><th class="num">Tablo</th><th class="num">Large object</th><th>Eklentiler</th></tr></thead><tbody>${b.db.map(x => `<tr><td>${esc(x[0])}</td><td class="num">${B(Number(x[1]))}</td><td>${esc(x[2])}</td><td>${esc(x[3])}</td><td class="num">${nf(x[4])}</td><td class="num">${nf(x[5])}</td><td>${esc(x[6])}</td></tr>`).join('')}</tbody></table></div></details>`, 'hiçbir şey değiştirmez');
    if (!eng) {
      const son = v => { const o = l?.resmi.find(x => x.major === v.split('.')[0]); return !o ? '' : (`${o.major}.${o.son}` === v ? ' · stable' : '') + (o.destek ? '' : ' · desteği bitti') + (+o.son > +v.split('.')[1] ? ' · güvenlik düzeltmeleri eksik' : ''); };
      const ana = v => v.split('.')[0], opt = x => `<option value="${esc(x[0])}"${x[0] === yk.surum ? ' selected' : ''}${x[3] ? ' disabled' : ''}>${esc(x[0])}${son(x[0])}${x[2] && k.postgis ? ' · PostGIS ' + esc(x[2]) : ''}${ana(x[0]) === ana(k.surum) ? ' · küçük güncelleme' : k.postgis && !x[3] && l.satir.find(y => ana(y[0]) === ana(x[0]))[0] !== x[0] ? ' · inceleyince denetlenir' : ''}${x[3] === 'postgis' ? ' · bu PostGIS ile açılmıyor' : x[3] ? ' · kurulamıyor' : ''}</option>`;
      const adlar = new Set(l?.satir.map(x => x[0])), eksik = (l?.resmi || []).filter(o => o.destek && +o.major >= +k.surum.split('.')[0] && `${o.major}.${o.son}` !== k.surum && !adlar.has(`${o.major}.${o.son}`));
      out += sec(3, 'Hedef sürüm', !l ? `<p class="dim">${yk.work ? esc(yk.work) : 'Liste okunmadı.'}</p>` : !l.satir.length ? `<p>PostgreSQL ${esc(k.surum)} üzerinde kurulabilir bir sürüm yok.</p>` : `<div class="ia-row">${fld('Şu anki sürüm', `<input value="${esc(k.surum + son(k.surum))}" disabled>`)}
        ${fld('Yeni sürüm', `<select data-h="surum"><option value="">Seç…</option>${[...new Set(l.satir.map(x => ana(x[0])))].map(m => `<optgroup label="PostgreSQL ${esc(m)}">${l.satir.filter(x => ana(x[0]) === m).map(opt).join('')}</optgroup>`).join('')}</select>`, 'Şu ankinden yeni olan ve bu sunucuya kurulabilen sürümler. "stable": postgresql.org\'un o ana sürüm için yayınladığı en son kararlı sürüm. PostGIS paketinin o sürümle gerçekten açılıp açılmadığına "Güncellemeyi incele" deyince bakılır.')}
        <label class="ck"${yk.surum && ana(yk.surum) === ana(k.surum) ? ' hidden' : ''}><input type="checkbox" data-h="prova"${yk.prova ? ' checked' : ''}>Önce prova yap (önerilen) ${q('Canlı sistem açıkken taşıma ve doğrulama bir kez denenir. Uyumsuzluk varsa kesinti olmadan görülür, kesinti süresi de ölçülür.')}</label></div>
        ${b.kalinti.length && yk.surum && ana(yk.surum) !== ana(k.surum) ? `<label class="ck"><input type="checkbox" data-h="temizle"${yk.temizle ? ' checked' : ''}>Çalışmayan ${nf(b.kalinti.length)} eski PostGIS fonksiyonunu yeni sunucuya bırakma ${q('Yalnız ön kontrolde adı yazan, hiçbir çağrıda çalışamayan fonksiyonlar kaldırılır. Eski sunucuya dokunulmaz, geri yükleme dosyası saklanır.')}</label>` : ''}
        ${l.resmi.length ? '' : '<p class="warnline">postgresql.org listesi okunamadı; hangi sürümün "stable" olduğu şimdilik gösterilemiyor.</p>'}
        ${eksik.map(o => `<p class="dim small">PostgreSQL ${esc(o.major)}.${esc(o.son)} postgresql.org'da yayınlandı, ama bu sunucunun paket deposunda henüz yok.</p>`).join('')}
        <div class="bar"><button type="button" class="go" data-y="baslat"${yk.surum && !yk.work ? '' : ' disabled'}>Güncellemeyi incele</button><button type="button" class="txt" data-y="liste"${dis}>Sürümleri şimdi kontrol et</button></div>`, l ? `postgresql.org ve apt.postgresql.org · bugün ${esc(l.saat || '')} okundu` : '');
    }
    out += `<div class="bar"><button type="button" class="txt" data-y="gecmis">Geçmiş yükseltmeler</button><span class="sp"></span>${yk.work ? `<span class="dim">${esc(yk.work)}</span>` : ''}</div>${yk.gecmis ? `<section class="card scroll">${yk.gecmis.length ? `<table><thead><tr><th>Başladı</th><th>Sürüm</th><th>Sonuç</th><th>Yapan</th><th class="num">Yedek alanı</th></tr></thead><tbody>${yk.gecmis.map(x => `<tr><td><button type="button" class="txt" data-y="ac:${esc(x[0])}">${ykZaman(x[5])}</button></td><td>${esc(x[2])} → ${esc(x[3])}</td><td><span class="tag ${(YK_DURUM[x[4]] || ['off'])[0]}">${esc((YK_DURUM[x[4]] || [0, x[4]])[1])}</span></td><td>${esc(x[1])}</td><td class="num">${B(Number(x[7]))}</td></tr>`).join('')}</tbody></table>` : '<p class="none">Kayıt yok</p>'}</section>` : ''}`;
  } else if (yk.work) out += loading(yk.work);
  return out;
}
function ykTikla(e) {
  const a = e.target.closest('[data-y]')?.dataset.y; if (!a || !yk) return;
  const [n, v] = [a.split(':')[0], a.slice(a.indexOf(':') + 1)];
  if (n === 'baglan') ykBaglan(true); else if (n === 'liste') ykListe(true); else if (n === 'baslat') ykBaslat();
  else if (n === 'pdf') $('#pdf').click();
  else if (n === 'betik') save(new Blob([yk.betik], {type: 'text/x-shellscript'}), 'pgdbm-yukselt.sh');
  else if (n === 'guven') run(async () => { await api('yuk/guven', {hedef: yk.hedef, parmak: yk.parmak}); ykBaglan(true); })();
  else if (n === 'kur') run(async () => { const me = yk; me.work = 'Betik sunucuya kuruluyor…'; me.err = ''; ykDraw(); try { await ykSorarak(() => ykApi('kur', {hedef: me.hedef})); } catch (e) { if (yk === me) { me.work = ''; me.err = 'Betik kurulamadı: ' + e.message; ykDraw(); } return; } if (yk === me) ykBaglan(true); })();
  else if (n === 'ac') run(async () => { yk.rapor = await ykKomut('rapor', {is: v}); yk.is = await ykKomut('durum', {is: v}); ykDraw(); })();
  else ykIslem(n);
}
function ykDegis(e) {
  const k = e.target.dataset?.h; if (!k || !yk) return;
  if (k === 'surum') { yk.surum = e.target.value; ykDraw(); } else if (k === 'prova' || k === 'temizle') yk[k] = e.target.checked;
  else if (k === 'giris') { yk.hedef.parolali = !!e.target.value; yk.err = ''; ykDraw(); $(yk.hedef.parolali ? '[data-y=baglan]' : '[data-h=key]')?.focus(); }
  else yk.hedef[k] = k === 'port' ? Number(e.target.value) || 22 : e.target.value.trim();
}
$('#main').addEventListener('click', e => { if (tab === 'yukselt') ykTikla(e); });
$('#main').addEventListener('change', e => { if (tab === 'yukselt') ykDegis(e); });
// While the outage runs nobody can log in. The job is then followed, switched or taken back from the login page.
function ykGirdi() {// logged in: go on with the job of this server, forget the one of another
  if (!MEM.yukIs) return;
  if (MEM.yukIs.yer === ykYer()) $('[data-t=yukselt]').click(); else { yk = null; clearTimeout(ykT); }
}
function ykGiris() {
  const j = MEM.yukIs; if (!j || ykHedef(j.hedef) !== j.hedef) return;
  const d = document.createElement('div'); d.id = 'yk-giris'; $('#login').append(d);
  yk = newYk(); yk.hedef = j.hedef; yk.is = {is: j.is, d: {durum: 'calisiyor'}, adim: [], log: []};
  d.onclick = ykTikla; d.onchange = ykDegis; d.innerHTML = loading('Süren yükseltme okunuyor…'); ykYokla();
}
