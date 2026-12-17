import { Router } from 'express';
import type { Pool } from 'pg';
import { isUuid } from './params.js';
import { handleGovernanceError } from '../lib/refusal.js';
import { isOtherTenant } from '../lib/tenantScope.js';
import { respondServerError } from '../lib/serverError.js';
import { recordAct } from '../lib/governanceAct.js';
import { recordRouteRefusal } from '../lib/refusal.js';
import { refuseUnknownFields } from '../lib/strictBody.js';
import { requireSteward } from '../lib/stewardActs.js';
import { FIGURE } from '../research/contracts.js';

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

// POST /api/capabilities/:capabilityId/industry-measures — the missing edge
// in the solution-to-measure chain (db/drizzle/0023_*.sql): a capability
// claiming that it moves a specific industry measure, and by what
// mechanism. capability_industry_measures is NOT populated by any
// migration — a claim is a JUDGEMENT a person makes about what a
// capability actually changes, not a fact schema creation can assert. This
// endpoint is that act, and it is the only writer of that table.
//
// `claim` is required and is NOT CONTENT-VALIDATED — no length rule, no
// keyword check, nothing that inspects what the text actually says. No
// validation could tell "improves lot acceptance" (a restated outcome,
// not a mechanism) from "deviation handling and batch-record execution
// are the operator behaviours behind lot rejection" (an actual
// mechanism) — that distinction is a REVIEW concern, exercised by a
// person reading the claim, not something this endpoint can check by
// rule. What this endpoint enforces is only that a claim is PRESENT: a
// link with no stated mechanism is an assertion that two things are
// related, and an assertion with no author is the authored-prose problem
// this system exists to refuse.
export function capabilityClaimsRouter(pool: Pool): Router {
  const router = Router();

  router.post('/:capabilityId/industry-measures', async (req, res) => {
    // actorContext (mounted ahead of every router) always sets this before
    // calling next() on a mutating request, and never calls next() otherwise.
    const client = req.dbClient!;

    const capabilityId = req.params.capabilityId;
    if (!isUuid(capabilityId)) {
      res.status(400).json({ message: `invalid capability id: ${capabilityId}` });
      return;
    }

    // Captured for handleGovernanceError's refusal record.
    let refusalTenantId: string | null = null;
    let refusalInstitutionId: string | null = null;

    try {
      const body = requireObject(req.body, 'body');
      const industryMeasureId = requireUuidString(body, 'industry_measure_id', 'body');
      const claim = requireString(body, 'claim', 'body');
      // §43 D5 binds at approval (Gate A ruling, Brad, 9 Dec 2026): a draft may carry a figure; it is never approved
      // while it does (the approve route below, and capability_industry_measures_no_figure in the database).

      const actorPersonId = req.actor?.personId;
      if (!actorPersonId) {
        // actorContext already refused any mutating request without this
        // header before this handler could run. Reaching here without it
        // means that guarantee broke, not that this caller did anything wrong.
        throw new Error('req.actor missing on a request past requireActor');
      }

      // institution_industry_name is only populated if the institution is
      // classified — needed to name a mismatch below without a second
      // round trip. Filtered to a live, current capability: soft-deleted
      // and superseded capabilities are both "missing" for this endpoint's
      // purposes, same as institutionClassify.ts's institution lookup.
      const { rows: [capability] } = await client.query<{
        id: string;
        name: string;
        institution_id: string;
        tenant_id: string;
        institution_name: string;
        institution_industry_id: string | null;
        institution_industry_name: string | null;
      }>(
        `SELECT c.id, c.name, c.institution_id, i.tenant_id, i.name AS institution_name,
                i.industry_id AS institution_industry_id, ind.name AS institution_industry_name
           FROM capabilities c
           JOIN institutions i ON i.id = c.institution_id AND i.deleted_at IS NULL
           LEFT JOIN industries ind ON ind.id = i.industry_id
          WHERE c.id = $1 AND c.deleted_at IS NULL AND c.superseded_by_id IS NULL`,
        [capabilityId],
      );
      if (!capability || isOtherTenant(req, capability.tenant_id, { table: 'capabilities', id: capabilityId })) {
        res.status(404).json({ message: `capability ${capabilityId} not found` });
        return;
      }
      refusalTenantId = capability.tenant_id;
      refusalInstitutionId = capability.institution_id;

      // Filtered to a live, current measure — soft-deleted and superseded
      // industry measures are both "missing" here, same reasoning as the
      // capability lookup above.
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

      // THE PRECONDITION. A capability cannot claim to move a measure from
      // an industry pack its own account isn't classified into — that
      // claim would rest on a pack the account has no standing against.
      // Two distinct failures, named separately, because they have
      // different remedies: classify the institution, versus this measure
      // is simply the wrong pack for this account.
      if (capability.institution_industry_id === null) {
        res.status(422).json({
          message:
            `institution ${capability.institution_name} is not classified into any industry; ` +
            `classify it (POST /api/institutions/:institutionId/industry) before a capability ` +
            `of its can claim an industry measure`,
        });
        return;
      }
      if (capability.institution_industry_id !== measure.industry_id) {
        res.status(422).json({
          message:
            `institution ${capability.institution_name} is classified into ` +
            `${capability.institution_industry_name}, not ${measure.industry_name} — the industry ` +
            `that owns industry measure ${measure.name}`,
        });
        return;
      }

      // Named 409, not a bare constraint bounce: this is the common case
      // (a second claim on the same pair), and the caller needs to know
      // who claimed it and when, not just that it collides. The table's
      // UNIQUE(capability_id, industry_measure_id) constraint remains the
      // race guard for two concurrent requests landing between this
      // SELECT and the INSERT below — that race surfaces as a plain
      // unique_violation through handleGovernanceError instead, same as
      // every other race in this codebase.
      const { rows: [existingClaim] } = await client.query<{
        claim: string;
        claimed_at: Date;
        claimant_name: string;
      }>(
        `SELECT cim.claim, cim.claimed_at, p.full_name AS claimant_name
           FROM capability_industry_measures cim
           JOIN persons p ON p.id = cim.claimed_by_person_id
          WHERE cim.capability_id = $1 AND cim.industry_measure_id = $2`,
        [capabilityId, industryMeasureId],
      );
      if (existingClaim) {
        res.status(409).json({
          message:
            `capability ${capabilityId} already claims industry measure ${industryMeasureId}, ` +
            `by ${existingClaim.claimant_name} at ${existingClaim.claimed_at.toISOString()}; ` +
            `a claim is not amended — supersede the capability instead`,
        });
        return;
      }

      const { rows: [inserted] } = await client.query<{ id: string }>(
        `INSERT INTO capability_industry_measures (
           capability_id, industry_measure_id, claim, claimed_by_person_id
         ) VALUES ($1, $2, $3, $4)
         RETURNING id`,
        [capabilityId, industryMeasureId, claim, actorPersonId],
      );

      res.status(201).json({
        capability_id: capabilityId,
        capability_name: capability.name,
        industry_measure_id: industryMeasureId,
        measure_name: measure.name,
        industry_name: measure.industry_name,
        claim_id: inserted.id,
      });
    } catch (err) {
      if (err instanceof ValidationError) {
        res.status(422).json({ message: err.message });
        return;
      }
      // A CHECK-constraint refusal (ERRCODE check_violation, SQLSTATE 23514)
      // — or the unique-constraint race guard described above (ERRCODE
      // unique_violation, SQLSTATE 23505) — is the governance gate doing
      // its job, not a server fault. Its message goes to the caller
      // unchanged, not swallowed into a generic 500. handleGovernanceError
      // also records the attempt — see server/lib/refusal.ts.
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: 'POST /api/capabilities/:capabilityId/industry-measures',
        subjectTable: 'capability_industry_measures',
        subjectId: null,
        tenantId: refusalTenantId,
        institutionId: refusalInstitutionId,
        attemptedPayload: req.body,
      })) {
        return;
      }
      respondServerError(res, err);
    }
  });

  return router;
}

/**
 * §43 (Brad, 9 Dec 2026) — a claim is a GUARDED change: its source recorded (while a draft), its approval and its
 * retirement (the steward's), each a governance act. This file stays the sole writer of capability_industry_measures.
 *
 *   POST /api/capability-claims/:id/source    { citation, source_class }  (authorized; act record_source)
 *   POST /api/capability-claims/:id/approve   {}                          (steward; act approve)
 *   POST /api/capability-claims/:id/retire    { reason }                  (steward; act retire)
 *
 * The citation is written once and then frozen; the source class changes only while a draft (CR2); status only moves
 * forward. capability_industry_measures_guard (db/hardening.sql section 40) holds all of it in the database.
 */
export function claimActsRouter(pool: Pool): Router {
  const router = Router();
  interface Claim { id: string; tenant_id: string; institution_id: string; status: string; citation: string | null; source_class: string | null; claim: string }

  function act(endpoint: string, allowed: readonly string[], run: (c: { client: import('pg').PoolClient; req: import('express').Request; res: import('express').Response; claim: Claim; actor: string }) => Promise<void>) {
    return async (req: import('express').Request<{ id: string }>, res: import('express').Response) => {
      const client = req.dbClient!;
      const id = req.params.id;
      if (!isUuid(id)) { res.status(400).json({ message: `invalid claim id: ${id}` }); return; }
      let tenantId: string | null = null;
      let institutionId: string | null = null;
      try {
        const actor = req.actor?.personId;
        if (!actor) throw new Error('req.actor missing on a request past requireActor');
        const { rows: [claim] } = await client.query<Claim>(
          `SELECT cim.id, i.tenant_id, i.id AS institution_id, cim.status, cim.citation, cim.source_class, cim.claim
             FROM capability_industry_measures cim JOIN capabilities c ON c.id = cim.capability_id JOIN institutions i ON i.id = c.institution_id
            WHERE cim.id = $1`, [id]);
        if (!claim || isOtherTenant(req as unknown as import('express').Request, claim.tenant_id, { table: 'capability_industry_measures', id })) {
          res.status(404).json({ message: `claim ${id} not found` }); return;
        }
        tenantId = claim.tenant_id; institutionId = claim.institution_id;
        if (await refuseUnknownFields(pool, req as unknown as import('express').Request, res, allowed, { endpoint, subjectTable: 'capability_industry_measures', subjectId: id, tenantId, institutionId })) return;
        await run({ client, req: req as unknown as import('express').Request, res, claim, actor });
      } catch (err) {
        if (err instanceof ValidationError) {
          if (tenantId) await recordRouteRefusal(pool, req as unknown as import('express').Request, { endpoint, subjectTable: 'capability_industry_measures', subjectId: id, tenantId, institutionId, attemptedPayload: req.body }, err.message);
          res.status(422).json({ message: err.message });
          return;
        }
        if (await handleGovernanceError(pool, err, req as unknown as import('express').Request, res, {
          endpoint, subjectTable: 'capability_industry_measures', subjectId: id, tenantId, institutionId, attemptedPayload: req.body,
        })) return;
        respondServerError(res, err);
      }
    };
  }
  const refuse = async (req: import('express').Request, res: import('express').Response, endpoint: string, c: Claim, status: number, message: string) => {
    await recordRouteRefusal(pool, req as unknown as import('express').Request, { endpoint, subjectTable: 'capability_industry_measures', subjectId: c.id, tenantId: c.tenant_id, institutionId: c.institution_id, attemptedPayload: req.body }, message);
    res.status(status).json({ message });
  };

  router.post('/:id/source', act('POST /api/capability-claims/:id/source', ['citation', 'source_class'], async ({ client, req, res, claim }) => {
    const endpoint = 'POST /api/capability-claims/:id/source';
    if (claim.status !== 'draft') { await refuse(req, res, endpoint, claim, 409, `This claim is ${claim.status}: its source cannot be cleared or changed.`); return; }
    const body = req.body as Record<string, unknown>;
    const cls = body.source_class;
    if (cls !== 'published_catalog' && cls !== 'sow_material') {
      throw new ValidationError('body.source_class must be "published_catalog" (the company\'s published catalog) or "sow_material" (statement of work material). Customer data, CVAF data and anything else are never a source.');
    }
    let citation: string | null = claim.citation;
    if ('citation' in body) {
      if (typeof body.citation !== 'string' || body.citation.trim().length < 12) throw new ValidationError('body.citation must name the source, in at least 12 characters');
      if (claim.citation !== null && body.citation.trim() !== claim.citation) {
        await refuse(req, res, endpoint, claim, 409, "This claim's citation is already recorded, and a citation, once recorded, never changes."); return;
      }
      citation = body.citation.trim();
    } else if (claim.citation === null) {
      throw new ValidationError('body.citation is required: the source the claim rests on, in at least 12 characters');
    }
    await client.query(`UPDATE capability_industry_measures SET citation = $2, source_class = $3 WHERE id = $1`, [claim.id, citation, cls]);
    await recordAct(client, req, endpoint, { act: 'record_source', tenantId: claim.tenant_id, subjectTable: 'capability_industry_measures', subjectId: claim.id });
    res.json({ id: claim.id, citation, source_class: cls });
  }));

  router.post('/:id/approve', requireSteward(pool), act('POST /api/capability-claims/:id/approve', [], async ({ client, req, res, claim, actor }) => {
    const endpoint = 'POST /api/capability-claims/:id/approve';
    if (claim.status !== 'draft') { await refuse(req, res, endpoint, claim, 409, `This claim is ${claim.status}; only a draft is approved, and a claim never moves back.`); return; }
    // §43 D5, binding at approval (CF and CN, the route's layer; Gate A ruling, Brad, 9 Dec 2026). Before the source
    // check: a claim with a figure is never approved, whatever its source.
    if (FIGURE.test(claim.claim)) {
      await refuse(req, res, endpoint, claim, 422, "This claim carries a figure (a percentage or an amount of money), so it can't be approved: an approved claim says how the capability moves the measure, never a result. It stays a draft; retire it and make a claim without the figure.");
      return;
    }
    // §43 adjustment 2 (CR, the route's layer).
    if (!claim.source_class || (claim.citation ?? '').trim().length < 12) {
      await refuse(req, res, endpoint, claim, 422, "This claim has no citation and source from the published catalog or statement of work material, so it can't be approved. Record its source first.");
      return;
    }
    await client.query(`UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = $2, approved_at = now() WHERE id = $1`, [claim.id, actor]);
    await recordAct(client, req, endpoint, { act: 'approve', tenantId: claim.tenant_id, subjectTable: 'capability_industry_measures', subjectId: claim.id });
    res.json({ id: claim.id, status: 'approved' });
  }));

  router.post('/:id/retire', requireSteward(pool), act('POST /api/capability-claims/:id/retire', ['reason'], async ({ client, req, res, claim, actor }) => {
    const endpoint = 'POST /api/capability-claims/:id/retire';
    const r = (req.body as Record<string, unknown>).reason;
    if (typeof r !== 'string' || r.trim().length < 12) throw new ValidationError('body.reason must say why, in at least 12 characters');
    if (claim.status === 'retired') { await refuse(req, res, endpoint, claim, 409, 'This claim is already retired; it is final.'); return; }
    await client.query(`UPDATE capability_industry_measures SET status = 'retired', retired_by_person_id = $2, retired_at = now(), retirement_reason = $3 WHERE id = $1`, [claim.id, actor, r.trim()]);
    await recordAct(client, req, endpoint, { act: 'retire', tenantId: claim.tenant_id, subjectTable: 'capability_industry_measures', subjectId: claim.id, reason: r.trim() });
    res.json({ id: claim.id, status: 'retired' });
  }));

  return router;
}
