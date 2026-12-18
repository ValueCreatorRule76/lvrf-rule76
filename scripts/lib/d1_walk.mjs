// §44 (D1, LVRF_PLAN §44; approved by Brad, 17 Dec 2026) — the page checks of scripts/verify_d1.sh, through the page,
// signed in as the steward by session. One mode per run (argv[2]); every line is "PASS  <mode>: …" or
// "FAIL  <mode>: …", then DONE.
//
//   frame     item 1: Curia's frame band at 390, 768 and 1024 px. Each "·" (frame-sep) is the last child of the item it
//             follows (frame-meta-item), sits on the same text line as that item's last character, and so no line of
//             the band starts with one.
//   order     item 2: the runs table (/runs?all=1) shows run RUN13's erratum sentences in ORDER (JSON: the sentences in
//             the order its errata were first recorded, from SQL).
//   w6        item 4: Curia's W6 on its locked run shows the form with "Counts from the next run; the locked run's seal
//             is unchanged."; one link is added through the page (Submit, the confirmation, Confirm); its summary
//             carries TAG, and the shell reads the row.
//   confirm-<claim|citation|hypothesis|summary|erratum|fact>
//             item 10: the form, filled and pressed once, shows the confirmation: every field in full with its count,
//             the item's short id (SID) in the lead; nothing is sent before Confirm; Back closes it and sends nothing.
//   samename  item 11: the same-name warning brackets the title, without its trailing full stop (SN_NAME, SN_TITLE).
//   source    item 12: the catalog's skillsoft_compliance_suite reads "Source recorded before source types (1 Aug 2026),
//             read 2026-08-01".
//   dom       item 8: the rendered DOM of DOM_PATH on DOM_APP (tags, test ids, text; no classes), written to DOM_OUT.
//
// Env: VITE_PORT, CDP_PORT, S_EMAIL, PW; per mode: CURIA, RUN13, ORDER, TAG, FX_INST, FX_CAP, SCOTTS, CITE_EV,
// ERR_RUN, SID, DOM_APP, DOM_PATH, DOM_OUT.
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

if (MODE !== 'dom') check(await signIn(), `the steward signs in by session (${E.S_EMAIL})`);

// ── item 1: the frame band ──
if (MODE === 'frame') {
  for (const w of [390, 768, 1024]) {
    await width(w);
    await go(`${APP}/accounts/${E.CURIA}`); await settle();
    // At a phone width the band sits in the frame's panel: opened by its summary, as a person opens it.
    await ev(`(()=>{const m=document.querySelector('[data-testid=frame-meta]');for(let p=m;p;p=p.parentElement){if(p.tagName==='DETAILS'&&!p.open){p.querySelector(':scope > summary')?.click();break}}return true})()`);
    await sleep(400);
    const r = await ev(`(()=>{const meta=[...document.querySelectorAll('[data-testid=frame-meta]')].find((x)=>(${VISIBLE})(x));if(!meta)return null;
      const seps=[...meta.querySelectorAll('[data-testid=frame-sep]')];const out={n:seps.length,bad:[],lines:0};
      for(const s of seps){
        const item=s.parentElement;
        if(!item||item.dataset.testid!=='frame-meta-item'||item.lastElementChild!==s){out.bad.push('a separator is not the last child of its item');continue}
        // The last character before the separator, in its item.
        const tw=document.createTreeWalker(item,NodeFilter.SHOW_TEXT);let last=null;for(let x=tw.nextNode();x;x=tw.nextNode()){if(s.contains(x))break;if(x.textContent.trim())last=x}
        if(!last){out.bad.push('a separator follows no text');continue}
        const rg=document.createRange();const txt=last.textContent.replace(/\\s+$/,'');rg.setStart(last,txt.length-1);rg.setEnd(last,txt.length);
        const a=rg.getClientRects();const ch=a[a.length-1];const dot=s.getClientRects();const d=dot[dot.length-1];
        if(!ch||!d){out.bad.push('no box');continue}
        if(Math.abs((ch.top+ch.bottom)/2-(d.top+d.bottom)/2)>4)out.bad.push('a "·" on another line than "'+txt.slice(-20)+'" ('+Math.round(ch.top)+' vs '+Math.round(d.top)+')');
        else if(d.left<ch.right-1)out.bad.push('a "·" left of the text it follows');
      }
      const tops=new Set([...meta.children].map(c=>Math.round(c.getBoundingClientRect().top)));out.lines=tops.size;
      // No line starts with a "·": every separator box has content to its left on its line.
      for(const s of meta.querySelectorAll('[data-testid=frame-sep]')){const d=s.getBoundingClientRect();const left=meta.getBoundingClientRect().left;
        const onLine=[...meta.querySelectorAll('*')].filter(e=>!s.contains(e)&&!e.contains(s)&&e.children.length===0&&e.textContent.trim()).some(e=>{const b=e.getBoundingClientRect();return Math.abs(b.top-d.top)<6&&b.right<=d.left+1});
        if(!onLine)out.bad.push('a line starts with "·" (at x '+Math.round(d.left-left)+')')}
      return out})()`);
    check(r && r.n >= 1, `@${w}: the band has its separators`, JSON.stringify(r));
    check(r && r.bad.length === 0, `@${w}: every "·" is the last child of its item, on the same line as the item's last character; no line starts with one (${r?.n} separators, ${r?.lines} line${r?.lines === 1 ? '' : 's'})`, r?.bad.join('; '));
    const sw = await ev('document.documentElement.scrollWidth');
    check(sw <= w, `@${w}: no sideways scroll`, sw);
  }
}

// ── item 2: the sentences in the line's order ──
if (MODE === 'order') {
  const want = JSON.parse(E.ORDER);
  await go(`${APP}/runs?all=1`); await settle();
  const got = await ev(`(()=>{const row=document.querySelector('tr[data-testid=runs-row][data-run="${E.RUN13}"]');if(!row)return null;
    return row.querySelector('[data-testid=erratum-meaning]')?.textContent ?? ''})()`);
  check(got !== null && want.every((w) => got.includes(w)), `run ${E.RUN13.slice(0, 8)}'s row shows its ${want.length} sentences`, JSON.stringify(got));
  check(got === want.join(' '), "  ...in the order its errata were first recorded, the line's order", `got ${JSON.stringify(got)}`);
}

// ── item 4: W6 after a lock ──
if (MODE === 'w6') {
  await go(`${APP}/accounts/${E.CURIA}`); await settle();
  const W6 = visibleOf('[data-testid=w6]');
  check(await openStepOf('[data-testid=w6]'), "Curia's W6 is shown (its step opened by its toggle)");
  const label = await ev(`(${W6})?.querySelector('[data-testid=w6-after-lock]')?.textContent ?? ''`);
  check(label === "Counts from the next run; the locked run's seal is unchanged.", 'on the locked run, W6 is labelled "Counts from the next run; the locked run\'s seal is unchanged."', label);
  check(await ev(`!!(${W6})?.querySelector('form textarea')`), '  ...and offers the form');
  check(!(await ev(`!!(${W6})?.querySelector('[data-testid=w6-closed]')`)), "  ...with no closed sentence");
  const v = { provenance: `W6 after a lock, ${E.TAG}: a published filing (fictional, not a source)`, summary: `W6 after the lock (${E.TAG}): the evidence counts from the next run.`,
    quote: `Recordable incidents were 2.2 per 200,000 hours (${E.TAG}).`, howRead: `Read from the fixture filing's safety section, the first table (${E.TAG}).` };
  const r = [await setField(W6, 'Where it came from', v.provenance), await setField(W6, 'Kind', 'public_filing'), await setField(W6, 'Citation, export ID or URL', `https://example.invalid/d1/${E.TAG}`),
    await setField(W6, 'What it states', v.summary), await setField(W6, 'Supports', 'impact_basis'), await setTestid(W6, 'about-choice', 'account'),
    await setField(W6, 'AI-sourced', 'false'), await setField(W6, 'Simulated', 'false')];
  await sleep(300); r.push(await setTestid(W6, 'evidence-form-choice', 'quote')); await sleep(300);
  r.push(await setField(W6, 'Quote (', v.quote), await setField(W6, 'How it was read', v.howRead));
  if (await ev(`!!(${W6})?.querySelector('[data-testid=figure-class-select]')`)) r.push(await setTestid(W6, 'figure-class-select', await ev(`[...(${W6}).querySelector('[data-testid=figure-class-select]').options].find(o=>o.value)?.value ?? ''`)));
  await sleep(300);
  check(r.every((x) => x === true), '  ...every field typed', JSON.stringify(r.filter((x) => x !== true)));
  requests.length = 0;
  check(await click(W6, 'Submit'), '  ...Submit shows the confirmation', await ev(`(${W6})?.querySelector('[data-testid=form-unmet]')?.textContent ?? ''`));
  await sleep(500);
  check(requests.length === 0 && await ev(`!!(${W6})?.querySelector('[data-testid=form-confirm]')`), '  ...nothing sent before Confirm');
  await ev(`(${W6})?.querySelector('[data-testid=form-confirm-yes]')?.click()`);
  check(await waitFor(`!(${W6})?.querySelector('[data-testid=form-confirm]')`, 15000) && requests.some((u) => /\/evidence$/.test(u)), '  ...Confirm records it, through the page', requests.join(', '));
  await sleep(1500);
}

// ── item 10: the six confirmations ──
const fieldValues = (scope) => ev(`(()=>{const root=${scope};const c=root&&root.querySelector('[data-testid=confirm-text]');if(!c)return null;
  return {lead:c.querySelector('[data-testid=confirm-lead]')?.textContent??'',
    fields:[...c.querySelectorAll('[data-testid=confirm-field]')].map(f=>({label:f.getAttribute('data-label'),value:f.querySelector('[data-testid=confirm-value]').textContent,count:f.querySelector('[data-testid=confirm-count]').textContent}))}})()`);
async function confirmCheck(scope, submit, typed) {
  requests.length = 0;
  check(await click(scope, submit), `"${submit}", pressed once, opens the confirmation`, await ev(`(${scope})?.querySelector('[data-testid=form-unmet]')?.textContent ?? 'no button'`));
  await sleep(600);
  const c = await fieldValues(scope);
  check(c !== null, '  ...a confirmation with every field (S4\'s ConfirmFields)', c === null ? 'no confirmation: the form recorded on one press' : '');
  if (!c) return;
  check(c.lead.includes(E.SID.slice(0, 8)), `  ...its lead names the item by its short id (${E.SID.slice(0, 8)})`, c.lead);
  const counts = c.fields.filter((f) => f.value !== '—' && f.count !== `(${[...f.value].length} characters)`);
  check(c.fields.length >= 2 && counts.length === 0, `  ...each of its ${c.fields.length} fields with its character count`, JSON.stringify(counts));
  const missing = typed.filter((x) => !c.fields.some((f) => f.value === x));
  check(missing.length === 0, `  ...every typed text shown in full (${typed.length})`, JSON.stringify(missing));
  check(requests.length === 0, '  ...nothing sent before Confirm', requests.join(', '));
  check(await ev(`(()=>{const b=(${scope})?.querySelector('[data-testid=form-confirm-back]');if(!(${VISIBLE})(b))return false;b.click();return true})()`), '  ...Back is offered');
  await sleep(600);
  check(requests.length === 0 && !(await ev(`!!(${scope})?.querySelector('[data-testid=form-confirm]')`)), '  ...and Back closes it, sending nothing', requests.join(', '));
}
const TXT = (what) => `D1 confirmation, ${what} (${E.TAG}): a verification text long enough for its rule.`;

if (MODE === 'confirm-claim') {
  await go(`${APP}/accounts/${E.FX_INST}`); await settle();
  check(await openStepOf('[data-testid=w3]'), "the fixture account's W3 is shown");
  const W3 = visibleOf('[data-testid=w3]');
  const entry = await firstOption(W3, 'Pack entry');
  const r = [await setField(W3, 'Capability', E.FX_CAP), await setField(W3, 'Pack entry', entry ?? '')]; await sleep(300);
  r.push(await setField(W3, 'Claim', TXT('the mechanism'))); await sleep(300);
  check(r.every((x) => x === true), 'every field typed', JSON.stringify(r));
  await confirmCheck(W3, 'Record the claim', [TXT('the mechanism')]);
}
if (MODE === 'confirm-citation') {
  await go(`${APP}/accounts/${E.SCOTTS}`); await settle();
  check(await openStepOf('[data-testid=w6]'), "Scotts' W6 is shown");
  const li = `([...document.querySelectorAll('[data-testid=w6-evidence]')].find(l=>(${VISIBLE})(l)&&l.querySelector('button')&&[...l.querySelectorAll('button')].some(b=>b.textContent.trim()==='Open the citation…')&&l.textContent.includes(${JSON.stringify(E.CITE_SUMMARY)})))`;
  check(await click(li, 'Open the citation…'), '"Open the citation…" opens its form');
  const F = `([...document.querySelectorAll('[data-testid=w6-evidence]')].find(l=>(${VISIBLE})(l)&&l.textContent.includes(${JSON.stringify(E.CITE_SUMMARY)})&&l.querySelector('[data-testid=open-citation]')))?.querySelector('[data-testid=open-citation]')`;
  await waitFor(`!!${F}`);
  const r = [await setField(F, 'Does the source say', 'false')]; await sleep(300);
  r.push(await setTestid(F, 'open-citation-why', TXT('why it does not support it'))); await sleep(300);
  check(r.every((x) => x === true), 'every field typed', JSON.stringify(r));
  await confirmCheck(F, 'Record the opened citation', [TXT('why it does not support it')]);
}
if (MODE === 'confirm-hypothesis' || MODE === 'confirm-summary') {
  await go(`${APP}/accounts/${E.CURIA}`); await settle();
  const opener = MODE === 'confirm-hypothesis' ? 'State a hypothesis…' : 'Write the executive summary…';
  const step = MODE === 'confirm-hypothesis' ? 3 : 4;
  check(await openStepOf(`[data-testid=ws-step-${step}-body]`), `Curia's workspace step ${step} is open`);
  check(await click(`document.querySelector('[data-testid=ws-step-${step}-body]')`, opener), `"${opener}" opens its form`,
    await ev(`(()=>{const b=[...document.querySelectorAll('[data-testid=ws-step-${step}-body] button')].find(x=>x.textContent.trim()===${JSON.stringify(opener)});return b?('disabled: '+b.title):'no button'})()`));
  await sleep(500);
  if (MODE === 'confirm-hypothesis') {
    const F = visibleOf('[data-testid=state-hypothesis]');
    const outcome = await ev(`(()=>{const l=[...(${F}).querySelectorAll('label')].find(x=>x.textContent.includes('Outcome (capability and metric)'));return [...l.querySelector('select').options].find(o=>o.value&&!o.disabled)?.value??null})()`);
    const r = [await setField(F, 'Outcome (capability and metric)', outcome ?? '')]; await sleep(400);
    r.push(await setField(F, 'Lever', (await firstOption(F, 'Lever')) ?? ''), await setField(F, 'Statement', TXT('the statement')),
      await setField(F, 'Due', '2027-09-30'), await setField(F, 'Conditions', 'on the same denominator, among the covered population'));
    await sleep(400);
    check(r.every((x) => x === true), 'every field typed', JSON.stringify(r));
    E.SID = outcome ?? '';
    await confirmCheck(F, 'State the hypothesis', [TXT('the statement'), 'on the same denominator, among the covered population']);
  } else {
    const F = visibleOf('[data-testid=write-summary]');
    const r = [await setField(F, 'Written for', 'cfo'), await setField(F, 'Summary', TXT('the summary, written by the steward for the CFO'))]; await sleep(300);
    check(r.every((x) => x === true), 'every field typed', JSON.stringify(r));
    await confirmCheck(F, 'Record the summary', [TXT('the summary, written by the steward for the CFO')]);
  }
}
if (MODE === 'confirm-erratum') {
  await go(`${APP}/runs/${E.ERR_RUN}`); await settle();
  check(await clickTestid('document', 'record-erratum-open'), '"Record an erratum…" opens its form');
  await sleep(400);
  const F = `document.querySelector('[data-testid=record-erratum]')`;
  const r = [await setField(F, 'The corrected link', (await firstOption(F, 'The corrected link')) ?? '')]; await sleep(400);
  r.push(await setField(F, 'What was wrong', TXT('what was wrong')), await setField(F, 'What is right', TXT('what is right')), await setField(F, 'Why it is recorded', TXT('why')));
  const sup = await ev(`!!document.querySelector('[data-testid=erratum-supersedes]')`);
  if (sup) r.push(await setField(F, 'Why the earlier erratum is superseded', TXT('why the earlier one is superseded')));
  await sleep(300);
  check(r.every((x) => x === true), `every field typed${sup ? ' (it would supersede the current erratum)' : ''}`, JSON.stringify(r));
  await confirmCheck(F, 'Record the erratum', [TXT('what was wrong'), TXT('what is right'), TXT('why'), ...(sup ? [TXT('why the earlier one is superseded')] : [])]);
}
if (MODE === 'confirm-fact') {
  await go(`${APP}/accounts/${E.CURIA}`); await settle();
  await ev(`(()=>{const d=document.querySelector('[data-testid=account-detail]');if(d&&!d.open)d.querySelector('summary').click();return true})()`); await sleep(500);
  check(await click('document', 'Add a fact'), '"Add a fact" opens its form');
  await sleep(500);
  const F = `([...document.querySelectorAll('form')].find(f=>(${VISIBLE})(f)&&[...f.querySelectorAll('button')].some(b=>b.textContent.trim()==='Record fact'))||null)`;
  const r = [await setField(F, 'Fact', 'system')]; await sleep(300);
  r.push(await setField(F, 'System', `Fixture system (${E.TAG})`), await setField(F, 'As of', '2026-12-01'), await setField(F, 'Provenance (required)', TXT('the provenance')),
    await setField(F, 'Evidence kind', (await firstOption(F, 'Evidence kind')) ?? ''), await setField(F, 'Confidence (as you state it)', 'medium'), await setField(F, 'Located by a model?', 'false'));
  await sleep(300); r.push(await setTestid(F, 'evidence-form-choice', 'quote')); await sleep(300);
  r.push(await setField(F, 'Quote (', `The system of record is the fixture system (${E.TAG}).`), await setField(F, 'How it was read', TXT('how it was read')));
  await sleep(300);
  check(r.every((x) => x === true), 'every field typed', JSON.stringify(r));
  await confirmCheck(F, 'Record fact', [`Fixture system (${E.TAG})`, TXT('the provenance'), TXT('how it was read')]);
}

// ── item 11: the same-name warning ──
if (MODE === 'samename') {
  await go(`${APP}/accounts/${E.FX_INST}`); await settle();
  await ev(`(()=>{document.querySelectorAll('[data-testid=account-detail]').forEach(d=>{if(!d.open)d.querySelector('summary')?.click()});return true})()`); await sleep(600);
  const card = `document.getElementById('customer-roles')`;
  await ev(`${card}?.querySelector('[data-testid=person-add-open]')?.click()`); await sleep(400);
  const form = `${card}?.querySelector('[data-testid=person-add]')`;
  check(await ev(`!!${form}`), 'card 01b opens "Add a person of this account…"');
  check(await setTestid(form, 'person-add-name', E.SN_NAME) === true, `the same name typed (${E.SN_NAME})`);
  await sleep(500);
  const w = await ev(`${form}?.querySelector('[data-testid=person-same-name]')?.textContent ?? ''`);
  check(w.includes(`${E.SN_NAME} (${E.SN_TITLE.replace(/[.]+$/, '')})`) && w.includes('is already recorded at this account.'),
    `the warning puts the title in brackets, without its full stop: "${E.SN_NAME} (${E.SN_TITLE.replace(/[.]+$/, '')})"`, w);
  check(!/\. (is|are) already recorded/.test(w), '  ...so no full stop runs into "is already recorded"', w);
}

// ── item 12: the source phrase ──
if (MODE === 'source') {
  await go(`${APP}/catalog`); await settle();
  const txt = await ev(`(()=>{const e=[...document.querySelectorAll('[data-testid=catalog-entry]')].find(x=>x.dataset.key==='skillsoft_compliance_suite');return e?e.innerText:null})()`);
  check(txt !== null && txt.includes('Source recorded before source types (1 Aug 2026), read 2026-08-01'), "skillsoft_compliance_suite's first source reads \"Source recorded before source types (1 Aug 2026), read 2026-08-01\"", txt?.slice(0, 300));
  check(txt !== null && !txt.includes('A source with no class recorded'), '  ...and not the old phrase');
}

// ── item 8: the own-company view's DOM ──
if (MODE === 'dom') {
  const base = E.DOM_APP;
  await go(`${base}/`);
  await ev(`fetch('/api/auth/logout',{method:'POST',headers:{'content-type':'application/json'},body:'{}'}).catch(()=>null)`);
  await go(`${base}/`); await waitFor(`!!document.querySelector('input[type=password]')`);
  await ev(`(()=>{const set=(sel,v)=>{const el=document.querySelector(sel);Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,v);el.dispatchEvent(new Event('input',{bubbles:true}))};set('input[type=email]',${JSON.stringify(E.S_EMAIL)});set('input[type=password]',${JSON.stringify(E.PW)});return true})()`);
  await ev(`[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='Sign in').click()`);
  check(await waitFor(`document.body.textContent.includes('Signed in as')`), `signed in on ${base}`);
  await go(`${base}${E.DOM_PATH}`); await settle();
  const DUMP = `(()=>{const out=[];const walk=(el,d)=>{if(el.nodeType===3){const t=el.textContent.replace(/\\s+/g,' ').trim();if(t)out.push(' '.repeat(d)+'"'+t+'"');return}
    if(el.nodeType!==1||el.tagName==='SCRIPT'||el.tagName==='STYLE')return;const id=el.getAttribute('data-testid');out.push(' '.repeat(d)+el.tagName.toLowerCase()+(id?'['+id+']':''));for(const c of el.childNodes)walk(c,d+1)};
    walk(document.querySelector('main')||document.body,0);return out.join('\\n')})()`;
  const dom = await ev(DUMP);
  writeFileSync(E.DOM_OUT, dom ?? '');
  check(!!dom && dom.length > 200, `the DOM of ${E.DOM_PATH} written (${dom?.split('\n').length ?? 0} lines)`);
  // §44's KeepDates (Gate A ruling, 17 Dec 2026): a date shown by a shared component sits in a span[data-date]. A second
  // dump takes each out in the page (its text back in place) and merges adjacent text nodes, on main's page as on the
  // branch's, so the comparison can set the spans aside.
  const dates = await ev(`(()=>{const s=[...document.querySelectorAll('span[data-date]')];for(const e of s){const p=e.parentNode;p.replaceChild(document.createTextNode(e.textContent),e)}document.body.normalize();return s.length})()`);
  writeFileSync(`${E.DOM_OUT}.nodates`, (await ev(DUMP)) ?? '');
  check(true, `dates: ${dates} date span(s) taken out for the second dump`);
}

console.log('DONE');
try { ws.close(); } catch {}
await fetch(`http://127.0.0.1:${E.CDP_PORT}/json/close/${t.id}`).catch(() => null);
