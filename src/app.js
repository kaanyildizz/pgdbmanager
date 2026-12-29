'use strict';
const $=s=>document.querySelector(s),$$=s=>[...document.querySelectorAll(s)],esc=s=>String(s??'').replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const nf=n=>n==null?'?':Number(n).toLocaleString('tr-TR');
const COL={c:'#b3261e',n:'#c77700',d:'#c77700',a:'#5b3fa0',r:'#5b3fa0'};

const TABS={er:['Diyagram','Tabloya tıkla, sürükle, tekerlekle yaklaş.','M4 4h6v5H4zM14 15h6v5h-6zM7 9v8h7'],
  imp:['Bağımlılık','Kayıt seç, silinirse hangi kayıtların etkileneceğini gör. Hiçbir şey silinmez.','M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13M10 11v5M14 11v5'],
  dict:['Tablo kataloğu','Tablo ya da kolon adıyla ara. Şemalara göre tablolar ve tahmini kayıt sayıları.','M5 4h12a2 2 0 012 2v14H7a2 2 0 01-2-2zM9 9h6M9 13h6'],
  idx:['İndeksler','İlişki kolonlarındaki indeksleri ve mekânsal kolonlardaki GIST indekslerini kontrol et.','M4 6h16M4 12h16M4 18h16'],
  dash:['Pano','Veritabanının durumu grafiklerle. Sayılar istatistik tablolarından gelir, kayıt okunmaz. Çubuğa tıklayınca katalog o tabloya göre filtrelenir.','M5 20V11M12 20V5M19 20v-6M3 20h18'],
  aktar:['Veri aktarımı','CSV, Excel, Shapefile, GeoJSON ya da KML dosyasını bir tabloya aktar. Önce denenir, sonra tek işlemde yazılır.','M12 4v11M7 10l5 5 5-5M5 20h14'],
  yukselt:['Sürüm yükseltme','PostgreSQL ve PostGIS\'i aynı sunucuda yeni sürüme taşı. Yedek, birebir doğrulama ve geri dönüş dahil.','M12 20V9M7 13l5-5 5 5M5 4h14']};
const MENU=[['Veritabanı yapısı','dict','er','idx','dash'],['Kayıt analizi','imp'],['Veri','aktar'],['Sunucu','yukselt']],LISTED=['er','imp'];
// Kept on this computer in ayar.json (the window keeps no browser storage): last connections, diagram layouts, metadata links.
let MEM={},memT=0,BILGI={};
const memSave=()=>{clearTimeout(memT);memT=setTimeout(()=>fetch('/api/mem',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(MEM)}).then(r=>r.ok||r.json().then(e=>msg(e.error,1)),()=>{}),300)};
let tok=sessionStorage.tok||'',S,T,VW={},tab='dict',sel=0,guess=null,busy=0,paper='A4',DS=null;
let er={schema:'',focus:0,hops:1,full:false,v:false,pos:{},vb:null};
const erMem=new Map;// dragged layout per view of the whole schema, this session only
function newIm(table = 0) {
  return {
    t: table, conds: [], rows: null, keys: new Map(), vals: new Map(), page: 0, sort: null,
    res: null, label: '', loadId: 0, impactId: 0, loading: false, fetching: false
  };
}
let im = newIm();
const OPS=[['=','eşit'],['<>','eşit değil'],['>','büyük'],['>=','büyük eşit'],['<','küçük'],['<=','küçük eşit'],['has','içerir'],['null','boş'],['notnull','dolu']];
const keyText=(pk,k)=>pk.length?pk.map((c,i)=>`${c} = ${k[i]}`).join(', '):`satır ${k[1]}`;
// letters as somebody types them: YAPI, yapı and yapi are the same word
const FOLD=new Map,fold=s=>{let v=FOLD.get(s);if(v===undefined)FOLD.set(s,v=String(s).toLocaleLowerCase('tr').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/ı/g,'i'));return v};
const cut=(s,n)=>s.length>n?s.slice(0,n-1)+'…':s;
const q=t=>t?`<span class="q" tabindex="0" data-tip="${esc(t)}">?</span>`:'';

function msg(t,err){const m=$('#msg');m.textContent=t;m.className=err?'err':'';m.hidden=!t;clearTimeout(msg.t);if(t)msg.t=setTimeout(()=>m.hidden=true,Math.max(err?9000:3000,t.length*70))}
// a table the reading user got no right on: made later by somebody setup did not know
const OKUNMAZ=/permission denied for (?:table|view|materialized view|foreign table|relation|sequence|schema) "?([^"\s]+)|(\S+) (?:tablosuna|görünümüne|şemasına|nesnesine) erişim engellendi/i;
const why=(m,yol='')=>{const o=!/^(imp|yetki)\//.test(yol)&&m.match(OKUNMAZ);if(o)return`"${o[1]||o[2]}" okunamıyor: bu kullanıcıya okuma yetkisi verilmemiş, ${MEM.conn?.user===OKUYAN?'tablo sonradan açılmış olabilir. Hızlı bul\'a "ilk kurulum" yazıp kurulumu yeniden çalıştır':'yöneticiden iste ya da '+OKUYAN+' ile gir'}.`;const w=WRITE.find(([r])=>r.test(m));return w?w[1](m.match(w[0])):why0(m)};
// what a refused write says, in words
const WRITE=[[/duplicate key value violates unique constraint "([^"]+)"/i,m=>`Aynı anahtar değeri tabloda zaten var (${m[1]}). Hiçbir satır yazılmadı.`],[/null value in column "([^"]+)".*violates not-null/i,m=>`"${m[1]}" kolonu boş olamaz. Hiçbir satır yazılmadı.`],
  [/violates foreign key constraint "([^"]+)"/i,m=>`Bağlı olduğu kayıt yok (${m[1]}). Hiçbir satır yazılmadı.`],[/violates check constraint "([^"]+)"/i,m=>`Tablonun kuralına uymayan değer var (${m[1]}). Hiçbir satır yazılmadı.`],
  [/value too long for type ([^\n]+)/i,m=>`Bir değer kolona sığmıyor (${m[1].trim()}). Hiçbir satır yazılmadı.`],[/invalid input syntax for type ([^:]+): "([^"]*)"/i,m=>`"${m[2]}" değeri ${m[1]} tipine uymuyor. Hiçbir satır yazılmadı.`],
  [/read-only transaction|cannot execute .* during recovery/i,()=>'Bu sunucu yalnız okunur (yedek sunucu olabilir); yazılamaz.'],[/must be owner of|permission denied for schema/i,()=>'Bu işlem için yetkin yok.']];
const why0=m=>[[/password authentication failed|parola doğrulaması/i,'Kullanıcı adı veya parola yanlış'],[/password missing/i,'Parola yaz'],[/database .* does not exist/i,'Bu adda veritabanı yok'],[/os error (10061|10060|10065|10051)/,'Sunucuya ulaşılamadı. Adresi ve portu kontrol et'],[/os error 11001/,'Sunucu adı bulunamadı'],[/no pg_hba\.conf entry/i,'Sunucu bu bağlantıya izin vermiyor (pg_hba.conf)'],[/lock timeout/i,'Tablo şu an kilitli, biraz sonra dene'],[/statement timeout/i,'Çok uzun sürdü, durduruldu']].find(([r])=>r.test(m))?.[1]||m.replace(/^permission denied for (\w+) (.*)$/,'Yetkin yok: $2');
async function api(p,b={},raw){
  document.body.style.cursor=++busy?'progress':'';
  try{const r=await fetch('/api/'+p,{method:'POST',headers:{'content-type':'application/json','x-token':tok},body:JSON.stringify(b)});
    if(!r.ok){let e=await r.text();try{e=JSON.parse(e).error}catch{}throw Error(why(String(e||r.status),p))}
    return raw?r.blob():r.json()
  }finally{if(!--busy)document.body.style.cursor=''}}

const run=f=>async(...a)=>{try{await f(...a)}catch(e){msg(e.message,1)}};
async function save(content,name){
  let file;
  try{
    file=await window.showSaveFilePicker({suggestedName:name});
    const blob=typeof content==='function'?await content():content;
    const stream=await file.createWritable();
    await stream.write(blob);await stream.close();
  }catch(e){if(!file&&e.name==='AbortError')return;
    try{if(file&&!(await file.getFile()).size)await file.remove()}catch{}// the window that asks for the name makes an empty file
    msg('Dosya kaydedilemedi: '+e.message,1)}
}
const tn=o=>{const t=T[o]||VW[o];return t?(t.schema==='public'?'':t.schema+'.')+t.name:'#'+o};
const opts=(a,v)=>a.map(([k,l])=>`<option value="${esc(k)}"${k==v?' selected':''}>${esc(l)}</option>`).join('');
// Table groups hidden by default: tapu (tk_*) and Netcad Dashboards (the names below, matched without case,
// only in a schema that holds at least 5 of them, so a lone 'groups' or 'project' table elsewhere stays in view).
// Lists, diagram, indexes and Pano leave them out; delete math still sees them.
const NDN=new Set(['nd_360_wfs','nd_agenda','nd_foreignKeys','nd_free_selectboxes','nd_free_sidetabs','nd_get_info_from_map','nd_logs','nd_poi','nd_rightclick_open','nd_selectBoxes','nd_sideAreas','nd_sideLinks','nd_summaries','area','baseMap','code_area_type','code_area_type_dashboard','code_area_type_netdash','code_border_color','code_onaction_type','code_haritatip','code_paletetextension','code_palette','code_renk_harita','code_border','code_altlik_harita','code_project_type','codetable_columns_type','codetable_layer_type','codetable_operation','codetable_target','codetable_viewer','code_seperator','code_lejant_konum','codetable_chart_type','proje_kullanici','sideTab','sideoverlay','alert','code_value_count','code_order_by','code_fixed_row_size','columns','nd_areas','code_language','codetable_chart_series_type','codetable_constantline_style','codetable_agenda_task_type','codetable_agenda_display','groups','proje_kullanici_grup','code_chart_tooltip_gosterim','code_tematik_type','code_ozgun_tematik_color_scale','code_filter_type','code_orderbytype','dashboard','md_selectboxes','md_foreignkeys','code_tarih_tip','ndl_fixed_queries','ndl_queries','code_katman_tipi','code_app_list','dashboard_lang','charts','dashboard_area','onAction_area','selectBoxes','dashboards','overLay','rightBarTab','project','proje_config'].map(s=>s.toLowerCase()));
const GRP={tapu:'Tapu',nd:'Netcad Dashboards'};
let tapu=false,nd=false,HID={},NDS=new Set;// HID: oid -> group of a hidden-by-default table; NDS: Netcad Dashboards schemas
const grpOf=(schema,name)=>/^tk_/i.test(name)?'tapu':NDS.has(schema)&&NDN.has(name.toLowerCase())?'nd':'';
function groups(){const per={};for(const t of S.tables)if(NDN.has(t.name.toLowerCase()))per[t.schema]=(per[t.schema]||0)+1;
  NDS=new Set(Object.keys(per).filter(s=>per[s]>=5));HID={};for(const t of S.tables){const g=grpOf(t.schema,t.name);if(g)HID[t.oid]=g}}
const grpOn=g=>g==='tapu'?tapu:nd,vis=o=>!HID[o]||grpOn(HID[o]),visRel=(schema,rel)=>{const g=grpOf(schema,rel);return!g||grpOn(g)};
const VT=()=>S.tables.filter(t=>vis(t.oid)),VG=()=>guess.filter(g=>vis(g.child)&&vis(g.parent));
const tkText=s=>/(^|\.)"?tk_[^.]*$/i.test(s),tkN=x=>[...x].filter(o=>!vis(o)).length;
// centred spinner while a screen waits for the server
const loading=(t='Sayfa yükleniyor, lütfen bekleyin',sub='')=>`<div class="loading" role="status"><span class="spinner"></span><strong>${esc(t)}</strong>${sub?`<span class="dim">${esc(sub)}</span>`:''}</div>`;
const tbl=(cols,rows)=>`<table><thead><tr>${cols.map(c=>`<th>${esc(c)}</th>`).join('')}</tr></thead><tbody>${rows.map(row=>`<tr>${row.map(value=>`<td><span class="cell-preview"${value?.length>28?` data-tip="${esc(value)}"`:''}>${value==null||value===''?'<span class="dim">–</span>':esc(value)}</span></td>`).join('')}</tr>`).join('')}</tbody></table>`;
function login(){
  yk=null;clearTimeout(ykT);
  $('#app').hidden=true;$('#login').hidden=false;const l={host:'localhost',port:5432,db:'postgres',ssl:'prefer',...MEM.conn},rec=(MEM.recent||[]).filter(r=>r&&r.host);
  if(!l.user||l.user==='postgres')l.user=OKUYAN;// what an older version remembered
  $('#login').innerHTML=`<form><svg class="logo" viewBox="0 0 64 64" aria-hidden="true"><rect width="64" height="64" rx="14" fill="#246a70"/><g fill="none" stroke="#fff" stroke-width="3.5"><ellipse cx="32" cy="19" rx="15" ry="6"/><path d="M17 19v26c0 3.3 6.7 6 15 6s15-2.7 15-6V19M17 32c0 3.3 6.7 6 15 6s15-2.7 15-6"/></g></svg><h1>Veritabanına bağlan</h1><p class="sub">İnceleme ekranları yalnız okur. Veritabanına yalnız Veri aktarımı, sen onaylayınca yazar. Sürüm yükseltme her kritik adımı ayrıca sorar.</p>
  <div class="two"><label>Sunucu<input name="host" required value="${esc(l.host)}"></label><label>Port<input name="port" inputmode="numeric" pattern="[0-9]+" required value="${esc(l.port)}"></label></div>
  <label>Veritabanı<input name="db" required value="${esc(l.db)}"></label><label>Kullanıcı<input name="user" required value="${esc(l.user)}"></label>
  <label>Parola<input name="password" type="password" autocomplete="off"></label>
  <p class="err" role="alert" hidden></p><button class="go">Bağlan</button><p class="ilk">Kullanıcı henüz yok mu? <button type="button" class="txt" id="ilk">İlk kurulum</button></p>${rec.length>1?`<div class="recent"><span>Son bağlantılar</span>${rec.map((r,i)=>`<button type="button" data-r="${i}" title="${esc(r.user+'@'+r.host+':'+r.port+' / '+r.db)}">${esc(r.db)}<small>${esc(r.user)}@${esc(r.host)}${r.port==5432?'':':'+esc(r.port)}</small></button>`).join('')}</div>`:''}</form>`;
  $('#login form').insertAdjacentHTML('beforeend',`<p class="dim small surum">pgdbmanager ${esc(BILGI.surum||'')}</p>`);
  const f=$('#login form'),b=$('#login .go'),er=$('#login .err');f.password.focus();
  f.onclick=e=>{const r=rec[e.target.closest('[data-r]')?.dataset.r];if(r){for(const k of['host','port','db','user'])f[k].value=r[k];l.ssl=r.ssl||'prefer';f.password.value='';f.password.focus()}};
  let kabul='',yazi='Bağlan';
  f.oninput=()=>{kabul='';b.textContent=yazi='Bağlan'};
  $('#ilk').onclick=async()=>{const r=await kurulumBox({host:f.host.value,port:f.port.value,db:f.db.value,ssl:l.ssl});if(r){f.user.value=OKUYAN;f.password.value=r.okuyan;er.hidden=true;(r.okuyan?b:f.password).focus()}};
  f.onsubmit=async e=>{e.preventDefault();if(/^\s*postgres\s*$/i.test(f.user.value)){f.password.value='';f.user.value=OKUYAN;er.textContent='postgres ile girilmez; parolası gönderilmedi. '+OKUYAN+' ile gir. Henüz yoksa aşağıdaki "İlk kurulum" ile oluştur.';er.hidden=false;return}const d=Object.fromEntries(new FormData(f));d.port=+d.port;d.ssl=l.ssl||'prefer';d.kabul=kabul;b.disabled=true;b.textContent='Bağlanıyor…';er.hidden=true;
    try{tok=sessionStorage.tok=(await api('connect',d)).token;delete d.password;delete d.kabul;MEM.conn=d;MEM.recent=[d,...rec.filter(r=>[r.host,r.port,r.user,r.db].join('|')!==[d.host,d.port,d.user,d.db].join('|'))].slice(0,6);memSave();await load();ykGirdi()}
    catch(x){er.textContent=x.message;er.hidden=false;kabul=yeniIz(x.message);yazi=kabul?IZ_KABUL:'Bağlan';if(/yönetici yetkisi taşıyor|tabloya yazabiliyor/.test(x.message)){f.user.value=OKUYAN;f.password.value=''}}finally{b.disabled=false;b.textContent=yazi}};
  ykGiris()}
let metadata={links:[],file:'',skipped:0};
const diagramRelations=()=>S.fks.concat(metadata.links);
function relationKey(f){
  const pairs=f.cc.map((c,i)=>[JSON.stringify([f.child,c]),JSON.stringify([f.parent,f.pc[i]])].sort());
  return JSON.stringify(pairs.sort((a,b)=>JSON.stringify(a).localeCompare(JSON.stringify(b))));
}
function readRelations(xml){
  if(/<!DOCTYPE/i.test(xml))throw Error('DOCTYPE içeren metadata desteklenmiyor.');
  const doc=new DOMParser().parseFromString(xml,'application/xml');
  const root=doc.querySelector('Meta > Relations');
  if(doc.querySelector('parsererror')||!root)throw Error('Netigma XML dosyasında Meta / Relations bölümü bulunamadı.');
  const seen=new Set(S.fks.map(relationKey)),links=[];
  let skipped=0,known=0;// known: a foreign key says the same already
  const why={table:0,column:0,twice:0},byName=new Map();
  for(const t of S.tables)for(const n of [t.name,t.schema+'.'+t.name]){
    const k=n.toLowerCase();
    if(!byName.has(k))byName.set(k,[]);
    byName.get(k).push(t);
  }
  function endpoint(ref){
    const dot=ref.lastIndexOf('.');
    if(dot<1)return'table';
    const name=ref.slice(0,dot),column=ref.slice(dot+1),matches=byName.get(name.toLowerCase())||[];
    const exact=matches.filter(t=>t.name===name||t.schema+'.'+t.name===name);
    const options=exact.length?exact:matches;
    if(options.length!==1)return options.length?'twice':'table';
    const t=options[0],cols=t.cols.filter(c=>c.n.toLowerCase()===column.toLowerCase());
    const c=cols.find(c=>c.n===column)||(cols.length===1&&cols[0]);
    return c?{oid:t.oid,col:c.n}:'column';
  }
  for(const rel of root.querySelectorAll('CollectionItem[Type="Netcad.Netigma.Relation"]')){
    const groups=new Map();
    for(const eq of rel.querySelectorAll('Criteria > PropertyIsEqualTo, Criteria > And PropertyIsEqualTo')){
      const literal=eq.querySelector('Literal')?.textContent.trim()||'';
      if(!literal.startsWith('DST:'))continue;
      const ref=eq.querySelector('PropertyName')?.textContent.trim()||'',dst=literal.slice(4);
      let a=endpoint(ref),b=endpoint(dst);
      if(!a.oid&&b.oid&&ref.split('.').length===2)a=endpoint(T[b.oid].schema+'.'+ref);
      if(!b.oid&&a.oid&&dst.split('.').length===2)b=endpoint(T[a.oid].schema+'.'+dst);
      if(!a.oid||!b.oid){skipped++;why[a.oid?b:a]++;continue}
      const key=a.oid+'>'+b.oid;
      if(!groups.has(key))groups.set(key,{child:a.oid,parent:b.oid,cc:[],pc:[],act:'meta'});
      const f=groups.get(key);
      if(!f.cc.some((c,i)=>c===a.col&&f.pc[i]===b.col)){f.cc.push(a.col);f.pc.push(b.col)}
    }
    for(const f of groups.values()){
      const key=relationKey(f);
      if(!seen.has(key)){seen.add(key);links.push(f)}else known++;
    }
  }
  return {links,skipped,known,why};
}
// Metadata links and dragged layouts are kept on this computer per server, user and database.
// Kept by table name, not oid: a table made again keeps its place. The .config file itself is not kept.
const memKey=()=>{const l=MEM.conn||{};return[l.host,l.port,l.user,S.db].join('|')};
const objName=o=>{const t=T[o]||VW[o];return t?t.schema+'.'+t.name:''};
function memGet(){const m=MEM.db?.[memKey()];return m&&typeof m==='object'?m:{}}
function memPut(m){(MEM.db??={})[memKey()]=m;memSave()}
function keepLayout(){const m=memGet();m.layout={};
  for(const [k,p] of erMem){const v=Object.entries(p).map(([o,x])=>[objName(o),[Math.round(x.x),Math.round(x.y)]]).filter(([n])=>n);if(v.length)m.layout[k]=Object.fromEntries(v)}
  memPut(m)}
function keepMeta(){const m=memGet();
  if(metadata.file)m.meta={file:metadata.file,skipped:metadata.skipped,links:metadata.links.map(f=>({c:objName(f.child),p:objName(f.parent),cc:f.cc,pc:f.pc}))};else delete m.meta;
  memPut(m)}
function restoreMem(){const m=memGet(),byName=new Map([...S.tables,...S.views].map(t=>[t.schema+'.'+t.name,t.oid])),fk=new Set(S.fks.map(relationKey));
  const has=(o,cols)=>cols.every(c=>T[o].cols.some(x=>x.n===c));
  if(m.meta?.links){const links=m.meta.links.map(f=>({child:byName.get(f.c),parent:byName.get(f.p),cc:f.cc,pc:f.pc,act:'meta'})).filter(f=>T[f.child]&&T[f.parent]&&has(f.child,f.cc)&&has(f.parent,f.pc)&&!fk.has(relationKey(f)));
    metadata={links,file:m.meta.file,skipped:m.meta.skipped+m.meta.links.length-links.length}}
  for(const [k,p] of Object.entries(m.layout||{})){const pos={};for(const [n,[x,y]] of Object.entries(p)){const o=byName.get(n);if(o!=null)pos[o]={x,y}}erMem.set(k,pos)}}
function metadataControls(){
  return `<button type="button" id="meta-load">Metadata yükle</button><input id="meta-file" type="file" accept=".config,.xml" class="meta-input" tabindex="-1" aria-label="Metadata dosyası">${metadata.file?`<span class="dim meta-now">${esc(metadata.file)}: ${nf(metadata.links.length)} ek bağ${metadata.skipped?` · ${nf(metadata.skipped)} koşul eşleşmedi`:''}</span><button type="button" id="meta-clear">Kaldır</button>`:''}`;
}
// what came out of the file, in words: a file that fits nothing must not look like a button that does nothing
function metadataSay(m){
  const no=[[m.why.table,'tablosu bu veritabanında yok'],[m.why.column,'kolonu tabloda yok'],[m.why.twice,'tablo adı birden çok şemada var']].filter(x=>x[0]).map(([n,t])=>`${nf(n)} koşulun ${t}`).join(', ');
  const known=m.known?` ${nf(m.known)} ilişki zaten yabancı anahtar olarak var.`:'';
  if(!m.links.length&&!m.known)return[`${m.file} okundu ama bu veritabanıyla eşleşen ilişki bulunamadı${no?`: ${no}`:''}. Doğru veritabanına bağlı olduğunu kontrol et.`,1];
  return[`${m.file} yüklendi: ${nf(m.links.length)} ilişki eklendi, kesikli mavi çizgiyle gösterilir.${known}${no?` Eşleşmeyen: ${no}.`:''}`,0];
}
function bindMetadata(){
  const input=$('#meta-file'),button=$('#meta-load'),schema=S,at=tab;
  // the list of open options stays open, so the result is seen where the button was
  const again=()=>{er.pos={};er.vb=null;erMem.clear();keepMeta();keepLayout();show(tab);const o=$('.er-options');if(o)o.open=true};
  button.onclick=()=>input.click();
  input.onchange=async()=>{
    const file=input.files[0];if(!file)return;
    button.disabled=true;button.textContent='Okunuyor…';
    try{
      const xml=await file.text().catch(()=>{throw Error('Dosya okunamadı. Taşınmış, silinmiş ya da başka bir programda açık olabilir.')});await new Promise(r=>setTimeout(r,30));// let "Okunuyor…" be drawn: a big file takes a second
      if(S!==schema||tab!==at)return;
      const m={...readRelations(xml),file:file.name};
      metadata={links:m.links,file:m.file,skipped:m.skipped};again();msg(...metadataSay(m));
    }catch(e){msg(e.message,1);input.value='';button.disabled=false;button.textContent='Metadata yükle'}
  };
  if($('#meta-clear'))$('#meta-clear').onclick=()=>{metadata={links:[],file:'',skipped:0};again();msg('Metadata kaldırıldı')};
}
const indexTable=a=>`<table><thead><tr><th>Tablo</th><th>Kolon</th><th>Tür</th><th>İndeks</th><th>İlişkili tablo ve kolonlar</th></tr></thead><tbody>${a.map(([table,col,type,status,other])=>`<tr><td>${esc(table)}</td><td>${esc(col)}</td><td>${type}</td><td><span class="tag ${status==='Var'?'okb':'update'}">${status}</span></td><td>${esc(other).replace(/\n/g,'<br>')}</td></tr>`).join('')}</tbody></table>`;
let IXR=null;// index rows as filtered on screen, for Excel
function indexView(){
  const byTable=new Map(),rows=[];
  for(const i of S.indexes){
    if(!byTable.has(i.oid))byTable.set(i.oid,[]);
    byTable.get(i.oid).push(i);
  }
  const group=new Map,add=(oid,cols,type,ok,other)=>{const k=[oid,cols.join(', '),type].join('|');if(!group.has(k))group.set(k,[tn(oid),cols.join(', '),type,ok?'Var':'Yok',new Set]);if(other)group.get(k)[4].add(other)};
  for(const f of diagramRelations().filter(f=>vis(f.child)&&vis(f.parent))){
    for(const [oid,cols,other,otherCols] of [[f.child,f.cc,f.parent,f.pc],[f.parent,f.pc,f.child,f.cc]]){
      const matching=(byTable.get(oid)||[]).filter(i=>['btree','hash'].includes(i.method)&&cols.every(c=>i.keys.slice(0,cols.length).includes(c)));
      const types=new Set(matching.map(i=>i.method==='hash'?'Hash':'B-tree'));if(!types.size)types.add('B-tree');
      for(const type of types)add(oid,cols,type,matching.length,tn(other)+' ('+otherCols.join(', ')+')');
    }
  }
  for(const g of S.spatial){
    if(!vis(g.oid))continue;
    const indexed=(byTable.get(g.oid)||[]).some(i=>i.method==='gist'&&i.keys.includes(g.col));
    add(g.oid,[g.col],'GIST',indexed,'');
  }
  for(const x of group.values())rows.push([x[0],x[1],x[2],x[3],[...x[4]].sort((a,b)=>a.localeCompare(b,'tr')).join('\n')||'—']);
  rows.sort((a,b)=>a[0].localeCompare(b[0],'tr')||a[1].localeCompare(b[1],'tr'));
  $('#main').innerHTML=`<div class="bar"><input id="ixq" type="search" placeholder="Tablo veya kolon" aria-label="Tablo veya kolon"><select id="ixstate" aria-label="İndeks durumu">${opts([['','Tüm durumlar'],['Var','İndeks var'],['Yok','İndeks yok']],'')}</select><select id="ixtype" aria-label="İndeks türü">${opts([['','Tüm türler'],['B-tree','B-tree'],['Hash','Hash'],['GIST','GIST']],'')}</select><span class="sp"></span>${metadataControls()}</div><div id="doc" class="card lst-card"></div>`;
  let page=0;const size=200;// a big database has thousands of these: one page at a time
  function render(){
    const query=fold($('#ixq').value.trim()),status=$('#ixstate').value,type=$('#ixtype').value;
    const match=rows.filter(r=>(!type||type===r[2])&&(!status||status===r[3])&&[r[0],r[1],r[4]].some(v=>fold(v).includes(query)));
    const miss=match.filter(r=>r[3]==='Yok').length;IXR=match;page=Math.min(page,Math.max(0,Math.ceil(match.length/size)-1));const from=page*size,part=match.slice(from,from+size);
    $('#doc').innerHTML=match.length?`<p class="ix-sum">${nf(match.length)} kolon grubu · ${miss?`<b>${nf(miss)} tanesinde indeks yok</b>`:'hepsinde indeks var'}</p><div class="lst">${indexTable(part)}</div>${match.length>size?`<div class="catalog-foot"><span>${nf(from+1)}–${nf(from+part.length)} / ${nf(match.length)} kolon grubu</span><button data-ixp="-1" ${from?'':'disabled'}>‹ Önceki</button><button data-ixp="1" ${from+size<match.length?'':'disabled'}>Sonraki ›</button></div>`:''}`:'<div class="none">Filtreye uyan indeks kaydı yok.</div>';
  }
  $('#ixq').oninput=$('#ixstate').onchange=$('#ixtype').onchange=()=>{page=0;render()};
  $('#doc').onclick=e=>{const b=e.target.closest('[data-ixp]');if(b){page+=+b.dataset.ixp;render();$('#doc .lst')?.scrollTo(0,0)}};
  render();bindMetadata();
}

let catalog={schema:'',query:'',page:0};
const links=o=>diagramRelations().filter(f=>(f.child===o||f.parent===o)&&vis(f.child)&&vis(f.parent)).length;
function adopt(s){
  S=s;T=Object.fromEntries(S.tables.map(t=>[t.oid,t]));VW=Object.fromEntries(S.views.map(v=>[v.oid,v]));
  S.fks=S.fks.filter(f=>T[f.child]&&T[f.parent]);groups();DS=null;guess=null;
  fkByParent = new Map();
  for (const fk of S.fks) {
    if (!fkByParent.has(fk.parent)) fkByParent.set(fk.parent, []);
    fkByParent.get(fk.parent).push(fk);
  }
}
// read the structure again and stay where we are: after an import, or when tables changed outside
async function refresh(){
  const me=S,s=await api('schema');if(S!==me||s.db!==me.db)return;adopt(s);
  metadata.links=metadata.links.filter(f=>T[f.child]&&T[f.parent]);if(sel&&!T[sel]&&!VW[sel])sel=0;if(im.t&&!T[im.t])im=newIm();er.pos={};er.vb=null;
  $('#dbs').innerHTML=opts(S.dbs.map(d=>[d,d]),S.db);info()}
async function load(){
  adopt(await api('schema'));erMem.clear();metadata={links:[],file:'',skipped:0};catalog={schema:'',query:'',page:0};im=newIm();restoreMem();iaDrop(ia);ia=null;INF=null;
  sel=0;er={...er,schema:'',hops:99,pos:{},vb:null};
  $('#login').hidden=true;$('#login').innerHTML='';$('#app').hidden=false;$('#dbs').innerHTML=opts(S.dbs.map(d=>[d,d]),S.db);info();show(tab)}
const hub=()=>VT().map(t=>[links(t.oid),t.oid]).sort((a,b)=>b[0]-a[0])[0]?.[1]||0;
// show or hide a group everywhere; the boxes are on the catalog screen
function grpSet(g,v){if(g==='tapu')tapu=v;else nd=v;er.pos={};er.vb=null;if(!vis(sel)){sel=0;im=newIm()}info()}
function info(){$('#info').innerHTML=[`PG ${S.version.split(' ')[0]}`,S.size,`${nf(VT().length)} tablo`].map(x=>`<span>${esc(x)}</span>`).join(' · ')}
function show(t){tab=t;
  $('#nav').innerHTML=MENU.map(([g,...k])=>`<b>${g}</b>`+k.map(x=>`<button data-t="${x}" class="${x===t?'on':''}"${x===t?' aria-current="page"':''} title="${TABS[x][0]}"><svg viewBox="0 0 24 24"><path d="${TABS[x][2]}"/></svg><span>${TABS[x][0]}</span></button>`).join('')).join('');
  $('#ttl').textContent=TABS[t][0];$('#sub').textContent=$('#sub').title=TABS[t][1];$('#svg').hidden=$('#png').hidden=t!=='er';$('#xlsx').hidden=t==='er'||t==='yukselt';$('#out').hidden=t==='aktar';closeChooser();$('#chooser').hidden=!LISTED.includes(t);if(LISTED.includes(t))chooserLabel();
  ({er:erView,imp:impOpen,dict:dictView,idx:indexView,dash:dashView,aktar:aktarView,yukselt:yukseltView})[t]()}
function chooserLabel(){$('#choose').textContent=(tab==='er'&&er.hops===99?'Tüm tablolar':sel?tn(sel):'Tablo seç')+' ▾'}
function closeChooser(){$('#list').hidden=true;$('#choose').setAttribute('aria-expanded','false')}
$('#choose').onclick=()=>{if(!$('#list').hidden){closeChooser();return}$('#list').hidden=false;$('#choose').setAttribute('aria-expanded','true');$('#lq').value='';list();$('#lq').focus()};
document.addEventListener('pointerdown',e=>{if(!e.target.closest('#chooser'))closeChooser();const options=document.querySelector('.er-options[open]');if(options&&!options.contains(e.target))options.open=false});
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!$('#list').hidden){closeChooser();$('#choose').focus()}});
function list(){chooserLabel();const s=fold($('#lq').value.trim()),cap=300,ts=VT().filter(t=>tab!=='er'||!er.schema||t.schema===er.schema).map(t=>[t,tn(t.oid)]).filter(x=>fold(x[1]).includes(s));
  const at=ts.findIndex(x=>x[0].oid===sel);if(at>=cap)ts.unshift(ts.splice(at,1)[0]);// the chosen one stays in sight
  $('#li').innerHTML=(tab==='er'&&!s?'<button data-o="0">Tüm tablolar</button>':'')+(ts.slice(0,cap).map(([t,n])=>`<button data-o="${esc(t.oid)}" class="${t.oid===sel?'on':''}" title="${esc(n)}"><span>${esc(n)}</span><small>${t.rows==null?'':nf(t.rows)}</small></button>`).join('')||'<p class="dim" style="padding:8px">Tablo yok</p>')+(ts.length>cap?`<p class="dim" style="padding:8px">${nf(ts.length-cap)} tablo daha var. Adını yazarak daralt.</p>`:'');
  $('#li .on')?.scrollIntoView({block:'nearest'})}
function pick(o){sel=+o;if(tab==='imp')im.res=null;er.vb=null;if(er.hops!==99)er.pos={};show(tab)}

/* ---- guess links that have no FK ---- */
function findGuess(){
  guess=[];const fam=t=>/^(smallint|integer|bigint|numeric)/.test(t)?'n':t.replace(/\(.*/,'').replace('character varying','text');
  const one=S.tables.map(t=>({t,k:t.cols.filter(c=>c.pk)})).filter(x=>x.k.length===1);
  // tables by name and by key column name: a column is compared with the few that can match, not with every table
  const byName=new Map,byKey=new Map,put=(m,k,x)=>{const a=m.get(k);a?a.push(x):m.set(k,[x])};
  one.forEach((x,i)=>{x.i=i;x.f=fam(x.k[0].t);x.n=x.t.name.toLowerCase();put(byName,x.n,x);put(byKey,x.k[0].n.toLowerCase(),x)});
  const has=new Set(S.fks.flatMap(f=>f.cc.map(c=>f.child+'|'+c)));
  for(const t of S.tables){const single=t.cols.filter(x=>x.pk).length===1;for(const c of t.cols){
    if(has.has(t.oid+'|'+c.n)||(c.pk&&single))continue;
    const m=/^(.+?)_?id$/i.exec(c.n);if(!m)continue;const b=m[1].toLowerCase(),f=fam(c.t);
    const names=new Set([b,b+'s',b+'es',b+'ler',b+'lar',b.replace(/y$/,'ies')]),cand=new Set(byKey.get(c.n.toLowerCase()));
    for(const n of names)for(const x of byName.get(n)||[])cand.add(x);
    const hit=[...cand].filter(x=>x.t!==t&&x.f===f).sort((x,y)=>(y.t.schema===t.schema)-(x.t.schema===t.schema)||names.has(y.n)-names.has(x.n)||x.i-y.i)[0];
    if(hit)guess.push({child:t.oid,col:c.n,parent:hit.t.oid,pcol:hit.k[0].n})}}}

/* ---- what one delete may touch, by schema only ---- */
let fkByParent = new Map();
function reach(root){
  const del=new Map([[root,0]]),upd=new Set,blk=new Set,q=[root];
  for(let i=0;i<q.length;i++){const t=q[i];for(const f of fkByParent.get(t)||[]){
    if(f.act==='c'){if(!del.has(f.child)){del.set(f.child,del.get(t)+1);q.push(f.child)}}
    else if((f.act==='n'&&!f.bad)||f.act==='d')upd.add(f.child);else blk.add(f.child)}}
  const depth=Math.max(...del.values());del.delete(root);return{del,upd,blk,depth}}
const W=230,RH=18,HH=26;
function erTables(){
  let ids=new Set(VT().filter(t=>!er.schema||t.schema===er.schema).map(t=>t.oid));
  if(er.focus){ids=new Set([er.focus]);for(let i=0;i<er.hops;i++){const now=new Set(ids);
    for(const f of diagramRelations().filter(f=>vis(f.child)&&vis(f.parent))){if(now.has(f.child))ids.add(f.parent);if(now.has(f.parent))ids.add(f.child)}}}
  // views: those that read from what is shown (a view on a view too)
  for(let more=er.v;more;){more=false;for(const v of S.views)if(!ids.has(v.oid)&&(er.focus||!er.schema||v.schema===er.schema)&&v.deps.some(d=>ids.has(d))){ids.add(v.oid);more=true}}
  return ids}
function erModel(){
  const ids=erTables(),relations=diagramRelations(),fk=relations.filter(f=>ids.has(f.child)&&ids.has(f.parent));
  const keep=new Set(relations.flatMap(f=>[...f.cc.map(c=>f.child+'|'+c),...f.pc.map(c=>f.parent+'|'+c)]));
  const related=new Set(keep);
  for(const o of ids)if(VW[o]){
    for(const [id,col] of VW[o].input_cols)if(ids.has(id))related.add(id+'|'+col);
    for(const [out,id,col] of VW[o].projections)if(keep.has(id+'|'+col)||T[id]?.cols.some(c=>c.n===col&&c.pk))related.add(o+'|'+out);
  }
  const N={};for(const o of ids){const v=VW[o],cols=v?v.cols.filter(c=>er.full||related.has(o+'|'+c.n)):T[o].cols.filter(c=>er.full||c.pk||related.has(o+'|'+c.n));N[o]={o,v:!!v,cols,h:HH+cols.length*RH+6,x:0,y:0}}
  const L=[...fk.map(f=>({c:f.child,p:f.parent,cc:f.cc[0],pc:f.pc[0],act:f.bad?'r':f.act,uq:f.uq,opt:f.opt,title:tn(f.child)+' ('+f.cc.join(', ')+') ↔ '+tn(f.parent)+' ('+f.pc.join(', ')+')'})),
    ...[...ids].filter(o=>VW[o]).flatMap(o=>VW[o].deps.filter(d=>ids.has(d)&&d!==o).map(d=>({c:o,p:d,act:'v'})))];
  layout(N,L);for(const o in N)if(er.pos[o])Object.assign(N[o],er.pos[o]);return{N,L}}
function layout(N,L){
  const nb={},up={};for(const o in N){nb[o]=[];up[o]=[]}
  for(const l of L)if(l.c!==l.p){nb[l.c].push(l.p);nb[l.p].push(l.c);up[l.c].push(l.p)}
  const seen=new Set,comps=[],solo=[];
  for(const o in N){if(seen.has(o))continue;const c=[o];seen.add(o);for(let i=0;i<c.length;i++)for(const n of nb[c[i]])if(!seen.has(''+n)){seen.add(''+n);c.push(''+n)}
    c.length>1?comps.push(c):solo.push(o)}
  const boxes=[];
  for(const c of comps){
    const rk={},st={};const rank=start=>{const stack=[[start,0]];while(stack.length){const [o,i]=stack[stack.length-1];if(rk[o]!=null){stack.pop();continue}if(!i)st[o]=1;if(i<up[o].length){stack[stack.length-1][1]++;const p=up[o][i];if(rk[p]==null&&!st[p])stack.push([p,0]);continue}rk[o]=up[o].reduce((r,p)=>Math.max(r,(rk[p]??-1)+1),0);st[o]=0;stack.pop()}return rk[start]};
    c.forEach(rank);const cols=[];c.forEach(o=>(cols[rk[o]]??=[]).push(o));const R=cols.filter(Boolean),ix={};
    R.forEach(r=>r.forEach((o,i)=>ix[o]=i/r.length));
    for(let k=0;k<6;k++)(k%2?[...R].reverse():R).forEach(r=>{const v={};r.forEach(o=>v[o]=nb[o].reduce((a,n)=>a+ix[n],0)/nb[o].length);r.sort((a,b)=>v[a]-v[b]).forEach((o,i)=>ix[o]=(i+.5)/r.length)});
    const maxH=Math.max(500,Math.sqrt(c.reduce((a,o)=>a+(N[o].h+30)*(W+90),0))*.85);let x=0,bh=0;const lanes=[];
    for(const r of R){let lane=[],h=0;for(const o of r){if(h&&h+N[o].h>maxH){lanes.push([lane,h]);lane=[];h=0}lane.push(o);h+=N[o].h+30}lanes.push([lane,h])}
    bh=Math.max(...lanes.map(l=>l[1]));
    for(const [lane,h] of lanes){let y=(bh-h)/2;for(const o of lane){N[o].x=x;N[o].y=y;y+=N[o].h+30}x+=W+90}
    boxes.push({c,w:x-90,h:bh-30})}
  for(const o of solo)boxes.push({c:[o],w:W,h:N[o].h});
  boxes.sort((a,b)=>b.h-a.h);const lim=Math.max(...boxes.map(b=>b.w),Math.sqrt(boxes.reduce((a,b)=>a+(b.w+50)*(b.h+50),0))*1.3,0);
  let x=0,y=0,rh=0;for(const b of boxes){if(x&&x+b.w>lim){x=0;y+=rh+50;rh=0}for(const o of b.c){N[o].x+=x;N[o].y+=y}x+=b.w+50;rh=Math.max(rh,b.h)}}
function edgeSvg(N,l,r){
  const py=(n,c)=>{const i=n.cols.findIndex(x=>x.n===c);return n.y+(i<0?HH/2:HH+i*RH+RH/2+2)};
  const a=N[l.c],b=N[l.p],y1=py(a,l.cc),y2=py(b,l.pc);let x1,x2,d1,d2;
    if(a===b||Math.abs(a.x-b.x)<W){x1=a.x+W;x2=b.x+W;d1=d2=50}else if(a.x>b.x){x1=a.x;x2=b.x+W;d1=-45;d2=45}else{x1=a.x+W;x2=b.x;d1=45;d2=-45}
    const vw=l.act==='v',meta=l.act==='meta',c=meta?'#4367ad':vw?VC:COL[l.act],sa=Math.sign(d1),sb=Math.sign(d2),bar=(x,y)=>`<path d="M${x} ${y-6}V${y+6}"/>`;
    // child end: crow foot = many rows, bar = one (1:1). Parent end: two bars = parent required, bar and ring = may be empty
    const ends=meta?'':vw?`<circle cx="${x2}" cy="${y2}" r="2.5" fill="${c}"/>`:(l.uq?bar(x1+sa*8,y1):`<path d="M${x1} ${y1-6}L${x1+sa*10} ${y1}L${x1} ${y1+6}"/>`)+bar(x2+sb*7,y2)+(l.opt?`<circle cx="${x2+sb*14}" cy="${y2}" r="3.5" fill="#fff"/>`:bar(x2+sb*12,y2));
    return `<g stroke="${c}" fill="none" stroke-width="1.6" opacity="${r&&l.p!=sel&&!r.del.has(+l.p)?.25:1}"><title>${esc(l.title||'')}</title><path ${meta?'stroke-dasharray="8 4"':vw?'stroke-dasharray="2 3"':''} d="M${x1} ${y1}C${x1+d1} ${y1} ${x2+d2} ${y2} ${x2} ${y2}"/>${ends}</g>`}

// plain: no fading around the selected table (files and print show the whole picture)
function erSvg(M,viewport=null,detail=true,plain=false){
  const {N,L}=M,r=!plain&&sel&&N[sel]?reach(sel):null;
  const inView=n=>!viewport||n.x<viewport[0]+viewport[2]&&n.x+W>viewport[0]&&n.y<viewport[1]+viewport[3]&&n.y+n.h>viewport[1];
  const visible=new Set(Object.values(N).filter(inView).map(n=>String(n.o)));
  // a printed part shows every line that crosses it, also from tables on other parts
  const near=e=>{const a=N[e.c],b=N[e.p];return a&&b&&Math.min(a.x,b.x)<viewport[0]+viewport[2]&&Math.max(a.x,b.x)+W>viewport[0]&&Math.min(a.y,b.y)<viewport[1]+viewport[3]&&Math.max(a.y+a.h,b.y+b.h)>viewport[1]};
  const shown=e=>plain&&viewport?near(e):visible.has(String(e.c))&&visible.has(String(e.p));
  const head=o=>N[o].v?(VW[o].mat?'#2874b5':'#25865a'):'#ba3840';
  let s=detail?L.map((edge,i)=>shown(edge)?`<g data-edge="${i}">${edgeSvg(N,edge,r)}</g>`:'').join(''):
    L.map(edge=>shown(edge)?`<path d="M${N[edge.c].x+W/2} ${N[edge.c].y+HH/2}L${N[edge.p].x+W/2} ${N[edge.p].y+HH/2}" stroke="${edge.act==='meta'?'#7795bc':'#b3c5c9'}" stroke-width="2" fill="none"/>`:'').join('');
  for(const o of visible){const n=N[o],t=T[o]||VW[o];
    s+=`<g class="t" data-o="${esc(o)}" transform="translate(${n.x} ${n.y})"><title>${esc(tn(o))}${t.comment?' — '+esc(t.comment):''}</title><rect width="${W}" height="${detail?n.h:HH}" rx="4" fill="#fff" stroke="#a9b4bf"/><rect width="${W}" height="${HH}" rx="4" fill="${head(o)}"/><text class="tn" x="8" y="17">${esc(cut(tn(o),24))}</text>${detail?`<text class="tn" x="${W-8}" y="17" text-anchor="end" style="font-weight:400;font-size:11px">${n.v?(t.mat?'MW':'View'):t.rows==null?'':nf(t.rows)}</text>`:''}`+
    (detail?n.cols.map((c,i)=>`<text x="8" y="${HH+i*RH+15}"${c.pk?' style="font-weight:600"':''}>${c.pk?'◆ ':''}${esc(cut(c.n,20))}</text><text class="ty" x="${W-8}" y="${HH+i*RH+15}" text-anchor="end">${esc(cut(c.t.replace('character varying','varchar').replace('timestamp with time zone','timestamptz').replace('timestamp without time zone','timestamp'),13))}${c.nn?'':'?'}</text>`).join(''):'')+'</g>'}
  return s}
function bounds(N){const v=Object.values(N);if(!v.length)return[0,0,100,100];const x=Math.min(...v.map(n=>n.x))-60,y=Math.min(...v.map(n=>n.y))-20;
  return[x,y,Math.max(...v.map(n=>n.x+W))+60-x,Math.max(...v.map(n=>n.y+n.h))+20-y]}
const VC='#2f7d7a';
let M;
function erView(){
  if(!sel)er.hops=99;chooserLabel();er.focus=er.hops===99?0:sel;const sch=[...new Set(VT().map(t=>t.schema))].sort();
  if(er.schema&&!sch.includes(er.schema))er.schema='';// its tables went out of view with a hidden group
  $('#main').innerHTML=`<div class="bar er-bar">${sch.length>1?`<select id="esc" aria-label="Şema">${opts([['','Tüm şemalar'],...sch.map(x=>[x,x])],er.schema)}</select>`:''}<div class="er-actions"><label><input type="checkbox" id="ec"${er.full?' checked':''}>Tüm kolonlar</label>${S.views.length?`<label><input type="checkbox" id="ev"${er.v?' checked':''}>View / Materialized View</label>`:''}<details class="er-options"><summary>Metadata</summary><div>${metadataControls()}</div></details></div></div>
  <div id="erbox" class="card fill"><svg id="er"></svg>${erLegend()}<div id="zoom"><button data-z=".8" aria-label="Yaklaş">+</button><button data-z="1.25" aria-label="Uzaklaş">−</button><button data-z="0" aria-label="Sığdır" data-tip="Sığdır">⤢</button><button data-z="r" aria-label="Varsayılana dön" data-tip="Varsayılana dön">↺</button></div></div><div id="es2" class="card"></div>`;
  bindMetadata();
  $('#ec').onchange=()=>{er={...er,full:$('#ec').checked,v:!!$('#ev')?.checked,pos:{},vb:null};erView()};
  if($('#ev'))$('#ev').onchange=$('#ec').onchange;
  if($('#esc'))$('#esc').onchange=e=>{sel=0;er={...er,schema:e.target.value,hops:99,pos:{},vb:null};show('er')};
  // whole-schema view: keep what was dragged while the app is open
  const k=erKey();if(k){if(erMem.has(k))er.pos=erMem.get(k);else erMem.set(k,er.pos)}
  M=erModel();if(!Object.keys(M.N).length)$('#erbox').insertAdjacentHTML('beforeend','<div class="none er-bos">Bu seçimde gösterilecek tablo yok.</div>');draw();
  const v=$('#er');let d;const pt=e=>new DOMPoint(e.clientX,e.clientY).matrixTransform(v.getScreenCTM().inverse());
  const zoom=(k,x,y)=>{const b=er.vb;er.vb=[x-(x-b[0])*k,y-(y-b[1])*k,b[2]*k,b[3]*k];v.setAttribute('viewBox',er.vb.join(' '));scheduleErRender()};
  $('#zoom').onclick=e=>{const z=e.target.dataset.z;if(z==='0'){er.vb=null;draw()}else if(z==='r'){er.pos={};if(erKey()){erMem.set(erKey(),er.pos);keepLayout()}er.vb=null;M=erModel();draw()}else if(z){const b=er.vb;zoom(+z,b[0]+b[2]/2,b[1]+b[3]/2)}};
  v.onpointerdown=e=>{if(!e.isPrimary||e.button!==0)return;e.preventDefault();const g=e.target.closest('.t');const node=g&&M.N[g.dataset.o];
    const edges=[];
    if(node)M.L.forEach((edge,index)=>{
      if(edge.c!=node.o&&edge.p!=node.o)return;
      const element=v.querySelector(`[data-edge="${index}"]`);
      if(element)edges.push({edge,element});
    });
    d={g:node,element:g,edges,reach:sel&&M.N[sel]?reach(sel):null,p:pt(e),sx:e.clientX,sy:e.clientY,mv:0};v.setPointerCapture(e.pointerId)};
  v.onpointermove=e=>{if(!d)return;if(!d.mv&&Math.hypot(e.clientX-d.sx,e.clientY-d.sy)<4)return;d.mv=1;const p=pt(e),dx=p.x-d.p.x,dy=p.y-d.p.y;
    if(d.g){d.g.x+=dx;d.g.y+=dy;er.pos[d.g.o]={x:d.g.x,y:d.g.y};d.p=p;
      d.element.setAttribute("transform",`translate(${d.g.x} ${d.g.y})`);
      for(const item of d.edges){
        item.element.innerHTML=edgeSvg(M.N,item.edge,d.reach);
      }
    }else{er.vb[0]-=dx;er.vb[1]-=dy;v.setAttribute('viewBox',er.vb.join(' '))}};
  v.onpointercancel=v.onlostpointercapture=()=>{d=null;scheduleErRender()};
  v.onpointerup=()=>{const x=d;d=null;if(!x)return;if(x.mv){scheduleErRender();if(x.g&&erKey())keepLayout();return}if(x.g?.v)return;if(er.hops===99){sel=x.g&&x.g.o!=sel?+x.g.o:0;chooserLabel();draw()}else if(x.g&&x.g.o!=sel)pick(x.g.o)};
  v.addEventListener('wheel',e=>{e.preventDefault();const p=pt(e);zoom(e.deltaY>0?1.15:1/1.15,p.x,p.y)},{passive:false})}
const erKey=()=>er.hops===99?[er.schema,er.full,er.v,tapu].join('|')+(nd?'|nd':''):'';

// legend: one list for the screen, the printed page and the downloaded file
const legendItems=()=>[['b','#ba3840','Tablo'],['b','#2874b5','Materialized View'],['b','#25865a','View'],['l',COL.c,'Birlikte silinir'],['l',COL.n,'Bağı kopar'],['l',COL.a,'Silmeyi engeller'],
  ...(metadata.links.length?[['l','#4367ad','Metadata','8 4']]:[]),...(er.v?[['l',VC,'View bağı','2 3']]:[])];
const mark=([k,c,,d])=>k==='b'?`<rect width="10" height="10" rx="3" fill="${c}"/>`:`<path d="M0 5H20" stroke="${c}" stroke-width="2" fill="none"${d?` stroke-dasharray="${d}"`:''}/>`;
const legendHtml=()=>legendItems().map(i=>`<span><svg width="${i[0]==='b'?10:20}" height="10" aria-hidden="true">${mark(i)}</svg>${esc(i[2])}</span>`).join('');
const ENDS='Çizgi rengi, ana kayıt silinince bağlı kayda ne olacağını gösterir. Uçlar: çatal çok kayıt, tek çizgi 1:1, çift çizgi ana kayıt zorunlu, halka ana kayıt boş olabilir.';
const erLegend=()=>`<div class="er-legend">${legendHtml()}${q(ENDS)}</div>`;
function legendSvg(x,y){let s='';for(const i of legendItems()){const w=i[0]==='b'?10:20;s+=`<g transform="translate(${x} ${y})">${mark(i)}<text x="${w+6}" y="9.5">${esc(i[2])}</text></g>`;x+=w+24+i[2].length*6.6}return s}
function erFile(){const b=bounds(M.N),w=b[2],h=b[3]+34;
  return`<svg xmlns="http://www.w3.org/2000/svg" viewBox="${b[0]} ${b[1]} ${w} ${h}" width="${Math.ceil(w)}" height="${Math.ceil(h)}"><style>text{font:12px "Segoe UI",Arial,sans-serif;fill:#18222c}.tn{font-weight:600;fill:#fff}.ty{fill:#5a6775;font-size:11px}</style><rect x="${b[0]}" y="${b[1]}" width="${w}" height="${h}" fill="#fff"/>${erSvg(M,null,true,true)}${legendSvg(b[0]+20,b[1]+b[3]+8)}</svg>`}
const erName=()=>`${S.db}-diyagram${er.schema?'-'+er.schema:''}${er.focus?'-'+T[er.focus].name:''}`.replace(/[^\w.-]/g,'_');
function erPng(){return new Promise((resolve,reject)=>{const img=new Image();
  img.onload=()=>{const w=img.width,h=img.height,k=Math.min(2,16000/Math.max(w,h),Math.sqrt(1.2e8/(w*h))),c=document.createElement('canvas');c.width=w*k;c.height=h*k;
    const x=c.getContext('2d');x.scale(k,k);x.drawImage(img,0,0,w,h);c.toBlob(b=>b?resolve(b):reject(Error('PNG oluşmadı')))};
  img.onerror=()=>reject(Error('PNG oluşmadı'));img.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(erFile())})}
let erFrame=0,erDrawn=null,erW=0;
// force: the picture itself changed. Without it (pan, zoom) nothing is drawn again while the view stays inside what is on screen.
function renderEr(force=true){
  const v=$('#er');if(!v||!M)return;
  const n=Object.keys(M.N).length,scale=v.clientWidth/er.vb[2],detail=n<=250||scale>=.42,b=er.vb,d=erDrawn;
  if(!force&&d&&d.M===M&&d.v===v&&d.detail===detail&&(!d.area||b[0]>=d.area[0]&&b[1]>=d.area[1]&&b[0]+b[2]<=d.area[0]+d.area[2]&&b[1]+b[3]<=d.area[1]+d.area[3]))return;
  // a small diagram is drawn whole; a big one with half a screen to spare on each side
  const pad=Math.max(detail?W:0,b[2]/2,b[3]/2),area=n<=400?null:[b[0]-pad,b[1]-pad,b[2]+2*pad,b[3]+2*pad];
  v.innerHTML=erSvg(M,area,detail);erDrawn={M,v,detail,area};
}
function scheduleErRender(){cancelAnimationFrame(erFrame);erFrame=requestAnimationFrame(()=>renderEr(false))}
function draw(){
  const v=$('#er');// fit below the legend and clear of the zoom buttons
  if(!er.vb){const b=bounds(M.N),r=v.getBoundingClientRect(),top=($('.er-legend')?.offsetHeight||0)+20,side=54,aw=Math.max(r.width-2*side,50),ah=Math.max(r.height-top-16,50),s=Math.min(aw/b[2],ah/b[3],1.25)||1;
    er.vb=[b[0]+b[2]/2-(side+aw/2)/s,b[1]+b[3]/2-(top+ah/2)/s,r.width/s,r.height/s]}
  erW=v.clientWidth;v.setAttribute('viewBox',er.vb.join(' '));renderEr();const e=$('#es2');e.hidden=!sel;if(!sel)return;
  const related=new Set(diagramRelations().filter(f=>f.child===sel||f.parent===sel).map(f=>f.child===sel?f.parent:f.child)),n=tkN(related);
  e.innerHTML=`<span><b>${esc(tn(sel))}</b> ile ilişkili tablolar</span>${related.size?`<span class="tag update">${related.size} tablo</span>`:'<span class="tag okb">ilişkili tablo yok</span>'}${n?`<span class="dim">${n} tanesi gizli tablo grubunda</span>`:''}<span style="flex:1"></span><button id="go">Kayıtlarını aç</button>`;
  $('#go').onclick=()=>show('imp')}

function impOpen(){if(im.t!==sel)im=newIm(sel);im.t&&!im.rows&&!im.fetching?fetchRows():impView()}
function impView(){
  const m=$('#main');if(!im.t){m.innerHTML='<div class="empty"><p>Kayıtlarını incelemek için bir tablo seç.</p><button class="go" id="pickt">Tablo seç</button></div>';$('#pickt').onclick=()=>$('#choose').click();return}
  if(im.loading){m.innerHTML=loading('Bağlı kayıtlar inceleniyor','İlişkiler ve eşleşen kayıtlar aranıyor, lütfen bekleyin');return}
  if(im.res){m.innerHTML=`<div class="bar"><button id="ib">← Kayıtlara dön</button><span class="sp"></span></div><div id="doc" class="card pad">${impHtml(im.res)}</div>`;
    $('#ib').onclick=()=>{im.res=null;impView()};if($('#shw'))$('#shw').onclick=e=>{for(const g of e.target.dataset.g.split(' '))grpSet(g,true);show(tab)};
    return}
  m.innerHTML='<div id="grid" class="card fill"></div><div id="act"></div><div id="column-filter" popover></div>';
  grid()}
function openColumnFilter(button,col){
  const popup=$('#column-filter');
  const current=im.conds.filter(c=>c.col===col);
  const fields=current.length?current:[{op:'=',val:''}];
  const rule=c=>`<div class="filter-rule"><select aria-label="Karşılaştırma">${opts(OPS,c.op)}</select><input aria-label="Değer" value="${esc(c.val)}"${c.op.endsWith('null')?' hidden':''}><button type="button" data-remove aria-label="Koşulu kaldır">×</button></div>`;
  popup.innerHTML=`<form><strong>${esc(col)}</strong><div id="rules">${fields.map(rule).join('')}</div><button type="button" class="txt" id="more-rule">Koşul ekle</button><div class="filter-actions"><button type="button" id="clear-rule">Temizle</button><button class="go">Uygula</button></div></form>`;
  popup.showPopover();const rect=button.getBoundingClientRect();
  popup.style.left=Math.max(6,Math.min(rect.left,innerWidth-popup.offsetWidth-8))+'px';
  popup.style.top=Math.max(6,Math.min(rect.bottom+4,innerHeight-popup.offsetHeight-8))+'px';
  const apply=rules=>{popup.hidePopover();im.conds=[...im.conds.filter(c=>c.col!==col),...rules];fetchRows()};
  $('#clear-rule').onclick=()=>apply([]);
  $('#more-rule').onclick=()=>$('#rules').insertAdjacentHTML('beforeend',rule({op:'=',val:''}));
  popup.onchange=e=>{if(e.target.matches('select'))e.target.nextElementSibling.hidden=e.target.value.endsWith('null')};
  popup.onclick=e=>{if(e.target.closest('[data-remove]'))e.target.closest('.filter-rule').remove()};
  popup.querySelector('form').onsubmit=e=>{e.preventDefault();apply($$('#rules .filter-rule').map(row=>({col,op:row.querySelector('select').value,val:row.querySelector('input').value})))};
  popup.querySelector('input:not([hidden]),select')?.focus();
}

// geometry, bytea and the like: the server neither sorts nor searches them
const NOSORT=/(^|\.)(geometry|geography|raster|topogeometry|bytea|tsvector)\b/;
function selRow(x,o){const k=JSON.stringify(x.key);if(o){im.keys.set(k,x.key);im.vals.set(k,x.v)}else{im.keys.delete(k);im.vals.delete(k)}}
function sortHead(c){const s=im.sort?.col===c?im.sort:null,ty=T[im.t]?.cols.find(x=>x.n===c)?.t||'';
  if(NOSORT.test(ty))return esc(c);
  return`<button type="button" class="sort${s?' on':''}" data-sort="${esc(c)}" title="${s?(s.desc?'Sıralamayı kaldır':'Azalan sırala'):'Artan sırala'}">${esc(c)}<span aria-hidden="true">${s?(s.desc?' ▼':' ▲'):''}</span></button>`}
function grid(){const g=$('#grid'),r=im.rows;if(!r){g.innerHTML=loading();return}
  const cols=r.cols||T[im.t].cols.map(c=>c.n);
  const on=x=>im.keys.has(JSON.stringify(x.key));
  g.innerHTML=`<table><thead><tr><th style="width:1%"><input type="checkbox" id="all" aria-label="Görünen kayıtların hepsini seç"${r.rows?.length&&r.rows.every(on)?' checked':''}${r.rows?.length?'':' disabled'}></th>${cols.map((c,i)=>`<th${im.sort?.col===c?` aria-sort="${im.sort.desc?'descending':'ascending'}"`:''}>${sortHead(c)} <button type="button" data-col="${i}" class="col-filter${im.conds.some(f=>f.col===c)?' active':''}" aria-label="${esc(c)} filtresi" title="Kolonu filtrele"><svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" aria-hidden="true"><path d="M2 3h12L9 9v4l-2 1V9z"/></svg></button></th>`).join('')}</tr></thead><tbody>${(r.rows||[]).map((x,i)=>`<tr data-i="${i}" class="${on(x)?'on':''}"><td><input type="checkbox" aria-label="Satır ${i+1}"${on(x)?' checked':''}></td>${x.v.map(v=>`<td>${v==null?'<span class="dim">–</span>':esc(v)}</td>`).join('')}</tr>`).join('')}</tbody></table>${r.error?`<p class="pad">${esc(r.error)}${im.conds.length||im.sort?' <button type="button" class="txt" id="rs">Filtreyi ve sıralamayı kaldır</button>':''}</p>`:r.rows.length?'':'<div class="none">Kayıt yok</div>'}`;
  g.onclick=e=>{if(e.target.id==='rs'){im.conds=[];im.sort=null;fetchRows();return}const so=e.target.closest('[data-sort]');if(so){const c=so.dataset.sort,s=im.sort?.col===c?im.sort:null;im.sort=!s?{col:c,desc:false}:s.desc?null:{col:c,desc:true};im.page=0;fetchRows(true);return}
    if(e.target.id==='all'){const v=e.target.checked;for(const x of r.rows)selRow(x,v);g.querySelectorAll('tbody tr').forEach(t=>{t.className=v?'on':'';t.querySelector('input').checked=v});act();return}
    const b=e.target.closest('[data-col]');if(b){openColumnFilter(b,cols[+b.dataset.col]);return}const t=e.target.closest('tr[data-i]');if(!t)return;const x=r.rows[t.dataset.i],o=!on(x);selRow(x,o);t.className=o?'on':'';t.querySelector('input').checked=o;$('#all').checked=r.rows.every(on);act()};act()}
function act(){const n=im.keys.size,r=im.rows;
  $('#act').innerHTML=`<button class="go" id="ig"${n?'':' disabled'}>Silersem ne olur?</button>${n?`<span class="selc">${nf(n)} kayıt seçili</span><button class="txt" id="clr">Seçimi temizle</button>`:'<span class="dim">Kayıt seç</span>'}<span style="flex:1"></span>${r.rows?.length&&(r.page||r.more)?`<span class="dim">${nf(r.page*100+1)}–${nf(r.page*100+r.rows.length)}. kayıtlar ${q('Sayfa başına 100 kayıt. Seçimin sayfa değişince korunur. Kolon adına tıklayınca o kolona göre sıralanır.')}</span><button id="pg-prev"${r.page?'':' disabled'}>‹ Önceki</button><button id="pg-next"${r.more?'':' disabled'}>Sonraki ›</button>`:''}`;
  const go=d=>{im.page=Math.max(0,im.page+d);fetchRows(true)};if($('#clr'))$('#clr').onclick=()=>{im.keys.clear();im.vals.clear();grid()};if($('#pg-prev')){$('#pg-prev').onclick=()=>go(-1);$('#pg-next').onclick=()=>go(1)}
  $('#ig').onclick=()=>impact({keys:[...im.keys.values()]},[...im.keys.values()].map(k=>keyText(r.pk,k)).join(' | '));
}
async function fetchRows(keep = false) {
  const current = im;
  const loadId = ++current.loadId;
  const conditions = current.conds.map(condition => ({...condition}));
  if (!keep) {
    current.keys.clear();
    current.vals.clear();
    current.page = 0;
  }
  current.res = null;
  current.rows = null;
  current.fetching = true;
  if (tab === 'imp') impView();

  let rows;
  try {
    rows = await api('rows', {table: current.t, conds: conditions, page: current.page, sort: current.sort});
  } catch (error) {
    rows = {error: error.message, rows: [], pk: []};// no cols: the headers stay, so a filter that failed can be changed
  }
  if (im !== current || current.loadId !== loadId) return;
  current.rows = rows;
  current.fetching = false;
  if (tab === 'imp' && !current.res) impView();
}

async function metadataHits(me){
  const selected=[...me.vals.values()].map(v=>({v}));
  const jobs=[];
  for(const f of metadata.links){
    for(const [from,cols,to,target] of [[f.child,f.cc,f.parent,f.pc],[f.parent,f.pc,f.child,f.cc]]){
      if(from!==me.t)continue;
      // file links need the ilgilitablo check too: /api/files does them
      if([...cols,...target].some(c=>/^ilgilitablo_verikodu$/i.test(c)))continue;
      // every selected row of one link in one question, not one question per row
      const sets=new Map();
      for(const row of selected){
        const values=cols.map(c=>row.v[me.rows.cols.indexOf(c)]);
        if(values.some(v=>v==null))continue;
        sets.set(JSON.stringify(values),values);
      }
      const vals=[...sets.values()];
      for(let i=0;i<vals.length;i+=500)jobs.push({to,target,vals:vals.slice(i,i+500)});
    }
  }
  const hits=new Map(),bad=new Map;let next=0;
  const take=(job,found)=>{
    if(!found.rows.length)return;
    const key=job.to+'|'+job.target.join(',');
    if(!hits.has(key))hits.set(key,{to:job.to,cols:found.cols,rows:[],seen:new Set,more:false});
    const hit=hits.get(key);
    for(const row of found.rows){const k=JSON.stringify(row.v);if(hit.seen.has(k))continue;if(hit.rows.length<100){hit.seen.add(k);hit.rows.push(row.v)}else hit.more=true}
    if(found.more)hit.more=true;
  };
  await Promise.all(Array.from({length:Math.min(6,jobs.length)},async()=>{
    while(next<jobs.length&&im===me){
      const job=jobs[next++];
      try{take(job,await api('rows',{table:job.to,among:{cols:job.target,vals:job.vals}}))}
      catch(e){
        // A value that does not fit the other column's type (text against a number) fails the whole set:
        // ask one by one, skip the misfits. Any other failure (lock, no right to read) would only repeat.
        const uymaz=x=>x.message==='Değer kolon tipine uymuyor';if(!uymaz(e)){bad.set(job.to,e.message);continue}
        for(const values of job.vals){if(im!==me)break;try{take(job,await api('rows',{table:job.to,among:{cols:job.target,vals:[values]}}))}catch(x){if(!uymaz(x)){bad.set(job.to,x.message);break}}}
      }
    }
  }));
  return [...hits.values()].map(({seen,...hit})=>hit).concat([...bad].map(([to,error])=>({to,error,rows:[]})));
}
const impact = run(async (selection, label) => {
  const current=im,id=++current.impactId;current.loading=true;if(tab==='imp')impView();
  try{
    const result=await api('impact',{table:current.t,...selection});
    if(im!==current||id!==current.impactId)return;
    [result.metadata,result.files,result.parents]=await Promise.all([metadataHits(current),api('files',{table:current.t,...selection}).catch(e=>({error:e.message})),api('parents',{table:current.t,...selection}).catch(e=>({error:e.message}))]);
    if(im!==current||id!==current.impactId)return;
    current.label=label;current.res=result;
  }finally{if(im===current&&id===current.impactId){current.loading=false;if(tab==='imp')impView()}}
});
// what the server decided for each linked row, worst first
const ST={block:['block','Silmeyi engeller'],manual:['manual','Önce elle silinmeli'],delete:['delete','Birlikte silinir'],update:['update','Bağı kopar']},STO=Object.keys(ST);
function verdictHtml(r){
  const of=s=>r.edges.filter(e=>e.status===s),cnt=a=>a.reduce((x,e)=>x+e.count,0);
  const names=a=>{const v=[...new Set(a.filter(e=>vis(e.to)).map(e=>tn(e.to)))],h=new Set(a.filter(e=>!vis(e.to)).map(e=>e.to)).size;return v.join(', ')+(h?`${v.length?' ve ':''}${h} gizli tablo`:'')};
  if(r.verdict==='blocked'){const b=of('block');return`<div class="verdict delete">Silinemez<small>${esc(names(b))} silmeyi engelliyor (${nf(cnt(b))} kayıt). Silmek için önce ${nf(r.manual)} kayıt elle silinmeli.</small></div>`}
  if(r.verdict==='unknown')return'<div class="verdict update">Tam hesaplanamadı<small>Çok sayıda bağ var, sonuç eksik olabilir. Seçimi daraltıp yeniden dene.</small></div>';
  return`<div class="verdict okb">Silinebilir<small>${r.deleted?`${nf(r.deleted)} kayıt birlikte silinir`:'Başka kayıt silinmez'}${r.updated?`, ${nf(r.updated)} kayıtta bağ kopar (değeri boşalır)`:''}.</small></div>`}
// what is found in tables of a group that is switched off: n rows that the delete touches, g the groups
function impHidden(r){const h=[...r.edges,...(r.metadata||[]),...(r.files?.hits||[])].filter(e=>!e.error&&!vis(e.to)),up=(r.parents?.edges||[]).filter(e=>!vis(e.to));
  return{n:h.reduce((a,e)=>a+(e.count??e.rows?.length??0),0),g:[...new Set([...h,...up].map(e=>HID[e.to]).filter(Boolean))]}}
function impHtml(r){
  if(!r.selected)return'<p>Seçime uyan kayıt yok</p>';
  const visible=r.edges.filter(e=>vis(e.to)),hidden=impHidden(r),nerr=e=>`<p class="impact-trigger"><b>${esc(tn(e.to))}</b>: ${esc(why(e.error))}</p>`;
  const item=(name,count,cols,rows,more,tag='',note='')=>`<details class="impact-item"><summary><span><b>${esc(name)}</b>${tag}<small>${nf(count)} kayıt${note}</small></span><span class="impact-arrow" aria-hidden="true"></span></summary><div class="scroll">${tbl(cols,rows)}${more?`<p class="dim pad">İlk ${rows.length} kayıt gösteriliyor</p>`:''}</div></details>`;
  const fk=[...visible].sort((a,b)=>STO.indexOf(a.status)-STO.indexOf(b.status)||tn(a.to).localeCompare(tn(b.to),'tr')).map(e=>{const s=ST[e.status]||['off',e.status];
    return item(tn(e.to),e.count,e.cols,e.rows,e.count>e.rows.length,` <span class="tag ${s[0]}">${s[1]}</span>`,e.from!==r.root?` · ${esc(tn(e.from))} kaydı üzerinden`:'')}).join('');
  const mt=(r.metadata||[]).filter(e=>e.error||vis(e.to)),meta=mt.map(e=>e.error?nerr(e):item(tn(e.to),e.rows.length,e.cols,e.rows,e.more,'',' eşleşir')).join('');
  const fl=r.files||{},fh=(fl.hits||[]).filter(e=>e.error||vis(e.to)),files=fh.map(e=>e.error?nerr(e):item(tn(e.to),e.count,e.cols,e.rows,e.count>e.rows.length,'',' eşleşir')).join('')+(fl.error?`<p class="impact-trigger">${esc(fl.error)}</p>`:fl.skip?`<p class="dim">${esc(fl.skip)}</p>`:'');
  const up=r.parents||{},ue=(up.edges||[]).filter(e=>vis(e.to)),uerr=(up.errors||[]).filter(e=>vis(e.to));
  const parents=ue.map(e=>item(tn(e.to),e.count,e.cols,e.rows,e.count>e.rows.length,` <span class="tag off">${e.level===1?'Doğrudan':`${e.level}. basamak`}</span>`,` · ${esc(e.on.join(', '))} ile${e.level>1?` · ${esc(tn(e.from))} kaydının üstü`:''}`)).join('')
    +uerr.map(nerr).join('')
    +(up.error?`<p class="impact-trigger">${esc(why(up.error))}</p>`:'')+(up.truncated?'<p class="dim">Daha üstte kayıt olabilir; liste kısaltıldı. Seçimi daraltıp yeniden dene.</p>':'');
  return`<div class="impact-head"><div><h2>${esc(tn(r.root))}</h2><p class="dim">${esc(cut(im.label,300))} · ${nf(r.selected)} seçili kayıt</p></div><span class="impact-total">${nf(visible.reduce((a,e)=>a+e.count,0)+mt.reduce((a,e)=>a+e.rows.length,0)+fh.reduce((a,e)=>a+(e.count||0),0)+hidden.n)} etkilenen kayıt</span></div>
  ${verdictHtml(r)}${r.truncated&&r.verdict!=='unknown'?'<p class="dim">Çok sayıda bağlantı bulundu; sonuçların bir bölümü gösteriliyor.</p>':''}
  ${fk?`<h3>Etkilenen kayıtlar</h3><div class="impact-list">${fk}</div>`:''}
  ${meta?`<h3>Metadata ilişkileri</h3><div class="impact-list">${meta}</div>`:''}
  ${files?`<h3>Bağlı dosyalar ${q('ilgilitablo bu tablonun adı (yapi ya da YAPI), ilgilitablo_verikodu seçili kaydın anahtarı olan kayıtlar.')}</h3><div class="impact-list">${files}</div>`:''}
  ${!fk&&!meta&&!files&&!parents&&!hidden.g.length?'<div class="impact-empty">İlişkili kayıt bulunamadı</div>':''}
  ${parents?`<h3>Bağlı olduğu kayıtlar ${q('Seçili kaydın FK ile bağlı olduğu üst kayıtlar ve onların üstleri. Silme bunlara dokunmaz; kaydın nereye ait olduğunu gösterir.')}</h3><div class="impact-list">${parents}</div>`:''}
  ${hidden.g.length?`<p class="dim">Gizlenen tablolarda (${hidden.g.map(x=>GRP[x]).join(', ')}) ${hidden.n?`eşleşen ${nf(hidden.n)} kayıt daha`:'bağlı olduğu kayıtlar'} var. <button class="txt noprint" id="shw" data-g="${hidden.g.join(' ')}">Göster</button></p>`:''}
  ${r.triggers.length?`<p class="impact-trigger"><span class="tag update">Trigger</span> ${r.triggers.map(esc).join('; ')} ${q('Silme sırasında çalışır. Yaptığı iş bu hesaba girmez.')}</p>`:''}`}

/* ---- dashboard: counters and sizes as charts ---- */
const SER=['#257de0','#f47230','#00b894'];// categorical, in this order; checked for colour blindness
const B=n=>{if(n==null)return'?';n=Number(n);const u=['B','kB','MB','GB','TB'];let i=0;while(n>=1024&&i<4){n/=1024;i++}return(i?n.toLocaleString('tr-TR',{maximumFractionDigits:n<10?1:0}):n)+' '+u[i]};
const P=v=>'%'+v.toLocaleString('tr-TR',{maximumFractionDigits:1}),pct=(a,b)=>b?100*a/b:0;
const keysLeg=k=>k.length>1?`<div class="legend">${k.map((n,i)=>`<span><svg width="12" height="12" aria-hidden="true"><rect width="12" height="12" rx="3" fill="${SER[i]}"/></svg>${n}</span>`).join('')}</div>`:'';
// horizontal bars, parts stacked; total written at the end (the light colours need the text)
function hbar(rows,keys,fmt,tot=r=>fmt(r.v.reduce((a,b)=>a+b,0))){
  if(!rows.length)return'<p class="dim">Veri yok</p>';
  const W=560,LW=180,RH=24,ends=rows.map(tot),max=Math.max(...rows.map(r=>r.v.reduce((a,b)=>a+b,0)),1e-9),sc=(W-LW-12-Math.max(...ends.map(e=>e.length))*7)/max;let y=0,s='';
  for(const[j,r]of rows.entries()){let x=LW;
    s+=`<g${T[r.o]?` class="lk" data-o="${esc(r.o)}"`:''}><text x="${LW-8}" y="${y+16}" text-anchor="end">${esc(cut(r.label,28))}</text>`;
    r.v.forEach((v,i)=>{const w=v*sc;if(w<=0)return;s+=`<rect x="${x}" y="${y+4}" width="${Math.max(w-2,1.5)}" height="${RH-8}" rx="3" fill="${SER[i]}" data-tip="${esc(r.label)} · ${esc(keys[i])}: ${esc(fmt(v))}"/>`;x+=w});
    s+=`<text x="${x+6}" y="${y+16}" class="ty">${esc(ends[j])}</text></g>`;y+=RH}
  return`<svg class="viz" viewBox="0 0 ${W} ${y}" width="100%" role="img">${s}</svg>${keysLeg(keys)}`}

const LV=[['okb','İyi','var(--ok)'],['update','Dikkat','var(--upd)'],['delete','Kötü','var(--del)']];
const meter=(l,v,txt,lv,tip)=>`<div class="meter"><div class="mh"><span>${l} ${q(tip)}</span><b>${txt}</b><span class="tag ${LV[lv][0]}">${LV[lv][1]}</span></div><div class="mt"><i style="width:${Math.max(1,Math.min(100,v))}%;background:${LV[lv][2]}"></i></div></div>`;
const hi=(v,a,b)=>v>=a?0:v>=b?1:2,lo=(v,a,b)=>v<a?0:v<b?1:2;
// one catalog-only query; a result less than a minute old is shown at once
async function dashView(fresh){
  $('#main').innerHTML=`<div id="doc">${loading()}</div>`;const d=$('#doc'),s=S;
  d.onclick=e=>{if(e.target.closest('#dash-reload'))return dashView(true);const g=e.target.closest('g[data-o]');if(g){const t=T[g.dataset.o];catalog={schema:t.schema,query:t.name,page:0};show('dict')}};
  try{if(fresh||!DS||Date.now()-DS.at>60000){const st=await api('stats');if(S!==s)return;DS={at:Date.now(),st}}if(d.isConnected)d.innerHTML=dashHtml(DS.st)}catch(e){if(d.isConnected)d.innerHTML=`<div class="empty"><p role="alert">${esc(e.message)}</p><button class="noprint" id="dash-reload">Yeniden dene</button></div>`}}
function dashHtml(st){
  if (!guess) findGuess();
  const db=st.db,sum=(a,f)=>a.reduce((x,y)=>x+(f(y)||0),0),ts=st.tables.filter(t=>T[t.oid]?vis(t.oid):visRel(t.schema,t.rel)),top=(a,f,n=12)=>[...a].sort((x,y)=>f(y)-f(x)).filter(x=>f(x)>0).slice(0,n);
  const io=db.hit+db.read,hit=pct(db.hit,io),con=pct(db.conns,db.maxconn),xid=pct(db.xid,2**31),rb=pct(db.rollback,db.commit+db.rollback),un=pct(st.idx.unused,st.idx.all);
  const tabs=VT(),cols=tabs.flatMap(t=>t.cols),linked=new Set(S.fks.flatMap(f=>[f.child,f.parent])),noPk=st.nopk.filter(o=>T[o]&&vis(o)).length;
  const qa=[['Açıklaması olan tablo',pct(tabs.filter(t=>t.comment).length,tabs.length),'COMMENT ON TABLE ile yazılır.'],['Açıklaması olan kolon',pct(cols.filter(c=>c.c).length,cols.length),''],
    ['Anahtarı olan tablo',pct(tabs.length-noPk,tabs.length),'Anahtarsız tabloda tek kayıt güvenle seçilemez.'],['İndeksi olan FK',pct(S.fks.length-st.fknoidx,S.fks.length),'İndeksi olmayan FK, ana kayıt silinirken tabloyu baştan sona tarar.']];
  const tile=(l,v)=>`<div class="tile"><span>${l}</span><b>${v}</b></div>`,row=(t,v)=>({o:t.oid,label:T[t.oid]?tn(t.oid):t.rel,v});
  const sch=Object.entries(ts.reduce((a,t)=>(a[t.schema]=(a[t.schema]||0)+t.data+t.toast+t.index,a),{}));
  const box=(h,n,b)=>`<section class="box"><h3>${h}</h3><p class="dim">${n}</p>${b}</section>`;
  return`<div class="tiles">${tile('Veritabanı',esc(S.size))}${tile('Tablo',nf(tabs.length))}${tile('Kayıt ~',nf(sum(ts,t=>t.live)))}${tile('Veri',B(sum(ts,t=>t.data+t.toast)))}${tile('İndeks',B(sum(ts,t=>t.index)))}${tile('View',nf(S.views.filter(v=>!v.mat).length))}${tile('Materialized View',nf(S.views.filter(v=>v.mat).length))}${tile('FK bağı',nf(S.fks.length))}</div>
  <div class="dash">
  ${box('Sağlık','Sunucu sayaçlarından.',
    meter('Bellekten okuma',hit,io?P(hit):'–',io<1000?0:hi(hit,99,95),'%99 altıysa RAM ya da indeks az olabilir.')+
    meter('Bağlantı kullanımı',con,`${nf(db.conns)} / ${nf(db.maxconn)}`,lo(con,70,90),'max_connections dolunca yeni bağlantı reddedilir.')+
    meter('İşlem numarası yaşı',xid,P(xid),lo(xid,25,50),'%100 olursa sunucu yazmayı durdurur. VACUUM FREEZE düşürür.')+
    meter('Geri alınan işlem',rb,P(rb),lo(rb,5,20),'Rollback payı. Yüksekse uygulama hata alıyor olabilir.')+
    meter('Kullanılmayan indeks',un,`${B(st.idx.unused)} / ${B(st.idx.all)}`,lo(un,10,30),'Hiç okunmamış indeksler. Yer kaplar, yazmayı yavaşlatır.'))}
  ${box('Yapı kalitesi','Belgelenmiş ve güvenli yapı payı.',qa.map(([l,v,t])=>meter(l,v,P(v),hi(v,90,50),t)).join('')+`<p class="dim" style="margin-top:10px">${nf(tabs.filter(t=>!linked.has(t.oid)).length)} tablonun hiç FK bağı yok, ${nf(VG().length)} tahmini bağ var.</p>`)}
  ${box('En büyük tablolar','Disk boyutu. Toast: büyük metin ve ikili alanlar.',hbar(top(ts,t=>t.data+t.toast+t.index).map(t=>row(t,[t.data,t.index,t.toast])),['Veri','İndeks','Toast'],B))}
  ${box('Okuma şekli','Tam taramada en çok satır okunan tablolar. Tam tarama payı yüksekse indeks eksik olabilir.',hbar(top(ts,t=>t.seqrows,10).map(t=>({...row(t,[pct(t.idx,t.seq+t.idx),pct(t.seq,t.seq+t.idx)]),n:t.seqrows})),['İndeksle','Tam tarama'],P,r=>`${P(r.v[1])} tam · ${nf(r.n)} satır`))}
  ${box('Ölü kayıt oranı','Silinen ve güncellenen kaydın kalıntısı. VACUUM temizler.',hbar(top(ts.filter(t=>t.dead>0),t=>pct(t.dead,t.live+t.dead),10).map(t=>row(t,[pct(t.dead,t.live+t.dead)])),['Ölü %'],P,r=>P(r.v[0])))}
  ${box('Yazma yoğunluğu','Eklenen, güncellenen, silinen kayıt sayısı.',hbar(top(ts,t=>t.ins+t.upd+t.del,10).map(t=>row(t,[t.ins,t.upd,t.del])),['Ekleme','Güncelleme','Silme'],nf))}
  ${sch.length>1?box('Şemalara göre boyut','Veri, indeks ve toast toplamı.',hbar(sch.sort((a,b)=>b[1]-a[1]).map(([k,v])=>({label:k,v:[v]})),['Boyut'],B)):''}
  </div><p class="dim" style="margin-top:12px">Sayaçlar ${db.reset?esc(db.reset)+' tarihinden':'sunucu açıldığından'} beri. Kayıt sayıları ve boyutlar son VACUUM / ANALYZE'a göre tahminidir. <button class="txt noprint" id="dash-reload">Yenile</button></p>`}

// tables whose name matches first, then tables that only have a matching column
function catalogTables(){
  const term=fold(catalog.query.trim()),has=v=>fold(v).includes(term),byName=[],byCol=[];
  for(const t of VT()){
    if(catalog.schema&&t.schema!==catalog.schema)continue;
    if(!term||[t.name,t.schema+'.'+t.name].some(has)){byName.push(t);continue}
    const hit=t.cols.filter(c=>has(c.n)).map(c=>c.n);if(hit.length)byCol.push({...t,hit});
  }
  return byName.concat(byCol);
}
function catalogTable(rows){return `<table class="catalog-table"><thead><tr><th>Şema</th><th>Tablo</th><th class="num" title="PostgreSQL pg_class.reltuples istatistiği. ANALYZE ve VACUUM ile güncellenir.">Tahmini kayıt sayısı</th></tr></thead><tbody>${rows.map(t=>`<tr><td>${esc(t.schema)}</td><td>${esc(t.name)}${t.hit?`<small class="hit">Kolon: ${t.hit.slice(0,6).map(esc).join(', ')}${t.hit.length>6?` +${t.hit.length-6}`:''}</small>`:''}</td><td class="num">${t.rows==null?'<span class="dim" data-tip="Bu tabloda henüz istatistik yok (ANALYZE çalışmamış).">–</span>':nf(t.rows)}</td></tr>`).join('')}</tbody></table>`}
function catalogList(){
  const tables=catalogTables(),pageSize=50;
  catalog.page=Math.min(catalog.page,Math.max(0,Math.ceil(tables.length/pageSize)-1));
  const start=catalog.page*pageSize,rows=tables.slice(start,start+pageSize);
  $('#doc').innerHTML=rows.length?`<div class="lst">${catalogTable(rows)}</div>
    <div class="catalog-foot"><span>${nf(start+1)}–${nf(start+rows.length)} / ${nf(tables.length)} tablo</span>${tables.length>pageSize?`<button data-page="-1" ${start?'':'disabled'}>‹ Önceki</button><button data-page="1" ${start+pageSize<tables.length?'':'disabled'}>Sonraki ›</button>`:''}</div>`:'<div class="none">Bu adda tablo ya da kolon yok.</div>';
}
function dictView(){
  const main=$('#main');
    const schemas=[...new Set(VT().map(t=>t.schema))],gruplar=Object.keys(GRP).map(g=>[g,S.tables.filter(t=>HID[t.oid]===g).length]).filter(x=>x[1]);
    if(!schemas.includes(catalog.schema))catalog.schema='';
    main.innerHTML=`<div class="bar catalog-tools"><input id="catalog-query" type="search" aria-label="Tablo ya da kolon adı" placeholder="Tablo ya da kolon adı" value="${esc(catalog.query)}"><select id="catalog-schema" aria-label="Şema">${opts([['','Tüm şemalar'],...schemas.map(n=>[n,n])],catalog.schema)}</select>${gruplar.length?`<span class="sp"></span>${gruplar.map(([g,n])=>`<label><input type="checkbox" data-grp="${g}"${grpOn(g)?' checked':''}>${GRP[g]} <span class="dim">&nbsp;(${nf(n)})</span></label>`).join('')}<span class="q" tabindex="0" data-tip="Bu tablolar baştan gizlidir. İşaretlersen katalogda, diyagramda, indekslerde ve Pano'da da görünür. Bağımlılık hesabı gizliyken de onları sayar.">?</span>`:''}</div><div id="doc" class="card lst-card"></div>`;
    main.onchange=e=>{const g=e.target.dataset?.grp;if(tab==='dict'&&g){grpSet(g,e.target.checked);dictView();$(`[data-grp="${g}"]`)?.focus()}};
    $('#catalog-query').oninput=e=>{catalog.query=e.target.value;catalog.page=0;catalogList()};
    $('#catalog-schema').onchange=e=>{catalog.schema=e.target.value;catalog.page=0;catalogList()};
    catalogList();
  main.onclick=e=>{
    if(tab!=='dict')return;
    const page=e.target.closest('[data-page]');
    if(page){catalog.page+=Number(page.dataset.page);catalogList();main.scrollTop=0;$('#doc .lst')?.scrollTo(0,0)}
  };
}

/* ---- print / PDF: both use same page ---- */
/* ---- Excel: a plain .xlsx written here, a zip without compression ---- */
const CRC=new Uint32Array(256).map((_,n)=>{let c=n;for(let k=0;k<8;k++)c=c&1?0xedb88320^c>>>1:c>>>1;return c});
function crc32(b){let c=-1;for(let i=0;i<b.length;i++)c=CRC[(c^b[i])&255]^c>>>8;return(c^-1)>>>0}
function zipBlob(files){const enc=new TextEncoder(),u16=n=>[n&255,n>>8&255],u32=n=>[n&255,n>>8&255,n>>16&255,n>>>24&255],parts=[],dir=[];let off=0;
  for(const [name,text] of files){const n=enc.encode(name),d=enc.encode(text);
    const head=[...u16(20),...u16(0x800),...u16(0),...u16(0),...u16(0x21),...u32(crc32(d)),...u32(d.length),...u32(d.length),...u16(n.length),...u16(0)];
    parts.push(new Uint8Array([...u32(0x04034b50),...head]),n,d);
    dir.push(new Uint8Array([...u32(0x02014b50),...u16(20),...head,...u16(0),...u16(0),...u16(0),...u32(0),...u32(off)]),n);
    off+=30+n.length+d.length}
  const size=dir.reduce((a,x)=>a+x.length,0);
  return new Blob([...parts,...dir,new Uint8Array([...u32(0x06054b50),...u16(0),...u16(0),...u16(files.length),...u16(files.length),...u32(size),...u32(off),...u16(0)])],{type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'})}
const xe=v=>String(v).replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]/g,'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'})[c]);
const colName=i=>{let s='';for(i++;i;i=(i-1)/26|0)s=String.fromCharCode(65+(i-1)%26)+s;return s};
const XNS='http://schemas.openxmlformats.org/spreadsheetml/2006/main';
// first row bold and frozen; whole numbers with thousand marks
function sheetXml(rows){const n=Math.max(0,...rows.map(r=>r.length)),w=Array.from({length:n},(_,i)=>Math.min(60,Math.max(8,...rows.map(r=>String(r[i]??'').length+2))));
  const cell=(v,x,y)=>v==null||v===''?'':typeof v==='number'&&isFinite(v)?`<c r="${colName(x)}${y+1}"${Number.isInteger(v)?' s="2"':''}><v>${v}</v></c>`:`<c r="${colName(x)}${y+1}" t="inlineStr"${y?'':' s="1"'}><is><t xml:space="preserve">${xe(String(v).slice(0,32767))}</t></is></c>`;
  return`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="${XNS}"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>${n?`<cols>${w.map((x,i)=>`<col min="${i+1}" max="${i+1}" width="${x}" customWidth="1"/>`).join('')}</cols>`:''}<sheetData>${rows.map((r,y)=>`<row r="${y+1}">${r.map((v,x)=>cell(v,x,y)).join('')}</row>`).join('')}</sheetData></worksheet>`}
function xlsx(sheets){const used=new Set,H='<?xml version="1.0" encoding="UTF-8" standalone="yes"?>',R='http://schemas.openxmlformats.org/officeDocument/2006/relationships',P='http://schemas.openxmlformats.org/package/2006/relationships',CT='application/vnd.openxmlformats-officedocument.spreadsheetml.';
  const names=sheets.map(([n])=>{const b=(String(n).replace(/[\[\]:*?\/\\]/g,' ').replace(/^'+|'+$/g,'').trim()||'Sayfa').slice(0,31);let x=b,i=2;while(used.has(x.toLowerCase()))x=b.slice(0,30-String(i).length)+'~'+i++;used.add(x.toLowerCase());return x});
  return zipBlob([
    ['[Content_Types].xml',`${H}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="${CT}sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="${CT}styles+xml"/>${names.map((_,i)=>`<Override PartName="/xl/worksheets/sheet${i+1}.xml" ContentType="${CT}worksheet+xml"/>`).join('')}</Types>`],
    ['_rels/.rels',`${H}<Relationships xmlns="${P}"><Relationship Id="rId1" Type="${R}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['xl/workbook.xml',`${H}<workbook xmlns="${XNS}" xmlns:r="${R}"><sheets>${names.map((n,i)=>`<sheet name="${xe(n)}" sheetId="${i+1}" r:id="rId${i+1}"/>`).join('')}</sheets></workbook>`],
    ['xl/_rels/workbook.xml.rels',`${H}<Relationships xmlns="${P}">${names.map((_,i)=>`<Relationship Id="rId${i+1}" Type="${R}/worksheet" Target="worksheets/sheet${i+1}.xml"/>`).join('')}<Relationship Id="rId${names.length+1}" Type="${R}/styles" Target="styles.xml"/></Relationships>`],
    ['xl/styles.xml',`${H}<styleSheet xmlns="${XNS}"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="3" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`],
    ...sheets.map(([,rows],i)=>[`xl/worksheets/sheet${i+1}.xml`,sheetXml(rows)])])}
// what the open screen shows, as sheets: [name, rows], first row = headers
async function sheets(){
  if(tab==='dict')return[['Tablolar',[['Şema','Tablo','Tahmini kayıt sayısı','Eşleşen kolonlar'],...catalogTables().map(t=>[t.schema,t.name,t.rows??'',t.hit?.join(', ')||''])]]];
  if(tab==='idx'){if(!IXR)throw Error('Önce İndeksler ekranını aç');return[['İndeksler',[['Tablo','Kolon','Tür','İndeks','İlişkili tablolar'],...IXR.map(r=>[r[0],r[1],r[2],r[3],r[4].replace(/\n/g,', ')])]]]}
  if(tab==='dash'){if(!DS)throw Error('Pano henüz yüklenmedi');const ts=DS.st.tables.filter(t=>T[t.oid]?vis(t.oid):visRel(t.schema,t.rel));
    return[['Tablolar',[['Tablo','Veri (bayt, tahmini)','TOAST (bayt, tahmini)','İndeks (bayt, tahmini)','Canlı kayıt','Ölü kayıt','Tam tarama','Tam taramada okunan','İndeksle okuma','Eklenen','Güncellenen','Silinen','Son vacuum'],
      ...ts.map(t=>[T[t.oid]?tn(t.oid):t.rel,t.data,t.toast,t.index,t.live,t.dead,t.seq,t.seqrows,t.idx,t.ins,t.upd,t.del,t.vac??''])]]]}
  if(tab==='imp'){const r=im.res;
    if(!r){if(!im.rows?.rows?.length)throw Error('Önce bir tablo seç');
      // not the page on the screen: every row the filter leaves, in the same order, with whole cells
      const g=await api('rows',{table:im.t,conds:im.conds.map(c=>({...c})),sort:im.sort,full:true}),out=[[tn(im.t),[g.cols,...g.rows.map(x=>x.v)]]];
      if(g.more)out.push(['Not',[[`Liste dosyaya sığmadı: ilk ${nf(g.rows.length)} kayıt yazıldı (en çok 50.000 kayıt ya da 32 MB metin). Tamamı için filtreyle daralt.`]]]);
      return out}
    const sum=[['Bölüm','Tablo','Durum','Kayıt sayısı','Dosyadaki örnek','Not'],['Seçim',tn(r.root),{blocked:'Silinemez',unknown:'Tam hesaplanamadı'}[r.verdict]||'Silinebilir',r.selected,'',cut(im.label,300)]],out=[['Özet',sum]];
    const add=(part,e,state,count,note)=>{sum.push([part,tn(e.to),state,count,e.rows?.length||0,note]);if(e.rows?.length)out.push([tn(e.to),[e.cols,...e.rows]])};
    for(const e of r.edges.filter(e=>vis(e.to)))add('Etkilenen kayıtlar',e,(ST[e.status]||[,e.status])[1],e.count,e.from!==r.root?tn(e.from)+' kaydı üzerinden':'');
    const bak=(part,l)=>{for(const e of l||[])if(e.error)sum.push([part,tn(e.to),'Bakılamadı','','',why(e.error)])};
    for(const e of (r.metadata||[]).filter(e=>!e.error&&vis(e.to)))add('Metadata ilişkileri',e,'Eşleşir',e.rows.length,'');
    for(const e of (r.files?.hits||[]).filter(e=>!e.error&&vis(e.to)))add('Bağlı dosyalar',e,'Eşleşir',e.count,'');
    for(const e of (r.parents?.edges||[]).filter(e=>vis(e.to)))add('Bağlı olduğu kayıtlar',e,e.level===1?'Doğrudan':e.level+'. basamak',e.count,e.on.join(', ')+' ile');
    bak('Metadata ilişkileri',r.metadata);bak('Bağlı dosyalar',r.files?.hits);bak('Bağlı olduğu kayıtlar',r.parents?.errors);
    const h=impHidden(r);if(h.g.length)sum.push(['Gizlenen tablolar',h.g.map(x=>GRP[x]).join(', '),'Dosyaya yazılmadı',h.n,'','Tablo kataloğunda grubu işaretleyip yeniden indir']);
    return out}
  throw Error('Bu ekranın Excel çıktısı yok')}
$('#xlsx').onclick=run(async()=>{const uzun=tab==='imp'&&!im.res&&im.rows?.rows?.length,x=uzun?0:await sheets();await save(async()=>xlsx(x||await sheets()),`${S.db}-${TABS[tab][0]}.xlsx`);$('#menu').hidden=true});
const MM={A4:[210,297],A3:[297,420],A2:[420,594],A1:[594,841],A0:[841,1189]};
// Too small to read on one sheet: the first page shows the whole diagram with the parts marked,
// then one page per part at a readable size. At most 60 parts; a bigger paper gives fewer.
function erTiles(b,pw,ph){
  const fit=Math.min(pw/b[2],ph/b[3]);if(fit>=.17)return{map:'',pages:''};// mm per diagram unit: 12px text ≥ 2mm
  const n=s=>Math.ceil(b[2]*s/pw)*Math.ceil(b[3]*s/ph);let s=Math.min(.25,Math.sqrt(60*pw*ph/(b[2]*b[3])));while(n(s)>60)s*=.95;
  if(s<.12)return{map:'',pages:''};// parts would be unreadable too: only a bigger paper helps
  const tw=pw/s,th=ph/s,nx=Math.ceil(b[2]/tw),ny=Math.ceil(b[3]/th);
  const x0=b[0]-(nx*tw-b[2])/2,y0=b[1]-(ny*th-b[3])/2,N=Object.values(M.N),parts=[];
  for(let r=0;r<ny;r++)for(let c=0;c<nx;c++){const v=[x0+c*tw,y0+r*th,tw,th];
    if(N.some(n=>n.x<v[0]+tw&&n.x+W>v[0]&&n.y<v[1]+th&&n.y+n.h>v[1]))parts.push([`${r+1}-${c+1}`,v])}
  const fs=Math.min(tw,th)/6;
  return{map:`<g fill="none" stroke="#5b6b70" stroke-width="${fs/12}" stroke-dasharray="${fs/3} ${fs/4}">${parts.map(([,v])=>`<rect x="${v[0]}" y="${v[1]}" width="${tw}" height="${th}"/>`).join('')}</g><g text-anchor="middle" dominant-baseline="central">${parts.map(([k,v])=>`<text x="${v[0]+tw/2}" y="${v[1]+th/2}" style="font:700 ${fs}px 'Segoe UI',sans-serif;fill:#5b6b70;fill-opacity:.6">${k}</text>`).join('')}</g>`,
    pages:parts.map(([k,v])=>`<section class="part"><div class="dim">Parça ${k} (satır-sütun) · ${parts.length} parçadan biri</div><svg viewBox="${v.join(' ')}" style="display:block;width:${pw}mm;height:${ph}mm;margin-top:2mm">${erSvg(M,v,true,true)}</svg></section>`).join('')}}
function report(){
  let body,[w,h]=MM[paper];
  if(tab==='er'){const b=bounds(M.N);if(b[2]>b[3])[w,h]=[h,w];const t=erTiles(b,w-20,h-54);
    body=`<svg viewBox="${b.join(' ')}" style="display:block;width:${w-20}mm;height:${h-54}mm;margin-top:2mm">${erSvg(M,null,true,true)}${t.map}</svg><div class="legend" style="margin-top:3mm">${legendHtml()}</div>${t.pages}`}
  else if(tab==='dict')body=catalogTable(catalogTables());
  else if(tab==='idx'&&IXR?.length)body=indexTable(IXR);// every row, not the page on the screen
  else if(tab==='imp'&&!im.res&&im.rows?.rows?.length){[w,h]=[h,w];body=`<h2>${esc(tn(im.t))}</h2><p class="dim">Ekrandaki sayfa: ${nf(im.rows.rows.length)} kayıt. Süzgece uyan bütün kayıtlar için Excel indir.</p>${tbl(im.rows.cols,im.rows.rows.map(x=>x.v))}`}
  else{const d=$('#doc')?.cloneNode(true);if(!d||!d.innerText.trim())throw Error(tab==='yukselt'?'Rapor, yükseltme bitince ya da "Geçmiş yükseltmeler"den bir iş açılınca alınır.':'Önce bir sonuç aç');d.querySelectorAll('[data-more]').forEach(x=>x.textContent=', '+x.dataset.tip);d.querySelectorAll('.noprint,.q').forEach(x=>x.remove());d.querySelectorAll('details').forEach(x=>x.open=true);body=d.innerHTML}
  return`<!doctype html><html lang="tr"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none';style-src 'unsafe-inline'"><title>${esc(tab==='yukselt'?yk.is.d.sunucu:S.db)} - ${TABS[tab][0]}</title><style>${$('#shared').textContent}
  @page{size:${w}mm ${h}mm;margin:10mm}body{font-size:11px}.table-link{font:inherit;border:0;background:none;padding:0}code{font-size:9px}.tag{font-size:10px}table{font-size:10px}th,td{padding:4px 6px}tr,.verdict{break-inside:avoid}h2,h3,.chk>summary{break-after:avoid}thead{display:table-header-group}.scroll{overflow:visible}section{margin-bottom:22px}.tree table{font-size:8px}.tree th,.tree td{padding:2px 3px}.top{display:flex;justify-content:space-between;border-bottom:1px solid var(--line);padding-bottom:4px;margin-bottom:10px}.part{break-before:page;margin:0}</style></head>
  <body><div class="top"><b>${esc(tab==='yukselt'?yk.is.d.sunucu:S.db)} · ${TABS[tab][0]}</b><span class="dim">${new Date().toLocaleString('tr-TR')}</span></div>${body}</body></html>`}
const seg=()=>$('#paper').innerHTML=Object.keys(MM).map(k=>`<button data-p="${k}" class="${k===paper?'on':''}">${k}</button>`).join('');seg();
$('#paper').onclick=e=>{if(e.target.dataset.p){paper=e.target.dataset.p;seg()}};
$('#ob').onclick=()=>$('#menu').hidden=!$('#menu').hidden;
document.addEventListener('pointerdown',e=>{if(!e.target.closest('#out'))$('#menu').hidden=true});
document.addEventListener('keydown',e=>{if(e.key==='Escape')$('#menu').hidden=true});
$('#svg').onclick=()=>{save(new Blob([erFile()],{type:'image/svg+xml'}),erName()+'.svg');$('#menu').hidden=true};
$('#png').onclick=()=>{save(erPng,erName()+'.png');$('#menu').hidden=true};
$('#print').onclick=run(async()=>{const f=document.createElement('iframe');f.style.cssText='position:fixed;width:0;height:0;border:0';f.srcdoc=report();f.onload=()=>{f.contentWindow.onafterprint=()=>f.remove();f.contentWindow.print()};$('#menu').hidden=true;document.body.append(f)});
$('#pdf').onclick=run(async()=>{const b=$('#pdf'),html=report(),n=tab==='yukselt'?`${yk.is.d.sunucu} PostgreSQL ${yk.is.d.eski} - ${yk.is.d.yeni} yükseltme raporu.pdf`:`${S.db}-${TABS[tab][0]}.pdf`;b.disabled=true;b.textContent='Hazırlanıyor…';try{await save(()=>api('pdf',{html},1),n);$('#menu').hidden=true}finally{b.disabled=false;b.textContent='PDF indir'}});

const tip=e=>{const t=e.target.closest?.('[data-tip]'),p=$('#tip');if(!t?.dataset.tip){p.hidden=true;return}p.textContent=t.dataset.tip;p.hidden=false;const r=t.getBoundingClientRect(),w=p.offsetWidth,h=p.offsetHeight;p.style.left=Math.max(8,Math.min(r.left+r.width/2-w/2,innerWidth-w-8))+'px';p.style.top=(r.bottom+h+10>innerHeight?r.top-h-6:r.bottom+6)+'px'};
document.addEventListener('pointerover',tip);document.addEventListener('focusin',tip);document.addEventListener('focusout',()=>$('#tip').hidden=true);
document.addEventListener('click',e=>{const b=e.target.closest('[data-copy]');if(b)navigator.clipboard.writeText(b.dataset.copy).then(()=>msg('Kopyalandı'),()=>msg('Kopyalanamadı',1));if(e.target.closest('summary .q'))e.preventDefault()});
/* ---- quick find (Ctrl+K): a table with everything that can be done with it, a view, a column, a screen, an action ---- */
// what can be done with a table: screen, name, what it does, other words people use for it
const ISLER=[['er','Diyagram','İlişkili tablolarıyla göster','iliski sema cizim er bag'],['imp','Kayıtlar','Kayıtlarını aç, silinirse ne olacağını gör','bagimlilik kayit veri satir sil etki filtre'],['dict','Katalog','Şema, tahmini kayıt sayısı','kolon tablo'],
  ['idx','İndeksler','İlişki ve mekânsal kolonlarının indeksleri','index gist'],['aktar','Veri aktarımı','Bu tabloya dosyadan kayıt ekle','import iceri yukle csv excel shapefile geojson kml dosya']];
const EKRAN={er:'er iliski sema cizim foreign key',imp:'silme etki kayit veri filtre dosya metadata',dict:'tablo kolon sema kayit sayisi liste',idx:'index gist eksik',dash:'boyut saglik grafik istatistik baglanti olu kayit en buyuk',aktar:'import iceri yukle csv excel shapefile shp geojson kml dosya',yukselt:'upgrade guncelleme versiyon postgis linux ssh yedek rapor gecmis'};
function tabloIs(k,o){
  if(k==='dict'){catalog={schema:T[o].schema,query:T[o].name,page:0};return show('dict')}
  if(k==='idx'){show('idx');$('#ixq').value=tn(o);return $('#ixq').oninput()}
  sel=o;if(k==='er')er={...er,hops:1,pos:{},vb:null};
  if(k==='aktar'){if(ia?.work){show('aktar');return msg('Süren işin bitmesini bekle, sonra başka tablo seç.',1)}
    if(!ia||ia.res)ia=newIa();Object.assign(ia,{mode:'old',table:o,tgt:null,terr:'',chk:null,ek:0})}show(k)}
// the whole diagram with views, moved to this one
function viewAc(o){sel=0;er={...er,schema:'',hops:99,v:true,pos:{},vb:null};show('er');const n=M.N[o],r=$('#er').getBoundingClientRect();
  if(!n)return msg('Bu view diyagramda görünen hiçbir tablodan okumuyor.',1);er.vb=[n.x+W/2-r.width/2,n.y+n.h/2-r.height/2,r.width,r.height];$('#er').setAttribute('viewBox',er.vb.join(' '));renderEr()}
// actions that are possible right now: name, note, other words, what to do
function komutlar(){
  const bas=x=>()=>$(x).click(),ekran=TABS[tab][0],cik=[['#pdf','PDF indir','rapor cikti'],['#print','Yazdır','cikti yazici'],['#xlsx','Excel indir','cikti xlsx'],['#svg','SVG indir','cikti'],['#png','PNG indir','cikti resim']],kutu=(k,ad)=>[ad+(er[k]?' gizle':' göster'),'Diyagram','kolon view',()=>{er={...er,[k]:!er[k],pos:{},vb:null};show('er')}];
  return[...$('#out').hidden?[]:cik.filter(x=>!$(x[0]).hidden).map(([x,ad,w])=>[ad,ekran+' ekranı',w,bas(x)]),
    ['Eksik indeksler','İndeksi olmayan ilişki kolonları','index yok',()=>{show('idx');$('#ixstate').value='Yok';$('#ixstate').onchange()}],
    ['Metadata yükle',metadata.file||'Netigma dosyasındaki ilişkiler','config xml iliski',()=>{if(!$('#meta-load'))show('er');$('#meta-load').click()}],
    kutu('full','Tüm kolonları'),...S.views.length?[kutu('v','View\'ları')]:[],
    ...Object.keys(GRP).filter(g=>S.tables.some(t=>HID[t.oid]===g)).map(g=>[`${GRP[g]} tablolarını ${grpOn(g)?'gizle':'göster'}`,'Katalog, diyagram, indeks ve Pano','grup dahil',()=>{grpSet(g,!grpOn(g));show(tab)}]),
    ['Yapıyı yeniden oku','Yeni tablolar ve kolonlar görünür','yenile',bas('#reload')],
    ['İlk kurulum','Kısıtlı kullanıcılar, okuma yetkisi','yetki parola dbmanager_user dbmanager_aktarim kullanici',run(async()=>{const x=await kurulumBox({...MEM.conn,db:S.db});if(!x)return;if(x.okuyan){msg('Parola değişti, yeni parolayla gir');$('#bye').click()}else{await refresh();show(tab)}})],
    ...S.dbs.filter(d=>d!==S.db).map(d=>[d,'Veritabanına geç','veritabani degistir db',()=>{$('#dbs').value=d;$('#dbs').onchange()}]),['Çıkış','Bağlantıyı kapat','cikis',bas('#bye')]]}
function palette(ilk=''){
  // not over an open question, and not while another database opens
  if($('dialog[open]')||$('#nav').inert||!S||$('#app').hidden)return;const d=document.createElement('dialog');d.id='pal';
  d.innerHTML='<input type="search" placeholder="Tablo, kolon, ekran ya da işlem: yapı diyagram, excel…" aria-label="Tablo, kolon, ekran ya da işlem bul" spellcheck="false"><div id="palr"></div><div id="palf"><span><kbd>Enter</kbd>Aç</span><span><kbd>Ctrl Enter</kbd>Diyagramda göster</span><span><kbd>Shift Enter</kbd>Katalogda göster</span></div>';
  document.body.append(d);const inp=d.querySelector('input'),box=$('#palr'),ad=t=>[t,tn(t.oid),fold(tn(t.oid)),fold(t.name)],hep=S.tables.map(ad),view=S.views.map(ad),kom=komutlar(),kol=new Map;let hits=[],at=0;
  for(const t of VT())for(const c of t.cols){const k=fold(c.n);kol.has(k)?kol.get(k)[1]++:kol.set(k,[c.n,1])}
  // 0 the very name, 1 begins so, 2 holds every word
  const puan=(x,w,s)=>x[3]===s||x[2]===s?0:x[3].startsWith(w[0])||x[2].startsWith(w[0])?1:2;
  const ara=s=>{const w=s.split(/[\s>–-]+/).filter(Boolean),out=[],put=(p,h)=>out.push({p,i:out.length,...h}),ks=`${w.join(' ')}`;
    const isim=x=>w.every(k=>x[2].includes(k)),kacak={};
    for(const x of hep){// words that are not in the name must fit something that can be done with the table
      const kalan=w.filter(k=>!x[2].includes(k)),tam=isim(x);if(!w.length||kalan.length===w.length&&!(x[2].includes(s)))continue;
      const is=tam?ISLER:ISLER.filter(k=>kalan.every(y=>fold(k[1]+' '+k[3]).includes(y)));if(!is.length)continue;
      const g=HID[x[0].oid];if(g&&!grpOn(g)){kacak[g]=(kacak[g]||0)+1;continue}
      put(puan(x,w,s)+(tam?0:.5)+x[2].length/1e3,{o:x[0].oid,label:x[1],t:x[0],is})}
    // the best one with all that can be done with it, the others with one line each
    const tb=out.splice(0).sort((a,b)=>a.p-b.p||a.i-b.i).slice(0,40),satir=[];
    for(const [i,h] of tb.entries()){const hepsi=i===0&&h.p<2||h.is.length<ISLER.length;
      if(hepsi)for(const k of h.is)satir.push({p:h.p,o:h.o,k:k[0],label:`${h.label} – ${k[1]}`,note:k[2]});else satir.push({p:h.p+1,o:h.o,k:'imp',label:h.label,note:h.t.rows==null?'Tablo':nf(h.t.rows)+' kayıt'})}
    if(w.length)for(const x of view.filter(isim).slice(0,20))satir.push({p:puan(x,w,s)+.6,f:()=>viewAc(x[0].oid),label:x[1],note:(x[0].mat?'Materialized view':'View')+' · diyagramda göster'});
    if(s.length>1){const k=[...kol].filter(([n])=>w.every(y=>n.includes(y))).sort((a,b)=>(b[0]===s)-(a[0]===s)||a[0].length-b[0].length).slice(0,8);for(const [n,[c,a]] of k)satir.push({p:n===s?.8:2.5,f:()=>{catalog={schema:'',query:c,page:0};show('dict')},label:c,note:`Kolon · ${nf(a)} tabloda`})}
    const uy=(label,ek)=>{const f=fold(label),h=f+' '+ek;return!w.length||f===ks?.9:f.startsWith(ks)?1.2:w.every(y=>f.includes(y))?1.4:w.every(y=>h.includes(y))?2.2:9};
    for(const [k,v] of Object.entries(TABS)){const p=uy(v[0],EKRAN[k]);if(p<9)satir.push({p,f:()=>show(k),label:v[0],note:'Ekran'})}
    // after a table of that name: Enter on a few letters must not log out or open another database
    if(!w.length||s.length>2)for(const [label,note,ek,f] of kom){const p=uy(label,fold(note)+' '+ek);if(p<9)satir.push({p:(w.length?Math.max(p,1.2):p)+.05,f,label,note})}
    for(const g in kacak)satir.push({p:tb.length?8:.5,kal:1,f:()=>{grpSet(g,true);show(tab)},label:`${GRP[g]} tablolarında ${nf(kacak[g])} eşleşme${tb.length?' daha':''}`,note:'Bu tabloları göster'});
    return satir.map((h,i)=>({...h,i})).sort((a,b)=>a.p-b.p||a.i-b.i).slice(0,80)};
  const draw=()=>{hits=ara(fold(inp.value.trim()));at=Math.min(at,Math.max(0,hits.length-1));
    box.innerHTML=hits.map((h,i)=>`<button type="button" data-i="${i}" class="${i===at?'on':''}"><b>${esc(h.label)}</b><small>${esc(h.note)}</small></button>`).join('')||'<p class="dim">Bu adda tablo, kolon, ekran ya da işlem yok.</p>';
    box.querySelector('.on')?.scrollIntoView({block:'nearest'})};
  const go=(h,e)=>{const s=inp.value;d.close();d.remove();if(!h)return;if(h.kal){h.f();return palette(s)}if(h.f)return h.f();
    tabloIs(e.shiftKey?'dict':e.ctrlKey?'er':h.k,h.o)};
  inp.oninput=()=>{at=0;draw()};
  d.onkeydown=e=>{if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();at=(at+(e.key==='ArrowDown'?1:hits.length-1))%Math.max(1,hits.length);draw()}else if(e.key==='Enter'){e.preventDefault();go(hits[at],e)}};
  box.onclick=e=>{const b=e.target.closest('[data-i]');if(b)go(hits[b.dataset.i],e)};
  d.onclick=e=>{if(e.target===d)d.close()};d.onclose=()=>d.remove();d.showModal();inp.value=ilk;draw()}
document.addEventListener('keydown',e=>{if((e.ctrlKey||e.metaKey)&&!e.altKey&&e.key.toLowerCase()==='k'){e.preventDefault();palette()}});
$('#find').onclick=()=>palette();
$('#bye').onclick=run(async()=>{try{await api('logout',{is:!!MEM.yukIs})}finally{tok=sessionStorage.tok='';login()}});
$('#nav').onclick=e=>{const t=e.target.closest('[data-t]')?.dataset.t;if(t){show(t);$(`#nav [data-t="${t}"]`)?.focus()}};
$('#lq').oninput=list;$('#li').onclick=e=>{const b=e.target.closest('[data-o]');if(b){if(tab==='er')er.hops=Number(b.dataset.o)?1:99;pick(b.dataset.o);$('#choose').focus()}};
// While a database opens nothing else can be clicked into the old one; if its structure can not be read, the server goes back too.
$('#dbs').onchange=run(async()=>{const d=$('#dbs'),to=d.value,was=S.db;if(to===was)return;d.disabled=true;$('#main').innerHTML=loading('Veritabanı açılıyor');$('#nav').inert=true;
  try{await api('switch',{db:to});try{await load()}catch(e){await api('switch',{db:was}).catch(()=>{});throw e}}catch(e){d.value=was;show(tab);throw e}finally{d.disabled=false;$('#nav').inert=false}});
$('#reload').onclick=run(async()=>{const b=$('#reload');b.disabled=true;try{await refresh();INF=null;show(tab);msg('Yapı yeniden okundu')}finally{b.disabled=false}});
// the window changed size: same zoom, same corner
addEventListener('resize',()=>{const v=$('#er');if(!S||tab!=='er'||!v||!er.vb||!erW)return;const r=v.getBoundingClientRect();if(!r.width)return;const s=erW/er.vb[2];er.vb[2]=r.width/s;er.vb[3]=r.height/s;erW=r.width;v.setAttribute('viewBox',er.vb.join(' '));scheduleErRender()});
Promise.all([fetch('/api/mem').then(r=>r.json()).then(m=>{if(m&&typeof m==='object'&&!Array.isArray(m))MEM=m},()=>{}),fetch('/api/bilgi').then(r=>r.json()).then(b=>BILGI=b,()=>{})])
  .finally(()=>{if(BILGI.uyari)msg(BILGI.uyari,1);return tok?load().catch(login):login()});
