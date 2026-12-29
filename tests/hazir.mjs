// Waits until the page of the app can be used: its address is in the list of WebView2 before its scripts have run.
// node hazir.mjs <DevTools port>; says how long the page took by its own clock, counted from its first address.
const url = `http://127.0.0.1:${process.argv[2]}/json`, bas = Date.now(), bekle = ms => new Promise(r => setTimeout(r, ms));
async function sor(ws) { // true when the scripts are there and the first screen is drawn
  const s = new WebSocket(ws);
  try {
    await new Promise((r, j) => { s.onopen = r; s.onerror = j; });
    let sure; const cevap = new Promise(r => { s.onmessage = m => r(JSON.parse(m.data)); s.onclose = () => r({}); sure = setTimeout(() => r({}), 3000); });
    s.send(JSON.stringify({ id: 1, method: 'Runtime.evaluate', params: { returnByValue: true, expression: `document.readyState==='complete'&&typeof api==='function'&&!!document.querySelector('#login form')&&Math.round(performance.timeOrigin)` } }));
    const c = await cevap; clearTimeout(sure); return c.result?.result?.value;
  } catch { return false; } finally { s.close(); }
}
process.exitCode = 1; // never process.exit(): node may crash when a socket is just closing
while (process.exitCode && Date.now() - bas < 75000) {
  try {
    const t = (await (await fetch(url)).json()).find(x => x.type === 'page' && x.url.startsWith('http://app.localhost'));
    const o = t && await sor(t.webSocketDebuggerUrl);
    if (o) { console.log(`Sayfa hazır: ${((Date.now() - bas) / 1000).toFixed(1)} sn (yüklenmeye ${((o - bas) / 1000).toFixed(1)}. sn'de başladı)`); process.exitCode = 0; break; }
  } catch { /* the port is not open yet */ }
  await bekle(200);
}
