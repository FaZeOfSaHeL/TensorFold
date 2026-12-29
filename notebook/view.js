function startNotebook(mount,host,options={}){
  const c=TFNotebookCore
  const root=mount.attachShadow({mode:'closed'})
  mount.dataset.appearance=options.theme||(matchMedia('(prefers-color-scheme:light)').matches?'light':'dark')
  const doc=document
  const el=(tag,cls='',...items)=>{const e=doc.createElement(tag);if(cls)e.className=cls;e.append(...items.filter(v=>v!=null));return e}
  const section=(...v)=>el('div','stack',...v),row=(...v)=>el('div','wrap',...v),spread=(...v)=>el('div','spread',...v)
  const pane=(...v)=>el('section','pane',...v),sub=s=>el('small','',s),title=s=>el('h2','',s),tag=(s,cls='')=>el('span','tag '+cls,s)
  const label=(s,e)=>el('label','',s,e),blank=s=>el('div','blank',s),pre=s=>el('pre','',s)
  const button=(s,fn,cls='')=>{const b=el('button',cls,s);b.type='button';b.onclick=async()=>{if(b.disabled)return;b.disabled=true;try{await fn()}catch(err){notify(err.message||'Aktion nicht verfügbar.',true)}finally{b.disabled=false}};return b}
  const primary=(s,fn)=>button(s,fn,'primary')
  const input=(placeholder='',value='',type='text')=>{const i=el(type==='textarea'?'textarea':'input');if(type!=='textarea')i.type=type;i.value=value;i.placeholder=placeholder;i.setAttribute('aria-label',placeholder);return i}
  const choose=(values,selected)=>{const i=el('select');for(const opt of values){const [k,v]=Array.isArray(opt)?opt:[opt,opt];i.add(new Option(v,k))}if(selected!=null)i.value=selected;return i}
  const details=(s,...items)=>el('details','',el('summary','',s),...items)
  const shell=el('div','hub'),top=el('header','top'),nav=el('nav','tabs'),alerts=el('div','alert'),body=el('main')
  const toggleNav=button('Alle',()=>{
    const expanded=nav.classList.toggle('expanded')
    toggleNav.setAttribute('aria-expanded',String(expanded))
    toggleNav.textContent=expanded?'Weniger':'Alle'
  },'navToggle')
  toggleNav.setAttribute('aria-label','Alle Ansichten')
  root.append(el('style','',TFBookStyle),shell);shell.append(top,el('div','navRow',nav,toggleNav),alerts,body)
  alerts.setAttribute('role','status');alerts.hidden=true
  let timer,active='home',lastView='home',data=[],prefs={saved:[]},status='',name='',term='',limit=48,table=false,focus=null,filter='all',project='',compare=[],graphDoc,runId=0
  let captureDraft=null,ink=null,seed=options.start==='capture'?options.seed||'':''
  if(options.start==='find'&&options.seed)term=String(options.seed).slice(0,1200)
  const pages={home:'Übersicht',find:'Suche',project:'Projekte',task:'Aufgaben',day:'Planung',person:'Personen',check:'Zu prüfen',source:'Quellen',output:'Ergebnisse',graph:'Graph',dev:'Entwicklung',finance:'Finanzen',map:'Karte',weekly:'Wochenprüfung',capture:'Erfassen',reading:'Notiz',diff:'Vergleichen',confirm:'Vorschau',slides:'Präsentation'}
  const confidenceNames={confirmed:'Bestätigt',mixed:'Gemischt',impression:'Eindruck',unconfirmed:'Unbestätigt'}
  const statusNames={active:'Aktiv',partial:'In Arbeit',unconfirmed:'Offen',archived:'Archiviert'}
  const date=d=>new Date(d).toLocaleDateString('de-DE',{day:'2-digit',month:'short',year:'numeric'})
  let localToday=c.day()
  const oneDay=86400000
  const monday=()=>{const t=new Date(localToday+'T12:00:00');t.setDate(t.getDate()-(t.getDay()+6)%7);return c.day(t)}
  const quote=s=>String(s).replace(/[\[\]<>!{}|\r\n]/g,' ').replace(/\s+/g,' ').trim().slice(0,320)
  const template=k=>prefs.templates?.[k]||c.presets[k].slice(1).map(s=>'## '+s+'\n\n').join('\n')
  const fill=(k,dt)=>template(k).replaceAll('{{Datum}}',dt).replaceAll('{{Wochentag}}',new Date(dt+'T12:00:00').toLocaleDateString('de-DE',{weekday:'long'}))
  const projects=()=>data.filter(d=>d.type==='project'||/^Wiki\/projects\//i.test(d.path))
  const tasks=()=>data.flatMap(d=>d.tasks.map(t=>({...t,d}))).sort((a,b)=>Number(a.done)-Number(b.done)||(a.due||'z').localeCompare(b.due||'z'))
  const review=()=>data.filter(d=>/^Wiki\//i.test(d.path)&&(d.confidence!=='confirmed'||['partial','unconfirmed'].includes(d.status)))
  const report=()=>data.filter(d=>d.type==='output'||/^(?:Output|TensorFold)\//i.test(d.path))
  const selected=()=>data.filter(d=>compare.includes(d.path))
  const savePrefs=async()=>host('prefs',{text:JSON.stringify(prefs)})
  function notify(s,error=false){
    clearTimeout(timer);alerts.hidden=false
    alerts.replaceChildren(el('div',error?'hint error':'hint',s))
    timer=setTimeout(()=>alerts.hidden=true,error?8700:4800)
  }
  async function refresh(next=active){
    localToday=c.day()
    const id=++runId
    body.replaceChildren(blank('Lese lokale Notizen …'))
    try{
      const payload=await host('list',{})
      if(id!==runId)return
      name=payload.vault
      data=c.graph(payload.rows)
      if(!focus)focus=data[0]?.path
      const info=payload.prefs
      if(info)try{const v=JSON.parse(info);if(Array.isArray(v.saved))prefs=v}catch{}
      status=data.length+(data.length===1?' Datei':' Dateien')+(payload.skipped?' · '+payload.skipped+' übersprungen oder gekürzt':'')
      if(next==='initial'){
        next=options.start||prefs.start||'home'
        if((!options.start||options.start==='home')&&(prefs.routineDay===true||prefs.routineWeek===true)){
          const result=await routines()
          if(result.added){
            await refresh(next)
            notify(result.message,result.failed)
            return
          }
          if(result.failed)notify(result.message,true)
        }
      }
      if(!pages[next]||['reading','confirm','slides'].includes(next))next='home'
      go(next)
    }catch(e){body.replaceChildren(blank(e.message||'Kein Zugriff auf den ausgewählten Vault.'),button('Erneut versuchen',()=>refresh('home')))}
  }
  function frame(id,heading){
    active=id
    top.replaceChildren(el('div','brand',sub(name+' · '+status),el('h1','',heading||pages[id])),row(primary('+ Erfassen',()=>go('capture'))))
    nav.classList.remove('expanded');toggleNav.setAttribute('aria-expanded','false');toggleNav.textContent='Alle'
    nav.replaceChildren()
    for(const [key,text] of Object.entries(pages).slice(0,14)){
      const b=button(text,()=>go(key),key===id?'active':'')
      nav.append(b)
    }
    const current=nav.querySelector('.active')
    if(current)nav.scrollLeft=Math.max(0,current.offsetLeft-nav.clientWidth*.3)
    body.replaceChildren()
    if(mount.isConnected)mount.scrollIntoView({block:'start'})
  }
  function go(id){
    if(id==='capture'&&active==='capture')return
    if(!['capture','reading','diff','confirm','slides'].includes(active))lastView=active
    frame(id)
    switch(id){
      case 'home':return home()
      case 'find':return search()
      case 'project':return board()
      case 'task':return taskList()
      case 'day':return planner()
      case 'person':return listing(data.filter(d=>d.type==='person'||/^Wiki\/people\//i.test(d.path)),'person')
      case 'check':return checkEvidence()
      case 'source':return listing(data.filter(d=>d.type==='source'||/^Wiki\/sources\//i.test(d.path)),'source')
      case 'output':return listing(report(),'output')
      case 'graph':return visual()
      case 'dev':return listing(data.filter(d=>d.type==='developer'||/github\.com\/|pull request|stacktrace|bugfix|commits?|fehlerbericht|\bgguf\b/.test(d.searchable)),'developer')
      case 'finance':return money()
      case 'map':return world()
      case 'weekly':return week()
      case 'diff':return sideBySide()
      case 'capture':{
        if(captureDraft)return capture(captureDraft.kind,captureDraft)
        if(/^https:\/\/[^\s]+$/i.test(seed.trim())){
          const url=seed.trim()
          return capture('source',{values:{url},text:''})
        }
        return capture('note')
      }
      default:return go('home')
    }
  }
  function snippet(d){
    const text=d.body.replace(/<!--[\s\S]*?-->/g,'').replace(/^#+\s+.*$/gm,'').replace(/[\[\]*_>]/g,'').replace(/\s+/g,' ').trim()
    return text.slice(0,175)||(d.open.length+' offene Aufgaben')
  }
  function line(d){
    return button(el('div','grow',el('b','',d.title),sub(d.path)),()=>read(d),'rowlink')
  }
  function progress(d){
    const bar=el('div','progress',el('div'))
    bar.firstChild.style.width=d.progress+'%'
    return section(bar,spread(sub('Fortschritt '+d.progress+' %'),sub(d.open.length+' offen')))
  }
  function card(d){
    const b=button(el('div','caps',c.labels[d.type]||d.type),()=>read(d),'card')
    b.append(el('h3','',d.title),el('div','snippet',snippet(d)))
    if(d.type==='project')b.append(progress(d))
    b.append(row(tag(statusNames[d.status]||d.status,d.status==='active'?'ok':''),tag(confidenceNames[d.confidence]||d.confidence,d.confidence==='confirmed'?'ok':'gold'),d.truncated?tag('Auszug','gold'):null))
    return b
  }
  function renderList(target,items,cap=limit){
    const draw=()=>{
      target.replaceChildren()
      if(!items.length){target.append(blank('Keine passenden Einträge.'));return}
      if(table){
        const body=el('tbody')
        for(const d of items.slice(0,cap))body.append(el('tr','',el('td','',button(d.title,()=>read(d),'quiet')),el('td','',c.labels[d.type]||d.type),el('td','',statusNames[d.status]||d.status),el('td','',confidenceNames[d.confidence]||d.confidence),el('td','',d.fields.updated||'–'),el('td','',date(d.mtime)),el('td','',String(d.open.length))))
        target.append(el('div','scroll',el('table','',el('thead','',el('tr','',...['Notiz','Typ','Status','Beleglage','Stand','Geändert','Offen'].map(s=>el('th','',s)))),body)))
      }else target.append(el('div','grid',...items.slice(0,cap).map(card)))
      if(items.length>cap)target.append(button('Mehr anzeigen · '+(items.length-cap),()=>{cap+=48;draw()}))
    }
    draw()
  }
  function checkEvidence(){
    const differences=c.conflicts(data)
    if(differences.length){
      const rowFor=entry=>pane(title(entry.d.title),sub((entry.d.fields.updated||date(entry.d.mtime))+' · '+entry.d.path),pre(entry.excerpt))
      const results=section()
      for(const pair of differences.slice(0,20)){
        const comparePair=()=>{compare=[pair.first.d.path,pair.other.d.path];sideBySide()}
        results.append(pane(spread(title(pair.key),button('Beide öffnen',comparePair,'quiet')),
          el('div','twocol',rowFor(pair.first),rowFor(pair.other))))
      }
      body.append(details('Abweichende Angaben · '+differences.length,sub('Unterschiede können auch durch einen neueren Stand entstehen. Vergleiche beide Belege, bevor du die Einstufung änderst. Bis zu 20 Paare in der Vorschau.'),results))
    }
    const gaps=data.filter(d=>d.unresolved.length)
    if(gaps.length)body.append(details('Nicht aufgelöste Links · '+gaps.length,section(...gaps.slice(0,24).map(d=>pane(line(d),sub(d.unresolved.slice(0,5).join(' · ')))))))
    body.append(title('Seiten zur Prüfung'))
    listing(review())
  }
  function listing(items,kind){
    const list=section(),query=input('In dieser Ansicht suchen …')
    query.className='search'
    const switcher=button(table?'Karten':'Tabelle',()=>{table=!table;switcher.textContent=table?'Karten':'Tabelle';draw()})
    const draw=()=>renderList(list,c.find(items,query.value))
    query.oninput=draw
    body.append(spread(query,switcher,kind?button('+ '+(c.labels[kind]||'Notiz'),()=>capture(kind),'quiet'):null),list);draw()
  }
  async function routines(){
    const made=[],missed=[]
    const attempt=async(kind,day,folder,label,build)=>{
      const path='TensorFold/'+folder+'/'+day+'.md'
      if(data.some(d=>d.path===path))return
      try{
        await host('save',{name:label+' '+day,kind,date:day,stamp:'',text:build()})
        made.push(label)
      }catch{missed.push(label)}
    }
    if(prefs.routineDay===true)await attempt('daily',localToday,'Tagesnotizen','Tagesnotiz',()=>{
      const todos=tasks().filter(t=>!t.done&&t.due&&t.due<=localToday)
      const agenda=data.filter(d=>d.type==='meeting'&&d.date===localToday)
      const plan=['## Termine',...agenda.slice(0,40).map(d=>'- '+quote(d.fields.time||'')+' '+c.link(d.path)),
        '','## Heute und früher fällig',...todos.slice(0,50).map(t=>'- '+quote(t.text)+' · '+c.link(t.path))].join('\n')
      return c.document('daily','Tagesnotiz '+localToday,fill('daily',localToday)+'\n\n'+plan,{date:localToday})
    })
    const start=monday()
    if(prefs.routineWeek===true)await attempt('weekly',start,'Wochenberichte','Wochenbericht',()=>{
      const report=summary()
      return c.document('output','Wochenbericht '+start,'Stand '+localToday+' · Automatisch ausgewertet\n\n'+report.log,{date:localToday,week:start})
    })
    return {added:made.length,failed:missed.length>0,message:[made.length?'Neu · '+made.join(' und '):'',missed.length?'Schon vorhanden oder keine Schreibfreigabe · '+missed.join(', '):''].filter(Boolean).join(' · ')||'Alles aktuell.'}
  }
  const actions={
    link:['[[ ]]','Wiki-Link','[[',']]'],task:['☐','Aufgabe','- [ ] ','',true],heading:['H2','Überschrift','## ','',true],
    bold:['F','Fettdruck','**','**'],highlight:['==','Markieren','==','=='],list:['•','Liste','- ','',true],
    quote:['❞','Zitat','> ','',true],code:['‹ ›','Code','\x60','\x60'],italic:['K','Kursiv','*','*'],
    date:['Tag','Datum'],time:['Zeit','Uhrzeit'],none:['','Ausblenden']
  }
  const actionKeys=()=>Array.from({length:5},(_,i)=>{
    const key=prefs.tools?.[i]
    return Object.hasOwn(actions,key)?key:['link','task','heading','bold','date'][i]
  })
  function markdownBar(editor){
    const tools=el('div','editBar')
    tools.setAttribute('role','group');tools.setAttribute('aria-label','Markdown-Werkzeuge')
    const insert=key=>{
      const [,caption,left,right,line]=actions[key]
      const a=editor.selectionStart,b=editor.selectionEnd,content=editor.value,part=content.slice(a,b)
      const now=new Date(),date=key==='date'||key==='time'
      let prefix=left||'',suffix=right||''
      if(date)prefix=key==='date'?c.day(now):now.toLocaleTimeString('de-DE',{hour:'2-digit',minute:'2-digit'})
      if(line&&a>0&&content[a-1]!=='\n')prefix='\n'+prefix
      const inner=line&&part?part.replace(/\n(?=.)/g,'\n'+left):part
      const replacement=prefix+inner+suffix
      if(content.length+(replacement.length-(b-a))>editor.maxLength)throw Error('Kein Platz für '+caption+'.')
      editor.focus({preventScroll:true})
      editor.setRangeText(replacement,a,b,'end')
      const at=a+prefix.length
      editor.setSelectionRange(at,at+inner.length)
      editor.dispatchEvent(new Event('input',{bubbles:true}))
    }
    for(const key of new Set(actionKeys())){
      if(key==='none')continue
      const [symbol,caption]=actions[key]
      const control=button(symbol,()=>insert(key))
      control.onmousedown=e=>e.preventDefault()
      control.setAttribute('aria-label',caption+' einfügen')
      control.title=caption;control.dataset.action=key
      tools.append(control)
    }
    const hide=button('⌄',()=>editor.blur(),'flat')
    hide.setAttribute('aria-label','Tastatur schließen');hide.title='Tastatur schließen'
    tools.append(hide)
    return tools
  }
  function workspace(){
    const toggle=on=>choose([['off','Aus'],['on','Beim ersten Öffnen anlegen']],on===true?'on':'off')
    const daily=toggle(prefs.routineDay),weekly=toggle(prefs.routineWeek)
    const type=choose(Object.entries(c.presets).map(([v,[s]])=>[v,s]),'daily')
    const value=input('Eigene Markdown-Vorlage',template(type.value),'textarea')
    value.maxLength=2600;value.rows=7
    type.onchange=()=>{value.value=template(type.value)}
    const store=async(next)=>{
      const text=JSON.stringify(next)
      if(text.length>11600||new TextEncoder().encode(text).length>=23900)throw Error('Kürze die Vorlagen oder entferne eine gespeicherte Suche.')
      await host('prefs',{text});prefs=next
    }
    return details('Automatische Berichte und Vorlagen',section(
      sub('Gilt für diesen Vault auf diesem Gerät. Nur beim Öffnen der Übersicht. Schreibt pro Tag und Kalenderwoche jeweils eine neue Datei unter TensorFold, ohne bestehende Seiten zu ersetzen. Der Wochenbericht enthält lokale Auswertungen und Verweise.'),
      label('Tagesnotiz mit Terminen und Aufgaben',daily),label('Wochenprüfung ab Montag',weekly),
      button('Automatik speichern',async()=>{
        await store({...prefs,routineDay:daily.value==='on',routineWeek:weekly.value==='on'})
        notify('Auswahl gespeichert. Sie gilt ab dem nächsten Öffnen.')
      }),button('Jetzt prüfen',async()=>{
        const result=await routines()
        if(result.added)await refresh('home')
        notify(result.message,!!result.failed)
      }),title('Eigene Vorlagen'),label('Art der Notiz',type),label('Neue Einträge',value),sub('Platzhalter · {{Datum}} und {{Wochentag}}. Leerer Inhalt stellt die Standardvorlage wieder her.'),
      button('Vorlage speichern',async()=>{
        const templates={...prefs.templates}
        if(value.value.trim())templates[type.value]=value.value
        else delete templates[type.value]
        await store({...prefs,templates})
        value.value=template(type.value)
        notify('Vorlage gespeichert.')
      })))
  }
  function home(){
    const todos=tasks().filter(t=>!t.done)
    const stat=(s,n,id)=>button(el('div','stack',sub(s),el('strong','',String(n))),()=>go(id),'stat')
    const quick=input('Im Vault suchen …');quick.className='search'
    quick.onkeydown=e=>{if(e.key==='Enter'){term=quick.value;go('find')}}
    const shortcuts=Array.isArray(prefs.shortcuts)?prefs.shortcuts:['voice','document','source','daily']
    const quickBar=row(...shortcuts.filter(k=>c.presets[k]).map(k=>button(c.presets[k][0],()=>capture(k),'quiet')))
    quickBar.classList.add('quick')
    const layout=choose([['home','Übersicht'],['source','Recherche'],['weekly','Wochenprüfung'],['day','Tagesplanung'],['capture','Schnellerfassung']],prefs.start||'home')
    const picks=Array.from({length:4},(_,i)=>choose(Object.entries(c.presets).map(([k,v])=>[k,v[0]]),shortcuts[i]))
    const tools=actionKeys().map((key,i)=>{
      const s=choose(Object.entries(actions).map(([v,[,label]])=>[v,label]),key)
      s.setAttribute('aria-label','Editor-Taste '+(i+1));return s
    })
    const preference=details('Arbeitsbereich und Schnellzugriffe',section(label('Beim Öffnen',layout),el('div','fields',...picks),title('Tasten im Notizeditor'),sub('Markierten Text formatieren oder am Cursor einfügen. Doppelte Tasten erscheinen nur einmal.'),el('div','fields',...tools),button('Layout merken',async()=>{
      prefs.shortcuts=[...new Set(picks.map(x=>x.value))];prefs.start=layout.value;prefs.tools=tools.map(x=>x.value)
      await savePrefs();go('home');notify('Ansicht gespeichert.')
    })))
    body.append(row(quick,button('Suchen',()=>{term=quick.value;go('find')})),quickBar,
      el('div','stats',stat('Projekte',projects().length,'project'),stat('Offen',todos.length,'task'),stat('Zu prüfen',review().length,'check'),stat('Personen',data.filter(d=>d.type==='person').length,'person')),
      el('div','twocol',
        pane(spread(title('Nächste Schritte'),button('Alle',()=>go('task'),'flat')),...(todos.length?todos.slice(0,4).map(taskRow):[sub('Noch keine offenen Aufgaben.'),button('Aufgabe anlegen',()=>capture('task'))])),
        pane(spread(title('Zuletzt geändert'),button('Alle',()=>{term='';go('find')},'flat')),...(data.length?data.slice(0,5).map(line):[sub('Lege eine Notiz an, um loszulegen.')]))),
      row(button('Aktualisieren',()=>refresh()),button('Bases-Dashboard anlegen',()=>confirmSave('Dashboard','base',TFBase)),button('Tagesbericht',()=>go('day')),button('Dateien vergleichen',fileComparison)),
      preference,workspace(),sub('Alle Auswertungen laufen auf diesem Gerät.'+(prefs.routineDay||prefs.routineWeek?' Automatik aktiv.':' Nur Speicheraktionen ändern den Vault.')))
  }
  function search(){
    const query=input('Wörter, path:, type:, task-todo: oder [confidence:…]',term)
    query.className='search'
    const results=section(),saved=row(),count=sub('')
    let id=0
    const draw=()=>{
      id++;term=query.value.trim()
      const matches=c.find(data,term)
      count.textContent=matches.length+' Treffer · Wortlaut und Tippfehlertoleranz'
      renderList(results,matches)
    }
    const favorites=()=>{
      saved.replaceChildren()
      for(const q of prefs.saved)saved.append(row(button(q,()=>{query.value=q;draw()},'quiet'),button('×',async()=>{prefs.saved=prefs.saved.filter(x=>x!==q);await savePrefs();favorites()},'flat')))
    }
    const semantic=async()=>{
      if(!query.value.trim())return
      const token=++id
      count.textContent='Berechne Ähnlichkeit lokal …'
      const ranked=await host('related',{query:query.value.trim().slice(0,1000)})
      if(token!==id)return
      const set=new Map(data.map(d=>[d.path,d]))
      const rows=ranked.paths.map(p=>set.get(p)).filter(Boolean)
      count.textContent=rows.length+' semantische Treffer'
      renderList(results,rows)
    }
    query.oninput=draw
    body.append(row(query,button('Bedeutung',semantic,'quiet')),row(button('Suche merken',async()=>{if(!term)return;prefs.saved=[...new Set([term.slice(0,180),...prefs.saved])].slice(0,12);await savePrefs();favorites()}),
      button('Karten / Tabelle',()=>{table=!table;draw()})),saved,
      details('Beispiele und Filter',row(...['path:"Wiki/projects" task-todo:Test','[confidence:mixed OR unconfirmed]','type:person','status:active','path:Raw','-path:Raw'].map(q=>button(q,()=>{query.value=q;draw()})))),
      count,results)
    favorites();draw()
  }
  function back(){
    if(lastView==='reading'||lastView==='confirm')lastView='home'
    go(lastView)
  }
  function askAI(text,question,name='Wissensauszug'){
    return host('attach',{text:text.slice(0,32000),query:question.slice(0,1200),name:name.slice(0,90)})
  }
  function read(d){
    if(!['reading','confirm','diff','slides','capture'].includes(active))lastView=active
    frame('reading',d.title)
    focus=d.path
    const excerpt=pre(d.body),links=new Set([...d.out,...d.back])
    const selectedText=()=>{
      const selection=root.getSelection?.()||doc.getSelection()
      return selection?.toString()?.trim()||d.body
    }
    const compareNow=()=>{
      compare=[d.path,...compare.filter(p=>p!==d.path)].slice(0,2)
      if(compare.length<2){const other=[...links][0]||data.find(x=>x!==d);if(other)compare.push(other.path)}
      sideBySide()
    }
    const suggested=section()
    const findRelated=async()=>{
      const similar=await host('related',{query:(d.title+' '+d.body).slice(0,1000)})
      const matches=similar.paths.map(p=>data.find(x=>x.path===p&&x!==d)).filter(Boolean)
      suggested.replaceChildren(...(matches.length?matches.map(line):[sub('Keine weiteren Belege mit ausreichender Übereinstimmung.')]))
    }
    body.append(spread(button('‹ Zurück',back,'flat'),button('In Obsidian öffnen',()=>host('open',{path:d.path}),'quiet')),sub(d.path+' · '+date(d.mtime)),
      row(tag(c.labels[d.type]||d.type),tag(confidenceNames[d.confidence]||d.confidence,d.confidence==='confirmed'?'ok':'gold'),tag(statusNames[d.status]||d.status),d.truncated?tag('Gekürzte Ansicht','gold'):null),
      pane(excerpt,row(primary('Im Chat besprechen',()=>askAI(selectedText(),'Erkläre die ausgewählte Stelle, belege deine Aussagen und benenne offene Fragen.',d.title)),
        button('Vergleichen',compareNow),button('Als Folien',()=>slides(d))),sub('Markiere einen Abschnitt für den Chat oder übernimm den angezeigten Text.')),
      details('Eigenschaften',pre(JSON.stringify(d.fields,null,2))),
      row(button('Lokalen Graphen öffnen',()=>{graphDoc=d;go('graph')}),button('Verwandte Notizen',findRelated),button('Neue Aufgabe',()=>capture('task',{related:[d.path]}))),suggested)
    if(d.editable&&d.fields.confidence){
      const level=choose(Object.entries(confidenceNames),d.confidence)
      level.setAttribute('aria-label','Belegstatus wählen')
      const change=button('Einstufung prüfen',()=>propose(d,c.confidenceChange(d,level.value)),'quiet')
      level.onchange=()=>{change.disabled=level.value===d.confidence||!level.value}
      level.onchange()
      body.append(details('Belegstatus ändern',section(sub('Vergleiche zuvor die Originalquelle. Die Einstufung gilt für diese Seite.'),level,change)))
    }
    if(d.tasks.length)body.append(title('Aufgaben'),...d.tasks.slice(0,80).map(task=>taskRow({...task,d})))
    body.append(el('div','twocol',
      pane(title('Verweise · '+d.out.length),...d.out.slice(0,40).map(line),...d.unresolved.slice(0,10).map(p=>sub('Offen · '+p))),
      pane(title('Rückverweise · '+d.back.length),...d.back.slice(0,40).map(line))))
  }
  function fileComparison(){
    frame('diff','Dateien vergleichen')
    const docs=[null,null],views=[section(),section()]
    const render=i=>{
      const pick=button('Datei '+(i+1)+' wählen',async()=>{
        const result=await host('document',{})
        if(!result?.text)throw Error('Kein lesbarer Auszug verfügbar.')
        docs[i]=result
        render(i)
      })
      const d=docs[i]
      views[i].replaceChildren(pick,...(d?[el('h3','',d.name),d.truncated?sub('Auszug gekürzt'):sub(d.text.length.toLocaleString('de-DE')+' Zeichen'),pre(d.text)]:[blank('PDF, Bürodatei, Text oder Bild')]))
    }
    const contents=()=>{
      if(docs.some(d=>!d))throw Error('Wähle zuerst beide Dokumente.')
      return docs.map((d,i)=>'[D'+(i+1)+'] '+d.name+'\n'+d.text.slice(0,14800)).join('\n\n')
    }
    body.append(row(button('Zurück',back),primary('Unterschiede im Chat prüfen',()=>askAI(contents(),'Vergleiche [D1] mit [D2]. Nenne zu jeder Abweichung die Seitenangabe, soweit vorhanden. Prüfe Summen, Daten und Widersprüche. Weise auf fehlende Informationen hin.','Dokumentenvergleich'))),
      sub('Dokumente bleiben bis zum Wechsel der Ansicht im Speicher. Für den Chat werden bis zu 14.800 Zeichen je Dokument verwendet.'),el('div','split',...views))
    render(0);render(1)
  }

  function sideBySide(){
    frame('diff')
    const box=el('div','split'),controls=row(),sets=[]
    const list=data.map(x=>[x.path,x.title+' · '+x.path])
    if(list.length<2){body.append(blank('Wähle mindestens zwei Notizen im Vault.'),button('Zurück',back));return}
    const draw=()=>{
      const rows=sets.map(s=>data.find(x=>x.path===s.value))
      compare=rows.map(d=>d.path)
      box.replaceChildren(...rows.map(d=>pane(el('h3','',d.title),sub(d.path),row(tag(statusNames[d.status]||d.status),tag(confidenceNames[d.confidence]||d.confidence,'gold')),sub('Stand '+(d.fields.updated||date(d.mtime))),pre(d.body),button('Quelle öffnen',()=>read(d)))))
    }
    for(let i=0;i<2;i++){
      const s=choose(list,data.some(d=>d.path===compare[i])?compare[i]:list[i][0])
      s.onchange=draw;s.setAttribute('aria-label','Quelle '+(i+1));sets.push(s)
    }
    controls.append(button('Zurück',back),primary('Unterschiede im Chat prüfen',()=>{
      const docs=sets.map(s=>data.find(x=>x.path===s.value))
      if(docs[0]===docs[1])throw Error('Wähle zwei verschiedene Quellen.')
      return askAI(docs.map((d,i)=>'[N'+(i+1)+'] '+d.path+'\n'+d.text.slice(0,13000)).join('\n\n'),'Vergleiche [N1] und [N2] nach Datum, Status und Aussagen. Zitiere beide Stellen. Trenne Widersprüche, belegte Änderungen und Unklarheiten.','Quellenvergleich')
    }))
    controls.append(button('Entscheidung festhalten',()=>{
      const pair=sets.map(s=>data.find(x=>x.path===s.value))
      if(pair[0]===pair[1])throw Error('Wähle zwei verschiedene Quellen.')
      capture('decision',{name:'Quellenprüfung '+localToday,related:pair.map(d=>d.path),text:'## Vergleich\n\n'+pair.map(d=>'- '+c.link(d.path)+' · '+(d.fields.updated||date(d.mtime))).join('\n')+'\n\n## Entscheidung und Begründung\n\n\n## Offen\n'})
    }))
    body.append(controls,el('div','split',...sets),box);draw()
  }
  function slides(d){
    frame('slides',d.title)
    const chunks=d.body.split(/\n(?:---\s*\n|(?=##\s))/).map(x=>x.trim()).filter(Boolean)
    if(!chunks.length){read(d);return}
    let i=0
    const page=el('pre','slide'),count=sub('')
    const draw=()=>{page.textContent=chunks[i].replace(/^#+\s*/gm,'');count.textContent=(i+1)+' / '+chunks.length}
    const deck=()=>confirmSave('Folien '+d.title,'md',c.document('output','Folien · '+d.title,chunks.join('\n\n---\n\n'),{},[d]))
    body.append(spread(button('Zur Notiz',()=>read(d)),count,button('Folien sichern',deck)),page,spread(button('‹ Vorherige',()=>{i=Math.max(0,i-1);draw()}),button('Nächste ›',()=>{i=Math.min(chunks.length-1,i+1);draw()})));draw()
  }
  function propose(d,change){
    const from=active
    frame('confirm','Änderung prüfen')
    body.append(sub(d.path),el('div','twocol',pane(title('Vorher'),pre(change.old)),pane(title('Nachher'),pre(change.lines.join('\n')))),
      sub('Beim Speichern wird der aktuelle Dateistand geprüft. Eine Sicherung der vorherigen Fassung bleibt lokal in TensorFold.'),
      row(button('Abbrechen',()=>from==='reading'?read(d):go(from)),primary('Änderung übernehmen',async()=>{
        await host('patch',change)
        await refresh(from==='reading'?'home':from)
        if(from==='reading'){const current=data.find(x=>x.path===d.path);if(current)read(current)}
        notify('Änderung gespeichert.')
      })))
  }
  function taskRow(t){
    const tick=button(t.done?'✓':'○',()=>propose(t.d,c.taskChange(t.d,t)),'tick')
    tick.setAttribute('aria-label',t.done?'Wieder öffnen':'Abschließen');tick.disabled=!t.d.editable
    const display=t.text.replace(/(?:📅|due::|fällig:)\s*\d{4}-\d\d-\d\d/gi,'').replace(/(?:🔁|repeat::)\s*(?:every\s+)?(daily|weekly|monthly|yearly|day|week|month|year|täglich|wöchentlich|monatlich|jährlich)/gi,'').trim()
    const action=button(display||t.text,()=>read(t.d),'flat grow'+(t.done?' done':''))
    return el('div','task',tick,el('div','grow',action,sub(t.d.title+(t.d.editable?'':' · nur lesen')),t.due?el('div',!t.done&&t.due<localToday?'flag':'meta',date(t.due+'T12:00:00')+(t.repeat?' · Serie':'')):null))
  }
  function taskList(){
    const filters={all:'Offen',today:'Heute',late:'Überfällig',repeat:'Serien',done:'Erledigt'}
    const switches=el('div','switches')
    for(const [key,name] of Object.entries(filters))switches.append(button(name,()=>{filter=key;go('task')},filter===key?'active':''))
    const q=input('Aufgabe oder Seite filtern …')
    let amount=60
    const list=section(),count=sub('')
    const draw=()=>{
      const hits=tasks().filter(t=>t.done===(filter==='done')&&c.norm(t.text+' '+t.path).includes(c.norm(q.value))&&
        (filter==='today'?t.due===localToday:filter==='late'?t.due&&t.due<localToday:filter==='repeat'?t.repeat:true))
      count.textContent=hits.length+' Aufgaben'
      list.replaceChildren(...hits.slice(0,amount).map(taskRow))
      if(!hits.length)list.append(blank('Keine Aufgaben in diesem Bereich.'))
      if(hits.length>amount)list.append(button('Weitere Aufgaben',()=>{amount+=60;draw()}))
    }
    q.oninput=draw
    body.append(spread(count,primary('+ Aufgabe',()=>capture('task'))),switches,q,list);draw()
  }
  function board(){
    const columns=el('div','board'),items=projects()
    const groups=[...new Set([...c.statuses,...items.map(d=>d.status)])]
    for(const status of groups){
      const matches=items.filter(d=>d.status===status)
      const lane=el('div','lane',spread(el('b','',statusNames[status]||status),tag(String(matches.length))))
      lane.ondragover=e=>{if(c.statuses.includes(status))e.preventDefault()}
      lane.ondrop=e=>{e.preventDefault();const d=items.find(x=>x.path===e.dataTransfer.getData('text/plain'));if(d&&status!==d.status)try{propose(d,c.statusChange(d,status))}catch(err){notify(err.message,true)}}
      for(const d of matches){
        const note=card(d),pick=choose(c.statuses.map(k=>[k,statusNames[k]]),d.status)
        note.draggable=d.editable
        note.ondragstart=e=>e.dataTransfer.setData('text/plain',d.path)
        pick.disabled=!d.editable||!d.fields.status
        pick.setAttribute('aria-label','Status von '+d.title)
        pick.onchange=()=>{try{propose(d,c.statusChange(d,pick.value))}catch(err){notify(err.message,true);pick.value=d.status}}
        lane.append(section(note,pick))
      }
      columns.append(lane)
    }
    body.append(spread(sub('Fortschritt aus Aufgaben oder progress. Änderungen werden vor dem Speichern angezeigt.'),primary('+ Projekt',()=>capture('project'))),columns,
      button('Entscheidung dokumentieren',()=>capture('decision')))
  }
  function planner(){
    const when=input('Tag',localToday,'date')
    const content=section()
    const draw=()=>{
      const dt=when.value||localToday
      const events=data.filter(d=>d.date===dt&&(d.type==='meeting'||d.type==='daily'||d.fields.time))
      const todos=tasks().filter(t=>t.due===dt&&!t.done)
      const existing=data.find(d=>d.path==='TensorFold/Tagesnotizen/'+dt+'.md')
      const log=['## Termine',...events.map(d=>'- '+(d.fields.time||'')+' '+c.link(d.path)),'','## Offene Aufgaben',...todos.map(t=>'- '+quote(t.text)+' · '+c.link(t.path))].join('\n')
      content.replaceChildren(row(button(existing?'Tagesnotiz ergänzen':'Tagesnotiz anlegen',()=>capture('daily',{date:dt}),'quiet'),button('+ Termin',()=>capture('meeting',{date:dt})),button('+ Aufgabe',()=>capture('task',{date:dt}))),
        pane(title('Termine und Tagesnotizen'),...(events.length?events.sort((a,b)=>(a.fields.time||'').localeCompare(b.fields.time||'')).map(line):[sub('Keine Einträge für diesen Tag.')])),
        title('Fällige Aufgaben'),...(todos.length?todos.map(taskRow):[sub('Keine offenen Aufgaben mit diesem Datum.')]),
        row(button('Tagesbericht speichern',()=>confirmSave('Tagesbericht '+dt,'md',c.document('output','Tagesbericht '+dt,log))),button('Tag im Chat planen',()=>askAI(log,'Plane den Tag anhand der belegten Termine und offenen Aufgaben. Ergänze keine erfundenen Zeiten.'))))
    }
    when.onchange=draw
    body.append(label('Datum',when),content);draw()
  }
  function summary(){
    const recent=data.filter(d=>d.mtime>=Date.now()-7*oneDay),all=tasks(),overdue=all.filter(t=>!t.done&&t.due&&t.due<localToday)
    const upcoming=all.filter(t=>!t.done&&t.due>=localToday&&t.due<=c.day(new Date(Date.now()+7*oneDay)))
    const gaps=data.filter(d=>d.unresolved.length)
    const refs=list=>list.slice(0,75).map(d=>'- '+c.link(d.path))
    const todos=list=>list.slice(0,50).map(t=>'- '+quote(t.text)+' · '+c.link(t.path))
    const log=['## Änderungen der letzten sieben Tage',...refs(recent),'','## Überfällig',...todos(overdue),'','## Nächste sieben Tage',...todos(upcoming),'','## Belege prüfen',...refs(review()),'','## Offene Verweise',...gaps.slice(0,40).map(d=>'- '+c.link(d.path)+' → '+d.unresolved.slice(0,3).map(quote).join(', '))].join('\n')
    return {recent,overdue,upcoming,gaps,log}
  }
  function week(){
    const {recent,overdue,upcoming,gaps,log}=summary()
    body.append(row(primary('Wochenbericht sichern',()=>confirmSave('Wochenbericht '+localToday,'md',c.document('output','Wochenbericht '+localToday,log))),
      button('Bericht bearbeiten',()=>capture('output',{name:'Wochenbericht '+localToday,text:log})),
      button('Mit KI auswerten',()=>askAI(log,'Erstelle einen Wochenrückblick und priorisiere die nächsten belegten Schritte. Unterscheide offene Fragen und echte Risiken.'))),
      pane(spread(title('Überfällig'),tag(String(overdue.length),'gold')),...overdue.slice(0,16).map(taskRow)),
      pane(spread(title('Nächste sieben Tage'),tag(String(upcoming.length))),...upcoming.slice(0,16).map(taskRow)),
      el('div','twocol',pane(title('Geändert · '+recent.length),...recent.slice(0,15).map(line)),pane(title('Offene Verweise · '+gaps.length),...gaps.slice(0,15).map(line))),
      details('Vollständige Vorschau',pre(log)))
  }
  function money(){
    const amount=(n,unit)=>{try{return new Intl.NumberFormat('de-DE',{style:'currency',currency:unit}).format(n/100)}catch{return (n/100).toFixed(2)+' '+unit}}
    const bookings=data.filter(d=>d.signed!=null)
    const currencies=[...new Set(bookings.map(d=>d.currency))]
    const picker=choose([['','Alle Monate'],...new Set(bookings.map(d=>d.date.slice(0,7)).sort().reverse())],'')
    const unit=choose(currencies.length?currencies:['EUR'],currencies[0]||'EUR')
    const area=section()
    function draw(){
      const selected=bookings.filter(d=>d.currency===unit.value&&d.date.startsWith(picker.value))
      const income=selected.reduce((sum,d)=>sum+Math.max(0,d.signed),0)
      const expenses=selected.reduce((sum,d)=>sum+Math.min(0,d.signed),0)
      const subscriptions=selected.filter(d=>/abo|subscription/.test(d.category))
      const metric=(label,n)=>pane(sub(label),title(amount(n,unit.value)))
      area.replaceChildren(el('div','grid',metric('Einnahmen',income),metric('Ausgaben',expenses),metric('Saldo',income+expenses)),
        sub('Es zählen nur Einträge mit Betrag in der gewählten Währung. Abos werden pro vorhandener Buchung gezählt.'),
        spread(title('Buchungen · '+selected.length),tag('Abos · '+subscriptions.length,'purple')))
      for(const d of selected.sort((a,b)=>b.date.localeCompare(a.date)).slice(0,160)){
        area.append(button(spread(el('div','grow',el('b','',d.title),sub(d.date+' · '+d.category)),tag(amount(d.signed,d.currency),d.signed>=0?'ok':'gold')),()=>read(d),'rowlink'))
      }
      if(!selected.length)area.append(blank('Erfasse eine Buchung oder verwende die Notizfelder amount, category, currency und date.'))
    }
    unit.onchange=picker.onchange=draw
    body.append(spread(title('Finanzübersicht'),primary('+ Buchung',()=>capture('finance'))),el('div','fields',label('Monat',picker),label('Währung',unit)),area);draw()
  }
  function world(){
    const places=data.filter(d=>d.gps)
    const canvas=el('canvas'),W=1024,H=536
    canvas.width=W*2;canvas.height=H*2
    canvas.setAttribute('aria-label','Offline-Karte mit den in Notizen hinterlegten Orten')
    const g=canvas.getContext('2d')
    g.scale(2,2)
    let zoom=1,center=[0,0],pins=[]
    const xy=([x,y])=>[(x-center[0])*W/360*zoom+W/2,H/2-(y-center[1])*H/180*zoom]
    const draw=()=>{
      g.fillStyle='#101e29';g.fillRect(0,0,W,H)
      g.strokeStyle='#1f3140';g.lineWidth=.85;g.beginPath()
      for(let x=-180;x<=180;x+=30){g.moveTo(...xy([x,-90]));g.lineTo(...xy([x,90]))}
      for(let y=-90;y<91;y+=30){g.moveTo(...xy([-180,y]));g.lineTo(...xy([180,y]))}
      g.stroke()
      for(const coords of TFLand){
        g.fillStyle='#315254';g.strokeStyle='#497270';g.beginPath()
        for(let i=0;i<coords.length;i++){const point=xy(coords[i]);if(i===0)g.moveTo(...point);else g.lineTo(...point)}
        g.closePath();g.fill();g.stroke()
      }
      pins=places.map((d,i)=>({point:xy([d.gps[1],d.gps[0]]),d,i}))
      for(const {point:[x,y],i} of pins){
        g.fillStyle='#67eec9';g.strokeStyle='#0c332d';g.lineWidth=2;g.beginPath();g.arc(x,y,15,0,Math.PI*2);g.fill();g.stroke()
        g.font='bold 17px sans-serif';g.textAlign='center';g.fillStyle='#10231d';g.fillText(String(i+1),x,y+6)
      }
    }
    canvas.onclick=e=>{
      const rect=canvas.getBoundingClientRect(),x=(e.clientX-rect.x)*W/rect.width,y=(e.clientY-rect.y)*H/rect.height
      const hit=pins.map(p=>({...p,dist:Math.hypot(p.point[0]-x,p.point[1]-y)})).sort((a,b)=>a.dist-b.dist)[0]
      if(hit?.dist<36)read(hit.d)
      else{center=[center[0]+(x-W/2)*360/W/zoom,center[1]-(y-H/2)*180/H/zoom];zoom=Math.min(32,zoom*2);draw()}
    }
    body.append(spread(sub('Lokale Karte · '+places.length+' Orte'),primary('+ Ort',()=>capture('place'))),canvas,
      spread(row(button('−',()=>{zoom=Math.max(1,zoom/2);if(zoom===1)center=[0,0];draw()}),button('+',()=>{zoom=Math.min(32,zoom*2);draw()}),button('Welt',()=>{zoom=1;center=[0,0];draw()})),sub('Landumrisse · Natural Earth')),
      sub('Tippe auf eine Markierung für die Notiz oder auf die Karte zum Vergrößern. Die Felder latitude und longitude bzw. location: [Breite, Länge] bestimmen den Ort.'))
    places.forEach((d,i)=>body.append(spread(button((i+1)+' · '+d.title,()=>read(d),'flat'),button('Zentrieren',()=>{center=[d.gps[1],d.gps[0]];zoom=12;draw()},'quiet'))))
    draw()
  }
  function visual(){
    let center=data.find(d=>d.path===(graphDoc?.path||focus))||data.find(d=>d.out.length)||data[0]
    if(!center){body.append(blank('Füge verlinkte Notizen hinzu.'));return}
    const picker=choose(data.map(d=>[d.path,d.title+' · '+d.path]),center.path)
    picker.onchange=()=>{graphDoc=data.find(d=>d.path===picker.value);go('graph')}
    const links=[...new Set([...center.out,...center.back])]
    const visible=links.slice(0,12)
    const svg=(tag,attr={})=>{
      const e=doc.createElementNS('http://www.w3.org/2000/svg',tag)
      for(const [key,val] of Object.entries(attr))e.setAttribute(key,val)
      return e
    }
    const graph=svg('svg',{viewBox:'0 0 760 526','aria-label':'Lokaler Wissensgraph'})
    const positions=visible.map((d,i)=>{
      const a=i/visible.length*Math.PI*2-Math.PI/2
      return {x:380+246*Math.cos(a),y:263+206*Math.sin(a),d}
    })
    for(const {x,y,d} of positions)graph.append(svg('line',{x1:380,y1:263,x2:x,y2:y,stroke:center.out.includes(d)?'#469588':'#685992','stroke-width':3}))
    for(const {x,y,d} of [...positions,{x:380,y:263,d:center}]){
      const shape=svg('g',{transform:'translate('+x+','+y+')',tabindex:'0',role:'button','aria-label':d.title})
      shape.style.cursor='pointer'
      const color=d===center?'#72ebc6':center.out.includes(d)?'#99dbd5':'#c6adff'
      const text=svg('text',{x:0,y:33,fill:'#f6f7fb','font-size':19,'text-anchor':'middle'})
      text.textContent=d.title.length>15?d.title.slice(0,14)+'…':d.title
      shape.append(svg('circle',{r:d===center?19:12,fill:color}),text)
      shape.onclick=()=>{if(d===center)return read(d);graphDoc=d;go('graph')}
      shape.onkeydown=e=>{if(e.key==='Enter')shape.onclick()}
      graph.append(shape)
    }
    const choices=choose(data.filter(d=>d!==center&&!links.includes(d)).slice(0,800).map(d=>[d.path,d.title]))
    const exported=[...links]
    const add=button('Weitere Karte hinzufügen',()=>{
      const d=data.find(x=>x.path===choices.value)
      if(!d||exported.includes(d)||exported.length>=31)return
      exported.push(d);extra.append(tag(d.title))
    })
    const extra=row()
    body.append(label('Ausgangspunkt',picker),graph,spread(row(tag(center.out.length+' Verweise','ok'),tag(center.back.length+' Rückverweise','purple')),button('Notiz öffnen',()=>read(center))),
      sub('Der Graph zeigt bis zu zwölf direkte Nachbarn. Tippe auf einen Knoten, um ihn ins Zentrum zu rücken.'),
      details('Plan erweitern',section(choices,add,extra)),
      primary('Als Obsidian Canvas anlegen',()=>confirmSave('Plan '+center.title,'canvas',c.canvas(center,exported))),
      ...links.slice(0,30).map(line))
  }
  function confirmSave(name,kind,text,extra={}){
    const from=active
    frame('confirm','Speichern prüfen')
    const cancel=()=>{if(from==='capture')capture(captureDraft?.kind||'note',captureDraft||{});else if(from==='slides'&&data.some(d=>d.path===focus))read(data.find(d=>d.path===focus));else go(from)}
    const info=kind==='daily'?'Tagesnotiz anlegen oder ergänzen':kind==='base'?'Dashboard im Vault anlegen':kind==='canvas'?'Canvas im Ordner TensorFold anlegen':'Neue Markdown-Notiz unter TensorFold anlegen'
    body.append(title(name),sub(info),pre(text),row(button('Zurück',cancel),primary('Im Vault speichern',async()=>{
      const result=await host('save',{name:name.slice(0,96),kind,text,...extra})
      captureDraft=null;ink=null;seed=''
      await refresh('home')
      notify('Gespeichert · '+result.path)
    })))
  }
  function capture(kind='note',draft={}){
    if(!Object.hasOwn(c.presets,kind))kind='note'
    if(!['capture','reading','confirm','diff','slides'].includes(active))lastView=active
    frame('capture')
    const choices=choose(Object.entries(c.presets).map(([v,[s]])=>[v,s]),kind)
    const name=input('Titel',draft.name||'')
    const date=input('Datum',draft.date||localToday,'date')
    let defaults=fill(kind,date.value)
    date.onchange=()=>{if(!date.value)return;const next=fill(kind,date.value);if(text.value===defaults)text.value=next;defaults=next;stash()}
    const text=input('Inhalt oder Textauswahl …',draft.text??(seed||defaults),'textarea')
    text.rows=8;name.maxLength=120;text.maxLength=120000
    const saved={}
    const fields=el('div','fields')
    const value=(key,caption,initial='',type='text',list=null)=>{
      const val=draft.values?.[key]??initial
      const control=list?choose(list,val):input(caption,val,type)
      saved[key]=control;fields.append(label(caption,control));return control
    }
    const selected=new Set(draft.related||[])
    const references=choose([['','Mit einer bestehenden Notiz verknüpfen'],...data.filter(d=>!d.path.startsWith('Raw/')).map(d=>[d.path,d.title+' · '+d.path])],'')
    const related=row()
    const draw=()=>{
      related.replaceChildren(...data.filter(d=>selected.has(d.path)).map(d=>button(d.title+' ×',()=>{selected.delete(d.path);draw()},'quiet')))
    }
    references.onchange=()=>{if(references.value&&selected.size<12)selected.add(references.value);references.value='';draw()};draw()
    if(kind==='finance'){
      const amount=value('amount','Betrag','','text');amount.inputMode='decimal'
      value('category','Art','Ausgabe','text',['Ausgabe','Einnahme','Rechnung','Abo'])
      value('currency','Währung','EUR','text',['EUR','CHF','USD','GBP','ALL'])
      value('due','Fällig am','','date')
    }
    if(kind==='person'){value('aliases','Weitere Namen');value('relationship','Beziehung')}
    if(kind==='developer')value('repo','Repository oder Issue')
    if(kind==='meeting')value('time','Uhrzeit','09:00','time')
    if(kind==='place'){
      value('latitude','Breitengrad').inputMode='decimal'
      value('longitude','Längengrad').inputMode='decimal'
    }
    if(kind==='task'){
      value('repeat','Wiederholung','','',[['','Einmalig'],['day','Täglich'],['week','Wöchentlich'],['month','Monatlich'],['year','Jährlich']])
    }
    if(kind==='project'){value('progress','Fortschritt in %','0','number');value('repository','Repository')}
    if(kind==='source'){value('url','Original-URL','','url');value('published','Veröffentlicht am','','date')}
    const values=()=>Object.fromEntries(Object.entries(saved).map(([k,v])=>[k,v.value.trim()]))
    const stash=()=>{captureDraft={name:name.value,text:text.value,date:date.value,kind,values:values(),related:[...selected]}}
    choices.onchange=()=>{stash();capture(choices.value,{...captureDraft,values:{},text:text.value===defaults?'':text.value||undefined,...(text.value===defaults?{text:undefined}:{})})}
    const use=(type,caption)=>button(caption,async()=>{
      const result=await host(type,{})
      if(!result?.text)throw Error('Kein lesbarer Text übernommen.')
      if(!name.value&&result.name)name.value=result.name.slice(0,120)
      const content=text.value===defaults?'':text.value
      text.value=(content+(content?'\n\n':'')+result.text).slice(0,120000)
      if(result.truncated||content.length+result.text.length>120000)notify('Auszug gekürzt. Prüfe den Inhalt vor dem Speichern.')
      stash()
    },'quiet')
    const build=()=>{
      stash()
      let heading=c.txt(name.value),body=c.txt(text.value)
      const metadata={date:date.value,...values()}
      if(!/^\d{4}-\d\d-\d\d$/.test(metadata.date))throw Error('Wähle ein gültiges Datum.')
      if(kind==='task'){
        if(!heading&&!body)throw Error('Beschreibe die Aufgabe.')
        heading=heading||body.slice(0,72)
        body=c.taskText(heading,date.value,metadata.repeat)+(body&&body!==heading?'\n\n'+body:'')
        metadata.due=date.value
      }
      if(kind==='finance'){
        const raw=metadata.amount
        if(!/^\d+(?:[,.]\d{1,2})?$/.test(raw)||Number(raw.replace(',','.'))>1e10)throw Error('Betrag ohne Tausendertrennzeichen eingeben, z. B. 12,99.')
        metadata.amount=Number(raw.replace(',','.'))
      }
      if(kind==='project'){
        if(!/^\d{1,3}$/.test(metadata.progress)||+metadata.progress>100)throw Error('Fortschritt zwischen 0 und 100 eingeben.')
        metadata.progress=Number(metadata.progress)
      }
      if(kind==='place'){
        for(const [key,max] of [['latitude',90],['longitude',180]]){
          const n=metadata[key].replace(',','.')
          if(!/^-?\d+(?:\.\d+)?$/.test(n)||Math.abs(+n)>max)throw Error('Koordinaten in Dezimalgrad eingeben.')
          metadata[key]=Number(n)
        }
      }
      if(kind==='source'){
        let url
        try{url=new URL(metadata.url)}catch{}
        if(!url||url.protocol!=='https:'||url.username||url.password||/[?&](?:token|key|auth|secret|signature|code|password)=/i.test(url.search))throw Error('Verwende einen öffentlichen HTTPS-Link ohne Zugangsdaten.')
        metadata.retrieved=localToday
        body='Original <'+url.href+'>\n\nAbgerufen am '+localToday+'\n\n'+body
      }
      if(kind==='daily')heading='Tagesnotiz '+date.value
      if(kind==='sketch'&&!ink)throw Error('Zeichne zuerst etwas auf die Fläche.')
      if(!heading)heading=(body!==defaults.trim()?body.replace(/^[#\s]+/,'').split('\n')[0].trim().slice(0,80):'')||''
      if(!heading)throw Error('Gib der Notiz einen Titel.')
      const refs=data.filter(d=>selected.has(d.path))
      const file=c.document(kind,heading,body,metadata,refs)
      return {heading,file,body,refs}
    }
    const save=()=>{
      const {heading,file,body,refs}=build()
      if(kind==='daily'){
        const path='TensorFold/Tagesnotizen/'+date.value+'.md'
        const current=data.find(d=>d.path===path)
        const append=current?'\n\n## Ergänzung '+new Date().toLocaleTimeString('de-DE',{hour:'2-digit',minute:'2-digit'})+'\n\n'+body+'\n'+refs.map(d=>c.link(d.path)).join('\n')+'\n':file
        return confirmSave(heading,'daily',append,{date:date.value,stamp:current?.stamp||''})
      }
      return confirmSave(heading,'md',file,kind==='sketch'?{png:ink}:undefined)
    }
    top.lastElementChild.replaceChildren(primary('Vorschau',save))
    body.append(el('div','fields',label('Vorlage',choices),label(kind==='task'?'Fällig am':'Datum',date)))
    if(kind!=='daily')body.append(label(kind==='task'?'Aufgabe':'Titel',name))
    if(fields.childNodes.length)body.append(fields)
    if(kind==='sketch'){
      const sketch=el('canvas'),g=sketch.getContext('2d')
      sketch.width=960;sketch.height=540
      const clear=()=>{g.fillStyle='#12212b';g.fillRect(0,0,960,540);ink=null}
      if(ink){const image=new Image();image.onload=()=>g.drawImage(image,0,0);image.src='data:image/png;base64,'+ink}
      else clear()
      let point
      const position=e=>{const r=sketch.getBoundingClientRect();return [(e.clientX-r.left)*960/r.width,(e.clientY-r.top)*540/r.height]}
      sketch.onpointerdown=e=>{sketch.setPointerCapture(e.pointerId);point=position(e)}
      sketch.onpointermove=e=>{if(!point)return;g.beginPath();g.moveTo(...point);point=position(e);g.lineTo(...point);g.lineWidth=5;g.strokeStyle='#a1f2de';g.lineCap='round';g.stroke()}
      sketch.onpointerup=sketch.onpointercancel=()=>{point=null;ink=sketch.toDataURL('image/png').split(',')[1]}
      body.append(sketch,button('Zeichnung leeren',clear,'flat'))
    }
    if(kind==='source'){
      const preview=section()
      const request=button('Webseite einlesen',()=>{
        const target=saved.url.value.trim()
        let url
        try{url=new URL(target)}catch{}
        if(!url||url.protocol!=='https:'||url.username||url.password||/[?&](?:token|key|auth|secret|signature|code|password)=/i.test(url.search))throw Error('Gib zuerst einen öffentlichen HTTPS-Link ohne Zugangsdaten ein.')
        const confirm=primary('Jetzt abrufen',async()=>{
          if(target!==saved.url.value.trim())throw Error('URL geändert. Bitte noch einmal prüfen.')
          const response=await host('clip',{query:target})
          if(!text.isConnected||target!==saved.url.value.trim())return
          if(!response?.text)throw Error('Kein lesbarer Text verfügbar.')
          const article=pre(response.text),take=button('Auswahl oder ganzen Auszug übernehmen',()=>{
            if(target!==saved.url.value.trim())throw Error('URL geändert. Seite neu laden.')
            const selected=(root.getSelection?.()||doc.getSelection())?.toString()?.trim()
            const clip=(selected&&response.text.includes(selected)?selected:response.text).slice(0,52000)
            const safe=clip.replace(/[\[\]<>!{}|]/g,' ').replace(/[\u0000-\u001f]/g,' ').replace(/\s+/g,' ').trim()
            if(!name.value)name.value=(response.title||url.hostname).slice(0,120)
            if(!saved.published.value&&response.published)saved.published.value=response.published.slice(0,10)
            const content=text.value===defaults?'':text.value
            text.value=(content+(content?'\n\n':'')+'## Textauswahl\n\n> '+safe+'\n\n## Einordnung\n\n').slice(0,120000)
            stash();notify('Auszug übernommen. Du kannst weitere Passagen markieren.')
          },'quiet')
          preview.replaceChildren(el('h3','',response.title||url.hostname),sub('Nur öffentlich lesbarer Text · bis zu 52.000 Zeichen. Markiere eine Passage oder übernimm den Auszug.'),article,row(take,button('Auswahl schließen',()=>preview.replaceChildren())))
        })
        preview.replaceChildren(pane(sub('Einmalige Anfrage an die angezeigte Website. Keine anderen Notizfelder werden übermittelt.'),pre(target),row(button('Abbrechen',()=>preview.replaceChildren()),confirm)))
      })
      body.append(sub('Markierte Textstelle aus Safari oder dem PC-Browser einfügen oder einen öffentlichen HTTPS-Link abrufen.'),request,preview)
    }
    body.append(row(use('voice','Diktieren'),use('document','Datei oder Bild'),use('scan','Scannen')),
      el('div','editorWrap',label(kind==='source'?'Textauswahl und Einordnung':'Inhalt',text),markdownBar(text)),references,related,row(button('Zurück',back),
      button('Im Chat auswerten',()=>{const v=build();return askAI(v.file,'Fasse den Beleg zusammen, trenne Fakten von Annahmen und nenne nächste Schritte.',v.heading)}),primary('Vorschau',save)))
    for(const ctrl of [name,text,date,...Object.values(saved)])ctrl.oninput=stash
  }
  refresh('initial')
  return {refresh}
}
