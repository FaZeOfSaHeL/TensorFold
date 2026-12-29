import https from 'node:https'
import http from 'node:http'
import { randomBytes, timingSafeEqual } from 'node:crypto'
import { networkInterfaces } from 'node:os'
import { readdir, realpath, lstat, open } from 'node:fs/promises'
import path from 'node:path'
import { createInterface } from 'node:readline/promises'
import { pathToFileURL } from 'node:url'
import { certificate } from './cert.mjs'

const privateIP = host => /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(host)

// Snapshot only the selected directory's eligible files. Network requests never use a filesystem path.
export async function snapshot(folder) {
  const files = new Map()
  if (!folder) return files
  if (!/^[a-z]:[\\/]/i.test(folder)) throw new Error('Lokalen Ordner mit Laufwerksbuchstaben wählen.')
  const root = await realpath(folder)
  if (root === path.parse(root).root || (await lstat(folder)).isSymbolicLink()) throw new Error('Separaten, lokalen Unterordner wählen.')
  for (const item of await readdir(root, {withFileTypes: true})) {
    if (files.size === 100) break
    if (!item.isFile() || !/^[^.\x00-\x1f][^\x00-\x1f]*\.(txt|md|csv|json)$/i.test(item.name)) continue
    const name = path.join(root, item.name)
    const stat = await lstat(name)
    if (!stat.isFile() || stat.nlink !== 1 || stat.size > 120000 || (await realpath(name)) !== name) continue
    const file = await open(name, 'r')
    try {
      const current = await file.stat()
      if (current.ino !== stat.ino || current.dev !== stat.dev || current.size !== stat.size) continue
      const {buffer, bytesRead} = await file.read(Buffer.alloc(stat.size), 0, stat.size, 0)
      const text = buffer.toString('utf8', 0, bytesRead)
      if (text.trim() && !text.includes('\0') && !text.includes('\uFFFD')) files.set(item.name, text)
    } finally { await file.close() }
  }
  return files
}

async function parse(stream, limit = 1048576) {
  let total = 0
  const parts = []
  for await (const part of stream) {
    total += part.length
    if (total > limit) throw new Error('Limit')
    parts.push(part)
  }
  return JSON.parse(Buffer.concat(parts))
}

function ollama(port, route, payload, signal) {
  return new Promise((resolve, reject) => {
    const req = http.request({
      hostname: '127.0.0.1', port, path: route,
      method: payload ? 'POST' : 'GET', headers: {'Content-Type': 'application/json'},
      signal: AbortSignal.any([signal, AbortSignal.timeout(payload ? 240000 : 8000)])
    }, res => {
      if (res.statusCode !== 200) {
        res.resume()
        reject(new Error('Ollama'))
      } else resolve(parse(res, 4194304))
    })
    req.on('error', reject)
    req.end(payload ? JSON.stringify(payload) : undefined)
  })
}

export function createBridge(host, files = new Map(), ollamaPort = 11434) {
  if (!privateIP(host) && host !== '127.0.0.1') throw new Error('Private IPv4-Adresse erforderlich.')
  const token = randomBytes(32).toString('hex')
  let expected = Buffer.from('Bearer ' + token)
  let paired = false
  const { pin, cert, tls } = certificate(host)
  let busy = false
  const server = https.createServer({...tls, requestTimeout: 20000, headersTimeout: 10000}, async (req, res) => {
    const send = (status, obj = {}) => {
      if (res.destroyed || res.writableEnded) return
      res.writeHead(status, {'Content-Type': 'application/json', 'Cache-Control': 'no-store'})
      res.end(JSON.stringify(obj))
    }
    const auth = Buffer.from(req.headers.authorization || '')
    if (req.headers.origin !== undefined || req.headers.host !== host + ':' + server.address().port ||
        (host === '127.0.0.1' ? req.socket.remoteAddress !== host : !privateIP(req.socket.remoteAddress))) return send(403)
    if (auth.length !== expected.length || !timingSafeEqual(auth, expected)) return send(401)
    const route = req.method + ' ' + req.url
    if (!paired && route !== 'POST /pair') return send(401)
    if (route === 'POST /pair') {
      if (paired || req.headers['content-type'] !== 'application/json') return send(403)
      let payload
      try { payload = await parse(req, 512) } catch { return send(400) }
      if (paired) return send(403)
      if (typeof payload?.token !== 'string' || !/^[0-9a-f]{64}$/.test(payload.token) || payload.token === token) return send(400)
      expected = Buffer.from('Bearer ' + payload.token)
      paired = true
      return send(200, {paired: true})
    }
    if (route === 'GET /files') return send(200, {files: [...files.keys()]})
    if (!['POST /file', 'GET /models', 'POST /chat'].includes(route)) return send(404)
    const controller = new AbortController()
    res.on('close', () => controller.abort())
    let data
    if (req.method === 'POST') {
      if (!/^application\/json(;|$)/i.test(req.headers['content-type'] || '')) return send(415)
      if (Number(req.headers['content-length']) > 1048576) return send(413)
      try { data = await parse(req) } catch { return send(400) }
    }
    if (route === 'POST /file') return files.has(data?.name) ? send(200, {text: files.get(data.name)}) : send(404)
    try {
      const {models} = await ollama(ollamaPort, '/api/tags', null, controller.signal)
      const names = models.filter(m => !m.remote_model && !m.remote_host && typeof m.name === 'string'
        && !/cloud/i.test(m.name)).map(m => m.name)
      if (route === 'GET /models') return send(200, {models: names})
      if (!names.includes(data?.model) || !Array.isArray(data.messages) || !data.messages.length ||
          !data.messages.every(m => ['system','user','assistant'].includes(m?.role) && typeof m.content === 'string')) return send(400)
      if (busy) return send(429)
      busy = true
      try {
        const {message} = await ollama(ollamaPort, '/api/chat', {
          model: data.model, stream: false, messages: data.messages.map(({role, content}) => ({role, content}))
        }, controller.signal)
        if (!message?.content?.trim()) return send(502)
        return send(200, {text: message.content})
      } finally { busy = false }
    } catch { return send(502) }
  })
  server.maxConnections = 12
  return {server, cert, pin, token}
}

async function start() {
  const addresses = Object.entries(networkInterfaces()).flatMap(([name, list]) =>
    list.filter(x => x.family === 'IPv4' && !x.internal && privateIP(x.address))
      .map(x => ({name, host: x.address})))
  if (!addresses.length) throw new Error('Kein privates IPv4-Netz gefunden.')
  const rl = createInterface({input: process.stdin, output: process.stdout})
  try {
    console.log('TensorFold PC 0.8.0 – nur im eigenen, vertrauten Heimnetz starten.')
    addresses.forEach((v, i) => console.log(i + 1, v.name, v.host))
    const entry = addresses[Number(await rl.question('Nummer der LAN- oder WLAN-Verbindung eingeben: ')) - 1]
    if (!entry) throw new Error('Keine gültige Auswahl.')
    const folder = (await rl.question('Optionaler Textordner (voller Pfad, leer = keine Dateien): ')).trim().replace(/^"|"$/g, '')
    const files = await snapshot(folder)
    console.log('Freigegebene Textdateien:', files.size)
    for (const name of files.keys()) console.log('  ' + name)
    if ((await rl.question('Zugriff auf lokale Ollama-Modelle und diese Dateien starten? [ja/Nein] ')).trim().toLowerCase() !== 'ja') return
    const {server, token, pin} = createBridge(entry.host, files)
    server.once('error', err => {console.error('Start fehlgeschlagen:', err.code); process.exitCode = 1})
    server.listen(18443, entry.host, () => {
      console.log('Code privat halten. In TensorFold auf dem iPhone einfügen. Strg+C beendet die Freigabe.')
      const code = ['TF1', entry.host, 18443, pin, token].join('|')
      console.log(code)
    })
  } finally { rl.close() }
}
if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  start().catch(err => {console.error(err.message); process.exitCode = 1})
}
