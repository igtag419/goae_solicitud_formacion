(() => {
  const $ = id => document.getElementById(id);
  const grid = $('available-officers'), form = $('recruit-form'), requestPanel = $('request-panel');
  const waiting = $('waiting-panel'), accepted = $('accepted-panel'), warning = $('setup-warning');
  let activeRequest = null, pollHandle = null, startedAt = null, acceptedTransition = false;
  const localKey = 'goae_training_request_v1';
  const fmt = ms => { const s=Math.max(0,Math.floor(ms/1000)); return [Math.floor(s/3600),Math.floor(s%3600/60),s%60].map(n=>String(n).padStart(2,'0')).join(':'); };
  async function loadOfficers(){
    if(!window.GOAE.ready){grid.innerHTML='<div class="training-empty">Los perfiles disponibles aparecerán aquí cuando se conecte Supabase.</div>';warning.hidden=false;return;}
    try { const rows=await GOAE.rpc('get_available_officers'); grid.innerHTML='';
      if(!rows?.length){grid.innerHTML='<div class="training-empty">En este momento no hay oficiales disponibles. Puedes volver a consultar más tarde.</div>';return;}
      rows.forEach(o=>{const card=document.createElement('article');card.className='officer-public-card';const photo=o.photo_url||'';card.innerHTML=`<img src="${GOAE.escape(photo||'assets/cabecera-goae.webp')}" alt="Fotografía de ${GOAE.escape(o.display_name)}"><div class="officer-public-info"><strong>${GOAE.escape(o.display_name)}</strong><span><i></i> Disponible</span></div>`;grid.append(card);});
    } catch(e){grid.innerHTML='<div class="training-empty">No se pudieron cargar los oficiales. Comprueba la configuración de Supabase.</div>';console.error(e);}
  }
  function showWaiting(id, token, createdAt){
    activeRequest={id,token}; startedAt=createdAt?new Date(createdAt).getTime():Date.now(); requestPanel.hidden=true;waiting.hidden=false;accepted.hidden=true;
    const tick=()=>{$('wait-counter').textContent=fmt(Date.now()-startedAt);};tick(); if(pollHandle)clearInterval(pollHandle);pollHandle=setInterval(async()=>{tick();await checkStatus();},3500);
  }
  async function checkStatus(){if(!activeRequest||!GOAE.ready)return;try{const data=await GOAE.rpc('get_training_request',{p_request_id:activeRequest.id,p_token:activeRequest.token});if(data?.status==='accepted'||data?.status==='completed'){if(!acceptedTransition)showAccepted(data);}}catch(e){console.warn('No se pudo consultar la solicitud:',e);}}
  function showAccepted(data){acceptedTransition=true;clearInterval(pollHandle);waiting.hidden=true;accepted.hidden=false;const officer=data.officer||{};const photo=officer.photo_url||'assets/cabecera-goae.webp';$('accepted-photo-large').src=photo;$('accepted-photo-small').src=photo;$('accepted-name-large').textContent=officer.display_name||'Oficial instructor';$('accepted-name-small').textContent=officer.display_name||'Oficial instructor';accepted.classList.remove('accepted-enter');void accepted.offsetWidth;accepted.classList.add('accepted-enter');setTimeout(()=>$('accepted-next').hidden=false,3200);}
  form?.addEventListener('submit',async e=>{e.preventDefault();if(!GOAE.ready){warning.hidden=false;return;}const fd=new FormData(form);const token=crypto.randomUUID();const payload={p_recruit_name:String(fd.get('recruit_name')).trim(),p_roblox_username:String(fd.get('roblox_username')).trim(),p_token:token};const button=form.querySelector('button');button.disabled=true;button.textContent='Enviando solicitud…';try{const result=await GOAE.rpc('create_training_request',payload);const record={id:result.id||result.request_id||result,token,created_at:result.created_at||new Date().toISOString()};localStorage.setItem(localKey,JSON.stringify(record));form.reset();showWaiting(record.id,token,record.created_at);}catch(err){alert('No se pudo enviar la solicitud: '+(err.message||'Error de conexión'));}finally{button.disabled=false;button.textContent='Solicitar entrenamiento básico';}});
  $('cancel-request')?.addEventListener('click',()=>{if(!confirm('¿Quieres cancelar tu solicitud de entrenamiento?'))return;clearInterval(pollHandle);localStorage.removeItem(localKey);activeRequest=null;waiting.hidden=true;requestPanel.hidden=false;accepted.hidden=true;acceptedTransition=false;});
  async function restore(){if(!GOAE.ready)return;try{const saved=JSON.parse(localStorage.getItem(localKey)||'null');if(saved?.id&&saved?.token){activeRequest=saved;const d=await GOAE.rpc('get_training_request',{p_request_id:saved.id,p_token:saved.token});if(d?.status==='pending')showWaiting(saved.id,saved.token,saved.created_at);else if(d?.status==='accepted'||d?.status==='completed')showAccepted(d);else localStorage.removeItem(localKey);}}catch(e){console.warn(e);}}
  loadOfficers();restore();setInterval(loadOfficers,30000);
})();
