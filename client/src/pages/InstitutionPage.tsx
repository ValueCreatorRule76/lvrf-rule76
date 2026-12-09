import { useCallback, useEffect, useState, type ReactNode } from 'react';
import { ClaimedOfferings } from '../components/ClaimedOfferings';
import { fetchAccountClaimed, type AccountClaimed as AccountClaimedData } from '../api/catalog';
import { scoreWords } from '../lib/score';
import { ErratumMeaning } from '../components/ErratumMeaning';
import { TopAsks } from '../components/TopAsks';
import { useAsks } from '../lib/asks';
import { fetchRuns } from '../api/runsIndex';
import type { RunListItem } from '../types/runsIndex';
import { Link, useLocation, useParams } from 'react-router-dom';
import { useActor } from '../actor/ActorContext';
import {
  fetchInstitutionView,
  type InstitutionBusinessMetric,
  type InstitutionGap,
  type InstitutionPackMeasure,
  type InstitutionView,
} from '../api/institution';
import { Card, Badge } from '../components/workbench/Card';
import { FOCUS_RING } from '../components/GovernedForm';
import { AccountFactsCard } from '../components/AccountFactsCard';
import { CustomerRoles } from '../components/CustomerRoles';
import { AccountEvidence } from '../components/AccountEvidence';
import { OutcomeSpine } from '../components/OutcomeSpine';
import { EngagementRuns } from '../components/RunControls';
import { TenantChain } from '../components/TenantChain';
import { AccountResearch, type ResearchStatus } from '../components/AccountResearch';
import { STEP_TITLES, day, deriveSteps } from '../lib/workspaceStatus';
import { OutsideInWalk, type WalkStatus } from '../components/OutsideInWalk';
import { EngagementHypotheses, PovAuthoring, type PovStatus } from '../components/PovAuthoring';
import { ConfidenceBadge, PrimaryLink, StepRail, WorkspaceStep } from '../components/workbench/Workspace';
import { MARKER_KIND } from '../api/pov';
import { useFrameAccount } from '../components/accountFocusContext';

// Same statuses as IndustryPackPage.tsx's STATUS_TONE — not imported,
// because that constant is that file's own local table, not an exported
// convention (same "one duplicate is not a pattern yet" reasoning as
// institutionView.ts's resolveActorTenantId).
const STATUS_TONE: Record<string, 'healthy' | 'watch' | 'critical' | 'neutral'> = {
  proposed: 'neutral',
  draft: 'neutral',
  active: 'healthy',
  ratified: 'healthy',
  superseded: 'watch',
  retired: 'critical',
  archived: 'neutral',
  rejected: 'critical',
};

/**
 * THREE BADGE FAMILIES — now four, with BASIS — each answering a different
 * question, never blended into one vocabulary:
 *
 *   STATUS       what the pack claims about itself: PROPOSED | RATIFIED.
 *                Nothing is ratified today. Tone: STATUS_TONE above —
 *                untouched by this pass.
 *   CLAIMABILITY whether a learning offering can move it: CLAIMABLE |
 *                NOT ADDRESSABLE. Always rendered — CLAIMABLE is a fact,
 *                not the silent default when nothing else is shown.
 *   COVERAGE     whether THIS ACCOUNT measures a PACK measure: MEASURED |
 *                NOT MEASURED. Applies only where an institution's own
 *                measurement can be checked, i.e. PackSection here — the
 *                industry-level IndustryPackPage.tsx has no institution to
 *                check coverage against, and correctly carries no COVERAGE
 *                badge at all, not a NOT APPLICABLE one (there is no
 *                account in the frame for "not applicable" to apply to).
 *   BASIS        the reverse question, asked of an ACCOUNT METRIC instead
 *                of a pack measure: does this metric map to a pack
 *                measure? PACK BASIS | NO PACK BASIS | NOT APPLICABLE.
 *                Forcing this into COVERAGE would misstate Curia's own
 *                finding — an unmapped metric is not a pack measure the
 *                account failed to measure, it is a metric the account
 *                measures with no pack basis, the inverse direction of
 *                the same question. NOT APPLICABLE is the is_tenant_self
 *                case: a tenant's own metric (DRR) has no pack basis unless
 *                it is given one to carry its own value case (S1, §20 D1) —
 *                that is a fact about the frame, not a deficiency, so it
 *                gets the same neutral tone as PACK BASIS, not the watch
 *                tone NO PACK BASIS uses for a customer account's genuine
 *                unmapped metric (Curia's case).
 *
 * TONES: CLAIMABLE / MEASURED / PACK BASIS are ordinary states, not scores
 * — neutral, not healthy. NOT ADDRESSABLE / NOT MEASURED / NO PACK BASIS
 * are absences a reader must notice, not failures — watch, not critical or
 * warning. NOT APPLICABLE is neutral: a fact about the frame, not a
 * warning about the account.
 */
function claimabilityBadge(addressable: boolean) {
  return (
    <Badge tone={addressable ? 'neutral' : 'watch'}>
      {addressable ? 'Claimable as a hypothesis' : 'Not addressable'}
    </Badge>
  );
}

function coverageBadge(measured: boolean) {
  return (
    <Badge tone={measured ? 'neutral' : 'watch'}>{measured ? 'Measured' : 'Not measured'}</Badge>
  );
}

function basisBadge(industryMeasureId: string | null, isTenantSelf: boolean) {
  // S1 (§20 D1): the tenant's own metric may rest on an entry, to carry its own value case; then it reads as one.
  if (isTenantSelf && !industryMeasureId) {
    return <Badge tone="neutral">Not applicable</Badge>;
  }
  return (
    <Badge tone={industryMeasureId ? 'neutral' : 'watch'}>
      {industryMeasureId ? 'Pack basis' : 'No pack basis'}
    </Badge>
  );
}

const CONFIDENCE_TONE: Record<string, 'healthy' | 'watch' | 'critical'> = {
  high: 'healthy',
  medium: 'watch',
  low: 'critical',
};

// THE PAIR OF FACTS THE WHOLE SCREEN EXISTS TO KEEP APART: what the
// customer said at intake, and what a person later judged it to be against
// the taxonomy. Rendered side by side, never merged into one line — see
// db/schema.ts's industry/industryId comment and institutionClassify.ts's
// header comment, both making the same argument in their own layer.
function ClassificationSection({ view }: { view: InstitutionView }) {
  const { institution } = view;

  return (
    <Card n="00" title="Intake vs. classification">
      <div className="grid grid-cols-1 gap-5 sm:grid-cols-2">
        <div>
          <span className="block text-[9.5px] font-semibold uppercase tracking-[.13em] text-ink-45">
            Stated at intake
          </span>
          <p className="m-0 mt-1.5 text-[14px] leading-snug text-ink">
            {institution.industry ?? <span className="text-ink-45">Nothing recorded at intake.</span>}
          </p>
        </div>

        <div>
          <span className="block text-[9.5px] font-semibold uppercase tracking-[.13em] text-ink-45">
            Classified as
          </span>
          {institution.industry_id && institution.industry_name && institution.industry_slug ? (
            <p className="m-0 mt-1.5 text-[14px] leading-snug text-ink">
              <Link
                to={`/packs/${institution.industry_slug}`}
                className={'font-semibold text-ink hover:text-gold-ink ' + FOCUS_RING}
              >
                {institution.industry_name}
              </Link>
            </p>
          ) : institution.is_tenant_self ? (
            <p className="m-0 mt-1.5 text-[13px] leading-snug text-ink-45">
              This is your own company's customer-zero account. It is classified only to carry its own
              value case ("Classify as…", under "What its value case rests on"), never to be read as one of your
              company's customers.
            </p>
          ) : (
            <p className="m-0 mt-1.5 text-[13px] leading-snug text-ink-45">
              Unclassified. No pack can be looked up until someone classifies this account —
              that is an honest state, not an error.
            </p>
          )}
        </div>
      </div>
    </Card>
  );
}

// SERVES ONE PURPOSE ONLY: PackSection's per-measure COVERAGE badge
// (MEASURED vs NOT MEASURED), answered for EVERY pack measure, addressable
// or not. This is NOT the gap computation and must never be extended back
// into one — the gap (which account metrics have no pack basis, which
// addressable measures nothing measures) is computed exactly once, on the
// server, in institutionView.ts, and arrives here as view.gap. Recomputing
// that filtering client-side from raw pack/metrics arrays is the "two
// implementations of one rule" divergence heartbeatLedger.ts warns about —
// it drifts the moment either side changes without the other. This Set
// survives that cleanup only because the badge asks a DIFFERENT question
// than the gap does: the gap's addressable_unmeasured list is already
// filtered to addressable measures, so it cannot answer "is THIS
// (possibly non-addressable) measure covered?" for every row PackSection
// renders. If a future change makes the server return per-measure
// coverage too, replace this Set with that field and delete this comment
// along with it — do not let both live side by side "just in case."
// §40 item 8: a headline's errata kinds, read from /api/runs (a platform line names its kinds, so the line finds them).
function kindsOf(runs: RunListItem[] | null, institutionId: string, line: string): string[] | undefined {
  return runs?.find((r) => r.institution_id === institutionId && r.erratum_line === line)?.errata_kinds;
}

/** §40 item 8: the runs index, re-read whenever `key` changes (an erratum recorded changes the walk). */
function useRunsIndex(key: string | number | null): RunListItem[] | null {
  const [runs, setRuns] = useState<RunListItem[] | null>(null);
  useEffect(() => {
    let live = true;
    fetchRuns().then((r) => { if (live) setRuns(r.status === 'ok' ? r.runs : null); }, () => { if (live) setRuns(null); });
    return () => { live = false; };
  }, [key]);
  return runs;
}

function measuredIndustryMeasureIds(metrics: InstitutionBusinessMetric[]): Set<string> {
  return new Set(
    metrics
      .map((m) => m.industry_measure_id)
      .filter((id): id is string => id !== null),
  );
}

function PackSection({
  pack,
  measuredIds,
  isTenantSelf,
}: {
  pack: InstitutionPackMeasure[] | null;
  measuredIds: Set<string>;
  isTenantSelf: boolean;
}) {
  if (pack === null) {
    return (
      <Card n="02" title="What this industry says carries money">
        <p className="m-0 text-[12.5px] text-ink-45">
          {isTenantSelf
            ? // Not "yet" — an industry pack describes what carries money for
              // a CUSTOMER, and this account is the tenant itself; it is
              // classified only to carry its own value case (S1, §20 D1),
              // as section 00 says.
              'No pack applies — an industry pack describes what carries money for a customer, and this is your own company’s account.'
            : 'No pack — this account is not classified against an industry yet.'}
        </p>
      </Card>
    );
  }

  return (
    <Card n="02" title="What this industry says carries money" badge={<Badge tone="neutral">{pack.length}</Badge>}>
      {pack.length === 0 ? (
        <p className="m-0 text-[12.5px] text-ink-45">
          No measures have been proposed for this industry yet.
        </p>
      ) : (
        <ul className="m-0 list-none p-0">
          {pack.map((m) => {
            const isMeasuring = measuredIds.has(m.id);
            return (
              <li
                key={m.id}
                className="flex flex-wrap items-center justify-between gap-2 border-b border-rule-soft py-2.5 last:border-b-0"
              >
                <div>
                  <span className="text-[13.5px] font-semibold text-ink">{m.name}</span>
                  <span className="ml-2 font-mono text-[11px] text-ink-45">
                    {m.unit} · {m.direction}
                  </span>
                </div>
                <div className="flex items-center gap-1.5">
                  <Badge tone={STATUS_TONE[m.status] ?? 'neutral'}>{m.status}</Badge>
                  {claimabilityBadge(m.addressable)}
                  {coverageBadge(isMeasuring)}
                </div>
              </li>
            );
          })}
        </ul>
      )}
    </Card>
  );
}

function MetricsSection({
  metrics,
  isTenantSelf,
}: {
  metrics: InstitutionBusinessMetric[];
  isTenantSelf: boolean;
}) {
  return (
    <Card n="03" title="What this account is actually measuring" badge={<Badge tone="neutral">{metrics.length}</Badge>}>
      {metrics.length === 0 ? (
        <p className="m-0 text-[12.5px] text-ink-45">No business metrics recorded for this account.</p>
      ) : (
        <ul className="m-0 list-none p-0">
          {metrics.map((m) => (
            <li
              key={m.name}
              className="flex flex-wrap items-center justify-between gap-2 border-b border-rule-soft py-2.5 last:border-b-0"
              data-testid="metric-row"
            >
              <div>
                <span className="text-[13.5px] font-semibold text-ink">{m.name}</span>
                <span className="ml-2 font-mono text-[11px] text-ink-45">
                  {m.unit} · {m.direction}
                </span>
                {/* Provenance, not a label — same muted, non-mono treatment
                    as EvidenceCard's Provenance column, so source_system
                    reads as subordinate to the metric name above it rather
                    than competing with it at body weight. */}
                <span className="block text-[11.5px] text-ink-45">{m.source_system}</span>
              </div>
              {basisBadge(m.industry_measure_id, isTenantSelf)}
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

// THE POINT OF THE SCREEN. Two lists, rendered plainly, no interpretation
// attached — an account metric with NO PACK BASIS, and a pack measure that
// is CLAIMABLE but NOT MEASURED at this account. Curia is the case that
// motivated this: it measures "Time to full productivity,
// newly promoted manager," which appears in no pack the CDMO industry
// carries — the pack's own claim is that Lot Acceptance Rate is what
// carries money there. The mismatch is left to speak for itself.
//
// BOTH LISTS COME FROM view.gap, NOT RE-DERIVED HERE. institutionView.ts
// computes unmapped_metrics/addressable_unmeasured itself now, from the
// same industry_measure_id FK — this component used to filter `metrics`
// and `pack` again, client-side, which was a second implementation of the
// same rule the server already answers. Two implementations of one rule is
// exactly the divergence shape that let a metric and a pack measure
// sharing a name show up on both sides at once before metricPackBasis.ts
// existed to link them: nothing was WRONG with either filter, but keeping
// two meant either one could silently drift from the other. `pack` is
// still accepted here, but ONLY to tell "unclassified/no pack" apart from
// "classified, pack has nothing outstanding" for the right column's
// message — never to filter or compute a list.
function GapSection({ gap, pack }: { gap: InstitutionGap; pack: InstitutionPackMeasure[] | null }) {
  const { unmapped_metrics: unmapped, addressable_unmeasured: opportunities } = gap;

  return (
    <Card n="04" title="The gap">
      <div className="grid grid-cols-1 gap-5 sm:grid-cols-2">
        <div>
          <span className="block text-[9.5px] font-semibold uppercase tracking-[.13em] text-ink-45">
            No pack basis
          </span>
          {unmapped.length === 0 ? (
            <p className="m-0 mt-1.5 text-[12.5px] text-ink-45">
              Every metric this account reports maps to a pack measure.
            </p>
          ) : (
            <ul className="m-0 mt-1.5 list-none p-0">
              {unmapped.map((m) => (
                <li key={m.id} className="border-b border-rule-soft py-1.5 last:border-b-0">
                  <span className="text-[13px] text-ink">{m.name}</span>
                </li>
              ))}
            </ul>
          )}
        </div>

        <div>
          <span className="block text-[9.5px] font-semibold uppercase tracking-[.13em] text-ink-45">
            Claimable as a hypothesis, not measured
          </span>
          {pack === null ? (
            <p className="m-0 mt-1.5 text-[12.5px] text-ink-45">No pack to compare against.</p>
          ) : opportunities.length === 0 ? (
            <p className="m-0 mt-1.5 text-[12.5px] text-ink-45">
              Nothing claimable in this pack is currently not measured.
            </p>
          ) : (
            <ul className="m-0 mt-1.5 list-none p-0">
              {opportunities.map((m) => (
                <li key={m.id} className="border-b border-rule-soft py-1.5 last:border-b-0">
                  <span className="text-[13px] text-ink">{m.name}</span>
                </li>
              ))}
            </ul>
          )}
        </div>
      </div>
    </Card>
  );
}

// ---------------------------------------------------------------------------
// UX-1 slice 1 (DESIGN_SPEC §9, "UX-1 standards"): the account as ONE guided
// path of six steps. Presentation only: every governed form is the one it was,
// rendered once, by the component that owns it; parts of OutsideInWalk and
// PovAuthoring are placed into their step by portal. Step status is DERIVED
// from what those components already read (their onStatus callbacks): no new
// table, no new fetch, no second implementation of any rule.
// ---------------------------------------------------------------------------

function Workspace({ view, refresh }: { view: InstitutionView; refresh: () => void }) {
  const id = view.institution.id;
  const [research, setResearch] = useState<ResearchStatus | null>(null);
  const [walk, setWalk] = useState<WalkStatus | null>(null);
  // Keyed on what the walk says, not on its object (a new one each report): read again only when it changes.
  const walkKey = walk ? JSON.stringify(walk) : null;
  const runs = useRunsIndex(walkKey);
  const asks = useAsks(walk?.outcome_id ?? null, walkKey);
  const [pov, setPov] = useState<PovStatus | null>(null);
  // Portal targets: where each part of a component renders.
  const [hypEl, setHypEl] = useState<HTMLDivElement | null>(null);
  const [sumEl, setSumEl] = useState<HTMLDivElement | null>(null);
  const [runEl, setRunEl] = useState<HTMLDivElement | null>(null);
  const [markerEl, setMarkerEl] = useState<HTMLDivElement | null>(null);
  const [retireEl, setRetireEl] = useState<HTMLDivElement | null>(null);
  const steps = deriveSteps(research, walk, pov);
  const now = steps.findIndex((s) => s.status === 'now') + 1;
  const measuredIds = measuredIndustryMeasureIds(view.metrics);
  // C3: the headline is the latest UNMARKED locked run (a system exercise is never the headline).
  const locked = walk ? [...walk.runs].reverse().find((x) => x.locked_at && !x.system_exercise) : undefined;
  const marker = pov?.marker ? MARKER_KIND[pov.marker.kind] : null;
  // S5: the frame's "Research" link (#research) opens step 1.
  const location = useLocation();
  const researchKey = location.hash === '#research' ? location.key : null;
  const step = (i: number, body: ReactNode) => (
    <WorkspaceStep key={i} n={i + 1} title={STEP_TITLES[i]} status={steps[i].status} summary={steps[i].summary} testId={`ws-step-${i + 1}`}
      openKey={i === 0 ? researchKey : null}>{body}</WorkspaceStep>
  );
  return (
    <>
    {/* A reference example says so at the top, as the POV's banner does (O-D3). */}
    {pov?.marker && (
      <div className="bg-ink px-4 py-2.5 font-mono text-[12.5px] tracking-[.02em] text-offwhite [overflow-wrap:anywhere] sm:px-6" data-testid="ws-marker-banner">
        <span className="text-gold">{MARKER_KIND[pov.marker.kind].banner.split(' — ')[0]}</span> — {MARKER_KIND[pov.marker.kind].banner.split(' — ').slice(1).join(' — ')} · Source: {pov.marker.source_citation}
      </div>
    )}
    <div className="mx-auto max-w-[1120px] px-4 pb-14 pt-6 sm:px-6" data-testid="workspace">
      <div className="mb-1.5 text-[12.5px] text-ink-45"><Link to="/" className={'text-ink-45 no-underline hover:text-ink ' + FOCUS_RING}>Accounts</Link> › {view.institution.name}</div>
      <header className="flex flex-wrap items-end gap-x-6 gap-y-3">
        <div className="min-w-0 flex-1">
          <h1 className="m-0 font-display text-[34px] leading-none tracking-[.02em] sm:text-[44px]">{view.institution.name}</h1>
          <p className="m-0 mt-1.5 text-[12.5px] text-ink-45" data-testid="ws-subtitle">
            {view.institution.industry_name ? `${view.institution.industry_name} pack` : 'Not classified'}
            {marker ? ` · a reference example (${marker.label.toLowerCase()}), not a customer engagement` : ''}
          </p>
        </div>
        <div data-testid="ws-confidence">
          <span className="block text-[10.5px] font-semibold uppercase tracking-[.14em] text-ink-45">Computed confidence</span>
          {locked
            ? <><ConfidenceBadge score={locked.confidence_score} band={locked.confidence_band} /><span className="mt-1 block text-[12px] text-ink-45">from run {locked.run_number}, locked {day(locked.locked_at!)}</span>
                {/* C3 (Brad's condition): beside a headline from a run that carries a current erratum. */}
                {locked.erratum_line && <><span className="mt-1 block text-[11px] text-warning" data-testid="headline-erratum">{locked.erratum_line}</span><ErratumMeaning kinds={kindsOf(runs, id, locked.erratum_line)} /></>}
                {/* §40 item 10 (D3): the first two asks, in the gap register's order. */}
                <TopAsks asks={asks} /></>
            : <ConfidenceBadge score={null} band={null} />}
        </div>
      </header>
      {walk?.engagement?.retired && (
        <p className="m-0 mt-4 border-l-[3px] border-healthy bg-white px-3 py-2 text-[13px] text-ink" data-testid="ws-retired">
          The engagement is retired: book confidence no longer counts it. Its runs and hypothesis stay on the record.
        </p>
      )}
      <div className="mt-6 grid grid-cols-1 gap-8 sm:grid-cols-[200px_1fr]">
        <StepRail steps={steps.map((s, i) => ({ n: i + 1, title: STEP_TITLES[i], status: s.status }))} />
        <div>
          {step(0, <>
            {/* An open research step never reads as a fault in a locked run. */}
            {!research?.entity && locked && (
              <p className="m-0 mb-3 border-l-[3px] border-gold bg-white px-3 py-2 text-[13px] text-ink" data-testid="ws-research-locked-note">
                Run {locked.run_number} is locked and stands as sealed: research adds facts for the next run and never changes a locked one.
              </p>
            )}
            <AccountResearch institutionId={id} onFactsChanged={refresh} onStatus={setResearch} primary={now === 1} />
          </>)}
          {step(1, <OutsideInWalk institutionId={id} onChanged={refresh} onStatus={setWalk} targets={{ run: runEl, retire: retireEl }}
            hypothesesKey={pov ? pov.hypotheses.map((h) => `${h.created_at}:${h.verdict}`).join(',') : ''}
            primaryFor={now === 2 ? ['w1', 'w2', 'w3', 'w4', 'w5', 'w6'] : now === 5 ? ['w7', 'w8'] : []} />)}
          {step(2, <div ref={setHypEl} />)}
          {step(3, <div ref={setSumEl} />)}
          {step(4, <div ref={setRunEl} />)}
          {step(5, <div>
            <p className="m-0 mb-3 text-[13px] text-ink">It renders from the record as it stands, with its disclosure banners, and prints with each run's record hash.</p>
            <PrimaryLink href={`/accounts/${id}/pov`} primary={now === 6}>Open the point of view</PrimaryLink>
          </div>)}
          {/* Hidden authoring host: the cards render into steps 3, 4 and the detail below. */}
          <PovAuthoring institutionId={id} onStatus={setPov} targets={{ hypothesis: hypEl, summary: sumEl, marker: markerEl }}
            primary={now === 3 ? 'hypothesis' : now === 4 ? 'summary' : null} />
          <details className="mt-6 border border-rule bg-white" data-testid="account-detail">
            <summary className="cursor-pointer list-none px-[18px] py-3 text-[13px] font-semibold tracking-[.02em]">
              Account detail ▸ <span className="font-normal text-ink-45">facts · customer-side roles · the account's evidence · what the industry says carries money · what this account measures · the gap · engagements · reference marker · retire the engagement</span>
            </summary>
            <div className="px-4 pb-4 pt-2">
              <ClassificationSection view={view} />
              <AccountFactsCard n="01" institutionId={id} facts={view.facts} onRecorded={refresh} />
              {/* C3: customer-side roles, each named from a source. */}
              <Card n="01b" title="Customer-side roles">
                <CustomerRoles institutionId={id} />
              </Card>
              {/* L41 + L47: every evidence row of the account, and the acts on it. */}
              <Card n="01c" title="The account's evidence">
                <AccountEvidence institutionId={id} />
              </Card>
              {/* B4 (§14): commit, measure and verify each outcome; the steward's withdrawals. */}
              <Card n="01d" title="Commit, measure and verify">
                <OutcomeSpine institutionId={id} />
              </Card>
              {/* §43: what the company claims moves each outcome; approved entries only, shown only when there are any. */}
              <AccountClaimed institutionId={id} />
              <PackSection pack={view.pack} measuredIds={measuredIds} isTenantSelf={false} />
              <MetricsSection metrics={view.metrics} isTenantSelf={false} />
              <GapSection gap={view.gap} pack={view.pack} />
              <Card n="05" title="Engagements" badge={<Badge tone="neutral">{view.engagements.length}</Badge>}>
                {view.engagements.length === 0
                  ? <p className="m-0 text-[12.5px] text-ink-45">No engagements recorded for this account.</p>
                  : <ul className="m-0 list-none p-0">{view.engagements.map((e) => <li key={e.id} className="border-b border-rule-soft py-1.5 last:border-b-0"><span className="text-[13px] text-ink">{e.name}</span></li>)}</ul>}
              </Card>
              <div ref={setMarkerEl} />
              <div ref={setRetireEl} className="border border-rule bg-white px-4" />
            </div>
          </details>
        </div>
      </div>
    </div>
    </>
  );
}

/** §43: the account's outcomes, each with the offerings its company claims move it. Nothing until something is approved. */
function AccountClaimed({ institutionId }: { institutionId: string }) {
  const [d, setD] = useState<AccountClaimedData | null>(null);
  useEffect(() => { fetchAccountClaimed(institutionId).then(setD); }, [institutionId]);
  if (!d || d.outcomes.length === 0) return null;
  return (
    <div className="print:hidden" data-testid="account-claimed"><Card n="01e" title="Offerings claimed to move the outcomes">
      {d.outcomes.map((o) => (
        <div key={o.outcome_id} data-testid="account-claimed-outcome">
          <p className="m-0 mt-1 text-[12.5px] text-ink-45">{o.metric} · {o.capability}</p>
          <ClaimedOfferings panel={o} company={d.tenant_name} subject="outcome" headingLevel={4} />
        </div>))}
    </Card></div>
  );
}

export function InstitutionPage() {
  const { id } = useParams<{ id: string }>();
  const { actor } = useActor();
  const [result, setResult] = useState<Awaited<ReturnType<typeof fetchInstitutionView>> | null>(null);

  useEffect(() => {
    if (!id || !actor) return;
    let cancelled = false;
    setResult(null);
    fetchInstitutionView(id).then((r) => {
      if (!cancelled) setResult(r);
    });
    return () => {
      cancelled = true;
    };
  }, [id, actor]);

  // Refetch WITHOUT clearing to the loading state — used after a fact is
  // recorded, so the page (and the open add-fact form) stays mounted while
  // the new row arrives. Stable identity: AccountFactsCard's OnMount runs
  // it in an effect keyed on it.
  const refresh = useCallback(() => {
    if (!id || !actor) return;
    fetchInstitutionView(id).then(setResult);
  }, [id, actor]);
  // S5: opening an account sets the focus; another account's page replaces it, and the frame says so once (D2).
  useFrameAccount(!result ? { kind: 'loading' } : result.status === 'ok' ? { kind: 'account', id: result.view.institution.id } : { kind: 'none' });

  if (!actor) {
    return (
      <p className="p-8 text-ink-45">
        Sign in to view this account — the view is scoped to the signed-in person's own
        company, and there is no default to fall back to.
      </p>
    );
  }
  if (!result) return <p className="p-8 text-ink-45">loading</p>;

  if (result.status === 'not_found') {
    return <p className="p-8 text-ink-45">{result.message}</p>;
  }
  if (result.status === 'error') {
    return <p className="p-8 text-critical">{result.message}</p>;
  }

  const { view } = result;
  // UX-1 slice 1: a customer account is worked as the six-step path. The
  // tenant's own account is not an account to work (no walk, no research,
  // no POV), so it keeps the plain record view below.
  if (!view.institution.is_tenant_self) return <Workspace view={view} refresh={refresh} />;
  return <SelfAccount view={view} refresh={refresh} />;
}

function SelfAccount({ view, refresh }: { view: InstitutionView; refresh: () => void }) {
  const runs = useRunsIndex(view.runs.latest_erratum_line);
  const measuredIds = measuredIndustryMeasureIds(view.metrics);

  return (
    <div className="mx-auto max-w-5xl px-[30px] pb-14 pt-6">
      <header className="mb-[22px]">
        <span className="text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45">
          LVRF · Account
        </span>
        <div className="flex flex-wrap items-baseline justify-between gap-3">
          <h1 className="m-0 my-1.5 font-display text-[40px] leading-[.98] tracking-[.012em]">
            {view.institution.name}
          </h1>
          {/* Current state leads, history is secondary: the score is what a
              reader needs, the run count is provenance for it. A bordered
              Badge for both would read as two equal facts — the count is
              downgraded to plain muted text so the eye lands on the score
              first, not on how many attempts produced it. */}
          <div className="flex items-center gap-2.5 pb-1">
            {view.runs.latest_confidence_band ? (
              <Badge tone={CONFIDENCE_TONE[view.runs.latest_confidence_band] ?? 'neutral'}>
                {view.runs.latest_confidence_score !== null ? `${scoreWords(view.runs.latest_confidence_score)} · ` : ''}{view.runs.latest_confidence_band}
              </Badge>
            ) : (
              <Badge tone="neutral">Not yet run</Badge>
            )}
            {/* C3 (Brad's condition): beside a headline from a run that carries a current erratum. */}
            {view.runs.latest_confidence_band && view.runs.latest_erratum_line && (
              <><span className="text-[11px] text-warning" data-testid="headline-erratum">{view.runs.latest_erratum_line}</span>
                <ErratumMeaning kinds={kindsOf(runs, view.institution.id, view.runs.latest_erratum_line)} className="text-[11px] text-ink" /></>
            )}
            <span className="text-[10.5px] text-ink-45">
              {view.runs.count} {view.runs.count === 1 ? 'run' : 'runs'}
            </span>
          </div>
        </div>
        {/* As entered at creation; the CHECK guarantees http(s), so this
            cannot be a javascript: link. */}
        {view.institution.website && (
          <a
            href={view.institution.website}
            target="_blank"
            rel="noopener noreferrer"
            className={'text-[12px] text-ink-45 hover:text-gold-ink ' + FOCUS_RING}
          >
            {view.institution.website}
          </a>
        )}
      </header>

      <ClassificationSection view={view} />
      <AccountFactsCard
        n="01"
        institutionId={view.institution.id}
        facts={view.facts}
        onRecorded={refresh}
      />

      {/* L41: the tenant's own evidence is reachable as an account's is. */}
      <Card n="01c" title="The account's evidence">
        <AccountEvidence institutionId={view.institution.id} />
      </Card>
      {/* B4 (§14): the tenant's own outcomes are committed, measured and verified, and withdrawn, as an account's are. */}
      <Card n="01d" title="Commit, measure and verify">
        <OutcomeSpine institutionId={view.institution.id} />
      </Card>
      {/* Q4c2: the outside-in walk, below the facts (LVRF_PLAN §4c). */}
      {!view.institution.is_tenant_self && (
        <OutsideInWalk institutionId={view.institution.id} onChanged={refresh} />
      )}
      <PackSection
        pack={view.pack}
        measuredIds={measuredIds}
        isTenantSelf={view.institution.is_tenant_self}
      />
      <MetricsSection metrics={view.metrics} isTenantSelf={view.institution.is_tenant_self} />
      <GapSection gap={view.gap} pack={view.pack} />

      {/* S1 (§20 D1; Brad's ruling 2): the chain a hypothesis needs, on the tenant's own account (it has no walk). */}
      {view.institution.is_tenant_self && <TenantChain institutionId={view.institution.id} onChanged={refresh} />}

      <Card n="05" title="Engagements" badge={<Badge tone="neutral">{view.engagements.length}</Badge>}>
        {view.engagements.length === 0 ? (
          <p className="m-0 text-[12.5px] text-ink-45">No engagements recorded for this account.</p>
        ) : (
          <ul className="m-0 list-none p-0">
            {view.engagements.map((e) => (
              <li key={e.id} className="border-b border-rule-soft py-1.5 last:border-b-0">
                <span className="text-[13px] text-ink">{e.name}</span>
                {/* Brad, 6 Nov 2026: the tenant's own account has no walk, so its runs are produced and locked here, by W7's and W8's routes. */}
                {/* S1 (§20 item 2): the hypothesis its runs seal, stated here first (R5-3.1a). */}
                {view.institution.is_tenant_self && <EngagementHypotheses institutionId={view.institution.id} engagementId={e.id} onChanged={refresh} />}
                {view.institution.is_tenant_self && <EngagementRuns engagementId={e.id} onChanged={refresh} />}
              </li>
            ))}
          </ul>
        )}
      </Card>

      {/* O2: hypotheses, the executive summary and the reference-example
          marker; the POV page is the document they feed. */}
      {!view.institution.is_tenant_self && <PovAuthoring institutionId={view.institution.id} />}

      {/* Q4h: account research intake (3.0 item 6). Hidden for the tenant's own
          record, which is not an account to research. */}
      {!view.institution.is_tenant_self && (
        <AccountResearch institutionId={view.institution.id} onFactsChanged={refresh} />
      )}
    </div>
  );
}
