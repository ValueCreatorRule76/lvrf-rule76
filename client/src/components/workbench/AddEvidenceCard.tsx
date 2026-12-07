import { useFigureClass } from '../FigureClassField';
import { useState } from 'react';
import type { Run } from '../../types/run';
import { Card, Badge } from './Card';
import { GovernedForm, FOCUS_RING } from '../GovernedForm';
import { label, EVIDENCE_KIND } from '../../lib/labels';
import { useEvidenceForm } from '../EvidenceFormInput';
import { useAbout } from '../useAbout';
import { ConfirmFields, type ConfirmField } from '../confirm/ConfirmFields';
import { EVIDENCE_FIELD_LABEL, repeatedPairs, summaryRepeatsQuote, SUMMARY_QUOTE_WARNING, type EvidenceTexts } from '../confirm/repeats';
import { businessMetricName } from '../../types/run';

// The supports options in words (the stored values are unchanged).
const SUPPORTS_LABEL: Record<string, string> = { baseline: 'The baseline', actual: 'The actual', impact_basis: 'The impact basis' };
// W6's confirmation lead (LVRF_PLAN §37, D3 as changed by Brad, 27 Nov 2026; the outcome's short id, Brad's ruling (a),
// 7 Dec 2026: steward safety, every confirmation names the item it acts on).
const SUPPORTS_LEAD: Record<string, string> = { baseline: 'the baseline', actual: 'the actual', impact_basis: 'the basis for the impact' };
// §37 (Brad, 27 Nov 2026): under a chosen class's two lines, in W6's confirmation.
export const CLASS_FIXED_NOTE = 'The class is fixed once recorded.';

const KIND_OPTIONS = [
  'assessment_result',
  'system_export',
  'artifact',
  'observation',
  'attestation',
  'public_filing',
  'vendor_publication',
] as const;

// Only these three are understood by walkSpine.ts and confidenceModel.ts —
// same restriction server/routes/outcomeEvidence.ts enforces, matched here
// so a caller cannot even select a fourth.
const SUPPORTS_OPTIONS = ['baseline', 'actual', 'impact_basis'] as const;

// Q10, folded into P1 (P1-D3): the asserted confidence is no longer asked for or sent.

const LABEL_CLASS = 'mb-1 block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45';
const INPUT_CLASS =
  'w-full border border-rule bg-white px-2.5 py-1.5 text-[13px] text-ink ' + FOCUS_RING;

interface AddEvidenceResponse {
  evidence_id: string;
  outcome_id: string;
  supports: string;
}

// A tri-state select, not a checkbox: 'ai_sourced' and
// 'simulated' both carry meaning, and a checkbox defaults to unchecked
// without the visitor ever choosing false. This type's '' state is what
// keeps that choice unmade until someone makes it.
type YesNo = '' | 'true' | 'false';

/**
 * Q4c2: bound to an outcome directly (`outcomeId`) as well as through a run
 * (`run`), so the outside-in walk can attach evidence BEFORE the first run —
 * then one run is produced and locked with its evidence. The run page's use
 * is unchanged.
 */
export function AddEvidenceCard({
  run,
  outcomeId: outcomeIdProp,
  n = '01A',
  onRecorded,
  primary = false,
  ownCompany = false,
  metricName,
}: {
  run?: Run;
  outcomeId?: string;
  n?: string;
  onRecorded?: () => void;
  /** UX-1: the open step's next action (see GovernedForm's primary). */
  primary?: boolean;
  /**
   * S7a (§33 D2): whether the account is your own company's; the figure's class is offered only elsewhere. W6 is never on
   * your own company's page; the run page does not know, and the route refuses a class there in words.
   */
  ownCompany?: boolean;
  /** §37: the outcome's metric, for the confirmation's lead (W6 passes it; the run page's card reads it from the run). */
  metricName?: string;
}) {
  const outcomeId = outcomeIdProp ?? run?.payload.valueOutcomeId;

  const [provenance, setProvenance] = useState('');
  const [kind, setKind] = useState('');
  const [sourceReference, setSourceReference] = useState('');
  const [summary, setSummary] = useState('');
  const [supports, setSupports] = useState('');
  const [aiSourced, setAiSourced] = useState<YesNo>('');
  const [researchQuery, setResearchQuery] = useState('');
  const [researchTool, setResearchTool] = useState('');
  const [simulated, setSimulated] = useState<YesNo>('');
  // P1: called before any early return (a hook runs on every render).
  const evidenceForm = useEvidenceForm({ allowed: ['quote', 'locator', 'statement'], kind, sourceReference });
  const about = useAbout(run?.institution_id ?? undefined);
  const fc = useFigureClass(kind, ownCompany);

  if (!outcomeId) {
    // Same pattern EvidenceCard.tsx already uses for a run walked before
    // evidence was captured into the payload: degrade honestly rather than
    // assume a field a historical run's payload never had. Seven of eight
    // production runs predate valueOutcomeId — see client/src/types/run.ts.
    return (
      <Card
        n={n}
        title="Add evidence"
        badge={<Badge tone="neutral">Unavailable on this run</Badge>}
      >
        <p className="m-0 text-[12.5px] text-ink-70">
          This run predates the link to its outcome, so evidence cannot be added through it. Add
          it on the account page.
        </p>
      </Card>
    );
  }

  // S4 (§23) on W6 (§37): every field as it will be sent, for the confirmation and for the repeated-value rule.
  const fb = evidenceForm.body() as { evidence_form?: string; quote_text?: string; how_read?: string; locator?: { document: string; value: number; scale: string; table?: string; row?: string; column?: string } };
  const texts: EvidenceTexts = { summary: summary.trim(), provenance: provenance.trim(), source_reference: sourceReference.trim(), quote_text: fb.quote_text, how_read: fb.how_read };
  const metric = metricName ?? (run ? businessMetricName(run.payload.businessMetric) : undefined);
  const provenanceValid = provenance.trim().length >= 12;
  const aiFieldsValid =
    aiSourced !== 'true' || (researchQuery.trim() !== '' && researchTool.trim() !== '');

  // No field defaults to a plausible value: every select below starts on
  // the disabled '— choose —' option, and canSubmit stays false until each
  // one has been explicitly set — including the three yes/no fields, which
  // a checkbox would have silently resolved to false on page load.
  const canSubmit =
    provenanceValid &&
    kind !== '' &&
    summary.trim() !== '' &&
    supports !== '' &&
    aiSourced !== '' &&
    simulated !== '' &&
    aiFieldsValid &&
    about.unmet.length === 0 &&
    fc.unmet.length === 0 &&
    evidenceForm.unmet.length === 0 &&
    repeatedPairs(texts).length === 0;
  // Every reason the submit waits, in words (Q4l: a silent failure is a bug).
  const unmet = [
    ...(!provenanceValid ? ['state where it came from, in at least 12 characters'] : []),
    ...(kind === '' ? ['choose the kind'] : []),
    ...evidenceForm.unmet,
    ...about.unmet,
    ...fc.unmet,
    ...(summary.trim() === '' ? ['write the summary'] : []),
    ...(supports === '' ? ['choose what it supports'] : []),
    ...(aiSourced === '' ? ['say whether it was AI-sourced'] : []),
    ...(aiSourced === 'true' && !aiFieldsValid ? ['name the research query and tool'] : []),
    ...(simulated === '' ? ['say whether it is simulated'] : []),
    ...repeatedPairs(texts),
  ];
  const loc = fb.locator;
  const confirmFields: ConfirmField[] = [
    { label: 'Kind', value: kind === '' ? '' : label(EVIDENCE_KIND, kind) },
    { label: EVIDENCE_FIELD_LABEL.summary, value: summary },
    { label: EVIDENCE_FIELD_LABEL.provenance, value: provenance },
    { label: 'Citation, export ID or URL', value: sourceReference.trim() !== '' ? sourceReference : '' },
    { label: 'What it is about', value: about.describe() },
    ...(fc.confirm ? [{ ...fc.confirm, note: CLASS_FIXED_NOTE }] : []),
    { label: 'What it rests on', value: fb.evidence_form === 'quote' ? 'A quote' : fb.evidence_form === 'locator' ? 'A located cell' : fb.evidence_form === 'statement' ? "A person's statement" : '' },
    ...(fb.evidence_form === 'quote' ? [{ label: EVIDENCE_FIELD_LABEL.quote_text, value: fb.quote_text }] : []),
    ...(loc ? [{ label: 'Document', value: loc.document }, { label: 'Value', value: String(loc.value) }, { label: 'Scale', value: loc.scale },
      ...(loc.table ? [{ label: 'Table', value: loc.table }] : []), ...(loc.row ? [{ label: 'Row', value: loc.row }] : []), ...(loc.column ? [{ label: 'Column', value: loc.column }] : [])] : []),
    ...(fb.evidence_form === 'quote' || fb.evidence_form === 'locator' ? [{ label: EVIDENCE_FIELD_LABEL.how_read, value: fb.how_read }] : []),
    { label: 'Supports', value: supports === '' ? '' : label(SUPPORTS_LABEL, supports) },
    { label: 'AI-sourced', value: aiSourced === '' ? '' : aiSourced === 'true' ? 'Yes' : 'No' },
    ...(aiSourced === 'true' ? [{ label: 'Research query', value: researchQuery }, { label: 'Research tool', value: researchTool }] : []),
    { label: 'Simulated', value: simulated === '' ? '' : simulated === 'true' ? 'Yes' : 'No' },
  ];
  const warnings = summaryRepeatsQuote(texts) ? [SUMMARY_QUOTE_WARNING] : [];

  return (
    <Card n={n} title="Add evidence">
      <GovernedForm<AddEvidenceResponse>
        primary={primary}
        onSuccess={() => onRecorded?.()}
        path={`/api/value-outcomes/${outcomeId}/evidence`}
        canSubmit={canSubmit}
        unmet={unmet}
        confirm={<ConfirmFields
          lead={<>Record this evidence on {metric ?? 'this outcome'} (outcome {outcomeId.slice(0, 8)}). It supports <strong>{SUPPORTS_LEAD[supports] ?? 'what you chose'}</strong>, and is recorded <strong>unverified</strong>; a person verifies it by opening the source.</>}
          fields={confirmFields} warnings={warnings} />}
        buildBody={() => ({
          kind,
          summary,
          provenance,
          supports,
          ...evidenceForm.body(),
          ...fc.body(),
          ...(sourceReference.trim() !== '' ? { source_reference: sourceReference } : {}),
          about: about.body(),
          ai_sourced: aiSourced === 'true',
          simulated: simulated === 'true',
          ...(aiSourced === 'true'
            ? { research_query: researchQuery, research_tool: researchTool }
            : {}),
        })}
        renderSuccess={() => (
          <p className="m-0">
            Evidence recorded. This ledger is a snapshot taken when this run was produced and
            will not change. Produce a new run to see this evidence scored.
          </p>
        )}
        provenance={
          <>
            <label className="mb-3 block">
              <span className={LABEL_CLASS}>{EVIDENCE_FIELD_LABEL.provenance}</span>
              <textarea
                required
                minLength={12}
                rows={3}
                value={provenance}
                onChange={(e) => setProvenance(e.target.value)}
                className={INPUT_CLASS}
              />
            </label>

            <label className="mb-3 block">
              <span className={LABEL_CLASS}>Kind</span>
              <select
                required
                value={kind}
                onChange={(e) => setKind(e.target.value)}
                className={INPUT_CLASS}
              >
                <option value="" disabled>
                  — choose —
                </option>
                {KIND_OPTIONS.map((k) => (
                  <option key={k} value={k}>
                    {label(EVIDENCE_KIND, k)}
                  </option>
                ))}
              </select>
              {/* R1, refined (Brad, 12 Oct 2026; LVRF_PLAN §3). */}
              <span className="mt-1 block text-[11px] text-ink-45" data-testid="kind-help">
                A company's formal annual disclosure report — a 10-K, annual report, or CR, sustainability or ESG
                report — is <strong>Public filing</strong>. Looser company material — a press release, web page, blog
                post, job posting or marketing — is <strong>Observation</strong>.
              </span>
            </label>

            <label className="block">
              <span className={LABEL_CLASS}>Citation, export ID or URL</span>
              <input
                type="text"
                value={sourceReference}
                onChange={(e) => setSourceReference(e.target.value)}
                className={INPUT_CLASS}
              />
            </label>
            {/* P1: what the evidence rests on — a quote, a locator, or a person's statement. */}
            {fc.fields}
            {evidenceForm.fields}
          </>
        }
        fields={
          <>
            <label className="mb-3 block">
              <span className={LABEL_CLASS}>{EVIDENCE_FIELD_LABEL.summary}</span>
              <textarea
                required
                rows={2}
                value={summary}
                onChange={(e) => setSummary(e.target.value)}
                className={INPUT_CLASS}
              />
            </label>

            <label className="mb-3 block">
              <span className={LABEL_CLASS}>Supports</span>
              <select
                required
                value={supports}
                onChange={(e) => setSupports(e.target.value)}
                className={INPUT_CLASS}
              >
                <option value="" disabled>
                  — choose —
                </option>
                {SUPPORTS_OPTIONS.map((s) => (
                  <option key={s} value={s}>
                    {label(SUPPORTS_LABEL, s)}
                  </option>
                ))}
              </select>
            </label>


            {/* L41: recorded unverified, always; a person verifies it by opening the source, on the account page. */}
            <p className="mb-3 text-[11px] text-ink-45" data-testid="recorded-unverified">
              Recorded unverified. A person verifies it by opening the source, on the account&apos;s evidence.
            </p>
            {about.fields}

            <label className="mb-3 block">
              <span className={LABEL_CLASS}>AI-sourced</span>
              <select
                required
                value={aiSourced}
                onChange={(e) => setAiSourced(e.target.value as YesNo)}
                className={INPUT_CLASS}
              >
                <option value="" disabled>
                  — choose —
                </option>
                <option value="true">Yes</option>
                <option value="false">No</option>
              </select>
            </label>

            {aiSourced === 'true' && (
              <>
                <label className="mb-3 block">
                  <span className={LABEL_CLASS}>Research query (required — AI-sourced)</span>
                  <input
                    type="text"
                    required
                    value={researchQuery}
                    onChange={(e) => setResearchQuery(e.target.value)}
                    className={INPUT_CLASS}
                  />
                </label>
                <label className="mb-3 block">
                  <span className={LABEL_CLASS}>Research tool (required — AI-sourced)</span>
                  <input
                    type="text"
                    required
                    value={researchTool}
                    onChange={(e) => setResearchTool(e.target.value)}
                    className={INPUT_CLASS}
                  />
                </label>
              </>
            )}

            <label className="block">
              <span className={LABEL_CLASS}>Simulated</span>
              <select
                required
                value={simulated}
                onChange={(e) => setSimulated(e.target.value as YesNo)}
                className={INPUT_CLASS}
              >
                <option value="" disabled>
                  — choose —
                </option>
                <option value="true">Yes</option>
                <option value="false">No</option>
              </select>
            </label>
          </>
        }
      />
    </Card>
  );
}
