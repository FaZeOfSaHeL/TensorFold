// Data handling shared by Windows and iOS. Never evaluate YAML, query
// expressions or Markdown. All rendering uses text nodes and local drawing.
const TFNotebookCore=(()=>{
  const day=(date=new Date())=>[date.getFullYear(),String(date.getMonth()+1).padStart(2,'0'),String(date.getDate()).padStart(2,'0')].join('-')
  const norm=s=>String(s||'').toLocaleLowerCase('de').normalize('NFKD').replace(/\p{M}/gu,'').replace(/ß/g,'ss').trim()
  const leaf=path=>path.split('/').pop().replace(/\.(md|txt)$/i,'')
  const unquote=s=>s.trim().replace(/^["'](.*)["']$/,'$1')
  const allowLink=p=>!/[#^|<>{}[\]\r\n]/.test(p)
  const link=p=>allowLink(p)?'[['+p.replace(/\.md$/i,'')+']]':p
  const txt=val=>String(val??'').replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g,'').trim()
  const prop=(data,...keys)=>keys.map(k=>data[k]).find(x=>x!=null&&x!=='')||''
  const types={projects:'project',people:'person',systems:'system',concepts:'concept',sources:'source'}
  const labels={project:'Projekt',person:'Person',system:'System',concept:'Thema',source:'Quelle',output:'Bericht',meta:'Übersicht',note:'Notiz',finance:'Finanzen',place:'Ort',daily:'Tagesnotiz',task:'Aufgabe',developer:'Entwicklung',meeting:'Termin',document:'Dokument',voice:'Sprachnotiz'}
  const presets={
    note:['Idee','Gedanke','Nächster Schritt'],daily:['Tagesnotiz','Entscheidung','Beleg','Nächster Schritt','Offen'],
    project:['Projekt','Ziel','Fortschritt','Probleme','Nächster Schritt'],person:['Person','Beziehung','Kontakt','Projekte','Belege'],
    task:['Aufgabe'],meeting:['Termin','Agenda','Ergebnis','Aufgaben'],decision:['Entscheidung','Ausgangslage','Entscheidung','Beleg','Folgen'],
    developer:['Entwickler-Wiki','Repository','Fehler','Lösung','Technische Entscheidung','Tests'],
    finance:['Buchung'],place:['Ort','Beschreibung'],source:['Web Clipper','Textauswahl','Einordnung'],
    voice:['Sprachnotiz'],document:['Dokument'],output:['Bericht'],sketch:['Skizze']
  }
  function parse(row){
    const text=row.text.replace(/^\uFEFF/,'')
    const lines=text.split(/\r?\n/),end=lines[0]==='---'?lines.slice(1,151).findIndex(l=>l.trim()==='---')+1:0
    const fields=Object.create(null)
    let key=''
    for(const line of lines.slice(1,end)){
      const kv=/^([\wÄÖÜäöüß-]{1,60}):\s*(.*)$/.exec(line)
      if(kv){key=norm(kv[1]);fields[key]=unquote(kv[2]).slice(0,1200)}
      else if(key&&/^\s*-\s+/.test(line))fields[key]=((fields[key]?fields[key]+', ':'')+unquote(line.replace(/^\s*-\s+/,''))).slice(0,1200)
    }
    const body=lines.slice(end?end+1:0).join('\n')
    const title=prop(fields,'title','titel')||leaf(row.path)
    const type=norm(prop(fields,'type','typ'))||types[norm(row.path.split('/')[1])]||(/^Output\//i.test(row.path)?'output':'note')
    const aliases=(fields.aliases||fields.alias||'').replace(/[[\]"']/g,'').split(',').map(norm).filter(Boolean)
    const links=[...new Set(Array.from(text.matchAll(/\[\[([^\]|#\n]{1,400})[^\]\n]*\]\]/g),m=>m[1].trim().replace(/\.md$/i,'')))].slice(0,300)
    const tasks=[],headings=[]
    let code=false
    for(let i=end?end+1:0;i<lines.length;i++){
      const line=lines[i]
      if(/^\s*(?:\x60{3}|~~~)/.test(line)){code=!code;continue}
      if(code)continue
      if(/^#{1,6}\s/.test(line))headings.push({i,title:line.replace(/^#+\s*/,'').slice(0,110)})
      const task=/^\s*(?:[-*+]|\d+\.)\s+\[([ xX])\]\s+(.+)/.exec(line)
      if(!task)continue
      const due=/(?:📅|due::|fällig:)\s*(\d{4}-\d\d-\d\d)/i.exec(task[2])?.[1]||''
      const repeat=/(?:🔁|repeat::)\s*(?:every\s+)?(daily|weekly|monthly|yearly|day|week|month|year|täglich|wöchentlich|monatlich|jährlich)/i.exec(task[2])?.[1]||''
      tasks.push({i,line,text:task[2],done:task[1]!==' ',due,repeat,path:row.path})
    }
    const open=tasks.filter(x=>!x.done)
    const progress=tasks.length?Math.round(100*(tasks.length-open.length)/tasks.length):Math.max(0,Math.min(100,Number.parseInt(prop(fields,'progress','fortschritt'))||0))
    const status=norm(fields.status)||'unconfirmed',confidence=norm(fields.confidence)||'unconfirmed'
    const date=prop(fields,'date','datum','due','created')||day(new Date(row.mtime))
    const searchable=norm(title+' '+row.path+' '+text)
    const amountRaw=prop(fields,'amount','betrag','cost','kosten','einnahmen','ausgaben')
    const raw=amountRaw.replace(/\s|€|EUR/gi,'')
    const number=Number(raw.includes(',')?raw.replaceAll('.','').replace(',','.'):raw)
    const amount=raw&&Number.isFinite(number)&&Math.abs(number)<=1e10?Math.round(number*100):null
    const category=norm(prop(fields,'category','kategorie','kind','art'))
    const signed=amount==null?null:fields.ausgaben||/ausgabe|expense|abo|rechnung|subscription/i.test(category)?-Math.abs(amount):amount
    const currency=(prop(fields,'currency','wahrung')||'EUR').toUpperCase().slice(0,3)
    const coordinate=prop(fields,'location','ort','coordinates','koordinaten').replace(/[[\]]/g,'').split(/[,;]\s*/)
    const latitude=prop(fields,'latitude','lat')||coordinate[0],longitude=prop(fields,'longitude','lon','lng')||coordinate[1]
    const gps=latitude&&longitude&&Math.abs(Number(latitude))<=90&&Math.abs(Number(longitude))<=180?[+latitude,+longitude]:null
    const editable=!row.truncated&&!/^(?:Raw\/|(?:.*\/)?(?:agents|schema|index|overview|log)\.md$)/i.test(row.path)&&/\.md$/i.test(row.path)
    return {...row,text,lines,end,fields,body,title,type,status,confidence,aliases,links,tasks,headings,open,progress,date,searchable,signed,currency,category,gps,editable,out:[],back:[],unresolved:[]}
  }
  function graph(rows){
    const data=rows.map(parse).sort((a,b)=>b.mtime-a.mtime)
    const index=new Map()
    for(const doc of data){
      for(const key of new Set([leaf(doc.path),doc.path.replace(/\.md$/i,''),doc.title,...doc.aliases].map(norm))){
        if(index.has(key))index.set(key,null)
        else index.set(key,doc)
      }
    }
    for(const doc of data)for(const link of doc.links){
      const target=index.get(norm(link))
      if(!target){doc.unresolved.push(link);continue}
      if(target===doc||doc.out.includes(target))continue
      doc.out.push(target);target.back.push(doc)
    }
    return data
  }
  function closeWord(a,b){
    if(a===b)return true
    if(a.length<4||Math.abs(a.length-b.length)>1)return false
    let i=0
    while(i<a.length&&i<b.length&&a[i]===b[i])i++
    if(a.length===b.length)return a.slice(i+1)===b.slice(i+1)||(a[i]===b[i+1]&&a[i+1]===b[i]&&a.slice(i+2)===b.slice(i+2))
    return a.length>b.length?a.slice(i+1)===b.slice(i):a.slice(i)===b.slice(i+1)
  }
  function find(data,query){
    const tokens=norm(query).match(/\[[^[]+?\]|(?:[\w-]+:)?"[^"]+"|\S+/g)||[]
    const matches=[]
    for(const d of data){
      let rank=0,pass=true
      for(let term of tokens.slice(0,16)){
        const exclude=term.startsWith('-')
        if(exclude)term=term.slice(1)
        const pair=/^\[?([\w-]+):(.+?)\]?$/.exec(term)
        let accepted=false
        if(pair){
          const [,key,value]=pair
          const values=unquote(value).split(/\s+or\s+/i)
          if(key==='path'||key==='file')accepted=values.some(v=>norm(d.path).includes(v))
          else if(key==='task-todo'||key==='task-done')accepted=d.tasks.some(t=>t.done===(key==='task-done')&&values.some(v=>norm(t.text).includes(v)))
          else accepted=values.some(v=>norm(d.fields[key]||d[key]).includes(v))
        }else{
          const q=unquote(term)
          if(d.searchable.includes(q)){accepted=true;rank+=norm(d.title).includes(q)?12:5}
          else if(q.length>=4&&q.length<=48&&norm(d.title+' '+d.aliases.join(' ')+' '+d.body.slice(0,1800)).split(/[^\p{L}\d]+/u).some(w=>closeWord(q,w))){accepted=true;rank++}
        }
        if(exclude===accepted){pass=false;break}
      }
      if(pass)matches.push({d,rank})
    }
    return matches.sort((a,b)=>b.rank-a.rank).map(x=>x.d)
  }

  function nextDate(date,interval){
    const dt=new Date((date||day())+'T12:00:00')
    if(!Number.isFinite(+dt))throw Error('Das Datum ist ungültig.')
    if(/^(?:month|monat|year|jahr)/i.test(norm(interval))){
      const n=dt.getDate()
      dt.setDate(1);dt.setMonth(dt.getMonth()+(/^(?:year|jahr)/i.test(norm(interval))?12:1))
      const last=new Date(dt.getFullYear(),dt.getMonth()+1,0).getDate()
      dt.setDate(Math.min(last,n))
    }else dt.setDate(dt.getDate()+(/^(?:week|woch)/.test(norm(interval))?7:1))
    return day(dt)
  }
  function taskChange(d,task){
    if(!d.editable||d.lines[task.i]!==task.line)throw Error('Diese Aufgabe kann nur im Original bearbeitet werden.')
    const next=task.line.replace(/\[[ xX]\]/,task.done?'[ ]':'[x]')
    const lines=d.lines.slice()
    const changed=[next]
    if(!task.done&&task.repeat){
      const date=nextDate(task.due,task.repeat)
      const pending=task.due?task.line.replace(task.due,date):task.line+' 📅 '+date
      if(!lines.includes(pending))changed.push(pending)
    }
    lines.splice(task.i,1,...changed)
    return {path:d.path,stamp:d.stamp,kind:'task',at:task.i,old:task.line,lines:changed}
  }
  const statuses=['active','partial','unconfirmed','archived']
  function statusChange(d,status){
    if(!d.editable||!statuses.includes(status))throw Error('Status nicht verfügbar.')
    const at=d.lines.slice(0,d.end).findIndex(s=>/^status\s*:/i.test(s))
    if(at<0)throw Error('Setze zuerst das Feld status in den Obsidian-Eigenschaften.')
    return {path:d.path,stamp:d.stamp,kind:'status',at,old:d.lines[at],lines:['status: '+status]}
  }
  function confidenceChange(d,value){
    if(!d.editable||!['confirmed','mixed','impression','unconfirmed'].includes(value))throw Error('Belegstatus nicht verfügbar.')
    const at=d.lines.slice(0,d.end).findIndex(s=>/^confidence\s*:/i.test(s))
    if(at<1)throw Error('Lege zuerst die Eigenschaft confidence in der Notiz an.')
    return {path:d.path,stamp:d.stamp,kind:'confidence',at,old:d.lines[at],lines:['confidence: '+value]}
  }
  // These are comparison candidates only. Preserve both originals, never
  // infer confidence, automatically merge text or resolve a dispute.
  function conflicts(data){
    const claims=new Map(),pairs=[],seen=new Set()
    const consider=(d,key,value,excerpt)=>{
      const normalized=norm(key).replace(/\s+/g,' ')
      if(normalized.length<5||normalized.length>75||!value||!normalized.includes(' '))return
      if(!claims.has(normalized)&&claims.size>=12000)return
      const first=claims.get(normalized)
      if(!first){claims.set(normalized,{d,value,excerpt});return}
      if(first.d===d||norm(first.value)===norm(value))return
      const mark=JSON.stringify([first.d.path,d.path,normalized])
      if(seen.has(mark)||pairs.length>=60)return
      seen.add(mark)
      pairs.push({key,first,other:{d,value,excerpt}})
    }
    for(const d of data){
      if(pairs.length>=60)break
      if(!/^(?:Wiki|TensorFold|Output|Raw)\//i.test(d.path)||/\/(?:index|overview|log)\.md$/i.test(d.path))continue
      const subject=d.fields.subject||d.fields.thema||d.fields.title
      if(subject&&d.fields.status)consider(d,subject+' · Status',d.status,'status: '+d.status)
      if(subject&&d.fields.confidence)consider(d,subject+' · Belegstand',d.confidence,'confidence: '+d.confidence)
      let code=false
      for(const line of d.body.slice(0,24000).split('\n',300)){
        if(/^\s*(?:\x60{3}|~~~)/.test(line)){code=!code;continue}
        if(code)continue
        const pair=/^(?:[-*]\s+)?([\p{L}\d][\p{L}\d _-]{3,72}):\s+([^:\n]{1,250})$/u.exec(line.trim())
        if(!pair||/\b(?:passwort|kennwort|token|key|secret|pin|zugang)\b/i.test(pair[1]))continue
        consider(d,pair[1],pair[2],line.trim())
      }
    }
    return pairs
  }
  function canvas(root,selection){
    const id=()=>Array.from(crypto.getRandomValues(new Uint8Array(8)),n=>n.toString(16).padStart(2,'0')).join('')
    const data=[...new Set([root,...selection])].filter(Boolean).slice(0,32)
    const nodes=data.map((d,i)=>({id:id(),type:'file',file:d.path,x:i===0?-520:((i-1)%3)*420,y:i===0?0:Math.floor((i-1)/3)*360,width:350,height:280,color:i===0?'4':'6'}))
    const edges=nodes.slice(1).map(n=>({id:id(),fromNode:nodes[0].id,fromSide:'right',toNode:n.id,toSide:'left',label:'Bezug'}))
    return JSON.stringify({nodes,edges},null,2)
  }
  function taskText(value,due,repeat){
    return '- [ ] '+txt(value).replace(/\s+/g,' ')+(repeat?' 🔁 every '+repeat:'')+(due?' 📅 '+due:'')
  }
  function document(kind,title,body,fields={},related=[]){
    const type=({sketch:'note',decision:'concept'})[kind]||kind
    const now=day()
    const attributes={title:txt(title).slice(0,120),type,status:'active',confidence:'unconfirmed',created:now,updated:now,...fields}
    const properties=Object.entries(attributes).filter(([,v])=>v!==''&&v!=null).map(([k,v])=>{
      if(!/^[a-z_]+$/i.test(k))throw Error('Ungültige Eigenschaft.')
      return k+': '+(/^(?:created|updated|date|due)$/.test(k)&&/^\d{4}-\d\d-\d\d$/.test(v)||k==='status'?v:JSON.stringify(v))
    })
    const links=related.filter(d=>allowLink(d.path)).map(d=>link(d.path))
    return ['---',...properties,'sources: '+JSON.stringify(links),'tags: [tensorfold, wiki/'+type+']','aliases: []','---','','# '+attributes.title.replace(/\s+/g,' '),'',txt(body),'',...(links.length?['## Verknüpfungen','',...links.map(l=>'- '+l),'']:[])].join('\n')
  }
  return {day,norm,leaf,link,prop,txt,labels,presets,parse,graph,find,nextDate,taskChange,statusChange,confidenceChange,conflicts,statuses,canvas,taskText,document}
})()
