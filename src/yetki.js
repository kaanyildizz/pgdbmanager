/* ---- Users and rights ----
   The app never works as "postgres". An admin's login is needed for exactly two things: first setup, and the
   write right on a table. The program asks for it in a window of its own (sor.rs); this page never sees it. */
const OKUYAN = 'dbmanager_user', YAZAN = 'dbmanager_aktarim';
// the certificate to accept, when the program refused the server because it looks different than before
const yeniIz = m => /TLS sertifikası değişmiş/.test(m) ? m.match(/[0-9a-f]{64}/)[0] : /şimdi şifresiz yanıt/.test(m) ? '-' : '';
const IZ_KABUL = 'Değişiklik bilinçli, kabul et';

// Says what an admin's login is needed for. call(yonetici, form) does the work; resolves to its answer or null.
function yoneticiBox({title, html, extra = '', ok, call, ready}) {
  return new Promise(done => {
    const d = document.createElement('dialog'); d.className = 'dlg genis'; let out = null, kabul = '';
    d.innerHTML = `<form><h2>${esc(title)}</h2><div class="dlg-body">${html}
      ${extra}<p class="dim small">Düğmeye basınca yönetici adı ve parolası (örneğin postgres) ayrı bir pencerede sorulur. Yalnız bu işlem için kullanılır ve saklanmaz: diske ve günlüğe yazılmaz, sunucuya açık gönderilmez.</p>
      <label class="ck" id="tlssiz" hidden><input type="checkbox" name="tlssiz">Şifresiz bağlantıyla bu kez devam et</label><p class="err" role="alert" hidden></p></div>
      <div class="filter-actions"><button type="button" data-v>Vazgeç</button><button class="go">${esc(ok)}</button></div></form>`;
    document.body.append(d);
    const f = d.querySelector('form'), go = d.querySelector('.go'), er = d.querySelector('.err');
    ready?.(f); d.querySelector('[data-v]').onclick = () => d.close();
    f.onsubmit = async e => {
      e.preventDefault(); if (go.disabled) return; go.disabled = true; er.hidden = true; const t = go.textContent; go.textContent = 'Çalışıyor…';
      try { const r = await call({tlssiz: f.tlssiz.checked, kabul}, f); if (r.vazgecti) go.textContent = t; else { out = r; d.close(); } }
      catch (x) {
        er.textContent = x.message; er.hidden = false; go.textContent = t;
        if (/TLS kapalı/.test(x.message)) d.querySelector('#tlssiz').hidden = false;
        const iz = yeniIz(x.message); if (iz) { kabul = iz; go.textContent = IZ_KABUL; }
      } finally { go.disabled = false; }
    };
    d.onclose = () => { f.reset(); d.remove(); done(out); };
    d.showModal(); (f.okuyan || go).focus();
  });
}
const bilgiBox = (title, html) => new Promise(done => {
  const d = document.createElement('dialog'); d.className = 'dlg';
  d.innerHTML = `<h2>${esc(title)}</h2><div class="dlg-body">${html}</div><div class="filter-actions"><button type="button" class="go">Tamam</button></div>`;
  document.body.append(d); d.querySelector('.go').onclick = () => d.close(); d.onclose = () => { d.remove(); done(); }; d.showModal();
});

// 24 letters and digits without the ones that look alike
function parolaUret() {
  const h = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789', o = [];
  while (o.length < 24) for (const x of crypto.getRandomValues(new Uint8Array(32))) if (x < h.length * 4 && o.length < 24) o.push(h[x % h.length]);
  return o.join('');
}
// First setup for a server and database: two limited users. Gives back the reader's new password for the login form.
async function kurulumBox(yer) {
  if (!yer.host || !yer.port || !yer.db) { msg('Önce sunucu, port ve veritabanı adını yaz.', 1); return null; }
  let okuyan = '';
  const alan = (n, ad) => `<label class="fld"><span><b>${ad}</b> parolası</span><input name="${n}" type="password" minlength="12" autocomplete="off" spellcheck="false"></label>`;
  const r = await yoneticiBox({title: 'İlk kurulum', ok: 'Kullanıcıları oluştur',
    html: `<p><b>${esc(yer.db)}</b> · ${esc(yer.host)}:${esc(yer.port)}</p><p>Uygulama <b>postgres</b> ile çalışmaz. Yönetici olarak bir kez girilir, iki kısıtlı kullanıcı oluşturulur ve o bağlantı kapatılır: <b>${OKUYAN}</b> bu sunucudaki <b>bütün veritabanlarını</b> okur ama hiçbirine yazamaz, <b>${YAZAN}</b> yalnız senin seçtiğin tabloya yazar.</p>`,
    extra: `<div class="two">${alan('okuyan', OKUYAN)}${alan('yazan', YAZAN)}</div>
      <p class="dim small">En az 12 karakter. Kullanıcı zaten varsa boş bırakılan parola değişmez. <button type="button" class="txt" data-uret>Güçlü parola üret</button></p><p class="warnline" data-not hidden>Parolaları şimdi güvenli bir yere not et; bir daha gösterilmez.</p>`,
    ready: f => f.querySelector('[data-uret]').onclick = () => { for (const k of ['okuyan', 'yazan']) { f[k].type = 'text'; f[k].value = parolaUret(); } f.querySelector('[data-not]').hidden = false; f.okuyan.select(); },
    call: (yonetici, f) => { okuyan = f.okuyan.value; return api('yetki/kur', {host: yer.host, port: +yer.port, db: yer.db, ssl: yer.ssl || 'prefer', yonetici, okuyan, yazan: f.yazan.value}); }});
  if (!r) return null;
  await bilgiBox('Kurulum tamam', `<ul>${r.yapilan.map(x => `<li>${esc(x)}.</li>`).join('')}</ul>${r.uyari.map(x => `<p class="warnline">${esc(x)}</p>`).join('')}<p>Yönetici bağlantısı kapatıldı, parolası saklanmadı.</p>`);
  return {okuyan};
}
// The right to write: on one table, or to make a new table in one schema. Nothing wider.
function yetkiBox({table = 0, schema = '', update = false, truncate = false}) {
  const ad = table ? tn(table) : schema, baska = (INF?.yaz || []).filter(x => !table || x !== INF.target?.name);
  const ne = table ? ['kayıt ekleme ve okuma', update && 'güncelleme', truncate && 'boşaltma', 'anahtar sırasını kullanma', 'bağlı olduğu tabloların yalnız anahtar kolonlarını okuma'].filter(Boolean) : ['yeni tablo oluşturma'];
  return yoneticiBox({title: 'Yazma yetkisi ver', ok: 'Yetki ver',
    html: `<p><b>${YAZAN}</b> kullanıcısına yalnız <b>${esc(ad)}</b> ${table ? 'tablosu' : 'şeması'} için verilecek: ${ne.join(', ')}.</p>`,
    extra: baska.length ? `<label class="ck"><input type="checkbox" name="geri">Daha önce verilen yetkileri geri al: ${esc(baska.slice(0, 5).join(', '))}${baska.length > 5 ? ` ve ${baska.length - 5} tablo daha` : ''}</label>` : '',
    call: (yonetici, f) => api('yetki/ver', {yonetici, table, schema, update, truncate, geri: !!f.geri?.checked})});
}
