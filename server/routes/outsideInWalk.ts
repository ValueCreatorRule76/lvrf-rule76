import { Router } from 'express';
import type { Pool } from 'pg';
import { isUuid } from './params.js';
import { isOtherTenant } from '../lib/tenantScope.js';
import { respondServerError } from '../lib/serverError.js';
import { basisNotes } from '../lib/basisNote.js';

/**
 * Q4c2 — GET /api/institutions/:institutionId/walk: everything the account
 * page's outside-in walk card needs to show which step is done, which is
 * next, and what each waits for (LVRF_PLAN §4c). A READ; it writes nothing.
 * Every step the card offers is an existing write route, under the session
 * — no new actor path.
 *
 * A separate read, not more fields on /view: /view is the account
 * manager's read and stays byte-identical (as Q4c1 kept the pack GET).
 *
 * Tenant-checked like /view: another tenant's account reads as not found,
 * and the mismatch is logged.
 */
export function outsideInWalkRouter(pool: Pool): Router {
  const router = Router();

  router.get('/:institutionId/walk', async (req, res) => {
    const institutionId = req.params.institutionId;
    if (!isUuid(institutionId)) {
      res.status(400).json({ message: `invalid institution id: ${institutionId}` });
      return;
    }
    try {
      const { rows: [inst] } = await pool.query<{
        id: string; tenant_id: string; name: string; industry_id: string | null; industry_slug: string | null; industry_name: string | null;
      }>(
        `SELECT i.id, i.tenant_id, i.name, i.industry_id, ind.slug AS industry_slug, ind.name AS industry_name
           FROM institutions i LEFT JOIN industries ind ON ind.id = i.industry_id
          WHERE i.id = $1 AND i.deleted_at IS NULL AND i.superseded_by_id IS NULL`,
        [institutionId],
      );
      if (!inst || isOtherTenant(req, inst.tenant_id, { table: 'institutions', id: institutionId })) {
        res.status(404).json({ message: `institution ${institutionId} not found` });
        return;
      }

      // The account's own people (customer-side): the analyst of record is one.
      const { rows: persons } = await pool.query(
        `SELECT id, full_name, email, title FROM persons
          WHERE institution_id = $1 AND NOT simulated AND deleted_at IS NULL AND superseded_by_id IS NULL
          ORDER BY created_at, id`,
        [institutionId],
      );
      // The tenant's offering catalog, current entries.
      const { rows: offerings } = await pool.query(
        `SELECT offering_key, name, family FROM offerings
          WHERE tenant_id = $1 AND deleted_at IS NULL AND superseded_by_id IS NULL
            AND NOT (supersedes_id IS NOT NULL AND status IN ('draft', 'proposed'))
          ORDER BY name, offering_key`,
        [inst.tenant_id],
      );
      // The pack of the account's industry, with what the claim step shows:
      // definition, unit and CONFOUNDERS.
      const { rows: pack } = inst.industry_id
        ? await pool.query(
          `SELECT id, name, unit, direction, definition, confounders, addressable FROM industry_measures
            WHERE industry_id = $1 AND deleted_at IS NULL AND superseded_by_id IS NULL
            ORDER BY addressable DESC, name`,
          [inst.industry_id],
        )
        : { rows: [] };
      const { rows: capabilities } = await pool.query(
        `SELECT c.id, c.name, c.created_at,
                coalesce(json_agg(json_build_object(
                  'industry_measure_id', cim.industry_measure_id, 'measure_name', m.name,
                  'claim', cim.claim, 'claimed_at', cim.claimed_at, 'claimed_by', p.full_name)
                  ORDER BY cim.claimed_at) FILTER (WHERE cim.id IS NOT NULL), '[]') AS claims
           FROM capabilities c
           LEFT JOIN capability_industry_measures cim ON cim.capability_id = c.id
           LEFT JOIN industry_measures m ON m.id = cim.industry_measure_id
           LEFT JOIN persons p ON p.id = cim.claimed_by_person_id
          WHERE c.institution_id = $1 AND c.deleted_at IS NULL AND c.superseded_by_id IS NULL
          GROUP BY c.id ORDER BY c.created_at, c.id`,
        [institutionId],
      );
      const { rows: engagements } = await pool.query(
        `SELECT e.id, e.name, e.status, (e.deleted_at IS NOT NULL) AS retired,
                coalesce((SELECT json_agg(json_build_object(
                    -- Dates as UTC calendar dates: json_build_object would render the
                    -- timestamptz in the session time zone, and a 30 Sep midnight UTC
                    -- baseline would read as 29 Sep.
                    'id', vo.id, 'baseline_value', vo.baseline_value,
                    'baseline_measured_at', to_char(vo.baseline_measured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                    'target_value', vo.target_value, 'realization', vo.realization, 'confidence', vo.confidence,
                    'capability_name', c.name,
                    'metric', json_build_object('id', bm.id, 'name', bm.name, 'unit', bm.unit, 'direction', bm.direction,
                                                'source_system', bm.source_system, 'industry_measure_id', bm.industry_measure_id),
                    -- C2c: how many locked runs sealed this outcome, for the correction's confirmation.
                    'sealed_run_count', (SELECT count(*) FROM value_runs r WHERE r.locked_at IS NOT NULL AND r.deleted_at IS NULL AND r.payload->>'valueOutcomeId' = vo.id::text),
                    -- S1 (§20, R5-3.1a; Brad's ruling 1, 15 Nov 2026): the outcome's current hypotheses (not withdrawn, not
                    -- superseded), the same reading produce-run refuses on, so W7 waits for one instead of offering a 409.
                    'current_hypotheses', (SELECT count(*) FROM value_hypotheses h WHERE h.value_outcome_id = vo.id AND h.deleted_at IS NULL AND h.superseded_by_id IS NULL),
                    -- C3b: a steward's finding that a figure has no source on record, shown beside the figure.
                    'figure_findings', (SELECT coalesce(json_agg(json_build_object('field', f.field, 'value', trim_scale(f.value)::text, 'finding_text', f.finding_text,
                                          'recorded_by', fp.full_name, 'recorded_on', to_char(f.recorded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ORDER BY f.field), '[]')
                                         FROM figure_findings f JOIN persons fp ON fp.id = f.recorded_by_person_id WHERE f.value_outcome_id = vo.id),
                    'evidence', coalesce((SELECT json_agg(json_build_object('id', ev.id, 'kind', ev.kind, 'supports', voe.supports,
                                                                            'corrects_supports', voe.corrects_supports, 'correction_reason', voe.correction_reason,
                                                                            'summary', ev.summary, 'basis', lvrf_evidence_basis(ev), 'basis_reason', lvrf_evidence_basis_reason(ev),
                                                                            -- C3: the row's system-exercise mark.
                                                                            'system_exercise', lvrf_system_exercise_mark('evidence', ev.id),
                                                                            -- Q4k: the citation state, for "Open the citation…"
                                                                            'ai_sourced', ev.ai_sourced, 'source_verified', ev.source_verified,
                                                                            'citation_resolved', ev.citation_resolved,
                                                                            -- C3b (Brad's condition 2): verified, with no citation opened (a derived reading).
                                                                            'verified_unopened', ev.source_verified AND NOT ev.citation_resolved,
                                                                            'citation_resolved_by', (SELECT full_name FROM persons WHERE id = ev.citation_resolved_by_person_id),
                                                                            'citation_resolved_at', to_char(ev.citation_resolved_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                                                                            -- P1 (0039): what it rests on, and its latest figure check against this outcome.
                                                                            'evidence_form', ev.evidence_form, 'quote_text', ev.quote_text, 'locator', ev.locator, 'how_read', ev.how_read,
                                                                            'stated_by', (SELECT full_name FROM persons WHERE id = coalesce(ev.attested_by_person_id, ev.captured_by_person_id)),
                                                                            'stated_on', to_char(coalesce(ev.attested_at, ev.created_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                                                                            'figure_check', (SELECT jsonb_build_object('result', c.result, 'detail', c.detail, 'rules_version', c.rules_version)
                                                                                               FROM figure_checks c WHERE c.evidence_id = ev.id AND c.subject_table = 'value_outcomes' AND c.subject_id = vo.id
                                                                                              ORDER BY c.checked_at DESC, c.id DESC LIMIT 1)) ORDER BY ev.created_at)
                                            FROM value_outcome_evidence voe JOIN evidence ev ON ev.id = voe.evidence_id
                                           WHERE voe.value_outcome_id = vo.id AND voe.withdrawn_at IS NULL), '[]'),
                    -- C1: links withdrawn by a correction, shown apart (struck through, with who and why).
                    'withdrawn_links', coalesce((SELECT json_agg(json_build_object('evidence_id', w.evidence_id, 'supports', w.supports,
                                                   'summary', we.summary, 'withdrawn_by', wp.full_name,
                                                   'withdrawn_on', to_char(w.withdrawn_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), 'reason', w.withdrawal_reason)
                                                   ORDER BY w.withdrawn_at)
                                            FROM value_outcome_evidence w JOIN evidence we ON we.id = w.evidence_id JOIN persons wp ON wp.id = w.withdrawn_by_person_id
                                           WHERE w.value_outcome_id = vo.id AND w.withdrawn_at IS NOT NULL), '[]'))
                    ORDER BY vo.created_at)
                   FROM value_outcomes vo
                   JOIN business_metrics bm ON bm.id = vo.business_metric_id
                   LEFT JOIN capabilities c ON c.id = vo.capability_id
                  WHERE vo.engagement_id = e.id AND vo.deleted_at IS NULL AND vo.superseded_by_id IS NULL), '[]') AS outcomes,
                coalesce((SELECT json_agg(json_build_object('id', r.id, 'run_number', r.run_number,
                                                            'locked_at', to_char(r.locked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI"Z"'),
                                                            'confidence_band', r.confidence_band,
                                                            -- Q4l: what each run SEALED, read from its own payload
                                                            -- (never the live rows): per evidence row, as produced.
                                                            'confidence_score', r.confidence_score,
                                                            -- C3: the run's mark (a marked run is never the book's headline), and its errata in one line.
                                                            'system_exercise', lvrf_system_exercise_mark('value_runs', r.id),
                                                            'erratum_line', lvrf_run_erratum_line(r.id),
                                                            'sealed_evidence', coalesce((SELECT json_agg(json_build_object(
                                                                'supports', ev->>'supports', 'kind', ev->>'kind', 'basis', ev->>'basis',
                                                                'ai_sourced', (ev->>'ai_sourced')::boolean, 'citation_resolved', (ev->>'citation_resolved')::boolean,
                                                                'source_verified', (ev->>'source_verified')::boolean, 'summary', left(ev->>'summary', 80)))
                                                              FROM jsonb_array_elements(r.payload->'evidence') ev), '[]')) ORDER BY r.run_number)
                            FROM value_runs r WHERE r.engagement_id = e.id AND r.deleted_at IS NULL), '[]') AS runs
           FROM engagements e
          WHERE e.institution_id = $1 AND e.superseded_by_id IS NULL
          ORDER BY e.created_at, e.id`,
        [institutionId],
      );
      // W1 fix: the account's analysts of record (existing staff, linked with
      // a per-account title), and the tenant's current staff to choose from.
      const { rows: analysts } = await pool.query(
        `SELECT l.id AS link_id, p.id, p.full_name, p.email, l.title, lb.full_name AS linked_by, l.linked_at
           FROM account_person_links l JOIN persons p ON p.id = l.person_id JOIN persons lb ON lb.id = l.linked_by_person_id
          WHERE l.institution_id = $1 AND l.role = 'analyst_of_record' AND l.retired_at IS NULL
          ORDER BY l.linked_at, l.id`,
        [institutionId],
      );
      const { rows: staff } = await pool.query(
        `SELECT id, full_name, email FROM persons
          WHERE tenant_id = $1 AND NOT simulated AND deleted_at IS NULL AND superseded_by_id IS NULL
          ORDER BY full_name, id`,
        [inst.tenant_id],
      );
      res.json({
        institution: { id: inst.id, name: inst.name, industry_slug: inst.industry_slug, industry_name: inst.industry_name },
        persons, analysts, staff, offerings, pack, capabilities, engagements,
        // §46 item 2: each current metric's basis note, as recorded and as corrected, by metric id.
        basis_notes: Object.fromEntries(await basisNotes(pool, institutionId)),
      });
    } catch (err) {
      respondServerError(res, err);
    }
  });

  return router;
}
