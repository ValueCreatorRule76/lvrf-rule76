// §46 (D2, record and steward acts; LVRF_PLAN §46, approved by Brad, 18 Dec 2026) — the page checks of
// scripts/verify_d2_records.sh, through the page, signed in as the steward by session. One mode per run (argv[2]); every
// line is "PASS  <mode>: …" or "FAIL  <mode>: …", then DONE. The preamble (CDP, fields, buttons, sign-in) is
// scripts/lib/d1_walk.mjs's, unchanged.
//
//   retire        RF: on INST's facts card, the fact FACT (its value VALUE) retired through "Retire…": the reason REASON
//                 typed, Submit shows the confirmation (the short id, the value and the reason in full) and sends
//                 nothing; Confirm sends it; reloaded, the fact is under "Retired" with who and why, not in the list.
//   retired-read  RF: the card's "Retired" fold holds FACT with REASON; the current list does not.
//   basis         PB: INST's basis note for METRIC corrected through "Correct the basis note…": the row ROW chosen when
//                 the page asks for it (a basis set before 0052), NOTE and REASON typed, the confirmation, Confirm;
//                 reloaded, the note as it stands is NOTE and the recorded note OLD is shown beside it.
//   basis-read    PB: the note as it stands is NOTE and the recorded note OLD is shown beside it.
//   review        L54: on the pack page SLUG, MEASURE's reviewer's note corrected through "Correct the reviewer's note…":
//                 NOTE and REASON, the confirmation, Confirm; reloaded, the note is NOTE, "As accepted" OLD.
//   review-read   L54: the note shown is NOTE and "As accepted" OLD.
//   print         SP: the issued story STORY: beside Print, "Only this button records a print. …"; before Print the
//                 record line ends "not a recorded print…" (what Cmd+P prints); Print records the request first and
//                 prints with the line naming it (LINE: logged for the shell to compare with the row); after the print
//                 the line says "not a recorded print" again; a request that fails prints nothing and says so.
//   w4max         FD: INST's W4 "Baseline measured at" date input carries max = the local today; a later date typed in
//                 keeps "Record the outcome" disabled with "the baseline date can't be later than today".
//
// Env: VITE_PORT, CDP_PORT, S_EMAIL, PW; per mode: INST, FACT, VALUE, REASON, METRIC, ROW, NOTE, OLD, SLUG, MEASURE, STORY.
import { writeFileSync } from 'node:fs';

const MODE = process.argv[2] ?? '';
const E = process.env;
const APP = `http://localhost:${E.VITE_PORT}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const check = (c, m, d = '') => console.log(c ? `PASS  ${MODE}: ${m}` : `FAIL  ${MODE}: ${m}${d !== '' ? ` — ${String(d).slice(0, 300)}` : ''}`);

const t = await (await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(t.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
let n = 0; const pend = new Map(); const requests = [];
ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); }
  if (m.method === 'Network.requestWillBeSent' && m.params.request.method === 'POST') requests.push(m.params.request.url);
  if (m.method === 'Page.javascriptDialogOpening') ws.send(JSON.stringify({ id: ++n, method: 'Page.handleJavaScriptDialog', params: { accept: false } }));
});
const send = (method, params = {}) => new Promise((r) => { const id = ++n; const to = setTimeout(() => { pend.delete(id); r({ timeout: true }); }, 30000); pend.set(id, (m) => { clearTimeout(to); r(m); }); ws.send(JSON.stringify({ id, method, params })); });
const ev = async (expr) => (await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.result?.value;
const waitFor = async (expr, ms = 20000) => { const end = Date.now() + ms; while (Date.now() < end) { if (await ev(expr)) return true; await sleep(200); } return false; };
await send('Page.enable'); await send('Runtime.enable'); await send('Network.enable');
const width = async (w) => send('Emulation.setDeviceMetricsOverride', { width: w, height: 900, deviceScaleFactor: 1, mobile: w < 600 });
await width(1280);
const go = async (url) => { await send('Page.navigate', { url }); await sleep(300); await waitFor(`document.readyState === 'complete'`); };
const settle = async () => { let last = ''; const end = Date.now() + 20000; while (Date.now() < end) { await sleep(700); const cur = await ev('document.body.innerText'); if (cur && cur === last && !/\bloading\b/m.test(cur)) return; last = cur; } };

// Through the page: a control is used only when a person could see it.
const VISIBLE = `(el)=>!!el&&el.offsetParent!==null&&el.getClientRects().length>0`;
const setField = (scope, labelText, value) => ev(`(()=>{
  const root=${scope}; if(!root) return 'no scope';
  const cap=(x)=>{const c=x.querySelector('span,p');return c?c.textContent.trim():''};
  const ls=[...root.querySelectorAll('label')].filter(x=>(${VISIBLE})(x));
  const l=ls.find(x=>cap(x)===${JSON.stringify(labelText)})||ls.find(x=>cap(x).includes(${JSON.stringify(labelText)}))||ls.find(x=>x.textContent.includes(${JSON.stringify(labelText)})); if(!l) return 'no label '+${JSON.stringify(labelText)};
  const el=l.querySelector('input,select,textarea'); if(!el) return 'no field '+${JSON.stringify(labelText)};
  const proto=el.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:el.tagName==='SELECT'?HTMLSelectElement.prototype:HTMLInputElement.prototype;
  Object.getOwnPropertyDescriptor(proto,'value').set.call(el,${JSON.stringify(value)});
  el.dispatchEvent(new Event('input',{bubbles:true})); el.dispatchEvent(new Event('change',{bubbles:true})); return true })()`);
// The first choosable option of a labelled select (its value), for choices the record decides.
const firstOption = (scope, labelText) => ev(`(()=>{const root=${scope};const l=root&&[...root.querySelectorAll('label')].find(x=>x.textContent.includes(${JSON.stringify(labelText)}));
  const s=l&&l.querySelector('select');return s?([...s.options].find(o=>o.value&&!o.disabled)?.value??null):null})()`);
const setTestid = (scope, testid, value) => ev(`(()=>{const root=${scope};const el=root&&root.querySelector('[data-testid=${testid}]');if(!el)return 'no '+${JSON.stringify(testid)};
  const proto=el.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:el.tagName==='SELECT'?HTMLSelectElement.prototype:HTMLInputElement.prototype;
  Object.getOwnPropertyDescriptor(proto,'value').set.call(el,${JSON.stringify(value)});el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));return true})()`);
const button = (scope, text) => `(()=>{const root=${scope}||document;return [...root.querySelectorAll('button')].find(e=>(${VISIBLE})(e)&&e.textContent.trim()===${JSON.stringify(text)})||null})()`;
const click = async (scope, text) => ev(`(()=>{const b=${button(scope, text)};if(!b||b.disabled)return false;b.scrollIntoView({block:'center'});b.click();return true})()`);
const clickTestid = (scope, testid) => ev(`(()=>{const r=${scope}||document;const b=r.querySelector('[data-testid=${testid}]');if(!(${VISIBLE})(b)||b.disabled)return false;b.click();return true})()`);
// A workspace step that holds sel is opened by its own toggle, as a person opens it.
const openStepOf = async (sel) => {
  for (let i = 0; i < 15; i++) {
    if (await ev(`(()=>{const x=[...document.querySelectorAll(${JSON.stringify(sel)})].find((e)=>(${VISIBLE})(e));return !!x})()`)) return true;
    await ev(`(()=>{for(const w of document.querySelectorAll(${JSON.stringify(sel)})){const st=w.closest('[data-step][data-open]');const tg=st&&st.dataset.open==='false'&&st.querySelector('[data-step-toggle]');if(tg){tg.click();break}
      for(let p=w;p;p=p.parentElement){if(p.tagName==='DETAILS'&&!p.open){const s=p.querySelector(':scope > summary');if(s)s.click();else p.open=true;break}}}return true})()`);
    await sleep(400);
  }
  return false;
};
const visibleOf = (sel) => `([...document.querySelectorAll(${JSON.stringify(sel)})].find((x)=>(${VISIBLE})(x))||null)`;

async function signIn() {
  await go(`${APP}/`);
  await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
  await go(`${APP}/`);
  await waitFor(`!!document.querySelector('input[type=password]')`);
  await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
  await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
  return waitFor(`document.body.textContent.includes('Signed in as')`);
}


check(await signIn(), `the steward signs in by session (${E.S_EMAIL})`);
const posts = (part) => requests.filter((u) => u.includes(part)).length;
// Submit, the confirmation read, nothing sent; Confirm, the one request; the success line.
async function confirmFlow(scope, submitLabel, part, wants) {
  const before = posts(part);
  check(await click(scope, submitLabel), `"${submitLabel}" pressed`);
  check(await waitFor(`!!(${scope})?.querySelector('[data-testid=confirm-text]')`), '  ...the confirmation is shown');
  const text = await ev(`(${scope})?.querySelector('[data-testid=confirm-text]')?.textContent ?? ''`);
  for (const w of wants) check(text.includes(w), `  ...the confirmation states "${w.slice(0, 90)}"`, text);
  await sleep(300);
  check(posts(part) === before, '  ...nothing is sent before Confirm', `${posts(part) - before} sent`);
  check(await click(scope, 'Confirm'), '  ...Confirm pressed');
  let sent = false;
  for (const end = Date.now() + 15000; Date.now() < end && !sent; await sleep(200)) sent = posts(part) > before;
  check(sent && posts(part) === before + 1, '  ...one request sent on Confirm', `${posts(part) - before}`);
}
const FACT_LI = (id) => `(document.querySelector('a[href*="/lineage/institution_facts/${id}"]')?.closest('li')??null)`;

if (MODE === 'retire') {
  await go(`${APP}/accounts/${E.INST}`); await settle();
  check(await waitFor(`!!${FACT_LI(E.FACT)}`), `the fact ${E.FACT.slice(0, 8)} is on the facts card`);
  check(await clickTestid(FACT_LI(E.FACT), 'fact-retire-open'), '"Retire…" opened on its row');
  const scope = `(${FACT_LI(E.FACT)}?.querySelector('[data-testid=fact-retire]')??null)`;
  check(await waitFor(`!!${scope}`), '  ...the retirement form is shown');
  check((await setTestid(scope, 'fact-retire-reason', E.REASON)) === true, '  ...the reason typed');
  await confirmFlow(scope, 'Retire the fact', `/facts/${E.FACT}/retire`, [E.FACT.slice(0, 8), E.VALUE, E.REASON, 'Runs produced from now on will not read it']);
  check(await waitFor(`document.body.textContent.includes('Retired.')||!${FACT_LI(E.FACT)}`), '  ...recorded');
}
if (MODE === 'retire' || MODE === 'retired-read') {
  await go(`${APP}/accounts/${E.INST}`); await settle();
  check(!(await ev(`!!${FACT_LI(E.FACT)}`)), `the fact ${E.FACT.slice(0, 8)} is no longer in the card's current list`);
  const fold = await ev(`document.querySelector('[data-testid=facts-retired]')?.textContent ?? ''`);
  check(fold.includes(E.FACT.slice(0, 8)) && fold.includes(E.REASON) && fold.includes('Retired by '), 'it is under "Retired", with who retired it and why', fold);
}

const NOTE_BOX = (m) => `([...document.querySelectorAll('[data-testid=basis-note][data-metric="${m}"]')].find((x)=>(${VISIBLE})(x))||null)`;
if (MODE === 'basis') {
  await go(`${APP}/accounts/${E.INST}`); await settle();
  check(await openStepOf(`[data-testid=basis-note][data-metric="${E.METRIC}"]`), `the basis note of ${E.METRIC.slice(0, 8)} is shown`);
  check(await clickTestid(NOTE_BOX(E.METRIC), 'basis-note-correct-open'), '"Correct the basis note…" opened');
  const scope = `(${NOTE_BOX(E.METRIC)}?.querySelector('[data-testid=basis-note-correct]')??null)`;
  const asks = await ev(`!!(${scope})?.querySelector('[data-testid=basis-note-row]')`);
  check(asks === Boolean(E.ROW), E.ROW ? '  ...the page asks for the row holding the note (a basis set before 0052)' : '  ...the note\'s row is the metric\'s own (no choice)', String(asks));
  if (E.ROW) check((await setTestid(scope, 'basis-note-row', E.ROW)) === true, `  ...the row ${E.ROW.slice(0, 8)} chosen`);
  check((await setTestid(scope, 'basis-note-text', E.NOTE)) === true && (await setTestid(scope, 'basis-note-reason', E.REASON)) === true, '  ...the note and the reason typed');
  await confirmFlow(scope, 'Record the correction', `/business-metrics/${E.METRIC}/basis-note-corrections`, [E.NOTE, E.REASON, 'The recorded note stays as it is']);
  await sleep(800);
}
if (MODE === 'basis' || MODE === 'basis-read') {
  await go(`${APP}/accounts/${E.INST}`); await settle();
  await openStepOf(`[data-testid=basis-note][data-metric="${E.METRIC}"]`);
  const cur = await ev(`${NOTE_BOX(E.METRIC)}?.querySelector('[data-testid=basis-note-current]')?.textContent ?? ''`);
  check(cur.includes(`“${E.NOTE}”`), 'the note as it stands is the correction', cur);
  const rec = await ev(`${NOTE_BOX(E.METRIC)}?.querySelector('[data-testid=basis-note-recorded]')?.textContent ?? ''`);
  check(rec.startsWith('Recorded note (') && rec.includes(`“${E.OLD}”`), '  ...with the recorded note and its date beside it', rec);
}

// The entry's box: the heading's row's parent (MeasureEntry's root).
const MEASURE_BOX = (id) => `(document.getElementById('measure-${id}')?.parentElement?.parentElement ?? null)`;
if (MODE === 'review') {
  await go(`${APP}/packs/${E.SLUG}`); await settle();
  check(await waitFor(`!!${MEASURE_BOX(E.MEASURE)}`), `the entry ${E.MEASURE.slice(0, 8)} is on the ${E.SLUG} pack page`);
  check(await clickTestid(MEASURE_BOX(E.MEASURE), 'review-note-correct-open'), '"Correct the reviewer\'s note…" opened');
  const scope = `(${MEASURE_BOX(E.MEASURE)}?.querySelector('[data-testid=review-note-correct]')??null)`;
  check((await setTestid(scope, 'review-note-text', E.NOTE)) === true && (await setTestid(scope, 'review-note-reason', E.REASON)) === true, '  ...the note and the reason typed');
  await confirmFlow(scope, 'Record the correction', '/note-corrections', [`(result ${E.RESULT.slice(0, 8)})`, E.NOTE, E.REASON, `from “${E.OLD}”`]);
  await sleep(800);
}
if (MODE === 'review' || MODE === 'review-read') {
  await go(`${APP}/packs/${E.SLUG}`); await settle();
  const box = await ev(`${MEASURE_BOX(E.MEASURE)}?.textContent ?? ''`);
  check(box.includes(E.NOTE), "the reviewer's note shown is the correction", box.slice(0, 300));
  const acc = await ev(`${MEASURE_BOX(E.MEASURE)}?.querySelector('[data-testid=review-note-accepted]')?.textContent ?? ''`);
  check(acc === `As accepted: “${E.OLD}”`, '  ...with the note as accepted beside it', acc);
  const by = await ev(`${MEASURE_BOX(E.MEASURE)}?.querySelector('[data-testid=review-note-corrected]')?.textContent ?? ''`);
  check(by.startsWith('Corrected by ') && by.includes(E.REASON), '  ...and who corrected it and why', by);
}

const LINE = `(document.querySelector('[data-testid=print-record-line]')?.dataset.recordLine ?? '')`;
if (MODE === 'print') {
  await go(`${APP}/stories/${E.STORY}`); await settle();
  const mn = await ev(`document.querySelector('[data-testid=print-margins]')?.textContent ?? ''`);
  check(mn.startsWith('Only this button records a print. Print with Margins: Default.'), 'beside Print: "Only this button records a print. Print with Margins: Default …"', mn);
  const before = await ev(LINE);
  check(before.endsWith(' · not a recorded print: only LVRF’s Print button records one'), 'before Print, the record line (what Cmd+P prints) says "not a recorded print"', before);
  // The browser's print is replaced by a recorder: the line as it stands when the page would print.
  await ev(`(()=>{window.__printed=[];window.print=()=>{window.__printed.push(${LINE})};return true})()`);
  const n0 = posts(`/stories/${E.STORY}/print-request`);
  check(await clickTestid('document', 'print-story'), 'Print pressed');
  check(await waitFor(`window.__printed.length===1`), '  ...the page printed once');
  check(posts(`/stories/${E.STORY}/print-request`) === n0 + 1, '  ...after one print request');
  const printed = await ev(`window.__printed[0] ?? ''`);
  const m = printed.match(/ · print request ([0-9a-f]{8}) · printed \d{4}-\d{2}-\d{2} \(UTC\)$/);
  check(Boolean(m), '  ...with the record line naming the request', printed);
  console.log(`LINE ${m ? m[1] : ''}`);
  await ev(`window.dispatchEvent(new Event('afterprint'))`); await sleep(400);
  check((await ev(LINE)).endsWith(' · not a recorded print: only LVRF’s Print button records one'), 'after the print, the line says "not a recorded print" again');
  // A request that fails: the page does not print.
  await ev(`(()=>{const f=window.fetch;window.fetch=(u,o)=>String(u).includes('/print-request')?Promise.reject(new Error('verification: refused')):f(u,o);window.__printed=[];return true})()`);
  await clickTestid('document', 'print-story'); await sleep(1200);
  check((await ev(`window.__printed.length`)) === 0, 'a request that fails prints nothing');
  const note = await ev(`document.querySelector('[data-testid=print-note]')?.textContent ?? ''`);
  check(note === 'The print request was not recorded, so the story was not printed.', '  ...and says so', note);
}

if (MODE === 'w4max') {
  await go(`${APP}/accounts/${E.INST}`); await settle();
  const today = await ev(`(()=>{const d=new Date();return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')})()`);
  check(await openStepOf('[data-testid=w4]'), 'W4 is shown');
  const w4 = `(${visibleOf('[data-testid=w4]')})`;
  const max = await ev(`(()=>{const l=[...(${w4})?.querySelectorAll('label')??[]].find(x=>x.textContent.includes('Baseline measured at'));return l?.querySelector('input[type=date]')?.getAttribute('max')??null})()`);
  check(max === today, `"Baseline measured at" offers no day after the local today (max ${today})`, max);
  const next = await ev(`(()=>{const d=new Date(Date.now()+86400000);return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')})()`);
  await setField(w4, 'Baseline measured at', next); await sleep(300);
  const unmet = await ev(`(${w4})?.querySelector('[data-testid=form-unmet]')?.textContent ?? ''`);
  check(unmet.includes("the baseline date can't be later than today"), `  ...the next day (${next}) typed in is refused in words`, unmet);
  const dis = await ev(`(()=>{const b=${button(w4, 'Record the outcome')};return b?b.disabled:null})()`);
  check(dis === true, '  ...and "Record the outcome" stays disabled', String(dis));
}

console.log('DONE');
try { ws.close(); } catch {}
await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => null);
