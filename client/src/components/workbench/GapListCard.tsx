import { useEffect, useState } from 'react';
import { businessMetricName, type Run } from '../../types/run';
import { Card, Badge } from './Card';
import { fetchGaps, type AskType, type FetchGapsResult, type GapEntry } from '../../api/gaps';
import { FOCUS_RING } from '../GovernedForm';
import { KeepDates } from '../print/KeepDates';

/**
 * A SHOPPING LIST, not a brief. Every word on this card comes from the
 * /gaps response (requirement, earns, refusal_message, persons_on_record) or
 * is fixed template text (the three headings below, the empty-state line,
 * the today's-list caveat, the unavailable-run notice). NOTHING IS
 * GENERATED: no model call, no inference, no rephrasing of a requirement, no
 * estimate of effort or cost. If a word appears here that gapRegister.ts did
 * not compute and this file did not hard-code, that is a defect.
 */

const ASK_TYPE_ORDER: AskType[] = ['definition', 'document', 'person'];

const ASK_TYPE_VERB: Record<AskType, string> = {
  definition: 'Agree',
  document: 'Obtain',
  person: 'Confirm',
};

const ASK_TYPE_SUBHEAD: Record<AskType, string> = {
  definition: 'what a measure means, before anything is gathered',
  document: 'a thing someone produces',
  person: 'someone accepts accountability for a figure',
};

const TODAYS_LIST_CAVEAT =
  "This is today's register, computed from the outcome as it stands now — not from what this run " +
  'sealed. On a locked run the confidence score above is a photograph; this list is not.';

export function GapListCard({ run }: { run: Run }) {
  const outcomeId = run.payload.valueOutcomeId;

  if (!outcomeId) {
    // Same pattern as AddEvidenceCard.tsx: degrade honestly rather than
    // assume a field a historical run's payload never had.
    return (
      <Card
        title="Gap register"
        badge={<Badge tone="neutral">Unavailable on this run</Badge>}
      >
        <p className="m-0 text-[12.5px] text-ink-70">
          This run predates the link to its outcome, so the gap register cannot be computed for it.
        </p>
      </Card>
    );
  }

  return <KeepDates><GapListBody run={run} outcomeId={outcomeId} /></KeepDates>;
}

function GapListBody({ run, outcomeId }: { run: Run; outcomeId: string }) {
  const [result, setResult] = useState<FetchGapsResult | null>(null);

  useEffect(() => {
    let cancelled = false;
    setResult(null);
    fetchGaps(outcomeId).then((r) => {
      if (!cancelled) setResult(r);
    });
    return () => {
      cancelled = true;
    };
  }, [outcomeId]);

  if (!result) {
    return (
      <Card title="Gap register">
        <p className="m-0 text-[12.5px] text-ink-45">loading</p>
      </Card>
    );
  }

  if (result.status === 'error') {
    return (
      <Card title="Gap register">
        {/* In words: never the server's message or an id (UX-1 standard 6). */}
        <p className="m-0 text-[12.5px] text-ink-70" data-testid="gaps-unavailable">Couldn&apos;t load the gap register for this outcome.</p>
      </Card>
    );
  }

  return <KeepDates><GapList run={run} gaps={result.gaps} /></KeepDates>;
}

// On screen this list sits beside the metric, the score, the refusal
// banner, the spine — an email gets none of that. Composed entirely from
// run.payload and the gap entries already in hand: no new fetch, no new
// number. Where a line's value is not available, the line is omitted rather
// than estimated — see confidence/findings below.
function buildPlainTextHeader(run: Run, gaps: GapEntry[]): string[] {
  const { score, band } = run.payload.confidence;
  // F4 only fires when computed confidence is LOW (findingsModel.ts) — its
  // own sentence, not a paraphrase, so "not defensible to a finance
  // function" is never softened into marketing copy.
  const f4 = run.payload.findings.find((f) => f.code === 'F4');

  const lines: string[] = [];
  lines.push(`Value record for ${run.payload.engagement} — ${businessMetricName(run.payload.businessMetric)}.`);
  lines.push(`Computed confidence: ${score} / 100 · ${band.charAt(0).toUpperCase() + band.slice(1)}.`);
  if (f4) lines.push(f4.message);

  if (gaps.length > 0) {
    // Each factor's earns is independent of the others (confidenceModel.ts
    // sums per-factor weight-earned directly into the score), so the sum
    // below is exact arithmetic on data already in the response, not a
    // projection.
    const totalEarns = Math.round(gaps.reduce((sum, g) => sum + g.earns, 0) * 10) / 10;
    lines.push('');
    lines.push(
      `Closing the ${gaps.length} item${gaps.length === 1 ? '' : 's'} below raises computed confidence by ${totalEarns}, out of 100.`,
    );
    lines.push('Once closed, the outcome can be verified and the record shared with the customer.');
  }

  return lines;
}

function buildPlainText(run: Run, gaps: GapEntry[]): string {
  const lines: string[] = buildPlainTextHeader(run, gaps);
  lines.push('');
  lines.push(TODAYS_LIST_CAVEAT);
  lines.push('');

  if (gaps.length === 0) {
    lines.push('Every factor is fully earned. Nothing is outstanding.');
    return lines.join('\n');
  }

  for (const askType of ASK_TYPE_ORDER) {
    const items = gaps.filter((g) => g.ask_type === askType);
    if (items.length === 0) continue;

    lines.push(`${ASK_TYPE_VERB[askType].toUpperCase()} — ${ASK_TYPE_SUBHEAD[askType]}`);
    for (const g of items) {
      lines.push(`  ${g.requirement} (+${g.earns} of ${g.weight})`);
      if (g.state === 'refused' && g.refusal_message) {
        lines.push(`    Already refused: ${g.refusal_message}`);
      }
      if (g.ask_type === 'person') {
        lines.push(
          g.persons_on_record && g.persons_on_record.length > 0
            ? `    On record: ${g.persons_on_record.map((p) => p.full_name).join(', ')}`
            : '    Nobody from the account is on record yet.',
        );
      }
    }
    lines.push('');
  }

  return lines.join('\n').trimEnd();
}

function CopyAsTextButton({ text }: { text: string }) {
  const [status, setStatus] = useState<'idle' | 'copied' | 'failed'>('idle');

  const onClick = () => {
    navigator.clipboard.writeText(text).then(
      () => setStatus('copied'),
      () => setStatus('failed'),
    );
  };

  return (
    <div className="flex items-center gap-2">
      {status === 'copied' && <span className="text-[10px] text-ink-45">Copied</span>}
      {status === 'failed' && <span className="text-[10px] text-critical">Copy failed</span>}
      <button
        type="button"
        onClick={onClick}
        className={
          'border border-silver px-2 py-1 text-[9.5px] font-semibold uppercase tracking-[.1em] text-ink-45 ' +
          'hover:border-ink hover:text-ink ' +
          FOCUS_RING
        }
      >
        Copy as text
      </button>
    </div>
  );
}

function GapList({ run, gaps }: { run: Run; gaps: GapEntry[] }) {
  return (
    <KeepDates>
    <Card title="Gap register" badge={<CopyAsTextButton text={buildPlainText(run, gaps)} />}>
      <p className="m-0 mb-3.5 text-[11.5px] text-ink-45">{TODAYS_LIST_CAVEAT}</p>

      {gaps.length === 0 ? (
        <p className="m-0 text-[12.5px] text-ink-70">
          Every factor is fully earned. Nothing is outstanding.
        </p>
      ) : (
        ASK_TYPE_ORDER.map((askType) => {
          const items = gaps.filter((g) => g.ask_type === askType);
          if (items.length === 0) return null;

          return (
            <section key={askType} className="mb-4 last:mb-0">
              <h4 className="m-0 mb-2 text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45">
                {ASK_TYPE_VERB[askType]} <span className="normal-case">— {ASK_TYPE_SUBHEAD[askType]}</span>
              </h4>
              <ul className="m-0 flex list-none flex-col gap-3 p-0">
                {items.map((g, i) => (
                  <li key={`${g.factor}-${i}`} className="border-l-[3px] border-rule pl-3">
                    <p className="m-0 text-[12.5px] text-ink">
                      {g.requirement}{' '}
                      <span className="whitespace-nowrap text-[11px] text-ink-45">
                        (+{g.earns} of {g.weight})
                      </span>
                    </p>
                    {g.state === 'refused' && g.refusal_message && (
                      <p className="m-0 mt-1 text-[11.5px] text-ink-45">
                        Already refused: “{g.refusal_message}”
                      </p>
                    )}
                    {g.ask_type === 'person' && (
                      <p className="m-0 mt-1 text-[11.5px] text-ink-45">
                        {g.persons_on_record && g.persons_on_record.length > 0
                          ? `On record: ${g.persons_on_record.map((p) => p.full_name).join(', ')}`
                          : 'Nobody from the account is on record yet.'}
                      </p>
                    )}
                  </li>
                ))}
              </ul>
            </section>
          );
        })
      )}
    </Card>
    </KeepDates>
  );
}
