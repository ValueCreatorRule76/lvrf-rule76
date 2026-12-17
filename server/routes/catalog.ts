import { Router, type Request, type Response } from 'express';
import type { Pool, PoolClient } from 'pg';
import { isUuid } from './params.js';
import { recordAct } from '../lib/governanceAct.js';
import { handleGovernanceError, recordRouteRefusal } from '../lib/refusal.js';
import { refuseUnknownFields } from '../lib/strictBody.js';
import { actorTenantId, isOtherTenant } from '../lib/tenantScope.js';
import { requireSteward } from '../lib/stewardActs.js';
import { respondServerError } from '../lib/serverError.js';
import * as writer from '../lib/offeringWriter.js';
import { FIGURE, OFFERING_EVIDENCE_CLASSES, OFFERING_FAMILIES, OFFERING_VERIFICATION_SOURCES } from '../research/contracts.js';

/**
 * §43 (LVRF_PLAN §43, approved by Brad 8 Dec 2026; rulings 9 Dec 2026) — the solution catalog.
 *
 *   GET  /api/catalog                                  the steward's catalog page: every entry by status, versions,
 *                                                      claims, pending catalog research
 *   POST /api/offerings/:id/edit                       a draft's form (authorized; no act: a draft is not governed yet)
 *   POST /api/offerings/:id/source                     a source recorded on a draft (authorized; act record_source)
 *   POST /api/offerings/:id/propose                    (authorized; act propose)
 *   POST /api/offerings/:id/ratify                     the steward's (act ratify; a new version: supersede too)
 *   POST /api/offerings/:id/activate                   the steward's (act activate)
 *   POST /api/offerings/:id/retire                     the steward's (act retire)
 *   POST /api/offerings/:id/versions                   a new version of a ratified entry, as a draft (authorized)
 *   GET  /api/value-runs/:runId/claimed-offerings       } what an account executive sees: only ratified (or active),
 *   GET  /api/industries/:slug/claimed-offerings        } current entries and approved claims. Drafts never reach
 *   GET  /api/institutions/:institutionId/claimed-offerings } these. Never a figure (D5). Never in a sealed payload.
 *
 * Every write goes through server/lib/offeringWriter.ts (the one writer of offerings); the database holds the rules
 * (offerings_guard, offerings_act_present and the CHECKs; db/hardening.sql section 40).
 */

const SHOWN = `o.status IN ('ratified', 'active') AND o.deleted_at IS NULL AND o.superseded_by_id IS NULL`;
const SOURCE_CLASSES = ['published_catalog', 'sow_material'] as const;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const isDate = (v: unknown): v is string => typeof v === 'string' && DATE.test(v) && !Number.isNaN(new Date(`${v}T00:00:00Z`).getTime());
const hasClassedSource = (refs: writer.SourceRef[]) => Array.isArray(refs) && refs.some((r) => r && (SOURCE_CLASSES as readonly string[]).includes(String(r.class)));

class ValidationError extends Error {
  constructor(public readonly issues: string[]) { super(issues.join(' | ')); }
}

/** A source as the person states it: one of the two classes (D1), each with what names it. Throws ValidationError. */
export function readSource(raw: unknown, path = 'body.source'): writer.SourceRef {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) throw new ValidationError([`${path} is required`]);
  const s = raw as Record<string, unknown>;
  const issues: string[] = [];
  if (s.class === 'published_catalog') {
    for (const k of Object.keys(s)) if (!['class', 'url', 'retrieved_at'].includes(k)) issues.push(`${path}.${k} is not a field of a published catalog source (class, url, retrieved_at)`);
    if (typeof s.url !== 'string' || !/^https:\/\/\S+$/.test(s.url)) issues.push(`${path}.url must be the https address of the published page`);
    if (!isDate(s.retrieved_at)) issues.push(`${path}.retrieved_at must be the date the page was read, YYYY-MM-DD`);
    if (issues.length) throw new ValidationError(issues);
    return { class: 'published_catalog', url: s.url as string, retrieved_at: s.retrieved_at as string };
  }
  if (s.class === 'sow_material') {
    for (const k of Object.keys(s)) if (!['class', 'document', 'dated'].includes(k)) issues.push(`${path}.${k} is not a field of a statement of work source (class, document, dated)`);
    if (typeof s.document !== 'string' || s.document.trim().length < 3) issues.push(`${path}.document must name the document`);
    if (!isDate(s.dated)) issues.push(`${path}.dated must be the document's date, YYYY-MM-DD`);
    if (issues.length) throw new ValidationError(issues);
    return { class: 'sow_material', document: (s.document as string).trim(), dated: s.dated as string };
  }
  throw new ValidationError([
    `${path}.class must be "published_catalog" (the company's published catalog: an https address and the date it was read) or "sow_material" (statement of work material: the document's name and its date). Customer data, CVAF data and anything else are never a source.`,
  ]);
}

/** The fields a draft's form may change, validated; a description never carries a figure (D5). */
function readEdits(body: Record<string, unknown>): Partial<Record<writer.Editable, string | string[]>> {
  const issues: string[] = [];
  const out: Partial<Record<writer.Editable, string | string[]>> = {};
  for (const k of writer.EDITABLE) {
    if (!(k in body)) continue;
    const v = body[k];
    if (k === 'evidence_artifacts') {
      if (!Array.isArray(v) || v.some((x) => typeof x !== 'string' || x.trim() === '')) issues.push('body.evidence_artifacts must be a list of named artifacts ([] if none)');
      else out[k] = v.map((x: string) => x.trim());
      continue;
    }
    if (typeof v !== 'string' || v.trim() === '') { issues.push(`body.${k} must be a non-empty string`); continue; }
    const t = v.trim();
    if (k === 'family' && !(OFFERING_FAMILIES as readonly string[]).includes(t)) issues.push(`body.family must be one of: ${OFFERING_FAMILIES.join(', ')}`);
    if (k === 'evidence_class' && !(OFFERING_EVIDENCE_CLASSES as readonly string[]).includes(t)) issues.push(`body.evidence_class must be one of: ${OFFERING_EVIDENCE_CLASSES.join(', ')}`);
    if (k === 'verification_source' && !(OFFERING_VERIFICATION_SOURCES as readonly string[]).includes(t)) issues.push(`body.verification_source must be one of: ${OFFERING_VERIFICATION_SOURCES.join(', ')}`);
    if (k === 'description' && FIGURE.test(t)) issues.push('body.description carries a figure (a percentage or an amount of money). A catalog entry says what the offering is and how it works, never a result.');
    out[k] = t;
  }
  if (issues.length) throw new ValidationError(issues);
  if (Object.keys(out).length === 0) throw new ValidationError([`body names no field to change (it takes ${writer.EDITABLE.join(', ')})`]);
  return out;
}

function reasonOf(body: unknown): string {
  const r = (body as Record<string, unknown> | null)?.reason;
  if (typeof r !== 'string' || r.trim().length < 12) throw new ValidationError(['body.reason must say why, in at least 12 characters']);
  return r.trim();
}

/* ------------------------------------------------------------------ */
/* Reads                                                                */
/* ------------------------------------------------------------------ */

async function tenantName(pool: Pool, tenantId: string): Promise<string> {
  const { rows: [t] } = await pool.query<{ name: string }>('SELECT name FROM tenants WHERE id = $1', [tenantId]);
  return t?.name ?? '';
}

/** An offering as an account executive sees it: name and family, who ratified it and when, its sources. No figures. */
const OFFERING_JSON = `jsonb_build_object('id', o.id, 'offering_key', o.offering_key, 'name', o.name, 'family', o.family,
  'ratified_by', (SELECT full_name FROM persons WHERE id = o.ratified_by_person_id), 'ratified_at', o.ratified_at,
  'sources', (SELECT coalesce(jsonb_agg(s ORDER BY ord), '[]'::jsonb) FROM jsonb_array_elements(o.source_refs) WITH ORDINALITY AS x(s, ord)
               WHERE s->>'class' IN ('published_catalog', 'sow_material')))`;
/** An approved claim: its sentence, citation, source class, who approved it and when. */
const CLAIM_JSON = `jsonb_build_object('id', cim.id, 'claim', cim.claim, 'citation', cim.citation, 'source_class', cim.source_class,
  'measure', im.name, 'capability', c.name,
  'approved_by', (SELECT full_name FROM persons WHERE id = cim.approved_by_person_id), 'approved_at', cim.approved_at)`;

/**
 * The panel for one capability: its approved claims and the ratified offerings that run through it. A capability link
 * stays on the row it was made to; it is followed forward through superseded_by_id to the current version (CAP_CUR).
 */
const CAP_CUR = `cap_cur AS (
     SELECT oc.offering_id AS id, oc.capability_id FROM offering_capabilities oc
     UNION
     SELECT o.superseded_by_id, cap_cur.capability_id FROM cap_cur JOIN offerings o ON o.id = cap_cur.id WHERE o.superseded_by_id IS NOT NULL)`;
async function capabilityPanel(pool: Pool | PoolClient, capabilityId: string) {
  const { rows: [r] } = await pool.query<{ claims: unknown[]; offerings: unknown[] }>(
    `WITH RECURSIVE ${CAP_CUR}
     SELECT
       (SELECT coalesce(jsonb_agg(${CLAIM_JSON} ORDER BY im.name, cim.id), '[]'::jsonb)
          FROM capability_industry_measures cim JOIN industry_measures im ON im.id = cim.industry_measure_id
          JOIN capabilities c ON c.id = cim.capability_id
         WHERE cim.capability_id = $1 AND cim.status = 'approved') AS claims,
       (SELECT coalesce(jsonb_agg(${OFFERING_JSON} ORDER BY o.name, o.id), '[]'::jsonb)
          FROM offerings o
         WHERE o.id IN (SELECT id FROM cap_cur WHERE capability_id = $1) AND ${SHOWN}) AS offerings`, [capabilityId]);
  return r;
}

export function claimedOfferingsRunRouter(pool: Pool): Router {
  const router = Router();
  // The value case's panel, on screen only: never printed, never sealed (D4).
  router.get('/:runId/claimed-offerings', async (req, res) => {
    const runId = req.params.runId;
    if (!isUuid(runId)) { res.status(400).json({ message: `invalid run id: ${runId}` }); return; }
    try {
      const { rows: [r] } = await pool.query<{ tenant_id: string; capability_id: string | null; capability: string | null }>(
        `SELECT r.tenant_id, vo.capability_id, c.name AS capability
           FROM value_runs r
           LEFT JOIN value_outcomes vo ON vo.id = (CASE WHEN r.payload->>'valueOutcomeId' ~ '^[0-9a-f-]{36}$' THEN (r.payload->>'valueOutcomeId')::uuid END)
           LEFT JOIN capabilities c ON c.id = vo.capability_id
          WHERE r.id = $1 AND r.deleted_at IS NULL`, [runId]);
      if (!r || isOtherTenant(req, r.tenant_id, { table: 'value_runs', id: runId })) { res.status(404).json({ message: `run ${runId} not found` }); return; }
      const panel = r.capability_id ? await capabilityPanel(pool, r.capability_id) : { claims: [], offerings: [] };
      res.json({ tenant_name: await tenantName(pool, r.tenant_id), capability: r.capability, ...panel });
    } catch (err) { respondServerError(res, err); }
  });
  return router;
}

export function claimedOfferingsInstitutionRouter(pool: Pool): Router {
  const router = Router();
  router.get('/:institutionId/claimed-offerings', async (req, res) => {
    const institutionId = req.params.institutionId;
    if (!isUuid(institutionId)) { res.status(400).json({ message: `invalid account id: ${institutionId}` }); return; }
    try {
      const { rows: [i] } = await pool.query<{ tenant_id: string }>('SELECT tenant_id FROM institutions WHERE id = $1', [institutionId]);
      if (!i || isOtherTenant(req, i.tenant_id, { table: 'institutions', id: institutionId })) { res.status(404).json({ message: `account ${institutionId} not found` }); return; }
      const { rows } = await pool.query<{ outcome_id: string; metric: string; capability_id: string; capability: string }>(
        `SELECT vo.id AS outcome_id, bm.name AS metric, c.id AS capability_id, c.name AS capability
           FROM value_outcomes vo JOIN business_metrics bm ON bm.id = vo.business_metric_id JOIN capabilities c ON c.id = vo.capability_id
          WHERE vo.institution_id = $1 AND vo.deleted_at IS NULL AND vo.superseded_by_id IS NULL
          ORDER BY bm.name, vo.id`, [institutionId]);
      const outcomes = [];
      for (const o of rows) {
        const panel = await capabilityPanel(pool, o.capability_id);
        if (panel.claims.length || panel.offerings.length) outcomes.push({ outcome_id: o.outcome_id, metric: o.metric, capability: o.capability, ...panel });
      }
      res.json({ tenant_name: await tenantName(pool, i.tenant_id), outcomes });
    } catch (err) { respondServerError(res, err); }
  });
  return router;
}

export function claimedOfferingsPackRouter(pool: Pool): Router {
  const router = Router();
  // Per pack measure: its approved claims, the ratified offerings on each claim's capability, and the ratified current
  // version of each offering linked to one of its current levers.
  router.get('/:slug/claimed-offerings', async (req, res) => {
    try {
      const tenantId = actorTenantId(req);
      const { rows: [ind] } = await pool.query<{ id: string }>('SELECT id FROM industries WHERE tenant_id = $1 AND slug = $2', [tenantId, req.params.slug]);
      if (!ind) { res.status(404).json({ message: `industry '${req.params.slug}' not found` }); return; }
      const { rows } = await pool.query<{ measure_id: string; claims: unknown[]; offerings: unknown[] }>(
        `WITH RECURSIVE lever_links AS (
           SELECT lo.offering_id AS id, l.industry_measure_id AS measure_id, l.name AS lever
             FROM lever_offerings lo JOIN value_levers l ON l.id = lo.value_lever_id
            WHERE l.tenant_id = $1 AND lo.retired_at IS NULL AND l.deleted_at IS NULL AND l.superseded_by_id IS NULL
         ), ${CAP_CUR}, cur AS (
           SELECT ll.id, ll.measure_id, ll.lever FROM lever_links ll
           UNION
           SELECT o.superseded_by_id, cur.measure_id, cur.lever FROM cur JOIN offerings o ON o.id = cur.id WHERE o.superseded_by_id IS NOT NULL
         )
         SELECT im.id AS measure_id,
           (SELECT coalesce(jsonb_agg(${CLAIM_JSON} ORDER BY c.name, cim.id), '[]'::jsonb)
              FROM capability_industry_measures cim JOIN capabilities c ON c.id = cim.capability_id
             WHERE cim.industry_measure_id = im.id AND cim.status = 'approved') AS claims,
           (SELECT coalesce(jsonb_agg(x.j ORDER BY x.name, x.id), '[]'::jsonb) FROM (
              SELECT o.id, o.name, ${OFFERING_JSON} || jsonb_build_object(
                       'via_capabilities', (SELECT coalesce(jsonb_agg(DISTINCT c.name), '[]'::jsonb)
                          FROM cap_cur oc JOIN capabilities c ON c.id = oc.capability_id
                          JOIN capability_industry_measures cim ON cim.capability_id = c.id AND cim.industry_measure_id = im.id AND cim.status = 'approved'
                         WHERE oc.id = o.id),
                       'via_levers', (SELECT coalesce(jsonb_agg(DISTINCT cur.lever), '[]'::jsonb) FROM cur WHERE cur.id = o.id AND cur.measure_id = im.id)) AS j
                FROM offerings o
               WHERE ${SHOWN} AND o.tenant_id = $1
                 AND (EXISTS (SELECT 1 FROM cap_cur oc JOIN capability_industry_measures cim ON cim.capability_id = oc.capability_id
                               WHERE oc.id = o.id AND cim.industry_measure_id = im.id AND cim.status = 'approved')
                      OR EXISTS (SELECT 1 FROM cur WHERE cur.id = o.id AND cur.measure_id = im.id))) x) AS offerings
           FROM industry_measures im
          WHERE im.industry_id = $2 AND im.deleted_at IS NULL AND im.superseded_by_id IS NULL
          ORDER BY im.id`, [tenantId, ind.id]);
      const measures: Record<string, { claims: unknown[]; offerings: unknown[] }> = {};
      for (const r of rows) if (r.claims.length || r.offerings.length) measures[r.measure_id] = { claims: r.claims, offerings: r.offerings };
      res.json({ tenant_name: await tenantName(pool, tenantId), measures });
    } catch (err) { respondServerError(res, err); }
  });
  return router;
}

/** GET /api/catalog — the steward's page. Every entry of the company's catalog, every status, with its history. */
export function catalogRouter(pool: Pool): Router {
  const router = Router();
  router.get('/', async (req, res) => {
    try {
      const tenantId = actorTenantId(req);
      const { rows: entries } = await pool.query(
        `WITH RECURSIVE ${CAP_CUR}
         SELECT o.id, o.offering_key, o.name, o.family, o.description, o.evidence_class, o.verification_source, o.evidence_artifacts,
                o.source_refs, o.status::text AS status, o.version, o.supersedes_id, o.superseded_by_id, o.created_at, o.deleted_at,
                (SELECT full_name FROM persons WHERE id = o.ratified_by_person_id) AS ratified_by, o.ratified_at,
                (SELECT full_name FROM persons WHERE id = o.retired_by_person_id) AS retired_by, o.retirement_reason,
                (SELECT coalesce(jsonb_agg(DISTINCT c.name), '[]'::jsonb) FROM cap_cur JOIN capabilities c ON c.id = cap_cur.capability_id
                  WHERE cap_cur.id = o.id) AS capabilities
           FROM offerings o WHERE o.tenant_id = $1
          ORDER BY o.offering_key, o.version, o.created_at`, [tenantId]);
      const { rows: claims } = await pool.query(
        `SELECT cim.id, cim.claim, cim.citation, cim.source_class, cim.status, c.name AS capability, im.name AS measure, ind.name AS industry,
                (SELECT full_name FROM persons WHERE id = cim.claimed_by_person_id) AS claimed_by, cim.claimed_at,
                (SELECT full_name FROM persons WHERE id = cim.approved_by_person_id) AS approved_by, cim.approved_at,
                (SELECT full_name FROM persons WHERE id = cim.retired_by_person_id) AS retired_by, cim.retired_at, cim.retirement_reason
           FROM capability_industry_measures cim JOIN capabilities c ON c.id = cim.capability_id
           JOIN institutions i ON i.id = c.institution_id JOIN industry_measures im ON im.id = cim.industry_measure_id
           JOIN industries ind ON ind.id = im.industry_id
          WHERE i.tenant_id = $1 ORDER BY im.name, c.name, cim.id`, [tenantId]);
      const { rows: research } = await pool.query(
        `SELECT rr.id, rr.field_name, rr.raw_response, rr.review_state, rr.research_tool, rr.parsed_at,
                (SELECT full_name FROM persons WHERE id = rr.reviewed_by_person_id) AS reviewed_by, rr.reviewed_at, rr.review_note, rr.offering_id
           FROM research_results rr WHERE rr.tenant_id = $1 AND rr.result_kind::text = 'offering'
          ORDER BY rr.parsed_at DESC, rr.field_name`, [tenantId]);
      // §43 D5 at approval (Brad, 9 Dec 2026): whether a claim carries a figure, by the server's own FIGURE, so the page
      // says why it can't be approved without a second copy of the pattern.
      const claimsOut = claims.map((c) => ({ ...c, has_figure: FIGURE.test(String(c.claim)) }));
      res.json({ tenant_name: await tenantName(pool, tenantId), entries, claims: claimsOut, research });
    } catch (err) { respondServerError(res, err); }
  });
  return router;
}

/* ------------------------------------------------------------------ */
/* The acts on an entry                                                */
/* ------------------------------------------------------------------ */

type Handler = (ctx: { client: PoolClient; req: Request; res: Response; o: writer.OfferingRow; actor: string }) => Promise<void>;

export function offeringActsRouter(pool: Pool): Router {
  const router = Router();

  /** Finds the entry in the actor's company, refuses unknown fields, runs the act; refusals as every route records them. */
  function act(endpoint: string, allowed: readonly string[], run: Handler) {
    return async (req: Request<{ id: string }>, res: Response) => {
      const client = req.dbClient!;
      const id = req.params.id;
      if (!isUuid(id)) { res.status(400).json({ message: `invalid catalog entry id: ${id}` }); return; }
      let tenantId: string | null = null;
      try {
        const actor = req.actor?.personId;
        if (!actor) throw new Error('req.actor missing on a request past requireActor');
        const o = await writer.readOffering(client, id);
        if (!o || isOtherTenant(req as unknown as Request, o.tenant_id, { table: 'offerings', id })) { res.status(404).json({ message: `catalog entry ${id} not found` }); return; }
        tenantId = o.tenant_id;
        if (await refuseUnknownFields(pool, req as unknown as Request, res, allowed, { endpoint, subjectTable: 'offerings', subjectId: id, tenantId })) return;
        await run({ client, req: req as unknown as Request, res, o, actor });
      } catch (err) {
        if (err instanceof ValidationError) {
          if (tenantId) await recordRouteRefusal(pool, req as unknown as Request, { endpoint, subjectTable: 'offerings', subjectId: id, tenantId, institutionId: null, attemptedPayload: req.body }, err.issues.join(' | '));
          res.status(422).json({ message: `${err.issues.length} issue(s) found; nothing was written.`, issues: err.issues });
          return;
        }
        if (await handleGovernanceError(pool, err, req as unknown as Request, res, {
          endpoint, subjectTable: 'offerings', subjectId: id, tenantId, institutionId: null, attemptedPayload: req.body,
        })) return;
        respondServerError(res, err);
      }
    };
  }
  const refuse = async (req: Request, res: Response, endpoint: string, o: writer.OfferingRow, status: number, message: string) => {
    await recordRouteRefusal(pool, req as unknown as Request, { endpoint, subjectTable: 'offerings', subjectId: o.id, tenantId: o.tenant_id, institutionId: null, attemptedPayload: req.body }, message);
    res.status(status).json({ message });
  };
  const isDraft = (o: writer.OfferingRow) => (o.status === 'draft' || o.status === 'proposed') && !o.deleted_at;

  router.post('/:id/edit', act('POST /api/offerings/:id/edit', writer.EDITABLE, async ({ client, req, res, o }) => {
    if (!isDraft(o)) { await refuse(req, res, 'POST /api/offerings/:id/edit', o, 409, `"${o.name}" is ${o.status}; only a draft is edited. To change a ratified entry, draft a new version.`); return; }
    await writer.editDraft(client, o.id, readEdits(req.body as Record<string, unknown>));
    res.json({ id: o.id, edited: true });
  }));

  router.post('/:id/source', act('POST /api/offerings/:id/source', ['source'], async ({ client, req, res, o }) => {
    if (!isDraft(o)) { await refuse(req, res, 'POST /api/offerings/:id/source', o, 409, `"${o.name}" is ${o.status}: its source cannot be cleared or changed. To change it, draft a new version.`); return; }
    const source = readSource((req.body as Record<string, unknown>).source);
    await writer.recordSource(client, o.id, source);
    await recordAct(client, req, 'POST /api/offerings/:id/source', { act: 'record_source', tenantId: o.tenant_id, subjectTable: 'offerings', subjectId: o.id });
    res.json({ id: o.id, source });
  }));

  router.post('/:id/propose', act('POST /api/offerings/:id/propose', [], async ({ client, req, res, o }) => {
    if (o.status !== 'draft' || o.deleted_at) { await refuse(req, res, 'POST /api/offerings/:id/propose', o, 409, `"${o.name}" is ${o.status}; only a draft is proposed.`); return; }
    await writer.propose(client, o.id);
    await recordAct(client, req, 'POST /api/offerings/:id/propose', { act: 'propose', tenantId: o.tenant_id, subjectTable: 'offerings', subjectId: o.id });
    res.json({ id: o.id, status: 'proposed' });
  }));

  router.post('/:id/ratify', requireSteward(pool), act('POST /api/offerings/:id/ratify', [], async ({ client, req, res, o, actor }) => {
    if (!isDraft(o)) { await refuse(req, res, 'POST /api/offerings/:id/ratify', o, 409, `"${o.name}" is ${o.status}; only a draft or a proposal is ratified.`); return; }
    // §43 adjustment 2 (CR, the route's layer): the class binds at ratification.
    if (!hasClassedSource(o.source_refs)) {
      await refuse(req, res, 'POST /api/offerings/:id/ratify', o, 422, `"${o.name}" has no source from the published catalog or statement of work material, so it can't be ratified. Record its source first.`);
      return;
    }
    const r = await writer.ratify(client, o, actor);
    if (r.superseded) {
      await recordAct(client, req, 'POST /api/offerings/:id/ratify', { act: 'supersede', tenantId: o.tenant_id, subjectTable: 'offerings', subjectId: r.superseded, resultTable: 'offerings', resultId: o.id });
    }
    await recordAct(client, req, 'POST /api/offerings/:id/ratify', { act: 'ratify', tenantId: o.tenant_id, subjectTable: 'offerings', subjectId: o.id });
    res.json({ id: o.id, status: 'ratified', superseded: r.superseded });
  }));

  router.post('/:id/activate', requireSteward(pool), act('POST /api/offerings/:id/activate', [], async ({ client, req, res, o }) => {
    if (o.status !== 'ratified' || o.deleted_at || o.superseded_by_id) { await refuse(req, res, 'POST /api/offerings/:id/activate', o, 409, `"${o.name}" is ${o.status}; only a ratified entry is made active.`); return; }
    await writer.activate(client, o.id);
    await recordAct(client, req, 'POST /api/offerings/:id/activate', { act: 'activate', tenantId: o.tenant_id, subjectTable: 'offerings', subjectId: o.id });
    res.json({ id: o.id, status: 'active' });
  }));

  router.post('/:id/retire', requireSteward(pool), act('POST /api/offerings/:id/retire', ['reason'], async ({ client, req, res, o, actor }) => {
    const reason = reasonOf(req.body);
    if (o.deleted_at || ['superseded', 'retired', 'rejected', 'archived'].includes(o.status)) {
      await refuse(req, res, 'POST /api/offerings/:id/retire', o, 409, `"${o.name}" is ${o.status}; it is final.`); return;
    }
    await writer.retire(client, o.id, actor, reason);
    await recordAct(client, req, 'POST /api/offerings/:id/retire', { act: 'retire', tenantId: o.tenant_id, subjectTable: 'offerings', subjectId: o.id, reason });
    res.json({ id: o.id, status: 'retired' });
  }));

  router.post('/:id/versions', act('POST /api/offerings/:id/versions', writer.EDITABLE, async ({ client, req, res, o }) => {
    if (!['ratified', 'active'].includes(o.status) || o.deleted_at || o.superseded_by_id) {
      await refuse(req, res, 'POST /api/offerings/:id/versions', o, 409, `"${o.name}" is ${o.status}; a new version replaces a current ratified entry. Edit a draft directly.`); return;
    }
    const { rows: [pending] } = await client.query<{ id: string }>(
      `SELECT id FROM offerings WHERE supersedes_id = $1 AND deleted_at IS NULL AND status IN ('draft', 'proposed')`, [o.id]);
    if (pending) { await refuse(req, res, 'POST /api/offerings/:id/versions', o, 409, `"${o.name}" already has a new version waiting (${pending.id.slice(0, 8)}). Edit that draft.`); return; }
    const body = req.body as Record<string, unknown>;
    const changes = Object.keys(body).length ? readEdits(body) : {};
    const id = await writer.insertVersion(client, o, changes);
    res.status(201).json({ id, supersedes_id: o.id, status: 'draft' });
  }));

  return router;
}
