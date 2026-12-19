import { Router } from 'express';
import type { Pool } from 'pg';
import { isUuid } from './params.js';
import { handleGovernanceError, recordRouteRefusal } from '../lib/refusal.js';
import { same } from '../lib/repeatedFields.js';
import { isOtherTenant } from '../lib/tenantScope.js';
import { respondServerError } from '../lib/serverError.js';
import { recordAct } from '../lib/governanceAct.js';
import { requireSteward } from '../lib/stewardActs.js';

/**
 * All writes here go through req.dbClient, never the pool. actorContext has
 * already opened the transaction and set lvrf.actor_person_id on this
 * client before next() was called — pool.query() would run on a different
 * connection, outside that transaction: no actor attribution, no atomicity
 * with the rest of this request. This handler never issues BEGIN, COMMIT,
 * or ROLLBACK; the middleware owns the transaction boundary and decides on
 * commit vs rollback from the response status once this handler returns.
 */

class ValidationError extends Error {}

function requireObject(value: unknown, path: string): Record<string, unknown> {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw new ValidationError(`${path} is required`);
  }
  return value as Record<string, unknown>;
}

function requireString(obj: Record<string, unknown>, field: string, path: string): string {
  const v = obj[field];
  if (typeof v !== 'string' || v.trim() === '') {
    throw new ValidationError(`${path}.${field} is required`);
  }
  return v;
}

function requireUuidString(obj: Record<string, unknown>, field: string, path: string): string {
  const v = requireString(obj, field, path);
  if (!isUuid(v)) {
    throw new ValidationError(`${path}.${field} must be a valid UUID`);
  }
  return v;
}

// POST /api/business-metrics/:metricId/pack-basis — business_metrics.
// industry_measure_id has existed since migration 0019 and, until this
// route, had no writer at all: nothing in this codebase has ever set it.
// The link an account's own metric has to the industry's pack is a
// JUDGEMENT a person makes, not a fact that can be inferred from a shared
// name — this endpoint is that act, and it is the only writer of that
// column, same relationship institutionClassify.ts has to
// institutions.industry_id and capabilityClaims.ts has to
// capability_industry_measures.
//
// `basis_note` is required and NOT CONTENT-VALIDATED, for the same reason
// capabilityClaims.ts's `claim` isn't: no rule can tell a genuine
// instantiation from a coincidence. It matters BECAUSE an account metric
// sharing a pack measure's NAME is not proof they are the same number — a
// site computing lot acceptance over lots RELEASED, rather than lots
// STARTED, is measuring a different thing under the same label. This note
// is where a person states why this metric counts as this measure; that
// judgement is a REVIEW concern, not something this endpoint can check by
// rule.
export function metricPackBasisRouter(pool: Pool): Router {
  const router = Router();

  router.post('/:metricId/pack-basis', async (req, res) => {
    // actorContext (mounted ahead of every router) always sets this before
    // calling next() on a mutating request, and never calls next() otherwise.
    const client = req.dbClient!;

    const metricId = req.params.metricId;
    if (!isUuid(metricId)) {
      res.status(400).json({ message: `invalid business metric id: ${metricId}` });
      return;
    }

    // Captured for handleGovernanceError's refusal record.
    let refusalTenantId: string | null = null;
    let refusalInstitutionId: string | null = null;

    try {
      const body = requireObject(req.body, 'body');
      const industryMeasureId = requireUuidString(body, 'industry_measure_id', 'body');
      const basisNote = requireString(body, 'basis_note', 'body');

      const actorPersonId = req.actor?.personId;
      if (!actorPersonId) {
        // actorContext already refused any mutating request without this
        // header before this handler could run. Reaching here without it
        // means that guarantee broke, not that this caller did anything wrong.
        throw new Error('req.actor missing on a request past requireActor');
      }

      // current_measure_name is only populated if industry_measure_id is
      // already set — needed to name the existing basis in the 409 below
      // without a second round trip. institution_industry_name likewise
      // only populated if the institution is classified — needed to name
      // a precondition mismatch below. Filtered to a live, current metric:
      // soft-deleted and superseded metrics are both "missing" here, same
      // reasoning as capabilityClaims.ts's capability lookup.
      const { rows: [metric] } = await client.query<{
        id: string;
        name: string;
        institution_id: string;
        tenant_id: string;
        institution_name: string;
        industry_measure_id: string | null;
        current_measure_name: string | null;
        institution_industry_id: string | null;
        institution_industry_name: string | null;
      }>(
        `SELECT bm.id, bm.name, bm.institution_id, i.tenant_id, i.name AS institution_name,
                bm.industry_measure_id, cur.name AS current_measure_name,
                i.industry_id AS institution_industry_id, ind.name AS institution_industry_name
           FROM business_metrics bm
           JOIN institutions i ON i.id = bm.institution_id AND i.deleted_at IS NULL
           LEFT JOIN industries ind ON ind.id = i.industry_id
           LEFT JOIN industry_measures cur ON cur.id = bm.industry_measure_id
          WHERE bm.id = $1 AND bm.deleted_at IS NULL AND bm.superseded_by_id IS NULL`,
        [metricId],
      );
      if (!metric || isOtherTenant(req, metric.tenant_id, { table: 'business_metrics', id: metricId })) {
        res.status(404).json({ message: `business metric ${metricId} not found` });
        return;
      }
      refusalTenantId = metric.tenant_id;
      refusalInstitutionId = metric.institution_id;

      // A basis is not amended silently — same reasoning as
      // institutionClassify.ts's 409 and capabilityClaims.ts's 409: a
      // second basis supersedes the METRIC, it does not overwrite this
      // one's industry_measure_id.
      if (metric.industry_measure_id !== null) {
        res.status(409).json({
          message:
            `business metric ${metricId} already has a pack basis: ` +
            `${metric.current_measure_name}; a basis is not amended — supersede the metric instead`,
        });
        return;
      }

      // Filtered to a live, current measure — soft-deleted and superseded
      // industry measures are both "missing" here, same reasoning as
      // capabilityClaims.ts's measure lookup.
      const { rows: [measure] } = await client.query<{
        id: string;
        name: string;
        industry_id: string;
        industry_name: string;
        tenant_id: string;
      }>(
        `SELECT im.id, im.name, im.industry_id, ind.name AS industry_name, im.tenant_id
           FROM industry_measures im
           JOIN industries ind ON ind.id = im.industry_id
          WHERE im.id = $1 AND im.deleted_at IS NULL AND im.superseded_by_id IS NULL`,
        [industryMeasureId],
      );
      // Sign-in P3: a measure of another tenant's pack is, here, a measure
      // that does not exist — checked before the industry comparison below,
      // whose message would otherwise name the other tenant's industry.
      if (!measure || isOtherTenant(req, measure.tenant_id, { table: 'industry_measures', id: industryMeasureId })) {
        res.status(404).json({ message: `industry measure ${industryMeasureId} not found` });
        return;
      }

      // THE PRECONDITION, same shape as capabilityClaims.ts: an account
      // metric cannot instantiate a measure from a pack its own
      // institution isn't classified into. Two distinct failures, named
      // separately, because they have different remedies: classify the
      // institution, versus this measure is simply the wrong pack for
      // this account.
      if (metric.institution_industry_id === null) {
        res.status(422).json({
          message:
            `institution ${metric.institution_name} is not classified into any industry; ` +
            `classify it (POST /api/institutions/:institutionId/industry) before one of its ` +
            `metrics can carry a pack basis`,
        });
        return;
      }
      if (metric.institution_industry_id !== measure.industry_id) {
        res.status(422).json({
          message:
            `institution ${metric.institution_name} is classified into ` +
            `${metric.institution_industry_name}, not ${measure.industry_name} — the industry ` +
            `that owns industry measure ${measure.name}`,
        });
        return;
      }

      // S4 (LVRF_PLAN §23, D3; on prod, eed11e02's note was the capability's claim, character for character): the
      // note says why this metric is an instance of the entry, in words of its own: never the entry's name, nor a
      // claim on the entry by a capability of this account. Hardening section 37 (business_metrics_basis_note_own)
      // is the database's half, with the same sentences.
      const { rows: claims } = await client.query<{ claim: string }>(
        `SELECT c.claim FROM capability_industry_measures c JOIN capabilities cap ON cap.id = c.capability_id
          WHERE c.industry_measure_id = $1 AND cap.institution_id = $2`,
        [measure.id, metric.institution_id],
      );
      const repeats = same(basisNote, measure.name) ? "the entry's name"
        : claims.some((c) => same(basisNote, c.claim)) ? "the capability's claim on this entry" : null;
      if (repeats) {
        const message = `The pack basis note repeats ${repeats}; say why this metric is an instance of the entry, in your own words.`;
        await recordRouteRefusal(pool, req, {
          endpoint: 'POST /api/business-metrics/:metricId/pack-basis', subjectTable: 'business_metrics', subjectId: metricId,
          tenantId: measure.tenant_id, institutionId: metric.institution_id, attemptedPayload: req.body,
        }, message);
        res.status(422).json({ message });
        return;
      }

      // actorContext already confirmed this id names a real, non-simulated
      // person before calling next() — this lookup is only for a readable
      // name in the provenance text, not another authorization check.
      const { rows: [actorPerson] } = await client.query<{ full_name: string }>(
        'SELECT full_name FROM persons WHERE id = $1',
        [actorPersonId],
      );

      // basis_note as an evidence row, mirroring institutionClassify.ts's
      // classification_note write exactly — same shape, same reasoning:
      // this is a person's stated judgement, not a sourced fact, and the
      // record says so honestly.
      const { rows: [evidenceRow] } = await client.query<{ id: string }>(
        `INSERT INTO evidence (
           institution_id, kind, summary, provenance, confidence,
           source_verified, ai_sourced, simulated, captured_by_person_id,
           evidence_form, about_institution_id
         ) VALUES ($1, 'observation', $2, $3, 'low', false, false, false, $4, 'statement', $1)
         RETURNING id`,
        [
          metric.institution_id,
          basisNote,
          `Asserted at pack basis by ${actorPerson.full_name}`,
          actorPersonId,
        ],
      );

      // Race guard, same shape as institutionClassify.ts's: if another
      // request set this metric's basis between the SELECT above and this
      // UPDATE, zero rows come back instead of silently overwriting
      // whoever won.
      const { rows: [updated] } = await client.query<{ industry_measure_id: string }>(
        `UPDATE business_metrics
            SET industry_measure_id = $1, pack_basis_evidence_id = $3
          WHERE id = $2 AND industry_measure_id IS NULL
          RETURNING industry_measure_id`,
        [measure.id, metricId, evidenceRow.id],
      );
      if (!updated) {
        res.status(409).json({
          message: `business metric ${metricId} had a pack basis set by another request just now; retry to see the current basis`,
        });
        return;
      }

      res.status(201).json({
        metric_id: metricId,
        metric_name: metric.name,
        industry_measure_id: measure.id,
        measure_name: measure.name,
        industry_name: measure.industry_name,
        evidence_id: evidenceRow.id,
      });
    } catch (err) {
      if (err instanceof ValidationError) {
        res.status(422).json({ message: err.message });
        return;
      }
      // A CHECK-constraint refusal (ERRCODE check_violation, SQLSTATE 23514)
      // — or a unique-constraint collision (ERRCODE unique_violation,
      // SQLSTATE 23505) — is the governance gate doing its job, not a
      // server fault. Its message goes to the caller unchanged, not
      // swallowed into a generic 500. handleGovernanceError also records
      // the attempt — see server/lib/refusal.ts.
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: 'POST /api/business-metrics/:metricId/pack-basis',
        subjectTable: 'business_metrics',
        subjectId: metricId,
        tenantId: refusalTenantId,
        institutionId: refusalInstitutionId,
        attemptedPayload: req.body,
      })) {
        return;
      }
      respondServerError(res, err);
    }
  });

  // §46 item 2 — POST /api/business-metrics/:metricId/basis-note-corrections. The steward corrects a metric's
  // pack-basis note: a new pack_basis_note_corrections row replacing the current note (the recorded note, or the last
  // correction), with a reason; act `correct`. The evidence row holding the recorded note and the metric are never
  // touched. A metric set before 0052 names no note row, so its first correction names it (D5): an observation on the
  // metric's account, "Asserted at pack basis by …"; after 0052 it is the metric's own. The guard in hardening.sql
  // section 41 is the database's half, with the same sentences.
  router.post('/:metricId/basis-note-corrections', requireSteward(pool), async (req, res) => {
    const client = req.dbClient!;
    const endpoint = 'POST /api/business-metrics/:metricId/basis-note-corrections';
    const metricId = req.params.metricId;
    if (!isUuid(metricId)) {
      res.status(400).json({ message: `invalid business metric id: ${metricId}` });
      return;
    }
    let refusalTenantId: string | null = null;
    let refusalInstitutionId: string | null = null;
    try {
      const body = requireObject(req.body, 'body');
      const note = requireString(body, 'note', 'body');
      const reason = requireString(body, 'reason', 'body');
      if (reason.trim().length < 12) {
        throw new ValidationError('body.reason must state why the note is being corrected, in at least 12 characters');
      }
      const named = body['note_evidence_id'];
      if (named !== undefined && named !== null && (typeof named !== 'string' || !isUuid(named))) {
        throw new ValidationError('body.note_evidence_id must be a valid UUID');
      }
      const actorPersonId = req.actor?.personId;
      if (!actorPersonId) {
        throw new Error('req.actor missing on a request past requireActor');
      }
      // FOR UPDATE on the metric: two corrections of one note serialize here, and the second replaces the first.
      const { rows: [metric] } = await client.query<{
        id: string; name: string; institution_id: string; tenant_id: string; industry_measure_id: string | null;
        measure_name: string | null; pack_basis_evidence_id: string | null;
      }>(
        `SELECT bm.id, bm.name, bm.institution_id, i.tenant_id, bm.industry_measure_id, im.name AS measure_name,
                bm.pack_basis_evidence_id
           FROM business_metrics bm
           JOIN institutions i ON i.id = bm.institution_id AND i.deleted_at IS NULL
           LEFT JOIN industry_measures im ON im.id = bm.industry_measure_id
          WHERE bm.id = $1 AND bm.deleted_at IS NULL AND bm.superseded_by_id IS NULL
          FOR UPDATE OF bm`,
        [metricId],
      );
      if (!metric || isOtherTenant(req, metric.tenant_id, { table: 'business_metrics', id: metricId })) {
        res.status(404).json({ message: `business metric ${metricId} not found` });
        return;
      }
      refusalTenantId = metric.tenant_id;
      refusalInstitutionId = metric.institution_id;
      if (metric.industry_measure_id === null) {
        res.status(409).json({ message: 'This metric has no pack basis, so it has no basis note to correct.' });
        return;
      }
      const { rows: [head] } = await client.query<{ id: string; note: string; note_evidence_id: string }>(
        `SELECT x.id, x.note, x.note_evidence_id FROM pack_basis_note_corrections x
          WHERE x.business_metric_id = $1
            AND NOT EXISTS (SELECT 1 FROM pack_basis_note_corrections y WHERE y.corrects_id = x.id)`,
        [metricId],
      );
      const noteEvidenceId = metric.pack_basis_evidence_id ?? head?.note_evidence_id ?? (typeof named === 'string' ? named : null);
      if (!noteEvidenceId) {
        throw new ValidationError(
          'body.note_evidence_id is required: this metric\'s basis was set before the note was linked to it, so name the evidence row that holds its note',
        );
      }
      if (typeof named === 'string' && named !== noteEvidenceId) {
        throw new ValidationError('That evidence row is not this metric\'s basis note: the note is the observation recorded when the basis was set ("Asserted at pack basis by …").');
      }
      const { rows: [ev] } = await client.query<{ summary: string }>(
        'SELECT summary FROM evidence WHERE id = $1',
        [noteEvidenceId],
      );
      const replaced = head ? head.note : ev?.summary ?? '';
      const { rows: claims } = await client.query<{ claim: string }>(
        `SELECT c.claim FROM capability_industry_measures c JOIN capabilities cap ON cap.id = c.capability_id
          WHERE c.industry_measure_id = $1 AND cap.institution_id = $2`,
        [metric.industry_measure_id, metric.institution_id],
      );
      const refusal = same(note, replaced) ? 'The corrected note is the same as the note it replaces.'
        : metric.measure_name !== null && same(note, metric.measure_name)
          ? 'The corrected note repeats the entry\'s name; say why this metric is an instance of the entry, in your own words.'
          : claims.some((c) => same(note, c.claim))
            ? 'The corrected note repeats the capability\'s claim on this entry; say why this metric is an instance of the entry, in your own words.'
            : null;
      if (refusal) {
        await recordRouteRefusal(pool, req, {
          endpoint, subjectTable: 'business_metrics', subjectId: metricId,
          tenantId: metric.tenant_id, institutionId: metric.institution_id, attemptedPayload: req.body,
        }, refusal);
        res.status(422).json({ message: refusal });
        return;
      }
      const { rows: [row] } = await client.query<{ id: string; corrected_at: string }>(
        `INSERT INTO pack_basis_note_corrections
           (tenant_id, institution_id, business_metric_id, note_evidence_id, corrects_id, note, reason, corrected_by_person_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
         RETURNING id, corrected_at`,
        [metric.tenant_id, metric.institution_id, metricId, noteEvidenceId, head?.id ?? null, note, reason, actorPersonId],
      );
      await recordAct(client, req, endpoint, {
        act: 'correct', tenantId: metric.tenant_id, subjectTable: 'business_metrics', subjectId: metricId,
        resultTable: 'pack_basis_note_corrections', resultId: row.id, evidenceIds: [noteEvidenceId], reason,
      });
      res.status(201).json({ correction_id: row.id, corrects_id: head?.id ?? null, note_evidence_id: noteEvidenceId, corrected_at: row.corrected_at });
    } catch (err) {
      if (err instanceof ValidationError) {
        res.status(422).json({ message: err.message });
        return;
      }
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint, subjectTable: 'pack_basis_note_corrections', subjectId: metricId,
        tenantId: refusalTenantId, institutionId: refusalInstitutionId, attemptedPayload: req.body,
      })) {
        return;
      }
      respondServerError(res, err);
    }
  });

  return router;
}
