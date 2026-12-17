// §42 (3.1 cleanup; LVRF_PLAN §42, approved by Brad, 8 Dec 2026, D1–D3 as recommended) — the browser walk for
// scripts/verify_cleanup_dec.sh, over the Chrome DevTools Protocol. Signs in THROUGH THE PAGE as the steward, by session;
// THROWAWAY CLONE ONLY. Prints PASS/FAIL lines, and DONE.
//
//   node scripts/lib/cleanup_dec_walk.mjs SECTIONS     SECTIONS: a comma list of
//     home    Accounts home: every erratum line with its plain sentence beneath it; the band "No live customer accounts
//             yet", and "engagements yet" nowhere on the page (items 1 and 2)
//     w7      Curia's workspace, W7: every erratum line with its plain sentence beneath it (item 3)
//     widths  Accounts home and Curia's W7 at 390, 1024, 1250 and 1440 px: no sideways scroll; each sentence shown,
//             beneath its line
//     case    Curia run 1's value case printed by its Print button and by the browser's print (item 4; the shell reads
//             the PDFs)
//     pov     Curia's point of view printed (item 4)
//     story   EXP.story, one page: its sealed ledger numbers, each left-out run of them in one row naming where the full
//             story has them, every ledger reference resolving; printed one page and full (item 5, D1)
//     run     EXP.run13 (two or more current errata) under print media: page one carries each erratum's line with its
//             sentence, "Errata, in full" each full text; the header says so; printed (item 6, D2)
//     single  EXP.single (one current erratum) under print media: page one's text, written for the shell to compare
//             with main's (D2 leaves one erratum as it was)
//
// Env: VITE_PORT CDP_PORT OUT S_EMAIL PW EXP (JSON from SQL) TAG. PDFs: OUT/<TAG>_<name>.pdf.
import { readFileSync, writeFileSync } from 'node:fs';

const SECTIONS = (process.argv[2] ?? 'home').split(',');
const E = process.env;
const EXP = JSON.parse(readFileSync(E.EXP, 'utf8'));
const TAG = E.TAG ?? 'cleanup';
const APP = `http://localhost:${E.VITE_PORT}`;
// The oracle, written here apart from the client: §40's sentences (LVRF_PLAN §40, D2, as approved), in their order.
const MEANING = {
  non_customer_credit: "Some of this score's points rest on someone who doesn't work at the customer; under today's rules they would not count.",
  unsourced_figure: "A figure in this run has no source on record, so it can't be relied on.",
  misstated_finding: "One of this run's findings says something its sealed record doesn't support.",
  link_correction: 'Evidence links were corrected after the run was sealed; the sealed score stays as it was.',
};
// §44 item 2: the sentences follow the kinds in the order the expectations give them, the erratum line's own order.
const meaningOf = (kinds) => kinds.filter((k) => k in MEANING).map((k) => MEANING[k]).join(' ');
const LINES = new Map(EXP.lines.map((x) => [x.line, x.kinds]));  // lvrf_run_erratum_line -> the run's current kinds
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
const media = async (m) => { await send('Emulation.setEmulatedMedia', { media: m }); await sleep(400); };
const pdf = async (name) => {
  await media('print');
  const r = await send('Page.printToPDF', { printBackground: true, preferCSSPageSize: true });
  writeFileSync(`${E.OUT}/${TAG}_${name}.pdf`, Buffer.from(r.result.data, 'base64'));
  await media('');
};
const RECORD = `(document.querySelector('[data-testid=print-record-line]')?.dataset.recordLine ?? '')`;
// Each erratum line (by testid) on screen, with what follows it: the sentence element, its text, and where both sit.
const PAIRS = (sel) => `[...document.querySelectorAll('[data-testid=${sel}]')].filter(x=>x.getClientRects().length).map(x=>{const m=x.nextElementSibling;const ok=m&&m.dataset.testid==='erratum-meaning';
  const a=x.getBoundingClientRect(),b=ok?m.getBoundingClientRect():null;return {line:x.textContent,meaning:ok?m.textContent:null,shown:!!(ok&&m.getClientRects().length),beneath:!!b&&b.top>=a.bottom-1}})`;
await send('Page.enable'); await send('Runtime.enable'); await size(1280);

await go('/');
await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
await go('/');
await waitFor(`!!document.querySelector('input[type=password]')`);
await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
if (!(await waitFor(`document.body.textContent.includes('Signed in as')`))) { check(false, 'signed in through the page'); console.log('DONE'); process.exit(0); }

const pairsChecked = (where, pairs) => {
  const bad = pairs.filter((p) => { const k = LINES.get(p.line); return !k || p.meaning !== meaningOf(k) || !p.shown || !p.beneath; });
  check(pairs.length > 0 && bad.length === 0, `${where}: each of its ${pairs.length} erratum lines has its plain sentence beneath it, as its kinds give`, JSON.stringify(bad.length ? bad : pairs).slice(0, 500));
};
const loadHome = async () => {
  await go('/');
  await waitFor(`!!document.querySelector('[data-testid=accounts-home]') && !document.querySelector('[data-testid=row-loading]') && document.querySelectorAll('[data-testid=headline-erratum]').length > 0`, 40000);
  await waitFor(`[...document.querySelectorAll('[data-testid=headline-erratum]')].every(x=>x.nextElementSibling&&x.nextElementSibling.dataset.testid==='erratum-meaning')`, 8000);
  await sleep(800);
};
const W7 = `document.querySelector('[data-testid=w7]')`;
const loadW7 = async () => {
  await go(`/accounts/${EXP.curia}`);
  await waitFor(`!!${W7} && ${W7}.querySelectorAll('[data-testid=w7-erratum]').length > 0`, 40000);
  await waitFor(`[...${W7}.querySelectorAll('[data-testid=w7-erratum]')].every(x=>x.nextElementSibling&&x.nextElementSibling.dataset.testid==='erratum-meaning')`, 8000);
  // W7 renders inside the workspace step that holds it ("Run and lock"), folded once done: opened by its own toggle.
  await ev(`(()=>{const st=${W7}.closest('section[data-step]');if(st&&st.dataset.open!=='true')st.querySelector('[data-step-toggle]').click();return true})()`);
  await waitFor(`${W7}.getClientRects().length > 0`, 8000);
  await ev(`(()=>{${W7}.scrollIntoView();return true})()`); await sleep(800);
};

if (SECTIONS.includes('home')) {
  await loadHome();
  pairsChecked('home', await ev(PAIRS('headline-erratum')));
  check(await ev(`[...document.querySelectorAll('[data-testid=headline-erratum]')].some(x=>x.closest('a')?.getAttribute('href')==='/accounts/${EXP.curia}')`), 'home: Curia\'s row carries its erratum line');
  const band = await ev(`document.querySelector('[data-testid=band-empty]')?.textContent ?? null`);
  check(band === 'No live customer accounts yet', 'home: the band reads "No live customer accounts yet" (D3)', band);
  check(!(await ev(`/engagements yet/.test(document.body.textContent)`)), 'home: "engagements yet" nowhere on the page');
}

if (SECTIONS.includes('w7')) {
  await loadW7();
  const pairs = await ev(PAIRS('w7-erratum'));
  pairsChecked('w7', pairs);
}

if (SECTIONS.includes('widths')) {
  for (const w of [390, 1024, 1250, 1440]) {
    await size(w);
    await loadHome();
    const side = await ev(`document.documentElement.scrollWidth - document.documentElement.clientWidth`);
    const p = await ev(PAIRS('headline-erratum'));
    check(side <= 0 && p.length > 0 && p.every((x) => x.shown && x.beneath), `widths @${w}: Accounts home, no sideways scroll; each sentence shown beneath its line (${p.length})`, JSON.stringify({ side, p }));
    await loadW7();
    const side7 = await ev(`document.documentElement.scrollWidth - document.documentElement.clientWidth`);
    const p7 = await ev(PAIRS('w7-erratum'));
    check(side7 <= 0 && p7.length > 0 && p7.every((x) => x.shown && x.beneath), `widths @${w}: Curia's W7, no sideways scroll; each sentence shown beneath its line (${p7.length})`, JSON.stringify({ side7, p7 }));
  }
  await size(1280);
}

if (SECTIONS.includes('case')) {
  const READY = `!!document.querySelector('[data-testid=executive-page]')`;
  await go(`/runs/${EXP.run1}/case`); check(await waitFor(READY, 30000), 'case: Curia run 1\'s value case loads'); await sleep(1200);
  await ev(`(()=>{window.print=()=>{};return true})()`);
  await ev(`document.querySelector('[data-testid=print-case]').click()`);
  check(await waitFor(`${RECORD}.includes('print request')`, 15000), 'case: printed by its Print button (the record line names its print request)', await ev(RECORD));
  await sleep(800); await pdf('case_button');
  await ev(`(()=>{window.dispatchEvent(new Event('afterprint'));return true})()`); await sleep(500);
  await go(`/runs/${EXP.run1}/case`); await waitFor(READY, 30000); await sleep(1200);
  check(!(await ev(RECORD)).includes('print request'), 'case: the browser\'s print names no print request');
  await pdf('case_browser');
}

if (SECTIONS.includes('pov')) {
  await go(`/accounts/${EXP.curia}/pov`);
  check(await waitFor(`!!document.querySelector('[data-testid=print-record-line]')`, 30000), 'pov: Curia\'s point of view loads'); await sleep(1500);
  await pdf('pov');
}

if (SECTIONS.includes('story')) {
  await go(`/stories/${EXP.story}?form=onepage`);
  check(await waitFor(`!!document.querySelector('[data-testid=story-body][data-form=onepage] [data-testid=ledger]')`, 30000), 'story: the issued story loads, one page');
  await sleep(1200);
  const L = await ev(`(()=>{const b=document.querySelector('[data-testid=story-body]');
    return {rows:[...b.querySelectorAll('[data-testid=ledger] tbody tr')].map(r=>r.dataset.testid==='ledger-gap'?{gap:[+r.dataset.from,+r.dataset.to],text:r.textContent}:{n:+r.dataset.n}),
      refs:[...b.querySelectorAll('[data-testid=ledger-ref]')].map(x=>+x.dataset.n),missing:b.querySelectorAll('[data-testid=ledger-ref-missing]').length}})()`);
  const all = EXP.ledger;  // the sealed ledger numbers, in order (SQL, from the payload)
  const seq = L.rows.flatMap((r) => (r.gap ? Array.from({ length: r.gap[1] - r.gap[0] + 1 }, (_, i) => r.gap[0] + i) : [r.n]));
  check(JSON.stringify(seq) === JSON.stringify(all), `story: the ledger's rows cover its sealed numbers 1–${all.length} once each, in order, kept as sealed (D1)`, JSON.stringify({ seq, all }));
  const shown = new Set(L.rows.filter((r) => !r.gap).map((r) => r.n)), refs = new Set(L.refs);
  check(L.missing === 0 && [...refs].every((x) => shown.has(x)), 'story: every ledger reference on the page resolves to an entry shown', JSON.stringify({ missing: L.missing, refs: [...refs] }));
  check([...shown].every((x) => refs.has(x)), 'story: every entry shown is cited on the page (the left-out ones are only in the full story)', JSON.stringify([...shown].filter((x) => !refs.has(x))));
  const gaps = L.rows.filter((r) => r.gap);
  const SECT = ['What outside-in research found', 'What they chose', 'How it went'];
  const okText = (g) => new RegExp(`^${g.gap[0] === g.gap[1] ? g.gap[0] : `${g.gap[0]}–${g.gap[1]}`}: in the full story(, under “(${SECT.join('|')})”)?\\.$`).test(g.text);
  check(gaps.length > 0 && gaps.every(okText), `story: ${gaps.length} row(s) say where the left-out numbers are: ${gaps.map((g) => JSON.stringify(g.text)).join('; ')}`, JSON.stringify(gaps));
  writeFileSync(`${E.OUT}/${TAG}_story_gaps.json`, JSON.stringify(gaps.map((g) => g.text)));
  await ev(`(()=>{window.print=()=>{};return true})()`);
  await pdf('story_onepage');
  await go(`/stories/${EXP.story}`);
  await waitFor(`!!document.querySelector('[data-testid=story-body][data-form=full] [data-testid=ledger]')`, 30000); await sleep(1200);
  check((await ev(`document.querySelectorAll('[data-testid=ledger-gap]').length`)) === 0 && (await ev(`document.querySelectorAll('[data-testid=ledger-entry]').length`)) === all.length,
    `story: the full story lists all ${all.length} entries and no gap row`);
  await pdf('story_full');
}

if (SECTIONS.includes('run')) {
  const R = EXP.run13;  // { id, rn, errata: [{ kind, line, right }] }
  await go(`/runs/${R.id}`);
  check(await waitFor(`!!document.querySelector('[data-testid=run-page]') && document.querySelectorAll('[data-testid=banner-erratum]').length > 0`, 30000), `run: run ${R.rn} loads (${R.errata.length} current errata)`);
  await sleep(1200); await media('print');
  const S = await ev(`(()=>{const v=(x)=>!!x&&x.getClientRects().length>0;const one=document.querySelector('[data-testid=print-page-one]');const brief=one&&one.querySelector('[data-testid=print-errata-brief]');
    const full=document.querySelector('[data-testid=print-errata-in-full]');const hdr=document.querySelector('[data-testid=print-header] [data-testid=banner-erratum-line]');
    return {brief:v(brief)?[...brief.querySelectorAll('[data-testid=print-erratum-brief]')].map(b=>({line:b.firstElementChild.textContent,meaning:b.querySelector('[data-testid=print-erratum-brief-meaning]')?.textContent??null})):null,
      fullOnOne:one?one.querySelectorAll('[data-testid=banner-erratum]').length:-1,full:v(full)?full.querySelectorAll('[data-testid=banner-erratum]').length:0,
      last:!!full&&!full.nextElementSibling&&full.parentElement.lastElementChild===full,hdr:hdr?hdr.textContent:null}})()`);
  const want = R.errata.map((x) => ({ line: x.line, meaning: MEANING[x.kind] }));
  check(JSON.stringify(S.brief) === JSON.stringify(want) && S.fullOnOne === 0, `run: page one carries each of its ${want.length} errata as its line with its plain sentence, and no full text (D2)`, JSON.stringify(S));
  check(S.full === want.length && S.last, `run: "Errata, in full" carries the ${want.length} full texts, after the rest of the run`, JSON.stringify(S));
  check(/^\d+ ERRATA\. Full text at the end\. Recorded after sealing/.test(S.hdr ?? ''), 'run: the print header says "Full text at the end"', S.hdr);
  await media('');
  await pdf('run13');
}

if (SECTIONS.includes('single')) {
  await go(`/runs/${EXP.single.id}`);
  check(await waitFor(`!!document.querySelector('[data-testid=run-page]') && document.querySelectorAll('[data-testid=banner-erratum]').length > 0`, 30000), `single: run ${EXP.single.rn} loads (one current erratum)`);
  await sleep(1200); await media('print');
  const one = await ev(`(()=>{const o=document.querySelector('[data-testid=print-page-one]');const h=document.querySelector('[data-testid=print-header] [data-testid=banner-erratum-line]');
    return {one:o?o.innerText:null,hdr:h?h.innerText:null,brief:!!document.querySelector('[data-testid=print-errata-brief]'),full:!!document.querySelector('[data-testid=print-errata-in-full]')}})()`);
  writeFileSync(`${E.OUT}/${TAG}_single_pageone.json`, JSON.stringify(one));
  check(one.one !== null && !one.brief && !one.full, 'single: one erratum prints on page one in full, with no brief list and no "Errata, in full"', JSON.stringify(one));
  await media('');
}

console.log('DONE');
ws.close(); process.exit(0);
