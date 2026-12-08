import { useEffect, useState } from 'react';
import { fetchRuns } from '../api/runsIndex';

/**
 * §42 items 1 and 3 (Brad, 8 Dec 2026): a page that shows a run's erratum line shows its plain sentence beside it.
 * Where the page's own read carries only the line, the kinds come from /api/runs (errata_kinds), by run id, as the
 * account frame takes them (§40, lib/accountFrame.ts). Until it loads, or if it fails, the line shows alone. `key`
 * reads them again when it changes (W7 passes the walk's reload tick).
 */
export function useErrataKinds(key?: unknown): ReadonlyMap<string, string[]> | null {
  const [kinds, setKinds] = useState<ReadonlyMap<string, string[]> | null>(null);
  useEffect(() => {
    let live = true;
    fetchRuns().then((r) => { if (live && r.status === 'ok') setKinds(new Map(r.runs.map((x) => [x.id, x.errata_kinds]))); }, () => {});
    return () => { live = false; };
  }, [key]);
  return kinds;
}
