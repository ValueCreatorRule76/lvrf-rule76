import { useEffect, useState } from 'react';
import { fetchGaps } from '../api/gaps';

/** §40 item 10 (D3): how many asks show under a score; the rest are counted, "and N more". */
export const TOP_ASKS = 2;

export type AsksRead = { status: 'ok'; asks: string[] } | { status: 'error' } | null;

/** The open asks of these outcomes, in the gap register's order (outcome by outcome, as listed), by its own route. */
export async function readAsks(outcomeIds: readonly string[]): Promise<Exclude<AsksRead, null>> {
  const gs = await Promise.all(outcomeIds.map((id) => fetchGaps(id)));
  if (gs.some((g) => g.status !== 'ok')) return { status: 'error' };
  return { status: 'ok', asks: gs.flatMap((g) => (g.status === 'ok' ? g.gaps.map((x) => x.requirement) : [])) };
}

/** The asks of one outcome, read again when `key` changes (a string or number: what changed, not an object). */
export function useAsks(outcomeId: string | null, key: string | number | null): AsksRead {
  const [read, setRead] = useState<AsksRead>(null);
  useEffect(() => {
    if (!outcomeId) { setRead(null); return; }
    let live = true;
    readAsks([outcomeId]).then((r) => { if (live) setRead(r); }, () => { if (live) setRead({ status: 'error' }); });
    return () => { live = false; };
  }, [outcomeId, key]);
  return read;
}
