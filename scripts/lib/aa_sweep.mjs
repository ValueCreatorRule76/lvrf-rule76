// §44 item 5 (Brad, 17 Dec 2026; the 3.1 contrast item, 20 Nov 2026) — the app-wide AA check. Signed in as the steward
// by session, every page in PATHS is read at each width in WIDTHS (default 1280 and 390):
//
//   AA     every visible text element's colour against its effective background (the nearest opaque background
//          behind it, each ancestor's opacity applied): 4.5:1, or 3:1 for large text (24px, or 18.66px at weight 700).
//          Text over an image or a gradient cannot be computed: it is listed as UNKNOWN, never passed.
//   LABEL  every visible input, select and textarea has an accessible name (a label, aria-label, aria-labelledby or
//          title; a placeholder is not a name).
//   FOCUS  Tab is pressed through the page (at most FOCUS_TABS times); each element that takes focus must show an
//          outline or a box shadow, and the indicator's colour is measured against the background (3:1, WCAG 1.4.11).
//
// Prints one line per finding ({path, width, ...}), a PASS line per page and width with its counts, then DONE.
//
//   VITE_PORT=… CDP_PORT=… S_EMAIL=… PW=… PATHS=<file> [WIDTHS=1280,390] [FOCUS_TABS=150] node scripts/lib/aa_sweep.mjs
import { readFileSync } from 'node:fs';

const E = process.env;
const APP = `http://localhost:${E.VITE_PORT}`;
const PATHS = readFileSync(E.PATHS, 'utf8').split('\n').map((s) => s.trim()).filter(Boolean);
const WIDTHS = (E.WIDTHS ?? '1280,390').split(',').map(Number);
const FOCUS_TABS = Number(E.FOCUS_TABS ?? 150);
const PAGE_LIMIT_MS = 120000;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function openTab(width) {
  const t = await (await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/new?about:blank`, { method: 'PUT' })).json();
  const ws = new WebSocket(t.webSocketDebuggerUrl);
  await new Promise((r) => ws.addEventListener('open', r));
  let n = 0; const pend = new Map();
  ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); }
    if (m.method === 'Page.javascriptDialogOpening') { ws.send(JSON.stringify({ id: ++n, method: 'Page.handleJavaScriptDialog', params: { accept: false } })); } });
  const send = (method, params = {}) => new Promise((r) => { const id = ++n; const to = setTimeout(() => { pend.delete(id); r({ timeout: true }); }, 15000); pend.set(id, (m) => { clearTimeout(to); r(m); }); ws.send(JSON.stringify({ id, method, params })); });
  const ev = async (expr) => (await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.result?.value;
  const waitFor = async (expr, ms = 20000) => { const end = Date.now() + ms; while (Date.now() < end) { if (await ev(expr)) return true; await sleep(200); } return false; };
  const go = async (path) => { await send('Page.navigate', { url: `${APP}${path}` }); await sleep(300); await waitFor(`document.readyState === 'complete'`); };
  await send('Page.enable'); await send('Runtime.enable');
  await send('Emulation.setDeviceMetricsOverride', { width, height: 900, deviceScaleFactor: 1, mobile: width < 600 });
  const close = async () => { try { ws.close(); } catch {} await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => null); };
  return { send, ev, waitFor, go, close };
}

// The colour helpers, evaluated in the page.
const HELPERS = String.raw`
  const parse=(c)=>{const m=c&&c.match(/rgba?\(([^)]+)\)/);if(!m)return null;const p=m[1].split(/[\s,\/]+/).filter(Boolean).map(Number);return{r:p[0],g:p[1],b:p[2],a:p.length>3?p[3]:1}};
  const lin=(v)=>{v/=255;return v<=0.03928?v/12.92:Math.pow((v+0.055)/1.055,2.4)};
  const lum=(c)=>0.2126*lin(c.r)+0.7152*lin(c.g)+0.0722*lin(c.b);
  const ratio=(a,b)=>{const x=lum(a),y=lum(b);return (Math.max(x,y)+0.05)/(Math.min(x,y)+0.05)};
  const over=(top,bot)=>({r:top.r*top.a+bot.r*(1-top.a),g:top.g*top.a+bot.g*(1-top.a),b:top.b*top.a+bot.b*(1-top.a),a:1});
  const hex=(c)=>'#'+[c.r,c.g,c.b].map(v=>Math.round(v).toString(16).padStart(2,'0')).join('').toUpperCase();
  // The effective background behind el: the backgrounds from the root down, composited; null if an image or gradient is in the way.
  const backOf=(el)=>{const chain=[];for(let e=el;e;e=e.parentElement)chain.push(e);let bg={r:255,g:255,b:255,a:1};
    for(const e of chain.reverse()){const s=getComputedStyle(e);if(s.backgroundImage&&s.backgroundImage!=='none')return null;const c=parse(s.backgroundColor);if(c&&c.a>0)bg=over(c,bg);}return bg};
  const opacityOf=(el)=>{let o=1;for(let e=el;e;e=e.parentElement)o*=Number(getComputedStyle(e).opacity||1);return o};
  const visible=(el)=>{if(!el||!el.getClientRects().length)return false;const r=el.getBoundingClientRect();if(r.width<2||r.height<2)return false;
    for(let e=el;e;e=e.parentElement){const s=getComputedStyle(e);if(s.display==='none'||s.visibility==='hidden'||Number(s.opacity)===0)return false;if(s.clip==='rect(0px, 0px, 0px, 0px)'||s.clipPath==='inset(50%)')return false}return true};
  const where=(el)=>{const t=el.closest('[data-testid]');return (t?t.dataset.testid:el.tagName.toLowerCase())+' '+(el.className&&typeof el.className==='string'?el.className.split(' ').filter(c=>/^(text|bg|opacity)-/.test(c)).join(' '):'')};
`;

async function readContrast(tab) {
  return tab.ev(`(()=>{${HELPERS}
    const out={fails:[],unknown:[],n:0};const seen=new Set();const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
    for(let x=w.nextNode();x;x=w.nextNode()){const t=x.textContent.trim();if(!t)continue;const el=x.parentElement;if(!el||seen.has(el))continue;seen.add(el);if(!visible(el))continue;
      // WCAG 1.4.3 exempts an inactive control: a disabled button or field, or one in a disabled fieldset.
      if(el.closest('button:disabled,input:disabled,select:disabled,textarea:disabled,fieldset:disabled,[aria-disabled=true]'))continue;
      const s=getComputedStyle(el);
      // §44's Arrow: its word is painted transparent under the drawn arrow, which takes its parent's colour: that colour is what shows.
      const fg=parse(el.hasAttribute('data-arrow-word')?getComputedStyle(el.parentElement).color:s.color);const bg=backOf(el);out.n++;
      if(!fg||!bg){out.unknown.push({text:t.slice(0,80),where:where(el)});continue}
      const eff=over({...fg,a:fg.a*opacityOf(el)},bg);const r=ratio(eff,bg);const px=parseFloat(s.fontSize);const large=px>=24||(px>=18.66&&Number(s.fontWeight)>=700);const need=large?3:4.5;
      if(r<need-0.005)out.fails.push({text:t.slice(0,80),ratio:Math.round(r*100)/100,need,fg:hex(eff),bg:hex(bg),px,where:where(el)})}
    return out})()`);
}
async function readLabels(tab) {
  return tab.ev(`(()=>{${HELPERS}const out=[];let n=0;
    for(const el of document.querySelectorAll('input,select,textarea')){if(el.type==='hidden'||!visible(el))continue;n++;
      const named=(el.labels&&el.labels.length&&[...el.labels].some(l=>l.textContent.trim()))||(el.getAttribute('aria-label')||'').trim()||el.getAttribute('aria-labelledby')||(el.title||'').trim();
      if(!named)out.push({tag:el.tagName.toLowerCase(),type:el.type||'',where:where(el)})}
    return {n,unnamed:out}})()`);
}
async function readFocus(tab) {
  await tab.ev(`(()=>{document.activeElement&&document.activeElement.blur();window.scrollTo(0,0);return true})()`);
  const out = { n: 0, none: [], weak: [] }; const seen = new Set();
  for (let i = 0; i < FOCUS_TABS; i++) {
    await tab.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9 });
    await tab.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9 });
    await sleep(40);
    const f = await tab.ev(`(()=>{${HELPERS}const el=document.activeElement;if(!el||el===document.body)return null;
      const s=getComputedStyle(el);if(!el.__aa)el.__aa=(window.__aaN=(window.__aaN||0)+1);const key=String(el.__aa);
      const ow=parseFloat(s.outlineWidth)||0;const hasOutline=s.outlineStyle!=='none'&&ow>0;const hasShadow=s.boxShadow&&s.boxShadow!=='none';
      let r=null;if(hasOutline){const c=parse(s.outlineColor);const bg=backOf(el.parentElement||el);if(c&&bg)r=Math.round(ratio(over(c,bg),bg)*100)/100}
      return {key,tag:el.tagName.toLowerCase(),text:(el.textContent||el.value||'').trim().slice(0,60),where:where(el),hasOutline,hasShadow,ratio:r,color:s.outlineColor}})()`);
    if (!f) continue;
    if (seen.has(f.key)) break;
    seen.add(f.key); out.n++;
    if (!f.hasOutline && !f.hasShadow) out.none.push(f);
    else if (f.hasOutline && f.ratio !== null && f.ratio < 3) out.weak.push(f);
  }
  return out;
}

// Sign in once: the session cookie is the browser's, shared by every tab.
{
  const { ev, waitFor, go, close } = await openTab(1280);
  await go('/');
  await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
  await go('/');
  await waitFor(`!!document.querySelector('input[type=password]')`);
  await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
  await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
  if (!(await waitFor(`document.body.textContent.includes('Signed in as')`))) { console.log('FAIL  aa: signed in through the page'); console.log('DONE'); process.exit(0); }
  console.log('PASS  aa: signed in through the page');
  await close();
}

async function readPage(tab, path) {
  await tab.go(path);
  let last = ''; const end = Date.now() + 20000;
  while (Date.now() < end) { await sleep(700); const cur = await tab.ev(`document.body.innerText`); if (cur !== undefined && cur === last && !/\bloading\b/m.test(cur)) break; last = cur; }
  await tab.ev(`(()=>{document.querySelectorAll('details').forEach(d=>{d.open=true});return true})()`); await sleep(400);
  const contrast = await readContrast(tab);
  const labels = await readLabels(tab);
  const focus = await readFocus(tab);
  return { contrast, labels, focus };
}

let read = 0; let findings = 0; const total = PATHS.length * WIDTHS.length;
for (const width of WIDTHS) {
  for (const path of PATHS) {
    const tab = await openTab(width);
    const r = await Promise.race([readPage(tab, path), sleep(PAGE_LIMIT_MS).then(() => 'limit')]);
    await tab.close();
    if (r === 'limit' || !r || !r.contrast) { console.log(`FAIL  aa: ${path} at ${width} did not finish`); continue; }
    read++;
    findings += r.contrast.fails.length + r.contrast.unknown.length + r.labels.unnamed.length + r.focus.none.length + r.focus.weak.length;
    for (const f of r.contrast.fails) console.log(`AA ${JSON.stringify({ path, width, ...f })}`);
    for (const u of r.contrast.unknown) console.log(`UNKNOWN ${JSON.stringify({ path, width, ...u })}`);
    for (const l of r.labels.unnamed) console.log(`LABEL ${JSON.stringify({ path, width, ...l })}`);
    for (const f of r.focus.none) console.log(`FOCUS ${JSON.stringify({ path, width, kind: 'none', ...f })}`);
    for (const f of r.focus.weak) console.log(`FOCUSWEAK ${JSON.stringify({ path, width, ...f })}`);
    console.log(`PAGE ${path} @${width}: ${r.contrast.n} text, ${r.contrast.fails.length} under AA, ${r.contrast.unknown.length} unknown; ${r.labels.n} fields, ${r.labels.unnamed.length} unnamed; ${r.focus.n} focus stops, ${r.focus.none.length} without a style, ${r.focus.weak.length} under 3:1`);
  }
}
console.log(`${read === total ? 'PASS' : 'FAIL'}  aa: ${read} page readings of ${total}`);
console.log(`${findings === 0 ? 'PASS' : 'FAIL'}  aa: ${findings} findings (text under AA, unknown, unnamed fields, focus without a style or under 3:1)`);
console.log('DONE');
process.exit(0);
