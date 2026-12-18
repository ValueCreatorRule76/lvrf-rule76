import { SystemExerciseLine } from '../components/SystemExercise';
import { NoSourceLine, VerifiedUnopenedLine } from '../components/RecordReadings';
import { useEffect, useState } from 'react';
import { LineageLink } from '../components/LineageLink';
import { Link, useParams } from 'react-router-dom';
import { useFrameAccount } from '../components/accountFocusContext';
import { useActor } from '../actor/ActorContext';
import { fetchPov, recorded, MARKER_KIND, type Pov, type PovHypothesis, type PovOutcome } from '../api/pov';
import { ConfidenceBadge } from '../components/workbench/Workspace';
import { day, unitText } from '../lib/workspaceStatus';
import { label, supportsShort, STAGE_LABEL, ASK_TYPE, DISCLOSURE_REGIME, FACT_KIND, GAP_PATH, GAP_STATE, IDENTIFIER_TYPE } from '../lib/labels';
import { formatQuantity } from '../lib/format';
import { EvidenceRestsOn, FigureCheckLine } from '../components/EvidenceRestsOn';

// UX-1 standard 4: the value spine in plain labels; the enum keeps its values.
import { fetchGaps, type GapEntry } from '../api/gaps';
import { Badge } from '../components/workbench/Card';
import { FOCUS_RING } from '../components/GovernedForm';
import { HypothesisItem, SummaryItem } from '../components/PovAuthoring';
import { ShortId } from '../components/ShortId';
import { PrintClose, PrintCover, PrintRecordLine } from '../components/print/PrintFamily';
import { KICKER_PRINT } from '../components/print/printText';
import { KeepDates } from '../components/print/KeepDates';

/**
 * O2 — the account POV (/accounts/:id/pov): the document a value engineer
 * puts in front of a reader (LVRF_PLAN §5, output 1). READ-ONLY: it is
 * authored on the account page. Every figure comes from a row, beside its
 * basis; every derived value (basis, verdict, falsifier sentence, banners)
 * is the server's. Layout follows the canvas "LVRF Outputs — mock-ups";
 * its departures (M1–M9, §5) are not built: tokens only, the seven spine
 * stages from the enum, the six-node chain, confidence only from a locked
 * run, no unrecorded series, no lens panels (O3).
 *
 * The banners cannot be suppressed: OUTSIDE-IN HYPOTHESIS when no figure on
 * the page has customer-side evidence; UNVERIFIED (rule 6) unless every
 * outcome is verified; REFERENCE EXAMPLE when the steward's marker says so
 * (O2-D2, O-D3).
 */

const H2 = 'm-0 font-display text-[24px] tracking-[.02em] text-ink';
const KICKER = 'text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45 ' + KICKER_PRINT;
const BASIS_TONE: Record<string, 'healthy' | 'neutral' | 'watch' | 'warning'> = {
  system_of_record: 'healthy', client_stated: 'healthy', published: 'neutral', inferred: 'watch', assumed: 'warning',
};

function BasisBadge({ basis }: { basis: string | null }) {
  return <Badge tone={basis ? BASIS_TONE[basis] ?? 'neutral' : 'neutral'}>{basis ? basis.replace(/_/g, ' ') : 'no basis'}</Badge>;
}

/** C1b (Brad, 25 Oct 2026): in the printed header (`compact`) every line is bounded, so it repeats on every page; the citation prints in full on page 1. */
const HEADER_LINE = 'print:overflow-hidden print:text-ellipsis print:whitespace-nowrap print:text-[10.5px] print:tracking-normal';

function Banners({ pov, compact = false }: { pov: Pov; compact?: boolean }) {
  const line = compact ? ' ' + HEADER_LINE : '';
  return (
    <div data-testid="banners">
      {pov.reference_example && (
        <div className={'bg-ink px-6 py-2 font-mono text-[12px] tracking-[.04em] text-gold [overflow-wrap:anywhere]' + line} data-testid="banner-reference">
          {MARKER_KIND[pov.reference_example.kind].banner} · {compact ? 'Source on page 1' : <>Source: {pov.reference_example.source_citation}</>}
        </div>
      )}
      {pov.banners.outside_in && (
        <div className={'bg-ink px-6 py-2 font-mono text-[12px] tracking-[.04em] text-offwhite' + line} data-testid="banner-outside-in">
          OUTSIDE-IN HYPOTHESIS — no figure on this page has customer-side evidence behind it
        </div>
      )}
      {/* The disclosure sentence is never clipped: its text is fixed, and it is the one line every page must carry whole. */}
      {pov.banners.unverified && (
        <div className="border-b border-warning bg-white px-6 py-2 font-mono text-[12px] tracking-[.04em] text-warning" data-testid="banner-unverified">
          UNVERIFIED — {pov.outcomes.length === 0 ? 'no outcome is recorded' : 'not every outcome on this page has a verified actual'}
        </div>
      )}
    </div>
  );
}

/** One row per engagement: the seven value-spine stages, in the enum's order, reached as far as the engagement or any of its current outcomes. */
function StageBars({ pov }: { pov: Pov }) {
  if (pov.engagements.length === 0) return <p className="m-0 text-[12.5px] text-ink-45" data-testid="stage-none">No engagement yet: no stage reached.</p>;
  return (
    <div className="flex flex-col gap-3" data-testid="stages">
      {pov.engagements.map((e) => {
        const at = pov.value_spine.indexOf(e.value_stage);
        return (
          <nav key={e.id} aria-label={`Value spine progress: ${e.name}`}>
            <span className="text-[11.5px] text-ink-45">{e.name}{e.retired ? ' (retired)' : ''} · the furthest stage of the engagement and its outcomes</span>
            <ol className="m-0 mt-1 flex list-none flex-wrap gap-1.5 p-0 [&>li]:min-w-[calc(50%-0.375rem)] sm:flex-nowrap sm:[&>li]:min-w-0 sm:[&>li]:flex-1">
              {pov.value_spine.map((stage, i) => {
                // A stage before the one reached is 'passed', never ticked: the
                // record does not confirm it — except commit, which it does
                // (a named committer), so an uncommitted commit is a gap.
                const state = i === at ? 'current' : i > at ? 'not reached'
                  : stage === 'commit' && !e.committed ? 'gap' : 'passed';
                return (
                  <li key={stage} className="flex flex-col gap-1" data-stage={stage} data-state={state}>
                    <span className={'h-1.5 ' + (state === 'passed' ? 'bg-ink-45' : state === 'current' ? 'bg-gold' : state === 'gap' ? 'bg-warning' : 'bg-rule')} aria-hidden="true" />
                    <span className={'text-[11.5px] ' + (state === 'not reached' ? 'text-ink-45' : state === 'gap' ? 'text-warning' : 'text-ink')}>
                      {STAGE_LABEL[stage] ?? stage}{state === 'gap' ? ' · no committed target' : ''}
                    </span>
                  </li>
                );
              })}
            </ol>
          </nav>
        );
      })}
      {/* UX-1 standard 7: every stage bar has a legend. */}
      <p className="m-0 flex flex-wrap gap-x-4 gap-y-1 text-[11.5px] text-ink-45" data-testid="stage-legend">
        <span><span className="mr-1.5 inline-block h-1.5 w-4 bg-ink-45 align-middle" aria-hidden="true" />Done</span>
        <span><span className="mr-1.5 inline-block h-1.5 w-4 bg-gold align-middle" aria-hidden="true" />Furthest reached</span>
        <span><span className="mr-1.5 inline-block h-1.5 w-4 bg-warning align-middle" aria-hidden="true" />Not confirmed (no committed target)</span>
        <span><span className="mr-1.5 inline-block h-1.5 w-4 bg-rule align-middle" aria-hidden="true" />Not reached</span>
      </p>
    </div>
  );
}

function Confidence({ pov }: { pov: Pov }) {
  const runs = pov.engagements.filter((e) => e.latest_locked_run);
  return (
    <KeepDates>
    <div className="min-w-[220px] border border-ink bg-white px-4 py-3" data-testid="confidence">
      <span className={KICKER}>Computed confidence</span>
      {runs.length === 0
        ? <p className="m-0 mt-1 text-[13px] text-ink">No computed confidence: no locked run.</p>
        : runs.map((e) => (
          <p key={e.id} className="m-0 mt-1 text-[13px] text-ink">
            <ConfidenceBadge score={e.latest_locked_run!.confidence_score} band={e.latest_locked_run!.confidence_band} />
            {/* C3 (Brad's condition): a headline from a run that carries a current erratum shows it beside the score. */}
            {e.latest_locked_run!.erratum_line && <span className="mt-1 block text-[11px] text-warning" data-testid="headline-erratum">{e.latest_locked_run!.erratum_line}</span>}
            <span className="mt-1 block text-[11px] text-ink-45">
              run {e.latest_locked_run!.run_number}, locked {day(e.latest_locked_run!.locked_at)}
              <span className="print:hidden"> · <Link to={`/runs/${e.latest_locked_run!.id}`} className={'text-gold-ink hover:text-ink ' + FOCUS_RING}>open the run</Link></span>
            </span>
          </p>
        ))}
    </div>
    </KeepDates>
  );
}

/** offering → capability → lever → pack entry → account metric → outcome; a missing node is a gap. */
function Chain({ h, o }: { h: PovHypothesis; o: PovOutcome | undefined }) {
  const cells: { label: string; value: string | null; detail?: string }[] = [
    { label: 'Offering', value: o && o.offerings.length > 0 ? o.offerings.map((x) => x.name).join(', ') : null, detail: o?.offerings.length ? undefined : 'no offering attached' },
    { label: 'Capability', value: o?.capability_name ?? null },
    { label: 'Lever', value: h.lever.name, detail: h.lever.withdrawn ? 'withdrawn since'
      : `ratified by ${h.lever.proposed_by ?? 'the steward'}, ${day(h.lever.proposed_at)}` },
    { label: 'Pack entry', value: h.pack_entry.name, detail: h.direction_label },
    { label: 'Account metric', value: o?.metric_name ?? null },
    { label: 'Outcome', value: o ? (o.actual_value !== null ? `actual ${recorded(o.actual_value)}` : `baseline ${recorded(o.baseline_value)}`) : null,
      detail: o ? (o.source_verified ? `verified by ${o.verified_by}` : o.actual_value !== null ? 'actual not verified' : 'no actual yet') : undefined },
  ];
  return (
    <KeepDates>
    <ol className="m-0 flex list-none flex-col border border-ink bg-white p-0 sm:flex-row sm:[&>li]:flex-1" data-testid="chain">
      {cells.map((c, i) => (
        <li key={c.label} className={'flex flex-col gap-1 px-3 py-3 ' + (i < cells.length - 1 ? 'border-b border-rule sm:border-b-0 sm:border-r ' : '') + (c.value === null ? 'bg-offwhite' : '')}
          data-gap={c.value === null ? 'true' : 'false'}>
          <span className={KICKER}>{i + 1} · {c.label}</span>
          <span className={'text-[14px] font-semibold ' + (c.value === null ? 'text-warning' : 'text-ink')}>{c.value ?? 'Gap'}</span>
          {c.detail && <span className="text-[11.5px] text-ink-45">{c.detail}</span>}
        </li>
      ))}
    </ol>
    </KeepDates>
  );
}

/** C1: a link that corrects what an earlier one supported — on any evidence, not only a vendor claim (L39, Brad, 25 Oct 2026). */
function CorrectedNote({ e }: { e: PovOutcome['evidence'][number] }) {
  if (!e.corrects_supports) return null;
  return <p className="m-0 mt-1 text-[12px] text-ink-45" data-testid="pov-corrected">Corrected by {e.corrected_by} from {supportsShort(e.corrects_supports)} to {supportsShort(e.supports)}: {e.correction_reason}</p>;
}

/**
 * C3 (Brad, 26 Oct 2026): every credit a role earns shows its source — "metric owner per <source>, named by
 * <steward>, <date>" — and a person who is not customer-side says so, and why.
 */
function RoleLine({ roles, not, who, testid }: { roles: string | null; not: string | null; who: string; testid: string }) {
  if (roles) return <span className="block text-[11px] text-ink-45" data-testid={testid}>{who}: {roles}</span>;
  if (not) return <span className="block text-[11px] text-warning" data-testid={testid}>{who} is not customer-side ({not}): no credit: only a customer-side person, with a role named from a source, earns it.</span>;
  return null;
}

function OutcomeDetail({ o }: { o: PovOutcome }) {
  const vendorClaims = o.evidence.filter((e) => e.kind === 'vendor_publication');
  const other = o.evidence.filter((e) => e.kind !== 'vendor_publication');
  return (
    <KeepDates>
    <div className="flex flex-col gap-4 sm:flex-row sm:[&>*]:flex-1 sm:[&>*]:min-w-0" data-testid="outcome">
      <div className="border border-rule bg-white px-4 py-3">
        <span className={KICKER}>{o.metric_name}</span>
        <table className="mt-1 w-full border-collapse text-[13px]">
          <tbody>
            <tr><td className="py-1 text-ink-45">Baseline</td><td className="py-1 font-mono">{recorded(o.baseline_value)}{o.unit ? ` ${unitText(o.unit)}` : ''}</td><td className="py-1 text-ink-45">recorded {day(o.baseline_measured_on)} <LineageLink table="value_outcomes" id={o.id} figure="baseline" />
              {(o.figure_findings ?? []).filter((f) => f.field === 'baseline_value').map((f) => <NoSourceLine key={f.field} finding={f} className="mt-0.5" />)}</td></tr>
            <tr><td className="py-1 text-ink-45">Target</td>{o.target_value !== null && o.committed_by
              ? <><td className="py-1 font-mono">{recorded(o.target_value)}</td><td className="py-1 text-ink-45">committed by {o.committed_by}, {o.committed_on ? day(o.committed_on) : 'date not recorded'}
                  <RoleLine roles={o.committer_roles} not={o.committer_not_customer_side} who={o.committed_by} testid="pov-committer-role" /></td></>
              : <td className="py-1" colSpan={2} data-testid="no-target">No target: a hypothesis.</td>}</tr>
            <tr><td className="py-1 text-ink-45">Actual</td>{o.actual_value !== null
              ? <><td className="py-1 font-mono">{recorded(o.actual_value)}</td><td className="py-1 text-ink-45">{o.actual_measured_on ? day(o.actual_measured_on) : 'date not recorded'} · {o.source_verified ? `verified by ${o.verified_by}` : 'not verified'} <LineageLink table="value_outcomes" id={o.id} figure="actual" />
                  {o.verified_by && <RoleLine roles={o.verifier_roles} not={o.verifier_not_customer_side} who={o.verified_by} testid="pov-verifier-role" />}
                  {(o.figure_findings ?? []).filter((f) => f.field === 'actual_value').map((f) => <NoSourceLine key={f.field} finding={f} className="mt-0.5" />)}</td></>
              : <td className="py-1 text-ink-45" colSpan={2}>Not measured yet.</td>}</tr>
          </tbody>
        </table>
        {/* P1: a figure check that flagged, or a statement backing a figure, beside the outcome's figures. */}
        {o.evidence.map((e, i) => <FigureCheckLine key={i} check={e.figure_check} of={e.supports === 'impact_basis' ? 'impact basis' : e.supports} className="mt-1" />)}
        {other.length > 0 && (
          <ul className="m-0 mt-2 list-none p-0">
            {other.map((e, i) => (
              <li key={i} className="py-0.5 text-[12px] text-ink"><BasisBadge basis={e.basis} />{e.basis_reason && <span className="text-[11px] text-warning" data-testid="basis-reason"> {e.basis_reason}</span>} {supportsShort(e.supports)}: {e.summary} <ShortId id={e.evidence_id} /> <span className="text-ink-45">— {e.provenance}</span>
                <EvidenceRestsOn e={e} statedBy={e.stated_by} statedOn={e.stated_on} />
                <RoleLine roles={e.attester_roles} not={e.attester_not_customer_side} who={e.stated_by} testid="pov-attester-role" />
                {e.system_exercise && <SystemExerciseLine mark={e.system_exercise} className="mt-0.5" />}
                {e.verified_unopened && <VerifiedUnopenedLine className="mt-0.5" />}
                <CorrectedNote e={e} />
              </li>))}
          </ul>
        )}
        {/* C1: a link withdrawn by a correction stays shown, struck through, with who, when and why. */}
        {o.withdrawn_links.length > 0 && (
          <ul className="m-0 mt-2 list-none p-0">
            {o.withdrawn_links.map((l, i) => (
              <li key={i} className="py-0.5 text-[12px] text-ink-45" data-testid="pov-withdrawn"><s>{supportsShort(l.supports)}: {l.summary}</s> <ShortId id={l.link_evidence_id} /> — withdrawn by {l.withdrawn_by}, {day(l.withdrawn_on)}: {l.reason}
                {l.verified_unopened && <VerifiedUnopenedLine className="mt-0.5" />}</li>))}
          </ul>
        )}
      </div>
      <div className="flex flex-col gap-3">
        {vendorClaims.map((e, i) => (
          <div key={i} className="border border-rule bg-white px-4 py-3" data-testid="vendor-claim">
            <span className={KICKER}>Vendor publication — a claim, not an actual</span>
            <p className="m-0 mt-1 text-[14px] font-semibold text-ink">{e.summary} <ShortId id={e.evidence_id} /></p>
            <p className="m-0 mt-1 text-[12px] text-ink-45">{e.provenance}. Never applied to this account's baseline, never a target.</p>
            <CorrectedNote e={e} />
            {e.system_exercise && <SystemExerciseLine mark={e.system_exercise} className="mt-1" />}
            {e.verified_unopened && <VerifiedUnopenedLine className="mt-1" />}
          </div>
        ))}
        {o.pack_entry && (
          <div className="border border-rule bg-white px-4 py-3">
            <span className={KICKER}>Confounders · what the lever does not address</span>
            <p className="m-0 mt-1 whitespace-pre-wrap text-[12.5px] text-ink">{o.pack_entry.confounders}</p>
          </div>
        )}
      </div>
    </div>
    </KeepDates>
  );
}

function WhatItTakes({ outcomes }: { outcomes: PovOutcome[] }) {
  const [gaps, setGaps] = useState<Record<string, GapEntry[] | string>>({});
  useEffect(() => {
    for (const o of outcomes) {
      if (o.engagement_retired) continue;
      fetchGaps(o.id).then((r) => setGaps((g) => ({ ...g, [o.id]: r.status === 'ok' ? r.gaps : r.message })));
    }
  }, [outcomes]);
  if (outcomes.length === 0) return <p className="m-0 text-[12.5px] text-ink-45">No outcome recorded: the first ask is a baseline from a named source.</p>;
  return (
    <div className="flex flex-col gap-3" data-testid="what-it-takes">
      <p className="m-0 text-[11.5px] text-ink-45 print:break-after-avoid">The current view, from the gap register — not part of any locked record, and it never changes a score.</p>
      {outcomes.map((o) => {
        const g = gaps[o.id];
        return (
          <div key={o.id} className="border border-rule bg-white">
            <span className={'block border-b border-rule px-3 py-2 ' + KICKER}>{o.metric_name}</span>
            {o.engagement_retired
              ? <p className="m-0 px-3 py-2 text-[12px] text-ink-45" data-testid="frozen">Frozen: this engagement is retired, so its outcome has no open asks. Its locked runs and hypotheses stay on the record.</p>
              : g === undefined ? <p className="m-0 px-3 py-2 text-[12px] text-ink-45">loading</p>
              : typeof g === 'string' ? <p className="m-0 px-3 py-2 text-[12px] text-ink-45">{g}</p>
              : g.length === 0 ? <p className="m-0 px-3 py-2 text-[12px] text-ink-45">Nothing outstanding.</p>
              : <table className="w-full border-collapse text-[12.5px]">
                  <thead><tr className="text-left text-ink-45"><th className="px-3 py-1.5 font-semibold">Ask</th><th className="px-3 py-1.5 font-semibold">Kind</th><th className="px-3 py-1.5 font-semibold">State</th></tr></thead>
                  <tbody>{g.map((e) => (
                    <tr key={e.factor} className="border-t border-rule-soft align-top">
                      <td className="px-3 py-1.5 text-ink">{e.requirement}</td>
                      <td className="px-3 py-1.5 text-ink-45" data-testid="gap-kind">{label(ASK_TYPE, e.ask_type)}</td>
                      <td className="px-3 py-1.5 text-ink-45" data-testid="gap-state">{label(GAP_STATE, e.state)}; {label(GAP_PATH, e.path)}</td>
                    </tr>))}</tbody>
                </table>}
          </div>
        );
      })}
    </div>
  );
}

export function PovPage() {
  const { id } = useParams<{ id: string }>();
  const { actor } = useActor();
  const [state, setState] = useState<{ pov?: Pov; message?: string } | null>(null);
  useEffect(() => {
    if (!id || !actor) return;
    fetchPov(id).then((r) => setState(r.status === 'ok' ? { pov: r.pov } : { message: r.message }));
  }, [id, actor]);
  // S5 (D2): the point of view is its account's.
  useFrameAccount(!state ? { kind: 'loading' } : state.pov ? { kind: 'account', id: state.pov.institution.id, belongs: 'this point of view belongs to it' } : { kind: 'none' });
  if (!actor) return <p className="p-8 text-ink-45">Sign in to view this POV.</p>;
  if (!state) return <p className="p-8 text-ink-45">loading</p>;
  if (!state.pov) return <p className="p-8 text-critical">{state.message}</p>;
  const pov = state.pov;
  const current = pov.hypotheses.filter((h) => h.verdict !== 'withdrawn' && h.verdict !== 'superseded');
  const earlier = pov.hypotheses.filter((h) => !current.includes(h));
  const summaries = pov.executive_summaries.filter((s) => s.current);
  const outcomeOf = (h: PovHypothesis) => pov.outcomes.find((o) => o.id === h.value_outcome_id);
  return (
    // PRINT (UX-1 slice 3; O-D5: the PDF is the browser's print of this page).
    // In print only, the page is a table: the disclosure banners are its
    // <thead> and the record line its <tfoot>, which the browser repeats on
    // EVERY printed page (CLAUDE.md: every printed page carries the disclosure
    // banner and the run's hash). Real table elements, not CSS-table divs:
    // Chrome repeats only <thead>/<tfoot>. On screen they are plain blocks.
    <KeepDates>
    <div className="min-h-screen bg-offwhite print:min-h-0 print:bg-transparent" data-testid="pov">
      <div className="print:hidden"><Banners pov={pov} /></div>
      {/* S3 (§22): the record line (the footer's lines, word for word) at the foot of every page, with every engagement's
          FULL hash; the ink cover, carrying the same banners element the body pages repeat. */}
      <PrintRecordLine lines={printFooterLines(pov)} />
      <PrintCover banners={<Banners pov={pov} compact />} kicker="Rule 76 · Learning Value Realization" title={pov.institution.name} doc="Point of View"
        meta={[pov.institution.industry_name ? `${pov.institution.industry_name} pack` : null, pov.entity ? pov.entity.legal_name : 'no legal entity pinned'].filter(Boolean).join(' · ')}
        lede="Where the value would come from, what it rests on today, and what it would take to raise confidence in it."
        source={pov.reference_example ? `${MARKER_KIND[pov.reference_example.kind].banner} · Source: ${pov.reference_example.source_citation}` : undefined} />
      <table className="block w-full border-collapse print:table print:table-fixed">
      <thead className="hidden print:table-header-group" data-testid="print-header"><tr className="print:table-row"><td className="p-0 print:table-cell"><Banners pov={pov} compact /></td></tr></thead>
      <tbody className="block print:table-row-group"><tr className="block print:table-row"><td className="block p-0 print:table-cell">
      <div className="mx-auto flex max-w-5xl flex-col gap-10 px-4 pb-16 pt-8 sm:px-[30px] print:gap-6 print:px-0 print:pb-4 print:pt-4">
        {/* C1b: the marker's full citation prints once on page 1, which S3 made the cover; it is set there (PrintCover's
            source line), so the banners' "Source on page 1" stays true. */}
        <header className="flex flex-col gap-4">
          <div className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
            <div className="flex flex-col gap-1">
              <span className={KICKER}>Point of view{pov.institution.industry_name ? ` · ${pov.institution.industry_name} pack` : ''}</span>
              <h1 className="m-0 font-display text-[44px] leading-[1] tracking-[.012em] text-ink">{pov.institution.name}</h1>
              {pov.entity
                ? <span className="font-mono text-[12.5px] text-ink-45">{pov.entity.legal_name} · {label(IDENTIFIER_TYPE, pov.entity.identifier_type)} {pov.entity.identifier} <BasisBadge basis={pov.entity.basis} /></span>
                : <span className="text-[12px] text-ink-45">No legal entity pinned.</span>}
            </div>
            <Confidence pov={pov} />
          </div>
          <StageBars pov={pov} />
          <Link to={`/accounts/${pov.institution.id}`} className={'self-start text-[11px] text-ink-45 hover:text-gold-ink print:hidden ' + FOCUS_RING}>← the account page (where this is authored)</Link>
        </header>

        <section className="flex flex-col gap-6 sm:flex-row sm:[&>*]:flex-1 sm:[&>*]:min-w-0 print:block print:space-y-6" aria-labelledby="es">
          <div className="flex flex-col gap-2">
            <h2 id="es" className={H2}>Executive summary</h2>
            {summaries.length === 0
              ? <p className="m-0 border border-dashed border-ink-45 bg-white px-4 py-3 text-[13px] text-ink-45" data-testid="no-summary">[No executive summary written yet — it is written by a named person, versioned. This page generates no prose.]</p>
              : <ul className="m-0 list-none border border-rule bg-white px-4 p-0">{summaries.map((s) => <SummaryItem key={s.id} s={s} />)}</ul>}
          </div>
          <div className="flex flex-col gap-2">
            <h2 className={H2}>Value hypothesis</h2>
            {current.length === 0
              ? <p className="m-0 border border-dashed border-ink-45 bg-white px-4 py-3 text-[13px] text-ink-45">[No hypothesis stated yet.]</p>
              : <ul className="m-0 list-none border border-rule bg-white px-4 p-0">{current.map((h) => <HypothesisItem key={h.id} h={h} />)}</ul>}
          </div>
        </section>

        {current.map((h) => (
          <section key={h.id} className="flex flex-col gap-3" aria-label={`Value chain: ${h.statement}`}>
            <div className="flex flex-wrap items-baseline justify-between gap-2 print:break-after-avoid">
              <h2 className={H2}>Value chain</h2>
              <span className="text-[12px] text-ink-45">Offering to outcome. A missing step shows as a gap.</span>
            </div>
            <Chain h={h} o={outcomeOf(h)} />
            {outcomeOf(h) && <OutcomeDetail o={outcomeOf(h)!} />}
          </section>
        ))}

        <section className="flex flex-col gap-3" aria-labelledby="wit">
          <h2 id="wit" className={H2 + ' print:break-after-avoid'}>What it takes to raise confidence</h2>
          <WhatItTakes outcomes={pov.outcomes} />
        </section>

        <section className="flex flex-col gap-6 sm:flex-row sm:[&>*]:flex-1 sm:[&>*]:min-w-0 print:block print:space-y-6">
          <div className="flex flex-col gap-2">
            <h2 className={H2}>Account facts</h2>
            {pov.facts.length === 0 ? <p className="m-0 text-[12.5px] text-ink-45">No facts recorded.</p> : (
              <table className="w-full border-collapse border border-rule bg-white text-[12.5px]" data-testid="facts">
                <tbody>{pov.facts.map((f) => (
                  <tr key={f.id} className="border-b border-rule-soft align-top">
                    <td className="px-3 py-1.5 text-ink-45" data-testid="fact-kind">{label(FACT_KIND, f.kind)}</td>
                    <td className="px-3 py-1.5 text-ink"><span data-testid="fact-value">{f.value_text !== null && f.kind === 'disclosure_regime' ? label(DISCLOSURE_REGIME, f.value_text) : f.value_text ?? formatQuantity(f.value_numeric, f.unit)}</span>
                      <EvidenceRestsOn e={f} /><FigureCheckLine check={f.figure_check} /></td>
                    <td className="px-3 py-1.5"><BasisBadge basis={f.basis} />{f.citation_resolved && <span className="ml-1 text-[11px] text-ink-45">citation opened by {f.citation_resolved_by}</span>}<span className="block text-[11px] text-ink-45">as of {day(f.as_of)}</span><LineageLink table="institution_facts" id={f.id} /></td>
                  </tr>))}</tbody>
              </table>
            )}
          </div>
          <div className="flex flex-col gap-2">
            <h2 className={H2}>Locked runs</h2>
            <LockedRuns pov={pov} />
          </div>
        </section>

        {earlier.length > 0 && (
          <section className="flex flex-col gap-2">
            <h2 className={H2}>Earlier versions and withdrawn hypotheses</h2>
            <ul className="m-0 list-none border border-rule bg-white px-4 p-0">{earlier.map((h) => <HypothesisItem key={h.id} h={h} />)}</ul>
          </section>
        )}

        {/* S3, change 3: the disclaimer first, under its heading; the tagline below it, smaller. */}
        <PrintClose heading="About this document" text={`This point of view renders from the record at the time of printing, marked unverified until it is verified. Each figure carries its basis; none is applied beyond it. Rule 76 Consulting LLC · Learning Value Realization Framework.`} />

        <footer className="flex flex-wrap justify-between gap-3 border-t border-ink pt-3 text-[11.5px] text-ink-45 print:hidden">
          <span>Basis order: system of record › published › client-stated › inferred › assumed</span>
          <span>Rendered {day(new Date().toISOString())} from the record as it stands</span>
        </footer>
      </div>
      </td></tr></tbody>
      </table>
    </div>
    </KeepDates>
  );
}

/** Repeated at the foot of every printed page: what the page is sealed by, and when it was printed. */
// On screen, each engagement's latest locked run, with "Show all N runs" to
// expand; in print, always every run with its full hash (Brad, 19 Oct 2026).
function LockedRuns({ pov }: { pov: Pov }) {
  const [open, setOpen] = useState<Record<string, boolean>>({});
  const sealed = pov.engagements.filter((e) => e.locked_runs.length > 0);
  if (sealed.length === 0) return <p className="m-0 border border-dashed border-ink-45 bg-white px-4 py-3 text-[13px] text-ink-45">No locked run yet. A locked run is never rewritten.</p>;
  return (
    <KeepDates>
    <ul className="m-0 list-none border border-rule bg-white p-0" data-testid="locked-runs">{sealed.flatMap((e) => {
      // C3b (Brad, 27 Oct 2026): the headline run is the latest unmarked one; a marked run is never "the latest".
      const unmarked = e.locked_runs.filter((r) => !r.system_exercise);
      const pool = unmarked.length > 0 ? unmarked : e.locked_runs;
      const latest = pool.reduce((a, r) => (r.run_number > a.run_number ? r : a));
      const all = open[e.id] === true;
      const items = e.locked_runs.map((r) => (
        <li key={r.id}
          className={'border-b border-rule-soft px-4 py-2 text-[12.5px] last:border-b-0 ' + (all || r.id === latest.id ? '' : 'hidden print:block')} data-testid="locked-run">
          <Link to={`/runs/${r.id}`} className={'text-ink hover:text-gold-ink ' + FOCUS_RING}>{e.name}{e.retired ? ' (retired)' : ''}, run {r.run_number}</Link>
          <span className="text-ink-45"> · locked {day(r.locked_at)} · {Number(r.confidence_score)} / 100{r.system_exercise ? ' · system exercise' : r.id === latest.id && e.locked_runs.length > 1 ? ' · the latest unmarked' : ''}</span>
          <span className="block text-[10.5px] text-ink-45">Record hash <span className="font-mono [overflow-wrap:anywhere]">{r.payload_hash}</span></span>
          {r.erratum_line && <span className="block text-[11px] text-warning" data-testid="locked-run-erratum">{r.erratum_line}</span>}
          {r.system_exercise && <SystemExerciseLine mark={r.system_exercise} className="mt-0.5" />}
        </li>));
      // §16: every run of the engagement as sealed, with its curve.
      items.push(<li key={`${e.id}-snapshots`} className="border-b border-rule-soft px-4 py-1.5 last:border-b-0 print:hidden"><Link to={`/engagements/${e.id}/snapshots`} className={'text-[11.5px] font-semibold text-gold-ink underline hover:text-ink ' + FOCUS_RING} data-testid="pov-snapshots-link">Every run as sealed, with the confidence curve</Link></li>);
      if (e.locked_runs.length < 2) return items;
      return [...items, (
        <li key={`${e.id}-toggle`} className="border-b border-rule-soft px-4 py-1.5 last:border-b-0 print:hidden">
          <button type="button" aria-expanded={all} data-testid="show-all-runs"
            onClick={() => setOpen((o) => ({ ...o, [e.id]: !all }))}
            className={'text-[11.5px] font-semibold text-gold-ink underline hover:text-ink ' + FOCUS_RING}>
            {all ? 'Show the latest unmarked run only' : `Show all ${e.locked_runs.length} runs`}
          </button>
        </li>)];
    })}</ul>
    </KeepDates>
  );
}

// Every printed page carries the FULL record hash of each engagement's latest
// locked run, never a shortened one, and says how many runs there are in all;
// every run's full hash prints once, under Locked runs (Brad, 19 Oct 2026).
function printFooterLines(pov: Pov): string[] {
  const sealed = pov.engagements.filter((e) => e.locked_runs.length > 0);
  const total = sealed.reduce((n, e) => n + e.locked_runs.length, 0);
  // C3b (Brad, 27 Oct 2026): a marked run is never "the latest"; the footer names the headline run.
  const pool = (e: Pov['engagements'][number]) => { const u = e.locked_runs.filter((r) => !r.system_exercise); return u.length > 0 ? u : e.locked_runs; };
  const latest = (e: Pov['engagements'][number]) => pool(e).reduce((a, r) => (r.run_number > a.run_number ? r : a));
  const lines = sealed.length === 0
    ? ['No locked run: nothing on this page is sealed.']
    : [
      ...sealed.map((e) => { const r = latest(e); return `${e.name}${e.retired ? ' (retired)' : ''}: ${e.locked_runs.some((x) => x.system_exercise) ? 'latest unmarked run' : 'latest locked run'}, run ${r.run_number} · record hash ${r.payload_hash}`; }),
      `${total} locked ${total === 1 ? 'run' : 'runs'} in all; every run's full hash is listed under Locked runs.`,
    ];
  return [...lines, `Printed ${day(new Date().toISOString())} · rendered from the record as it stands · basis order: system of record › published › client-stated › inferred › assumed`];
}
