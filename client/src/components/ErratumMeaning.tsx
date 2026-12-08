import { erratumMeanings } from '../lib/erratumMeaning';

/** §40 item 8: the plain meaning of a run's current errata, beside the platform's line (never replacing it). */
export function ErratumMeaning({ kinds, className = 'block text-[11px] text-ink' }: { kinds: readonly string[] | undefined; className?: string }) {
  const lines = erratumMeanings(kinds ?? []);
  if (lines.length === 0) return null;
  return <span className={className} data-testid="erratum-meaning">{lines.join(' ')}</span>;
}
