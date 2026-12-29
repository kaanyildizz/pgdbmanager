/* ---- Veri aktarımı: the screen ----
   One page: file, target, columns, geometry, then "Kontrol et" and "Aktar".
   Rows go to a staging table of the session once; changing the mapping only repeats the check. */
let ia = null, INF = null;// INF: what this database allows (schemas, PostGIS)
const IA_TYPES = [['text', 'Metin'], ['integer', 'Tam sayı'], ['bigint', 'Büyük tam sayı'], ['numeric', 'Ondalıklı sayı'], ['double precision', 'Kayan nokta'], ['boolean', 'Evet / hayır'], ['date', 'Tarih'], ['timestamp', 'Tarih ve saat'], ['timestamptz', 'Tarih ve saat (saat dilimli)'], ['uuid', 'UUID'], ['jsonb', 'JSON']];
const newIa = () => ({src: null, files: null, opts: {}, err: '', job: null, sent: 0, mode: 'new', schema: '', name: '', idcol: 'id', table: 0, tgt: null, terr: '', cols: [], g: null,
  fmt: {decimal: '.', dates: 'DMY', trim: true, empty: true}, conflict: '', fix_seq: true, fill_key: false, truncate: false, chk: null, res: null, work: ''});
const iaDrop = a => { if (a?.job) { api('imp/cancel', {id: a.job}).catch(() => {}); a.job = null; } };

async function aktarView() {
  if (!ia) ia = newIa();
  const m = $('#main'), s = S;
  if (!INF) {
    m.innerHTML = loading();
    try { INF = await api('imp/info', {}); } catch (e) { if (S !== s || tab !== 'aktar') return; if (/Aktarım kullanıcısı gerekli/.test(e.message)) return aktarGiris(); m.innerHTML = `<div class="empty"><p>${esc(e.message)}</p></div>`; return; }
    if (S !== s || tab !== 'aktar') return;
  }
  if (ia.src && ia.mode === 'old' && ia.table && !ia.tgt && !ia.terr) return iaTarget(ia.table);// chosen in quick find
  aktarDraw();
}
// Writing has a login of its own, asked for only here and kept until logout
function aktarGiris() {
  const m = $('#main'); m.onchange = m.onclick = m.ondrop = m.ondragover = null;
  m.innerHTML = `<div class="card pad ia-giris"><form id="ia-giris"><h2>Yazan kullanıcıyla giriş</h2><p class="dim">Veri aktarımı ayrı bir kullanıcıyla yazar. <b>${YAZAN}</b> yalnız senin yetki verdiğin tablolara yazabilir.</p>
    <label class="fld"><span>${YAZAN} parolası</span><input name="password" type="password" autocomplete="off" required></label><p class="err" role="alert" hidden></p><button class="go">Devam</button>
    <p class="dim small">Kullanıcı henüz yok mu? <button type="button" class="txt" id="ia-ilk">İlk kurulum</button></p></form></div>`;
  const f = $('#ia-giris'), er = f.querySelector('.err'), go = f.querySelector('.go'); f.password.focus();
  $('#ia-ilk').onclick = () => kurulumBox({...MEM.conn, db: S.db}).then(r => { if (r) f.password.focus(); });
  f.onsubmit = async e => {
    e.preventDefault(); go.disabled = true; er.hidden = true;
    try { await api('yetki/gir', {password: f.password.value}); f.reset(); INF = null; if (tab === 'aktar') aktarView(); }
    catch (x) { er.textContent = x.message; er.hidden = false; f.password.select(); } finally { go.disabled = false; }
  };
}
// keep: the state before, when the same file is read again with other options
async function iaOpen(files, o = {}, keep = null) {
  if (!keep && ia && !ia.src && ia.table) keep = ia; // the target was chosen before the file
  iaDrop(ia);
  const me = ia = newIa(); me.files = [...files]; me.opts = o; me.work = 'Dosya okunuyor…';
  if (keep) for (const k of ['mode', 'schema', 'name', 'idcol', 'table', 'conflict', 'fix_seq', 'fill_key', 'truncate']) me[k] = keep[k];
  aktarDraw();
  try { const src = await openSource(me.files, o); if (ia !== me) return; me.src = src; me.opts = {...src.opts}; iaInit(); }
  catch (e) { if (ia !== me) return; me.err = e.message; }
  me.work = ''; if (tab === 'aktar') aktarDraw();
  if (me.src && me.mode === 'old' && me.table) iaTarget(me.table);
}
function iaInit() {
  const a = ia, s = a.src, used = new Set;
  a.fmt = {...a.fmt, ...guessFormat(s.sample, s)};
  a.cols = s.cols.map((c, i) => ({src: i + 1, file: c.name, on: true, name: slug(c.name, used), ty: c.hint || guessType(s.sample.map(r => r[i + 1]), a.fmt.decimal), to: ''}));
  if (!a.name) a.name = slug(baseName(s.name));
  if (!a.schema) a.schema = (INF.schemas.find(x => x.create) || INF.schemas[0] || {}).name || '';
  if (used.has(a.idcol)) a.idcol = slug(used.has('gid') ? 'id' : 'gid', new Set(used));// the file has its own id: the added key gets another name
  a.g = null;
  const g = s.geom ? {kind: 'g'} : guessWkt(s) || guessXY(s, a.fmt.decimal);
  if (INF.gis && (g || s.kind === 'csv' || s.kind === 'xlsx')) {
    a.g = {kind: '', x: 0, y: 0, z: 0, wkt: 0, srid: 0, prj: '', name: '', sure: false, land: null, cand: null, found: null, q: '', note: '', to: '4326', dims: '2', multi: '', fix: false, flip: false, index: true,
      col: slug('geom', new Set(used)), tcol: '', ...g, fileSrid: s.geom?.srid || g?.srid || 0, filePrj: s.geom?.prj || ''};
    a.g.srid = 0; iaGeomCols(); if (a.g.kind) iaSrs();
  }
}
// columns that make the geometry are not also written as plain columns, unless ticked again
function iaGeomCols() { const a = ia, g = a.g; for (const k of ['x', 'y', 'z', 'wkt']) if (g[k] && a.cols[g[k] - 1]) { a.cols[g[k] - 1].on = false; a.cols[g[k] - 1].to = ''; } }
const iaLand = g => g.land ? `<span class="dim">Örnek nokta: ${deg(g.land)}</span> <span class="tag ${inTR(g.land) ? 'okb' : 'update'}">${inTR(g.land) ? 'Türkiye içinde' : 'Türkiye dışında'}</span>` : '';
async function iaSrs() {
  const a = ia, g = a.g; if (!g || !g.kind) return;
  const pts = samplePoints(a.src, g, a.fmt.decimal); g.pts = pts; g.note = ''; g.cand = null;
  try {
    if (!g.manual) {
      Object.assign(g, {sure: false, srid: 0, prj: '', name: '', land: null, why: ''});
      if (g.kind === 'g' && g.filePrj) {
        const r = await api('imp/srs', {prj: g.filePrj, pts}); if (ia !== a) return;
        if (r.srid) Object.assign(g, {srid: r.srid, name: r.epsg || r.name || '', sure: true, land: r.land, why: '.prj dosyasından tanındı'});
        else if (r.usable) Object.assign(g, {prj: g.filePrj, name: r.name || 'Dosyadaki tanım', sure: true, land: r.land, why: '.prj dosyasındaki tanım olduğu gibi kullanılır'});
        else g.note = `.prj dosyasındaki tanım (${r.name || 'adsız'}) bu sunucuda tanınmadı. Koordinat sistemini aşağıdan seç.`;
      } else if (g.fileSrid) {
        const r = await api('imp/srs', {q: String(g.fileSrid), pts}); if (ia !== a) return;
        const x = r.list[0];
        if (x) Object.assign(g, {srid: x.srid, name: x.name || '', sure: true, land: x.land || null, why: a.src.kind === 'kml' ? 'KML her zaman WGS 84 kullanır' : 'Dosyada yazıyor'});
        else g.note = `Dosyadaki koordinat sistemi (EPSG:${g.fileSrid}) bu sunucuda tanımlı değil.`;
      }
    } else if (g.srid) { const r = await api('imp/srs', {q: String(g.srid), pts}); if (ia !== a) return; g.land = r.list[0]?.land || null; }
    if (!g.sure && pts.length) {
      const r = await api('imp/srs', {guess: true, pts}); if (ia !== a) return; g.cand = r.list;
      const p = pts[0], w = r.list.find(x => x.srid === 4326);
      if (w && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 90) Object.assign(g, {srid: 4326, name: w.name, sure: true, land: w.land, why: 'Koordinatlar derece aralığında; WGS 84 varsayıldı'});
    }
  } catch (e) { g.note = e.message; }
  if (ia === a && tab === 'aktar') aktarDraw();
}
async function iaTarget(oid) {
  const a = ia; a.table = oid; a.tgt = null; a.terr = ''; a.chk = null; aktarDraw();
  try {
    const r = await api('imp/info', {table: oid}); if (ia !== a) return; a.tgt = r.target;
    const gc = new Set(a.tgt.geoms.map(g => g.n)), by = new Map(a.tgt.cols.filter(c => !gc.has(c.n) && !c.gen).map(c => [slug(c.n), c]));
    const used = a.g ? new Set(['x', 'y', 'z', 'wkt'].map(k => a.g[k]).filter(Boolean)) : new Set;
    // a key the table numbers itself is left to its sequence
    for (const c of a.cols) { const t = by.get(slug(c.file)); c.to = t && !t.seq && !t.identity && !used.has(c.src) ? t.n : ''; }
    if (a.g) a.g.tcol = a.tgt.geoms.find(x => x.n === a.g.tcol)?.n || a.tgt.geoms[0]?.n || '';
  } catch (e) { if (ia !== a) return; a.terr = e.message; }
  if (tab === 'aktar') aktarDraw();
}
const iaGeo = () => { const a = ia, g = a.g; return g && g.kind && (a.mode !== 'old' || g.tcol) ? g : null; };
function iaPlan() {
  const a = ia, old = a.mode === 'old', g = iaGeo();
  const p = {id: a.job, decimal: a.fmt.decimal, dates: a.fmt.dates, trim: a.fmt.trim, empty_null: a.fmt.empty,
    cols: a.cols.filter(c => old ? c.to : c.on).map(c => old ? {src: c.src, name: c.to} : {src: c.src, name: c.name.trim(), ty: c.ty})};
  if (old) Object.assign(p, {table: a.table, conflict: a.conflict, fix_seq: a.fix_seq, fill_key: a.fill_key, truncate: a.truncate});
  else Object.assign(p, {schema: a.schema, name: a.name.trim(), idcol: a.idcol.trim()});
  if (g) p.geom = {kind: g.kind, wkt: g.wkt, x: g.x, y: g.y, z: g.z, col: old ? g.tcol : g.col.trim(), from: g.srid || 0, prj: g.srid ? '' : g.prj, to: g.to === 'src' ? g.srid : +g.to || 4326, dims: g.dims, multi: g.multi, fix: g.fix, flip: g.flip, index: g.index};
  return p;
}
// rights the import user still lacks for what is asked, in words; the first word says on what
function iaEksik() {
  const a = ia, t = a.tgt; if (a.mode !== 'old') return a.schema && !INF.schemas.find(x => x.name === a.schema)?.create ? ['tablo oluşturma'] : [];
  if (!t) return [];
  return [(!t.insert || !t.select) && 'ekleme', (a.conflict === 'update' || a.fill_key) && !t.update && 'güncelleme', a.truncate && !t.truncate && 'boşaltma', t.cols.some(c => c.seq && !c.seq.ok) && 'anahtar sırası'].filter(Boolean);
}
const iaYetki = run(async (table = 0) => {
  const a = ia, old = a.mode === 'old' || table;
  const p = table ? {table, update: true} : old ? {table: a.table, update: a.conflict === 'update' || a.fill_key, truncate: a.truncate} : {schema: a.schema};
  if (!await yetkiBox(p)) return;
  a.ek = 0; const r = await api('imp/info', a.mode === 'old' && a.table ? {table: a.table} : {}); INF = r; if (ia !== a) return;
  if (r.target) a.tgt = r.target; msg('Yetki verildi, yönetici bağlantısı kapatıldı'); if (tab === 'aktar') aktarDraw();
});
// what still stops a check, in words; '' when ready
function iaReady() {
  const a = ia, g = iaGeo(), old = a.mode === 'old';
  if (!a.src) return 'Önce bir dosya seç.';
  if (old && !a.table) return 'Hedef tabloyu seç.';
  if (old && !a.tgt) return a.terr || 'Hedef tablo okunuyor, biraz bekle.';
  if (!old && !a.schema) return 'Yeni tablo için bir şema seç.';
  if (iaEksik().length) return 'Önce yazma yetkisi ver.';
  if (!old && !a.name.trim()) return 'Yeni tabloya bir ad ver.';
  if (!iaPlan().cols.length && !g) return 'Aktarılacak en az bir kolon seç.';
  if (g) {
    if (g.kind === 'xy' && (!g.x || !g.y)) return 'Geometri için X ve Y kolonlarını seç.';
    if (g.kind === 'wkt' && !g.wkt) return 'Geometri için WKT kolonunu seç.';
    if (!g.sure || (!g.srid && !g.prj)) return 'Dosyanın koordinat sistemini seç.';
    if (!old && g.to === 'src' && !g.srid) return 'Dosyanın sistemi bir EPSG koduyla tanınmadı; kaydedilecek sistemi seç.';
  }
  return '';
}
async function iaUpload() {
  const a = ia; if (a.job) return;
  const tell = t => { a.work = t; const e = $('#ia-work'); if (e) e.textContent = t; };
  const b = await api('imp/begin', {cols: a.src.cols.length}); a.job = b.id; a.sent = 0;
  let part = 0;
  try {
    for await (const rows of a.src.rows(p => part = p)) {
      if (ia !== a || !a.job) throw Error('Aktarım bırakıldı.');
      a.sent = (await api('imp/rows', {id: a.job, rows})).rows;
      tell(`Satırlar hazırlanıyor… ${nf(a.sent)}${a.src.total ? ' / ' + nf(a.src.total) : part ? ' · %' + Math.round(part * 100) : ''}`);
    }
  } catch (e) { iaDrop(a); throw e; }
}
const iaCheck = run(async () => {
  const a = ia, no = iaReady(); if (no) { msg(no, 1); return; }
  if (a.work) return;
  a.chk = null; a.work = 'Dosya hazırlanıyor…';
  try {
    aktarDraw(); await iaUpload(); a.work = 'Kontrol ediliyor…'; if ($('#ia-work')) $('#ia-work').textContent = a.work;
    // the report is only good for exactly what was checked
    const bak = async () => { const p = iaPlan(), c = await api('imp/check', p); if (ia !== a) return; if (JSON.stringify(iaPlan()) !== JSON.stringify(p)) throw Error('Kontrol sürerken seçim değişti. Yeniden kontrol et.'); a.chk = c; a.plan = JSON.stringify(p); };
    try { await bak(); }
    catch (e) { if (!/oturumu kapanmış/.test(e.message)) throw e; a.job = null; await iaUpload(); await bak(); }
  } finally { a.work = ''; if (ia === a && tab === 'aktar') { aktarDraw(); $('#ia-report')?.scrollIntoView({block: 'nearest'}); } }
});
function confirmBox(title, html, ok = 'Tamam') {
  return new Promise(done => {
    const d = document.createElement('dialog'); d.className = 'dlg';
    d.innerHTML = `<h2>${esc(title)}</h2><div class="dlg-body">${html}</div><div class="filter-actions"><button type="button" data-v="">Vazgeç</button><button type="button" class="go" data-v="1">${esc(ok)}</button></div>`;
    document.body.append(d); let v = false;
    d.onclick = e => { const b = e.target.closest('[data-v]'); if (b) { v = !!b.dataset.v; d.close(); } };
    d.onclose = () => { d.remove(); done(v); };
    d.showModal(); d.querySelector('[data-v=""]').focus();
  });
}
const iaRun = run(async () => {
  const a = ia, c = a.chk; if (!c || c.errors.length || a.work) return;
  const plan = iaPlan(); if (JSON.stringify(plan) !== a.plan) { a.chk = null; aktarDraw(); return msg('Seçim kontrolden sonra değişti. Yeniden kontrol et.', 1); }
  const old = a.mode === 'old';
  const ok = await confirmBox('Veritabanına yaz', `<p><b>${esc(S.db)}</b> veritabanında <b>${esc(c.table)}</b> ${old ? 'tablosuna' : 'adında yeni bir tablo oluşturulacak ve'} <b>${nf(c.rows)}</b> satır ${old ? 'eklenecek' : 'yazılacak'}.</p>${old && a.truncate ? '<p class="warnline">Tablodaki bütün kayıtlar önce silinecek.</p>' : ''}${old && a.conflict === 'update' ? '<p class="warnline">Anahtarı tabloda olan kayıtlar dosyadaki değerlerle güncellenecek.</p>' : ''}<p class="dim">Tek işlemde yapılır: bir hata olursa hiçbir satır yazılmaz.</p>`, 'Aktar');
  if (!ok || ia !== a) return;
  a.work = 'Veritabanına yazılıyor…';
  try { aktarDraw(); a.res = await api('imp/run', {...plan, srid: c.geom?.to}); a.job = null; a.chk = null; }
  catch (e) { // a trigger of the table writes to another one: that table needs the right, too
    const t = e.message.match(/^Yetkin yok: (.+) — Tablonun tetikleyicisi/), l = t ? S.tables.filter(x => x.name === t[1]) : []; a.ek = l.length === 1 ? l[0].oid : 0; throw e;
  }
  finally { a.work = ''; if (ia === a && tab === 'aktar') aktarDraw(); }
  refresh().catch(() => {});
});

function aktarDraw() {
  const m = $('#main'), a = ia, at = document.activeElement?.dataset?.k;
  m.onchange = e => { if (tab !== 'aktar') return; const t = e.target; if (t.id === 'ia-file') { if (t.files.length) iaOpen(t.files); return; } if (t.dataset.k) iaSet(t.dataset.k, t.type === 'checkbox' ? t.checked : t.value); };
  m.onclick = e => { if (tab !== 'aktar') return; const b = e.target.closest('[data-a]'); if (b) iaAct(b.dataset.a); };
  m.ondragover = e => { if (tab === 'aktar') { e.preventDefault(); $('#drop')?.classList.add('over'); } };
  m.ondragleave = () => $('#drop')?.classList.remove('over');
  m.ondrop = e => { if (tab !== 'aktar') return; e.preventDefault(); if (e.dataTransfer.files.length && !ia.work) iaOpen(e.dataTransfer.files); };
  const pick = (cls, t) => `<label class="btn ${cls}" for="ia-file">${t}</label><input id="ia-file" type="file" multiple accept="${IMP_ACCEPT}" class="meta-input" aria-label="${t}">`;
  if (a.res) {
    const r = a.res;
    m.innerHTML = `<div id="doc" class="card pad ia-done"><div class="verdict okb">Aktarım tamamlandı<small>${esc(r.table)} ${r.created ? 'tablosu oluşturuldu, ' : 'tablosuna '}${nf(r.inserted)} satır eklendi${r.updated ? `, ${nf(r.updated)} kayıt güncellendi` : ''}${r.skipped ? `, ${nf(r.skipped)} satır atlandı` : ''}.</small></div>
      ${r.seqs.map(s => `<p><span class="tag okb">Sıra</span> <b>${esc(s.name)}</b> ${s.from == null ? '' : nf(s.from) + ' → '}${nf(s.to)} değerine çekildi; sonraki kayıtlar çakışmaz.</p>`).join('')}
      <div class="bar noprint"><button class="go" data-a="open">Kayıtlarını aç</button><button data-a="cat">Katalogda göster</button><button data-a="new">Yeni aktarım</button></div></div>`;
    return;
  }
  if (!a.src) {
    m.innerHTML = `<div id="drop" class="card drop">${a.work ? loading(a.work) : `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 16V4M7 9l5-5 5 5M5 20h14"/></svg><h2>${a.mode === 'old' && T[a.table] ? `${esc(tn(a.table))} tablosuna aktarılacak dosyayı bırak ya da seç` : 'Dosyayı buraya bırak ya da seç'}</h2>
      <p class="dim">CSV / TXT · Excel (.xlsx) · Shapefile (.shp + .dbf + .prj ya da hepsi bir .zip) · GeoJSON · KML / KMZ</p>${pick('go', 'Dosya seç')}${a.err ? `<p class="err" role="alert">${esc(a.err)}</p>` : ''}
      <p class="dim small">Dosya bu bilgisayarda okunur; satırlar yalnız bağlı olduğun veritabanına gider. Önce "Kontrol et" ile denenir, sonra tek işlemde yazılır: hata olursa hiçbir satır yazılmaz.</p>`}</div>`;
    return;
  }
  const s = a.src, old = a.mode === 'old', o = a.opts, g = a.g, T2 = a.tgt;
  const sel = (k, list, v, lab) => `<select data-k="${k}" aria-label="${esc(lab)}">${opts(list, v)}</select>`, chk = (k, v, t, tipx) => `<label class="ck"><input type="checkbox" data-k="${k}"${v ? ' checked' : ''}>${t}${tipx ? ' ' + q(tipx) : ''}</label>`;
  const fld = (l, h, tipx) => `<label class="fld"><span>${l}${tipx ? ' ' + q(tipx) : ''}</span>${h}</label>`;
  const sec = (n, t, body, note = '') => `<section class="card ia-sec"><h3><i>${n}</i>${t}${note ? `<small>${note}</small>` : ''}</h3>${body}</section>`;
  const colList = [['0', '—'], ...s.cols.map((c, i) => [String(i + 1), c.name])];
  // 1 file
  const fo = [];
  if (s.kind === 'csv') fo.push(fld('Karakter kodu', sel('opt.enc', ENCODINGS, o.enc, 'Karakter kodu'), 'Türkçe harfler bozuk görünüyorsa değiştir.'), fld('Ayırıcı', sel('opt.delim', DELIMS, o.delim, 'Ayırıcı')), chk('opt.header', o.header, 'İlk satır başlık'));
  if (s.kind === 'xlsx') fo.push(o.sheets.length > 1 ? fld('Sayfa', sel('opt.sheet', o.sheets.map(x => [x, x]), o.sheet, 'Sayfa')) : '', chk('opt.header', o.header, 'İlk satır başlık'));
  if (s.kind === 'shp' && o.enc) fo.push(fld('Karakter kodu', sel('opt.enc', ENCODINGS, o.enc, 'Karakter kodu'), 'Türkçe harfler bozuk görünüyorsa değiştir.'));
  const prev = s.sample.slice(0, 6), kindOf = r => r[0] ? KIND[parseInt(r[0].slice(2, 4), 16)] || 'şekil' : '';
  const file = `<div class="ia-file"><span class="tag off">${esc(s.label)}</span><b>${esc(s.name)}</b><span class="dim">${B(s.size)}${s.total != null ? ' · ' + nf(s.total) + ' satır' : ''} · ${nf(s.cols.length)} kolon</span><span class="sp"></span>${pick('', 'Başka dosya')}</div>
    ${fo.length ? `<div class="ia-row">${fo.join('')}</div>` : ''}${(s.notes || []).map(n => `<p class="warnline">${esc(n)}</p>`).join('')}
    <div class="scroll ia-prev"><table><thead><tr>${s.geom ? '<th>Geometri</th>' : ''}${s.cols.map(c => `<th>${esc(c.name)}</th>`).join('')}</tr></thead><tbody>${prev.map(r => `<tr>${s.geom ? `<td class="dim">${esc(kindOf(r) || '–')}</td>` : ''}${r.slice(1).map(v => `<td>${v == null || v === '' ? '<span class="dim">–</span>' : esc(cut(v, 60))}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;
  // 2 target
  const eksik = iaEksik(), tk = T2?.cols.filter(c => c.pk) || [];
  const tinfo = !old ? '' : a.terr ? `<p class="err">${esc(a.terr)}</p>` : !a.table ? '' : !T2 ? '<p class="dim">Tablo okunuyor…</p>' :
    `<p class="dim ia-tinfo">${nf(T2.cols.length)} kolon${T[a.table]?.rows != null ? ` · yaklaşık ${nf(T[a.table].rows)} kayıt` : ''} · anahtar: ${tk.length ? esc(tk.map(c => c.n).join(', ')) : 'yok'}${T2.cols.filter(c => c.seq).map(c => ` · <b>${esc(c.n)}</b> sıradan gelir (${esc(c.seq.name)}, son değer ${c.seq.last == null ? 'yok' : nf(c.seq.last)})${c.seq.behind ? ' <span class="tag update">sıra geride</span>' : ''}`).join('')}</p>`;
  const target = `<div class="seg" role="group" aria-label="Hedef"><button data-a="mode:new" class="${old ? '' : 'on'}">Yeni tablo</button><button data-a="mode:old" class="${old ? 'on' : ''}">Var olan tablo</button></div>
    <div class="ia-row">${old ? fld('Tablo', `<input data-k="table" list="ia-tables" placeholder="Tablo adı yaz ya da seç" value="${esc(a.table ? tn(a.table) : '')}"><datalist id="ia-tables">${VT().map(t => `<option value="${esc(tn(t.oid))}">`).join('')}</datalist>`) +
      (T2 ? fld('Anahtarı tabloda olan satır', sel('conflict', [['', 'Dur, hiçbir şey yazma'], ['skip', 'Atla, tablodakini koru'], ['update', 'Tablodaki kaydı güncelle']], a.conflict, 'Anahtarı tabloda olan satır'), 'Yalnız anahtar kolonu dosyadan geliyorsa geçerlidir.') : '')
      : fld('Şema', sel('schema', INF.schemas.map(x => [x.name, x.name]), a.schema, 'Şema')) + fld('Tablo adı', `<input data-k="name" value="${esc(a.name)}" maxlength="63" spellcheck="false">`) + fld('Anahtar kolonu', `<input data-k="idcol" value="${esc(a.idcol)}" maxlength="63" spellcheck="false" placeholder="yok">`, 'Kendiliğinden artan anahtar kolonu eklenir (bigint identity). Boş bırakırsan eklenmez.')}</div>
    ${eksik.length ? `<p class="warnline">${esc(INF.user)} ${old ? 'bu tabloya' : 'bu şemada'} henüz yazamıyor (eksik yetki: ${eksik.join(', ')}). <button type="button" data-a="yetki">Yetki ver…</button></p>` : ''}${a.ek ? `<p class="warnline">Tablonun tetikleyicisi <b>${esc(tn(a.ek))}</b> tablosuna da yazıyor. <button type="button" data-a="ekyetki">Ona da yetki ver…</button></p>` : ''}
    ${tinfo}${old && T2 ? `<div class="ia-row">${T2.cols.some(c => c.seq) ? chk('fix_seq', a.fix_seq, 'Geride kalan sırayı düzelt', 'Sıranın son değeri tablodaki en büyük anahtardan küçükse, eklemeden önce ona çekilir. Yoksa yeni kayıtlar var olan anahtarlarla çakışır.') : ''}${tk.length === 1 && tk[0].int && !tk[0].def && !tk[0].identity ? chk('fill_key', a.fill_key, `${esc(tk[0].n)} değerini en büyükten devam ettir`, 'Bu anahtarın sırası ya da varsayılanı yok. Seçersen tablo kilitlenir ve yeni satırlar en büyük değer + 1, + 2 … alır.') : ''}${chk('truncate', a.truncate, 'Önce tabloyu boşalt', 'Tablodaki bütün kayıtlar silinir, sonra dosya yazılır. Aynı işlemde: aktarım hata verirse silme de geri alınır.')}</div>` : ''}`;
  // 3 columns
  const tcols = T2 ? [['', '— aktarma —'], ...T2.cols.filter(c => !c.gen && !T2.geoms.some(x => x.n === c.n)).map(c => [c.n, `${c.n} · ${c.t}${c.nn && !c.def && !c.identity ? ' *' : ''}`])] : [];
  const ex = i => { const v = s.sample.map(r => r[i]).filter(x => x != null && x !== '').slice(0, 3).map(x => cut(String(x), 24)); return v.length ? esc(v.join(' · ')) : '<span class="dim">boş</span>'; };
  const nOn = a.cols.filter(c => old ? c.to : c.on).length;
  const colsHtml = old && !T2 ? '<p class="dim">Önce hedef tabloyu seç.</p>' : `<div class="scroll ia-map"><table><thead><tr>${old ? '' : '<th style="width:1%"><input type="checkbox" data-k="allcols" aria-label="Hepsini seç"' + (a.cols.every(c => c.on) ? ' checked' : '') + '></th>'}<th>Dosyadaki kolon</th><th>Örnek değerler</th><th>${old ? 'Tablodaki kolon' : 'Kolon adı'}</th>${old ? '' : '<th>Tip</th>'}</tr></thead><tbody>${a.cols.map((c, i) => `<tr class="${(old ? c.to : c.on) ? '' : 'offrow'}">${old ? '' : `<td><input type="checkbox" data-k="col.${i}.on" aria-label="${esc(c.file)} aktarılsın"${c.on ? ' checked' : ''}></td>`}<td>${esc(c.file)}</td><td class="ex">${ex(c.src)}</td><td>${old ? `<select data-k="col.${i}.to" aria-label="${esc(c.file)} hedef kolonu">${opts(tcols, c.to)}</select>` : `<input data-k="col.${i}.name" value="${esc(c.name)}" maxlength="63" spellcheck="false" aria-label="${esc(c.file)} kolon adı">`}</td>${old ? '' : `<td><select data-k="col.${i}.ty" aria-label="${esc(c.file)} tipi">${opts(IA_TYPES, c.ty)}</select></td>`}</tr>`).join('')}</tbody></table></div>
    ${old ? '<p class="dim small">* işaretli kolonlar boş olamaz ve varsayılanı yok: dosyadan gelmeleri gerekir. Eşlenmeyen kolonlar varsayılan değerini ya da sıradaki numarayı alır.</p>' : ''}
    ${s.fixed ? '' : `<div class="ia-row">${fld('Ondalık ayırıcı', sel('fmt.decimal', [[',', 'Virgül: 1.234,56'], ['.', 'Nokta: 1,234.56']], a.fmt.decimal, 'Ondalık ayırıcı'))}${fld('Tarih sırası', sel('fmt.dates', [['DMY', 'Gün.Ay.Yıl'], ['MDY', 'Ay/Gün/Yıl'], ['YMD', 'Yıl-Ay-Gün']], a.fmt.dates, 'Tarih sırası'))}${chk('fmt.trim', a.fmt.trim, 'Baştaki ve sondaki boşlukları at')}${chk('fmt.empty', a.fmt.empty, 'Boş hücre NULL olsun')}</div>`}`;
  // 4 geometry
  let geo = '';
  if (g) {
    const tg = T2?.geoms || [], tsel = tg.find(x => x.n === g.tcol), kinds = Object.entries(s.geom?.kinds || {}).map(([k, n]) => `${k} ${nf(n)}`).join(', ');
    const src = s.geom ? `<p class="ia-tinfo"><span class="dim">Dosyadaki şekiller (ilk ${nf(s.sample.length)} satır):</span> ${esc(kinds || 'yok')}${s.geom.z ? ' <span class="tag off">Z var</span>' : ''}</p>` :
      `<div class="ia-row">${fld('Geometri kaynağı', sel('g.kind', [['', 'Yok, geometri aktarma'], ['xy', 'X / Y (boylam / enlem) kolonları'], ['wkt', 'WKT / WKB metin kolonu']], g.kind, 'Geometri kaynağı'))}${g.kind === 'xy' ? fld('X · doğu · boylam', sel('g.x', colList, String(g.x), 'X kolonu')) + fld('Y · kuzey · enlem', sel('g.y', colList, String(g.y), 'Y kolonu')) + fld('Z (isteğe bağlı)', sel('g.z', colList, String(g.z), 'Z kolonu')) : g.kind === 'wkt' ? fld('WKT kolonu', sel('g.wkt', colList, String(g.wkt), 'WKT kolonu')) : ''}</div>`;
    const list = g.found || g.cand || [];
    const crs = !g.kind ? '' : `<div class="ia-crs"><div class="ia-crs-now"><span class="lblx">Dosyanın koordinat sistemi</span>${g.sure ? `<b>${g.srid ? 'EPSG:' + g.srid + ' · ' : ''}${esc(g.name || '')}</b>${g.why ? `<span class="dim">${esc(g.why)}</span>` : ''} ${iaLand(g)}` : '<b class="need">Seçilmedi</b><span class="dim">Dosyada yazmıyor: aşağıdan seç. Yanlış sistem veriyi yanlış yere koyar.</span>'}</div>
      ${g.note ? `<p class="warnline">${esc(g.note)}</p>` : ''}
      <div class="ia-row">${fld('Başka sistem ara', `<input data-k="g.q" type="search" value="${esc(g.q)}" placeholder="EPSG kodu ya da ad: 5254, TUREF, UTM 36">`)}${chk('g.flip', g.flip, 'X ve Y yer değiştir', 'Dosyada önce enlem (kuzey), sonra boylam (doğu) yazıyorsa seç.')}</div>
      ${list.length ? `<div class="ia-cands" role="radiogroup" aria-label="Koordinat sistemi">${g.found ? '' : '<p class="dim small">Türkiye\'de kullanılan sistemler ve dosyadaki ilk noktanın her birinde düştüğü yer:</p>'}${[...list].sort((x, y) => inTR(y.land) - inTR(x.land)).slice(0, 40).map(x => `<label class="cand${x.srid === g.srid ? ' on' : ''}"><input type="radio" name="ia-srid" data-k="g.pick" value="${x.srid}"${x.srid === g.srid ? ' checked' : ''}><b>EPSG:${x.srid}</b><span>${esc(x.name || '')}</span><span class="dim">${x.land ? deg(x.land) : 'dönüştürülemiyor'}</span>${x.land ? `<span class="tag ${inTR(x.land) ? 'okb' : 'off'}">${inTR(x.land) ? 'Türkiye içinde' : 'dışında'}</span>` : ''}</label>`).join('')}</div>` : g.found ? '<p class="dim">Bu adda ya da kodda sistem yok.</p>' : ''}</div>`;
    const fix = chk('g.fix', g.fix, 'Geçersiz şekilleri onar', 'ST_MakeValid ile; kendini kesen sınır gibi hatalar düzeltilir.');
    const dst = !g.kind ? '' : old ? (!T2 ? '' : tg.length ? `<div class="ia-row">${fld('Tablodaki geometri kolonu', sel('g.tcol', [['', '— aktarma —'], ...tg.map(x => [x.n, `${x.n} · ${x.type} · ${x.srid > 0 ? 'EPSG:' + x.srid : 'sistemi tanımlı değil'}`])], g.tcol, 'Geometri kolonu'))}${fix}</div>${tsel ? `<p class="dim small">${tsel.srid > 0 ? `Şekiller kolonun sistemine (EPSG:${tsel.srid}) dönüştürülür` : 'Kolonun koordinat sistemi tanımlı değil: hangi sistemle yazılacağını "Kontrol et" söyler'}${tsel.dims === 2 ? ', Z değeri atılır' : tsel.dims === 3 ? ', Z yoksa 0 yazılır' : ''}${/^MULTI/i.test(tsel.type) ? ', tekil şekiller Multi yapılır' : ''}.</p>` : ''}` : '<p class="warnline">Hedef tabloda geometri kolonu yok: şekiller aktarılmaz.</p>') :
      `<div class="ia-row">${fld('Kolon adı', `<input data-k="g.col" value="${esc(g.col)}" maxlength="63" spellcheck="false">`)}${fld('Kaydedilecek sistem', sel('g.to', [['4326', 'EPSG:4326 · WGS 84 (önerilen)'], ...(g.srid && g.srid !== 4326 ? [['src', `Dosyadaki gibi kalsın · EPSG:${g.srid}`]] : []), ['3857', 'EPSG:3857 · Web Mercator'], ['5254', 'EPSG:5254 · TUREF / TM30'], ['5255', 'EPSG:5255 · TUREF / TM33'], ['5256', 'EPSG:5256 · TUREF / TM36']], String(g.to), 'Kaydedilecek sistem'))}${fld('Boyut', sel('g.dims', [['2', '2B: Z değerini at'], ['', 'Dosyadaki gibi'], ['3', '3B: Z yoksa 0 yaz']], g.dims, 'Boyut'), 'Çoğu harita ve sorgu 2B bekler. Yükseklik gerekmiyorsa Z\'yi atmak en sorunsuzudur.')}${fld('Tekil / Multi', sel('g.multi', [['', 'Kendiliğinden'], ['yes', 'Hepsini Multi yap'], ['no', 'Olduğu gibi']], g.multi, 'Tekil ya da Multi'), 'Dosyada hem tekil hem çok parçalı şekil varsa hepsi Multi yapılır.')}</div>
       <div class="ia-row">${fix}${chk('g.index', g.index, 'Mekânsal indeks (GiST) oluştur')}</div>`;
    geo = sec(4, 'Geometri', src + crs + dst);
  } else if (s.geom && !INF.gis) geo = sec(4, 'Geometri', '<p class="warnline">Bu veritabanında PostGIS kurulu değil: şekiller aktarılamaz, yalnız öznitelikler yazılır.</p>');
  // check and run
  const c = a.chk, no = iaReady();
  let rep = '';
  if (c) {
    const cg = c.geom, bx = cg?.box, inside = bx && bx[0] >= TRBOX[0] && bx[1] >= TRBOX[1] && bx[2] <= TRBOX[2] && bx[3] <= TRBOX[3];
    rep = `<section id="ia-report" class="card pad"><div class="verdict ${c.errors.length ? 'delete' : c.warns.length ? 'update' : 'okb'}">${c.errors.length ? 'Aktarılamaz' : 'Aktarıma hazır'}<small>${esc(c.table)} · ${nf(c.rows)} satır${c.errors.length ? ` · ${c.errors.length} sorun düzeltilmeli` : c.warns.length ? ` · ${c.warns.length} uyarı` : ' · sorun bulunmadı'}</small></div>
      ${c.errors.map(x => `<p class="errline">${esc(x)}</p>`).join('')}${c.warns.map(x => `<p class="warnline">${esc(x)}</p>`).join('')}
      ${cg ? `<h3>Geometri</h3><p>${nf(cg.n)} şekil${cg.none ? `, ${nf(cg.none)} satırda yok` : ''} · ${esc(Object.entries(cg.kinds || {}).map(([k, n]) => `${k} ${nf(n)}`).join(', '))}${cg.type ? ` → <b>${esc(cg.type)}${cg.to ? ', EPSG:' + cg.to : ''}</b>` : ''}${cg.z ? ` · ${nf(cg.z)} şekilde Z var` : ''}</p>${bx ? `<p>Kapsadığı alan: ${deg([bx[0], bx[1]])} — ${deg([bx[2], bx[3]])} <span class="tag ${inside ? 'okb' : 'update'}">${inside ? 'Türkiye içinde' : 'Türkiye sınırları dışına taşıyor'}</span></p>` : ''}` : ''}
      ${c.key?.seqs?.length ? `<h3>Anahtar ve sıra</h3>${c.key.seqs.map(k => `<p><b>${esc(k.col)}</b>: ${k.from_file ? 'değerler dosyadan gelir; aktarımdan sonra sıra en büyük değere çekilir' : `sıradan gelir (${esc(k.name)}), son değer ${k.last == null ? 'yok' : nf(k.last)}${k.max != null ? `, tablodaki en büyük ${nf(k.max)}` : ''}`}${k.behind ? ` <span class="tag update">geride${a.fix_seq ? ', düzeltilecek' : ''}</span>` : ' <span class="tag okb">uygun</span>'}</p>`).join('')}` : ''}${c.key?.fill ? `<p><b>${esc(c.key.fill)}</b> en büyük değerden devam ettirilecek.</p>` : ''}
      ${c.cols?.length ? `<h3>Kolonlar</h3><div class="scroll"><table><thead><tr><th>Kolon</th><th class="num">Boş</th><th class="num">Tipe uymayan</th><th>Uymayan örnekler (satır: değer)</th></tr></thead><tbody>${c.cols.map(x => `<tr><td>${esc(x.name)}</td><td class="num">${nf(x.nulls)}</td><td class="num">${x.bad ? `<span class="tag delete">${nf(x.bad)}</span>` : '0'}</td><td>${(x.sample || []).map(([n, v]) => `${nf(n)}: ${esc(cut(String(v), 40))}`).join(' · ')}</td></tr>`).join('')}</tbody></table></div>` : ''}</section>`;
  }
  m.innerHTML = sec(1, 'Dosya', file) + sec(2, 'Hedef', target) + sec(3, 'Kolonlar', colsHtml, `${nf(nOn)} / ${nf(a.cols.length)} kolon aktarılacak`) + geo + rep +
    `<div id="ia-bar" class="card"><button id="ia-check" data-a="check"${a.work ? ' disabled' : ''}>Kontrol et</button><button class="go" id="ia-run" data-a="run"${c && !c.errors.length && !a.work ? '' : ' disabled'}>Aktar</button><span id="ia-work" class="${a.work ? 'working' : 'dim'}" role="status">${esc(a.work || (c ? (c.errors.length ? 'Sorunları düzeltip yeniden kontrol et.' : 'Kontrol tamam. "Aktar" veritabanına yazar.') : no || 'Önce "Kontrol et": veritabanına hiçbir şey yazmadan dener.'))}</span></div>`;
  if (at) m.querySelector(`[data-k="${CSS.escape(at)}"]`)?.focus();
}
function iaAct(k) {
  const a = ia;
  if (k === 'check') return iaCheck();
  if (k === 'run') return iaRun();
  if (k === 'yetki') return iaYetki();
  if (k === 'ekyetki') return iaYetki(a.ek);
  if (k === 'new') { iaDrop(a); ia = newIa(); return aktarDraw(); }
  if (k === 'open') { sel = a.res.oid; return show('imp'); }
  if (k === 'cat') { const t = T[a.res.oid]; if (t) catalog = {schema: t.schema, query: t.name, page: 0}; return show('dict'); }
  if (k.startsWith('mode:')) { a.mode = k.slice(5); a.chk = null; aktarDraw(); if (a.mode === 'old' && a.table && !a.tgt) iaTarget(a.table); }
}
function iaSet(k, v) {
  const a = ia, g = a.g, p = k.split('.'); a.chk = null;
  if (p[0] === 'opt') { const o = {...a.opts, [p[1]]: v}; delete o.sheets; return iaOpen(a.files, o, a); }
  if (k === 'table') {
    const name = v.trim(), t = VT().find(t => tn(t.oid) === name) || VT().find(t => tn(t.oid).toLowerCase() === name.toLowerCase());
    if (t) return iaTarget(t.oid);
    a.table = 0; a.tgt = null; if (name) msg('Bu adda tablo yok. Listeden seç.', 1); return aktarDraw();
  }
  if (k === 'allcols') { for (const c of a.cols) c.on = v; return aktarDraw(); }
  if (p[0] === 'col') { const c = a.cols[+p[1]]; c[p[2]] = v; if (p[2] === 'to' && v) for (const x of a.cols) if (x !== c && x.to === v) x.to = ''; return aktarDraw(); }
  if (p[0] === 'fmt') { a.fmt[p[1]] = v; if (p[1] === 'decimal' && g?.kind === 'xy') iaSrs(); return aktarDraw(); }
  if (p[0] === 'g') {
    const f = p[1];
    if (f === 'pick') { const x = (g.found || g.cand || []).find(x => x.srid === +v); if (x) Object.assign(g, {srid: x.srid, prj: '', name: x.name || '', land: x.land || null, sure: true, manual: true, why: 'Sen seçtin'}); return aktarDraw(); }
    if (f === 'q') { g.q = v; g.found = null; if (!v.trim()) return aktarDraw(); return api('imp/srs', {q: v.trim(), pts: g.pts || []}).then(r => { if (ia === a) { g.found = r.list; aktarDraw(); } }, e => msg(e.message, 1)); }
    if (['x', 'y', 'z', 'wkt'].includes(f)) { g[f] = +v; iaGeomCols(); iaSrs(); return aktarDraw(); }
    if (f === 'kind') { const was = v === 'xy' ? guessXY(a.src, a.fmt.decimal) : v === 'wkt' ? guessWkt(a.src) : null; if (was && !g[v === 'xy' ? 'x' : 'wkt']) { Object.assign(g, was); g.fileSrid = was.srid || 0; } g.kind = v; g.manual = false; iaGeomCols(); iaSrs(); return aktarDraw(); }
    g[f] = v; if (f === 'flip') iaSrs(); return aktarDraw();
  }
  a[k] = v; aktarDraw();
}
