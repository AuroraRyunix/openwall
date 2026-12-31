// The parts only a real browser can show: pasting, dragging, the open card.
//   node test/browser.mjs <url> <username> <file with "name: password" lines> <folder for pictures>
// Leaves the wall as it found it only on an empty one: run it against a throwaway database.
import { spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'

const [url, user, logins, out] = process.argv.slice(2)
const apiKey = readFileSync(logins, 'utf8').match(/^API key: (\S+)/m)[1]
const password = readFileSync(logins, 'utf8').split('\n').find((l) => l.startsWith(user + ': ')).slice(user.length + 2)
const edge = process.env.BROWSER || 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'
const browser = spawn(edge, ['--headless=new', '--remote-debugging-port=9378', '--user-data-dir=' + mkdtempSync(tmpdir() + '/wall-'), '--no-first-run', 'about:blank'])
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
let tab
for (let i = 0; i < 40 && !tab; i++) { await sleep(250); try { tab = (await (await fetch('http://127.0.0.1:9378/json')).json()).find((t) => t.type === 'page') } catch {} }
const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((r) => (ws.onopen = r))
let n = 0, drag, bad = 0; const waiting = {}, log = []
ws.onmessage = (e) => {
  const m = JSON.parse(e.data)
  if (m.id) return waiting[m.id](m)
  if (m.method === 'Input.dragIntercepted') drag = m.params.data
  if (m.method === 'Log.entryAdded') log.push(m.params.entry.text)
  if (m.method === 'Runtime.exceptionThrown') log.push(JSON.stringify(m.params.exceptionDetails).slice(0, 600))
  if (m.method === 'Page.javascriptDialogOpening') c('Page.handleJavaScriptDialog', { accept: true })
}
const c = (method, params = {}) => new Promise((r) => { waiting[++n] = r; ws.send(JSON.stringify({ id: n, method, params })) })
const js = async (expression) => { const r = (await c('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })).result; if (r.exceptionDetails) throw new Error(JSON.stringify(r.exceptionDetails).slice(0, 400)); return r.result.value }
const until = async (what, expression, seconds = 4) => { const t = Date.now(); while (Date.now() - t < seconds * 1000) { if (await js(expression)) return console.log('ok   ', what, `${Date.now() - t} ms`); await sleep(100) } bad++; console.log('WRONG', what) }
const shot = async (name) => writeFileSync(`${out}/${name}.png`, Buffer.from((await c('Page.captureScreenshot')).result.data, 'base64'))
const size = (width, height) => c('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 })
const theme = (value) => c('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value }] })
const type = async (selector, text, enter) => { await js(`document.querySelector(${JSON.stringify(selector)}).focus()`); await c('Input.insertText', { text }); if (enter) for (const t of ['keyDown', 'keyUp']) await c('Input.dispatchKeyEvent', { type: t, key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, text: t === 'keyDown' ? '\r' : undefined }) }
const key = async (k, code) => { for (const t of ['keyDown', 'keyUp']) await c('Input.dispatchKeyEvent', { type: t, key: k, code: k, windowsVirtualKeyCode: code }) }
const at = (selector, y = 0.5) => js(`(() => { const b = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return { x: b.left + b.width / 2, y: b.top + b.height * ${y} } })()`)
const mouse = (t, p, buttons = 1) => c('Input.dispatchMouseEvent', { type: t, ...p, button: 'left', buttons, clickCount: 1 })
const dragTo = async (from, to, y) => {
  drag = null
  const a = await at(from), b = await at(to, y)
  await mouse('mousePressed', a); await mouse('mouseMoved', { x: a.x + 6, y: a.y + 6 }); await mouse('mouseMoved', { x: a.x + 20, y: a.y + 20 })
  for (let i = 0; i < 30 && !drag; i++) await sleep(50)
  for (const t of ['dragEnter', 'dragOver', 'dragOver']) await c('Input.dispatchDragEvent', { type: t, ...b, data: drag })
  if (dragTo.picture) { await shot(dragTo.picture); dragTo.picture = null }
  await c('Input.dispatchDragEvent', { type: 'drop', ...b, data: drag }); await mouse('mouseReleased', b, 0)
}
const paste = (bytes) => js(`(async () => {
  const canvas = document.createElement('canvas'); canvas.width = 900; canvas.height = 520; const g = canvas.getContext('2d')
  g.fillStyle = '#f6f8fc'; g.fillRect(0, 0, 900, 520); g.fillStyle = '#1d4ed8'; g.fillRect(0, 0, 900, 64); g.fillStyle = '#14213a'; g.font = '34px sans-serif'; g.fillText('A pasted screenshot', 40, 150)
  let blob = await new Promise((r) => canvas.toBlob(r)); if (${bytes}) blob = new Blob([blob, new Uint8Array(${bytes})], { type: 'image/png' })
  const d = new DataTransfer(); d.items.add(new File([blob], 'image.png', { type: 'image/png' }))
  document.activeElement.dispatchEvent(new ClipboardEvent('paste', { clipboardData: d, bubbles: true, cancelable: true })) })()`)
const add = async (list, title) => { await type(`#add-${list} input[name=title]`, title, true); await until(`"${title}" opens`, `document.querySelector('.big')?.value === ${JSON.stringify(title)}`) }
const close = async () => { await key('Escape', 27); await until('Escape closes it', `!document.querySelector('.over') && location.pathname === '/'`) }
const column = (list) => `[...document.querySelectorAll('[data-list=${list}] .title')].map(t => t.textContent.trim()).join()`

for (const d of ['Page', 'Log', 'Runtime']) await c(d + '.enable')
await c('Input.setInterceptDrags', { enabled: true })
await size(1300, 860); await theme('light')
await c('Page.navigate', { url }); await until('a stranger gets the login', `location.pathname === '/login' && document.querySelector('#password')`)
await shot('splash'); await until('the splash goes', `!document.querySelector('#splash')`); await shot('login')
await type('#username', user); await type('#password', password, true)
await until('signed in and live', `document.querySelector('.wall') && window.liveSocket?.isConnected()`)
await until('the splash after signing in goes', `!document.querySelector('#splash')`)
await c('Page.reload'); await sleep(300); await until('a reload shows it', `document.querySelector('#splash')`); await until('and it goes', `!document.querySelector('#splash') && window.liveSocket?.isConnected()`)

await add('todo', 'First')
await type('.sheet textarea', 'The last words, not yet saved')
await close()
await add('todo', 'Second'); await type('#new-todo', 'Write it', true); await until('a todo is added', `document.querySelectorAll('.todos li').length === 1 && document.querySelector('#new-todo').value === ''`)
await type('#new-todo', 'Test it', true); await until('and another', `document.querySelectorAll('.todos li').length === 2`)
await js(`document.querySelector('.todos input').click()`); await until('ticked', `document.querySelector('.ticked')`)
await paste(0); await until('a pasted screenshot shows', `(i => i && i.naturalWidth === 900)(document.querySelector('.pictures img'))`)
await paste(9 * 1024 * 1024); await until('9 MB is refused, with the reason', `/larger than 8 MB/.test(document.querySelector('.sheet .error')?.textContent)`)
await paste(7 * 1024 * 1024); await until('7 MB fits', `document.querySelectorAll('.pictures img').length === 2 && !document.querySelector('.sheet .error')`, 45)
await sleep(300); await shot('card'); await close()
await add('todo', 'Third'); await close()

await js(`document.querySelector('[data-list=todo] .card').click()`)
await until('words typed just before closing were kept', `document.querySelector('.sheet textarea')?.value === 'The last words, not yet saved'`); await close()

dragTo.picture = 'dragging'
await dragTo('[data-list=todo] .card:nth-child(1)', '[data-list=in_process] .cards')
await until('dragged to In process', `${column('in_process')} === 'First' && ${column('todo')} === 'Second,Third'`)
await dragTo('[data-list=todo] .card:nth-child(2)', '[data-list=todo] .card:nth-child(1)', 0.1)
await until('dragged above another', `${column('todo')} === 'Third,Second'`)
await dragTo('[data-list=in_process] .card', '[data-list=done] .cards'); await until('dragged to Done', `${column('done')} === 'First'`)
await dragTo('[data-list=todo] .card:nth-child(1)', '#bin'); await until('dragged to the bin', `${column('todo')} === 'Second' && document.querySelector('#bin .count').textContent === '1'`)
await add('declined', 'Fourth'); await close(); await until('a card in Declined', `${column('declined')} === 'Fourth'`)
const second = await js(`document.querySelector('[data-list=todo] .card').dataset.card`)
const answer = await fetch(new URL(`/api/cards/${second}/responses`, url), { method: 'POST', headers: { 'x-api-key': apiKey, 'content-type': 'application/json' }, body: JSON.stringify({ text: 'Fixed in 1.4.\n\nThe menu closed itself on a phone. ' + 'Averylongword'.repeat(12) }) })
await until('a response over the API shows on the card', `${answer.status} === 201 && /1 response/.test(document.querySelector('[data-list=todo] .card').textContent)`)
await size(900, 860); await sleep(200); await shot('wall-tablet'); await until('two by two on a small screen', `document.documentElement.scrollWidth <= innerWidth`); await size(1300, 860)
await sleep(300); await shot('wall'); await theme('dark'); await shot('wall-dark')
await js(`document.querySelector('.wall .card').click()`); await until('and in the open card', `document.querySelector('.responses p')?.textContent.startsWith('Fixed in 1.4.\\n\\nThe menu')`); await sleep(500); await shot('card-dark'); await theme('light')
await size(390, 800); await sleep(200); await shot('card-phone')
await until('no sideways scrolling on a phone', `document.documentElement.scrollWidth <= innerWidth`); await close(); await shot('wall-phone')
await until('nor on the wall', `document.documentElement.scrollWidth <= innerWidth`)
await size(1300, 860); await js(`document.querySelector('#history').click()`); await until('the history, in local time', `/^\\d+ \\w+,? (at )?\\d\\d:\\d\\d$/.test(document.querySelector('.lines time')?.textContent)`); await shot('history')
await size(390, 800); await sleep(200); await shot('history-phone'); await until('nor on the history', `document.documentElement.scrollWidth <= innerWidth`); await size(1300, 860)
await js(`document.querySelector('#bin').click()`); await until('the bin opens', `document.querySelector('.binned li')`); await shot('bin')
await js(`document.querySelector('.binned > .danger').click()`); await until('and empties', `!document.querySelector('.binned li')`)
await js(`document.querySelector('form[action="/logout"] button').click()`); await until('signed out', `location.pathname === '/login'`)
// Edge says this about loading=lazy; it is no fault.
log.splice(0, log.length, ...log.filter((l) => !l.startsWith('Images loaded lazily')))
if (log.length) { bad++; console.log('WRONG the browser complained:', log) }
console.log(bad ? `${bad} WRONG` : 'all right'); browser.kill(); process.exit(bad ? 1 : 0)
