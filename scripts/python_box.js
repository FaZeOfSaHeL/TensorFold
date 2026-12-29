// The only native endpoint is in this outer document. Python never receives a
// reference to it. Each execution has a fresh opaque-origin iframe and worker.
(() => {
  "use strict";
  const nonce = document.currentScript.nonce;

  function sandbox() {
    function pythonWorker() {
      const send = self.postMessage.bind(self);
      self.onmessage = async function ({data: {code, wasm, stdlib, lock}}) {
        self.onmessage = null;
        const cap = 32768;
        let output = "", error = "";
        const append = s => { output = (output + s).slice(0, cap); };
        const warn = s => { error = (error + s).slice(0, cap); };
        const offline = () => { throw new Error("Offline"); };
        // Never forward requests. Only these two in-memory buffers exist.
        const root = "https://offline.invalid/";
        const local = async url => {
          url = String(url);
          if (url === root + "pyodide.asm.wasm")
            return new Response(wasm, {headers: {"Content-Type": "application/wasm"}});
          if (url === root + "python_stdlib.zip") return new Response(stdlib);
          return offline();
        };
        try {
          for (const key of ["XMLHttpRequest", "Worker", "SharedWorker", "WebSocket", "WebTransport",
                             "EventSource", "RTCPeerConnection", "BroadcastChannel", "importScripts",
                             "indexedDB", "caches", "postMessage", "fetch"]) {
            Object.defineProperty(self, key, {value: key === "fetch" ? local : undefined});
          }
          const py = await loadPyodide({
            indexURL: root, packageBaseUrl: root, createPyodideModule,
            lockFileContents: new TextDecoder().decode(lock),
            jsglobals: Object.create(null), stdin: () => null,
            stdout: () => {}, stderr: () => {}
          });
          wasm = stdlib = lock = null;
          const out = new TextDecoder(), err = new TextDecoder();
          py.setStdout({write(bytes) {
            if (output.length < cap) append(out.decode(bytes, {stream:true}));
            return bytes.length;
          }});
          py.setStderr({write(bytes) {
            if (error.length < cap) warn(err.decode(bytes, {stream:true}));
            return bytes.length;
          }});
          send({started:true});
          const result = py.runPython(code);
          py.runPython("import sys as _tf_sys; _tf_sys.stdout.flush(); _tf_sys.stderr.flush();");
          append(out.decode());
          warn(err.decode());
          if (result !== undefined && result !== null) {
            append(String(result));
            if (typeof result.destroy === "function") result.destroy();
          }
        } catch (e) {
          warn(String(e?.message || e || "Python-Fehler"));
        }
        send({output,error});
      };
    }

    addEventListener("message", function start(event) {
      if (event.source !== parent) return;
      removeEventListener("message", start);
      const urls = [];
      let worker;
      const url = part => {
        const link = URL.createObjectURL(new Blob([part], {type:"text/javascript"}));
        urls.push(link);
        return link;
      };
      const done = data => {
        worker?.terminate();
        urls.forEach(link => URL.revokeObjectURL(link));
        parent.postMessage(data, "*");
      };
      try {
        const {code, buffers:[api, runtime, wasm, stdlib, lock]} = event.data;
        // A sandboxed opaque origin cannot fetch module dependencies. Keep both
        // upstream source files in the HTML and adapt only their ESM boundaries.
        const decoder = new TextDecoder();
        const loader = decoder.decode(api).replace("export{dt as loadPyodide,U as version};", "");
        const wasmLoader = decoder.decode(runtime).replace("export default _createPyodideModule;", "")
          .replaceAll("import.meta.url", '"https://offline.invalid/pyodide.asm.mjs"');
        const source = new Blob(['"use strict";\n',loader,"\n",wasmLoader,
          "\n;((loadPyodide,createPyodideModule)=>(",pythonWorker.toString(),")())(dt,_createPyodideModule);"]);
        worker = new Worker(url(source));
        worker.onmessage = e => {
          if (e.data?.started === true) parent.postMessage({started:true},"*");
          else done(e.data);
        };
        worker.onerror = e => {
          e.preventDefault();
          done({output:"", error:e.message || "Python konnte nicht starten."});
        };
        worker.postMessage({code,wasm,stdlib,lock}, [wasm,stdlib,lock]);
      } catch (e) {
        done({output:"",error:String(e.message)});
      }
    });
  }

  function decode(id) {
    const text = document.getElementById(id).textContent;
    if (Uint8Array.fromBase64) return Uint8Array.fromBase64(text).buffer;
    const binary = atob(text), bytes = new Uint8Array(binary.length);
    for (let i=0; i<binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes.buffer;
  }
  let running = false;
  window.runPythonBox = code => {
    if (running) return;
    running = true;
    const frame = document.createElement("iframe");
    frame.hidden = true;
    frame.setAttribute("sandbox", "allow-scripts");
    const finish = ({output,error}) => {
      if (!running) return;
      running = false;
      removeEventListener("message", receive);
      frame.remove();
      const result = {
        output: typeof output === "string" ? output.slice(0,32768) : "",
        error: typeof error === "string" ? error.slice(0,32768) : "Ungültige Antwort."
      };
      const handler = window.webkit?.messageHandlers?.pythonResult;
      if (handler) handler.postMessage(result);
      else window.pythonBoxResult = result;
    };
    const receive = event => {
      if (event.source !== frame.contentWindow) return;
      if (event.data?.started === true) {
        const handler = window.webkit?.messageHandlers?.pythonResult;
        if (handler) handler.postMessage({started:true});
        else window.pythonBoxStarted = true;
        return;
      }
      finish(event.data || {});
    };
    addEventListener("message", receive);
    frame.onload = () => {
      try {
        const buffers = ["pyodide.mjs","pyodide.asm.mjs","pyodide.asm.wasm",
                         "python_stdlib.zip","pyodide-lock.json"].map(decode);
        frame.contentWindow.postMessage({code,buffers}, "*", buffers);
      } catch (e) { finish({output:"",error:String(e.message)}); }
    };
    frame.srcdoc = '<!doctype html><script nonce="' + nonce + '">(' + sandbox.toString() + ')();<\/script>';
    document.body.append(frame);
  };
})();
