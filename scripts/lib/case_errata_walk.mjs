// §41 (the value case discloses its run's current errata; LVRF_PLAN §41) — the browser walk for
// scripts/verify_case_errata.sh, over the Chrome DevTools Protocol. Signs in THROUGH THE PAGE as the steward, by session;
// THROWAWAY CLONE ONLY. Prints PASS/FAIL lines, and DONE.
//
//   node scripts/lib/case_errata_walk.mjs SECTIONS     SECTIONS: a comma list of
//     cases   each case in EXP.cases (a run and a lens): on screen, the errata line in the banners and "Errata on this
//             run" on the executive page, each line with its plain sentence (or neither, for a run with none); under the
//             CFO lens, refused with current_errata where the run has errata; then printed by its Print button and by
//             the browser's print, the print header carrying the errata line under print media. The shell checks the
//             PDFs page by page and counts the print requests.
//     shown   the CFO fixture before its erratum, CFO lens: shown (not refused), no errata line
//     widths  EXP.wide (a run with three errata) at 390, 1024, 1250 and 1440 px: no sideways scroll, the errata line
//             whole inside the window
//
// Env: VITE_PORT CDP_PORT OUT S_EMAIL PW EXP (JSON from SQL) TAG. A case's PDFs: OUT/<TAG>_<label>_{button,browser}.pdf.
import { readFileSync, writeFileSync } from 'node:fs';

const SECTIONS = (process.argv[2] ?? 'cases').split(',');
const E = process.env;
const EXP = JSON.parse(readFileSync(E.EXP, 'utf8'));
const TAG = E.TAG ?? 'errata';
const APP = `http://localhost:${E.VITE_PORT}`;
// The oracle, written here apart from the client: §40's sentences (LVRF_PLAN §40, D2, as approved).
const MEANING = {
  non_customer_credit: "Some of this score's points rest on someone who doesn't work at the customer; under today's rules they would not count.",
  unsourced_figure: "A figure in this run has no source on record, so it can't be relied on.",
  misstated_finding: "One of this run's findings says something its sealed record doesn't support.",
  link_correction: 'Evidence links were corrected after the run was sealed; the sealed score stays as it was.',
};
const banner = (lines) => `${lines.length === 1 ? 'ERRATUM' : `${lines.length} ERRATA`}, recorded after sealing; the sealed record is unchanged: ${lines.join(' · ')}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const check = (c, m, d = '') => console.log(`${c ? 'PASS' : 'FAIL'}  ${TAG}: ${m}${!c && d ? ` — ${String(d).slice(0, 500)}` : ''}`);

const t = await (await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(t.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
let n = 0; const pend = new Map();
ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); } });
const send = (method, params = {}) => new Promise((r) => { const id = ++n; pend.set(id, r); ws.send(JSON.stringify({ id, method, params })); });
const ev = async (expr) => (await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.result?.value;
const waitFor = async (expr, ms = 25000) => { for (let i = 0; i < ms / 200; i++) { if (await ev(expr)) return true; await sleep(200); } return false; };
const size = async (width, height = 900) => { await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 }); await sleep(200); };
const go = async (path) => { await send('Page.navigate', { url: `${APP}${path}` }); await sleep(300); await waitFor(`document.readyState === 'complete'`); };
// Under print media: whether the print header shows the errata line (EB), then the PDF.
const HEADER_LINE = `[...document.querySelectorAll('[data-testid=print-header] [data-testid=banner-errata]')].some(x=>x.getClientRects().length>0)`;
const pdf = async (name) => {
  await send('Emulation.setEmulatedMedia', { media: 'print' }); await sleep(500);
  const shows = await ev(HEADER_LINE);
  const r = await send('Page.printToPDF', { printBackground: true, preferCSSPageSize: true });
  writeFileSync(`${E.OUT}/${TAG}_${name}.pdf`, Buffer.from(r.result.data, 'base64'));
  await send('Emulation.setEmulatedMedia', { media: '' }); await sleep(200);
  return shows;
};
const SCREEN_LINE = `(()=>{const b=[...document.querySelectorAll('[data-testid=banner-errata]')].find(x=>x.getClientRects().length);return b?b.textContent:null})()`;
const LIST = `[...document.querySelectorAll('[data-testid=case-erratum]')].map(li=>({kind:li.dataset.kind,line:li.querySelector('[data-testid=case-erratum-line]')?.textContent??null,meaning:li.querySelector('[data-testid=case-erratum-meaning]')?.textContent??null}))`;
const READY = `!!document.querySelector('[data-testid=executive-page]')`;
const RECORD = `(document.querySelector('[data-testid=print-record-line]')?.dataset.recordLine ?? '')`;
await send('Page.enable'); await send('Runtime.enable'); await size(1280);

await go('/');
await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
await go('/');
await waitFor(`!!document.querySelector('input[type=password]')`);
await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
if (!(await waitFor(`document.body.textContent.includes('Signed in as')`))) { check(false, 'signed in through the page'); console.log('DONE'); process.exit(0); }

if (SECTIONS.includes('cases')) {
  for (const C of EXP.cases) {  // { label, id, lens, errata: [{id, kind, line}] }
    const L = `${C.label}`;
    await go(`/runs/${C.id}/case${C.lens === 'cfo' ? '?lens=cfo' : ''}`);
    const loaded = await waitFor(READY, 30000);
    check(loaded, `${L}: the value case loads (${C.errata.length} current errata)`);
    if (!loaded) continue;
    await sleep(1200);
    const lines = C.errata.map((x) => x.line);
    const line = await ev(SCREEN_LINE);
    if (lines.length) {
      check(line === banner(lines), `${L}: on screen, the banners carry the errata line, every current erratum in its platform words and order`, JSON.stringify({ line, want: banner(lines) }));
      const list = await ev(LIST);
      const want = C.errata.map((x) => ({ kind: x.kind, line: x.line, meaning: MEANING[x.kind] }));
      check(JSON.stringify(list) === JSON.stringify(want), `${L}: "Errata on this run": each line with its plain sentence beneath it, in order`, JSON.stringify({ list, want }));
      check(await ev(`(()=>{const x=document.querySelector('[data-testid=case-errata]');return !!x && document.querySelector('[data-testid=executive-page]').contains(x)})()`), `${L}: the list is on the executive page`);
    } else {
      check(line === null && (await ev(`document.querySelectorAll('[data-testid=banner-errata],[data-testid=case-errata]').length`)) === 0, `${L}: no errata line and no list`, line);
    }
    if (C.lens === 'cfo') {
      const codes = await ev(`[...document.querySelectorAll('[data-testid=cfo-reasons] [data-testid=ask]')].map(a=>a.dataset.code)`);
      const has = codes.includes('current_errata');
      check(lines.length ? has && (await ev(`!!document.querySelector('[data-testid=exec-refused]')`)) : !has,
        lines.length ? `${L}: refused under the CFO lens, its reasons carrying current_errata` : `${L}: no current_errata among the CFO reasons`, JSON.stringify(codes));
    }
    // Printed by its Print button (window.print stubbed; the PDF is the page under print media), then by the browser's.
    await ev(`(()=>{window.print=()=>{};return true})()`);
    await ev(`document.querySelector('[data-testid=print-case]').click()`);
    check(await waitFor(`${RECORD}.includes('print request')`, 15000), `${L}: printed by its Print button (the record line names its print request)`, await ev(RECORD));
    await sleep(800);
    const sb = await pdf(`${L}_button`);
    if (lines.length) check(sb, `${L}: button print: under print media the print header carries the errata line`);
    await ev(`(()=>{window.dispatchEvent(new Event('afterprint'));return true})()`); await sleep(500);
    await go(`/runs/${C.id}/case${C.lens === 'cfo' ? '?lens=cfo' : ''}`); await waitFor(READY, 30000); await sleep(1200);
    check(!(await ev(RECORD)).includes('print request'), `${L}: the browser's print names no print request`, await ev(RECORD));
    const sw = await pdf(`${L}_browser`);
    if (lines.length) check(sw, `${L}: browser print: under print media the print header carries the errata line`);
  }
}

if (SECTIONS.includes('shown')) {
  await go(`/runs/${EXP.fixture}/case?lens=cfo`);
  check(await waitFor(READY, 30000), 'shown: the CFO fixture loads under the CFO lens');
  await sleep(1200);
  check(await ev(`!!document.querySelector('[data-testid=exec-money]') && !document.querySelector('[data-testid=exec-refused]') && !document.querySelector('[data-testid=banner-errata]')`),
    'shown: before its erratum, the CFO lens shows the fixture (not refused), with no errata line');
}

// §41 finding F1 (Brad, 8 Dec 2026): refused under the CFO lens with no customer ask. EXP.nocust is 'ours' (every
// reason the vendor's) or 'mixed' (a customer-side reason among them); EXP.n the number of CFO reasons. The words are
// Brad's, as approved; the page never points to asks that don't exist.
if (SECTIONS.includes('nocust')) {
  const M = EXP.nocust, L = `nocust_${M}`;
  const WORDS = {
    ours: { asks: 'Nothing is needed from your side. This case waits on us:', box: 'Nothing is needed from your side; what would meet it is ours to do.' },
    mixed: { asks: 'No ask is open with you. The reasons under “Why the CFO lens refuses” say why this case is refused.', box: 'No ask is open with you; the reasons above say why.' },
  }[M];
  const exec = `This case is refused under the CFO lens, for ${EXP.n === 1 ? 'one reason' : `${EXP.n} reasons`} set out under “Why the CFO lens refuses”, ${EXP.n === 1 ? 'with' : 'each with'} the question that clears it.`;
  await go(`/runs/${EXP.fixture}/case?lens=cfo`);
  check(await waitFor(READY, 30000), `${L}: the fixture loads under the CFO lens`);
  await sleep(1200);
  const tx = (id) => `document.querySelector('[data-testid=${id}]')?.textContent ?? null`;
  check((await ev(tx('exec-refused'))) === exec, `${L}: the executive page's refusal sentence points to no asks`, await ev(tx('exec-refused')));
  if (M === 'ours') {
    check((await ev(tx('exec-asks-waits'))) === WORDS.asks, `${L}: the asks section reads "${WORDS.asks}"`, await ev(tx('exec-asks-waits')));
    const ours = await ev(`[...document.querySelectorAll('[data-testid=exec-asks-ours] [data-testid=ask]')].map(a=>a.dataset.code+'|'+a.textContent)`);
    const want = 'current_errata|A new run, sealed after this run’s errata, so the CFO lens shows a score with no errata standing against it.Ask: This is ours to fix before the review: can the corrected record be sealed in a new run?';
    check(JSON.stringify(ours) === JSON.stringify([want]), `${L}: followed by the vendor-side ask, current_errata with its question`, JSON.stringify(ours));
    check(!(await ev(`!!document.querySelector('[data-testid=exec-asks-mixed],[data-testid=exec-asks-none],[data-testid=exec-asks]')`)), `${L}: no other asks text`);
  } else {
    check((await ev(tx('exec-asks-mixed'))) === WORDS.asks, `${L}: the asks section reads "${WORDS.asks}"`, await ev(tx('exec-asks-mixed')));
    check(!(await ev(`!!document.querySelector('[data-testid=exec-asks-waits],[data-testid=exec-asks-ours],[data-testid=exec-asks-none],[data-testid=exec-asks]')`)), `${L}: no "waits on us" and no other asks text`);
    const codes = await ev(`[...document.querySelectorAll('[data-testid=cfo-reasons] [data-testid=ask]')].map(a=>a.dataset.code)`);
    check(codes.includes('reference_example') && codes.includes('current_errata'), `${L}: a customer-side reason (reference_example) among the CFO reasons, with current_errata`, JSON.stringify(codes));
  }
  check((await ev(tx('cfo-asks-pointer'))) === WORDS.box, `${L}: the refusal box's last line reads "${WORDS.box}"`, await ev(tx('cfo-asks-pointer')));
  const body = await ev(`document.body.textContent`);
  check(!/the 0 asks|What would meet them is under/.test(body), `${L}: nowhere on the page a pointer to asks that don't exist`, (body.match(/.{0,60}(the 0 asks|What would meet them is under).{0,60}/) || [''])[0]);
  await ev(`(()=>{window.print=()=>{};return true})()`);
  await ev(`document.querySelector('[data-testid=print-case]').click()`);
  check(await waitFor(`${RECORD}.includes('print request')`, 15000), `${L}: printed by its Print button`, await ev(RECORD));
  await sleep(800); await pdf(`${L}_button`);
  await ev(`(()=>{window.dispatchEvent(new Event('afterprint'));return true})()`); await sleep(500);
  await go(`/runs/${EXP.fixture}/case?lens=cfo`); await waitFor(READY, 30000); await sleep(1200);
  await pdf(`${L}_browser`);
  check(!(await ev(RECORD)).includes('print request'), `${L}: printed by the browser's print (no print request named)`);
}

if (SECTIONS.includes('widths')) {
  await go(`/runs/${EXP.wide.id}/case`); await waitFor(READY, 30000); await sleep(1000);
  for (const w of [390, 1024, 1250, 1440]) {
    await size(w); await sleep(600);
    const r = await ev(`(()=>{const b=[...document.querySelectorAll('[data-testid=banner-errata]')].find(x=>x.getClientRects().length);if(!b)return null;const W=document.documentElement.clientWidth,q=b.getBoundingClientRect();
      return {side:document.documentElement.scrollWidth-W,inside:q.left>=0&&q.right<=W+0.5,whole:b.scrollWidth<=b.clientWidth+1,lines:Math.round(q.height/parseFloat(getComputedStyle(b).lineHeight||'16'))}})()`);
    check(r && r.side <= 0 && r.inside && r.whole, `widths @${w}: no sideways scroll; the errata line (${EXP.wide.n} errata) wraps whole inside the window`, JSON.stringify(r));
  }
  await size(1280);
}

console.log('DONE');
ws.close(); process.exit(0);
