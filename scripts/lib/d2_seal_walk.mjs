// §46 (D2, commit 2; LVRF_PLAN §46 section 4, proof (d)) — the rendered pages, read as a person sees them, for
// scripts/verify_d2_seal.sh: each page's screen text from the live page (its rendered lines, as s3_walk reads them),
// signed in as the steward by session. Run once against main's client and server, once against the branch's; the
// script compares the two texts word for word. THROWAWAY CLONES ONLY (signing in writes a session).
//
//   VITE_PORT=… CDP_PORT=… S_EMAIL=… PW=… OUT=<dir> PAGES=<file of "name path" lines> node scripts/lib/d2_seal_walk.mjs
// Writes <OUT>/<name>.txt for each line; prints PASS/FAIL per page, then DONE.
import { readFileSync, writeFileSync } from 'node:fs';

const E = process.env;
const APP = `http://localhost:${E.VITE_PORT}`;
const PAGES = readFileSync(E.PAGES, 'utf8').split('\n').map((s) => s.trim()).filter(Boolean).map((l) => l.split(/\s+/));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let PASS = 0, FAIL = 0;
const check = (ok, what, got) => { if (ok) { PASS++; console.log(`PASS  ${what}`); } else { FAIL++; console.log(`FAIL  ${what}${got !== undefined ? ` — ${String(got).slice(0, 200)}` : ''}`); } };

const t = await (await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(t.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
let n = 0; const pend = new Map();
ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); } });
const send = (method, params = {}) => new Promise((r) => { const id = ++n; const to = setTimeout(() => { pend.delete(id); r({ timeout: true }); }, 60000); pend.set(id, (m) => { clearTimeout(to); r(m); }); ws.send(JSON.stringify({ id, method, params })); });
const ev = async (expr) => (await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.result?.value;
const waitFor = async (expr, ms = 20000) => { const end = Date.now() + ms; while (Date.now() < end) { if (await ev(expr)) return true; await sleep(200); } return false; };
const go = async (path) => { await send('Page.navigate', { url: `${APP}${path}` }); await sleep(300); await waitFor(`document.readyState === 'complete'`); };
await send('Page.enable'); await send('Runtime.enable');
await send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });

await go('/');
await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
await go('/');
await waitFor(`!!document.querySelector('input[type=password]')`);
await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
check(await waitFor(`document.body.textContent.includes('Signed in as')`), 'signed in through the page');

for (const [name, path] of PAGES) {
  await go(path);
  // Settled: the text stops changing and nothing says loading.
  let last = ''; const end = Date.now() + 30000; let settled = false;
  while (Date.now() < end) { await sleep(700); const cur = await ev(`document.body.innerText`); if (cur && cur === last && !/\bloading\b/im.test(cur)) { settled = true; break; } last = cur; }
  // The live page lays the text out, so its lines are the rendered lines (s3_walk's reading).
  const text = await ev(`document.body.innerText.replace(/[ \\t]+/g,' ').split('\\n').map(l=>l.trim()).filter(Boolean).join('\\n')`);
  writeFileSync(`${E.OUT}/${name}.txt`, (text ?? '') + '\n');
  check(settled && (text ?? '').split('\n').length >= 10, `${name} (${path}) rendered and settled`, `${(text ?? '').split('\n').length} lines`);
}
console.log(`pages: ${PASS} passed, ${FAIL} failed`);
console.log('DONE');
try { ws.close(); } catch {}
await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => null);
