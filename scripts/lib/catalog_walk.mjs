// §43 (the solution catalog; LVRF_PLAN §43) — the browser walk for scripts/verify_catalog.sh, over the Chrome DevTools
// Protocol. Signs in THROUGH THE PAGE as the steward, by session; THROWAWAY CLONE ONLY. Prints PASS/FAIL lines, and DONE.
//
//   node scripts/lib/catalog_walk.mjs SECTIONS     SECTIONS: a comma list of
//     case     Curia run 1's value case: the panel on screen, headed "{tenant} offerings claimed to move this outcome",
//              each entry labelled "{tenant}'s claim, not a result", with the ratified offering and the approved claim;
//              under print media the panel is hidden; printed by its Print button and by the browser's print (the shell
//              checks every page of each PDF and counts the print requests)
//     pack     the pack page: the LAR measure's panel, headed "…this measure", labelled, outside the levers, its
//              citations never the pack-citation testid; hidden under print media; printed (OUT/<TAG>_pack_print.pdf)
//     account  Curia's account page: the account card, its panel headed "…this outcome"
//     catalog  the steward's /catalog page: loads, its groups, the ratified entry with its source in plain words, no raw
//              source class, status or family code, no "loading" left; the nav carries Catalog
//     widths   the catalog page, the pack page and the value case at 390, 1024, 1250 and 1440 px: no sideways scroll
//
// Env: VITE_PORT CDP_PORT OUT S_EMAIL PW EXP (JSON from SQL) TAG.
import { readFileSync, writeFileSync } from 'node:fs';

const SECTIONS = (process.argv[2] ?? 'case').split(',');
const E = process.env;
const EXP = JSON.parse(readFileSync(E.EXP, 'utf8'));
const TAG = E.TAG ?? 'w';
const APP = `http://localhost:${E.VITE_PORT}`;
// The oracle, written here apart from the client: Brad's words (9 Dec 2026).
const HEAD = (subject) => `${EXP.tenant} offerings claimed to move this ${subject}`;
const LABEL = `${EXP.tenant}'s claim, not a result`;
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
// A panel as the page shows it: its heading, the labels, the entries.
const PANEL = (sel) => `(()=>{const p=${sel};if(!p)return null;return {heading:p.querySelector('[data-testid=claimed-heading]')?.textContent??null,
  labels:[...p.querySelectorAll('[data-testid=claimed-label]')].map(x=>x.textContent),
  entries:p.querySelectorAll('[data-testid=claimed-claim],[data-testid=claimed-offering]').length,
  offerings:[...p.querySelectorAll('[data-testid=claimed-offering]')].map(x=>x.dataset.key),
  claims:p.querySelectorAll('[data-testid=claimed-claim]').length,
  approvals:[...p.querySelectorAll('[data-testid=claimed-approval]')].map(x=>x.textContent),
  tag:p.querySelector('[data-testid=claimed-heading]')?.tagName}})()`;
const VISIBLE = (sel) => `[...document.querySelectorAll('${sel}')].some(x=>x.getClientRects().length>0)`;
const RECORD = `(document.querySelector('[data-testid=print-record-line]')?.dataset.recordLine ?? '')`;
const panelOk = (p, subject, L, wantKeys) => {
  check(p && p.heading === HEAD(subject), `${L}: the panel is headed "${HEAD(subject)}"`, JSON.stringify(p));
  if (!p) return;
  check(p.entries > 0 && p.labels.length === p.entries && p.labels.every((x) => x === LABEL), `${L}: each entry is labelled "${LABEL}" (${p.entries} entries)`, JSON.stringify(p.labels));
  check(p.approvals.length === p.entries && p.approvals.every((x) => /^Approved by .+ on \d{4}-\d{2}-\d{2}$/.test(x)), `${L}: each entry carries who approved it and when`, JSON.stringify(p.approvals));
  if (wantKeys) check(JSON.stringify([...p.offerings].sort()) === JSON.stringify([...wantKeys].sort()) && p.claims >= 1, `${L}: the ratified offerings and the approved claim (${p.offerings.join(', ')}; ${p.claims} claim)`, JSON.stringify(p));
};
await send('Page.enable'); await send('Runtime.enable'); await size(1280);

await go('/');
await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
await go('/');
await waitFor(`!!document.querySelector('input[type=password]')`);
await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
if (!(await waitFor(`document.body.textContent.includes('Signed in as')`))) { check(false, 'signed in through the page'); console.log('DONE'); process.exit(0); }

const caseKeys = EXP.shown.filter((s) => s.key === 'skillsoft_compliance_suite').map((s) => s.key);
const READY = `!!document.querySelector('[data-testid=executive-page]')`;
if (SECTIONS.includes('case')) {
  const L = 'case';
  await go(`/runs/${EXP.run}/case`);
  check(await waitFor(READY, 30000), `${L}: the value case loads`);
  const has = await waitFor(`!!document.querySelector('[data-testid=claimed-offerings]')`, 15000);
  const p = await ev(PANEL(`document.querySelector('[data-testid=claimed-offerings]')`));
  panelOk(has ? p : null, 'outcome', L, caseKeys);
  check(p?.tag === 'H2', `${L}: the panel's heading is an h2 on the value case`, p?.tag);
  check(!(await ev(`!!document.querySelector('[data-testid=claimed-offerings]')?.closest('[data-testid=executive-page]')`)), `${L}: the panel sits outside the executive page`);
  await media('print');
  check(!(await ev(VISIBLE('[data-testid=claimed-offerings]'))) && !(await ev(`document.body.innerText.includes(${JSON.stringify(LABEL)})`)), `${L}: under print media the panel is hidden (no heading, no label on the page)`);
  await media('');
  await ev(`(()=>{window.print=()=>{};return true})()`);
  await ev(`document.querySelector('[data-testid=print-case]').click()`);
  check(await waitFor(`${RECORD}.includes('print request')`, 15000), `${L}: printed by its Print button (the record line names its print request)`, await ev(RECORD));
  await sleep(800); await pdf('case_button');
  await ev(`(()=>{window.dispatchEvent(new Event('afterprint'));return true})()`); await sleep(500);
  await go(`/runs/${EXP.run}/case`); await waitFor(READY, 30000); await sleep(1500);
  check(!(await ev(RECORD)).includes('print request'), `${L}: the browser's print names no print request`, await ev(RECORD));
  await pdf('case_browser');
}

if (SECTIONS.includes('pack')) {
  const L = 'pack';
  await go(`/packs/${EXP.slug}`);
  check(await waitFor(`!!document.querySelector('[data-testid=measure-heading]')`, 30000), `${L}: the pack page loads`);
  await waitFor(`!!document.querySelector('[data-testid=claimed-offerings]')`, 15000); await sleep(600);
  const SEL = `[...document.querySelectorAll('[data-testid=claimed-offerings]')].find(p=>{let e=p.parentElement;while(e&&!e.querySelector('[data-testid=measure-heading]'))e=e.parentElement;return e&&e.querySelector('[data-testid=measure-heading]').id===${JSON.stringify(`measure-${EXP.lar}`)}})`;
  const p = await ev(PANEL(SEL));
  check(!!p, `${L}: the panel for the LAR measure, in its entry`, JSON.stringify(p));
  panelOk(p, 'measure', L, null);
  check(await ev(`(()=>{const p=${SEL};return !!p&&!p.closest('[data-testid=levers]')})()`), `${L}: the panel sits outside the levers`);
  check(await ev(`[...document.querySelectorAll('[data-testid=claimed-offerings] [data-testid=pack-citation]')].length===0`), `${L}: no panel citation uses the pack-citation testid`);
  const panels = await ev(`document.querySelectorAll('[data-testid=claimed-offerings]').length`);
  check(panels >= 1, `${L}: ${panels} measure panel(s) on the page, only where something is approved`);
  await media('print');
  check(!(await ev(VISIBLE('[data-testid=claimed-offerings]'))), `${L}: under print media the panel is hidden`);
  await media('');
  await pdf('pack_print');
}

if (SECTIONS.includes('account')) {
  const L = 'account';
  await go(`/accounts/${EXP.curia}`);
  const has = await waitFor(`!!document.querySelector('[data-testid=account-claimed] [data-testid=claimed-offerings]')`, 30000);
  check(has, `${L}: the account card "Offerings claimed to move the outcomes" shows`);
  if (has) {
    const p = await ev(PANEL(`document.querySelector('[data-testid=account-claimed] [data-testid=claimed-offerings]')`));
    panelOk(p, 'outcome', L, null);
    await media('print');
    check(!(await ev(VISIBLE('[data-testid=account-claimed]'))), `${L}: under print media the account card is hidden`);
    await media('');
  }
}

if (SECTIONS.includes('catalog')) {
  const L = 'catalog';
  await go('/');
  check(await waitFor(`[...document.querySelectorAll('nav a')].some(a=>a.textContent.trim()==='Catalog'&&a.getAttribute('href')==='/catalog')`, 15000), `${L}: the nav carries Catalog`);
  check(await ev(`(()=>{const n=document.querySelector('nav');return n.scrollWidth<=n.clientWidth+1})()`), `${L}: the nav does not overflow with its sixth link`);
  await go('/catalog');
  check(await waitFor(`!!document.querySelector('[data-testid=catalog-entry]')`, 30000), `${L}: the page loads`);
  await sleep(800);
  const body = await ev(`document.querySelector('[data-testid=catalog]').innerText`);
  const raw = ['published_catalog', 'sow_material', 'instructor_led', 'verification_source', 'evidence_class', 'ratified', 'superseded', 'customer_system', 'vendor_platform', 'human_observer']
    .filter((w) => new RegExp(`\\b${w}\\b`).test(body));
  check(!raw.length, `${L}: no raw source class, status or family code on the page`, raw.join(', '));
  check(!/\bloading\b/i.test(body), `${L}: no "loading" left once loaded`);
  check(!/\b[0-9a-f]{8}-[0-9a-f]{4}-/.test(body), `${L}: no raw id on the page`);
  const a = await ev(`(()=>{const e=[...document.querySelectorAll('[data-testid=catalog-entry]')].find(x=>x.dataset.key==='skillsoft_compliance_suite'&&x.dataset.status==='ratified');return e?{text:e.innerText,group:e.closest('[data-testid=catalog-approved]')!==null}:null})()`);
  check(!!a && a.group && a.text.includes(`Source: ${EXP.tenant}'s published catalog, read 2026-12-01`) && a.text.includes(`Approved by ${EXP.steward} on`), `${L}: the ratified entry, under Approved, its source in plain words and who approved it`, JSON.stringify(a));
  const groups = await ev(`['catalog-pending','catalog-approved','catalog-closed'].map(g=>document.querySelectorAll('[data-testid='+g+'] [data-testid=catalog-entry]').length)`);
  check(groups[0] > 0 && groups[1] > 0 && groups[2] > 0, `${L}: entries under waiting, approved and retired or replaced (${groups.join(', ')})`);
  check(await ev(`document.querySelectorAll('[data-testid=catalog-claim]').length>0`), `${L}: the claims are listed`);
  check(await ev(`!!document.querySelector('[data-testid=entry-history]')`), `${L}: a replaced version shows as earlier`);
  // A form: the steward opens "Record a source…" on a draft and sees the classes in plain words (nothing is sent).
  await ev(`document.querySelector('[data-testid=catalog-pending] [data-testid=entry-source-open]').click()`); await sleep(400);
  const opts = await ev(`[...document.querySelector('[data-testid=source-class]').options].map(o=>o.textContent)`);
  check(JSON.stringify(opts) === JSON.stringify(['Choose…', `${EXP.tenant}'s published catalog`, 'Statement of work material']), `${L}: the source form offers the two classes in plain words`, JSON.stringify(opts));
}

if (SECTIONS.includes('widths')) {
  for (const [name, path, ready] of [['catalog', '/catalog', '[data-testid=catalog-entry]'], ['pack', `/packs/${EXP.slug}`, '[data-testid=claimed-offerings]'], ['case', `/runs/${EXP.run}/case`, '[data-testid=claimed-offerings]']]) {
    await size(1280); await go(path); await waitFor(`!!document.querySelector('${ready}')`, 30000); await sleep(800);
    for (const w of [390, 1024, 1250, 1440]) {
      await size(w); await sleep(600);
      const r = await ev(`(()=>{const W=document.documentElement.clientWidth;const p=document.querySelector('${ready}');const q=p?p.getBoundingClientRect():null;return {side:document.documentElement.scrollWidth-W,inside:!q||(q.left>=-0.5&&q.right<=W+0.5)}})()`);
      check(r && r.side <= 0 && r.inside, `widths @${w}: ${name}: no sideways scroll`, JSON.stringify(r));
    }
  }
  await size(1280);
}

console.log('DONE');
ws.close(); process.exit(0);
