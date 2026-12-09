import type { PoolClient } from 'pg';

/**
 * §43 (LVRF_PLAN §43; D3, Brad 9 Dec 2026) — the ONE writer of `offerings`, as institutionFactWriter.ts is of
 * institution_facts (CLAUDE.md, the named writers). Every catalog write goes through here: a draft from an accepted
 * research result (catalogResearch.ts), a draft's edit, a source recorded, a proposal, a ratification (with a new
 * version's supersession and its capability links), an activation, a retirement, and a new version of a ratified
 * entry. Verify scripts excepted, on throwaway clones.
 *
 * It writes SQL only; the routes record each act (recordAct) in the same transaction, and the database holds the
 * rules: offerings_guard (the legal transitions, a ratified entry frozen, its source frozen), the act check
 * (offerings_act_present), and the CHECKs (the source class, a ratification's source, the marks).
 */

export interface SourceRef {
  class?: 'published_catalog' | 'sow_material';
  url?: string;
  retrieved_at?: string;
  document?: string;
  dated?: string;
  note?: string;
}

export interface DraftFields {
  offering_key: string;
  name: string;
  family: string;
  description: string;
  evidence_class: string;
  verification_source: string;
  evidence_artifacts: string[];
  source_refs: SourceRef[];
}

/** The fields a draft's form may change. */
export const EDITABLE = ['name', 'family', 'description', 'evidence_class', 'verification_source', 'evidence_artifacts'] as const;
export type Editable = (typeof EDITABLE)[number];

export interface OfferingRow {
  id: string; tenant_id: string; offering_key: string; name: string; status: string; supersedes_id: string | null;
  superseded_by_id: string | null; deleted_at: string | null; source_refs: SourceRef[]; version: number;
}

export async function readOffering(client: PoolClient, id: string): Promise<OfferingRow | null> {
  const { rows: [o] } = await client.query<OfferingRow>(
    `SELECT id, tenant_id, offering_key, name, status::text AS status, supersedes_id, superseded_by_id, deleted_at, source_refs, version
       FROM offerings WHERE id = $1`, [id]);
  return o ?? null;
}

/** A new draft. Its key must be free among the company's current entries (offerings_tenant_key_unique). */
export async function insertDraft(client: PoolClient, tenantId: string, f: DraftFields): Promise<string> {
  const { rows: [r] } = await client.query<{ id: string }>(
    `INSERT INTO offerings (tenant_id, offering_key, name, family, description, evidence_class, verification_source,
                            evidence_artifacts, source_refs, status)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9::jsonb, 'draft') RETURNING id`,
    [tenantId, f.offering_key, f.name, f.family, f.description, f.evidence_class, f.verification_source,
     f.evidence_artifacts, JSON.stringify(f.source_refs)]);
  return r.id;
}

/** A draft's edit: only the fields named, only while a draft or proposed (the guard refuses otherwise). */
export async function editDraft(client: PoolClient, id: string, changes: Partial<Record<Editable, string | string[]>>): Promise<void> {
  const keys = EDITABLE.filter((k) => k in changes);
  if (keys.length === 0) return;
  await client.query(
    `UPDATE offerings SET ${keys.map((k, i) => `${k} = $${i + 2}`).join(', ')} WHERE id = $1`,
    [id, ...keys.map((k) => changes[k])]);
}

/** A source recorded: appended to the entry's list (the guard refuses it on a ratified entry). */
export async function recordSource(client: PoolClient, id: string, source: SourceRef): Promise<void> {
  await client.query(`UPDATE offerings SET source_refs = source_refs || jsonb_build_array($2::jsonb) WHERE id = $1`, [id, JSON.stringify(source)]);
}

export async function propose(client: PoolClient, id: string): Promise<void> {
  await client.query(`UPDATE offerings SET status = 'proposed' WHERE id = $1`, [id]);
}

/**
 * The steward's ratification. A new version first supersedes the entry it replaces (the guard requires that order).
 * It takes over no capability link: a link stays on the row it was made to, and every reader that shows an account
 * executive the catalog follows the link forward through superseded_by_id to the current version, as the pack's lever
 * links do. So a value run's sealed case chain (lvrf_case_chain, which reads every link of the outcome's capability)
 * still lists the offering once after a version is ratified, never the old row and the new one together.
 */
export async function ratify(client: PoolClient, o: OfferingRow, stewardId: string): Promise<{ superseded: string | null }> {
  if (o.supersedes_id) {
    await client.query(`UPDATE offerings SET status = 'superseded', superseded_by_id = $2 WHERE id = $1`, [o.supersedes_id, o.id]);
  }
  await client.query(`UPDATE offerings SET status = 'ratified', ratified_by_person_id = $2, ratified_at = now() WHERE id = $1`, [o.id, stewardId]);
  return { superseded: o.supersedes_id };
}

export async function activate(client: PoolClient, id: string): Promise<void> {
  await client.query(`UPDATE offerings SET status = 'active' WHERE id = $1`, [id]);
}

export async function retire(client: PoolClient, id: string, stewardId: string, reason: string): Promise<void> {
  await client.query(
    `UPDATE offerings SET status = 'retired', deleted_at = now(), retired_by_person_id = $2, retirement_reason = $3 WHERE id = $1`,
    [id, stewardId, reason]);
}

/** A new version of a ratified entry: a draft with the same key, copying everything but the changes named. */
export async function insertVersion(client: PoolClient, pred: OfferingRow, changes: Partial<Record<Editable, string | string[]>>): Promise<string> {
  const keys = EDITABLE.filter((k) => k in changes);
  const { rows: [r] } = await client.query<{ id: string }>(
    `INSERT INTO offerings (tenant_id, offering_key, name, family, description, evidence_class, verification_source, evidence_artifacts,
                            commercial_model, source_refs, confirmation_gaps, provider_org, evidence_access, market_status,
                            evidence_ratification, status, version, supersedes_id)
     SELECT tenant_id, offering_key, name, family, description, evidence_class, verification_source, evidence_artifacts,
            commercial_model, source_refs, confirmation_gaps, provider_org, evidence_access, market_status,
            evidence_ratification, 'draft', version + 1, id
       FROM offerings WHERE id = $1 RETURNING id`, [pred.id]);
  if (keys.length) await editDraft(client, r.id, changes);
  return r.id;
}
