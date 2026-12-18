// §44 (D1, Brad 17 Dec 2026): print each page to PDF on US Letter and on A4, signed in as the steward by session.
// The page's own CSS size is overridden (preferCSSPageSize false), so a document that sets `size: letter` is printed on
// A4 too: Brad's change to D1, "the footer check covers both US Letter and A4". Prints through Page.printToPDF, never
// by the value case's Print button, so nothing is recorded.
//
//   VITE_PORT=… CDP_PORT=… S_EMAIL=… PW=… OUT=<dir> PRINTS=<file of "name path" lines> node scripts/lib/d1_print.mjs
// Writes <OUT>/<name>.<letter|a4>.pdf for each line, and prints PASS/FAIL per print, then DONE.
import { readFileSync, writeFileSync } from 'node:fs';

const E = process.env;
const APP = `http://localhost:${E.VITE_PORT}`;
const PRINTS = readFileSync(E.PRINTS, 'utf8').split('\n').map((s) => s.trim()).filter(Boolean).map((l) => l.split(/\s+/));
const PAPER = { letter: { paperWidth: 8.5, paperHeight: 11 }, a4: { paperWidth: 8.27, paperHeight: 11.69 } };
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
check(await waitFor(`document.body.textContent.includes('Signed in as')`), 'print: signed in through the page');

for (const [name, path] of PRINTS) {
  await go(path);
  // Settled: the text stops changing and nothing says loading; the print fonts are loaded.
  let last = ''; const end = Date.now() + 30000;
  while (Date.now() < end) { await sleep(700); const cur = await ev(`document.body.innerText`); if (cur && cur === last && !/\bloading\b/m.test(cur)) break; last = cur; }
  await ev(`document.fonts.ready.then(()=>true)`);
  for (const [size, paper] of Object.entries(PAPER)) {
    const r = await send('Page.printToPDF', { printBackground: true, preferCSSPageSize: false, ...paper });
    const ok = !!r.result?.data;
    if (ok) writeFileSync(`${E.OUT}/${name}.${size}.pdf`, Buffer.from(r.result.data, 'base64'));
    check(ok, `print: ${name} (${path}) on ${size === 'a4' ? 'A4' : 'US Letter'}`, r.error?.message ?? (r.timeout ? 'timed out' : ''));
  }
}
console.log(`print: ${PASS} passed, ${FAIL} failed`);
console.log('DONE');
try { ws.close(); } catch {}
await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => null);
