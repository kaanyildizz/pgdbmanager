// The administrator password is collected by the native setup dialog.
const OKUYAN = 'dbmanager_user';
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
// First setup for a server and database: reader account. Gives back the reader's new password for the login form.
async function kurulumBox(yer) {
  if (!yer.host || !yer.port || !yer.db) { msg('Önce sunucu, port ve veritabanı adını yaz.', 1); return null; }
  let okuyan = '';
  const alan = (n, ad) => `<label class="fld"><span><b>${ad}</b> parolası</span><input name="${n}" type="password" minlength="12" autocomplete="off" spellcheck="false"></label>`;
  const r = await yoneticiBox({title: 'İlk kurulum', ok: 'Okuma yetkilerini ayarla',
    html: `<p><b>${esc(yer.db)}</b> · ${esc(yer.host)}:${esc(yer.port)}</p><p>İlk kurulum <b>${OKUYAN}</b> hesabına bu sunucudaki veritabanlarını okuma yetkisi verir.</p>`,
    extra: `${alan('okuyan', OKUYAN)}
      <p class="dim small">En az 12 karakter. Kullanıcı zaten varsa boş bırakılan parola değişmez. <button type="button" class="txt" data-uret>Güçlü parola üret</button></p><p class="warnline" data-not hidden>Parolayı şimdi güvenli bir yere not et; bir daha gösterilmez.</p>`,
    ready: f => f.querySelector('[data-uret]').onclick = () => { f.okuyan.type = 'text'; f.okuyan.value = parolaUret(); f.querySelector('[data-not]').hidden = false; f.okuyan.select(); },
    call: (yonetici, f) => { okuyan = f.okuyan.value; return api('yetki/kur', {host: yer.host, port: +yer.port, db: yer.db, ssl: yer.ssl || 'prefer', yonetici, okuyan}); }});
  if (!r) return null;
  await bilgiBox('Kurulum tamam', `<ul>${r.yapilan.map(x => `<li>${esc(x)}.</li>`).join('')}</ul>${r.uyari.map(x => `<p class="warnline">${esc(x)}</p>`).join('')}<p>Yönetici bağlantısı kapatıldı, parolası saklanmadı.</p>`);
  return {okuyan};
}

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
