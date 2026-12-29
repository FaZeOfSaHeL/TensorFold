#!/usr/bin/env python3
"""Build a local, network-disabled iOS notebook and the equivalent ES module."""
from pathlib import Path
import base64,hashlib,json,sys
book = Path(__file__).resolve().parents[1] / "notebook"
def read(name): return (book/name).read_text('utf8')
def encode(value): return json.dumps(value,ensure_ascii=False,separators=(',',':')).replace('<','\\u003c')
payload = ('const TFLand='+encode(json.loads(read("land.json")))+'\nconst TFBase='+encode(read('Dashboard.base'))+
           '\nconst TFBookStyle='+encode(read('theme.css'))+'\n'+read('core.js')+'\n'+read('view.js')+'\n')
out=Path(sys.argv[1])
if out.suffix=='.js':
    out.write_bytes((payload+'export {TFNotebookCore,TFBase,startNotebook}\n').encode())
else:
    script = payload + """
const waiting=new Map()
let nonce=0
function request(action,args){
  return new Promise((ok,fail)=>{
    const id=++nonce
    waiting.set(id,{ok,fail})
    window.webkit.messageHandlers.notebook.postMessage({id,action,args})
  })
}
window.tfReceive=(id,reply,error)=>{
  const call=waiting.get(id)
  if(!call)return
  waiting.delete(id)
  if(error)call.fail(Error(error));else call.ok(reply)
}
startNotebook(document.getElementById('notebook'),request,window.tfStarter||{})
"""
    assert '</script' not in script.lower()
    digest=base64.b64encode(hashlib.sha256(script.encode('utf8')).digest()).decode()
    csp="default-src 'none'; script-src 'sha256-"+digest+"'; style-src 'unsafe-inline'; img-src data:; connect-src 'none'; base-uri 'none'; frame-src 'none'; form-action 'none'"
    html='<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">'
    html+='<meta http-equiv="Content-Security-Policy" content="'+csp+'"><style>html,body{margin:0;background:#0e1014}@media(prefers-color-scheme:light){html,body{background:#f4f6f7}}#notebook{display:block;min-height:100dvh}</style></head>'
    html+='<body><div id="notebook"></div><script type="module">'+script+'</script></body></html>'
    out.write_bytes(html.encode())
print(out.name,out.stat().st_size)
