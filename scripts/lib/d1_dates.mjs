// §44 (Gate A ruling, Brad 17 Dec 2026): a printed date in body text is never broken across lines. Signed in as the steward
// by session; print media emulated, so the page lays out as it prints.
//
//   coverage  every date (ISO "2026-12-17", or a day, "26 Oct 2026") in the page's visible text sits in a [data-date] span:
//             one line per page, naming each date that does not, with its words around it.
//   force     for each target (a container holding a date), deterministically: its width is fixed (WIDTH px, inside both
//             US Letter's and A4's text box), a marker "zq" and a run of "i"s go just before its first date, and the run
//             grows until the date starts on the line but cannot end on it (the space left is wider than the date's
//             first part, "2026-" or "26", and narrower than the whole date; of those runs, the one nearest the middle).
//             Then the page prints on US Letter and on A4 (Page.printToPDF; nothing is recorded). The shell reads the
//             PDFs (d1_footer.py --forced): the marker's line must end at the marker, the date moved whole past it.
//
//   VITE_PORT CDP_PORT S_EMAIL PW OUT; PAGES=<file of "name path" lines> (coverage) or TARGETS=<file of
//   "name path selector" lines> (force); WIDTH (default 300). Writes <OUT>/<name>.<letter|a4>.pdf and <OUT>/<name>.json
//   ({date, marker}); prints PASS/FAIL lines, then DONE.
import { readFileSync, writeFileSync } from 'node:fs';

const MODE = process.argv[2] ?? '';
const E = process.env;
const APP = `http://localhost:${E.VITE_PORT}`;
const WIDTH = Number(E.WIDTH ?? 300);
const PAPER = { letter: { paperWidth: 8.5, paperHeight: 11 }, a4: { paperWidth: 8.27, paperHeight: 11.69 } };
const MONTH = 'Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?';
const DATE = `\\b\\d{4}-\\d{2}-\\d{2}\\b|\\b\\d{1,2} (?:${MONTH}) \\d{4}\\b`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let PASS = 0, FAIL = 0;
const check = (ok, what, got) => { if (ok) { PASS++; console.log(`PASS  dates: ${what}`); } else { FAIL++; console.log(`FAIL  dates: ${what}${got !== undefined ? ` — ${String(got).slice(0, 400)}` : ''}`); } };

const t = await (await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(t.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
let n = 0; const pend = new Map();
ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); } });
const send = (method, params = {}) => new Promise((r) => { const id = ++n; const to = setTimeout(() => { pend.delete(id); r({ timeout: true }); }, 60000); pend.set(id, (m) => { clearTimeout(to); r(m); }); ws.send(JSON.stringify({ id, method, params })); });
const ev = async (expr) => (await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.result?.value;
const waitFor = async (expr, ms = 20000) => { const end = Date.now() + ms; while (Date.now() < end) { if (await ev(expr)) return true; await sleep(200); } return false; };
const go = async (path) => {
  await send('Emulation.setEmulatedMedia', { media: '' });
  await send('Page.navigate', { url: `${APP}${path}` }); await sleep(300); await waitFor(`document.readyState === 'complete'`);
  let last = ''; const end = Date.now() + 30000;
  while (Date.now() < end) { await sleep(700); const cur = await ev(`document.body.innerText`); if (cur && cur === last && !/\bloading\b/m.test(cur)) break; last = cur; }
  await send('Emulation.setEmulatedMedia', { media: 'print' });
  await ev(`document.fonts.ready.then(()=>true)`); await sleep(400);
};
await send('Page.enable'); await send('Runtime.enable');
await send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });

await go('/');
await send('Emulation.setEmulatedMedia', { media: '' });
await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
await send('Page.navigate', { url: `${APP}/` }); await sleep(500);
await waitFor(`!!document.querySelector('input[type=password]')`);
await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email],input[name=email],input[autocomplete=username]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
check(await waitFor(`document.body.textContent.includes('Signed in as')`), 'signed in through the page');

const lines = (f) => readFileSync(f, 'utf8').split('\n').map((s) => s.trim()).filter(Boolean).map((l) => l.split(/\s+/));

if (MODE === 'coverage') {
  for (const [name, path] of lines(E.PAGES)) {
    await go(path);
    const r = await ev(`(()=>{const re=new RegExp(${JSON.stringify(DATE)},'g');const out=[];let dates=0;
      const visible=(el)=>{for(let e=el;e;e=e.parentElement){const s=getComputedStyle(e);if(s.display==='none'||s.visibility==='hidden')return false}return el.getClientRects().length>0};
      const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
      for(let x=w.nextNode();x;x=w.nextNode()){const el=x.parentElement;if(!el||el.closest('style,script,title'))continue;const t=x.nodeValue;if(!re.test(t))continue;re.lastIndex=0;if(!visible(el))continue;
        for(const m of t.matchAll(re)){dates++;if(el.closest('[data-date]'))continue;const all=(el.closest('p,li,td,div,section')||el).textContent;const i=all.indexOf(m[0]);out.push((el.closest('[data-testid]')?.dataset.testid??el.tagName.toLowerCase())+': …'+all.slice(Math.max(0,i-40),i+m[0].length+8).replace(/\\s+/g,' ')+'…')}}
      return {dates,out}})()`);
    check(r && r.dates > 0 && r.out.length === 0, `${name} (${path}): every one of its ${r?.dates ?? 0} printed dates is kept whole (in a nowrap span)`, r ? `${r.out.length} not: ${JSON.stringify([...new Set(r.out)])}` : 'no answer');
  }
}

if (MODE === 'force') {
  for (const [name, path, sel] of lines(E.TARGETS)) {
    await go(path);
    const r = await ev(`(()=>{const re=new RegExp(${JSON.stringify(DATE)});const box=document.querySelector(${JSON.stringify(sel)});if(!box)return {error:'no '+${JSON.stringify(sel)}};
      box.style.width='${WIDTH}px';box.style.maxWidth='${WIDTH}px';box.style.display='block';
      const w=document.createTreeWalker(box,NodeFilter.SHOW_TEXT);let node=null,m=null;
      for(let x=w.nextNode();x;x=w.nextNode()){const mm=x.nodeValue.match(re);if(mm){node=x;m=mm;break}}
      if(!node)return {error:'no date in '+${JSON.stringify(sel)}};
      // The date may be its own text node (in a [data-date] span) or inside a longer one: split so it is its own node.
      if(m.index>0){node=node.splitText(m.index)}if(node.nodeValue.length>m[0].length)node.splitText(m[0].length);
      const date=m[0];const host=node.parentElement.closest('[data-date]')||node;
      // The marker and the run of i's, then a space, just before the date (before its span, if it has one).
      const pad=document.createTextNode('zq ');host.parentNode.insertBefore(pad,host);
      const measure=(s)=>{const sp=document.createElement('span');sp.style.whiteSpace='nowrap';sp.textContent=s;box.appendChild(sp);const wd=sp.getBoundingClientRect().width;sp.remove();return wd};
      const whole=measure(date);const first=measure(date.match(/^\\d{4}-|^\\d{1,2}/)[0]);
      const right=()=>{const cs=getComputedStyle(box);return box.getBoundingClientRect().right-parseFloat(cs.paddingRight)-parseFloat(cs.borderRightWidth)};
      const endOfPad=()=>{const rg=document.createRange();rg.setStart(pad,0);rg.setEnd(pad,pad.nodeValue.length-1);const rs=[...rg.getClientRects()];return rs[rs.length-1].right};
      const space=measure('x x')-measure('xx');
      // Of the runs that leave the date's start on the line but not its end, the one nearest the middle of that window,
      // so print's sub-pixel differences from the screen cannot move it out.
      const mid=(first+whole)/2;let best=null;
      for(let k=0;k<1200;k++){pad.nodeValue='zq'+'i'.repeat(k)+' ';const left=right()-endOfPad()-space;if(left>first&&left<whole&&(!best||Math.abs(left-mid)<Math.abs(best.left-mid)))best={k,left}}
      if(!best)return {error:'could not force '+date};
      pad.nodeValue='zq'+'i'.repeat(best.k)+' ';
      return {date,k:best.k,left:Math.round(best.left*10)/10,first:Math.round(first*10)/10,whole:Math.round(whole*10)/10}})()`);
    check(r && !r.error, `force ${name}: ${r?.date ?? ''} set to start within its line's last ${r?.left ?? '?'}px (its first part ${r?.first ?? '?'}px, the whole date ${r?.whole ?? '?'}px; ${r?.k ?? '?'} i's)`, r?.error);
    if (!r || r.error) continue;
    writeFileSync(`${E.OUT}/${name}.json`, JSON.stringify({ date: r.date, marker: 'zq' }));
    for (const [size, paper] of Object.entries(PAPER)) {
      const p = await send('Page.printToPDF', { printBackground: true, preferCSSPageSize: false, ...paper });
      if (p.result?.data) writeFileSync(`${E.OUT}/${name}.${size}.pdf`, Buffer.from(p.result.data, 'base64'));
      check(!!p.result?.data, `force ${name}: printed on ${size === 'a4' ? 'A4' : 'US Letter'}`, p.error?.message ?? '');
    }
  }
}

console.log(`dates: ${PASS} passed, ${FAIL} failed`);
console.log('DONE');
try { ws.close(); } catch {}
await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => null);
