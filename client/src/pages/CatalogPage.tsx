import { useCallback, useEffect, useState, type ReactNode } from 'react';
import { useActor } from '../actor/ActorContext';
import { FOCUS_RING, GovernedForm } from '../components/GovernedForm';
import { Badge, Card } from '../components/workbench/Card';
import { classWords, fetchCatalog, sourceWords, type Catalog, type CatalogClaim, type CatalogEntry, type CatalogResearch } from '../api/catalog';

/**
 * §43 (LVRF_PLAN §43.4) — /catalog, the steward's page: every entry of the company's catalog by status, its versions,
 * the claims that a capability moves a measure, and catalog research by the paste path. Drafting, editing a draft,
 * recording a source and proposing are open to every authorized person; ratifying (approving), activating and retiring
 * an entry, accepting or rejecting research, and approving or retiring a claim are the steward's acts, each recorded
 * with its act. The server and the database are the authority; these forms say what each act records before it is sent.
 *
 * Plain words (Brad, 9 Dec 2026): a source's class reads "{company}'s published catalog" or "Statement of work
 * material", never its stored value; a status, a family and an evidence class read as words.
 */

const L = 'mb-1 block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45';
const I = 'w-full border border-rule bg-white px-2.5 py-1.5 text-[13px] text-ink ' + FOCUS_RING;
const SMALL = 'border border-silver px-2 py-0.5 text-[9.5px] font-semibold uppercase tracking-[.1em] text-ink-45 hover:border-ink hover:text-ink disabled:cursor-not-allowed disabled:hover:border-silver disabled:hover:text-ink-45 ' + FOCUS_RING;
const day = (t: string | null) => (t ? t.slice(0, 10) : '—');
const DATE = /^\d{4}-\d{2}-\d{2}$/;

const STATUS: Record<string, { words: string; tone: 'neutral' | 'healthy' | 'warning' | 'watch' | 'critical' }> = {
  draft: { words: 'Draft', tone: 'warning' },
  proposed: { words: 'Proposed', tone: 'watch' },
  ratified: { words: 'Approved', tone: 'healthy' },
  active: { words: 'Approved, active', tone: 'healthy' },
  superseded: { words: 'Replaced by a later version', tone: 'neutral' },
  retired: { words: 'Retired', tone: 'neutral' },
  approved: { words: 'Approved', tone: 'healthy' },
};
const FAMILY: Record<string, string> = {
  platform: 'Platform', assessment: 'Assessment', practice: 'Practice', coaching: 'Coaching',
  instructor_led: 'Instructor-led', program: 'Program', content: 'Content', enabler: 'Enabler',
};
const EVIDENCE: Record<string, string> = {
  none: 'evidences nothing about a learner', consumption: 'evidences consumption only', assessed: 'evidences an assessed score',
  demonstrated: 'evidences demonstrated performance', applied: 'evidences capability applied at work',
};
const VERIFIER: Record<string, string> = {
  none: 'no verifier', vendor_platform: "graded by the vendor's platform", human_observer: 'graded by a human observer',
  third_party: 'graded by a third party', customer_system: "read from the customer's system",
};

function Opener({ label, reason, onOpen, testid }: { label: string; reason?: string; onOpen: () => void; testid: string }) {
  return (
    <span className="inline-flex items-center gap-2">
      <button type="button" disabled={Boolean(reason)} title={reason} onClick={onOpen} className={SMALL} data-testid={testid}>{label}</button>
    </span>
  );
}

function Panel({ open, children }: { open: boolean; children: ReactNode }) {
  return open ? <div className="mt-2 border-t border-rule-soft pt-2">{children}</div> : null;
}

/** A source in the form's terms: the class in plain words, and what names it. */
function SourceFields({ company, cls, setCls, a, setA, d, setD }: {
  company: string; cls: string; setCls: (v: string) => void; a: string; setA: (v: string) => void; d: string; setD: (v: string) => void;
}) {
  return (<>
    <label className="block"><span className={L}>Where it comes from</span>
      <select className={I} value={cls} onChange={(e) => setCls(e.target.value)} data-testid="source-class">
        <option value="">Choose…</option>
        <option value="published_catalog">{company}&apos;s published catalog</option>
        <option value="sow_material">Statement of work material</option>
      </select></label>
    {cls && <label className="mt-2 block"><span className={L}>{cls === 'published_catalog' ? 'The page’s https address' : 'The document’s name'}</span>
      <input className={I} value={a} onChange={(e) => setA(e.target.value)} data-testid="source-name" /></label>}
    {cls && <label className="mt-2 block"><span className={L}>{cls === 'published_catalog' ? 'The date you read it (YYYY-MM-DD)' : 'The document’s date (YYYY-MM-DD)'}</span>
      <input className={I} value={d} onChange={(e) => setD(e.target.value)} data-testid="source-date" /></label>}
    {cls === 'sow_material' && <p className="m-0 mt-1 text-[11.5px] text-ink-45">Only {company}&apos;s own offering material, with nothing about a customer of {company}.</p>}
  </>);
}
function sourceUnmet(cls: string, a: string, d: string): string[] {
  return [
    ...(cls ? [] : ['choose where it comes from']),
    ...(cls === 'published_catalog' && !/^https:\/\/\S+$/.test(a.trim()) ? ['give the page’s https address'] : []),
    ...(cls === 'sow_material' && a.trim().length < 3 ? ['name the document'] : []),
    ...(cls && !DATE.test(d.trim()) ? ['give the date, YYYY-MM-DD'] : []),
  ];
}
const sourceBody = (cls: string, a: string, d: string) => cls === 'published_catalog'
  ? { class: cls, url: a.trim(), retrieved_at: d.trim() } : { class: cls, document: a.trim(), dated: d.trim() };

function RecordSource({ e, company, onDone }: { e: CatalogEntry; company: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [cls, setCls] = useState(''); const [a, setA] = useState(''); const [d, setD] = useState('');
  const unmet = sourceUnmet(cls, a, d);
  return (<>
    {!open && <Opener label="Record a source…" onOpen={() => setOpen(true)} testid="entry-source-open" />}
    <Panel open={open}>
      <GovernedForm<{ id: string }> path={`/api/offerings/${e.id}/source`} provenanceLabel="What this records"
        provenance={<p className="m-0 text-[12.5px] text-ink">A source for this draft, recorded with your name. It is needed before the steward can approve the entry, and it is frozen once the entry is approved.</p>}
        fields={<SourceFields company={company} cls={cls} setCls={setCls} a={a} setA={setA} d={d} setD={setD} />}
        canSubmit={unmet.length === 0} unmet={unmet}
        confirm={<span data-testid="confirm-text">Record a source for {e.name} ({e.id.slice(0, 8)}): {cls ? sourceWords(sourceBody(cls, a, d), company) : ''}{cls === 'published_catalog' ? ` (${a.trim()})` : ''}.</span>}
        buildBody={() => ({ source: sourceBody(cls, a, d) })} submitLabel="Record the source" onSuccess={() => { setOpen(false); onDone(); }} renderSuccess={() => <>Recorded.</>} />
      <button type="button" onClick={() => setOpen(false)} className="mt-2 text-[11px] text-ink-45 underline">Cancel</button>
    </Panel>
  </>);
}

function SimpleAct({ path, label, testid, what, confirm, notSteward, needsReason, reasonField = 'reason', onDone, submit }: {
  path: string; label: string; testid: string; what: string; confirm: string; notSteward?: string; needsReason?: boolean; reasonField?: string; onDone: () => void; submit: string;
}) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState('');
  const unmet = needsReason && reason.trim().length < 12 ? ['say why, in at least 12 characters'] : [];
  return (<>
    {!open && <Opener label={label} reason={notSteward} onOpen={() => setOpen(true)} testid={testid} />}
    <Panel open={open}>
      <GovernedForm<{ id: string }> path={path} provenanceLabel="What this records" disabledReason={notSteward}
        provenance={<p className="m-0 text-[12.5px] text-ink">{what}</p>}
        fields={needsReason ? <label className="block"><span className={L}>Why</span>
          <textarea rows={2} className={I} value={reason} onChange={(ev) => setReason(ev.target.value)} data-testid={`${testid}-reason`} /></label> : <></>}
        canSubmit={unmet.length === 0} unmet={unmet}
        confirm={confirm ? <span data-testid="confirm-text">{confirm}{needsReason && reason.trim() ? ` Reason: “${reason.trim()}”.` : ''}</span> : null}
        buildBody={() => (needsReason ? { [reasonField]: reason.trim() } : {})} submitLabel={submit}
        onSuccess={() => { setOpen(false); onDone(); }} renderSuccess={() => <>Recorded.</>} />
      <button type="button" onClick={() => setOpen(false)} className="mt-2 text-[11px] text-ink-45 underline">Cancel</button>
    </Panel>
  </>);
}

function EditEntry({ e, path, label, testid, what, onDone }: { e: CatalogEntry; path: string; label: string; testid: string; what: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [name, setName] = useState(e.name);
  const [description, setDescription] = useState(e.description);
  const changes = { ...(name.trim() !== e.name ? { name: name.trim() } : {}), ...(description.trim() !== e.description ? { description: description.trim() } : {}) };
  const isVersion = path.endsWith('/versions');
  const unmet = [...(name.trim() ? [] : ['give the name']), ...(description.trim() ? [] : ['give the description']),
    ...(!isVersion && Object.keys(changes).length === 0 ? ['change the name or the description'] : [])];
  return (<>
    {!open && <Opener label={label} onOpen={() => setOpen(true)} testid={testid} />}
    <Panel open={open}>
      <GovernedForm<{ id: string }> path={path} provenanceLabel="What this records"
        provenance={<p className="m-0 text-[12.5px] text-ink">{what}</p>}
        fields={<>
          <label className="block"><span className={L}>Name</span><input className={I} value={name} onChange={(ev) => setName(ev.target.value)} data-testid={`${testid}-name`} /></label>
          <label className="mt-2 block"><span className={L}>What it is and how it works (no figures)</span>
            <textarea rows={3} className={I} value={description} onChange={(ev) => setDescription(ev.target.value)} data-testid={`${testid}-description`} /></label>
        </>}
        canSubmit={unmet.length === 0} unmet={unmet}
        confirm={<span data-testid="confirm-text">{isVersion ? `Draft a new version of ${e.name} (${e.id.slice(0, 8)})` : `Change the draft ${e.name} (${e.id.slice(0, 8)})`}{Object.keys(changes).length ? `: ${Object.keys(changes).join(' and ')}` : ', as it stands'}.
          {/* §44 D2 (Brad, 17 Dec 2026): a procedural rule until runs seal an offering's current version. */}
          {isVersion && <span className="mt-1 block" data-testid="version-hold">Not on the live record yet: no offering gets a second version until a run seals an offering's current version.</span>}</span>}
        buildBody={() => changes} submitLabel={isVersion ? 'Draft the version' : 'Save the draft'}
        onSuccess={() => { setOpen(false); onDone(); }} renderSuccess={() => <>Saved.</>} />
      <button type="button" onClick={() => setOpen(false)} className="mt-2 text-[11px] text-ink-45 underline">Cancel</button>
    </Panel>
  </>);
}

function EntryRow({ e, history, company, notSteward, onDone }: { e: CatalogEntry; history: CatalogEntry[]; company: string; notSteward?: string; onDone: () => void }) {
  const st = STATUS[e.status] ?? { words: 'Unknown', tone: 'neutral' as const };
  const pending = e.status === 'draft' || e.status === 'proposed';
  const current = (e.status === 'ratified' || e.status === 'active') && !e.superseded_by_id;
  const classed = e.source_refs.some((s) => s.class === 'published_catalog' || s.class === 'sow_material');
  return (
    <li className="border-b border-rule-soft py-3 last:border-b-0" data-testid="catalog-entry" data-key={e.offering_key} data-status={e.status}>
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <p className="m-0 text-[14px] text-ink"><strong>{e.name}</strong> <span className="text-ink-45">· {FAMILY[e.family] ?? 'Offering'} · version {e.version}</span></p>
        <Badge tone={st.tone}>{st.words}</Badge>
      </div>
      <p className="m-0 mt-0.5 font-mono text-[11px] text-ink-45">{e.offering_key}</p>
      <p className="m-0 mt-1 text-[12.5px] text-ink">{e.description}</p>
      <p className="m-0 mt-1 text-[11.5px] text-ink-45">It {EVIDENCE[e.evidence_class] ?? 'evidences what is not recorded'}, {VERIFIER[e.verification_source] ?? 'with no verifier recorded'}{e.evidence_artifacts.length ? `: ${e.evidence_artifacts.join(', ')}` : ''}.</p>
      {e.capabilities.length > 0 && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">Runs through: {e.capabilities.join(', ')}</p>}
      <ul className="m-0 mt-1 list-none p-0" data-testid="entry-sources">
        {e.source_refs.length === 0 && <li className="text-[11.5px] text-ink-45">No source recorded.</li>}
        {e.source_refs.map((s, i) => <li key={i} className="text-[11.5px] text-ink-45 [overflow-wrap:anywhere]" data-testid="entry-source">Source: {sourceWords(s, company)}{s.url ? ` · ${s.url}` : ''}</li>)}
      </ul>
      {e.ratified_by && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">Approved by {e.ratified_by} on {day(e.ratified_at)}</p>}
      {e.retired_by && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">Retired by {e.retired_by}: {e.retirement_reason}</p>}
      {e.supersedes_id && pending && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">A new version, waiting to replace the approved one when the steward approves it.</p>}
      {history.length > 0 && <p className="m-0 mt-0.5 text-[11px] text-ink-45" data-testid="entry-history">Earlier: {history.map((h) => `version ${h.version} (${STATUS[h.status]?.words ?? 'unknown'}${h.ratified_at ? `, approved ${day(h.ratified_at)}` : ''})`).join('; ')}</p>}
      <div className="mt-2 flex flex-wrap gap-2">
        {pending && <RecordSource e={e} company={company} onDone={onDone} />}
        {pending && <EditEntry e={e} path={`/api/offerings/${e.id}/edit`} label="Edit the draft…" testid="entry-edit" what="A change to this draft. A draft is not yet approved; nothing an account executive sees changes." onDone={onDone} />}
        {e.status === 'draft' && <SimpleAct path={`/api/offerings/${e.id}/propose`} label="Propose…" testid="entry-propose" onDone={onDone} submit="Propose"
          what="Proposes this draft for the steward's approval, with your name." confirm={`Propose ${e.name} (${e.id.slice(0, 8)}) for approval.`} />}
        {pending && <SimpleAct path={`/api/offerings/${e.id}/ratify`} label="Approve…" testid="entry-ratify" notSteward={notSteward ?? (classed ? undefined : 'Record its source first: an entry is approved only with a source from the published catalog or statement of work material.')} onDone={onDone} submit="Approve"
          what={`Approves this entry for ${company}'s catalog, with your name and the date. Approved, it is frozen: a change is a new version. Account executives see it, labelled "${company}'s claim, not a result".`}
          confirm={`Approve ${e.name} (${e.offering_key}, ${e.id.slice(0, 8)}).${e.supersedes_id ? ' It replaces the approved version, which stays on the record.' : ''}`} />}
        {current && <EditEntry e={e} path={`/api/offerings/${e.id}/versions`} label="Draft a new version…" testid="entry-version" what="A new draft of this entry, with the same key. The approved version stays as it is until the steward approves the new one." onDone={onDone} />}
        {e.status === 'ratified' && !e.superseded_by_id && <SimpleAct path={`/api/offerings/${e.id}/activate`} label="Make active…" testid="entry-activate" notSteward={notSteward} onDone={onDone} submit="Make active"
          what="Marks this approved entry active in the market. Nothing else on it changes." confirm={`Make ${e.name} (${e.id.slice(0, 8)}) active.`} />}
        {(pending || current) && <SimpleAct path={`/api/offerings/${e.id}/retire`} label="Retire…" testid="entry-retire" notSteward={notSteward} needsReason onDone={onDone} submit="Retire"
          what="Retires this entry, with your reason. It stays on the record, and account executives no longer see it." confirm={`Retire ${e.name} (${e.id.slice(0, 8)}).`} />}
      </div>
    </li>
  );
}

function ClaimSource({ c, company, onDone }: { c: CatalogClaim; company: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [cls, setCls] = useState(''); const [citation, setCitation] = useState(c.citation ?? '');
  const unmet = [...(cls ? [] : ['choose where it comes from']), ...(citation.trim().length < 12 ? ['name the source, in at least 12 characters'] : [])];
  return (<>
    {!open && <Opener label="Record its source…" onOpen={() => setOpen(true)} testid="claim-source-open" />}
    <Panel open={open}>
      <GovernedForm<{ id: string }> path={`/api/capability-claims/${c.id}/source`} provenanceLabel="What this records"
        provenance={<p className="m-0 text-[12.5px] text-ink">The source this claim rests on, with your name. The citation, once recorded, never changes; the class is frozen once the claim is approved.</p>}
        fields={<>
          <label className="block"><span className={L}>Where it comes from</span>
            <select className={I} value={cls} onChange={(ev) => setCls(ev.target.value)} data-testid="claim-source-class">
              <option value="">Choose…</option>
              <option value="published_catalog">{company}&apos;s published catalog</option>
              <option value="sow_material">Statement of work material</option>
            </select></label>
          <label className="mt-2 block"><span className={L}>Citation: the page or document, and its date</span>
            <textarea rows={2} className={I} value={citation} disabled={c.citation !== null} onChange={(ev) => setCitation(ev.target.value)} data-testid="claim-citation" /></label>
        </>}
        canSubmit={unmet.length === 0} unmet={unmet}
        confirm={<span data-testid="confirm-text">Record the source of the claim {c.id.slice(0, 8)}: {classWords(cls || null, company)}; “{citation.trim()}”.</span>}
        buildBody={() => ({ source_class: cls, ...(c.citation === null ? { citation: citation.trim() } : {}) })} submitLabel="Record the source"
        onSuccess={() => { setOpen(false); onDone(); }} renderSuccess={() => <>Recorded.</>} />
      <button type="button" onClick={() => setOpen(false)} className="mt-2 text-[11px] text-ink-45 underline">Cancel</button>
    </Panel>
  </>);
}

function ClaimRow({ c, company, notSteward, onDone }: { c: CatalogClaim; company: string; notSteward?: string; onDone: () => void }) {
  const st = STATUS[c.status] ?? { words: 'Unknown', tone: 'neutral' as const };
  return (
    <li className="border-b border-rule-soft py-3 last:border-b-0" data-testid="catalog-claim" data-status={c.status}>
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <p className="m-0 text-[13px] text-ink"><strong>{c.capability}</strong> moves <strong>{c.measure}</strong> <span className="text-ink-45">({c.industry})</span></p>
        <Badge tone={st.tone}>{st.words}</Badge>
      </div>
      <p className="m-0 mt-1 text-[12.5px] text-ink">{c.claim}</p>
      <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">Claimed by {c.claimed_by} on {day(c.claimed_at)} · Source: {classWords(c.source_class, company)}{c.citation ? `: ${c.citation}` : ''}</p>
      {c.approved_by && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">Approved by {c.approved_by} on {day(c.approved_at)}</p>}
      {c.retired_by && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">Retired by {c.retired_by} on {day(c.retired_at)}: {c.retirement_reason}</p>}
      <div className="mt-2 flex flex-wrap gap-2">
        {c.status === 'draft' && <ClaimSource c={c} company={company} onDone={onDone} />}
        {c.status === 'draft' && <SimpleAct path={`/api/capability-claims/${c.id}/approve`} label="Approve…" testid="claim-approve" onDone={onDone} submit="Approve"
          notSteward={notSteward ?? (c.has_figure ? "This claim carries a figure (a percentage or an amount of money), so it can't be approved. It stays a draft; retire it and make a claim without the figure."
            : c.source_class && (c.citation ?? '').length >= 12 ? undefined : 'Record its source first: a claim is approved only with its citation and a source from the published catalog or statement of work material.')}
          what={`Approves this claim, with your name and the date. Approved, it moves only forward, to retired. Account executives see it, labelled "${company}'s claim, not a result".`}
          confirm={`Approve the claim ${c.id.slice(0, 8)}, that ${c.capability} moves ${c.measure}.`} />}
        {c.status !== 'retired' && <SimpleAct path={`/api/capability-claims/${c.id}/retire`} label="Retire…" testid="claim-retire" notSteward={notSteward} needsReason onDone={onDone} submit="Retire"
          what="Retires this claim, with your reason. It stays on the record; it never comes back." confirm={`Retire the claim ${c.id.slice(0, 8)}, that ${c.capability} moves ${c.measure}.`} />}
      </div>
    </li>
  );
}

function Research({ rows, company, notSteward, onDone }: { rows: CatalogResearch[]; company: string; notSteward?: string; onDone: () => void }) {
  const [prompt, setPrompt] = useState<string | null>(null);
  const [paste, setPaste] = useState('');
  const [msg, setMsg] = useState<string | null>(null);
  const post = async (path: string, body: unknown) => {
    const { apiFetch } = await import('../api/http');
    return apiFetch(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
  };
  const generate = async () => {
    const r = await post('/api/catalog/research-prompts', {});
    const j = await r.json().catch(() => ({}));
    if (r.ok) setPrompt(j.prompt as string); else setMsg(j.message ?? "Couldn't generate the prompt.");
  };
  const parse = async () => {
    const r = await post('/api/catalog/research-results', { raw_text: paste });
    const j = await r.json().catch(() => ({}));
    if (r.ok) { setPaste(''); setMsg(`${j.count} entr${j.count === 1 ? 'y' : 'ies'} to review below.`); onDone(); }
    else setMsg([j.message, ...(j.issues ?? [])].filter(Boolean).join(' '));
  };
  const pending = rows.filter((r) => r.review_state === 'pending');
  return (<>
    <p className="m-0 text-[12.5px] text-ink">Research reads only {company}&apos;s published pages. You run the prompt in a research tool, paste the whole answer here, and each entry waits for the steward, field by field. An accepted entry becomes a draft; nothing is approved by research.</p>
    <div className="mt-2 flex flex-wrap gap-2">
      <button type="button" className={SMALL} onClick={generate} data-testid="research-generate">Generate the research prompt</button>
    </div>
    {prompt && <pre className="mt-2 max-h-[320px] overflow-auto whitespace-pre-wrap border border-rule bg-offwhite p-2 font-mono text-[11px]" data-testid="research-prompt">{prompt}</pre>}
    <label className="mt-3 block"><span className={L}>The research tool&apos;s whole answer</span>
      <textarea rows={4} className={I} value={paste} onChange={(e) => setPaste(e.target.value)} data-testid="research-paste" /></label>
    <button type="button" className={SMALL + ' mt-2'} disabled={paste.trim() === ''} onClick={parse} data-testid="research-parse">Read the answer</button>
    {msg && <p className="m-0 mt-2 text-[12px] text-ink-70" data-testid="research-message">{msg}</p>}
    {pending.length > 0 && <ul className="m-0 mt-3 list-none p-0">{pending.map((r) => <ResearchRow key={r.id} r={r} company={company} notSteward={notSteward} onDone={onDone} />)}</ul>}
  </>);
}

const RESEARCH_FIELDS: { key: string; words: string; required?: boolean }[] = [
  { key: 'offering_key', words: 'Key', required: true }, { key: 'name', words: 'Name', required: true },
  { key: 'family', words: 'Family', required: true }, { key: 'description', words: 'Description', required: true },
  { key: 'source', words: 'Source', required: true }, { key: 'evidence_class', words: 'What it evidences' },
  { key: 'verification_source', words: 'Who grades it' }, { key: 'evidence_artifacts', words: 'Artifacts' },
];
function ResearchRow({ r, company, notSteward, onDone }: { r: CatalogResearch; company: string; notSteward?: string; onDone: () => void }) {
  const raw = r.raw_response as Record<string, unknown> & { source?: { url?: string; retrieved_at?: string } };
  const [taken, setTaken] = useState<string[]>(RESEARCH_FIELDS.filter((f) => f.required).map((f) => f.key));
  const [note, setNote] = useState('');
  const shown = (k: string) => {
    const v = raw[k];
    if (k === 'source') return sourceWords({ class: 'published_catalog', url: raw.source?.url, retrieved_at: raw.source?.retrieved_at }, company) + (raw.source?.url ? ` · ${raw.source.url}` : '');
    if (k === 'family') return FAMILY[String(v)] ?? 'Offering';
    if (k === 'evidence_class') return EVIDENCE[String(v)] ?? '—';
    if (k === 'verification_source') return VERIFIER[String(v)] ?? '—';
    return Array.isArray(v) ? (v.length ? v.join(', ') : '—') : String(v ?? '—');
  };
  const unmet = note.trim().length < 12 ? ['say what you checked, in at least 12 characters'] : [];
  return (
    <li className="border-t border-rule-soft py-2" data-testid="research-result">
      <p className="m-0 text-[13px] text-ink"><strong>{r.field_name}</strong> <span className="text-ink-45">· by {r.research_tool}</span></p>
      <ul className="m-0 mt-1 list-none p-0">
        {RESEARCH_FIELDS.map((f) => (
          <li key={f.key} className="text-[12px] text-ink [overflow-wrap:anywhere]">
            <label className="inline-flex items-start gap-1.5">
              <input type="checkbox" checked={taken.includes(f.key)} disabled={f.required}
                onChange={(e) => setTaken(e.target.checked ? [...taken, f.key] : taken.filter((k) => k !== f.key))} data-testid={`research-field-${f.key}`} />
              <span><span className="text-ink-45">{f.words}:</span> {shown(f.key)}</span>
            </label>
          </li>))}
      </ul>
      <div className="mt-2">
        <GovernedForm<{ offering_id: string }> path={`/api/catalog-research-results/${r.id}/accept`} provenanceLabel="What this records" disabledReason={notSteward}
          provenance={<p className="m-0 text-[12.5px] text-ink">Takes the ticked fields into a new draft entry, with your note. The draft is not approved; it waits for its own approval.</p>}
          fields={<label className="block"><span className={L}>What you checked</span><textarea rows={2} className={I} value={note} onChange={(e) => setNote(e.target.value)} data-testid="research-note" /></label>}
          canSubmit={unmet.length === 0} unmet={unmet}
          confirm={<span data-testid="confirm-text">Draft {r.field_name} from this research ({r.id.slice(0, 8)}), taking: {taken.map((k) => RESEARCH_FIELDS.find((f) => f.key === k)?.words).join(', ')}.</span>}
          buildBody={() => ({ review_note: note.trim(), fields: taken })} submitLabel="Accept as a draft" onSuccess={onDone} renderSuccess={() => <>Drafted.</>} />
        <div className="mt-1"><SimpleAct path={`/api/catalog-research-results/${r.id}/reject`} label="Reject…" testid="research-reject" notSteward={notSteward} needsReason reasonField="review_note" onDone={onDone} submit="Reject"
          what="Rejects this research entry, with your reason. Nothing enters the catalog." confirm={`Reject ${r.field_name} (${r.id.slice(0, 8)}).`} /></div>
      </div>
    </li>
  );
}

export function CatalogPage() {
  const { actor } = useActor();
  const [d, setD] = useState<Catalog | 'error' | null>(null);
  const load = useCallback(() => { fetchCatalog().then((j) => setD(j ?? 'error')); }, []);
  useEffect(() => { load(); }, [load]);
  if (d === null) return <p className="p-8 text-ink-45">loading</p>;
  if (d === 'error') return <p className="p-8 text-ink-70">Couldn&apos;t load the catalog. Reload the page to try again.</p>;
  const notSteward = actor?.is_steward ? undefined : `Only the steward (${actor?.steward_name ?? 'the steward'}) does this.`;
  const company = d.tenant_name;
  const byKey = new Map<string, CatalogEntry[]>();
  for (const e of d.entries) byKey.set(e.offering_key, [...(byKey.get(e.offering_key) ?? []), e]);
  // Each key's head: its pending version if any, else its current entry, else its latest; the rest is its history.
  const heads: { head: CatalogEntry; history: CatalogEntry[]; also?: CatalogEntry }[] = [];
  for (const es of byKey.values()) {
    const cur = es.find((e) => (e.status === 'ratified' || e.status === 'active') && !e.superseded_by_id && !e.deleted_at);
    const pend = es.find((e) => (e.status === 'draft' || e.status === 'proposed') && !e.deleted_at);
    const head = cur ?? pend ?? es[es.length - 1];
    heads.push({ head, also: cur && pend ? pend : undefined, history: es.filter((e) => e !== head && e !== pend) });
  }
  const groups: { title: string; testid: string; rows: typeof heads }[] = [
    { title: 'Waiting for approval', testid: 'catalog-pending', rows: heads.filter((h) => h.head.status === 'draft' || h.head.status === 'proposed') },
    { title: 'Approved', testid: 'catalog-approved', rows: heads.filter((h) => h.head.status === 'ratified' || h.head.status === 'active') },
    { title: 'Retired or replaced', testid: 'catalog-closed', rows: heads.filter((h) => !['draft', 'proposed', 'ratified', 'active'].includes(h.head.status)) },
  ];
  return (
    <div className="mx-auto max-w-4xl px-4 pb-14 pt-6 sm:px-[30px]" data-testid="catalog">
      <header className="mb-5">
        <span className="text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45">Catalog</span>
        <h1 className="m-0 my-1.5 font-display text-[34px] leading-[1] tracking-[.012em]">{company}&apos;s solution catalog</h1>
        <p className="m-0 text-[12.5px] text-ink-45">An account executive sees an entry only once the steward approves it, labelled &ldquo;{company}&apos;s claim, not a result&rdquo;. Each act is recorded with who did it and when; an approved entry is changed only by a new version.</p>
      </header>
      {groups.map((g) => (
        <Card key={g.testid} title={g.title} badge={<Badge tone="neutral">{g.rows.length}</Badge>}>
          {g.rows.length === 0 ? <p className="m-0 text-[12.5px] text-ink-45">None.</p> : (
            <ul className="m-0 list-none p-0" data-testid={g.testid}>
              {g.rows.map((h) => (<div key={h.head.id}>
                <EntryRow e={h.head} history={h.history} company={company} notSteward={notSteward} onDone={load} />
                {h.also && <ul className="m-0 ml-4 list-none border-l-2 border-gold p-0 pl-3"><EntryRow e={h.also} history={[]} company={company} notSteward={notSteward} onDone={load} /></ul>}
              </div>))}
            </ul>)}
        </Card>))}
      <Card title="Claims that a capability moves a measure" badge={<Badge tone="neutral">{d.claims.length}</Badge>}>
        {d.claims.length === 0 ? <p className="m-0 text-[12.5px] text-ink-45">None.</p> : (
          <ul className="m-0 list-none p-0" data-testid="catalog-claims">{d.claims.map((c) => <ClaimRow key={c.id} c={c} company={company} notSteward={notSteward} onDone={load} />)}</ul>)}
      </Card>
      <Card title="Catalog research" badge={<Badge tone="neutral">{d.research.filter((r) => r.review_state === 'pending').length} waiting</Badge>}>
        <Research rows={d.research} company={company} notSteward={notSteward} onDone={load} />
      </Card>
    </div>
  );
}
