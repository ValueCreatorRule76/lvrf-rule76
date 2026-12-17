import type { ClaimedPanel } from '../api/catalog';
import { sourceWords } from '../api/catalog';
import { KeepDates } from './print/KeepDates';

/**
 * §43 (LVRF_PLAN §43.4; adjustment 1 and Brad's ruling of 9 Dec 2026) — the offerings a company claims move an outcome
 * or a measure. Only ratified (or active) entries and approved claims reach it; drafts never do. Every entry is
 * labelled "{company}'s claim, not a result", with who approved it and when, its source in plain words, and never a
 * figure (D5). On the value case it is on screen only: never printed, never sealed (D4).
 *
 * Renders nothing when there is nothing approved to show.
 */
const FAMILY: Record<string, string> = {
  platform: 'Platform', assessment: 'Assessment', practice: 'Practice', coaching: 'Coaching',
  instructor_led: 'Instructor-led', program: 'Program', content: 'Content', enabler: 'Enabler',
};
const day = (t: string | null) => (t ? t.slice(0, 10) : 'an unrecorded date');

export function ClaimedOfferings({ panel, company, subject, headingLevel = 3 }: {
  panel: ClaimedPanel | null | undefined; company: string; subject: 'outcome' | 'measure'; headingLevel?: 2 | 3 | 4;
}) {
  if (!panel || (panel.claims.length === 0 && panel.offerings.length === 0)) return null;
  const H = `h${headingLevel}` as 'h2' | 'h3' | 'h4';
  const label = `${company}'s claim, not a result`;
  return (
    <KeepDates>
    <section className="mt-4 border-l-2 border-gold bg-white px-3 py-2.5 [overflow-wrap:anywhere] print:hidden" data-testid="claimed-offerings" data-subject={subject}>
      <H className="m-0 font-display text-[15px] tracking-[.05em] text-ink" data-testid="claimed-heading">{company} offerings claimed to move this {subject}</H>
      {panel.claims.length > 0 && (
        <ul className="m-0 mt-2 list-none p-0">
          {panel.claims.map((c) => (
            <li key={c.id} className="border-b border-rule-soft py-2 last:border-b-0" data-testid="claimed-claim">
              <span className="block text-[9.5px] font-semibold uppercase tracking-[.13em] text-gold-ink" data-testid="claimed-label">{label}</span>
              <p className="m-0 mt-0.5 text-[13px] text-ink"><strong>{c.capability}</strong> moves <strong>{c.measure}</strong>: {c.claim}</p>
              {c.citation && <p className="m-0 mt-0.5 text-[11.5px] text-ink-45" data-testid="claimed-citation">Source: {c.citation}</p>}
              <p className="m-0 mt-0.5 text-[11.5px] text-ink-45" data-testid="claimed-approval">Approved by {c.approved_by ?? 'an unrecorded person'} on {day(c.approved_at)}</p>
            </li>))}
        </ul>)}
      {panel.offerings.length > 0 && (
        <ul className="m-0 mt-2 list-none p-0">
          {panel.offerings.map((o) => (
            <li key={o.id} className="border-b border-rule-soft py-2 last:border-b-0" data-testid="claimed-offering" data-key={o.offering_key}>
              <span className="block text-[9.5px] font-semibold uppercase tracking-[.13em] text-gold-ink" data-testid="claimed-label">{label}</span>
              <p className="m-0 mt-0.5 text-[13px] text-ink"><strong>{o.name}</strong> <span className="text-ink-45">· {FAMILY[o.family] ?? 'Offering'}</span></p>
              {((o.via_capabilities?.length ?? 0) > 0 || (o.via_levers?.length ?? 0) > 0) && (
                <p className="m-0 mt-0.5 text-[11.5px] text-ink-45">
                  {[...(o.via_capabilities ?? []).map((c) => `through the capability ${c}`), ...(o.via_levers ?? []).map((l) => `through the lever ${l}`)].join('; ')}
                </p>)}
              {o.sources.map((s, i) => (
                <p key={i} className="m-0 mt-0.5 text-[11.5px] text-ink-45" data-testid="claimed-citation">
                  Source: {sourceWords(s, company)}{s.url ? <> · <a href={s.url} className="text-gold-ink underline" target="_blank" rel="noreferrer">{s.url}</a></> : null}
                </p>))}
              <p className="m-0 mt-0.5 text-[11.5px] text-ink-45" data-testid="claimed-approval">Approved by {o.ratified_by ?? 'an unrecorded person'} on {day(o.ratified_at)}</p>
            </li>))}
        </ul>)}
    </section>
    </KeepDates>
  );
}
