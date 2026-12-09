import fs from 'fs';
const t = (await (await fetch('http://127.0.0.1:9333/json')).json()).find(x => x.type === 'page');
const s = new WebSocket(t.webSocketDebuggerUrl); await new Promise(r => s.onopen = r);
let n = 0; const p = {}, errs = [];
s.onmessage = m => { const d = JSON.parse(m.data); if (d.id) p[d.id](d.result ?? d.error); else if (d.method === 'Runtime.exceptionThrown') errs.push(d.params.exceptionDetails.exception?.description); else if (d.method === 'Log.entryAdded') errs.push(d.params.entry.text.slice(0, 200)); };
const c = (method, params = {}) => new Promise(r => { p[++n] = r; s.send(JSON.stringify({ id: n, method, params })); });
const js = async e => { const r = await c('Runtime.evaluate', { expression: `(async()=>{const ww=ms=>new Promise(r=>setTimeout(r,ms));${e}})()`, awaitPromise: true, returnByValue: true }); if (r.exceptionDetails) console.log('EXC', r.exceptionDetails.exception.description); return r.result?.value; };
await c('Runtime.enable'); await c('Log.enable');
const size = (w, h) => c('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: false });
const shot = async name => { fs.writeFileSync(`s_${name}.png`, Buffer.from((await c('Page.captureScreenshot', { format: 'png' })).data, 'base64')); };
await size(1360, 800);
const db = process.argv[2] || 'demo', only = process.argv[3]?.split(',');
const steps = {
  login: `await ww(300)`,
  loginerr: `const f=$('#login form');f.host.value='127.0.0.1';f.port.value=1;f.requestSubmit();await ww(2500)`,
  er: `tok=(await api('connect',{host:'127.0.0.1',port:55432,user:'demo',password:'',db:'${db}',ssl:'prefer'})).token;await load();await ww(500)`,
  ersel: `pick(S.tables.find(t=>t.name==='customers')?.oid||hub());await ww(300)`,
  ernear: `$('#eh [data-h="1"]').click();await ww(300);$('#ob').click()`,
  imp: `$('#menu').hidden=true;show('imp');await ww(800);$$('#grid tr[data-i]').slice(0,2).forEach(x=>x.click())`,
  impf: `$('#ic').click();await ww(200)`,
  impres: `$('#ig').click();await ww(1200);$('.tree details').open=true`,
  impsql: `$('#sc').click();await ww(900);$('#main').scrollTop=9999`,
  dict: `show('dict');await ww(200)`,
  dictall: `pick(0);await ww(200)`,
  risk: `show('risk');await ww(200)`,
  find: `show('find');$('#fq').value='a';$('#ff').requestSubmit();for(let i=0;i<120&&fd.on;i++)await ww(200)`,
  cmp: `show('cmp');$('#cg').click();await ww(1500)`,
  live: `show('live');await ww(1200)`,
  ...Object.fromEntries(['yapi', 'perf', 'bakim', 'guv', 'gis', 'ayar'].map(g => ['rep_' + g, `rg='${g}';show('rep');await ww(1200);$('#doc details')?.setAttribute('open','')${g === 'ayar' ? `;$('#tf').requestSubmit();await ww(600)` : ''}`])),
};
for (const [k, v] of Object.entries(steps)) { await js(v); if (!only || only.includes(k)) await shot(k); }
for (const [k, e] of [['imp', `sel=S.tables.find(t=>t.name==='customers').oid;im=newIm();show('imp');await ww(800);$('#grid tr[data-i]').click();$('#ig').click();await ww(1200)`], ['er', `show('er');await ww(300)`], ['rep', `rg='yapi';show('rep');await ww(900)`]]) if (db === 'demo') fs.writeFileSync(`p_${k}.pdf`, Buffer.from(await js(e + `;const b=await api('pdf',{html:report()},1);return await new Promise(r=>{const f=new FileReader;f.onload=()=>r(f.result.split(',')[1]);f.readAsDataURL(b)})`), 'base64'));
await size(1000, 700); await js(`er.hops=1;sel=hub();show('er');await ww(300)`); await shot('narrow');
fs.writeFileSync('r.html', await js(`show('dict');return report()`));
console.log('wide?', await js(`return [document.documentElement.scrollWidth,innerWidth]`), [...new Set(errs)]); process.exit();
