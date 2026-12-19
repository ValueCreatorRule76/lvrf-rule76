import type { Pool, PoolClient } from 'pg';

/**
 * §46 item 2 — a metric's pack-basis note, as recorded and as corrected.
 *
 * The note was written once, as an `observation` evidence row ("Asserted at pack basis by …"), when the basis was set
 * (metricPackBasis.ts). Since 0052 the metric names that row (`pack_basis_evidence_id`); the three set before it do
 * not, so their first correction names it (D5) and every later one carries the same row. The row is never touched: a
 * correction is a `pack_basis_note_corrections` row, and the current note is the head of that chain, or the recorded
 * note when there is none.
 *
 * `candidates` are the rows a first correction may name when the metric does not (D5, the same test as the guard in
 * hardening.sql section 41): an observation on the metric's account recorded at a pack basis.
 */
export interface BasisNote {
  metric_id: string;
  evidence_id: string | null;
  recorded_note: string | null;
  recorded_on: string | null;
  recorded_by: string | null;
  current: { id: string; note: string; reason: string; corrected_by: string; corrected_on: string } | null;
  earlier: { id: string; note: string; reason: string; corrected_by: string; corrected_on: string }[];
  candidates: { id: string; summary: string; provenance: string; recorded_on: string }[];
}

export async function basisNotes(c: PoolClient | Pool, institutionId: string): Promise<Map<string, BasisNote>> {
  const { rows } = await c.query<BasisNote>(
    `WITH m AS (
       SELECT bm.id, bm.institution_id,
              coalesce(bm.pack_basis_evidence_id,
                       (SELECT x.note_evidence_id FROM pack_basis_note_corrections x
                         WHERE x.business_metric_id = bm.id AND x.corrects_id IS NULL)) AS evidence_id
         FROM business_metrics bm
        WHERE bm.institution_id = $1 AND bm.industry_measure_id IS NOT NULL
          AND bm.deleted_at IS NULL AND bm.superseded_by_id IS NULL
     )
     SELECT m.id AS metric_id, m.evidence_id, e.summary AS recorded_note,
            to_char(e.captured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS recorded_on, ep.full_name AS recorded_by,
            (SELECT json_build_object('id', x.id, 'note', x.note, 'reason', x.reason, 'corrected_by', p.full_name,
                                      'corrected_on', to_char(x.corrected_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'))
               FROM pack_basis_note_corrections x JOIN persons p ON p.id = x.corrected_by_person_id
              WHERE x.business_metric_id = m.id
                AND NOT EXISTS (SELECT 1 FROM pack_basis_note_corrections y WHERE y.corrects_id = x.id)) AS current,
            coalesce((SELECT json_agg(json_build_object('id', x.id, 'note', x.note, 'reason', x.reason, 'corrected_by', p.full_name,
                                      'corrected_on', to_char(x.corrected_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'))
                                      ORDER BY x.corrected_at DESC)
               FROM pack_basis_note_corrections x JOIN persons p ON p.id = x.corrected_by_person_id
              WHERE x.business_metric_id = m.id
                AND EXISTS (SELECT 1 FROM pack_basis_note_corrections y WHERE y.corrects_id = x.id)), '[]'::json) AS earlier,
            CASE WHEN m.evidence_id IS NOT NULL THEN '[]'::json ELSE
              coalesce((SELECT json_agg(json_build_object('id', o.id, 'summary', o.summary, 'provenance', o.provenance,
                                        'recorded_on', to_char(o.captured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ORDER BY o.captured_at)
                 FROM evidence o
                WHERE o.institution_id = m.institution_id AND o.kind = 'observation'
                  AND o.provenance LIKE 'Asserted at pack basis by %'), '[]'::json) END AS candidates
       FROM m
       LEFT JOIN evidence e ON e.id = m.evidence_id
       LEFT JOIN persons ep ON ep.id = e.captured_by_person_id`,
    [institutionId],
  );
  return new Map(rows.map((r) => [r.metric_id, r]));
}
