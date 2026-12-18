// S4 (3.1; LVRF_PLAN §23, approved by Brad 19 Nov 2026) — the browser walk for scripts/verify_s4_form_confirmation.sh.
// Signs in by session as the steward and drives the forms THROUGH THE PAGE; THROWAWAY CLONE ONLY (rule 9).
//
//   node scripts/lib/s4_walk.mjs PART   PART is one of: record, warn, refused, supersede, basis, fullconfirm, all
//
//   record       "Record a source…": every field typed long (a 600-character, multi-line what-it-states with curly
//                quotes); the confirmation shows each field byte for byte with its count; Back keeps the fields;
//                Confirm records exactly what was shown (the stored row, field by field)
//   warn         D2: What it states equal to the quote is warned ("This summary repeats the quote word for word") and
//                may be confirmed; it records
//   refused      another pair identical (Where it came from = How it was read): the form says so and its button stays
//                disabled; no request is sent, no row is written
//   supersede    "Supersede…": a reason that repeats the old row's how-read is said at the form; then a reason of its
//                own: the confirmation shows the old row's what-it-states in full, every new field and the reason
//   basis        the pack basis: a note that repeats the capability's claim, then the entry's name, is said at the form;
//                then a note of its own: the confirmation shows the metric, the entry and the note in full; the basis
//                links its note (pack_basis_evidence_id)
//   fullconfirm  an existing confirmation (the opening of a citation) quotes a 600-character what-it-states in full
//
// W6 (LVRF_PLAN §37, Brad 27 Nov 2026): "Add evidence", W6 on the account's walk (its pack basis set by "basis" first):
//   w6record     every field typed long; the confirmation's lead in D3's words; each field in full with its count;
//                nothing sent before "Confirm"; "Back" keeps every value; the stored row and its link read back
//   w6warn       What it states equal to the quote: warned, and recorded
//   w6refused    Where it came from = How it was read: said at the form, the button disabled, no request
//   w6class      a vendor publication's class: its two lines and "The class is fixed once recorded."; stored
//   w6locator    a located cell: document, value, scale, table, row, column and how it was read; stored
//   w6statement  a person's statement, AI-sourced yes with its query and tool; stored
//   w6run        the run page's "Add evidence" (the same card), once: its lead names the run's metric; "Back"
//   w6           all seven; WIDTH=390 runs w6record at phone width (no sideways scroll)
//
// Env: VITE_PORT, CDP_PORT, DB, S_EMAIL, PW, INST (the fixture account), METRIC, CLAIM, ENTRY, SHOTS; for W6 also
// OUTCOME (the fixture outcome), RUN, RUN_METRIC and RUN_OUTCOME (a run whose card takes evidence), WIDTH.
import { execFileSync } from 'node:child_process';
import { writeFileSync } from 'node:fs';

const PART = process.argv[2] ?? 'all';
const E = process.env;
const APP = `http://localhost:${E.VITE_PORT}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const ok = (m) => console.log(`  PASS  ${m}`);
const bad = (m) => console.log(`  FAIL  ${m}`);
const check = (c, m, d = '') => (c ? ok(m) : bad(`${m}${d ? ` — ${d}` : ''}`));
const psql = (sql) => execFileSync('psql', ['-X', '-At', '-d', E.DB, '-c', sql]).toString().replace(/\n$/, '');
const lit = (s) => `'${String(s).replace(/'/g, "''")}'`;

const t = await (await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(t.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
let n = 0; const pend = new Map(); const requests = [];
ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); }
  if (m.method === 'Network.requestWillBeSent' && m.params.request.method === 'POST') requests.push(m.params.request.url);
});
// §45 item 6 (the s4 stall, 7 Dec 2026): every DevTools call has a limit. One that does not answer in SEND_MS fails a
// check naming the call, and the walk goes on with an empty answer rather than waiting without end.
const SEND_MS = Number(E.SEND_MS ?? 60000);
const send = (method, params = {}) => new Promise((r) => {
  const id = ++n;
  const timer = setTimeout(() => { if (pend.has(id)) { pend.delete(id); bad(`DevTools ${method} did not answer within ${SEND_MS} ms (the call that stalled)`); r({ timeout: true }); } }, SEND_MS);
  pend.set(id, (m) => { clearTimeout(timer); r(m); });
  ws.send(JSON.stringify({ id, method, params }));
});
const ev = async (expr) => (await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.result?.value;
const waitFor = async (expr, ms = 15000) => { for (let i = 0; i < ms / 200; i++) { if (await ev(expr)) return true; await sleep(200); } return false; };
// The form as the person sees it: scrolled into view, the screenshot clipped to it.
async function shot(name, scope) {
  if (!E.SHOTS) return;
  const box = await ev(`(()=>{const el=${scope};if(!el)return null;el.scrollIntoView({block:'start'});const r=el.getBoundingClientRect();return {x:r.left+scrollX,y:r.top+scrollY,w:r.width,h:r.height}})()`);
  await sleep(200);
  const r = await send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true, ...(box ? { clip: { x: box.x, y: box.y, width: box.w, height: Math.min(box.h, 6000), scale: 1 } } : {}) });
  writeFileSync(`${E.SHOTS}/${name}.png`, Buffer.from(r.result.data, 'base64'));
}
// THROUGH THE PAGE: a control is clicked only when a person could see it (rendered, with a box), never by script alone.
const VISIBLE = `(el)=>!!el&&el.offsetParent!==null&&el.getClientRects().length>0`;
const setField = (scope, labelText, value) => ev(`(()=>{
  const root=${scope}; if(!root) return 'no scope';
  const l=[...root.querySelectorAll('label')].find(x=>x.textContent.includes(${JSON.stringify(labelText)})); if(!l) return 'no label '+${JSON.stringify(labelText)};
  const el=l.querySelector('input,select,textarea'); if(!el) return 'no field';
  const proto=el.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:el.tagName==='SELECT'?HTMLSelectElement.prototype:HTMLInputElement.prototype;
  Object.getOwnPropertyDescriptor(proto,'value').set.call(el,${JSON.stringify(value)});
  el.dispatchEvent(new Event('input',{bubbles:true})); el.dispatchEvent(new Event('change',{bubbles:true})); return true })()`);
const setTestid = (scope, testid, value) => ev(`(()=>{const root=${scope};const el=root&&root.querySelector('[data-testid=${testid}]');if(!el)return 'no '+${JSON.stringify(testid)};
  const proto=el.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:el.tagName==='SELECT'?HTMLSelectElement.prototype:HTMLInputElement.prototype;
  Object.getOwnPropertyDescriptor(proto,'value').set.call(el,${JSON.stringify(value)});el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));return true})()`);
const button = (scope, text) => `(()=>{const root=${scope}||document;return [...root.querySelectorAll('button')].find(e=>e.textContent.trim()===${JSON.stringify(text)})||null})()`;
const click = async (scope, text) => ev(`(()=>{const b=${button(scope, text)};if(!(${VISIBLE})(b)||b.disabled)return false;b.click();return true})()`);
const enabled = (scope, text) => ev(`(()=>{const b=${button(scope, text)};return !!b&&!b.disabled})()`);
const fieldValues = (scope) => ev(`(()=>{const root=${scope};const c=root&&root.querySelector('[data-testid=confirm-text]');if(!c)return null;
  return {lead:c.querySelector('[data-testid=confirm-lead]')?.textContent??'',
    fields:[...c.querySelectorAll('[data-testid=confirm-field]')].map(f=>({label:f.getAttribute('data-label'),value:f.querySelector('[data-testid=confirm-value]').textContent,count:f.querySelector('[data-testid=confirm-count]').textContent,note:f.querySelector('[data-testid=confirm-note]')?.textContent??null})),
    warnings:[...c.querySelectorAll('[data-testid=confirm-warning]')].map(w=>w.textContent), text:c.textContent}})()`);
const unmetText = (scope) => ev(`(()=>{const root=${scope};return root?root.textContent:''})()`);

async function signIn() {
  await send('Page.navigate', { url: `${APP}/` }); await waitFor(`document.readyState === 'complete'`);
  await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
  await send('Page.navigate', { url: `${APP}/` }); await waitFor(`!!document.querySelector('input[type=password]')`);
  await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
  await click('document', 'Sign in');
  return waitFor(`document.body.textContent.includes('Signed in as')`);
}
const openAccount = async () => {
  await send('Page.navigate', { url: `${APP}/accounts/${E.INST}` });
  if (!(await waitFor(`!!document.querySelector('[data-testid=account-detail] summary')`, 20000))) return false;
  // As a person does: open "Account detail" by its summary, where the account's evidence (card 01c) is.
  await ev(`(()=>{const d=document.querySelector('[data-testid=account-detail]');if(!d.open)d.querySelector('summary').click();return d.open})()`);
  return waitFor(`(()=>{const a=document.querySelector('[data-testid=account-evidence]');return (${VISIBLE})(a)&&!a.textContent.includes('loading')})()`, 20000);
};
const yes = (scope) => ev(`(()=>{const r=${scope};const b=r&&r.querySelector('[data-testid=form-confirm-yes]');if(!(${VISIBLE})(b))return false;b.click();return true})()`);
const back = (scope) => ev(`(()=>{const r=${scope};const b=r&&r.querySelector('[data-testid=form-confirm-back]');if(!(${VISIBLE})(b))return false;b.click();return true})()`);
const clickTestid = (scope, testid) => ev(`(()=>{const r=${scope};const b=r&&r.querySelector('[data-testid=${testid}]');if(!(${VISIBLE})(b))return false;b.click();return true})()`);
const RS = `document.querySelector('[data-testid=record-source]')`;
async function openRecordSource() {
  for (let i = 0; i < 20; i++) {
    if (await ev(`!!${RS}`)) return true;
    await clickTestid(`document.querySelector('[data-testid=account-evidence]')`, 'record-source-open'); await sleep(300);
  }
  return false;
}
async function fillSource(scope, v) {
  const r = [
    await setTestid(scope, 'source-kind', v.kind), await setTestid(scope, 'source-summary', v.summary),
    await setTestid(scope, 'source-provenance', v.provenance), await setTestid(scope, 'source-reference', v.reference),
    await setTestid(scope, 'about-choice', 'account'), await setTestid(scope, 'evidence-form-choice', 'quote'),
  ];
  await sleep(200);
  r.push(await setField(scope, 'Quote (', v.quote), await setField(scope, 'How it was read', v.howRead));
  await sleep(300);
  return r.every((x) => x === true) ? true : r.find((x) => x !== true);
}
const NOW = Date.now();
const LONG = `Fixture (S4, ${NOW}): the account’s “dollar retention” statement, kept long on purpose.\n` +
  'It runs past every cut a confirmation used to make: '.repeat(10) + 'and ends here.';
const base = (tag) => ({
  kind: 'public_filing', summary: `${LONG} [${tag}]`,
  provenance: `S4 fixture source, ${tag}: a published filing (fictional, not a source)`,
  reference: `https://example.invalid/s4/${tag}/${NOW}`,
  quote: `Dollar retention was 98 percent in the period (${tag}).`,
  howRead: `Read from the fixture filing's key metrics section, first bullet (${tag}).`,
});
const rowBySummary = (summary) => psql(`SELECT id || '|' || kind || '|' || summary || '|' || provenance || '|' || coalesce(source_reference,'') || '|' || coalesce(quote_text,'') || '|' || coalesce(how_read,'') || '|' || evidence_form FROM evidence WHERE institution_id = ${lit(E.INST)} AND summary = ${lit(summary)} ORDER BY captured_at DESC LIMIT 1`);
const count = () => Number(psql(`SELECT count(*) FROM evidence WHERE institution_id = ${lit(E.INST)}`));

await send('Page.enable'); await send('Runtime.enable'); await send('Network.enable');
const WIDTH = Number(E.WIDTH ?? 1280);
await send('Emulation.setDeviceMetricsOverride', { width: WIDTH, height: 900, deviceScaleFactor: 1, mobile: WIDTH < 600 });
check(await signIn(), `the steward signs in by session (${E.S_EMAIL})`);
const W6_PARTS = ['w6record', 'w6warn', 'w6refused', 'w6class', 'w6locator', 'w6statement', 'w6run'];
const parts = PART === 'all' ? ['record', 'warn', 'refused', 'supersede', 'basis', 'fullconfirm'] : PART === 'w6' ? W6_PARTS : [PART];

// ── W6 (§37) ──
// W6 renders once, in workspace step 2's body; folded, that body is hidden and inert. W6 is the one a person can see.
const W6 = `([...document.querySelectorAll('[data-testid=w6]')].find((x)=>(${VISIBLE})(x)&&!!x.querySelector('form'))||null)`;
// The outcome's short id in the lead: Brad's ruling (a), 7 Dec 2026 (steward safety: a confirmation names its item).
const W6_LEAD = (metric, supports, outcome) => `Record this evidence on ${metric} (outcome ${String(outcome).slice(0, 8)}). It supports ${supports}, and is recorded unverified; a person verifies it by opening the source.`;
async function openW6() {
  if (!(await openAccount())) return false;
  // As a person does: the walk sits in a workspace step; open the step that holds W6 by its own toggle if it is closed.
  for (let i = 0; i < 20; i++) {
    if (await ev(`!!${W6}`)) return true;
    await ev(`(()=>{for(const w of document.querySelectorAll('[data-testid=w6]')){const st=w.closest('[data-step][data-open]');const t=st&&st.dataset.open==='false'&&st.querySelector('[data-step-toggle]');if(t){t.click();break}}return true})()`);
    await sleep(400);
  }
  console.log(`  info  W6 not found: ${await ev(`JSON.stringify([...document.querySelectorAll('[data-testid=w6]')].map(w=>{const st=w.closest('[data-step][data-open]');const d=w.closest('details');return {state:w.dataset.state,visible:(${VISIBLE})(w),form:!!w.querySelector('form'),step:st?st.dataset.testid+':'+st.dataset.open:null,details:d?d.dataset.testid+':'+d.open:null,text:w.textContent.slice(0,120)}}))`)}`);
  return false;
}
async function fillW6(scope, v) {
  const r = [
    await setField(scope, 'Where it came from', v.provenance), await setField(scope, 'Kind', v.kind),
    await setField(scope, 'Citation, export ID or URL', v.reference ?? ''),
    await setField(scope, 'What it states', v.summary), await setField(scope, 'Supports', v.supports),
    await setTestid(scope, 'about-choice', 'account'),
    await setField(scope, 'AI-sourced', v.ai ? 'true' : 'false'), await setField(scope, 'Simulated', 'false'),
  ];
  await sleep(300);
  if (v.cls) r.push(await setTestid(scope, 'figure-class-select', v.cls));
  r.push(await setTestid(scope, 'evidence-form-choice', v.form)); await sleep(300);
  if (v.form === 'quote') r.push(await setField(scope, 'Quote (', v.quote));
  if (v.form === 'locator') {
    r.push(await setField(scope, 'Document', v.loc.document), await setField(scope, 'Located value', String(v.loc.value)), await setField(scope, 'Scale', v.loc.scale),
      await setField(scope, 'Table', v.loc.table), await setField(scope, 'Row', v.loc.row), await setField(scope, 'Column', v.loc.column));
  }
  if (v.form !== 'statement') r.push(await setField(scope, 'How it was read', v.howRead));
  if (v.ai) r.push(await setField(scope, 'Research query', v.query), await setField(scope, 'Research tool', v.tool));
  await sleep(300);
  return r.every((x) => x === true) ? true : r.find((x) => x !== true);
}
const w6base = (tag) => ({
  kind: 'public_filing', supports: 'baseline', form: 'quote',
  summary: `W6 fixture (${NOW}): the account’s “recordable incident” line, kept long on purpose.\n` + 'A confirmation must show all of it, never a cut; '.repeat(11) + `and ends here [${tag}].`,
  provenance: `W6 fixture source, ${tag}: a published filing (fictional, not a source)`,
  reference: `https://example.invalid/w6/${tag}/${NOW}`,
  quote: `Recordable incidents were 2.2 per 200,000 hours (${tag}).`,
  howRead: `Read from the fixture filing's safety section, the first table (${tag}).`,
});
const w6row = (summary) => psql(`SELECT e.id || '|' || e.kind || '|' || e.summary || '|' || e.provenance || '|' || coalesce(e.source_reference,'') || '|' || coalesce(e.quote_text,'') || '|' || coalesce(e.how_read,'') || '|' || e.evidence_form || '|' || coalesce(l.supports::text,'') || '|' || coalesce(e.published_figure_class,'') || '|' || e.ai_sourced || '|' || e.simulated || '|' || e.source_verified || '|' || coalesce(e.locator::text,'') || '|' || coalesce(e.research_query,'') || '|' || coalesce(e.research_tool,'') FROM evidence e LEFT JOIN value_outcome_evidence l ON l.evidence_id = e.id AND l.value_outcome_id = ${lit(E.OUTCOME)} WHERE e.summary = ${lit(summary)} ORDER BY e.captured_at DESC LIMIT 1`).split('|');
const w6count = () => Number(psql(`SELECT count(*) FROM value_outcome_evidence WHERE value_outcome_id = ${lit(E.OUTCOME)}`));
// One W6 act through the page: fill, Submit, read the confirmation; optionally Back and Submit again; Confirm; the row.
async function w6act(tag, v, want, { backFirst = false, confirm = true } = {}) {
  check(await openW6(), `${tag}: W6 "Add evidence" opens on the account's walk`);
  const fill = await fillW6(W6, v);
  check(fill === true, `${tag}: every field typed`, String(fill));
  const before = w6count(); requests.length = 0;
  check(await click(W6, 'Submit'), `${tag}: "Submit" shows the confirmation`, await unmetText(W6));
  await sleep(400);
  const c = await fieldValues(W6); await shot(`w6_${tag}_confirm_${WIDTH}`, W6);
  check(requests.length === 0 && w6count() === before, `${tag}: nothing is sent before "Confirm"`);
  if (backFirst) {
    await back(W6); await sleep(300);
    const kept = await ev(`(()=>{const r=${W6};const vals=[...r.querySelectorAll('textarea,input,select')].map(x=>x.value);return !r.querySelector('[data-testid=confirm-text]')&&vals.includes(${JSON.stringify(v.summary)})&&vals.includes(${JSON.stringify(v.provenance)})&&vals.includes(${JSON.stringify(v.howRead ?? '')})})()`);
    check(kept, `${tag}: "Back" returns to the fields, every value kept`);
    await click(W6, 'Submit'); await sleep(400);
  }
  if (!confirm) return c;
  await yes(W6); await sleep(1500);
  return c;
}
const fieldsOf = (c) => Object.fromEntries((c?.fields ?? []).map((f) => [f.label, f]));
const sameFields = (c, want) => { const got = fieldsOf(c); return Object.entries(want).filter(([k, w]) => got[k]?.value !== (w === '' ? '—' : w)).map(([k]) => `${k}: ${JSON.stringify(got[k]?.value ?? null).slice(0, 60)}`); };
const countsRight = (c, want) => { const got = fieldsOf(c); return Object.entries(want).filter(([k, w]) => got[k] && got[k].count !== (w === '' ? '(none)' : `(${[...w].length} characters)`)).map(([k]) => k); };

const T0 = Date.now(); const PART_MS = Number(E.PART_MS ?? 120000);   // §45 item 6: no act over its limit
for (const part of parts) {
  const tp = Date.now();
  console.log(`  time  ${part}: starts at +${((tp - T0) / 1000).toFixed(1)} s`);
  if (part === 'record') {
    check(await openAccount() && await openRecordSource(), 'record: "Record a source…" opens on the account page');
    const v = base('record');
    check(await fillSource(RS, v) === true, 'record: every field typed (a 600-character, multi-line what-it-states with curly quotes)');
    const before = count(); requests.length = 0;
    check(await click(RS, 'Record the source'), 'record: "Record the source" shows the confirmation');
    await sleep(400);
    const c = await fieldValues(RS); await shot('s4_record_confirm', RS);
    const want = { 'What it states': v.summary, 'Where it came from': v.provenance, 'Citation, export ID or URL': v.reference, 'The quote': v.quote, 'How it was read': v.howRead, 'Kind': 'Public filing', 'What it rests on': 'A quote' };
    const got = Object.fromEntries((c?.fields ?? []).map((f) => [f.label, f]));
    const mism = Object.entries(want).filter(([k, w]) => got[k]?.value !== w).map(([k]) => k);
    check(c && mism.length === 0, 'record: the confirmation shows every field byte for byte as typed (no slice, no ellipsis)', mism.join(', '));
    const cnt = Object.entries(want).filter(([k, w]) => got[k] && got[k].count !== `(${[...w].length} characters)`).map(([k]) => k);
    check(c && cnt.length === 0 && got['What it states']?.count === `(${[...v.summary].length} characters)`, `record: each field carries its character count (What it states: ${[...v.summary].length})`, cnt.join(', '));
    check(c && got['What it is about']?.value.length > 0, `record: it names what the evidence is about ("${got['What it is about']?.value ?? ''}")`);
    check(requests.length === 0 && count() === before, 'record: nothing is sent before "Confirm"');
    await back(RS); await sleep(300);
    const kept = await ev(`(()=>{const r=${RS};return r.querySelector('[data-testid=source-summary]').value===${JSON.stringify(v.summary)}&&r.querySelector('[data-testid=source-provenance]').value===${JSON.stringify(v.provenance)}&&!r.querySelector('[data-testid=confirm-text]')})()`);
    check(kept, 'record: "Back" returns to the fields, unchanged');
    await click(RS, 'Record the source'); await sleep(300);
    await yes(RS);
    await waitFor(`!document.querySelector('[data-testid=record-source]')`, 10000);
    const row = rowBySummary(v.summary).split('|');
    check(row.length >= 8 && row[1] === 'public_filing' && row[2] === v.summary && row[3] === v.provenance && row[4] === v.reference && row[5] === v.quote && row[6] === v.howRead && row[7] === 'quote',
      'record: "Confirm" records exactly what was shown, field by field (the stored row)', row.slice(1).map((x) => x.slice(0, 30)).join(' | '));
    console.log(`  info  record: row ${row[0]?.slice(0, 8)}`);
  }
  if (part === 'warn') {
    check(await openAccount() && await openRecordSource(), 'warn: "Record a source…" opens');
    const v = base('warn'); v.summary = v.quote;
    await fillSource(RS, v);
    check(await click(RS, 'Record the source'), 'warn: What it states equal to the quote does not block the form (D2)');
    await sleep(400);
    const c = await fieldValues(RS); await shot('s4_warn_confirm', RS);
    check(c && c.warnings.some((w) => w.startsWith('This summary repeats the quote word for word')), 'warn: the confirmation warns "This summary repeats the quote word for word"', JSON.stringify(c?.warnings));
    const before = count();
    await yes(RS);
    await waitFor(`!document.querySelector('[data-testid=record-source]')`, 10000);
    check(count() === before + 1 && rowBySummary(v.quote) !== '', 'warn: "Confirm" records it: warned, not refused (route and database accept the pair)');
  }
  if (part === 'refused') {
    check(await openAccount() && await openRecordSource(), 'refused: "Record a source…" opens');
    const v = base('refused'); v.howRead = v.provenance;
    await fillSource(RS, v);
    const said = await unmetText(RS);
    check(said.includes('How it was read repeats Where it came from'), 'refused: another pair identical (Where it came from = How it was read) is said at the form');
    const before = count(); requests.length = 0;
    check(!(await enabled(RS, 'Record the source')), 'refused: its button is disabled, with the reason beside it');
    await click(RS, 'Record the source'); await sleep(500);
    check(requests.length === 0 && count() === before, 'refused: no request is sent and no row is written');
    await shot('s4_refused_form', RS);
  }
  if (part === 'supersede') {
    check(await openAccount(), 'supersede: the account page opens');
    const old = base('record');
    const rowId = psql(`SELECT id FROM evidence WHERE institution_id = ${lit(E.INST)} AND summary = ${lit(old.summary)} AND superseded_by_id IS NULL LIMIT 1`);
    const ROW = `document.querySelector('[data-testid=account-evidence-row][data-evidence="${rowId}"]')`;
    const SUP = `${ROW}?.querySelector('[data-testid=supersede]')`;
    for (let i = 0; i < 15 && !(await ev(`!!${SUP}`)); i++) { await clickTestid(ROW, 'supersede-open'); await sleep(300); }
    check(rowId !== '' && await ev(`!!${SUP}`), `supersede: "Supersede…" opens on row ${rowId.slice(0, 8)}`);
    const v = base('supersede');
    await fillSource(SUP, v);
    await setTestid(SUP, 'supersede-reason', old.howRead); await sleep(300);
    check((await unmetText(SUP)).includes('Why it is superseded repeats How it was read of the row it supersedes'), 'supersede: a reason that repeats the old row\'s How it was read is said at the form (the 15 Nov act)');
    check(!(await enabled(SUP, 'Supersede this evidence')), 'supersede: its button is disabled');
    const reason = 'S4 fixture: superseded to check the full confirmation, with a reason of its own.';
    await setTestid(SUP, 'supersede-reason', reason); await sleep(300);
    check(await click(SUP, 'Supersede this evidence'), 'supersede: a reason of its own shows the confirmation');
    await sleep(400);
    const c = await fieldValues(SUP); await shot('s4_supersede_confirm', SUP);
    const got = Object.fromEntries((c?.fields ?? []).map((f) => [f.label, f.value]));
    check(c && c.lead.includes(old.summary), "supersede: the lead quotes the old row's What it states in full");
    check(c && got['What it states'] === v.summary && got['How it was read'] === v.howRead && got['Why it is superseded'] === reason, 'supersede: every new field and the reason, in full');
    await yes(SUP);
    await waitFor(`!${SUP}`, 10000); await sleep(500);
    const act = psql(`SELECT reason FROM governance_acts WHERE act = 'supersede' AND subject_id = ${lit(rowId)} ORDER BY at DESC LIMIT 1`);
    check(act === reason && psql(`SELECT superseded_by_id IS NOT NULL FROM evidence WHERE id = ${lit(rowId)}`) === 't', 'supersede: "Confirm" supersedes it, the act carrying the reason as shown');
  }
  if (part === 'basis') {
    check(await openAccount(), 'basis: the account page opens');
    // As a person does: the walk is step 2; open it by its own "Show ▸" if it is closed.
    await ev(`(()=>{const t=document.querySelector('[data-testid=ws-step-2] [data-step-toggle]');if(t&&t.textContent.includes('Show'))t.click();return !!t})()`);
    const SCOPE = `(()=>{const f=[...document.querySelectorAll('form')].find(x=>[...x.querySelectorAll('button')].some(b=>b.textContent.trim()==='Set the basis'));return f&&(${VISIBLE})(f)?f.parentElement:null})()`;
    check(await waitFor(`!!${SCOPE}`, 15000), 'basis: the pack basis form is on the walk');
    const entryId = psql(`SELECT id FROM industry_measures WHERE name = ${lit(E.ENTRY)} AND deleted_at IS NULL LIMIT 1`);
    await setField(SCOPE, 'Pack entry', entryId);
    await setField(SCOPE, 'Basis note', E.CLAIM); await sleep(300);
    check((await unmetText(SCOPE)).includes("the basis note repeats the capability's claim on this entry"), "basis: a note that repeats the capability's claim is said at the form (eed11e02)");
    check(!(await enabled(SCOPE, 'Set the basis')), 'basis: its button is disabled');
    await setField(SCOPE, 'Basis note', `  ${E.ENTRY.toUpperCase()}  `); await sleep(300);
    check((await unmetText(SCOPE)).includes("the basis note repeats the entry's name"), "basis: a note that repeats the entry's name (in other case and spacing) is said at the form (D5)");
    const note = 'S4 fixture: the account reports this rate on the same definition and denominator as the pack entry.';
    await setField(SCOPE, 'Basis note', note); await sleep(300);
    check(await click(SCOPE, 'Set the basis'), 'basis: a note of its own shows the confirmation');
    await sleep(400);
    const c = await fieldValues(SCOPE); await shot('s4_basis_confirm', SCOPE);
    const got = Object.fromEntries((c?.fields ?? []).map((f) => [f.label, f.value]));
    check(c && got['Pack entry'] === E.ENTRY && got['Basis note'] === note && got['Metric'] === E.METRIC_NAME, 'basis: the confirmation shows the metric, the entry and the note, in full', JSON.stringify(got));
    await yes(SCOPE); await sleep(2000);
    const linked = psql(`SELECT e.summary FROM business_metrics m JOIN evidence e ON e.id = m.pack_basis_evidence_id WHERE m.id = ${lit(E.METRIC)}`);
    check(linked === note, 'basis: "Confirm" sets the basis, its note linked to the metric (pack_basis_evidence_id)', linked.slice(0, 60));
  }
  if (part === 'w6record') {
    const v = w6base(`record-${WIDTH}`);
    const want = { 'Kind': 'Public filing', 'What it states': v.summary, 'Where it came from': v.provenance, 'Citation, export ID or URL': v.reference,
      'What it is about': 'this account', 'What it rests on': 'A quote', 'The quote': v.quote, 'How it was read': v.howRead, 'Supports': 'The baseline', 'AI-sourced': 'No', 'Simulated': 'No' };
    const c = await w6act('w6record', v, want, { backFirst: true });
    check(c && c.lead === W6_LEAD(E.METRIC_NAME, 'the baseline', E.OUTCOME), 'w6record: the lead reads in D3\'s words, naming the metric, the outcome by its short id, and what it supports', c?.lead);
    const mism = sameFields(c, want);
    check(c && mism.length === 0, `w6record: the confirmation shows every field byte for byte as typed (${[...v.summary].length}-character, multi-line What it states with curly quotes)`, mism.join('; '));
    const cnt = countsRight(c, want);
    check(c && cnt.length === 0, 'w6record: each field carries its character count', cnt.join(', '));
    const row = w6row(v.summary);
    check(row[1] === 'public_filing' && row[2] === v.summary && row[3] === v.provenance && row[4] === v.reference && row[5] === v.quote && row[6] === v.howRead && row[7] === 'quote' && row[8] === 'baseline' && row[10] === 'false' && row[11] === 'false' && row[12] === 'false',
      'w6record: "Confirm" records exactly what was shown: the stored row field by field, linked to the outcome as the baseline, unverified', row.slice(1, 13).map((x) => x.slice(0, 24)).join(' | '));
    if (WIDTH < 600) { const wide = await ev('document.documentElement.scrollWidth'); check(wide <= WIDTH, `w6record: at ${WIDTH}, no sideways scroll`, wide); }
  }
  if (part === 'w6warn') {
    const v = w6base('warn'); v.summary = v.quote;
    const c = await w6act('w6warn', v, {});
    check(c && c.warnings.some((w) => w.startsWith('This summary repeats the quote word for word')), 'w6warn: the confirmation warns "This summary repeats the quote word for word"', JSON.stringify(c?.warnings));
    check(w6row(v.quote)[8] === 'baseline', 'w6warn: "Confirm" records it: warned, not refused');
  }
  if (part === 'w6refused') {
    check(await openW6(), 'w6refused: W6 opens');
    const v = w6base('refused'); v.howRead = v.provenance;
    await fillW6(W6, v);
    check((await unmetText(W6)).includes('How it was read repeats Where it came from'), 'w6refused: Where it came from = How it was read is said at the form');
    const before = w6count(); requests.length = 0;
    check(!(await enabled(W6, 'Submit')), 'w6refused: "Submit" is disabled, with the reason beside it');
    await click(W6, 'Submit'); await sleep(600);
    const posted = requests.filter((u) => u.includes('/evidence')).length;
    check(posted === 0 && w6count() === before, 'w6refused: no request is sent and no row is written', `posted ${posted}`);
    await shot('w6_refused_form', W6);
  }
  if (part === 'w6class') {
    const v = { ...w6base('class'), kind: 'vendor_publication', supports: 'impact_basis', cls: 'activity_count',
      provenance: 'W6 fixture source, class: a vendor case study about this account (fictional, not a source)' };
    const c = await w6act('w6class', v, {});
    const f = fieldsOf(c)['What kind of figure it gives'];
    check(c && c.lead === W6_LEAD(E.METRIC_NAME, 'the basis for the impact', E.OUTCOME), 'w6class: the lead says "the basis for the impact"', c?.lead);
    check(!!f && /^Activity count\. It can support: .+\. It cannot support: .+\.$/.test(f.value), 'w6class: the class shows with its two lines, in full', f?.value);
    const note = f?.note ?? null;   // read from the confirmation as shown, before "Confirm" (not the live page after it)
    check(note === 'The class is fixed once recorded.', 'w6class: under its two lines, "The class is fixed once recorded."', note);
    const row = w6row(v.summary);
    check(row[1] === 'vendor_publication' && row[8] === 'impact_basis' && row[9] === 'activity_count', 'w6class: recorded with its class, supporting the impact basis', row.slice(1, 10).map((x) => x.slice(0, 20)).join(' | '));
  }
  if (part === 'w6locator') {
    const v = { ...w6base('locator'), form: 'locator', loc: { document: `W6 fixture 10-K (fictional, ${NOW})`, value: 2.2, scale: 'units', table: 'Safety performance', row: 'Total recordable incident rate', column: 'FY2025' } };
    const want = { 'What it rests on': 'A located cell', 'Document': v.loc.document, 'Value': '2.2', 'Scale': 'units', 'Table': v.loc.table, 'Row': v.loc.row, 'Column': v.loc.column, 'How it was read': v.howRead };
    const c = await w6act('w6locator', v, want);
    const mism = sameFields(c, want);
    check(c && mism.length === 0, 'w6locator: the confirmation shows the located cell, part by part, and how it was read', mism.join('; '));
    const row = w6row(v.summary); const loc = JSON.parse(row[13] || '{}');
    check(row[7] === 'locator' && loc.document === v.loc.document && Number(loc.value) === 2.2 && loc.scale === 'units' && loc.table === v.loc.table && loc.row === v.loc.row && loc.column === v.loc.column && row[6] === v.howRead,
      'w6locator: recorded with the located cell as shown', row[13]);
  }
  if (part === 'w6statement') {
    const v = { ...w6base('statement'), kind: 'observation', reference: '', form: 'statement', ai: true,
      query: `W6 fixture research query (${NOW}): the account's published recordable incident rate`, tool: 'W6 fixture research tool (fictional)' };
    delete v.quote; delete v.howRead;
    const want = { 'Kind': 'Observation', 'Citation, export ID or URL': '', 'What it rests on': "A person's statement", 'AI-sourced': 'Yes', 'Research query': v.query, 'Research tool': v.tool };
    const c = await w6act('w6statement', v, want);
    const mism = sameFields(c, want);
    check(c && mism.length === 0 && !fieldsOf(c)['The quote'] && !fieldsOf(c)['How it was read'], "w6statement: a person's statement, AI-sourced, with its query and tool in full (no quote, no how-read)", mism.join('; '));
    const row = w6row(v.summary);
    check(row[7] === 'statement' && row[10] === 'true' && row[14] === v.query && row[15] === v.tool, 'w6statement: recorded as a statement, AI-sourced, with its query and tool', row.slice(7, 16).map((x) => x.slice(0, 24)).join(' | '));
  }
  if (part === 'w6run') {
    await send('Page.navigate', { url: `${APP}/runs/${E.RUN}` });
    check(await waitFor(`(()=>{const b=document.querySelector('[data-testid=add-evidence-open]');return (${VISIBLE})(b)})()`, 20000), 'w6run: the run page offers "Add evidence…"');
    await clickTestid('document', 'add-evidence-open');
    const RC = `document.querySelector('#add-evidence-form')`;
    await waitFor(`!!${RC}?.querySelector('form')`, 10000);
    const v = w6base('run');
    await fillW6(RC, v);
    requests.length = 0;
    check(await click(RC, 'Submit'), 'w6run: "Submit" shows the confirmation (the same card, D2)', await unmetText(RC));
    await sleep(400);
    const c = await fieldValues(RC); await shot('w6_run_confirm', RC);
    check(c && c.lead === W6_LEAD(E.RUN_METRIC, 'the baseline', E.RUN_OUTCOME), "w6run: its lead names the run's metric and its outcome's short id", c?.lead);
    check(c && sameFields(c, { 'What it states': v.summary, 'Where it came from': v.provenance }).length === 0, 'w6run: every field in full');
    await back(RC); await sleep(300);
    check(requests.length === 0 && !(await ev(`!!${RC}.querySelector('[data-testid=confirm-text]')`)), 'w6run: "Back" returns to the form, and nothing was sent');
  }
  if (part === 'fullconfirm') {
    check(await openAccount(), 'fullconfirm: the account page opens');
    const rowId = psql(`SELECT id FROM evidence WHERE institution_id = ${lit(E.INST)} AND summary = ${lit(E.LONG_SUMMARY)} LIMIT 1`);
    const ROW = `document.querySelector('[data-testid=account-evidence-row][data-evidence="${rowId}"]')`;
    for (let i = 0; i < 15 && !(await ev(`!!${ROW}?.querySelector('[data-testid=open-source-supports]')`)); i++) {
      await clickTestid(ROW, 'open-source-open'); await sleep(300);
    }
    await setTestid(ROW, 'open-source-supports', 'false');
    await setTestid(ROW, 'open-source-why', 'S4 fixture: opened only to read its confirmation in full.'); await sleep(300);
    await click(ROW, 'Record the opening'); await sleep(400);
    const said = await ev(`(()=>{const r=${ROW};const c=r&&r.querySelector('[data-testid=confirm-text]');return c?c.textContent:null})()`);
    check(said !== null && said.includes(E.LONG_SUMMARY) && [...E.LONG_SUMMARY].length > 500, `fullconfirm: the opening's confirmation quotes the ${[...E.LONG_SUMMARY].length}-character What it states in full`);
  }
  const took = Date.now() - tp;
  console.log(`  time  ${part}: ${(took / 1000).toFixed(1)} s`);
  if (took > PART_MS) bad(`${part}: took ${(took / 1000).toFixed(1)} s, over its limit of ${PART_MS / 1000} s`);
}
// §45 item 6: the tab is closed, so one Chrome no longer holds a copy of the app per run on Vite's live updates.
ws.close();
await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => {});
console.log(`  time  all parts: ${((Date.now() - T0) / 1000).toFixed(1)} s`);
process.exit(0);
