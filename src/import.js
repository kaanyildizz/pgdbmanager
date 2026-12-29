/* ---- Veri aktarımı: file readers ----
   Every reader gives the same thing: column names, a sample, and rows() that yields batches.
   A row is [geometry or null, cell, cell, ...]; cells are text or null. Geometry is hex EWKB.
   The file never leaves this computer except as rows sent to the database being loaded. */
const IMP_BATCH = 4000, IMP_BYTES = 3 << 20, IMP_SAMPLE = 500;
const HEX = Array.from({length: 256}, (_, i) => i.toString(16).padStart(2, '0'));
const hex = u8 => { let s = ''; for (let i = 0; i < u8.length; i++) s += HEX[u8[i]]; return s; };
const ext = n => (/\.([^.\\/]+)$/.exec(n)?.[1] || '').toLowerCase();
const baseName = n => n.replace(/^.*[\\/]/, '').replace(/\.[^.]+$/, '');

/* -- zip: stored and deflate entries, no zip64 -- */
async function unzip(file) {
  const tailStart = Math.max(0, file.size - 66000), tail = new DataView(await file.slice(tailStart).arrayBuffer());
  let e = -1;
  for (let i = tail.byteLength - 22; i >= 0; i--) if (tail.getUint32(i, true) === 0x06054b50) { e = i; break; }
  if (e < 0) throw Error('Zip dosyası okunamadı.');
  const n = tail.getUint16(e + 10, true), size = tail.getUint32(e + 12, true), off = tail.getUint32(e + 16, true);
  if (off === 0xffffffff || n === 0xffff) throw Error('4 GB üstü (zip64) arşivler desteklenmiyor. Dosyaları klasöre açıp seç.');
  const cd = new DataView(await file.slice(off, off + size).arrayBuffer()), out = new Map();
  for (let p = 0, i = 0; i < n && p + 46 <= cd.byteLength; i++) {
    if (cd.getUint32(p, true) !== 0x02014b50) break;
    const flags = cd.getUint16(p + 8, true), method = cd.getUint16(p + 10, true), csize = cd.getUint32(p + 20, true), usize = cd.getUint32(p + 24, true);
    const nl = cd.getUint16(p + 28, true), xl = cd.getUint16(p + 30, true), cl = cd.getUint16(p + 32, true), local = cd.getUint32(p + 42, true);
    const name = new TextDecoder(flags & 0x800 ? 'utf-8' : 'windows-1254').decode(new Uint8Array(cd.buffer, p + 46, nl));
    // sizes too big for these fields stand in an extra one (zip64)
    if (csize === 0xffffffff || usize === 0xffffffff || local === 0xffffffff) throw Error('4 GB üstü (zip64) arşivler desteklenmiyor. Dosyaları klasöre açıp seç.');
    p += 46 + nl + xl + cl;
    if (name.endsWith('/')) continue;
    out.set(name, {name, size: usize, async blob() {
      if (flags & 1) throw Error('Parolalı zip okunamaz.');
      const h = new DataView(await file.slice(local, local + 30).arrayBuffer());
      const start = local + 30 + h.getUint16(26, true) + h.getUint16(28, true), raw = file.slice(start, start + csize);
      if (method === 0) return raw;
      if (method !== 8) throw Error('Zip sıkıştırma yöntemi desteklenmiyor.');
      let left = usize;// a file that grows past the size it states is not an honest one
      const olc = new TransformStream({transform(b, c) { if ((left -= b.length) < 0) c.error(Error('boy')); else c.enqueue(b); }});
      try { return await new Response(raw.stream().pipeThrough(new DecompressionStream('deflate-raw')).pipeThrough(olc)).blob(); }
      catch { throw Error(left < 0 ? 'Zip dosyası bozuk: içindeki dosya yazdığı boydan büyük.' : 'Zip dosyası bozuk: içindeki dosya açılamadı.'); }
    }});
  }
  return out;
}

/* -- text encoding -- */
const ENCODINGS = [['utf-8', 'UTF-8'], ['windows-1254', 'Türkçe (Windows-1254)'], ['windows-1252', 'Batı Avrupa (Windows-1252)'], ['utf-16le', 'UTF-16'], ['windows-1250', 'Orta Avrupa (1250)'], ['windows-1251', 'Kiril (1251)'], ['windows-1253', 'Yunanca (1253)'], ['windows-1256', 'Arapça (1256)']];
function guessEncoding(u8) {
  if (u8[0] === 0xef && u8[1] === 0xbb && u8[2] === 0xbf) return 'utf-8';
  if (u8[0] === 0xff && u8[1] === 0xfe) return 'utf-16le';
  if (u8[0] === 0xfe && u8[1] === 0xff) return 'utf-16be';
  // a multi-byte letter may be cut at the end of the sample
  let end = u8.length; for (let k = 0; k < 4 && end > 0 && u8[end - 1] > 127; k++) end--;
  try { new TextDecoder('utf-8', {fatal: true}).decode(u8.subarray(0, end)); return 'utf-8'; } catch { return 'windows-1254'; }
}
function cpgEncoding(t) {
  const s = (t || '').trim().toUpperCase();
  if (!s) return '';
  if (/UTF-?8|65001/.test(s)) return 'utf-8';
  if (/1254|8859-?9|LATIN5|TURK/.test(s)) return 'windows-1254';
  if (/1252|8859-?1$|8859-?15|LATIN1|ANSI$/.test(s)) return 'windows-1252';
  const m = /125[0-8]/.exec(s); return m ? 'windows-' + m[0] : '';
}

/* -- delimited text -- */
// feed(text, last) -> finished rows. A quote opens a field only at its start; "" inside is one quote.
function csvReader(delim) {
  let f = '', row = [], q = false, started = false, cr = false, carry = ''; const rows = [];
  return (s, last) => {
    s = carry + s; carry = ''; let i = 0; const n = s.length;
    while (i < n) {
      if (q) {
        const j = s.indexOf('"', i);
        if (j < 0) { f += s.slice(i); break; }
        f += s.slice(i, j);
        if (j + 1 >= n && !last) { carry = '"'; break; }
        if (s[j + 1] === '"') { f += '"'; i = j + 2; } else { q = false; i = j + 1; }
        continue;
      }
      const c = s[i];
      if (cr) { cr = false; if (c === '\n') { i++; continue; } }
      if (c === '"' && !started) { q = started = true; i++; continue; }
      if (c === delim) { row.push(f); f = ''; started = false; i++; continue; }
      if (c === '\n' || c === '\r') { row.push(f); f = ''; started = false; rows.push(row); row = []; cr = c === '\r'; i++; continue; }
      let j = i + 1; while (j < n) { const d = s[j]; if (d === delim || d === '\n' || d === '\r') break; j++; }
      f += s.slice(i, j); started = true; i = j;
    }
    if (last && (f !== '' || row.length || q)) { row.push(f); rows.push(row); f = ''; row = []; }
    return rows.splice(0).filter(r => r.length > 1 || r[0] !== '');
  };
}
const DELIMS = [[';', 'Noktalı virgül ;'], [',', 'Virgül ,'], ['\t', 'Sekme'], ['|', 'Dikey çizgi |']];
function guessDelim(text) {
  let best = ';', score = 0;
  for (const [d] of DELIMS) {
    const rows = csvReader(d)(text, true).slice(0, 30); if (rows.length < 1) continue;
    const by = {}; for (const r of rows) by[r.length] = (by[r.length] || 0) + 1;
    const [w, c] = Object.entries(by).sort((a, b) => b[1] - a[1])[0]; const s = +w > 1 ? c * +w : 0;
    if (s > score) { score = s; best = d; }
  }
  return best;
}
const NUMISH = /^[+-]?[\d.,]+([eE][+-]?\d+)?$/;
async function csvSource(file, o = {}) {
  const head = new Uint8Array(await file.slice(0, 1 << 18).arrayBuffer());
  const enc = o.enc || guessEncoding(head), dec = () => new TextDecoder(enc);
  let text = dec().decode(head); if (file.size > head.length) text = text.slice(0, text.lastIndexOf('\n') + 1) || text;
  const delim = o.delim || guessDelim(text), first = csvReader(delim)(text, true);
  if (!first.length) throw Error('Dosya boş.');
  const width = Math.max(...first.slice(0, 50).map(r => r.length));
  const h = first[0], header = o.header ?? (h.length === width && h.every(c => c.trim() && !NUMISH.test(c.trim())) && new Set(h.map(c => c.trim().toLowerCase())).size === h.length);
  const names = Array.from({length: width}, (_, i) => (header ? (h[i] || '').trim().replace(/^\ufeff/, '') : '') || `kolon_${i + 1}`);
  const fit = r => { const v = [null]; for (let i = 0; i < width; i++) v.push(r[i] ?? null); return v; };
  return {
    kind: 'csv', label: 'Ayrılmış metin', name: file.name, size: file.size, cols: names.map(n => ({name: n})),
    opts: {enc, delim, header}, sample: first.slice(header ? 1 : 0, IMP_SAMPLE + 1).map(fit), geom: null,
    async *rows(progress) {
      const read = csvReader(delim), d = dec(), r = file.stream().getReader(); let done = 0, skip = header;
      for (;;) {
        const x = await r.read(), rows = read(x.done ? d.decode() : d.decode(x.value, {stream: true}), x.done);
        if (!x.done) done += x.value.length;
        if (skip && rows.length) { rows.shift(); skip = false; }
        if (rows.length) { progress?.(done / file.size); yield rows.map(fit); }
        if (x.done) break;
      }
    }
  };
}

/* -- Excel (.xlsx) -- */
const xmlDoc = async blob => new DOMParser().parseFromString(await blob.text(), 'application/xml');
const colIndex = ref => { let n = 0; for (let i = 0; i < ref.length; i++) { const c = ref.charCodeAt(i); if (c < 65 || c > 90) break; n = n * 26 + c - 64; } return n - 1; };
const p2 = n => String(n).padStart(2, '0');
function excelDate(v, d1904) {
  const ms = Math.round((v - (d1904 ? 24107 : 25569)) * 86400000), d = new Date(ms); if (isNaN(d)) return String(v);
  const day = `${d.getUTCFullYear()}-${p2(d.getUTCMonth() + 1)}-${p2(d.getUTCDate())}`, t = ms % 86400000;
  return t ? `${day} ${p2(d.getUTCHours())}:${p2(d.getUTCMinutes())}:${p2(d.getUTCSeconds())}` : day;
}
async function xlsxSource(file, o = {}) {
  const z = await unzip(file), get = async n => { const e = z.get(n); return e ? xmlDoc(await e.blob()) : null; };
  const wb = await get('xl/workbook.xml'), rels = await get('xl/_rels/workbook.xml.rels');
  if (!wb || !rels) throw Error('Bu dosya bir Excel (.xlsx) çalışma kitabı değil. Eski .xls dosyasını Excel\'de .xlsx olarak kaydet.');
  const target = Object.fromEntries([...rels.getElementsByTagName('Relationship')].map(r => [r.getAttribute('Id'), r.getAttribute('Target')]));
  const sheets = [...wb.getElementsByTagName('sheet')].map(s => ({name: s.getAttribute('name'), path: 'xl/' + (target[s.getAttribute('r:id')] || '').replace(/^\/?xl\//, '').replace(/^\//, '')}));
  if (!sheets.length) throw Error('Çalışma kitabında sayfa yok.');
  const sheet = sheets.find(s => s.name === o.sheet) || sheets[0], d1904 = wb.getElementsByTagName('workbookPr')[0]?.getAttribute('date1904') === '1';
  const sst = await get('xl/sharedStrings.xml'), strings = sst ? [...sst.getElementsByTagName('si')].map(si => [...si.getElementsByTagName('t')].filter(t => t.parentNode.nodeName !== 'rPh').map(t => t.textContent).join('')) : [];
  // which cell styles are dates
  const st = await get('xl/styles.xml'), isDate = [];
  if (st) {
    const custom = Object.fromEntries([...st.getElementsByTagName('numFmt')].map(f => [f.getAttribute('numFmtId'), f.getAttribute('formatCode')]));
    const xfs = st.getElementsByTagName('cellXfs')[0];
    for (const xf of xfs ? xfs.getElementsByTagName('xf') : []) {
      const id = +xf.getAttribute('numFmtId'), code = custom[id];
      isDate.push(code ? /[dmyhs]/i.test(code.replace(/"[^"]*"|\[[^\]]*\]|\\./g, '')) && !/^general$/i.test(code) : (id >= 14 && id <= 22) || (id >= 27 && id <= 36) || (id >= 45 && id <= 47) || (id >= 50 && id <= 58));
    }
  }
  const doc = await get(sheet.path); if (!doc) throw Error('Sayfa okunamadı.');
  const grid = []; let width = 0;
  for (const r of doc.getElementsByTagName('row')) {
    const row = [];
    for (const c of r.getElementsByTagName('c')) {
      const i = colIndex(c.getAttribute('r') || ''), t = c.getAttribute('t'), v = c.getElementsByTagName('v')[0]?.textContent;
      let val = null;
      if (t === 's') val = strings[+v] ?? null;
      else if (t === 'inlineStr') val = [...c.getElementsByTagName('t')].map(x => x.textContent).join('');
      else if (t === 'b') val = v === '1' ? 'true' : 'false';
      else if (t === 'e') val = null;
      else if (v != null && v !== '') val = t !== 'str' && t !== 'd' && isDate[+c.getAttribute('s')] && isFinite(+v) ? excelDate(+v, d1904) : v;
      if (i >= 1000 && val != null && val !== '') throw Error('Sayfada 1000 kolondan fazlası var.');// before the width grows: a far cell address alone would fill the memory
      if (i >= 0 && val != null && val !== '') { row[i] = val; width = Math.max(width, i + 1); }
    }
    if (row.length) grid.push(row);
  }
  if (!grid.length) throw Error('Sayfa boş.');
  const h = grid[0], header = o.header ?? (h.filter(c => c != null).length === width && h.every(c => !NUMISH.test(String(c).trim())));
  const names = Array.from({length: width}, (_, i) => (header ? String(h[i] ?? '').trim() : '') || `kolon_${i + 1}`);
  const fit = r => { const v = [null]; for (let i = 0; i < width; i++) v.push(r[i] ?? null); return v; }, body = grid.slice(header ? 1 : 0);
  return {
    kind: 'xlsx', label: 'Excel', name: file.name, size: file.size, cols: names.map(n => ({name: n})), total: body.length,
    opts: {sheet: sheet.name, sheets: sheets.map(s => s.name), header}, sample: body.slice(0, IMP_SAMPLE).map(fit), geom: null, fixed: {decimal: '.', dates: 'YMD'},
    async *rows(progress) { for (let i = 0; i < body.length; i += IMP_BATCH) { progress?.(i / body.length); yield body.slice(i, i + IMP_BATCH).map(fit); } }
  };
}

/* -- EWKB writer (little endian). Z is kept; M is dropped. -- */
class Wkb {
  constructor() { this.b = new Uint8Array(256); this.v = new DataView(this.b.buffer); this.n = 0; }
  need(k) { if (this.n + k > this.b.length) { const b = new Uint8Array(Math.max(this.b.length * 2, this.n + k)); b.set(this.b); this.b = b; this.v = new DataView(b.buffer); } }
  head(type, z) { this.need(5); this.b[this.n] = 1; this.v.setUint32(this.n + 1, z ? (type | 0x80000000) >>> 0 : type, true); this.n += 5; }
  u32(x) { this.need(4); this.v.setUint32(this.n, x, true); this.n += 4; }
  f64(x) { this.need(8); this.v.setFloat64(this.n, x, true); this.n += 8; }
  hex() { return hex(this.b.subarray(0, this.n)); }
}
// p: [x, y, z?]; line: p[]; poly: line[] (first is the outer ring)
const wPoint = (w, p, z) => { w.head(1, z); w.f64(p[0]); w.f64(p[1]); if (z) w.f64(p[2] ?? 0); };
const wSeq = (w, pts, z) => { w.u32(pts.length); for (const p of pts) { w.f64(p[0]); w.f64(p[1]); if (z) w.f64(p[2] ?? 0); } };
const wLine = (w, pts, z) => { w.head(2, z); wSeq(w, pts, z); };
const wPoly = (w, rings, z) => { w.head(3, z); w.u32(rings.length); for (const r of rings) wSeq(w, r, z); };
const wMulti = (w, type, parts, z, one) => { w.head(type, z); w.u32(parts.length); for (const p of parts) one(w, p, z); };
const closeRing = r => { const a = r[0], b = r[r.length - 1]; if (a && (a[0] !== b[0] || a[1] !== b[1])) r.push(a); return r; };
const ringArea = r => { let s = 0; for (let i = 0, j = r.length - 1; i < r.length; j = i++) s += (r[i][0] - r[j][0]) * (r[i][1] + r[j][1]); return s / 2; };// > 0: clockwise
function inRing(p, r) {
  let inside = false;
  for (let i = 0, j = r.length - 1; i < r.length; j = i++) {
    const a = r[i], b = r[j];
    if ((a[1] > p[1]) !== (b[1] > p[1]) && p[0] < (b[0] - a[0]) * (p[1] - a[1]) / (b[1] - a[1]) + a[0]) inside = !inside;
  }
  return inside;
}
// Shapefile rings: clockwise is an outer ring, counter-clockwise a hole of the smallest outer ring around it.
function groupRings(rings) {
  const rs = rings.map(closeRing).filter(r => r.length >= 4).map(r => ({r, a: ringArea(r)}));
  let outers = rs.filter(x => x.a > 0), holes = rs.filter(x => x.a <= 0);
  if (!outers.length) { outers = holes; holes = []; }
  const polys = outers.map(o => ({o, rings: [o.r]}));
  if (polys.length === 1) { for (const h of holes) polys[0].rings.push(h.r); return polys.map(p => p.rings); }
  for (const h of holes) {
    let best = null;
    for (const p of polys) if ((!best || Math.abs(p.o.a) < Math.abs(best.o.a)) && (inRing(h.r[0], p.o.r) || inRing(h.r[1], p.o.r))) best = p;
    if (best) best.rings.push(h.r); else polys.push({o: h, rings: [h.r]});// a hole with no outer ring: keep it as a shape
  }
  return polys.map(p => p.rings);
}
const KIND = {1: 'Point', 2: 'LineString', 3: 'Polygon', 4: 'MultiPoint', 5: 'MultiLineString', 6: 'MultiPolygon', 7: 'GeometryCollection'};
// -> [hex or null, kind]
function polyWkb(polys, z) {
  if (!polys.length) return [null, ''];
  const w = new Wkb();
  if (polys.length === 1) { wPoly(w, polys[0], z); return [w.hex(), 'Polygon']; }
  wMulti(w, 6, polys, z, wPoly); return [w.hex(), 'MultiPolygon'];
}
function lineWkb(lines, z) {
  lines = lines.filter(l => l.length >= 2); if (!lines.length) return [null, ''];
  const w = new Wkb();
  if (lines.length === 1) { wLine(w, lines[0], z); return [w.hex(), 'LineString']; }
  wMulti(w, 5, lines, z, wLine); return [w.hex(), 'MultiLineString'];
}
function pointsWkb(pts, z, multi) {
  if (!pts.length) return [null, ''];
  const w = new Wkb();
  if (pts.length === 1 && !multi) { wPoint(w, pts[0], z); return [w.hex(), 'Point']; }
  wMulti(w, 4, pts, z, wPoint); return [w.hex(), 'MultiPoint'];
}

/* -- Shapefile: .shp + .dbf (+ .prj, .cpg) -- */
// sequential reader over a Blob, a few MB at a time
function cursor(blob, start = 0) {
  let pos = start, buf = new Uint8Array(0), base = start;
  return {
    get pos() { return pos; },
    async take(n) {
      if (pos + n > blob.size) return null;
      if (pos < base || pos + n > base + buf.length) { buf = new Uint8Array(await blob.slice(pos, pos + Math.max(n, 1 << 23)).arrayBuffer()); base = pos; }
      const v = new DataView(buf.buffer, buf.byteOffset + pos - base, n); pos += n; return v;
    }
  };
}
const SHP_BAD = -1e38;// "no data" marker of M and sometimes Z
function shpGeom(v, stat) {
  const type = v.getInt32(0, true), base = type % 10, hasZ = type >= 10 && type < 20;
  if (type === 0) return [null, ''];
  if (type === 31) throw Error('MultiPatch (3B yüzey) shapefile desteklenmiyor.');
  const zOf = (off, i) => { const z = v.getFloat64(off + 8 * i, true); return z > SHP_BAD ? z : 0; };
  if (base === 1) {
    const x = v.getFloat64(4, true), y = v.getFloat64(12, true);
    if (!(x > SHP_BAD) || !isFinite(x) || !isFinite(y)) return [null, ''];
    stat(x, y); return pointsWkb([hasZ ? [x, y, zOf(20, 0)] : [x, y]], hasZ, false);
  }
  if (base === 8) {
    const n = v.getInt32(36, true), pts = [], zo = 40 + 16 * n + 16;
    for (let i = 0; i < n; i++) { const x = v.getFloat64(40 + 16 * i, true), y = v.getFloat64(48 + 16 * i, true); stat(x, y); pts.push(hasZ ? [x, y, zOf(zo, i)] : [x, y]); }
    return pointsWkb(pts, hasZ, true);
  }
  if (base !== 3 && base !== 5) throw Error(`Shapefile şekil tipi ${type} desteklenmiyor.`);
  const np = v.getInt32(36, true), n = v.getInt32(40, true), po = 44 + 4 * np, zo = po + 16 * n + 16, parts = [];
  for (let k = 0; k < np; k++) {
    const a = v.getInt32(44 + 4 * k, true), b = k + 1 < np ? v.getInt32(48 + 4 * k, true) : n, pts = [];
    if (!(a >= 0 && a <= b && b <= n)) throw Error('Shapefile bozuk: parça sınırları tutmuyor.');
    for (let i = a; i < b; i++) { const x = v.getFloat64(po + 16 * i, true), y = v.getFloat64(po + 16 * i + 8, true); stat(x, y); pts.push(hasZ ? [x, y, zOf(zo, i)] : [x, y]); }
    parts.push(pts);
  }
  return base === 3 ? lineWkb(parts, hasZ) : polyWkb(groupRings(parts), hasZ);
}
const LDID = {0x03: 'windows-1252', 0x57: 'windows-1252', 0xc8: 'windows-1250', 0xc9: 'windows-1251', 0xca: 'windows-1254', 0xcb: 'windows-1253', 0x6b: 'windows-1254'};
async function dbfOpen(blob, enc) {
  const h = new DataView(await blob.slice(0, 32).arrayBuffer()), count = h.getUint32(4, true), hs = h.getUint16(8, true), rs = h.getUint16(10, true);
  if (hs < 33 || rs < 1) throw Error('.dbf dosyası bozuk.');
  const fd = new Uint8Array(await blob.slice(32, hs).arrayBuffer());
  if (!enc) enc = LDID[h.getUint8(29)] || '';
  if (!enc) { const s = new Uint8Array(await blob.slice(hs, hs + Math.min(rs * 400, 1 << 18)).arrayBuffer()); enc = guessEncoding(s); }
  const dec = new TextDecoder(enc), fields = []; let off = 1;
  for (let p = 0; p + 32 <= fd.length && fd[p] !== 0x0d; p += 32) {
    let e = p; while (e < p + 11 && fd[e]) e++;
    const f = {name: dec.decode(fd.subarray(p, e)).trim(), type: String.fromCharCode(fd[p + 11]), len: fd[p + 16], dec: fd[p + 17], off};
    f.hint = f.type === 'D' ? 'date' : f.type === 'L' ? 'boolean' : f.type === 'N' && !f.dec ? (f.len <= 9 ? 'integer' : f.len <= 18 ? 'bigint' : 'numeric') : 'NFBOY'.includes(f.type) ? 'numeric' : f.type === 'I' ? 'integer' : 'text';
    off += f.len; fields.push(f);
  }
  const one = enc !== 'utf-8';// one byte a letter: a whole block can be decoded at once and cut by position
  const cell = (f, s) => {
    s = s.trim(); if (!s) return null;
    if (f.type === 'D') return /^\d{8}$/.test(s) && s !== '00000000' ? `${s.slice(0, 4)}-${s.slice(4, 6)}-${s.slice(6)}` : null;
    if (f.type === 'L') return /^[TtYy]$/.test(s) ? 'true' : /^[FfNn]$/.test(s) ? 'false' : null;
    if (f.type === 'N' || f.type === 'F') return /^[*]+$/.test(s) ? null : s;
    return s.replace(/\0+$/, '') || null;
  };
  return {fields, count, enc,
    // rows i .. i+n as cell arrays; a deleted record gives null
    async read(i, n) {
      n = Math.min(n, count - i); if (n <= 0) return [];
      const u8 = new Uint8Array(await blob.slice(hs + i * rs, hs + (i + n) * rs).arrayBuffer()), out = [], k = Math.floor(u8.length / rs);
      const all = one ? dec.decode(u8) : null;
      for (let r = 0; r < k; r++) {
        const b = r * rs; if (u8[b] === 0x2a) { out.push(null); continue; }
        out.push(fields.map(f => cell(f, one ? all.slice(b + f.off, b + f.off + f.len) : dec.decode(u8.subarray(b + f.off, b + f.off + f.len)))));
      }
      return out;
    }};
}
async function shpSource(parts, o = {}) {
  const {shp, dbf, prj, cpg, name} = parts;
  const enc = o.enc || (cpg ? cpgEncoding(await cpg.text()) : ''), table = dbf ? await dbfOpen(dbf, enc) : null;
  const prjText = prj ? (await prj.text()).replace(/^\ufeff/, '').trim() : '';
  let shapeType = 0, box = null;
  if (shp) {
    const h = new DataView(await shp.slice(0, 100).arrayBuffer());
    if (shp.size < 100 || h.getInt32(0, false) !== 9994) throw Error('.shp dosyası bozuk ya da shapefile değil.');
    shapeType = h.getInt32(32, true); box = [36, 44, 52, 60].map(i => h.getFloat64(i, true));
  }
  const width = table ? table.fields.length : 0, total = table ? table.count : null;
  // the same walk serves the sample and the real load
  async function* walk(limit, progress) {
    const cur = shp ? cursor(shp, 100) : null; let i = 0, batch = [], bytes = 0;
    const stat = (x, y) => { if (x < st.box[0]) st.box[0] = x; if (y < st.box[1]) st.box[1] = y; if (x > st.box[2]) st.box[2] = x; if (y > st.box[3]) st.box[3] = y; };
    for (;;) {
      const step = Math.min(2000, limit - i); if (step <= 0) break;
      const recs = table ? await table.read(i, step) : null;
      if (table && !recs.length) break;
      let k = 0;
      for (; k < (recs ? recs.length : step); k++) {
        let g = null;
        if (cur) {
          const h = await cur.take(8); if (!h) { if (!recs) { k = -1; } break; }
          const len = h.getInt32(4, false) * 2, v = await cur.take(len); if (!v || len < 4) { if (!recs) k = -1; break; }
          const [w, kind] = shpGeom(v, stat); g = w;
          if (kind) st.kinds[kind] = (st.kinds[kind] || 0) + 1; if (v.getInt32(0, true) >= 10 && v.getInt32(0, true) < 20) st.z = true;
        }
        const cells = recs ? recs[k] : [];
        if (cells === null) continue;// deleted in the .dbf
        const row = [g, ...cells]; batch.push(row); bytes += (g ? g.length : 0) + width * 12;
        if (batch.length >= IMP_BATCH || bytes > IMP_BYTES) { progress?.(shp ? cur.pos / shp.size : (i + k) / total); yield batch; batch = []; bytes = 0; }
      }
      if (k < 0) break;
      i += recs ? recs.length : step;
      if (!recs && cur && cur.pos >= shp.size) break;
      if (recs && recs.length < step) break;
    }
    if (batch.length) yield batch;
  }
  const st = {box: [Infinity, Infinity, -Infinity, -Infinity], kinds: {}, z: false}, sample = [];
  for await (const b of walk(IMP_SAMPLE)) sample.push(...b);
  const geom = shp ? {kind: 'g', kinds: {...st.kinds}, z: st.z || (shapeType >= 10 && shapeType < 20), prj: prjText, srid: 0, box: box && isFinite(box[0]) && box[2] >= box[0] ? box : st.box[0] <= st.box[2] ? [...st.box] : null} : null;
  return {
    kind: 'shp', label: shp ? 'Shapefile' : 'dBASE tablosu', name, size: (shp?.size || 0) + (dbf?.size || 0), total,
    cols: table ? table.fields.map(f => ({name: f.name, hint: f.hint})) : [], opts: {enc: table?.enc || ''}, sample, geom, fixed: {decimal: '.', dates: 'YMD'},
    notes: [shp && !dbf ? 'Yanında .dbf yok: yalnız geometri aktarılır.' : '', shp && !prj ? 'Yanında .prj yok: koordinat sistemini sen seçeceksin.' : ''].filter(Boolean),
    rows: progress => walk(Infinity, progress)
  };
}

/* -- GeoJSON -- */
const numz = c => c.length > 2 && c[2] != null;
function gjWkb(g, w) {// writes into w; returns the kind, '' if nothing was written
  if (!g || !g.type) return '';
  const c = g.coordinates, any = a => Array.isArray(a) && (typeof a[0] === 'number' ? numz(a) : a.some(any)), z = g.type !== 'GeometryCollection' && any(c);
  const ok = a => Array.isArray(a) && typeof a[0] === 'number' && typeof a[1] === 'number' && isFinite(a[0]) && isFinite(a[1]);
  switch (g.type) {
    case 'Point': if (!ok(c)) return ''; wPoint(w, c, z); return 'Point';
    case 'MultiPoint': if (!c?.length || !c.every(ok)) return ''; wMulti(w, 4, c, z, wPoint); return 'MultiPoint';
    case 'LineString': if (!(c?.length >= 2) || !c.every(ok)) return ''; wLine(w, c, z); return 'LineString';
    case 'MultiLineString': if (!c?.length || !c.every(l => l.length >= 2 && l.every(ok))) return ''; wMulti(w, 5, c, z, wLine); return 'MultiLineString';
    case 'Polygon': if (!c?.length || !c.every(r => r.length >= 4 && r.every(ok))) return ''; wPoly(w, c, z); return 'Polygon';
    case 'MultiPolygon': if (!c?.length || !c.every(p => p.length && p.every(r => r.length >= 4 && r.every(ok)))) return ''; wMulti(w, 6, c, z, wPoly); return 'MultiPolygon';
    case 'GeometryCollection': {
      const gs = (g.geometries || []).filter(x => x && x.type); if (!gs.length) return '';
      w.head(7, false); w.u32(gs.length); for (const x of gs) if (!gjWkb(x, w)) throw Error('GeometryCollection içinde okunamayan şekil var.');
      return 'GeometryCollection';
    }
  }
  return '';
}
const cellText = v => v == null ? null : typeof v === 'object' ? JSON.stringify(v) : String(v);
async function geojsonSource(file) {
  if (file.size > 400 << 20) throw Error('400 MB üstü GeoJSON bu ekranda okunamaz. Shapefile olarak dene.');
  let j; try { j = JSON.parse((await file.text()).replace(/^\ufeff/, '')); } catch { throw Error('GeoJSON okunamadı: geçerli bir JSON değil.'); }
  const feats = j.type === 'FeatureCollection' ? j.features || [] : j.type === 'Feature' ? [j] : j.type ? [{type: 'Feature', properties: {}, geometry: j}] : null;
  if (!feats) throw Error('Bu JSON bir GeoJSON değil (type alanı yok).');
  const names = [], seen = new Set();
  for (const f of feats) for (const k in f.properties || {}) if (!seen.has(k)) { seen.add(k); names.push(k); }
  const crs = /EPSG:+(\d+)/i.exec(j.crs?.properties?.name || ''), st = {kinds: {}, z: false, box: [Infinity, Infinity, -Infinity, -Infinity]};
  const grow = c => { if (typeof c[0] === 'number') { if (c[0] < st.box[0]) st.box[0] = c[0]; if (c[1] < st.box[1]) st.box[1] = c[1]; if (c[0] > st.box[2]) st.box[2] = c[0]; if (c[1] > st.box[3]) st.box[3] = c[1]; if (numz(c)) st.z = true; } else if (Array.isArray(c)) c.forEach(grow); };
  const row = f => {
    const w = new Wkb(), kind = gjWkb(f.geometry, w), p = f.properties || {};
    if (kind) { st.kinds[kind] = (st.kinds[kind] || 0) + 1; }
    return [kind ? w.hex() : null, ...names.map(n => cellText(p[n]))];
  };
  for (const f of feats.slice(0, 5000)) if (f.geometry) (f.geometry.geometries || [f.geometry]).forEach(g => grow(g.coordinates || []));
  const sample = feats.slice(0, IMP_SAMPLE).map(row), kinds = {...st.kinds}; st.kinds = {};
  return {
    kind: 'geojson', label: 'GeoJSON', name: file.name, size: file.size, total: feats.length, cols: names.map(n => ({name: n})), opts: {}, sample,
    geom: {kind: 'g', kinds, z: st.z, prj: '', srid: crs ? +crs[1] : 4326, sure: true, box: st.box[0] <= st.box[2] ? st.box : null}, fixed: {decimal: '.', dates: 'YMD'},
    async *rows(progress) { for (let i = 0; i < feats.length; i += IMP_BATCH) { progress?.(i / feats.length); yield feats.slice(i, i + IMP_BATCH).map(row); } }
  };
}

/* -- KML / KMZ -- */
async function kmlSource(file) {
  let blob = file;
  if (ext(file.name) === 'kmz') { const z = await unzip(file), e = [...z.values()].find(x => /\.kml$/i.test(x.name)); if (!e) throw Error('KMZ içinde .kml yok.'); blob = await e.blob(); }
  const doc = new DOMParser().parseFromString(await blob.text(), 'application/xml');
  if (doc.getElementsByTagName('parsererror').length) throw Error('KML okunamadı: geçerli bir XML değil.');
  const kids = (el, n) => [...el.children].filter(c => c.localName === n), first = (el, n) => kids(el, n)[0];
  const coords = el => (el?.textContent || '').trim().split(/\s+/).filter(Boolean).map(t => t.split(',').map(Number)).filter(c => isFinite(c[0]) && isFinite(c[1]));
  const st = {kinds: {}, z: false, box: [Infinity, Infinity, -Infinity, -Infinity]};
  const see = pts => { for (const c of pts) { if (c[0] < st.box[0]) st.box[0] = c[0]; if (c[1] < st.box[1]) st.box[1] = c[1]; if (c[0] > st.box[2]) st.box[2] = c[0]; if (c[1] > st.box[3]) st.box[3] = c[1]; if (c.length > 2 && c[2]) st.z = true; } return pts; };
  // -> GeoJSON-like geometry
  const geomOf = el => {
    const pt = first(el, 'Point'), ln = first(el, 'LineString'), pg = first(el, 'Polygon'), mg = first(el, 'MultiGeometry');
    if (pt) { const c = see(coords(first(pt, 'coordinates')))[0]; return c ? {type: 'Point', coordinates: c} : null; }
    if (ln) { const c = see(coords(first(ln, 'coordinates'))); return c.length >= 2 ? {type: 'LineString', coordinates: c} : null; }
    if (pg) {
      const ring = b => { const lr = b && first(b, 'LinearRing'); return lr ? closeRing(see(coords(first(lr, 'coordinates')))) : []; };
      const rings = [ring(first(pg, 'outerBoundaryIs')), ...kids(pg, 'innerBoundaryIs').map(ring)].filter(r => r.length >= 4);
      return rings.length ? {type: 'Polygon', coordinates: rings} : null;
    }
    if (mg) {
      const gs = [...mg.children].map(c => { const wrap = doc.createElement('x'); wrap.append(c.cloneNode(true)); return geomOf(wrap); }).filter(Boolean);
      if (!gs.length) return null;
      const t = gs[0].type, same = gs.every(g => g.type === t);
      if (same && gs.length === 1) return gs[0];
      if (same && ['Point', 'LineString', 'Polygon'].includes(t)) return {type: 'Multi' + t, coordinates: gs.map(g => g.coordinates)};
      return {type: 'GeometryCollection', geometries: gs};
    }
    return null;
  };
  const marks = [...doc.getElementsByTagName('*')].filter(e => e.localName === 'Placemark'), names = ['ad', 'aciklama'], seen = new Set(names), recs = [];
  for (const m of marks) {
    const p = {ad: first(m, 'name')?.textContent.trim() || null, aciklama: first(m, 'description')?.textContent.trim() || null};
    for (const d of m.getElementsByTagName('*')) {
      if (d.localName !== 'Data' && d.localName !== 'SimpleData') continue;
      const k = d.getAttribute('name'); if (!k) continue;
      p[k] = (d.localName === 'Data' ? first(d, 'value')?.textContent : d.textContent)?.trim() || null;
      if (!seen.has(k)) { seen.add(k); names.push(k); }
    }
    recs.push([geomOf(m), p]);
  }
  if (!recs.length) throw Error('KML içinde yer işareti (Placemark) yok.');
  const row = ([g, p]) => { const w = new Wkb(), kind = g ? gjWkb(g, w) : ''; if (kind) st.kinds[kind] = (st.kinds[kind] || 0) + 1; return [kind ? w.hex() : null, ...names.map(n => p[n] ?? null)]; };
  const sample = recs.slice(0, IMP_SAMPLE).map(row), kinds = {...st.kinds}; st.kinds = {};
  return {
    kind: 'kml', label: 'KML', name: file.name, size: file.size, total: recs.length, cols: names.map(n => ({name: n})), opts: {}, sample,
    geom: {kind: 'g', kinds, z: st.z, prj: '', srid: 4326, sure: true, box: st.box[0] <= st.box[2] ? st.box : null}, fixed: {decimal: '.', dates: 'YMD'},
    async *rows(progress) { for (let i = 0; i < recs.length; i += IMP_BATCH) { progress?.(i / recs.length); yield recs.slice(i, i + IMP_BATCH).map(row); } }
  };
}

/* -- which reader for the picked files -- */
const IMP_ACCEPT = '.csv,.txt,.tsv,.tab,.xlsx,.shp,.dbf,.prj,.cpg,.shx,.zip,.geojson,.json,.kml,.kmz';
async function openSource(files, o = {}) {
  files = [...files]; if (!files.length) throw Error('Dosya seçilmedi.');
  const by = k => files.find(f => ext(f.name) === k);
  if (by('zip') && files.length === 1) {
    const z = await unzip(files[0]), names = [...z.keys()], pick = k => names.find(n => ext(n) === k && !/(^|\/)(__MACOSX\/|\.)/.test(n));
    const shp = pick('shp');
    if (shp) {
      const stem = shp.slice(0, -4).toLowerCase(), near = k => names.find(n => n.toLowerCase() === stem + '.' + k), get = async n => n ? z.get(n).blob() : null;
      return shpSource({shp: await get(shp), dbf: await get(near('dbf')), prj: await get(near('prj')), cpg: await get(near('cpg')), name: baseName(shp) + '.shp'}, o);
    }
    for (const k of ['geojson', 'json', 'kml', 'csv', 'txt', 'xlsx']) { const n = pick(k); if (n) return openSource([new File([await z.get(n).blob()], baseName(n) + '.' + k)], o); }
    throw Error('Zip içinde okunabilir dosya yok (.shp, .geojson, .kml, .csv, .xlsx aranır).');
  }
  const shp = by('shp'), dbf = by('dbf');
  if (shp || dbf) {
    const main = shp || dbf, stem = baseName(main.name).toLowerCase(), near = k => files.find(f => ext(f.name) === k && baseName(f.name).toLowerCase() === stem);
    return shpSource({shp, dbf: near('dbf') || (shp ? null : dbf), prj: near('prj'), cpg: near('cpg'), name: main.name}, o);
  }
  const f = files[0], k = ext(f.name);
  if (['prj', 'cpg', 'shx'].includes(k)) throw Error('Shapefile için .shp dosyasını da seç (yanında .dbf ve .prj ile birlikte), ya da hepsini bir zip içinde ver.');
  if (k === 'xlsx') return xlsxSource(f, o);
  if (k === 'xls') throw Error('Eski .xls biçimi okunamıyor. Excel\'de "Farklı kaydet" ile .xlsx ya da .csv yap.');
  if (k === 'geojson' || k === 'json') return geojsonSource(f);
  if (k === 'kml' || k === 'kmz') return kmlSource(f);
  return csvSource(f, o);
}

/* ---- guessing: column types, decimal mark, date order, coordinate columns ---- */
const TR = {ç: 'c', ğ: 'g', ı: 'i', ö: 'o', ş: 's', ü: 'u', Ç: 'c', Ğ: 'g', İ: 'i', I: 'i', Ö: 'o', Ş: 's', Ü: 'u'};
// a plain lower-case name PostgreSQL takes without quotes
function slug(s, used) {
  let n = String(s).replace(/[çğıöşüÇĞİIÖŞÜ]/g, c => TR[c]).toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9_]+/g, '_').replace(/^_+|_+$/g, '') || 'kolon';
  if (/^\d/.test(n)) n = 'c_' + n;
  n = n.slice(0, 60); let x = n, i = 2; while (used?.has(x)) x = n.slice(0, 56) + '_' + i++;
  used?.add(x); return x;
}
const RE = {
  int: /^[+-]?\d+$/, dot: /^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/, comma: /^[+-]?(\d{1,3}(\.\d{3})+|\d+)(,\d+)?$/,
  bool: /^(true|false|evet|hayır|hayir|doğru|dogru|yanlış|yanlis)$/i, iso: /^\d{4}-\d{2}-\d{2}$/, isot: /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/,
  dmy: /^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$/, dmyt: /^(\d{1,2})[./-](\d{1,2})[./-](\d{4})[T ]\d{1,2}:\d{2}/,
  wkt: /^\s*(SRID=\d+;)?\s*(MULTI)?(POINT|LINESTRING|POLYGON|GEOMETRYCOLLECTION)\b/i, hexwkb: /^(00|01)[0-9A-Fa-f]{40,}$/
};
function guessFormat(sample, src) {
  let c = 0, d = 0, dmy = 0, mdy = 0;
  for (const r of sample) for (let i = 1; i < r.length; i++) {
    const v = r[i]?.trim(); if (!v) continue;
    if (/^[+-]?\d+,\d+$/.test(v)) c++; else if (/^[+-]?\d+\.\d+$/.test(v)) d++;
    const m = RE.dmy.exec(v) || RE.dmyt.exec(v); if (m) { if (+m[1] > 12) dmy++; else if (+m[2] > 12) mdy++; }
  }
  return {decimal: src.fixed?.decimal || (src.opts.delim === ',' ? '.' : c > d ? ',' : '.'), dates: src.fixed?.dates || (mdy > dmy ? 'MDY' : 'DMY')};
}
function guessType(vals, decimal) {
  const v = vals.map(x => x?.trim()).filter(Boolean); if (!v.length) return 'text';
  const all = re => v.every(x => re.test(x));
  // 0123, +90..., long ids: text, or the zeros and the plus are lost
  if (all(RE.int) && !v.some(x => /^[+-]?0\d/.test(x) || x[0] === '+')) return v.every(x => x.replace(/^-/, '').length <= 9) ? 'integer' : v.every(x => x.replace(/^-/, '').length <= 18) ? 'bigint' : 'numeric';
  if (all(decimal === ',' ? RE.comma : RE.dot) && !v.some(x => /^[+-]?0\d/.test(x))) return 'numeric';
  if (all(RE.bool)) return 'boolean';
  if (all(RE.iso) || all(RE.dmy)) return 'date';
  // days with and without a time of day in one column: all are moments
  if (v.every(x => RE.iso.test(x) || RE.isot.test(x)) || v.every(x => RE.dmy.test(x) || RE.dmyt.test(x))) return 'timestamp';
  return 'text';
}
const num = (s, decimal) => { s = s?.trim(); if (!s) return NaN; if (decimal === ',') s = /^[+-]?\d{1,3}(\.\d{3})+(,\d+)?$/.test(s) ? s.replace(/\./g, '').replace(',', '.') : s.replace(',', '.'); return RE.dot.test(s) ? +s : NaN; };
// east and north columns by name, then by size: in metres north is the 7-digit one
function guessXY(src, decimal) {
  const names = src.cols.map(c => c.name.trim().toLowerCase().replace(/[^a-z0-9ığüşöç]/g, '')), find = re => names.findIndex(n => re.test(n)) + 1;
  const vals = i => src.sample.map(r => num(r[i], decimal)).filter(isFinite);
  // a coordinate column: nearly every filled cell is a number (rows without a place are fine)
  const ok = i => { if (!i) return false; const n = src.sample.filter(r => r[i] != null && r[i].trim() !== '').length; return n > 0 && vals(i).length >= n * .8; };
  let x = find(/^(lon|lng|long|longitude|boylam|easting|dogu|doğu|saga|sağa|sagadeger|ykoordinat)$/), y = find(/^(lat|latitude|enlem|northing|kuzey|yukari|yukarı|yukarideger|xkoordinat)$/);
  if (!ok(x) || !ok(y)) {
    x = find(/^(x|xkoord.*|koordx|coordx|xcoord)$/); y = find(/^(y|ykoord.*|koordy|coordy|ycoord)$/);
    if (!ok(x) || !ok(y)) return null;
    const ax = Math.max(...vals(x).map(Math.abs)), ay = Math.max(...vals(y).map(Math.abs));
    if (ax > 1e6 && ay < 1e6 && ay > 1000) [x, y] = [y, x];// national grid habit: X is the northing
  }
  const z = find(/^(z|kot|yukseklik|yükseklik|elevation|height|alt|altitude)$/);
  return {kind: 'xy', x, y, z: ok(z) ? z : 0};
}
function guessWkt(src) {
  for (let i = 1; i <= src.cols.length; i++) {
    const v = src.sample.map(r => r[i]).filter(Boolean); if (!v.length) continue;
    if (v.every(s => RE.wkt.test(s)) || v.every(s => RE.hexwkb.test(s))) {
      let srid = 0; const m = /^\s*SRID=(\d+);/i.exec(v[0]); if (m) srid = +m[1];
      else if (RE.hexwkb.test(v[0]) && v[0].length >= 26) {// EWKB: flag 0x20 in the type, then the SRID
        const le = v[0].slice(0, 2) === '01', word = o => { const h = v[0].slice(o, o + 8); return parseInt(le ? h.match(/../g).reverse().join('') : h, 16); };
        if (word(2) & 0x20000000) srid = word(10);
      }
      return {kind: 'wkt', wkt: i, srid};
    }
  }
  return null;
}
// sample points of the file in its own coordinates: lower-left corner and centre of what was seen
function samplePoints(src, g, decimal) {
  let b = src.geom?.box;
  if (g.kind === 'xy') {
    const p = src.sample.map(r => [num(r[g.x], decimal), num(r[g.y], decimal)]).filter(q => isFinite(q[0]) && isFinite(q[1])); if (!p.length) return [];
    b = [Math.min(...p.map(q => q[0])), Math.min(...p.map(q => q[1])), Math.max(...p.map(q => q[0])), Math.max(...p.map(q => q[1]))];
  } else if (g.kind === 'wkt') {
    const m = /(-?\d+(?:\.\d+)?)[ ,]+(-?\d+(?:\.\d+)?)/.exec((src.sample.find(r => RE.wkt.test(r[g.wkt] || '')) || [])[g.wkt]?.replace(/^[^(]*\(+/, '') || ''); if (!m) return [];
    b = [+m[1], +m[2], +m[1], +m[2]];
  }
  if (!b) return [];
  const pts = [[(b[0] + b[2]) / 2, (b[1] + b[3]) / 2], [b[0], b[1]], [b[2], b[3]]];
  return g.flip ? pts.map(p => [p[1], p[0]]) : pts;
}
const TRBOX = [25.5, 35.7, 45, 42.3];
const inTR = l => l && l[0] >= TRBOX[0] && l[0] <= TRBOX[2] && l[1] >= TRBOX[1] && l[1] <= TRBOX[3];
const deg = l => l ? `${l[1].toLocaleString('tr-TR', {maximumFractionDigits: 4})}° K, ${l[0].toLocaleString('tr-TR', {maximumFractionDigits: 4})}° D` : '';
