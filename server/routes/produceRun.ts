import { randomUUID } from 'node:crypto';
import { Router } from 'express';
import type { Pool } from 'pg';
import { isUuid } from './params.js';
import {
  computeConfidence,
  evidenceCredit,
  buildConfidenceInput,
  type ConfidenceEvidenceInput,
  type ConfidenceInput,
  type RawEvidenceForConfidence,
} from '../spine/confidenceModel.js';
import { computeDelta, type DeltaInput } from '../spine/deltaEngine.js';
import { computeHealth, type HealthEventInput } from '../spine/healthModel.js';
import { computeFindings, type Finding } from '../spine/findingsModel.js';
import { runDriftChecks } from '../spine/driftChecks.js';
import { sha256Hex } from '../spine/hash.js';
import { emitHeartbeat } from '../spine/emitHeartbeat.js';
import { handleGovernanceError, recordRouteRefusal } from '../lib/refusal.js';
import { isOtherTenant } from '../lib/tenantScope.js';
import { respondServerError } from '../lib/serverError.js';

/**
 * All writes here go through req.dbClient, never the pool. actorContext has
 * already opened the transaction and set lvrf.actor_person_id on this
 * client before next() was called — pool.query() would run on a different
 * connection, outside that transaction: no actor attribution, no atomicity
 * with the rest of this request. This handler never issues BEGIN, COMMIT,
 * or ROLLBACK; the middleware owns the transaction boundary and decides on
 * commit vs rollback from the response status once this handler returns.
 *
 * walkSpine.ts produces a value_runs row for the Customer Zero fixture and
 * nothing else can — this is the missing entry point for live data. It
 * reproduces walkSpine.ts's payload shape and value_runs insert (lines
 * 860-1015) against real rows instead of a fixture. It does not reproduce
 * the rest of the walk: it does not create the engagement, the value
 * outcome, or any evidence (those are offeringAttachment.ts,
 * valueOutcomes.ts, outcomeWalk.ts), and it does not move the engagement or
 * outcome's own value_stage — this endpoint only reads and snapshots.
 *
 * Named /produce-run, not /lock: value_runs has its own locked_at /
 * locked_by_person_id / lock_reason columns and an immutability trigger
 * (lvrf_locked_run_immutable) that engages once locked_at is set. This
 * endpoint sets none of them — it reproduces walkSpine's insert shape
 * exactly, which also leaves a walked run unlocked. Calling this route
 * "/lock" while it never touches those columns would be the same
 * record-versus-reality gap this project keeps finding elsewhere. A real
 * lock/relock action (cut-roster item 3) is a separate, later endpoint,
 * and it can now own that name without colliding with this one.
 *
 * A HYPOTHESIS RUN IS FIRST-CLASS. An Outside-In baseline — realization
 * 'claimed', confidence low, no verifier — is a complete, producible,
 * defensible state, not a failed attempt at 'measured'. Nothing here
 * penalizes that state beyond what the confidence and health models already
 * score honestly.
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

function optionalNullableString(
  obj: Record<string, unknown>,
  field: string,
  path: string,
): string | null {
  const v = obj[field];
  if (v === undefined || v === null) return null;
  if (typeof v !== 'string') {
    throw new ValidationError(`${path}.${field} must be a string or null`);
  }
  return v;
}

/**
 * S1 (§20): the refusal when an outcome has no current hypothesis. The database's sentence
 * (value_runs_hypothesis_current) says the same; this one also names the metric and the control to use.
 */
export function noHypothesisMessage(metricName: string, outcomeId: string): string {
  return `${metricName} (outcome ${outcomeId.slice(0, 8)}) has no current hypothesis, and a run seals the hypothesis it tests. ` +
    'State a hypothesis… on this outcome first, then produce the run. Runs already sealed are unchanged.';
}

function toNumber(v: string | null): number | null {
  return v === null ? null : Number(v);
}

function toIso(v: Date | null): string | null {
  return v === null ? null : v.toISOString();
}

export function produceRunRouter(pool: Pool): Router {
  const router = Router();

  router.post('/:engagementId/produce-run', async (req, res) => {
    // actorContext (mounted ahead of every router) always sets this before
    // calling next() on a mutating request, and never calls next() otherwise.
    const client = req.dbClient!;

    const engagementId = req.params.engagementId;
    if (!isUuid(engagementId)) {
      res.status(400).json({ message: `invalid engagement id: ${engagementId}` });
      return;
    }

    // Captured for handleGovernanceError's refusal record.
    let refusalTenantId: string | null = null;
    let refusalInstitutionId: string | null = null;

    try {
      const body = requireObject(req.body, 'body');
      const note = requireString(body, 'note', 'body');
      const bannerTitle = optionalNullableString(body, 'banner_title', 'body') ?? 'PROVENANCE';
      const sourceFixture = requireString(body, 'source_fixture', 'body');

      const actorPersonId = req.actor?.personId;
      if (!actorPersonId) {
        // actorContext already refused any mutating request without this
        // header before this handler could run. Reaching here without it
        // means that guarantee broke, not that this caller did anything wrong.
        throw new Error('req.actor missing on a request past requireActor');
      }

      const { rows: [engagement] } = await client.query<{
        id: string;
        tenant_id: string;
        institution_id: string;
        name: string;
      }>(
        `SELECT id, tenant_id, institution_id, name
           FROM engagements WHERE id = $1 AND deleted_at IS NULL`,
        [engagementId],
      );
      if (!engagement || isOtherTenant(req, engagement.tenant_id, { table: 'engagements', id: engagementId })) {
        res.status(404).json({ message: `engagement ${engagementId} not found` });
        return;
      }
      refusalTenantId = engagement.tenant_id;
      refusalInstitutionId = engagement.institution_id;

      // The payload shape holds exactly ONE capability and ONE
      // businessMetric per run — multi-outcome runs are a 2.0 cohort
      // concern, not something to approximate by picking one arbitrarily.
      const { rows: outcomes } = await client.query<{
        id: string;
        capability_id: string;
        business_metric_id: string;
        value_stage: string;
        baseline_value: string;
        target_value: string | null;
        actual_value: string | null;
        claimed_currency_impact: string | null;
        realized_currency_impact: string | null;
        impact_basis: string | null;
        promised_measured_at: Date | null;
        actual_measured_at: Date | null;
        realization: string;
        confidence: 'low' | 'medium' | 'high';
        committed_by_person_id: string | null;
        verified_by_person_id: string | null;
        institution_id: string;
        currency_code: string | null;
      }>(
        `SELECT id, institution_id, capability_id, business_metric_id, value_stage, currency_code,
                baseline_value, target_value, actual_value,
                claimed_currency_impact, realized_currency_impact, impact_basis,
                promised_measured_at, actual_measured_at,
                realization, confidence, committed_by_person_id, verified_by_person_id
           FROM value_outcomes
          WHERE engagement_id = $1 AND deleted_at IS NULL AND superseded_by_id IS NULL`,
        [engagementId],
      );
      if (outcomes.length === 0) {
        res.status(422).json({
          message: `engagement ${engagementId} has no value outcome; nothing to lock`,
        });
        return;
      }
      if (outcomes.length > 1) {
        res.status(422).json({
          message:
            `engagement ${engagementId} has ${outcomes.length} value outcomes. This endpoint's ` +
            'payload shape holds exactly one capability and one businessMetric per run — ' +
            'multi-outcome runs are a 2.0 cohort concern.',
        });
        return;
      }
      const vo = outcomes[0];

      const { rows: [capability] } = await client.query<{ id: string; name: string }>(
        'SELECT id, name FROM capabilities WHERE id = $1 AND deleted_at IS NULL',
        [vo.capability_id],
      );
      // LEFT JOIN persons on definition_confirmed_by_person_id: the
      // confirmation pair is optional (migration 0013's both-or-neither
      // CHECK), and when set, its confirmer's simulated status is what
      // decides whether metric_definition_confirmed may earn credit —
      // the same rule lvrf_block_simulated_attestor enforces at the
      // database.
      const { rows: [bm] } = await client.query<{
        id: string;
        name: string;
        unit: string;
        direction: 'increase' | 'decrease';
        source_system: string;
        definition_notes: string | null;
        definition_confirmed_by_person_id: string | null;
        definition_confirmed_at: Date | null;
        confirmer_simulated: boolean | null;
        confirmer_name: string | null;
      }>(
        `SELECT bm.id, bm.name, bm.unit, bm.direction, bm.source_system,
                bm.definition_notes, bm.definition_confirmed_by_person_id,
                bm.definition_confirmed_at, p.simulated AS confirmer_simulated, p.full_name AS confirmer_name
           FROM business_metrics bm
           LEFT JOIN persons p ON p.id = bm.definition_confirmed_by_person_id
          WHERE bm.id = $1 AND bm.deleted_at IS NULL`,
        [vo.business_metric_id],
      );
      if (!capability || !bm) {
        // Both are NOT NULL, ON DELETE RESTRICT foreign keys on value_outcomes
        // — reachable only if a row was soft-deleted after being linked.
        throw new Error(
          `value outcome ${vo.id} references a soft-deleted capability or business metric`,
        );
      }

      // S1 (3.1; LVRF_PLAN §20, R5-3.1a): a run seals the hypothesis it tests, so none is produced while the outcome
      // has no current one (not withdrawn, not superseded). The database refuses the same at INSERT
      // (value_runs_hypothesis_current, hardening.sql section 35); this answers first, in words, before anything is read
      // or written for the seal. Runs already sealed are never touched.
      const { rows: [{ current: hypothesesCurrent }] } = await client.query<{ current: number }>(
        `SELECT count(*)::int AS current FROM value_hypotheses
          WHERE value_outcome_id = $1 AND deleted_at IS NULL AND superseded_by_id IS NULL`,
        [vo.id],
      );
      if (hypothesesCurrent === 0) {
        const message = noHypothesisMessage(bm.name, vo.id);
        await recordRouteRefusal(pool, req, {
          endpoint: 'POST /api/engagements/:engagementId/produce-run', subjectTable: 'value_runs', subjectId: null,
          tenantId: engagement.tenant_id, institutionId: engagement.institution_id, attemptedPayload: req.body, valueOutcomeId: vo.id,
        }, message);
        res.status(409).json({ message });
        return;
      }

      // DEFECT-002's fix, reproduced: read evidence back from the database,
      // inside this same transaction, rather than trust any in-memory copy.
      // `supports` comes from value_outcome_evidence (the join). The
      // attester's name, tenant, institution and simulated status come from
      // `persons` via evidence.attested_by_person_id — a LEFT JOIN, since
      // attestation is optional per row and independent of kind.
      const { rows: evidenceRows } = await client.query<{
        kind: string;
        summary: string;
        provenance: string;
        source_reference: string | null;
        confidence_level: 'low' | 'medium' | 'high';
        source_verified: boolean;
        ai_sourced: boolean;
        citation_resolved: boolean;
        simulated: boolean;
        supports: string;
        basis: string | null;
        attester_document: string | null; evidence_id: string; about: string | null; opened_by: string | null; opened_on: string | null;
        attester_name: string | null;
        attester_tenant_id: string | null;
        attester_institution_id: string | null;
        attester_simulated: boolean | null;
        attester_customer_side: boolean | null; attester_side_reason: string | null; attester_roles: string | null;
        evidence_form: string; quote_text: string | null; locator: unknown; how_read: string | null;
        fc_result: string | null; fc_detail: string | null; fc_rules_version: number | null;
      }>(
        `SELECT
           e.evidence_form::text, e.quote_text, e.locator, e.how_read,
           fc.result::text AS fc_result, fc.detail AS fc_detail, fc.rules_version AS fc_rules_version,
           e.kind, e.summary, e.provenance, e.source_reference,
           e.confidence AS confidence_level, e.source_verified, e.ai_sourced,
           e.citation_resolved, e.simulated, e.attester_document,
           voe.supports, lvrf_evidence_basis(e) AS basis,
           -- L42 (payloadVersion 3): the row, what it is about, and who opened it.
           e.id AS evidence_id, lvrf_evidence_about(e.about_institution_id, e.about_other_party) AS about,
           (SELECT full_name FROM persons WHERE id = e.citation_resolved_by_person_id) AS opened_by,
           to_char(e.citation_resolved_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS opened_on,
           p.full_name AS attester_name,
           p.tenant_id AS attester_tenant_id,
           p.institution_id AS attester_institution_id,
           p.simulated AS attester_simulated,
           -- C3 (1.0.1): whether the attester is customer-side at this account, why not, and their roles with sources.
           CASE WHEN p.id IS NULL THEN NULL ELSE lvrf_customer_side(p.id, $2) END AS attester_customer_side,
           CASE WHEN p.id IS NULL THEN NULL ELSE lvrf_customer_side_reason(p.id, $2) END AS attester_side_reason,
           CASE WHEN p.id IS NULL THEN NULL ELSE lvrf_customer_roles(p.id, $2) END AS attester_roles
         FROM value_outcome_evidence voe
         JOIN evidence e ON e.id = voe.evidence_id
         LEFT JOIN persons p ON p.id = e.attested_by_person_id
         -- P1-D4: the latest figure check of this evidence against this outcome.
         LEFT JOIN LATERAL (
           SELECT c.result, c.detail, c.rules_version FROM figure_checks c
            WHERE c.evidence_id = e.id AND c.subject_table = 'value_outcomes' AND c.subject_id = voe.value_outcome_id
            ORDER BY c.checked_at DESC, c.id DESC LIMIT 1
         ) fc ON true
        WHERE voe.value_outcome_id = $1 AND voe.withdrawn_at IS NULL  -- C1: a withdrawn link supports nothing
        ORDER BY e.created_at`,
        [vo.id, vo.institution_id],
      );

      const rawEvidenceForConfidence: RawEvidenceForConfidence[] = evidenceRows.map((r) => ({
        kind: r.kind,
        sourceVerified: r.source_verified,
        supports: r.supports as ConfidenceEvidenceInput['supports'],
        attesterName: r.attester_name,
        attesterInstitutionId: r.attester_institution_id,
        attesterSimulated: r.attester_simulated,
        attesterCustomerSide: r.attester_customer_side,
        attesterSideReason: r.attester_side_reason,
        attesterRoles: r.attester_roles,
      }));

      // evidenceSnapshot per walkSpine.ts:870, plus `simulated` (a real
      // column, added 24 August, that snapshot predates) and
      // `vendor_published` (derived from kind — no such column exists).
      // Without these two a run cannot show that its own evidence was
      // synthetic or vendor-published, which is exactly the distinction
      // lvrf_block_ai_actual and AMENDMENT-005 turn on.
      const evidenceSnapshot = evidenceRows.map((r) => ({
        kind: r.kind,
        summary: r.summary,
        provenance: r.provenance,
        source_reference: r.source_reference,
        confidence: r.confidence_level,
        source_verified: r.source_verified,
        ai_sourced: r.ai_sourced,
        citation_resolved: r.citation_resolved,
        supports: r.supports,
        simulated: r.simulated,
        vendor_published: r.kind === 'vendor_publication',
        // Q9 (O1): the D2 basis, DERIVED by lvrf_evidence_basis
        // (hardening.sql 21) at the moment the run is produced, and sealed.
        basis: r.basis,
        // P1-D4 (payloadVersion 2): what it rests on, and its figure check, sealed.
        evidence_form: r.evidence_form,
        quote_text: r.quote_text,
        locator: r.locator,
        how_read: r.how_read,
        figure_check: r.fc_result ? { result: r.fc_result, detail: r.fc_detail, rules_version: r.fc_rules_version } : null,
        // C3 (1.0.1; C3-D3): the attester as it stood — sealed so the run recomputes under 1.0.1.
        attester: r.attester_name === null ? null : {
          name: r.attester_name, simulated: Boolean(r.attester_simulated),
          customer_side: r.attester_customer_side, reason: r.attester_side_reason, roles: r.attester_roles,
        },
        // L42 (payloadVersion 3; L41-D8): the row itself, so a later reading matches by id; what it is about;
        // who opened it. Condition 3: "verified without the source being opened", sealed beside such an item.
        evidence_id: r.evidence_id,
        about: r.about,
        opened: r.citation_resolved ? { by: r.opened_by, on: r.opened_on, attester_document: r.attester_document } : null,
        verified_unopened: r.source_verified && !r.citation_resolved,
      }));

      // 3.0 ITEM 10 (O1): A RUN RENDERS FROM ITSELF. The account's current
      // facts and its pinned entity, each with its derived basis, are sealed
      // into the payload — under the same payloadHash — so a value case
      // rendered from this run shows the facts as they were when it was
      // produced, never as they are later (a fact superseded afterwards does
      // not change this run). Runs produced before this change carry
      // neither key; that is accurate, not missing.
      const { rows: factRows } = await client.query<{
        id: string; kind: string; value_numeric: string | null; value_text: string | null; unit: string | null;
        as_of: string; evidence_id: string; evidence_kind: string; basis: string | null; citation_resolved: boolean;
        evidence_form: string; quote_text: string | null; locator: unknown; how_read: string | null;
        fc_result: string | null; fc_detail: string | null; fc_rules_version: number | null;
        about: string | null; opened_by: string | null; opened_on: string | null;
      }>(
        `SELECT f.id, f.kind::text, f.value_numeric::text, f.value_text, f.unit, to_char(f.as_of, 'YYYY-MM-DD') AS as_of,
                e.id AS evidence_id, e.kind::text AS evidence_kind, lvrf_evidence_basis(e) AS basis, e.citation_resolved,
                e.evidence_form::text, e.quote_text, e.locator, e.how_read,
                lvrf_evidence_about(e.about_institution_id, e.about_other_party) AS about,
                (SELECT full_name FROM persons WHERE id = e.citation_resolved_by_person_id) AS opened_by,
                to_char(e.citation_resolved_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS opened_on,
                fc.result::text AS fc_result, fc.detail AS fc_detail, fc.rules_version AS fc_rules_version
           FROM institution_facts f JOIN evidence e ON e.id = f.evidence_id
           -- P1-D4: the latest figure check of this fact.
           LEFT JOIN LATERAL (
             SELECT c.result, c.detail, c.rules_version FROM figure_checks c
              WHERE c.subject_table = 'institution_facts' AND c.subject_id = f.id
              ORDER BY c.checked_at DESC, c.id DESC LIMIT 1
           ) fc ON true
          WHERE f.institution_id = $1 AND f.deleted_at IS NULL AND f.superseded_by_id IS NULL
          ORDER BY f.kind, f.as_of DESC, f.id`,
        [engagement.institution_id],
      );
      const { rows: [entityRow] } = await client.query<{
        id: string; legal_name: string; identifier_type: string; identifier: string;
        registry_jurisdiction: string | null; basis: string | null;
      }>(
        `SELECT ie.id, ie.legal_name, ie.identifier_type::text, ie.identifier, ie.registry_jurisdiction,
                lvrf_evidence_basis(e) AS basis
           FROM institution_entities ie JOIN evidence e ON e.id = ie.evidence_id
          WHERE ie.institution_id = $1 AND ie.deleted_at IS NULL AND ie.superseded_by_id IS NULL`,
        [engagement.institution_id],
      );
      const institutionFacts = factRows.map((f) => ({
        id: f.id, kind: f.kind, valueNumeric: f.value_numeric, valueText: f.value_text, unit: f.unit,
        asOf: f.as_of, evidenceId: f.evidence_id, evidenceKind: f.evidence_kind, basis: f.basis,
        citationResolved: f.citation_resolved,
        // P1-D4 (payloadVersion 2): the evidence form, its quote or locator, how it was read, and the latest figure check.
        evidenceForm: f.evidence_form, quoteText: f.quote_text, locator: f.locator, howRead: f.how_read,
        figureCheck: f.fc_result ? { result: f.fc_result, detail: f.fc_detail, rulesVersion: f.fc_rules_version } : null,
        // L42 (payloadVersion 3): what it is about, and who opened it.
        about: f.about, opened: f.citation_resolved ? { by: f.opened_by, on: f.opened_on } : null,
      }));
      const entity = entityRow
        ? { id: entityRow.id, legalName: entityRow.legal_name, identifierType: entityRow.identifier_type,
            identifier: entityRow.identifier, registryJurisdiction: entityRow.registry_jurisdiction, basis: entityRow.basis }
        : null;

      // human_commit_of_record asks "did a named, non-synthetic person
      // commit to THE TARGET?" — answered by the outcome's own committer
      // (vo.committed_by_person_id), not by whoever sponsors the engagement
      // relationship. Mirrors the verifier block directly beneath it, which
      // already reads vo.verified_by_person_id the same way.
      //
      // Safe to change now, not later: no LOCKED run — the only kind whose
      // stored score is actually immutable — has ever earned credit on this
      // factor (verified locally: zero of the locked runs in this database
      // even carry a human_commit_of_record entry in their payload, let
      // alone one with earned > 0), so no stored score's VALUE changes. But
      // the argument is general, not particular to this factor: a change to
      // what a factor READS changes what every prior score MEANT, and
      // nothing today records which model version scored a given run. That
      // gap is the concrete case for versioned model weights (BUILD_STATUS.md,
      // 2.0 scope) — this edit is safe only because it happens to land before
      // anything depended on the old meaning, not because the system would
      // have caught it if something had.
      let committerSynthetic: boolean;
      let committerName: string | null;
      if (vo.committed_by_person_id) {
        const { rows: [committer] } = await client.query<{ full_name: string; simulated: boolean }>(
          'SELECT full_name, simulated FROM persons WHERE id = $1 AND deleted_at IS NULL',
          [vo.committed_by_person_id],
        );
        committerSynthetic = !committer || committer.simulated;
        committerName = committer ? committer.full_name : null;
      } else {
        // B4 addendum (Brad, 6 Nov 2026): no committer is absence, not a synthetic committer. F2 fires only for a named
        // simulated person; the scorer reads the absent name first, so no score changes.
        committerSynthetic = false;
        committerName = null;
      }

      let verifierSynthetic: boolean;
      let verifierName: string | null;
      if (vo.verified_by_person_id) {
        const { rows: [verifier] } = await client.query<{ full_name: string; simulated: boolean }>(
          'SELECT full_name, simulated FROM persons WHERE id = $1 AND deleted_at IS NULL',
          [vo.verified_by_person_id],
        );
        verifierSynthetic = !verifier || verifier.simulated;
        verifierName = verifier ? verifier.full_name : null;
      } else {
        // B4 addendum: no verifier is absence (verifierAbsent below), not a synthetic verifier.
        verifierSynthetic = false;
        verifierName = null;
      }

      // C3 (1.0.1; C3-D1): whether the committer and the verifier are customer-side, as the attester's.
      const sideOf = async (personId: string | null) => {
        if (!personId) return { customer_side: null, reason: null, roles: null };
        const { rows: [x] } = await client.query<{ customer_side: boolean; reason: string | null; roles: string | null }>(
          'SELECT lvrf_customer_side($1, $2) AS customer_side, lvrf_customer_side_reason($1, $2) AS reason, lvrf_customer_roles($1, $2) AS roles',
          [personId, vo.institution_id]);
        return x;
      };
      const committerSide = await sideOf(vo.committed_by_person_id);
      const verifierSide = await sideOf(vo.verified_by_person_id);
      // C3b (1.0.2; DEFINITION_RULE): the definition's confirmer, as the attester's.
      const confirmerSide = await sideOf(bm.definition_confirmed_by_person_id);

      const claimedCurrencyImpact = toNumber(vo.claimed_currency_impact);
      const realizedCurrencyImpact = toNumber(vo.realized_currency_impact);

      // buildConfidenceInput (confidenceModel.ts) is the one derivation from
      // live DB facts to ConfidenceInput — server/routes/gapRegister.ts
      // reuses it unchanged. Do not re-derive metricDefinitionGap,
      // evidence shaping, or the impactIsInference rationale here; see that
      // function's own comment.
      const confidenceInput: ConfidenceInput = buildConfidenceInput({
        metricDefinitionNotes: bm.definition_notes,
        metricDefinitionConfirmedByPersonId: bm.definition_confirmed_by_person_id,
        metricDefinitionConfirmedAt: bm.definition_confirmed_at,
        metricDefinitionConfirmerSimulated: bm.confirmer_simulated,
        metricDefinitionConfirmerName: bm.confirmer_name,
        metricDefinitionConfirmerCustomerSide: confirmerSide.customer_side,
        metricDefinitionConfirmerSideReason: confirmerSide.reason,
        metricDefinitionConfirmerRoles: confirmerSide.roles,
        evidence: rawEvidenceForConfidence,
        claimedCurrencyImpact,
        realizedCurrencyImpact,
        impactBasisStated: Boolean(vo.impact_basis),
        committerName,
        committerSimulated: committerSynthetic,
        verifierName,
        verifierSimulated: verifierSynthetic,
        committerCustomerSide: committerSide.customer_side, committerSideReason: committerSide.reason, committerRoles: committerSide.roles,
        verifierCustomerSide: verifierSide.customer_side, verifierSideReason: verifierSide.reason, verifierRoles: verifierSide.roles,
        assertedConfidence: vo.confidence,
      });
      const confidence = computeConfidence(confidenceInput);

      // ANY, not EVERY — db/CONFIDENCE_MODEL.md's verification gate, ported
      // from walkSpine.ts exactly: one item clearing (independently
      // verified, or attested by a named, institution-scoped, non-synthetic
      // authority) is enough.
      const actualEvidence = confidenceInput.evidence.filter((e) => e.supports === 'actual');
      const anyActualEvidenceVerified =
        actualEvidence.length > 0 && actualEvidence.some((e) => evidenceCredit(e).credit > 0);

      const deltaInput: DeltaInput = {
        baselineValue: Number(vo.baseline_value),
        targetValue: toNumber(vo.target_value),
        actualValue: toNumber(vo.actual_value),
        claimedCurrencyImpact,
        realizedCurrencyImpact,
        promisedMeasuredAt: toIso(vo.promised_measured_at),
        actualMeasuredAt: toIso(vo.actual_measured_at),
        direction: bm.direction,
      };
      const delta = computeDelta(deltaInput);

      // This endpoint deliberately emits NO heartbeat events — walkSpine's
      // buildHeartbeatPlan sequence is tied to a fixture walk, and emitting
      // a partial or guessed sequence here would corrupt the health
      // register, which is the instrument. Health is computed only from
      // heartbeat_events already associated with this engagement, read
      // live. Runtime heartbeat emission is still deferred (BUILD_STATUS.md
      // — "the register is a photograph"), so today this set is legitimately
      // empty for any engagement outside the fixture walk: every dimension
      // reports UNMEASURED and composite is null. That is the honest result
      // of the register not yet being live, not a bug in this endpoint.
      const { rows: heartbeatRows } = await client.query<{
        heartbeat_id: string;
        event_type: string;
        value_stage: string | null;
        category: string;
        producer: string;
        health_state: HealthEventInput['healthState'];
        content_hash: string;
        health_weight: number;
      }>(
        `SELECT he.heartbeat_id, he.event_type, he.value_stage, h.category,
                he.producer, he.health_state, he.content_hash, h.health_weight
           FROM heartbeat_events he
           JOIN heartbeats h ON h.id = he.heartbeat_id
          WHERE he.engagement_id = $1
          ORDER BY he.id`,
        [engagementId],
      );
      const healthEvents: HealthEventInput[] = heartbeatRows.map((r) => ({
        heartbeatId: r.heartbeat_id,
        category: r.category,
        healthWeight: r.health_weight,
        healthState: r.health_state,
      }));
      const health = computeHealth(healthEvents);

      const payloadEvents = heartbeatRows.map((r) => ({
        heartbeatId: r.heartbeat_id,
        eventType: r.event_type,
        valueStage: r.value_stage,
        category: r.category,
        producer: r.producer,
        healthState: r.health_state,
        contentHash: r.content_hash,
      }));

      // A failed check is an unrun check, not a failed run: producing the
      // record is more important than checking it, and computeFindings'
      // own D0 already says the record is unverified when driftChecksRan is
      // false. So runDriftChecks' own errors are caught here, not left to
      // the handler's outer catch (which would turn a checker fault into a
      // 500 or a refusal — this is neither).
      //
      // SAVEPOINT, same pattern as walkSpine.ts's verify_guard: a SQL error
      // inside runDriftChecks aborts this transaction at the server —
      // catching the JS rejection alone would still leave every later query
      // on `client` (including the value_runs INSERT below) failing with
      // "current transaction is aborted." Rolling back to the savepoint
      // clears that so the run can still be produced.
      let driftChecksRan: boolean;
      let driftFindings: Finding[];
      await client.query('SAVEPOINT drift_checks');
      try {
        driftFindings = await runDriftChecks(client);
        driftChecksRan = true;
      } catch {
        await client.query('ROLLBACK TO SAVEPOINT drift_checks');
        driftChecksRan = false;
        driftFindings = [];
      }

      const findings: Finding[] = computeFindings({
        unmappedEvents: health.unmappedEvents,
        committerSynthetic,
        anyActualEvidenceVerified,
        verifierSynthetic,
        verifierAbsent: verifierName === null,
        realization: vo.realization,
        driftChecksRan,
        driftFindings,
        confidenceBand: confidence.band,
        confidenceScore: confidence.score,
      });

      // realization/disclosure are read from the outcome's actual, current
      // state — never recomputed or asserted here. Advancing realization is
      // outcomeWalk.ts's job (/measure, /verify); this endpoint only
      // snapshots whatever state already exists. Same ternary as walkSpine:
      // verified -> customer_shared, everything else -> internal. Derived,
      // never authored.
      const realization = vo.realization;
      const disclosure = realization === 'verified' ? 'customer_shared' : 'internal';

      // terminalValueStage is the outcome's ACTUAL value_stage — never
      // 'return' unless it got there. This endpoint does not advance it.
      const terminalValueStage = vo.value_stage;

      const { rows: [{ next_run_number: runNumber }] } = await client.query<{ next_run_number: number }>(
        'SELECT COALESCE(MAX(run_number), 0) + 1 AS next_run_number FROM value_runs WHERE engagement_id = $1',
        [engagementId],
      );

      const valueRunId = randomUUID();

      // payloadHash covers everything the run asserts about itself,
      // including its own identity and sequence — but not the hash field,
      // which cannot hash itself. Same order as walkSpine.
      //
      // valueOutcomeId is now one of the fields it covers, so a run produced
      // from now on hashes differently than one produced before this change.
      // That is correct — a payload with more in it is a different payload —
      // not a sign that an older run's stored hash has been corrupted.
      // §46 (D2): version 6 reads lvrf_case_chain_v6, the function the lock guard calls for a v6 run.
      const { rows: [{ chain: caseChain }] } = await client.query<{ chain: unknown }>('SELECT lvrf_case_chain_v6($1) AS chain', [vo.id]);
      const runPayloadBase = {
        // P1-D4: version 2 seals each fact's and evidence item's form and figure
        // check. A run without this key is version 1 and keeps its bytes;
        // check_run_hashes recomputes both from whatever keys a run has.
        // L42: version 3 also seals each item's row, what it is about, who opened it, and any verified unopened.
        // §16 (CS-D1): version 4 seals the case chain, read by lvrf_case_chain(), the function the lock guard compares.
        // B3 (§19): version 5's chain also carries cost of delay (the figure or every refusal), the roadmap and the
        // solutioning; the lock guard compares only the keys a run sealed, so a v4 run locks as before.
        // §46 (items 7, 8): version 6's chain also seals case.measurement (the measured and verified dates) and reads each
        // offering from its current version, with both ids (the forward walk); the guard reads a v6 run with
        // lvrf_case_chain_v6 and a v4 or v5 run with lvrf_case_chain, so older runs lock as before.
        payloadVersion: 6,
        // C3 (1.0.1; C3-D3): the committer and the verifier as they stood, so the run recomputes under 1.0.1.
        people: {
          committer: committerName === null ? null : { name: committerName, simulated: committerSynthetic, customer_side: committerSide.customer_side, reason: committerSide.reason, roles: committerSide.roles },
          verifier: verifierName === null ? null : { name: verifierName, simulated: verifierSynthetic, customer_side: verifierSide.customer_side, reason: verifierSide.reason, roles: verifierSide.roles },
          // C3b (1.0.2): the definition's confirmer, so the run recomputes under 1.0.2.
          definition_confirmer: bm.confirmer_name === null ? null : { name: bm.confirmer_name, simulated: Boolean(bm.confirmer_simulated), customer_side: confirmerSide.customer_side, reason: confirmerSide.reason, roles: confirmerSide.roles },
        },
        valueRunId,
        runNumber,
        sourceFixture,
        engagement: engagement.name,
        capability: capability.name,
        // The outcome this run snapshots. `vo` was already loaded above to
        // build confidence/delta inputs — reused here, not re-queried. Added
        // so the client can link a run back to
        // POST /api/value-outcomes/:outcomeId/evidence, which nothing in the
        // payload previously carried.
        valueOutcomeId: vo.id,
        businessMetric: {
          // C3b (C3b-D1): the metric version this run sealed, so its confirmer is read exactly, never by time.
          id: bm.id,
          name: bm.name,
          unit: bm.unit,
          direction: bm.direction,
          sourceSystem: bm.source_system,
        },
        baselineValue: Number(vo.baseline_value),
        targetValue: toNumber(vo.target_value),
        actualValue: toNumber(vo.actual_value),
        claimedCurrencyImpact,
        realizedCurrencyImpact,
        // B3 (payloadVersion 5): the currency of the outcome's currency figures, so the case names it from the seal.
        currencyCode: vo.currency_code ?? null,
        realization,
        disclosure,
        note,
        bannerTitle,
        confidence,
        delta,
        health,
        findings,
        events: payloadEvents,
        evidence: evidenceSnapshot,
        // 3.0 item 10 (O1): sealed with the run, under the same hash.
        entity,
        institutionFacts,
        // §16: the hypotheses, levers, offerings, summaries, pack entry, marker and findings, as they stand;
        // B3: cost of delay, the roadmap and the solutioning too.
        case: caseChain,
      };
      const payloadHash = sha256Hex(runPayloadBase);
      const runPayload = { ...runPayloadBase, payloadHash };

      // Not set here: locked_at / locked_by_person_id / lock_reason — see
      // the file header on why this route is named /produce-run rather
      // than /lock. walkSpine's own value_runs insert (lines 998-1013)
      // does not set them either.
      const { rows: [valueRun] } = await client.query<{ id: string }>(
        `INSERT INTO value_runs (
           id, tenant_id, engagement_id, run_number, terminal_value_stage,
           confidence_score, confidence_band, institutional_health, health_band,
           health_coverage_pct, source_fixture, payload_hash, payload, walked_by_person_id
         )
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
         RETURNING id`,
        [
          valueRunId, engagement.tenant_id, engagementId, runNumber, terminalValueStage,
          String(confidence.score), confidence.band,
          health.composite != null ? String(health.composite) : null, health.band,
          health.coverage_pct, sourceFixture, payloadHash, runPayload, actorPersonId,
        ],
      );

      // HB-0008 Snapshot Created. Same transaction as the insert above — if
      // this throws, the whole transaction rolls back, the run included. A
      // governed write with no record of it is worse than no write.
      await emitHeartbeat(client, {
        heartbeatId: 'HB-0008',
        tenantId: engagement.tenant_id,
        institutionId: engagement.institution_id,
        engagementId,
        valueRunId: valueRun.id,
        subjectTable: 'value_runs',
        subjectId: valueRun.id,
        actorPersonId,
        healthState: 'healthy',
        payload: {
          run_number: runNumber,
          source_fixture: sourceFixture,
        },
      });

      res.status(201).json({
        value_run_id: valueRun.id,
        run_number: runNumber,
        confidence_score: confidence.score,
        confidence_band: confidence.band,
        health_composite: health.composite,
        health_band: health.band,
        health_coverage_pct: health.coverage_pct,
        terminal_value_stage: terminalValueStage,
      });
    } catch (err) {
      if (err instanceof ValidationError) {
        res.status(422).json({ message: err.message });
        return;
      }
      // A CHECK-constraint refusal (ERRCODE check_violation, SQLSTATE 23514)
      // is the governance gate doing its job, not a server fault. Its
      // message names the amendment and the reason — that message IS the
      // product here, so it goes to the caller unchanged, not swallowed
      // into a generic 500. handleGovernanceError also records the attempt
      // — see server/lib/refusal.ts.
      if (await handleGovernanceError(pool, err, req, res, {
        endpoint: 'POST /api/engagements/:engagementId/produce-run',
        subjectTable: 'value_runs',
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
