// Shape of GET /api/runs — one row per value_run, snake_case, exactly the
// columns that route selects. Not the same shape as Run (GET /api/runs/:id,
// SELECT *, payload included) — this is the join-projected list row.

export interface RunListItem {
  id: string;
  /** null only if the owning institution has since been retired — the run itself still shows. */
  institution_id: string | null;
  institution_name: string | null;
  /** L26: the run's engagement has been retired or superseded; the account still shows. */
  engagement_retired: boolean;
  run_number: number;
  terminal_value_stage: string;
  confidence_score: string;
  confidence_band: string;
  institutional_health: string | null;
  health_band: string | null;
  health_coverage_pct: number | null;
  source_fixture: string | null;
  locked_at: string | null;
  walked_at: string;
  /** C3: the run's mark, and its current errata in one line. */
  system_exercise: { reason: string; marked_by: string; marked_on: string } | null;
  erratum_line: string | null;
  /** §40 item 8: the kinds of the run's current errata (empty when none), for their plain meanings. */
  errata_kinds: string[];
  /** C3b: the run's unsourced-figure erratum line, beneath its sealed provenance label. */
  unsourced_line?: string | null;
}
