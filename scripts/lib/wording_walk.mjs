// §40 (wording; LVRF_PLAN §40) — the browser walk for scripts/verify_wording.sh, over the Chrome DevTools Protocol.
// Signs in THROUGH THE PAGE as the steward, by session; THROWAWAY CLONE ONLY. Prints PASS/FAIL lines, and DONE.
//
//   node scripts/lib/wording_walk.mjs SECTIONS     SECTIONS: a comma list of
//     header     item 1: 640 to 1600 px in 10 px steps, "Sign out" wholly in view and on top at its centre, no sideways scroll
//     widths     Test 9: at 390, 1024, 1250 and 1440, no sideways scroll on six pages; Sign out reachable (at 390 by Menu)
//     runs       items 2–5 and 8 on Runs: Walked as a local date, "n / 100", plain run labels with the recorded text
//                beneath (never uppercased), "band · N% measured", each erratum line with its plain meaning
//     run        items 5 and 8 on a run page: the health sentence with the payload's N; each erratum with its meaning
//     frame      items 8 and 9: the frame names its engagement and metric; its erratum with its meaning
//     workspace  items 8 and 10: the headline's erratum with its meaning; the first two asks, in the register's order
//     war-empty  item 6 on an empty book: the one sentence, once; no tiles, table, gap or cohort card
//     war        items 3, 6 and 10 with one member: no dash or bare score in the tiles; the gap sentence; the asks on its
//                row (1280) and its card (390)
//     pack       item 7: the wording, short headings, the full name word for word, the contents list, citations not mono
//     case       item 13: the value case printed by its Print button: each of the record line's dates whole within one
//                row of the margin box, with no joiner character (§44 item 3; the PDF is checked by the shell)
//
// Env: VITE_PORT CDP_PORT OUT S_EMAIL PW EXP (JSON from SQL) TAG.
import { readFileSync, writeFileSync } from 'node:fs';

const SECTIONS = (process.argv[2] ?? 'runs').split(',');
const E = process.env;
const EXP = JSON.parse(readFileSync(E.EXP, 'utf8'));
const TAG = E.TAG ?? 'wording';
const APP = `http://localhost:${E.VITE_PORT}`;
// The oracle, written here apart from the client (LVRF_PLAN §40, as approved by Brad, 8 Dec 2026).
const MEANING = {
  non_customer_credit: "Some of this score's points rest on someone who doesn't work at the customer; under today's rules they would not count.",
  unsourced_figure: "A figure in this run has no source on record, so it can't be relied on.",
  misstated_finding: "One of this run's findings says something its sealed record doesn't support.",
  link_correction: 'Evidence links were corrected after the run was sealed; the sealed score stays as it was.',
};
// §44 item 2: the sentences follow the kinds in the order the expectations give them, the erratum line's own order.
const meaningsOf = (kinds) => kinds.filter((k) => k in MEANING).map((k) => MEANING[k]).join(' ');
const CODE_LIKE = ['curia_outside_in', 'curia_lot_acceptance', 'curia_validated', 'customer_zero', "Scott's: scotts_outide_in"];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const check = (c, m, d = '') => console.log(`${c ? 'PASS' : 'FAIL'}  ${TAG}: ${m}${!c && d ? ` — ${String(d).slice(0, 400)}` : ''}`);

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
const shot = async (name, width = 1280) => {
  await size(width); const h = await ev('document.documentElement.scrollHeight');
  await size(width, Math.min(h, 6000)); await sleep(300);
  const r = await send('Page.captureScreenshot', { format: 'png' }); if (r.result?.data) writeFileSync(`${E.OUT}/${TAG}_${name}.png`, Buffer.from(r.result.data, 'base64'));
  await size(width);
};
const texts = (sel) => ev(`[...document.querySelectorAll(${JSON.stringify(sel)})].map(e=>e.textContent)`);
const api = (path) => ev(`fetch(${JSON.stringify(path)}).then(r=>r.json())`);
await send('Page.enable'); await send('Runtime.enable'); await size(1280);

await go('/');
await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
await go('/');
await waitFor(`!!document.querySelector('input[type=password]')`);
await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
if (!(await waitFor(`document.body.textContent.includes('Signed in as')`))) { check(false, 'signed in through the page'); console.log('DONE'); process.exit(0); }

// Sign out: wholly inside the viewport, and the top element at its centre (not covered, not clipped).
const SIGN_OUT = `(()=>{const b=[...document.querySelectorAll('button')].find(x=>x.textContent.trim()==='Sign out'&&x.getClientRects().length);if(!b)return 'none';
  const r=b.getBoundingClientRect(),W=document.documentElement.clientWidth;if(r.left<0||r.right>W||r.width===0)return 'outside '+Math.round(r.left)+'..'+Math.round(r.right)+' of '+W;
  const top=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);return top&&(top===b||b.contains(top))?'ok':'covered by '+(top?top.tagName:'nothing')})()`;
const SIDEWAYS = `document.documentElement.scrollWidth - document.documentElement.clientWidth`;

if (SECTIONS.includes('header')) {
  // Four pages, each swept: Accounts home, an account (its frame), Runs (every account's), the War Room.
  const failing = []; let swept = 0;
  for (const p of ['/', `/accounts/${EXP.curia.id}`, '/runs?all=1', '/book']) {
    await size(1280); await go(p); await waitFor(`document.body.textContent.includes('Sign out') && document.body.textContent.length > 400`); await sleep(1200);
    for (let w = 640; w <= 1600; w += 10) {
      await size(w); await sleep(60); swept++;
      const s = await ev(SIGN_OUT); const x = await ev(SIDEWAYS);
      if (s !== 'ok' || x > 0) failing.push(`${p} @${w}: ${s}${x > 0 ? `, ${x}px sideways` : ''}`);
    }
  }
  check(swept === 4 * 97 && failing.length === 0, `header: at all 97 widths from 640 to 1600 px on four pages (${swept} views), "Sign out" wholly in view and on top at its centre, no sideways scroll`, failing.slice(0, 8).join('; '));
  await size(1250); await shot('header_1250', 1250);
}

if (SECTIONS.includes('widths')) {
  const pages = [['/', 'Accounts home'], [`/accounts/${EXP.curia.id}`, 'an account'], ['/runs', 'Runs'], ['/book', 'the War Room'], [`/packs/${EXP.pack.slug}`, 'a pack page'], [`/runs/${EXP.case_run}/case`, 'the value case']];
  for (const w of [390, 1024, 1250, 1440]) {
    const bad = [];
    for (const [p, name] of pages) {
      await size(w); await go(p); await waitFor(`document.body.textContent.length > 400`); await sleep(1200);
      const x = await ev(SIDEWAYS); if (x > 0) bad.push(`${name} ${x}px sideways`);
      if (w < 640) {
        await ev(`document.querySelector('[data-testid=menu-button]')?.click()`); await sleep(250);
        const s = await ev(SIGN_OUT); if (s !== 'ok') bad.push(`${name}: Sign out by Menu ${s}`);
        await ev(`document.querySelector('[data-testid=menu-button]')?.click()`); await sleep(150);
      } else { const s = await ev(SIGN_OUT); if (s !== 'ok') bad.push(`${name}: Sign out ${s}`); }
    }
    check(bad.length === 0, `widths @${w}: no sideways scroll on the six pages, and Sign out reachable${w < 640 ? ' (by Menu)' : ''}`, bad.join('; '));
  }
  await size(1280);
}

if (SECTIONS.includes('runs')) {
  await go('/runs?all=1');
  const ready = await waitFor(`document.querySelectorAll('[data-testid=runs-row]').length === ${EXP.runs.length}`, 30000); await sleep(800);
  check(ready, `runs: every account's runs, ${EXP.runs.length} rows, as in SQL`, await ev(`document.querySelectorAll('[data-testid=runs-row]').length`));
  const byId = new Map(EXP.runs.map((r) => [r.id, r]));
  const shownRows = await ev(`[...document.querySelectorAll('[data-testid=runs-row]')].map(r=>({
    id: r.dataset.run,
    walked: r.querySelector('[data-testid=runs-walked]')?.textContent ?? null,
    score: r.querySelector('[data-testid=runs-score]')?.textContent ?? null,
    recorded: r.querySelector('[data-testid=runs-source]')?.dataset.recorded ?? null,
    label: r.querySelector('[data-testid=runs-source-label]')?.textContent ?? null,
    labelTT: r.querySelector('[data-testid=runs-source-label]') ? getComputedStyle(r.querySelector('[data-testid=runs-source-label]')).textTransform : null,
    under: r.querySelector('[data-testid=runs-source-recorded]')?.textContent ?? null,
    underTT: r.querySelector('[data-testid=runs-source-recorded]') ? getComputedStyle(r.querySelector('[data-testid=runs-source-recorded]')).textTransform : null,
    health: [...r.querySelectorAll('span')].map(s=>s.textContent).find(x=>/· \\d+% measured$/.test(x)) ?? null,
    erratum: r.querySelector('[data-testid=runs-erratum]')?.textContent ?? null,
    meaning: r.querySelector('[data-testid=erratum-meaning]')?.textContent ?? null }))`);
  // Each row read against its own run, by id (SQL, apart from the client).
  const rows = shownRows.filter((r) => byId.has(r.id));
  check(rows.length === shownRows.length && rows.length === EXP.runs.length, `runs: each row is one of SQL's runs, by id (${rows.length})`);
  const EXPR = rows.map((r) => byId.get(r.id));
  const local = /^\d{4}-\d{2}-\d{2}$/;
  const wk = rows.filter((r) => !r.walked || !local.test(r.walked) || /T|\+00/.test(r.walked));
  check(rows.length > 0 && wk.length === 0, `runs: every Walked cell a plain local date (YYYY-MM-DD), none with "T" or "+00" (${rows.length})`, JSON.stringify(wk.slice(0, 3)));
  const sc = rows.filter((r) => !/^\d+(\.\d+)? \/ 100$/.test(r.score ?? ''));
  check(rows.length > 0 && sc.length === 0, `runs: every score reads "n / 100" (${rows.length})`, JSON.stringify(sc.slice(0, 3).map((r) => r.score)));
  const pv = []; let mapped = 0;
  rows.forEach((r, i) => {
    const want = EXPR[i].source_fixture;
    if (want === null) return;
    if (r.recorded !== want) pv.push(`row ${i + 1}: recorded ${JSON.stringify(r.recorded)} != ${JSON.stringify(want)}`);
    if (CODE_LIKE.includes(want)) {
      mapped++;
      if (!r.under || r.under !== `recorded as: ${want}` || r.underTT !== 'none' || r.label === want || r.labelTT !== 'none') pv.push(`row ${i + 1}: ${JSON.stringify([r.label, r.under, r.underTT, r.labelTT])}`);
    } else if (r.label !== want || r.under !== null || r.labelTT !== 'none') pv.push(`row ${i + 1}: as recorded? ${JSON.stringify([r.label, r.labelTT])}`);
  });
  const seen = new Set(EXPR.map((r) => r.source_fixture).filter((s) => CODE_LIKE.includes(s)));
  check(pv.length === 0 && seen.size === CODE_LIKE.length, `runs: each of the ${CODE_LIKE.length} code-like labels shows a plain label and "recorded as: …" byte equal to the row, never uppercased (${mapped} rows); every other label as recorded, never uppercased`, pv.slice(0, 4).join('; ') + ` | code-like seen: ${seen.size}`);
  const he = rows.filter((r, i) => EXPR[i].health_band !== null && r.health !== `${EXPR[i].health_band} · ${EXPR[i].health_coverage_pct}% measured`);
  check(he.length === 0, `runs: each health badge reads "band · N% measured", N the run's coverage`, JSON.stringify(he.slice(0, 3).map((r) => r.health)));
  const er = []; let withErr = 0;
  rows.forEach((r, i) => {
    const x = EXPR[i];
    if (x.erratum_line === null) { if (r.erratum || r.meaning) er.push(`row ${i + 1}: an erratum shown on a run with none`); return; }
    withErr++;
    if (r.erratum !== x.erratum_line) er.push(`row ${i + 1}: the platform line changed: ${JSON.stringify(r.erratum)}`);
    if (r.meaning !== meaningsOf(x.kinds)) er.push(`row ${i + 1} (${x.kinds}): meaning ${JSON.stringify(r.meaning)}`);
  });
  const kindsSeen = new Set(EXP.runs.flatMap((r) => r.kinds));
  check(withErr > 0 && er.length === 0, `runs: each of the ${withErr} erratum lines byte equal to lvrf_run_erratum_line, with its kinds' plain meanings beside it (kinds on the copy: ${[...kindsSeen].join(', ')})`, er.slice(0, 4).join('; '));
  await shot('runs');
}

if (SECTIONS.includes('run')) {
  await go(`/runs/${EXP.err_run.id}`);
  await waitFor(`!!document.querySelector('[data-testid=health-card], [data-testid=health-coverage-meaning]') && document.querySelectorAll('[data-testid=banner-erratum]').length > 0`, 30000); await sleep(1500);
  // Shown, not only present: the fold that holds the health card opened first, and a hidden sentence is not read.
  await ev(`(()=>{const b=document.querySelector('[data-testid=fold-ledgers-toggle]');if(b&&b.getAttribute('aria-expanded')!=='true')b.click();return true})()`); await sleep(500);
  const he = await ev(`(()=>{const e=document.querySelector('[data-testid=health-coverage-meaning]');return e&&e.getClientRects().length?e.textContent:null})()`);
  check(he === `${EXP.err_run.coverage_pct}% of the health model, by weight, has a measured event. The rest is unmeasured, never scored as zero.`,
    `run: the health sentence, N = the payload's coverage_pct (${EXP.err_run.coverage_pct})`, he);
  const banners = await ev(`[...document.querySelectorAll('[data-testid=banner-erratum]')].filter(b=>b.getClientRects().length).map(b=>b.querySelector('[data-testid=erratum-meaning]')?.textContent ?? null)`);
  const want = EXP.err_run.errata.map((k) => MEANING[k]).sort();
  check(banners.length === want.length && [...banners].sort().every((b, i) => b === want[i]), `run: each of its ${want.length} current errata carries its kind's plain meaning (${EXP.err_run.errata.join(', ')})`, JSON.stringify(banners));
  await shot('run');
}

if (SECTIONS.includes('frame') || SECTIONS.includes('workspace')) {
  await go(`/accounts/${EXP.curia.id}`);
  await waitFor(`!!document.querySelector('[data-testid=frame-confidence-run]') && !!document.querySelector('[data-testid=ws-confidence] [data-testid=top-asks]')`, 30000); await sleep(1500);
}
if (SECTIONS.includes('frame')) {
  const run = await ev(`document.querySelector('[data-testid=frame-confidence-run]')?.textContent ?? null`);
  const line = await ev(`document.querySelector('[data-testid=frame-line]')?.textContent ?? null`);
  check(line === EXP.curia.line && run === `Latest locked run on ${EXP.curia.line}, run ${EXP.curia.run_number}:`,
    `frame: "Latest locked run on {engagement} · {metric}, run N:" (${EXP.curia.line}, run ${EXP.curia.run_number})`, JSON.stringify(run));
  const fe = await ev(`(()=>{const e=document.querySelector('[data-testid=frame-erratum]');return e?{line:e.textContent,meaning:e.parentElement.querySelector('[data-testid=erratum-meaning]')?.textContent??null}:null})()`);
  if (EXP.curia.erratum_line === null) check(fe === null, 'frame: no erratum on a headline run with none', JSON.stringify(fe));
  else check(fe && fe.line === EXP.curia.erratum_line && fe.meaning === meaningsOf(EXP.curia.kinds), `frame: its erratum line, byte equal, with its plain meaning (${EXP.curia.kinds.join(', ')})`, JSON.stringify(fe));
}
if (SECTIONS.includes('workspace')) {
  const ws1 = await ev(`(()=>{const c=document.querySelector('[data-testid=ws-confidence]');if(!c)return null;return {line:c.querySelector('[data-testid=headline-erratum]')?.textContent??null,meaning:c.querySelector('[data-testid=erratum-meaning]')?.textContent??null,
    asks:[...c.querySelectorAll('[data-testid=top-ask]')].map(a=>a.textContent),lines:[...c.querySelectorAll('[data-testid=top-ask],[data-testid=top-asks-more]')].every(a=>getComputedStyle(a).display==='block'),more:c.querySelector('[data-testid=top-asks-more]')?.textContent??null}})()`);
  if (EXP.curia.erratum_line !== null) check(ws1 && ws1.line === EXP.curia.erratum_line && ws1.meaning === meaningsOf(EXP.curia.kinds), `workspace: the headline's erratum line, byte equal, with its plain meaning`, JSON.stringify(ws1));
  const gaps = await api(`/api/value-outcomes/${EXP.curia.outcome_id}/gaps`);
  const reqs = Array.isArray(gaps) ? gaps.map((g) => g.requirement) : null;
  // Brad, 8 Dec 2026: a short list, each ask on its own line with its own full stop, then "and N more".
  const stop = (t) => (/[.!?]$/.test(t.trim()) ? t.trim() : `${t.trim()}.`);
  const wantMore = reqs && reqs.length > 2 ? `and ${reqs.length - 2} more` : null;
  check(reqs && reqs.length > 0 && ws1 && ws1.lines && JSON.stringify(ws1.asks) === JSON.stringify(reqs.slice(0, 2).map(stop)) && ws1.more === wantMore,
    `workspace: under the score, the gap register's first ${Math.min(2, reqs?.length ?? 0)} asks in its order${wantMore ? `, then "and ${reqs.length - 2} more"` : ''} (${reqs?.length ?? 0} open)`, JSON.stringify({ shown: ws1?.asks, more: ws1?.more, register: reqs?.slice(0, 3) }));
  await shot('workspace');
}

const VALUES = `(()=>{const out=[];const w=document.createTreeWalker(document.querySelector('[data-testid=war-room]')??document.body,NodeFilter.SHOW_TEXT);
  for(let x=w.nextNode();x;x=w.nextNode()){const t=x.textContent.trim();if(!/^(-|–|n\\/a|N\\/A|\\d{1,3}\\.\\d)$/.test(t))continue;const el=x.parentElement;if(!el||!el.getClientRects().length)continue;out.push(t+' in '+((el.closest('[data-testid]')?.dataset.testid)??el.tagName))}return out})()`;
if (SECTIONS.includes('war-empty')) {
  await go('/book'); await waitFor(`!!document.querySelector('[data-testid=book-empty-note]')`, 30000); await sleep(1500);
  const s = await ev(`(()=>({notes:document.querySelectorAll('[data-testid=book-empty-note]').length,note:document.querySelector('[data-testid=book-empty-note]')?.textContent.trim()??null,
    tiles:!!document.querySelector('[data-testid=book-tiles]'),table:!!document.querySelector('[data-testid=book-table]'),gap:!!document.querySelector('[data-testid=confirmation-gap]'),
    cohortEmpty:!!document.querySelector('[data-testid=book-empty]'),notIn:!!document.querySelector('[data-testid=not-in-book]'),dashes:${VALUES}}))()`);
  check(s.notes === 1 && s.note === 'No live customer accounts yet: the War Room counts only those. Reference examples and your own account are listed below, never counted.',
    'war-empty: the one sentence, once', JSON.stringify(s.note));
  check(!s.tiles && !s.table && !s.gap && !s.cohortEmpty && s.notIn && s.dashes.length === 0, 'war-empty: no tiles, table, confirmation gap or cohort card (its book-empty line), no "—" tile; "Not in the book" stays', JSON.stringify(s));
  await shot('war_empty');
}

if (SECTIONS.includes('war')) {
  await go('/book');
  const ready = await waitFor(`document.querySelectorAll('[data-testid=book-row]').length === 1 && !document.querySelector('[data-testid=book-row]').textContent.includes('…')`, 40000); await sleep(1500);
  check(ready, 'war: one member row (Curia, unmarked on the clone)');
  const s = await ev(`(()=>({tiles:!!document.querySelector('[data-testid=book-tiles]'),note:document.querySelectorAll('[data-testid=book-empty-note]').length,dashes:${VALUES},
    gap:document.querySelector('[data-testid=confirmation-gap]')?.textContent??null}))()`);
  check(s.tiles && s.note === 0 && s.dashes.length === 0, 'war: the tiles shown, the empty sentence not; no value shown as "-", "–", "n/a" or a bare score', JSON.stringify(s.dashes));
  const raw = await api('/api/book');
  const g = raw?.book?.confirmation_gap;
  check(g && s.gap && s.gap.includes(`It is not reported until there are ${g.needs} verified outcomes, and its spread is not given until there are ${g.dispersion_needs}.`) && !/not below/.test(s.gap),
    `war: the gap sentence, its numbers from GET /api/book (${g?.needs}, ${g?.dispersion_needs})`, s.gap);
  const outcomes = (raw?.accounts?.[0]?.outcomes.list ?? []).map((o) => o.id);
  const reqs = [];
  for (const o of outcomes) { const r = await api(`/api/value-outcomes/${o}/gaps`); if (Array.isArray(r)) reqs.push(...r.map((x) => x.requirement)); }
  const asksAt = async (sel) => ev(`(()=>{const c=document.querySelector(${JSON.stringify(sel)});return c?{asks:[...c.querySelectorAll('[data-testid=top-ask]')].map(a=>a.textContent),lines:[...c.querySelectorAll('[data-testid=top-ask],[data-testid=top-asks-more]')].every(a=>getComputedStyle(a).display==='block'),more:c.querySelector('[data-testid=top-asks-more]')?.textContent??null}:null})()`);
  const stop = (t) => (/[.!?]$/.test(t.trim()) ? t.trim() : `${t.trim()}.`);
  const wantMore = reqs.length > 2 ? `and ${reqs.length - 2} more` : null;
  const row = await asksAt('[data-testid=book-row-confidence]');
  check(reqs.length > 0 && row && row.lines && JSON.stringify(row.asks) === JSON.stringify(reqs.slice(0, 2).map(stop)) && row.more === wantMore, `war: the row's first two asks, in the register's order (${reqs.length} open)`, JSON.stringify({ row, register: reqs.slice(0, 3) }));
  await shot('war');
  await size(390); await go('/book'); await waitFor(`document.querySelectorAll('[data-testid=book-card]').length === 1`, 30000); await sleep(1500);
  const card = await asksAt('[data-testid=book-card]');
  check(card && card.lines && JSON.stringify(card.asks) === JSON.stringify(reqs.slice(0, 2).map(stop)) && card.more === wantMore, 'war @390: the card\'s first two asks, the same', JSON.stringify(card));
  await shot('war_390', 390); await size(1280);
}

if (SECTIONS.includes('pack')) {
  await go(`/packs/${EXP.pack.slug}`); await waitFor(`document.querySelectorAll('[data-testid=measure-heading]').length > 0`, 30000); await sleep(800);
  const p = await ev(`(()=>({body:document.body.textContent,
    headings:[...document.querySelectorAll('[data-testid=measure-heading]')].filter(h=>h.getClientRects().length).map(h=>({id:h.id,short:h.textContent,rest:h.parentElement.parentElement.querySelector('[data-testid=measure-name-rest]')?.textContent??null})),
    contents:[...document.querySelectorAll('[data-testid=contents-measure]')].map(a=>({href:a.getAttribute('href'),text:a.textContent,target:!!document.getElementById((a.getAttribute('href')||'').slice(1))})),
    mono:[...document.querySelectorAll('[data-testid=pack-citation]')].filter(c=>getComputedStyle(c).fontFamily.includes('monospace')||c.className.includes('font-mono')).length,
    cites:document.querySelectorAll('[data-testid=pack-citation]').length,
    claimNote:document.querySelector('[data-testid=claim-note]')?.textContent??null}))()`);
  check(p.body.includes('What you can claim, as a hypothesis, not as a result') && !p.body.includes('What you can claim against')
    && p.claimNote === "A result is claimed only when the customer's own system of record measures it and a named person there verifies it."
    && p.body.includes('Claimable as a hypothesis'), 'pack: "What you can claim, as a hypothesis, not as a result", its note, and "Claimable as a hypothesis"', JSON.stringify(p.claimNote));
  const names = new Set(EXP.pack.names);
  const bad = p.headings.filter((h) => h.short.includes(' (') || !names.has(h.rest ? `${h.short} ${h.rest.replace(/ — $/, '')}` : h.short));
  check(p.headings.length > 0 && bad.length === 0, `pack: no heading contains " ("; each measure's full name on the page, heading and the line below, word for word (${p.headings.length} measures, ${p.headings.filter((h) => h.rest).length} with a parenthetical)`, JSON.stringify(bad.slice(0, 2)));
  const ids = p.headings.map((h) => `#${h.id}`);
  check(p.contents.length === p.headings.length && p.contents.every((c, i) => c.href === ids[i] && c.target && c.text === p.headings[i].short),
    `pack: the contents list, one entry per measure, each linking to it (${p.contents.length})`, JSON.stringify({ contents: p.contents.length, headings: p.headings.length, first: p.contents.find((c, i) => c.href !== ids[i]) }));
  check(p.cites > 0 && p.mono === 0, `pack: no citation in mono (${p.cites} citations)`, p.mono);
  await shot('pack');
}

if (SECTIONS.includes('case')) {
  await go(`/runs/${EXP.case_run}/case`);
  await waitFor(`!!document.querySelector('[data-testid=print-case]')`, 30000); await sleep(1500);
  await ev(`(()=>{window.print=()=>{};return true})()`);
  await ev(`document.querySelector('[data-testid=print-case]').click()`);
  await waitFor(`(document.querySelector('[data-testid=print-record-line]')?.dataset.recordLine ?? '').includes('print request')`, 15000); await sleep(800);
  const rl = await ev(`(()=>{const s=document.querySelector('[data-testid=print-record-line]');return s?{line:s.dataset.recordLine,css:s.textContent}:null})()`);
  const dates = (rl?.line ?? '').match(/\d{4}-\d{2}-\d{2}/g) ?? [];
  // §44 item 3: the code breaks the rows (CSS "\A ") only at " · " joints, so each date is whole in one row, and no joiner
  // character is left anywhere.
  const held = dates.every((d) => rl.css.includes(d));
  check(rl && dates.length > 0 && held && !/[\u2060\u00a0]/.test(rl.css) && !/[\u2060\u00a0]/.test(rl.line), `case: the record line's ${dates.length} date(s) each whole within one row of the margin box, with no joiner character`, JSON.stringify(rl?.css?.slice(0, 200)));
  writeFileSync(`${E.OUT}/${TAG}_case.json`, JSON.stringify({ record_line: rl?.line ?? '' }));
  await send('Emulation.setEmulatedMedia', { media: 'print' }); await sleep(400);
  const r = await send('Page.printToPDF', { printBackground: true, preferCSSPageSize: true });
  writeFileSync(`${E.OUT}/${TAG}_case.pdf`, Buffer.from(r.result.data, 'base64'));
  await send('Emulation.setEmulatedMedia', { media: '' });
  check(true, `case: printed by its Print button to ${TAG}_case.pdf`);
}

console.log('DONE');
ws.close(); process.exit(0);
