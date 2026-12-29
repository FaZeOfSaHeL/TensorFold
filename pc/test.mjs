import assert from 'node:assert/strict'
import { once } from 'node:events'
import http from 'node:http'
import https from 'node:https'
import { randomBytes } from 'node:crypto'
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { createBridge, snapshot } from './bridge.mjs'

const ip = '127.0.0.1'
const root = await mkdtemp(path.join(os.tmpdir(), 'tensorfold-test-'))
let server
let last
const mock = http.createServer(async (req, res) => {
  if (req.url === '/api/tags') return res.end(JSON.stringify({models: [
    {name: 'modell:latest'}, {name: 'modell:cloud'}, {name: 'alias', remote_model: 'remote'}
  ]}))
  assert.equal(req.method, 'POST')
  assert.equal(req.url, '/api/chat')
  let body = ''
  for await (const chunk of req) body += chunk
  last = JSON.parse(body)
  res.end(JSON.stringify({message: {content: 'Hallo vom Test-PC'}}))
})
try {
  assert.throws(() => createBridge('0.0.0.0'))
  assert.throws(() => createBridge('8.8.8.8'))
  assert.equal((await snapshot('')).size, 0)
  await mkdir(path.join(root, 'inner'))
  for (const [file, text] of [
    ['test.md', 'Grüße'], ['inner/note.txt', 'x'], ['a.exe', 'x'], ['.hidden.txt', 'x'],
    ['large.csv', 'x'.repeat(120001)], ['binary.txt', '\x00\x01']
  ]) await writeFile(path.join(root, file), text)
  const files = await snapshot(root)
  assert.deepEqual([...files], [['test.md','Grüße']])
  await writeFile(path.join(root, 'test.md'), 'changed')
  mock.listen(0, ip)
  await once(mock, 'listening')
  const bridge = createBridge(ip, files, mock.address().port)
  server = bridge.server
  server.listen(0, ip)
  await once(server, 'listening')
  let token = bridge.token
  const call = (route, body, headers = {}, pin = bridge.pin) => new Promise((resolve, reject) => {
    const req = https.request({
      hostname: ip, port: server.address().port, method: body ? 'POST' : 'GET', path: route,
      headers: {authorization: 'Bearer ' + token, 'content-type': 'application/json', ...headers},
      ca: bridge.cert.toString(), agent: false,
      checkServerIdentity: (host, peer) => peer.fingerprint256.replaceAll(':', '').toLowerCase() === pin
        ? undefined : new Error('Zertifikat abgelehnt')
    }, async res => {
      let text = ''
      for await (const chunk of res) text += chunk
      resolve([res.statusCode, JSON.parse(text)])
    })
    req.on('error', reject)
    req.end(body ? JSON.stringify(body) : undefined)
  })
  await assert.rejects(call('/models', null, {}, 'invalid'), /Zertifikat abgelehnt/)
  assert.equal((await call('/models', null, {authorization: ''}))[0], 401)
  assert.equal((await call('/models', null, {authorization: 'Bearer ' + '0'.repeat(64)}))[0], 401)
  assert.equal((await call('/models', null, {origin: 'http://example.test'}))[0], 403)
  assert.equal((await call('/models', null, {host: 'example.test'}))[0], 403)
  assert.equal((await call('/models'))[0], 401)
  assert.equal((await call('/pair', {token}))[0], 400)
  const client = randomBytes(32).toString('hex')
  assert.deepEqual(await call('/pair', {token: client}), [200, {paired: true}])
  assert.equal((await call('/pair', {token: client}))[0], 401)
  assert.equal((await call('/models'))[0], 401)
  token = client
  assert.equal((await call('/pair', {token: client}))[0], 403)
  assert.equal((await call('/api/pull', {}))[0], 404)
  assert.deepEqual(await call('/models'), [200, {models: ['modell:latest']}])
  assert.deepEqual(await call('/files'), [200, {files: ['test.md']}])
  assert.deepEqual(await call('/file', {name:'test.md'}), [200, {text:'Grüße'}])
  assert.equal((await call('/file', {name:'../test.md'}))[0], 404)
  assert.equal((await call('/file', {name:'inner/note.txt'}))[0], 404)
  const messages = [{role: 'user', content: 'Hallo'}]
  assert.equal((await call('/chat', {model: 'modell:cloud', messages}))[0], 400)
  assert.equal((await call('/chat', {model: 'modell:latest', messages: [{role:'tool',content:'x'}]}))[0], 400)
  assert.equal((await call('/chat', {model: 'modell:latest', messages}, {'content-type':'text/plain'}))[0], 415)
  assert.equal(last, undefined)
  assert.deepEqual(await call('/chat', {model: 'modell:latest', messages, tools: [], stream: true}),
    [200, {text: 'Hallo vom Test-PC'}])
  assert.deepEqual(last, {model:'modell:latest', messages, stream:false})
  await new Promise(resolve => mock.close(resolve))
  assert.equal((await call('/models'))[0], 502)
  console.log('OK: Windows TLS, Pin, Auth, routes, model filter, chat, file snapshot and access controls')
} finally {
  server?.close()
  mock.close()
  if (path.dirname(root) === path.resolve(os.tmpdir()) && path.basename(root).startsWith('tensorfold-test-')) {
    await rm(root, {recursive: true, force: true})
  }
}
