const healthGroups = /* HEALTH_CHECKS */;
let healthResults=[];
function healthSheets(){
  if(!healthResults.length)throw Error('Önce bir analiz çalıştırın.');
  return healthResults.map(({title,cols,rows,note})=>[title,[cols,...rows,...(note?[[note]]:[])]]);
}

function showingIndexTable(){
  return $('#health-index')?.offsetParent!=null;
}

function openHealthIndexes(){
  if(tab!=='health')show('health');
  $('#health-edit').click();
  $('#health-search').value='';
  $('#health-search').oninput();
  $('#health-categories [data-group="indexes"]').click();
  $('#health-index').scrollIntoView({block:'nearest'});
}

function healthView(){
  IXR=null;
  const database=S;
  const spatial=[...new Map(S.spatial.map(g=>[g.oid,g.schema+'.'+g.table]))];
  const checks=healthGroups.flatMap(group=>group.checks);
  $('#main').innerHTML=`
    <div id="health-panel">
      <div class="bar" id="health-bar">
        <input type="search" id="health-search" placeholder="Tüm analizlerde ara" aria-label="Tüm analizlerde ara">
        <button id="health-all">Tümünü seç (${checks.length})</button>
        <button class="txt" id="health-clear">Seçimi temizle</button>
        <button id="health-edit" hidden>‹ Analiz seçimine dön</button>
        <button id="health-results" hidden>Sonuçları göster</button>
        <span class="sp"></span>
        <span id="health-status" role="status"></span>
        <button id="health-stop" hidden>İptal</button>
        <button class="go" id="health-run">Çalıştır</button>
      </div>
      <div id="health-options">
        <div id="health-ws" class="card pad" hidden>
          <strong>Netcad Workspace</strong>
          <label>Auth veritabanı <select id="health-auth">${opts([['','Seçin'],...S.dbs.map(d=>[d,d])],'')}</select></label>
          <label>İdari sınır <select id="health-boundary">${opts([['','Seçin'],...spatial],'')}</select></label>
        </div>
        <details id="health-geo" class="card pad" hidden open><summary>Geometri tabloları</summary>
          <input id="health-filter" type="search" placeholder="Tablo ara" aria-label="Geometri tablosu ara">
          <button id="health-select-tables">Görünenleri seç</button>
          <div>${spatial.map(([oid,name])=>`<label><input name="geo" type="checkbox" value="${oid}"> ${esc(name)}</label>`).join('')||'Mekânsal tablo bulunamadı.'}</div>
        </details>
        <div class="health-layout card">
          <nav id="health-categories" aria-label="Analiz grupları">
            ${healthGroups.map(g=>`<button data-group="${g.id}"><b>${esc(g.title)}</b>
              <small>${g.checks.length} analiz<span></span></small></button>`).join('')}
          </nav>
          <div id="health-list">
            <p id="health-empty" hidden>Aramanızla eşleşen analiz yok.</p>
            ${healthGroups.map(g=>`<section class="health-group" data-id="${g.id}">
              <div class="health-head">
                <h2>${esc(g.title)}</h2>
                <label><input type="checkbox" class="health-group-select"> <span>Grubu seç</span></label>
              </div>
              ${g.checks.map(c=>`<label class="health-check" data-filter="${esc(fold(g.title+' '+c.title+' '+c.id+' '+c.description))}">
                <input type="checkbox" value="${c.id}" name="check">
                <span>${esc(c.title)} ${q(c.description)}</span>
              </label>`).join('')}
              ${g.id==='indexes'?`<div class="health-head"><h2>İlişki ve geometri indeksleri</h2></div><div id="health-index"></div>`:''}
            </section>`).join('')}
          </div>
        </div>
      </div>
    </div><div id="doc" hidden></div>`;
  const panel=$('#health-panel'),doc=$('#doc'),start=$('#health-run'),stop=$('#health-stop'),status=$('#health-status');
  const boxes=$$('#health-panel [name=check]'),groups=$$('.health-group'),buttons=$$('#health-categories button');
  const chosen=()=>boxes.filter(b=>b.checked).map(b=>b.value);
  const search=$('#health-search'),edit=$('#health-edit'),results=$('#health-results');
  let active=0,summary='',running=false;

  function update(){
    const ids=chosen();
    groups.forEach((group,i)=>{
      const items=[...group.querySelectorAll('[name=check]')],n=items.filter(b=>b.checked).length;
      buttons[i].querySelector('small span').textContent=n?` · ${n} seçili`:'';
      const visible=items.filter(b=>!b.closest('label').hidden);
      const count=visible.filter(b=>b.checked).length;
      const box=group.querySelector('.health-group-select');
      box.checked=count>0&&count===visible.length;
      box.indeterminate=count>0&&count<visible.length;
      box.nextElementSibling.textContent=visible.length===items.length?'Grubun tümünü seç':`Eşleşenleri seç (${visible.length})`;
    });
    $('#health-ws').hidden=!ids.some(id=>id.startsWith('ws_'));
    $('#health-geo').hidden=!ids.includes('geometry_control');
    start.disabled=!ids.length||running;
    $('#health-clear').disabled=!ids.length;
    if(doc.hidden)status.textContent=ids.length?`${ids.length} analiz seçildi`:'Analiz seçilmedi';
  }

  function selectGroup(i){
    active=i;
    buttons.forEach((b,j)=>b.setAttribute('aria-pressed',String(j===i)));
    groups.forEach((g,j)=>g.hidden=j!==i);
    $('#health-empty').hidden=i!==-1;
    if(groups[i]?.dataset.id==='indexes'&&!$('#ixq'))indexView();
  }

  function showResults(show){
    $('#health-options').hidden=show;
    doc.hidden=!show;
    for(const control of [search,$('#health-all'),$('#health-clear'),start])control.hidden=show;
    edit.hidden=!show||running;
    results.hidden=show||!healthResults.length;
    stop.hidden=!running;
    if(show)status.textContent=summary;
    else update();
    $('#main').scrollTop=0;
  }

  edit.onclick=()=>{if(!running)showResults(false)};
  results.onclick=()=>showResults(true);
  buttons.forEach((button,i)=>button.onclick=()=>selectGroup(i));
  $('#health-all').onclick=()=>{boxes.forEach(b=>b.checked=true);update()};
  $('#health-clear').onclick=()=>{boxes.forEach(b=>b.checked=false);update()};
  panel.onchange=e=>{
    if(e.target.matches('.health-group-select')){
      for(const b of groups[active].querySelectorAll('label:not([hidden]) [name=check]'))b.checked=e.target.checked;
    }
    update();
  };
  search.oninput=()=>{
    const term=fold(search.value.trim());
    groups.forEach((group,i)=>{
      const labels=[...group.querySelectorAll('[data-filter]')];
      for(const label of labels)label.hidden=!label.dataset.filter.includes(term);
      buttons[i].hidden=labels.every(l=>l.hidden);
    });
    selectGroup(buttons[active]&&!buttons[active].hidden?active:buttons.findIndex(b=>!b.hidden));
    update();
  };
  selectGroup(0);

  $('#health-filter').oninput=e=>{
    for(const l of $$('#health-geo label'))l.hidden=!fold(l.textContent).includes(fold(e.target.value));
  };
  $('#health-select-tables').onclick=()=>{
    for(const b of $$('#health-geo label:not([hidden]) input'))b.checked=true;
  };
  update();
  let stopped=false;
  stop.onclick=()=>{stopped=true;status.textContent='Bu kontrolden sonra duracak';stop.disabled=true};
  start.onclick=async()=>{
    const ids=chosen(),queue=checks.filter(c=>ids.includes(c.id));
    const params={db:database.db,auth:$('#health-auth').value,boundary:+$('#health-boundary').value||null,tables:$$('#health-geo input:checked').map(b=>+b.value)};
    stopped=false;
    running=true;
    stop.disabled=false;
    showResults(true);
    doc.replaceChildren();
    healthResults=[];
    let failed=0;
    for(const check of queue){
      if(stopped||!panel.isConnected||database!==S)break;
      status.textContent=`Analiz ${healthResults.length+1} / ${queue.length} · ${check.title}`;
      let result;
      try{result=await api('analysis',{id:check.id,...params})}
      catch(error){failed++;result={cols:['Hata'],rows:[],note:error.message,error:true}}
      if(!panel.isConnected||database!==S)return;
      healthResults.push({title:check.title,...result});
      const item=document.createElement('details');
      item.className='card pad health-result';
      item.open=queue.length===1||!!result.error;
      item.innerHTML=`<summary>${esc(check.title)} · ${result.error?'Çalıştırılamadı':nf(result.rows.length)+' satır'}</summary>
        ${result.note?`<p class="health-note">${esc(result.note)}</p>`:''}
        <div class="scroll"></div>`;
      doc.append(item);
      const scroll=item.querySelector('.scroll');
      const draw=()=>{scroll.innerHTML=tbl(result.cols,result.rows)};
      let ascending=true;
      scroll.onclick=e=>{
        const th=e.target.closest('th');
        if(!th)return;
        const i=th.cellIndex,order=ascending?1:-1;
        result.rows.sort((a,b)=>order*String(a[i]??'').localeCompare(String(b[i]??''),'tr',{numeric:true}));
        ascending=!ascending;
        draw();
      };
      if(result.rows.length)draw();
    }
    if(!panel.isConnected)return;
    running=false;
    summary=`${stopped?'Durduruldu · ':''}${healthResults.length-failed} analiz tamamlandı · ${failed} hata`;
    showResults(true);
  };
}
