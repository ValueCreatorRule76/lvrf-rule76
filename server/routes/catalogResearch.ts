import { createHash, randomUUID } from 'node:crypto';
import { Router, type Request } from 'express';
import type { Pool, PoolClient } from 'pg';
import { isUuid } from './params.js';
import { recordAct } from '../lib/governanceAct.js';
import { handleGovernanceError } from '../lib/refusal.js';
import { readImportText, ImportTextError, type ImportText } from '../research/importText.js';
import { actorTenantId, isOtherTenant } from '../lib/tenantScope.js';
import { requireSteward } from '../lib/stewardActs.js';
import { respondServerError } from '../lib/serverError.js';
import * as writer from '../lib/offeringWriter.js';
import {
  OFFERING_CONTRACT_VERSION, OFFERING_FIELDS, OFFERING_PROMPT_TEMPLATE_VERSION, OFFERING_REQUIRED_ON_ACCEPT,
  buildOfferingPrompt, validateOffering, type OfferingField,
} from '../research/contracts.js';

/**
 * §43 (LVRF_PLAN §43.3; D3, Brad 9 Dec 2026) — catalog research, by the paste path only. One research path, the same
 * as the pack's and the account's (CLAUDE.md, the research boundary): prompt -> a person runs it -> the response is
 * pasted, stored as an immutable import with its SHA-256, parsed into pending results -> a person accepts or rejects
 * each, field by field. No code calls a research tool, and there is no API call: a person runs the prompt.
 *
 *   POST /api/catalog/research-prompts                    the prompt, generated from live rows (authorized)
 *   POST /api/catalog/research-results                    the pasted response (authorized; act import)
 *   POST /api/catalog-research-results/:id/accept         the steward's: the fields taken become a DRAFT entry
 *   POST /api/catalog-research-results/:id/reject         the steward's
 *
 * With industryResearch.ts and accountResearch.ts, the only writer of research_prompts, research_imports and
 * research_results; an accepted entry is written by server/lib/offeringWriter.ts, the one writer of offerings.
 */

class ValidationError extends Error {
  constructor(public readonly issues: string[]) { super(issues.join(' | ')); }
}
const isRecord = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const PARSE = 'POST /api/catalog/research-results';

async function recordParseRefusal(pool: Pool, req: Request, tenantId: string, issues: string[], attemptedPayload: Record<string, unknown>): Promise<void> {
  try {
    await pool.query(
      `INSERT INTO refusals (tenant_id, institution_id, actor_person_id, endpoint, subject_table, subject_id,
                             source, sqlstate, constraint_name, message, attempted_payload)
       VALUES ($1, NULL, $2, $3, 'research_results', NULL, 'parser', NULL, NULL, $4, $5)`,
      [tenantId, req.actor!.personId, PARSE, `${issues.length} issue(s) found; nothing was written. ${issues.join(' | ')}`, attemptedPayload]);
  } catch (err) {
    console.error('LVRF: failed to record a parse refusal. The 422 still stands.', err);
  }
}

/** The catalog prompt from live rows: the company's current entries (not a pending version) and its pack measures. */
export async function composeOfferingPrompt(client: PoolClient | Pool, tenantId: string, promptId: string): Promise<string> {
  const { rows: [t] } = await client.query<{ name: string }>('SELECT name FROM tenants WHERE id = $1', [tenantId]);
  const { rows: entries } = await client.query<{ offering_key: string; name: string }>(
    `SELECT offering_key, name FROM offerings
      WHERE tenant_id = $1 AND deleted_at IS NULL AND superseded_by_id IS NULL
        AND NOT (supersedes_id IS NOT NULL AND status IN ('draft', 'proposed'))
      ORDER BY offering_key COLLATE "C"`, [tenantId]);
  const { rows: measures } = await client.query<{ industry: string; name: string }>(
    `SELECT ind.name AS industry, im.name FROM industry_measures im JOIN industries ind ON ind.id = im.industry_id
      WHERE im.tenant_id = $1 AND im.deleted_at IS NULL AND im.superseded_by_id IS NULL
      ORDER BY ind.name COLLATE "C", im.name COLLATE "C"`, [tenantId]);
  return buildOfferingPrompt({ promptId, tenant: { name: t.name }, entries, measures });
}

export function catalogResearchRouter(pool: Pool): Router {
  const router = Router();

  router.post('/research-prompts', async (req, res) => {
    const client = req.dbClient!;
    let tenantId: string | null = null;
    try {
      const actor = req.actor?.personId;
      if (!actor) throw new Error('req.actor missing on a request past requireActor');
      tenantId = actorTenantId(req);
      const extra = isRecord(req.body) ? Object.keys(req.body) : [];
      if (extra.length) { res.status(400).json({ message: `${extra.length} field(s) refused; nothing was written.`, issues: extra.map((k) => `body.${k} is not a field of this request (it takes none)`) }); return; }
      const promptId = randomUUID();
      const text = await composeOfferingPrompt(client, tenantId, promptId);
      const sha256 = createHash('sha256').update(text, 'utf8').digest('hex');
      await client.query(
        `INSERT INTO research_prompts (id, tenant_id, result_kind, contract_version, template_version, prompt_text, prompt_sha256, generated_by_person_id)
         VALUES ($1, $2, 'offering', $3, $4, $5, $6, $7)`,
        [promptId, tenantId, OFFERING_CONTRACT_VERSION, OFFERING_PROMPT_TEMPLATE_VERSION, text, sha256, actor]);
      res.status(201).json({ prompt_id: promptId, prompt_sha256: sha256, contract_version: OFFERING_CONTRACT_VERSION,
        template_version: OFFERING_PROMPT_TEMPLATE_VERSION, prompt: text });
    } catch (err) {
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: 'POST /api/catalog/research-prompts', subjectTable: 'research_prompts', subjectId: null, tenantId, institutionId: null, attemptedPayload: req.body,
      })) return;
      respondServerError(res, err);
    }
  });

  router.post('/research-results', async (req, res) => {
    const endpoint = 'POST /api/catalog/research-results';
    const client = req.dbClient!;
    let tenantId: string | null = null;
    let parserPayload: Record<string, unknown> = {};
    try {
      const actor = req.actor?.personId;
      if (!actor) throw new Error('req.actor missing on a request past requireActor');
      tenantId = actorTenantId(req);
      let imported: ImportText;
      try {
        imported = readImportText(req.body);
      } catch (e) {
        if (e instanceof ImportTextError) { parserPayload = e.parserPayload; throw new ValidationError(e.issues); }
        throw e;
      }
      parserPayload = { raw_sha256: imported.sha256, byte_length: imported.bytes };
      const body = imported.body;
      const issues: string[] = [];
      const env = (k: string) => {
        const v = body[k];
        if (typeof v !== 'string' || v.trim() === '') { issues.push(`body.${k} is required`); return undefined; }
        return v.trim();
      };
      const researchQuery = env('research_query');
      const queryAsExecuted = env('query_as_executed');
      const researchTool = env('research_tool');
      for (const k of Object.keys(body)) {
        if (!['prompt_id', 'tenant', 'research_query', 'query_as_executed', 'research_tool', 'offerings'].includes(k)) issues.push(`body.${k} is not a field of the offering contract`);
      }
      const promptId = body['prompt_id'];
      if (typeof promptId !== 'string' || !isUuid(promptId)) {
        issues.push('body.prompt_id is required: the id of the prompt this response answered. Generate one on the catalog page and give the agent that prompt.');
      } else {
        const { rows: [p] } = await client.query<{ tenant_id: string; contract_version: number }>(
          `SELECT tenant_id, contract_version FROM research_prompts WHERE id = $1 AND result_kind::text = 'offering'`, [promptId]);
        if (!p || p.tenant_id !== tenantId) issues.push(`body.prompt_id ${promptId} is not a catalog research prompt of your company.`);
        else if (p.contract_version !== OFFERING_CONTRACT_VERSION) issues.push(`the prompt was generated against v${p.contract_version}; the contract is now v${OFFERING_CONTRACT_VERSION}; generate a new prompt.`);
      }
      const raw = body['offerings'];
      const parsed: { name: string; raw: Record<string, unknown> }[] = [];
      if (!Array.isArray(raw) || raw.length === 0) issues.push('body.offerings is required and must contain at least one entry');
      else raw.forEach((o, i) => {
        const v = validateOffering(o, `offerings[${i}]`, 'parse', issues);
        if (v) parsed.push({ name: v.name, raw: o as Record<string, unknown> });
      });
      if (issues.length) throw new ValidationError(issues);

      const { rows: [imp] } = await client.query<{ id: string }>(
        `INSERT INTO research_imports (tenant_id, prompt_id, raw_text, raw_sha256, byte_length, imported_by_person_id)
         VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
        [tenantId, promptId, imported.text, imported.sha256, imported.bytes, actor]);
      const results: { id: string; field_name: string }[] = [];
      for (const p of parsed) {
        const { rows: [r] } = await client.query<{ id: string; field_name: string }>(
          `INSERT INTO research_results (tenant_id, result_kind, field_name, found, raw_response, research_query, query_as_executed,
                                         research_tool, parsed_by_person_id, prompt_id, contract_version, import_id)
           VALUES ($1, 'offering', $2, true, $3, $4, $5, $6, $7, $8, $9, $10) RETURNING id, field_name`,
          [tenantId, p.name, p.raw, researchQuery, queryAsExecuted, researchTool, actor, promptId, OFFERING_CONTRACT_VERSION, imp.id]);
        results.push(r);
      }
      await recordAct(client, req, endpoint, { act: 'import', tenantId: tenantId!, subjectTable: 'research_imports', subjectId: imp.id });
      res.status(201).json({ count: results.length, results, import_id: imp.id, raw_sha256: imported.sha256 });
    } catch (err) {
      if (err instanceof ValidationError) {
        if (tenantId) await recordParseRefusal(pool, req, tenantId, err.issues, parserPayload);
        res.status(422).json({ message: `${err.issues.length} issue(s) found; nothing was written.`, issues: err.issues });
        return;
      }
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: PARSE, subjectTable: 'research_results', subjectId: null, tenantId, institutionId: null, attemptedPayload: parserPayload,
      })) return;
      respondServerError(res, err);
    }
  });

  return router;
}

export function catalogResearchReviewRouter(pool: Pool): Router {
  const router = Router();

  async function candidate(client: PoolClient, id: string) {
    const { rows: [r] } = await client.query<{ id: string; tenant_id: string; result_kind: string; review_state: string; raw_response: unknown;
      reviewer: string | null; reviewed_at: Date | null }>(
      `SELECT rr.id, rr.tenant_id, rr.result_kind::text AS result_kind, rr.review_state, rr.raw_response,
              (SELECT full_name FROM persons WHERE id = rr.reviewed_by_person_id) AS reviewer, rr.reviewed_at
         FROM research_results rr WHERE rr.id = $1`, [id]);
    return r && r.result_kind === 'offering' ? r : null;
  }
  const decided = (r: { review_state: string; reviewer: string | null; reviewed_at: Date | null }) =>
    `This research result is already ${r.review_state}, by ${r.reviewer ?? 'an unrecorded person'} on ${r.reviewed_at ? r.reviewed_at.toISOString().slice(0, 10) : 'an unrecorded date'}. A decision is not amended; it is a fact.`;

  router.post('/:id/accept', requireSteward(pool), async (req, res) => {
    const client = req.dbClient!;
    const id = req.params.id;
    if (!isUuid(id)) { res.status(400).json({ message: `invalid research result id: ${id}` }); return; }
    let tenantId: string | null = null;
    try {
      const actor = req.actor?.personId;
      if (!actor) throw new Error('req.actor missing on a request past requireActor');
      const body = isRecord(req.body) ? req.body : {};
      const issues: string[] = [];
      for (const k of Object.keys(body)) if (!['review_note', 'fields'].includes(k)) issues.push(`body.${k} is not a field of this request (it takes review_note, fields)`);
      const note = typeof body.review_note === 'string' && body.review_note.trim().length >= 12 ? body.review_note.trim() : null;
      if (!note) issues.push('body.review_note must say what you checked, in at least 12 characters');
      const fields = body.fields;
      let taken: OfferingField[] = [];
      if (!Array.isArray(fields) || fields.some((f) => typeof f !== 'string' || !(OFFERING_FIELDS as readonly string[]).includes(f))) {
        issues.push(`body.fields must list the fields you take, from: ${OFFERING_FIELDS.join(', ')}`);
      } else {
        taken = fields as OfferingField[];
        const missing = OFFERING_REQUIRED_ON_ACCEPT.filter((f) => !taken.includes(f));
        if (missing.length) issues.push(`body.fields must include ${missing.join(', ')}: an entry is drafted only with its key, name, family, description and source`);
      }
      const r = await candidate(client, id);
      if (!r || isOtherTenant(req, r.tenant_id, { table: 'research_results', id })) { res.status(404).json({ message: `research result ${id} not found` }); return; }
      tenantId = r.tenant_id;
      if (r.review_state !== 'pending') { res.status(409).json({ message: decided(r) }); return; }
      const o = validateOffering(r.raw_response, 'raw_response', 'accept', issues);
      if (issues.length) throw new ValidationError(issues);
      const { rows: [dup] } = await client.query<{ name: string; status: string }>(
        `SELECT name, status::text AS status FROM offerings WHERE tenant_id = $1 AND offering_key = $2 AND deleted_at IS NULL AND superseded_by_id IS NULL`,
        [r.tenant_id, o!.offering_key]);
      if (dup) {
        res.status(409).json({ message: `"${o!.offering_key}" is already in the catalog ("${dup.name}", ${dup.status}). Reject this result, or draft a new version of that entry.` });
        return;
      }
      const draft: writer.DraftFields = {
        offering_key: o!.offering_key, name: o!.name, family: o!.family, description: o!.description, source_refs: [o!.source],
        evidence_class: taken.includes('evidence_class') ? o!.evidence_class : 'none',
        verification_source: taken.includes('verification_source') ? o!.verification_source : 'none',
        evidence_artifacts: taken.includes('evidence_artifacts') ? o!.evidence_artifacts : [],
      };
      const offeringId = await writer.insertDraft(client, r.tenant_id, draft);
      await client.query(
        `UPDATE research_results SET review_state = 'accepted', reviewed_by_person_id = $2, review_note = $3, offering_id = $4 WHERE id = $1`,
        [id, actor, `${note} (fields taken: ${taken.join(', ')})`, offeringId]);
      await recordAct(client, req, 'POST /api/catalog-research-results/:id/accept', {
        act: 'accept', tenantId: r.tenant_id, subjectTable: 'research_results', subjectId: id, resultTable: 'offerings', resultId: offeringId, reason: note,
      });
      res.json({ id, review_state: 'accepted', offering_id: offeringId, fields: taken });
    } catch (err) {
      if (err instanceof ValidationError) {
        res.status(422).json({ message: `${err.issues.length} issue(s) found; nothing was written.`, issues: err.issues });
        return;
      }
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: 'POST /api/catalog-research-results/:id/accept', subjectTable: 'research_results', subjectId: id, tenantId, institutionId: null, attemptedPayload: req.body,
      })) return;
      respondServerError(res, err);
    }
  });

  router.post('/:id/reject', requireSteward(pool), async (req, res) => {
    const client = req.dbClient!;
    const id = req.params.id;
    if (!isUuid(id)) { res.status(400).json({ message: `invalid research result id: ${id}` }); return; }
    let tenantId: string | null = null;
    try {
      const actor = req.actor?.personId;
      if (!actor) throw new Error('req.actor missing on a request past requireActor');
      const body = isRecord(req.body) ? req.body : {};
      const extra = Object.keys(body).filter((k) => k !== 'review_note');
      const note = typeof body.review_note === 'string' && body.review_note.trim().length >= 12 ? body.review_note.trim() : null;
      if (extra.length || !note) {
        res.status(422).json({ message: 'Nothing was written.', issues: [...extra.map((k) => `body.${k} is not a field of this request (it takes review_note)`), ...(note ? [] : ['body.review_note must say why, in at least 12 characters'])] });
        return;
      }
      const r = await candidate(client, id);
      if (!r || isOtherTenant(req, r.tenant_id, { table: 'research_results', id })) { res.status(404).json({ message: `research result ${id} not found` }); return; }
      tenantId = r.tenant_id;
      if (r.review_state !== 'pending') { res.status(409).json({ message: decided(r) }); return; }
      await client.query(`UPDATE research_results SET review_state = 'rejected', reviewed_by_person_id = $2, review_note = $3 WHERE id = $1`, [id, actor, note]);
      await recordAct(client, req, 'POST /api/catalog-research-results/:id/reject', { act: 'reject', tenantId: r.tenant_id, subjectTable: 'research_results', subjectId: id, reason: note });
      res.json({ id, review_state: 'rejected' });
    } catch (err) {
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: 'POST /api/catalog-research-results/:id/reject', subjectTable: 'research_results', subjectId: id, tenantId, institutionId: null, attemptedPayload: req.body,
      })) return;
      respondServerError(res, err);
    }
  });

  return router;
}
