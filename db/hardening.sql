-- LVRF — Database hardening
-- Applied as the postgres superuser, AFTER the first Drizzle migration:
--   sudo -u postgres psql -d lvrf -f hardening.sql
--
-- Idempotent, despite what an earlier version of this comment claimed. Every
-- statement here is CREATE OR REPLACE, DROP TRIGGER IF EXISTS before CREATE,
-- or DROP CONSTRAINT IF EXISTS before ADD CONSTRAINT. Re-running the whole
-- file in full is safe, and doing so is itself a test that this file and the
-- live database still agree — a mismatch would surface as an unexpected
-- trigger-count delta in the Verification block at the end.
--
-- Purpose: make three governance promises structural instead of aspirational.
--   1. No destructive deletes on governed objects.
--   2. The audit log is append-only, enforced by privilege.
--   3. Every mutation is recorded without any route having to remember.

\set ON_ERROR_STOP on

BEGIN;

-- ------------------------------------------------------------------
-- 1. Actor context
-- ------------------------------------------------------------------
-- The app sets this per transaction:  SET LOCAL lvrf.actor_person_id = '<uuid>';
-- If unset, the audit row records NULL rather than failing the write —
-- an unattributed audit row is still better than a lost one.
--
-- NULL means a system operation: no HTTP request, no person. audit_log.
-- actor_person_id is deliberately nullable for exactly this case — the
-- null-actor rows from migrations 0011 and 0012 are the correct meaning of
-- NULL, not a gap, and migrations and hardening.sql itself run with the
-- setting unset, so this path must keep working. A malformed value is a
-- different thing: not "no actor", but garbage where an actor should be.
-- That must not audit as NULL — it must fail loudly, below.

CREATE OR REPLACE FUNCTION lvrf_current_actor() RETURNS uuid
LANGUAGE plpgsql STABLE AS $$
DECLARE v text;
BEGIN
  v := current_setting('lvrf.actor_person_id', true);
  IF v IS NULL OR v = '' THEN RETURN NULL; END IF;
  RETURN v::uuid;
EXCEPTION WHEN invalid_text_representation THEN
  RAISE EXCEPTION
    'LVRF: lvrf.actor_person_id is set but is not a valid UUID. '
    'A write is either attributed to a person or is a system operation. '
    'It may not be attributed to nothing.'
    USING ERRCODE = 'check_violation';
END $$;

-- ------------------------------------------------------------------
-- 2. Audit trigger
-- ------------------------------------------------------------------
-- Records inserts and updates. An update that sets deleted_at is
-- classified as a soft_delete so the log distinguishes retirement from
-- ordinary revision.

-- MUST be AFTER. A BEFORE INSERT trigger fires on the proposed row before
-- ON CONFLICT resolution, which logs inserts of ids that are never persisted.
CREATE OR REPLACE FUNCTION lvrf_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  op audit_operation;
  j_old jsonb;
  j_new jsonb;
BEGIN
  IF TG_OP = 'INSERT' THEN
    j_new := to_jsonb(NEW);
    INSERT INTO audit_log (table_name, record_id, operation, actor_person_id, old_row, new_row)
    VALUES (TG_TABLE_NAME, NEW.id::text, 'insert', lvrf_current_actor(), NULL, j_new);
    RETURN NULL;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    j_old := to_jsonb(OLD);
    j_new := to_jsonb(NEW);
    -- Not every governed table has deleted_at (record_documents does not —
    -- its retirement mechanism is document_version). jsonb_exists guards the
    -- classification so those tables fall through to 'update' instead of
    -- erroring on a field that doesn't exist. jsonb_exists is used rather
    -- than the `?` operator because `?` is a bind-parameter placeholder in
    -- some drivers, and this function is not always applied by hand.
    IF jsonb_exists(j_old, 'deleted_at')
       AND (j_old ->> 'deleted_at') IS NULL
       AND (j_new ->> 'deleted_at') IS NOT NULL THEN
      op := 'soft_delete';
    ELSE
      op := 'update';
    END IF;
    INSERT INTO audit_log (table_name, record_id, operation, actor_person_id, old_row, new_row)
    VALUES (TG_TABLE_NAME, NEW.id::text, op, lvrf_current_actor(), j_old, j_new);
    RETURN NULL;
  END IF;

  RETURN NULL;
END $$;

-- Separate, because updated_at mutation requires BEFORE and NEW is not
-- writable in an AFTER trigger.
CREATE OR REPLACE FUNCTION lvrf_touch() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END $$;

-- ------------------------------------------------------------------
-- 3. Delete guard
-- ------------------------------------------------------------------
-- Volume III: "No destructive deletes for governed objects." Enforced.

CREATE OR REPLACE FUNCTION lvrf_block_delete() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- Remedy text is an optional trigger argument (TG_ARGV[0]), so a table whose
  -- retirement mechanism isn't deleted_at can state its own — e.g.
  -- record_documents, which retires by document_version instead (see 5c).
  -- Every trigger created before this change passes zero arguments, so the
  -- TG_NARGS > 0 branch is unreachable for them and their behavior, message
  -- included, is unchanged.
  -- The argument is a SQL string literal in the CREATE TRIGGER call that
  -- passes it (see 5c) — any apostrophe in future remedy text must be
  -- doubled ('') or the trigger definition fails to parse. person_roles and
  -- reflection_evidence will likely need one of these when their governance
  -- gap closes.
  RAISE EXCEPTION
    'LVRF: % is a governed object; hard DELETE is prohibited. %',
    TG_TABLE_NAME,
    CASE WHEN TG_NARGS > 0 THEN TG_ARGV[0]
         ELSE 'Set deleted_at instead.' END
    USING ERRCODE = 'check_violation';
END $$;

-- ------------------------------------------------------------------
-- 4. Attach to every governed table
-- ------------------------------------------------------------------

DO $$
DECLARE t text;
  governed text[] := ARRAY[
    'tenants', 'institutions', 'persons', 'engagements', 'business_metrics',
    'capabilities', 'assessments', 'evidence', 'reflections',
    'value_outcomes', 'stewardship_returns', 'heartbeats', 'offerings',
    -- 0019 (2.0 item 5, industry packs step 1): industry_measures is a
    -- fully governed row (status/version/superseded_by_id/timestamps,
    -- same shape as business_metrics), so it belongs in this loop rather
    -- than a bespoke declaration — the generic "Set deleted_at instead"
    -- remedy is TRUE for it. industries does NOT belong here; see section
    -- 11 for why it is declared individually instead.
    'industry_measures',
    -- 0024 (account workbench): institution_facts carries the full
    -- governance() column set — deleted_at, updated_at, superseded_by_id —
    -- so the generic triad applies as written, and "Set deleted_at
    -- instead" is a true remedy for it.
    'institution_facts',
    -- 0034 (Q4h): institution_entities, the account's pinned entity —
    -- full governance() columns; corrected by supersession.
    'institution_entities',
    -- 0035 (O1): value_levers — pack content, full governance() columns.
    'value_levers',
    -- 0036 (O2): hypotheses and reference-example markers are governed rows,
    -- corrected by supersession.
    'value_hypotheses', 'reference_example_markers'
  ];
BEGIN
  FOREACH t IN ARRAY governed LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_audit', t);
    EXECUTE format(
      'CREATE TRIGGER %I AFTER INSERT OR UPDATE ON %I
         FOR EACH ROW EXECUTE FUNCTION lvrf_audit()', t || '_audit', t);

    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_touch', t);
    EXECUTE format(
      'CREATE TRIGGER %I BEFORE UPDATE ON %I
         FOR EACH ROW EXECUTE FUNCTION lvrf_touch()', t || '_touch', t);

    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_no_delete', t);
    EXECUTE format(
      'CREATE TRIGGER %I BEFORE DELETE ON %I
         FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete()', t || '_no_delete', t);
  END LOOP;
END $$;

-- ------------------------------------------------------------------
-- 5. 0002 — AMENDMENT-005 and value_runs governance triggers
-- ------------------------------------------------------------------
-- Neither can be a CHECK — both span tables or need OLD/NEW.

-- 5a. AI-sourced evidence may not support a measured actual.
-- AMD-005 Article I, enforced.

CREATE OR REPLACE FUNCTION lvrf_block_ai_actual() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  ai boolean;
  assisted boolean;
  sim boolean;
  vendor boolean;
BEGIN
  IF NEW.supports <> 'actual' THEN RETURN NEW; END IF;
  -- B4 (5 Nov 2026; Brad, 6 Nov): withdrawing such a link takes it off the record, which is this guard's own aim; the
  -- guard must not keep an inadmissible actual link in place (Skillsoft's simulated rows, D3 acts 3-4). The exemption is
  -- exactly that and nothing wider: an UPDATE of a current link that sets the withdrawal and changes no other column. A
  -- new link, a re-link, a change of support or of evidence still meets every refusal below. That the withdrawer is the
  -- steward, with a reason and an act, is held elsewhere: lvrf_outcome_evidence_link_guard (steward only; a withdrawal is
  -- final), CHECK value_outcome_evidence_withdrawal_complete (by, at and reason together), and act_present.
  IF TG_OP = 'UPDATE' AND OLD.withdrawn_at IS NULL AND NEW.withdrawn_at IS NOT NULL
     AND (to_jsonb(NEW) - ARRAY['withdrawn_by_person_id', 'withdrawn_at', 'withdrawal_reason'])
       = (to_jsonb(OLD) - ARRAY['withdrawn_by_person_id', 'withdrawn_at', 'withdrawal_reason']) THEN
    RETURN NEW;
  END IF;
  SELECT e.ai_sourced, a.ai_assisted, e.simulated, e.kind = 'vendor_publication'
    INTO ai, assisted, sim, vendor
    FROM evidence e
    LEFT JOIN assessments a ON a.id = e.assessment_id
    WHERE e.id = NEW.evidence_id;

  IF ai THEN
    RAISE EXCEPTION
      'LVRF: AI-sourced evidence may not support a measured actual. '
      'The actual comes from the customer''s system of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF assisted THEN
    RAISE EXCEPTION
      'LVRF: evidence from an AI-assisted assessment may not support a measured actual. '
      'The actual comes from the customer''s system of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF sim THEN
    RAISE EXCEPTION
      'LVRF: simulated evidence may not support a measured actual. '
      'The actual comes from the customer''s system of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF vendor THEN
    RAISE EXCEPTION
      'LVRF: vendor-published evidence may not support a measured actual. '
      'The actual comes from the customer''s system of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_outcome_evidence_no_ai_actual ON value_outcome_evidence;
CREATE TRIGGER value_outcome_evidence_no_ai_actual
  BEFORE INSERT OR UPDATE ON value_outcome_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_ai_actual();

-- 5b. A locked run is immutable.
-- Locking has no meaning if the row can still be edited. Only
-- superseded_by_id may change after a lock — that is how a relock records
-- that this run was replaced.

CREATE OR REPLACE FUNCTION lvrf_locked_run_immutable() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.locked_at IS NULL THEN RETURN NEW; END IF;
  IF to_jsonb(NEW) - 'superseded_by_id' - 'updated_at'
     IS DISTINCT FROM to_jsonb(OLD) - 'superseded_by_id' - 'updated_at' THEN
    RAISE EXCEPTION
      'LVRF: value_run % is locked and immutable. Relock by creating a new run '
      'that supersedes it — do not edit history.', OLD.id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_runs_locked_immutable ON value_runs;
CREATE TRIGGER value_runs_locked_immutable
  BEFORE UPDATE ON value_runs
  FOR EACH ROW EXECUTE FUNCTION lvrf_locked_run_immutable();

-- 5c. DEFECT-003 closure — full governance triad for value_runs;
-- record_documents gets audit and a delete guard with its own remedy text.
-- Neither is in the "governed" array in section 4: value_runs already has a
-- bespoke trigger here in section 5, and record_documents needs a
-- non-default delete-guard argument, so both are attached explicitly rather
-- than through the generic loop.

-- value_runs already carries value_runs_locked_immutable above, BEFORE
-- UPDATE. Adding value_runs_audit as AFTER UPDATE is safe by trigger TIMING,
-- not trigger naming: Postgres fires every BEFORE trigger on a table before
-- any AFTER trigger on that table, regardless of alphabetical order. So if
-- locked_immutable rejects an UPDATE on a locked run, the statement aborts
-- before value_runs_audit ever runs — no audit row is ever written for a
-- write that never happened. Do not rely on trigger-name ordering here or
-- anywhere else in this file; rely on timing.
DROP TRIGGER IF EXISTS value_runs_audit ON value_runs;
CREATE TRIGGER value_runs_audit
  AFTER INSERT OR UPDATE ON value_runs
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS value_runs_touch ON value_runs;
CREATE TRIGGER value_runs_touch
  BEFORE UPDATE ON value_runs
  FOR EACH ROW EXECUTE FUNCTION lvrf_touch();

DROP TRIGGER IF EXISTS value_runs_no_delete ON value_runs;
CREATE TRIGGER value_runs_no_delete
  BEFORE DELETE ON value_runs
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete();

-- record_documents is a rendered disclosure record with no deleted_at
-- column. Its retirement mechanism is document_version — see the UNIQUE
-- constraint on (value_outcome_id, document_version) in the first
-- migration: a stale version is superseded by rendering a new one, never
-- soft-deleted. The generic "Set deleted_at instead" remedy would therefore
-- be permanently false for this table, not just false until a later
-- migration, so it passes its own remedy text as a trigger argument.
DROP TRIGGER IF EXISTS record_documents_audit ON record_documents;
CREATE TRIGGER record_documents_audit
  AFTER INSERT OR UPDATE ON record_documents
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS record_documents_no_delete ON record_documents;
CREATE TRIGGER record_documents_no_delete
  BEFORE DELETE ON record_documents
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'This is an immutable disclosure record with no soft-delete path; supersede by rendering a new document_version.'
  );

-- 5d. A simulated person may not attest, assess, resolve a citation, or
-- verify a value outcome. AMD-005 Article I, enforced: a synthetic actor is
-- not the customer's named human, regardless of what a column says it
-- attests to.
--
-- One function across three tables, keyed on TG_TABLE_NAME rather than
-- three near-identical functions. NEW's columns differ by table, so which
-- column is read is decided by TG_TABLE_NAME branches BEFORE any column is
-- referenced — evidence has no assessed_by_person_id, and referencing it
-- unconditionally would fail at runtime on an evidence row. Exactly one
-- SELECT resolves every id gathered from those branches against persons in
-- a single lookup; the four IF blocks after it each raise their own
-- message so the reason is named, not just that one fired.
--
-- CONSEQUENCE: trigger count goes 46 -> 49. Three new triggers —
-- assessments_no_simulated_attestor, evidence_no_simulated_attestor,
-- value_outcomes_no_simulated_attestor. Reconciled by LIST below, not by
-- total: a count that reconciles is not proof the right things are
-- present; the full trigger list is the only valid check.

CREATE OR REPLACE FUNCTION lvrf_block_simulated_attestor() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  assessor_id  uuid;
  attestor_id  uuid;
  resolver_id  uuid;
  verifier_id  uuid;
  assessor_sim boolean;
  attestor_sim boolean;
  resolver_sim boolean;
  verifier_sim boolean;
  committer_id uuid;
BEGIN
  IF TG_TABLE_NAME = 'assessments' THEN
    assessor_id := NEW.assessed_by_person_id;
  ELSIF TG_TABLE_NAME = 'evidence' THEN
    attestor_id := NEW.attested_by_person_id;
    resolver_id := NEW.citation_resolved_by_person_id;
    -- §46 item 5 (Brad, 24 Nov 2026, the later ruling's first dates): evidence cannot be dated after it was recorded.
    -- §31's rule and margin: the UTC date no later than today's UTC date plus one day, read when set or changed only.
    IF NEW.attested_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.attested_at IS DISTINCT FROM OLD.attested_at)
       AND (NEW.attested_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
      RAISE EXCEPTION 'LVRF: evidence: The attestation date can''t be later than today.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_attested_not_future';
    END IF;
    IF NEW.captured_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.captured_at IS DISTINCT FROM OLD.captured_at)
       AND (NEW.captured_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
      RAISE EXCEPTION 'LVRF: evidence: The capture date can''t be later than today.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_captured_not_future';
    END IF;
  ELSIF TG_TABLE_NAME = 'value_outcomes' THEN
    verifier_id := NEW.verified_by_person_id;
    committer_id := NEW.committed_by_person_id;
    -- §46 item 5: the baseline's date (W4), the same rule.
    IF NEW.baseline_measured_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.baseline_measured_at IS DISTINCT FROM OLD.baseline_measured_at)
       AND (NEW.baseline_measured_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: The baseline date can''t be later than today.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_baseline_not_future';
    END IF;
    -- §31 D1, D2, D4 (Brad, 24 Nov 2026): a walk date's UTC date is no later than today's UTC date plus one day (every
    -- local today on Earth, and nothing later). Checked when the date is set or changed; a row recorded earlier is
    -- never re-read.
    IF NEW.committed_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.committed_at IS DISTINCT FROM OLD.committed_at)
       AND (NEW.committed_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: The commit date can''t be later than today.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_commit_not_future';
    END IF;
    IF NEW.actual_measured_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.actual_measured_at IS DISTINCT FROM OLD.actual_measured_at)
       AND (NEW.actual_measured_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: The measurement date can''t be later than today.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_measure_not_future';
    END IF;
    IF NEW.verified_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.verified_at IS DISTINCT FROM OLD.verified_at)
       AND (NEW.verified_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: The verification date can''t be later than today.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_verify_not_future';
    END IF;
  END IF;

  IF assessor_id IS NULL AND attestor_id IS NULL
     AND resolver_id IS NULL AND verifier_id IS NULL AND committer_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT pa.simulated, pt.simulated, pr.simulated, pv.simulated
    INTO assessor_sim, attestor_sim, resolver_sim, verifier_sim
    FROM (SELECT 1) AS _
    LEFT JOIN persons pa ON pa.id = assessor_id
    LEFT JOIN persons pt ON pt.id = attestor_id
    LEFT JOIN persons pr ON pr.id = resolver_id
    LEFT JOIN persons pv ON pv.id = verifier_id;

  IF assessor_sim THEN
    RAISE EXCEPTION
      'LVRF: a simulated person may not be the assessor of record. '
      'Attestation requires a real person of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF attestor_sim THEN
    RAISE EXCEPTION
      'LVRF: a simulated person may not attest to evidence. '
      'Attestation requires a real person of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF resolver_sim THEN
    RAISE EXCEPTION
      'LVRF: a simulated person may not resolve a citation. '
      'Attestation requires a real person of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF verifier_sim THEN
    RAISE EXCEPTION
      'LVRF: a simulated person may not verify a value outcome. '
      'Attestation requires a real person of record.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF TG_TABLE_NAME = 'value_outcomes' THEN
    -- §29 D4, D6 (Brad, 24 Nov 2026): only a customer-side person at the account commits to a target or verifies an
    -- actual, by the one rule credit reads (lvrf_customer_side_reason). Checked when the commitment or verification
    -- is made, or its person changes; a role revoked later does not undo it, and a row recorded before this rule is
    -- never read by it.
    IF NEW.committed_by_person_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.committed_by_person_id IS DISTINCT FROM OLD.committed_by_person_id
            OR (OLD.committed_at IS NULL AND NEW.committed_at IS NOT NULL))
       AND lvrf_customer_side_reason(NEW.committed_by_person_id, NEW.institution_id) IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: only a customer-side person at the account can commit to a target. % is not: %.',
        coalesce((SELECT full_name FROM persons WHERE id = NEW.committed_by_person_id), 'That person'),
        lvrf_customer_side_reason(NEW.committed_by_person_id, NEW.institution_id)
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_committer_customer_side';
    END IF;
    IF NEW.verified_by_person_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.verified_by_person_id IS DISTINCT FROM OLD.verified_by_person_id
            OR (OLD.verified_at IS NULL AND NEW.verified_at IS NOT NULL))
       AND lvrf_customer_side_reason(NEW.verified_by_person_id, NEW.institution_id) IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: only a customer-side person at the account can verify an actual. % is not: %.',
        coalesce((SELECT full_name FROM persons WHERE id = NEW.verified_by_person_id), 'That person'),
        lvrf_customer_side_reason(NEW.verified_by_person_id, NEW.institution_id)
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_verifier_customer_side';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS assessments_no_simulated_attestor ON assessments;
CREATE TRIGGER assessments_no_simulated_attestor
  BEFORE INSERT OR UPDATE ON assessments
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_simulated_attestor();

DROP TRIGGER IF EXISTS evidence_no_simulated_attestor ON evidence;
CREATE TRIGGER evidence_no_simulated_attestor
  BEFORE INSERT OR UPDATE ON evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_simulated_attestor();

DROP TRIGGER IF EXISTS value_outcomes_no_simulated_attestor ON value_outcomes;
CREATE TRIGGER value_outcomes_no_simulated_attestor
  BEFORE INSERT OR UPDATE ON value_outcomes
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_simulated_attestor();

-- 5e. Supersession chain sanity — fourteen tables carry superseded_by_id,
-- and until now nothing enforced what supersession MEANS beyond the bare
-- foreign key. A row could point at itself, supersede an already-superseded
-- row (two claimants), point backwards in time, or form a cycle. A broken
-- chain is worse than no chain: the chain is what makes "what did we
-- believe before" answerable, and it cannot fork or loop.
--
-- Mechanical integrity rules, not constitutional ones — no AMENDMENT-005
-- citation here. These four rules would hold even if AMENDMENT-005 did not
-- exist; they govern the shape of the supersession graph, not who may
-- attest to what.
--
-- One function across fourteen tables, keyed on TG_TABLE_NAME, the same
-- pattern as 5d. Two dynamic lookups, not one: the first resolves the
-- target row's own created_at/deleted_at — rules 2 and 4 together, a
-- single query, matching 5a/5d's shape — and the second checks whether any
-- OTHER row already claims the same successor (rule 3), a structurally
-- different question the first query cannot also answer.
--
-- CONSEQUENCE: trigger count goes 49 -> 63. Fourteen new triggers, one per
-- table in the loop below. Reconciled by LIST in the Verification block,
-- not by total — a count that reconciles is not proof the right things are
-- present.

CREATE OR REPLACE FUNCTION lvrf_supersession_is_sane() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  target_created_at timestamptz;
  target_deleted_at timestamptz;
  already_claimed boolean;
BEGIN
  IF NEW.superseded_by_id IS NULL THEN RETURN NEW; END IF;

  -- Rule 1: not self.
  IF NEW.superseded_by_id = NEW.id THEN
    RAISE EXCEPTION
      'LVRF: % % cannot supersede itself (superseded_by_id = id).',
      TG_TABLE_NAME, NEW.id
      USING ERRCODE = 'check_violation';
  END IF;

  -- Rules 2 & 4: one lookup for both — the target must exist, must not be
  -- retired, and must be newer than the row it supersedes.
  EXECUTE format('SELECT created_at, deleted_at FROM %I WHERE id = $1', TG_TABLE_NAME)
    INTO target_created_at, target_deleted_at
    USING NEW.superseded_by_id;

  IF target_created_at IS NULL THEN
    RAISE EXCEPTION
      'LVRF: % %.superseded_by_id (%) does not exist.',
      TG_TABLE_NAME, TG_TABLE_NAME, NEW.superseded_by_id
      USING ERRCODE = 'check_violation';
  END IF;

  IF target_deleted_at IS NOT NULL THEN
    RAISE EXCEPTION
      'LVRF: % % cannot supersede %, which is already retired (deleted_at is set).',
      TG_TABLE_NAME, NEW.id, NEW.superseded_by_id
      USING ERRCODE = 'check_violation';
  END IF;

  -- NEW is the row having ITS OWN superseded_by_id set — the predecessor
  -- being replaced. target (looked up above) is the successor it points
  -- at. The successor must be newer than what it replaces; violation is
  -- target_created_at <= NEW.created_at, not the other way around.
  IF target_created_at <= NEW.created_at THEN
    RAISE EXCEPTION
      'LVRF: % %.superseded_by_id (%) is not newer than the row it supersedes (%). '
      'A superseding row must be newer than what it replaces, or the chain runs backwards in time.',
      TG_TABLE_NAME, TG_TABLE_NAME, NEW.superseded_by_id, NEW.id
      USING ERRCODE = 'check_violation';
  END IF;

  -- Rule 3: the target may not already be claimed as the successor of a
  -- DIFFERENT row. Excludes NEW's own id so re-saving an unchanged row does
  -- not conflict with itself.
  EXECUTE format(
    'SELECT EXISTS (SELECT 1 FROM %I WHERE superseded_by_id = $1 AND id <> $2)',
    TG_TABLE_NAME)
    INTO already_claimed
    USING NEW.superseded_by_id, NEW.id;

  IF already_claimed THEN
    RAISE EXCEPTION
      'LVRF: % % is already claimed as the successor of a different % row. '
      'Two rows superseded by the same successor forks the chain.',
      TG_TABLE_NAME, NEW.superseded_by_id, TG_TABLE_NAME
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END $$;

DO $$
DECLARE t text;
  supersession_governed text[] := ARRAY[
    'assessments', 'business_metrics', 'capabilities', 'engagements', 'evidence',
    'heartbeats', 'institutions', 'offerings', 'persons', 'reflections',
    'stewardship_returns', 'tenants', 'value_outcomes', 'value_runs',
    -- 0019: industry_measures carries superseded_by_id and follows the
    -- same chain-sanity rules as every other table here. industries does
    -- not — it has no superseded_by_id column — so it is absent from
    -- this list, not just from the governed array above.
    'industry_measures',
    -- 0024: institution_facts — corrections supersede, so the chain must
    -- obey the same sanity rules as every other superseding table.
    'institution_facts',
    -- 0034 (Q4h): an entity is corrected by superseding it (3.0 item 3).
    'institution_entities',
    -- 0035 (O1): a lever is corrected by superseding it.
    'value_levers',
    -- 0036 (O2): hypotheses and reference-example markers are governed rows,
    -- corrected by supersession.
    'value_hypotheses', 'reference_example_markers'
  ];
BEGIN
  FOREACH t IN ARRAY supersession_governed LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_supersession_sane', t);
    EXECUTE format(
      'CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON %I
         FOR EACH ROW EXECUTE FUNCTION lvrf_supersession_is_sane()', t || '_supersession_sane', t);
  END LOOP;
END $$;

-- ------------------------------------------------------------------
-- Known ungoverned tables — not closed by this change
-- ------------------------------------------------------------------
-- CLOSED 11 October 2026 by section 17 (L16): lvrf_audit_composite and
-- _no_delete on all four. The note below is kept as the reason it was open.
--
-- value_outcome_evidence, offering_capabilities, person_roles, and
-- reflection_evidence carry no _audit/_touch/_no_delete triggers. All four
-- are composite-key junction tables with no id column, and lvrf_audit()
-- above hardcodes NEW.id::text — attaching it as-is would create cleanly and
-- then fail the first time a row is written on any of them. Closing this gap
-- needs either a variant audit function keyed on the composite primary key,
-- or a schema change adding a surrogate id to each table. That decision has
-- not been made; do not close it by adding these tables to the governed
-- array in section 4 unmodified.
--
-- hardening_manifest is a fifth ungoverned table, deliberately, for a
-- different reason: see section 14. It is TRUNCATEd and repopulated by this
-- file on every run, so a _no_delete guard on it would make hardening.sql
-- fail against its own manifest, and _audit/_touch are meaningless on a
-- table with no UPDATEs. Do not add it to the governed array.

-- ------------------------------------------------------------------
-- 6. Append-only privileges
-- ------------------------------------------------------------------
-- The app can write history and read it. Its code paths cannot rewrite it.
-- This is FA-001's "AI may never rewrite history", applied to humans and
-- agents alike. NOT YET UNBREAKABLE AT THE ROLE LEVEL: lvrf_app owns
-- audit_log and heartbeat_events (migrations run as it), and an owner can
-- GRANT these privileges back to itself (shown on the prod copy, 12 Oct
-- 2026). Pending OWN-1 (LVRF_PLAN): a separate owner role, so lvrf_app
-- holds only the privileges below.

REVOKE UPDATE, DELETE, TRUNCATE ON audit_log        FROM lvrf_app;
REVOKE UPDATE, DELETE, TRUNCATE ON heartbeat_events FROM lvrf_app;

GRANT SELECT, INSERT ON audit_log        TO lvrf_app;
GRANT SELECT, INSERT ON heartbeat_events TO lvrf_app;
GRANT USAGE, SELECT ON SEQUENCE audit_log_id_seq        TO lvrf_app;
GRANT USAGE, SELECT ON SEQUENCE heartbeat_events_id_seq TO lvrf_app;

-- ------------------------------------------------------------------
-- 7. 0003 · run attribution, deferred
-- ------------------------------------------------------------------
-- DEFERRABLE INITIALLY DEFERRED so a walk can emit events referencing a run
-- that is inserted at the end of the same transaction. Checked at COMMIT.
--
-- Drizzle cannot express DEFERRABLE, so `schema.ts` declares the column
-- without a reference and the constraint lives here. Adding `.references()`
-- there would create a second, non-deferred constraint and break atomicity.

ALTER TABLE heartbeat_events DROP CONSTRAINT IF EXISTS heartbeat_events_value_run_fk;
ALTER TABLE heartbeat_events
  ADD CONSTRAINT heartbeat_events_value_run_fk
  FOREIGN KEY (value_run_id) REFERENCES value_runs(id)
  ON DELETE RESTRICT
  DEFERRABLE INITIALLY DEFERRED;

-- ------------------------------------------------------------------
-- 8. 2.0 item 2, part A — refusals: an immutable record of authority
--    exercised
-- ------------------------------------------------------------------
-- A refusal is a FACT, not a governed claim (db/schema.ts) — no
-- deleted_at, no status, no version, nothing that ever changes. It gets a
-- delete guard only:
--   no _audit — audit_log's contract is old_row/new_row, a CHANGE; a
--   refusal has neither, so there is nothing for lvrf_audit() to record
--   no _touch — there is no updated_at; the row never changes
-- Same shape as 5c's record_documents_no_delete: its own remedy text,
-- because the generic "Set deleted_at instead" is permanently false here,
-- not just false until a later migration.
--
-- LIMITATION, restated at the point of enforcement: this trigger protects
-- a refusals ROW once one exists. It does not create one. This records
-- refusals arriving through an ENDPOINT — a gate refusal raised directly
-- in a psql session, which is every gate test to date, still leaves
-- nothing, because the trigger raises and no application is listening.
-- No writer exists yet; do not describe this as complete coverage.
--
-- CONSEQUENCE: trigger count goes 63 -> 64.

DROP TRIGGER IF EXISTS refusals_no_delete ON refusals;
CREATE TRIGGER refusals_no_delete
  BEFORE DELETE ON refusals
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'This is an immutable record of an attempt that was refused; it cannot be deleted, because the attempt happened.'
  );

-- ------------------------------------------------------------------
-- 9. Citation resolution is final
-- ------------------------------------------------------------------
-- A citation resolution could previously be rewritten or reversed once set.
-- evidence_resolution_requires_human (CHECK, db/schema.ts) enforces that a
-- resolution carries a named person and a timestamp; nothing prevented
-- those values being changed afterwards, or citation_resolved being
-- flipped back to false.
--
-- WHY THIS MATTERS: the Deep Research seam. LVRF does not produce
-- AI-sourced evidence — it accepts it from outside and governs it. The
-- ONLY thing standing between AI-sourced text and verified evidence is a
-- named human resolving the citation. A gate that can be quietly reopened
-- is not a gate.
--
-- Modeled on lvrf_locked_run_immutable (5b): keyed on the row's PRIOR
-- state, so the first write (false -> true, setting the resolution) passes
-- and every later one is caught — a one-way door that closes behind
-- itself. Unlike locked_run_immutable, this does not freeze the whole row:
-- only the three resolution columns are frozen once set. Every other
-- column on evidence stays editable — this freezes the RESOLUTION, not the
-- evidence row.
--
-- WHAT THIS DOES NOT DO: it does not prevent a resolution being
-- SUPERSEDED. Creating a new evidence row that supersedes this one is the
-- sanctioned correction path, and lvrf_supersession_is_sane (5e) already
-- governs that chain. Immutability here means "not silently edited," not
-- "never correctable."
--
-- CONSEQUENCE: trigger count goes 64 -> 65.

-- Q4k (Brad, 12 Oct 2026): AI ORIGIN IS PERMANENT. ai_sourced, once true,
-- stays true on the row for good — before or after the citation is opened.
-- Opening a citation records that a named human checked the source; it
-- does not launder where the text came from. Folded into this function (no
-- new trigger): it is the same gate, keyed on the same row.
CREATE OR REPLACE FUNCTION lvrf_resolution_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.ai_sourced AND NOT NEW.ai_sourced THEN
    RAISE EXCEPTION
      'LVRF: evidence % is AI-sourced, and stays so: opening its citation records that a person '
      'checked the source; it does not change where the text came from.', OLD.id
      USING ERRCODE = 'check_violation';
  END IF;
  -- Unresolved is the normal case and is not governed further.
  IF NOT OLD.citation_resolved THEN RETURN NEW; END IF;

  IF NEW.citation_resolved IS DISTINCT FROM OLD.citation_resolved
     OR NEW.citation_resolved_by_person_id IS DISTINCT FROM OLD.citation_resolved_by_person_id
     OR NEW.citation_resolved_at IS DISTINCT FROM OLD.citation_resolved_at THEN
    RAISE EXCEPTION
      'LVRF: evidence % citation resolution is final. A resolved citation is the human '
      'gate between AI-sourced text and verified evidence, and it cannot be rewritten or '
      'reversed once set. Supersede the evidence row instead.', OLD.id
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS evidence_resolution_is_final ON evidence;
CREATE TRIGGER evidence_resolution_is_final
  BEFORE UPDATE ON evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_resolution_is_final();

-- ------------------------------------------------------------------
-- 10. 2.0 item 5 — research_results governance
-- ------------------------------------------------------------------
-- research_results (db/schema.ts) holds parsed research fields pending a
-- human accept/reject decision — see the migration comment on
-- db/drizzle/0018_dusty_gideon.sql for why parsing and accepting are
-- different facts.
--
-- Full triad, individually declared rather than through the section 4
-- loop: research_results needs a NON-GENERIC _no_delete remedy (a parsed
-- result records what an agent returned and what a person decided about
-- it — there is no deleted_at column, so "Set deleted_at instead" would be
-- permanently false), the same reason record_documents (5c) and refusals
-- (8) are declared here rather than added to the governed array unmodified.
--
-- _touch is bespoke, not the generic lvrf_touch(): this table has no
-- updated_at column, and the generic function would fail on the first
-- UPDATE with "record NEW has no field updated_at". What DOES need to be
-- server-set rather than caller-supplied is reviewed_at — the review
-- decision is the only UPDATE this table's design allows, so
-- lvrf_touch_reviewed_at() stamps reviewed_at on every UPDATE the same way
-- lvrf_touch() stamps updated_at everywhere else. One pattern, a different
-- column, because this table has no updated_at to reuse. It does not set
-- reviewed_by_person_id — a person cannot be inferred the way "now" can,
-- so that column stays caller-supplied and is what
-- research_results_review_is_complete (0018) actually checks alongside it.
--
-- Q4b (0031) widened _touch to INSERT as well, and renamed its function
-- lvrf_research_results_stamps() (lvrf_touch_reviewed_at() is dropped
-- below, once nothing uses it). parsed_at is now server-set too: stamped
-- now() on INSERT, whatever the caller sent, and frozen on UPDATE. That is
-- what gives research_results_untracked_predates_prompts (0031) its force
-- — the CHECK says an untracked row was parsed before the cut-off, and
-- this makes parsed_at a fact the caller cannot choose, so no new row,
-- even by direct SQL, can claim to predate prompt tracking. Same trigger,
-- one more event: the distinct count is unchanged.
--
-- CONSEQUENCE: trigger count goes 65 -> 68.

CREATE OR REPLACE FUNCTION lvrf_research_results_stamps() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.parsed_at := now();
  ELSE
    NEW.parsed_at := OLD.parsed_at;
    -- §46 (L54 (a)): stamped when the review is made, never again (research_results_review_final, section 41).
    NEW.reviewed_at := CASE WHEN OLD.review_state::text = 'pending' THEN now() ELSE OLD.reviewed_at END;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_results_audit ON research_results;
CREATE TRIGGER research_results_audit
  AFTER INSERT OR UPDATE ON research_results
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS research_results_touch ON research_results;
CREATE TRIGGER research_results_touch
  BEFORE INSERT OR UPDATE ON research_results
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_results_stamps();
DROP FUNCTION IF EXISTS lvrf_touch_reviewed_at();

DROP TRIGGER IF EXISTS research_results_no_delete ON research_results;
CREATE TRIGGER research_results_no_delete
  BEFORE DELETE ON research_results
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A parsed research result records what an agent returned and what a person decided about it; it cannot be deleted.'
  );

-- ------------------------------------------------------------------
-- 11. 2.0 item 5, industry packs step 1 — industries governance
-- ------------------------------------------------------------------
-- industry_measures (db/schema.ts) needs nothing here: it is a fully
-- governed row — status, version, superseded_by_id, steward_person_id,
-- created_at, updated_at, deleted_at, same shape as business_metrics — so
-- it was added to the `governed` array (section 4) and the
-- `supersession_governed` array (section 5e) above rather than declared
-- individually. See db/drizzle/0019_*.sql for what the table is and why
-- it is not a business_metrics row.
--
-- industries (db/schema.ts) is NOT fully governed, and that is a
-- decision, not an oversight. It is TENANT-SCOPED REFERENCE DATA — a
-- taxonomy seeded from one tenant's own vocabulary, extended by inserting
-- a row, not walked through a draft/ratify/retire lifecycle. It carries
-- no updated_at, no superseded_by_id, no deleted_at, so three of the four
-- standard triggers either don't apply or would fail outright:
--
--   _audit              yes. lvrf_audit() only needs NEW.id, present on
--                        every table, and recording who added an industry
--                        and when is useful.
--   _touch               NO. There is no updated_at column for
--                        lvrf_touch() to stamp; attaching it would fail
--                        on the first UPDATE with "record NEW has no
--                        field updated_at".
--   _no_delete           yes, but with ITS OWN remedy text, same pattern
--                        as record_documents (5c) and refusals (8):
--                        there is no deleted_at column, so the generic
--                        "Set deleted_at instead" would be a false
--                        instruction.
--   _supersession_sane   NO. lvrf_supersession_is_sane() (5e) reads
--                        NEW.superseded_by_id unconditionally; there is
--                        no such column here, so attaching it would fail
--                        on every INSERT.
--
-- Declared individually rather than through section 4's loop for the same
-- reason record_documents and refusals are: this table's shape does not
-- match what the generic loop assumes.
--
-- CONSEQUENCE: trigger count goes 68 -> 74. Six new triggers —
-- industry_measures_audit, industry_measures_touch,
-- industry_measures_no_delete (via section 4's loop),
-- industry_measures_supersession_sane (via section 5e's loop), plus
-- industries_audit and industries_no_delete (declared here). Reconciled
-- by LIST in the Verification block below, not by total.

DROP TRIGGER IF EXISTS industries_audit ON industries;
CREATE TRIGGER industries_audit
  AFTER INSERT OR UPDATE ON industries
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS industries_no_delete ON industries;
CREATE TRIGGER industries_no_delete
  BEFORE DELETE ON industries
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'This is tenant-scoped reference data with no soft-delete path; an unwanted industry stays, unused, rather than being deleted.'
  );

-- ------------------------------------------------------------------
-- 12. 2.0 item 5, industry packs step 2 — industry_measure_exclusions
--     governance
-- ------------------------------------------------------------------
-- industry_measure_exclusions (db/schema.ts) is a measure tested and
-- REJECTED for an industry — kept so the same wrong proposal is not made
-- twice, the same argument that produced refusals (section 8). Same
-- insert-only shape: no deleted_at, no superseded_by_id, no status, no
-- version, so it is declared individually rather than through section 4's
-- loop, for the same reason industries (section 11) is:
--
--   _audit              yes, generic — lvrf_audit() only needs NEW.id.
--                        Unlike refusals, which gets no _audit because
--                        the row IS the record of the event and a second
--                        audit_log entry would duplicate it, an exclusion
--                        is a business judgement about a MEASURE, not a
--                        record of an access attempt — worth its own
--                        audit trail if a person's reasoning is ever
--                        corrected by re-inserting under a new row.
--   _touch               NO. There is no updated_at column.
--   _no_delete           yes, with its own remedy text, same pattern as
--                        refusals (8) and industries (11): there is no
--                        deleted_at column, so the generic "Set
--                        deleted_at instead" would be a false
--                        instruction.
--   _supersession_sane   NO. There is no superseded_by_id column.
--
-- CONSEQUENCE: trigger count goes 74 -> 76. Two new triggers —
-- industry_measure_exclusions_audit, industry_measure_exclusions_no_delete.
-- Reconciled by LIST in the Verification block below, not by total.

DROP TRIGGER IF EXISTS industry_measure_exclusions_audit ON industry_measure_exclusions;
CREATE TRIGGER industry_measure_exclusions_audit
  AFTER INSERT OR UPDATE ON industry_measure_exclusions
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS industry_measure_exclusions_no_delete ON industry_measure_exclusions;
CREATE TRIGGER industry_measure_exclusions_no_delete
  BEFORE DELETE ON industry_measure_exclusions
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'This is an immutable record of a measure tested and rejected for an industry; it cannot be deleted, because the rejection happened.'
  );

-- ------------------------------------------------------------------
-- 13. 2.0 item 5, industry packs step 5 — capability_industry_measures
--     governance
-- ------------------------------------------------------------------
-- capability_industry_measures (db/schema.ts) records a JUDGEMENT with
-- an author: which industry measure a capability claims to move, and by
-- what mechanism. Insert-only, same shape as industry_measure_exclusions
-- and refusals: no deleted_at, no superseded_by_id, no status, no
-- version, so it is declared individually rather than through section
-- 4's loop, for the same reason industries (11) and
-- industry_measure_exclusions (12) are:
--
--   _audit              yes, generic — lvrf_audit() needs NEW.id, and
--                        UNLIKE offering_capabilities this table HAS one.
--                        See db/drizzle/0023_*.sql for why: a claim with
--                        no audit trail defeats the point of
--                        claimed_by_person_id, where offering_capabilities
--                        records a structural attachment nobody judged.
--   _touch               NO. There is no updated_at column.
--   _no_delete           yes, with its own remedy text, same pattern as
--                        refusals (8), industries (11) and
--                        industry_measure_exclusions (12): there is no
--                        deleted_at column, so the generic "Set
--                        deleted_at instead" would be a false
--                        instruction. Remedy text points at superseding
--                        the CAPABILITY, since that is how a claim made
--                        here is actually withdrawn.
--   _supersession_sane   NO. There is no superseded_by_id column.
--
-- THIS DOES NOT CLOSE the "Known ungoverned tables" gap noted after
-- section 5e — offering_capabilities, value_outcome_evidence,
-- person_roles and reflection_evidence still have no _audit, for the
-- same NEW.id::text limitation. capability_industry_measures sidesteps
-- the gap for itself, by having an id column; it does not fix
-- lvrf_audit() for composite-key tables in general, which remains a
-- separate, undecided question.
--
-- CONSEQUENCE: trigger count goes 76 -> 78. Two new triggers —
-- capability_industry_measures_audit,
-- capability_industry_measures_no_delete. Reconciled by LIST in the
-- Verification block below, not by total.

DROP TRIGGER IF EXISTS capability_industry_measures_audit ON capability_industry_measures;
CREATE TRIGGER capability_industry_measures_audit
  AFTER INSERT OR UPDATE ON capability_industry_measures
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS capability_industry_measures_no_delete ON capability_industry_measures;
CREATE TRIGGER capability_industry_measures_no_delete
  BEFORE DELETE ON capability_industry_measures
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'This is an immutable record of a claim that a capability moves an industry measure; it cannot be deleted, because the claim was made. To withdraw it, supersede the capability instead.'
  );

-- ------------------------------------------------------------------
-- 15. Sign-in P1 (0027) — person_credentials and sessions
--     (placed before section 14 so the manifest, which reads back every
--     trigger this run created, includes these two)
-- ------------------------------------------------------------------
-- Both tables are insert + revoke: a credential is rotated by marking the
-- current row revoked_at and inserting a new one; a session ends by
-- revoked_at or by expiry. Neither has deleted_at, so the generic "Set
-- deleted_at instead" remedy would be false — each gets its own text,
-- same pattern as refusals (8), industries (11), exclusions (12).
--
--   _audit      NO, deliberately. lvrf_audit() copies whole rows into
--               audit_log, which is append-only and can never be cleaned;
--               auditing these tables would put password hashes and
--               session-token hashes into it permanently.
--   _touch      NO. Neither table has updated_at.
--   _no_delete  YES, both.
--
-- CONSEQUENCE: trigger count goes 82 -> 84. Two new triggers —
-- person_credentials_no_delete, sessions_no_delete. Reconciled by LIST in
-- the Verification block below, not by total.

DROP TRIGGER IF EXISTS person_credentials_no_delete ON person_credentials;
CREATE TRIGGER person_credentials_no_delete
  BEFORE DELETE ON person_credentials
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A credential is never deleted. To replace a password, revoke the current credential (set revoked_at) and insert a new one — scripts/set_password.ts does both.'
  );

DROP TRIGGER IF EXISTS sessions_no_delete ON sessions;
CREATE TRIGGER sessions_no_delete
  BEFORE DELETE ON sessions
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A session is never deleted. To end it, set revoked_at; an expired session is already unusable.'
  );

-- ------------------------------------------------------------------
-- 16. 3.0 Band A item 1 (0029) — access_grants: only the steward grants
--     (placed before section 14 so the manifest includes these three)
-- ------------------------------------------------------------------
-- An access grant is a record of a decision that is Brad's alone (3.0
-- draft Q2, D4: tenants.steward_person_id). Insert + revoke, no
-- deleted_at, no updated_at, no superseded_by_id — declared individually,
-- like sections 11-13 and 15:
--
--   _audit              yes. Unlike person_credentials (15), nothing secret
--                       is in the row; who granted whom, when and why is
--                       exactly what the audit log is for.
--   _touch              NO. There is no updated_at column.
--   _no_delete          yes, with its own remedy text.
--   _steward_only       NEW. The rule "only the steward grants" held by
--                       the database, not by the scripts alone:
--                         INSERT — the grantee is current, non-simulated
--                           vendor staff of NEW.tenant_id; the tenant has
--                           a steward; granted_by IS that steward; no
--                           revocation fields yet.
--                         UPDATE — nothing changes but the revocation,
--                           written once (OLD.revoked_at IS NULL), and
--                           revoked_by IS the steward.
--                       The steward's own first grant (grantor = grantee)
--                       passes the same rule: it is the bootstrap.
--
-- TRUST ROOT, stated rather than hidden: the postgres superuser can
-- disable or bypass any trigger, and SSH to the box reaches it. That is
-- accepted (BUILD_STATUS, Band A). These triggers bind the APP'S CODE
-- PATHS: every route, and every script that writes through them. They do
-- NOT yet bind the lvrf_app ROLE: migrations run as lvrf_app, so it owns
-- the tables, and a table's owner can drop or disable its triggers and
-- re-grant itself revoked privileges (shown as lvrf_app on the prod copy,
-- 12 Oct 2026). Role-level protection is pending OWN-1 (LVRF_PLAN).
--
-- CONSEQUENCE: trigger count goes 84 -> 87. Three new triggers —
-- access_grants_audit, access_grants_no_delete,
-- access_grants_steward_only. Reconciled by LIST in the Verification
-- block below, not by total.

CREATE OR REPLACE FUNCTION lvrf_access_grant_steward_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  grantee_tenant uuid;
  grantee_ok boolean;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF steward IS NULL THEN
    RAISE EXCEPTION 'LVRF: access_grants: tenant % has no steward; set one (scripts/set_steward.ts) before granting access.', NEW.tenant_id
      USING ERRCODE = 'check_violation';
  END IF;

  IF TG_OP = 'INSERT' THEN
    SELECT p.tenant_id,
           (p.simulated = false AND p.deleted_at IS NULL AND p.superseded_by_id IS NULL)
      INTO grantee_tenant, grantee_ok
      FROM persons p WHERE p.id = NEW.person_id;
    IF grantee_tenant IS DISTINCT FROM NEW.tenant_id OR NOT coalesce(grantee_ok, false) THEN
      RAISE EXCEPTION 'LVRF: access_grants: % is not current, non-simulated vendor staff of tenant %.', NEW.person_id, NEW.tenant_id
        USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.granted_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: access_grants: only the tenant''s steward may grant access.'
        USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.revoked_at IS NOT NULL OR NEW.revoked_by_person_id IS NOT NULL OR NEW.revocation_reason IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: access_grants: a grant is inserted unrevoked; revocation is a later act.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
  END IF;

  -- UPDATE: only the revocation, once, by the steward.
  IF OLD.revoked_at IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: access_grants: grant % is already revoked; a revocation is not amended.', OLD.id
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.person_id IS DISTINCT FROM OLD.person_id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.granted_by_person_id IS DISTINCT FROM OLD.granted_by_person_id
     OR NEW.granted_at IS DISTINCT FROM OLD.granted_at OR NEW.reason IS DISTINCT FROM OLD.reason THEN
    RAISE EXCEPTION 'LVRF: access_grants: only the revocation may be written after a grant is made.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.revoked_at IS NOT NULL AND NEW.revoked_by_person_id IS DISTINCT FROM steward THEN
    RAISE EXCEPTION 'LVRF: access_grants: only the tenant''s steward may revoke access.'
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS access_grants_steward_only ON access_grants;
CREATE TRIGGER access_grants_steward_only
  BEFORE INSERT OR UPDATE ON access_grants
  FOR EACH ROW EXECUTE FUNCTION lvrf_access_grant_steward_only();

DROP TRIGGER IF EXISTS access_grants_audit ON access_grants;
CREATE TRIGGER access_grants_audit
  AFTER INSERT OR UPDATE ON access_grants
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS access_grants_no_delete ON access_grants;
CREATE TRIGGER access_grants_no_delete
  BEFORE DELETE ON access_grants
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'An access grant is never deleted. To end access, revoke it (scripts/revoke_access.ts), which records who revoked it and why.'
  );

-- ------------------------------------------------------------------
-- 17. L16 (Q4, 11 Oct 2026) — the four composite-key link tables
--     (placed before section 14 so the manifest includes these eight)
-- ------------------------------------------------------------------
-- value_outcome_evidence, offering_capabilities, person_roles and
-- reflection_evidence: link rows with a two-column primary key and no id,
-- which is why lvrf_audit() (NEW.id::text) could not be attached — see the
-- "Known ungoverned tables" note after section 5e, now closed by this
-- section. Every write to them in the code is an INSERT (checked by grep,
-- 11 Oct 2026: routes, walkSpine, seeds); nothing UPDATEs or DELETEs them.
--
--   _audit      via lvrf_audit_composite(<key columns>): record_id is the
--               primary-key values joined with '|', in key-column order
--               (e.g. '<value_outcome_id>|<evidence_id>'). audit_log.
--               record_id is text NOT NULL, so this needs no migration and
--               coerces nothing; the full row, key included, is in
--               new_row / old_row as always.
--   _no_delete  yes, with its own remedy text: a link is a fact that was
--               recorded; there is no deleted_at to set.
--
-- CONSEQUENCE: trigger count goes 87 -> 95. Eight new triggers — <table>
-- _audit and <table>_no_delete for each of the four. Reconciled by LIST in
-- the Verification block below, not by total. D3 (driftChecks.ts) then
-- finds no gap.

CREATE OR REPLACE FUNCTION lvrf_audit_composite() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  j_old jsonb;
  j_new jsonb;
  rid text := '';
  i int;
BEGIN
  IF TG_NARGS = 0 THEN
    RAISE EXCEPTION 'LVRF: lvrf_audit_composite on % needs its key columns as trigger arguments.', TG_TABLE_NAME;
  END IF;
  j_new := to_jsonb(NEW);
  IF TG_OP = 'UPDATE' THEN j_old := to_jsonb(OLD); END IF;
  FOR i IN 0 .. TG_NARGS - 1 LOOP
    IF NOT jsonb_exists(j_new, TG_ARGV[i]) THEN
      RAISE EXCEPTION 'LVRF: lvrf_audit_composite on %: % is not a column.', TG_TABLE_NAME, TG_ARGV[i];
    END IF;
    rid := rid || CASE WHEN i > 0 THEN '|' ELSE '' END || (j_new ->> TG_ARGV[i]);
  END LOOP;
  INSERT INTO audit_log (table_name, record_id, operation, actor_person_id, old_row, new_row)
  VALUES (TG_TABLE_NAME, rid, CASE WHEN TG_OP = 'INSERT' THEN 'insert' ELSE 'update' END::audit_operation,
          lvrf_current_actor(), j_old, j_new);
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS value_outcome_evidence_audit ON value_outcome_evidence;
CREATE TRIGGER value_outcome_evidence_audit
  AFTER INSERT OR UPDATE ON value_outcome_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit_composite('value_outcome_id', 'evidence_id');
DROP TRIGGER IF EXISTS value_outcome_evidence_no_delete ON value_outcome_evidence;
CREATE TRIGGER value_outcome_evidence_no_delete
  BEFORE DELETE ON value_outcome_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A link between an outcome and its evidence is never deleted; it records what the evidence was offered to support.'
  );

DROP TRIGGER IF EXISTS offering_capabilities_audit ON offering_capabilities;
CREATE TRIGGER offering_capabilities_audit
  AFTER INSERT OR UPDATE ON offering_capabilities
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit_composite('offering_id', 'capability_id');
DROP TRIGGER IF EXISTS offering_capabilities_no_delete ON offering_capabilities;
CREATE TRIGGER offering_capabilities_no_delete
  BEFORE DELETE ON offering_capabilities
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A link between an offering and a capability is never deleted. To withdraw it, supersede the capability.'
  );

DROP TRIGGER IF EXISTS person_roles_audit ON person_roles;
CREATE TRIGGER person_roles_audit
  AFTER INSERT OR UPDATE ON person_roles
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit_composite('person_id', 'role');
DROP TRIGGER IF EXISTS person_roles_no_delete ON person_roles;
CREATE TRIGGER person_roles_no_delete
  BEFORE DELETE ON person_roles
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A role assignment is never deleted; it records that the person held the role. To end it, supersede the person.'
  );

DROP TRIGGER IF EXISTS reflection_evidence_audit ON reflection_evidence;
CREATE TRIGGER reflection_evidence_audit
  AFTER INSERT OR UPDATE ON reflection_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit_composite('reflection_id', 'evidence_id');
DROP TRIGGER IF EXISTS reflection_evidence_no_delete ON reflection_evidence;
CREATE TRIGGER reflection_evidence_no_delete
  BEFORE DELETE ON reflection_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A link between a reflection and its evidence is never deleted.'
  );

-- ------------------------------------------------------------------
-- 18. Q4b (0031, 11 Oct 2026) — research_prompts: a generated prompt is
--     final (placed before section 14 so the manifest includes these three)
-- ------------------------------------------------------------------
-- research_prompts (db/schema.ts) records the exact text a research agent
-- was given, generated from live rows by POST /api/industries/:id/
-- research-prompts. A research result names the prompt it answered
-- (research_results.prompt_id), so the prompt is the other half of that
-- result's provenance: if its text could change, the result would point at
-- a question nobody asked. research_prompts_sha256_is_the_text (CHECK)
-- holds the hash to the text; this section holds the row still.
--
--   _audit      the generic lvrf_audit(): the table has an id.
--   _no_delete  with its own remedy text: there is no deleted_at to set.
--   _immutable  BEFORE UPDATE, raises on every UPDATE. A prompt that is
--               wrong is replaced by generating a new one; nothing is
--               edited. (So _audit only ever sees INSERTs; it is attached
--               for INSERT OR UPDATE like every other _audit, to keep one
--               shape.)
--
-- CONSEQUENCE: trigger count goes 95 -> 98.

CREATE OR REPLACE FUNCTION lvrf_research_prompt_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION
    'LVRF: research prompt % is final. It is the exact text a research agent was given, '
    'and the results that answered it name it. Generate a new prompt instead.', OLD.id
    USING ERRCODE = 'check_violation';
END $$;

DROP TRIGGER IF EXISTS research_prompts_audit ON research_prompts;
CREATE TRIGGER research_prompts_audit
  AFTER INSERT OR UPDATE ON research_prompts
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS research_prompts_no_delete ON research_prompts;
CREATE TRIGGER research_prompts_no_delete
  BEFORE DELETE ON research_prompts
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A research prompt is the exact text an agent was given; the results that answered it name it. It cannot be deleted.'
  );

DROP TRIGGER IF EXISTS research_prompts_immutable ON research_prompts;
CREATE TRIGGER research_prompts_immutable
  BEFORE UPDATE ON research_prompts
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_prompt_is_final();

-- ------------------------------------------------------------------
-- 19. Q4h (0034, 12 Oct 2026) — one current entity per account, at COMMIT
--     (placed before section 14 so the manifest includes it)
-- ------------------------------------------------------------------
-- institution_entities (db/schema.ts) may have ONE current row (not
-- retired, not superseded) per institution. Not a partial unique index: a
-- correction inserts the successor and THEN points the old row at it
-- (lvrf_supersession_is_sane requires the successor to exist first), and an
-- immediate index refuses the instant both are current — the latent gap
-- 0015 recorded for business_metrics. A CONSTRAINT TRIGGER, DEFERRABLE
-- INITIALLY DEFERRED, runs at COMMIT: by then a correction has pointed the
-- old row, and anything that still leaves two current entities is refused
-- whole. Race: two pinning transactions each see one current row of their
-- own; the routes take the institution's entity rows FOR UPDATE, and this
-- trigger is the database's own backstop.
--
-- CONSEQUENCE: trigger count goes 102 -> 103.

CREATE OR REPLACE FUNCTION lvrf_one_current_entity() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  n int;
BEGIN
  SELECT count(*) INTO n FROM institution_entities
   WHERE institution_id = NEW.institution_id AND deleted_at IS NULL AND superseded_by_id IS NULL;
  IF n > 1 THEN
    RAISE EXCEPTION
      'LVRF: institution % would have % current entities; an account has one. '
      'Correct an entity by superseding it (POST /api/institutions/:id/entity/supersede).', NEW.institution_id, n
      USING ERRCODE = 'unique_violation';
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS institution_entities_one_current ON institution_entities;
CREATE CONSTRAINT TRIGGER institution_entities_one_current
  AFTER INSERT OR UPDATE ON institution_entities
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION lvrf_one_current_entity();

-- ------------------------------------------------------------------
-- 20. O1 (0035, 12 Oct 2026) — levers and their solutions: steward acts,
--     withdrawn, never deleted (placed before section 14 so the manifest
--     includes these)
-- ------------------------------------------------------------------
-- value_levers is governed (the loops above: _audit, _touch, _no_delete,
-- _supersession_sane). lever_offerings records that a steward judged a
-- catalog offering to pull a lever, with the basis: _audit (it has an id)
-- and _no_delete with its own remedy.
--
-- Both are STEWARD ACTS (O-D2). The routes check it (requireSteward); the
-- two *_steward_only triggers below make the database check it too, as
-- access_grants_steward_only does for grants (section 16), and guard the
-- tenant: a lever's tenant is its pack entry's, a link's is its lever's
-- and its offering's.
--   value_levers     INSERT — proposed_by IS the steward; unretired.
--                    UPDATE — a withdrawal (retired_by set) is by the
--                    steward; value_levers_retirement_is_complete holds the
--                    four marks together.
--   lever_offerings  INSERT — linked_by IS the steward; unretired.
--                    UPDATE — APPEND-ONLY but for the withdrawal: nothing
--                    changes but retired_at/by/reason, written once, by
--                    the steward.
-- Same trust root as section 16: these bind the app's code paths, not yet
-- the lvrf_app role, which owns the tables until OWN-1 (LVRF_PLAN).
--
-- CONSEQUENCE: with value_levers in the governed and supersession loops
-- above (+4), trigger count goes 103 -> 111.

CREATE OR REPLACE FUNCTION lvrf_value_lever_steward_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  entry_tenant uuid;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF TG_OP = 'INSERT' THEN
    SELECT tenant_id INTO entry_tenant FROM industry_measures WHERE id = NEW.industry_measure_id;
    IF entry_tenant IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: value_levers: This lever''s pack entry (%) is not in your company''s record.', NEW.industry_measure_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_levers_steward_only';
    END IF;
    IF steward IS NULL OR NEW.proposed_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: value_levers: only the steward may propose a lever.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_levers_steward_only';
    END IF;
    IF NEW.deleted_at IS NOT NULL OR NEW.retired_by_person_id IS NOT NULL OR NEW.retirement_reason IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_levers: a lever is inserted current; withdrawal is a later act.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_levers_steward_only';
    END IF;
    RETURN NEW;
  END IF;
  IF OLD.retired_by_person_id IS NULL AND NEW.retired_by_person_id IS NOT NULL
     AND (steward IS NULL OR NEW.retired_by_person_id IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: value_levers: only the steward may withdraw a lever.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_levers_steward_only';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_levers_steward_only ON value_levers;
CREATE TRIGGER value_levers_steward_only
  BEFORE INSERT OR UPDATE ON value_levers
  FOR EACH ROW EXECUTE FUNCTION lvrf_value_lever_steward_only();

CREATE OR REPLACE FUNCTION lvrf_lever_offering_steward_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  lever_tenant uuid;
  offering_tenant uuid;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF TG_OP = 'INSERT' THEN
    SELECT tenant_id INTO lever_tenant FROM value_levers WHERE id = NEW.value_lever_id;
    SELECT tenant_id INTO offering_tenant FROM offerings WHERE id = NEW.offering_id;
    IF lever_tenant IS DISTINCT FROM NEW.tenant_id OR offering_tenant IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: lever_offerings: This link''s lever or offering is not in your company''s record.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'lever_offerings_steward_only';
    END IF;
    IF steward IS NULL OR NEW.linked_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: lever_offerings: only the steward may link a solution to a lever.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'lever_offerings_steward_only';
    END IF;
    IF NEW.retired_at IS NOT NULL OR NEW.retired_by_person_id IS NOT NULL OR NEW.retirement_reason IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: lever_offerings: a link is inserted current; withdrawal is a later act.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'lever_offerings_steward_only';
    END IF;
    RETURN NEW;
  END IF;
  -- UPDATE: only the withdrawal, once, by the steward.
  IF OLD.retired_at IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: lever_offerings: link % is already withdrawn; a withdrawal is not amended.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'lever_offerings_steward_only';
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.value_lever_id IS DISTINCT FROM OLD.value_lever_id OR NEW.offering_id IS DISTINCT FROM OLD.offering_id
     OR NEW.basis IS DISTINCT FROM OLD.basis OR NEW.linked_by_person_id IS DISTINCT FROM OLD.linked_by_person_id
     OR NEW.linked_at IS DISTINCT FROM OLD.linked_at THEN
    RAISE EXCEPTION 'LVRF: lever_offerings: only the withdrawal may be written after a link is made.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'lever_offerings_steward_only';
  END IF;
  IF steward IS NULL OR NEW.retired_by_person_id IS DISTINCT FROM steward THEN
    RAISE EXCEPTION 'LVRF: lever_offerings: only the steward may withdraw a link.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'lever_offerings_steward_only';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS lever_offerings_audit ON lever_offerings;
CREATE TRIGGER lever_offerings_audit
  AFTER INSERT OR UPDATE ON lever_offerings
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS lever_offerings_no_delete ON lever_offerings;
CREATE TRIGGER lever_offerings_no_delete
  BEFORE DELETE ON lever_offerings
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A link between a lever and a solution is never deleted; withdraw it (POST /api/lever-offerings/:id/retire, the steward''s act) and it stays on record, marked.'
  );

DROP TRIGGER IF EXISTS lever_offerings_steward_only ON lever_offerings;
CREATE TRIGGER lever_offerings_steward_only
  BEFORE INSERT OR UPDATE ON lever_offerings
  FOR EACH ROW EXECUTE FUNCTION lvrf_lever_offering_steward_only();

-- ------------------------------------------------------------------
-- 21. Q9 (O1, 12 Oct 2026) — the D2 basis, DERIVED (decision D2, plan §3)
-- ------------------------------------------------------------------
-- ONE function computes the basis of an evidence row; every renderer calls
-- it and none infers it (LVRF_PLAN §5). Nothing is stored beside it, so
-- there is nothing to drift. Strongest first: system_of_record > published
-- > client_stated > inferred > assumed (the floor). Rules in D2's order;
-- the first that matches decides:
--   1 simulated                                   -> assumed, always
--   2 ai_sourced AND NOT citation_resolved        -> assumed, whatever the kind
--   3 system_export                               -> system_of_record
--   4 public_filing                               -> published
--   5 attestation, customer-side attester + date  -> client_stated
--   6 attestation otherwise                       -> assumed
--   7 vendor_publication                          -> published if about the
--                                                    tenant itself, else inferred
--   8 artifact                                    -> client_stated with a
--                                                    customer-side attester,
--                                                    else inferred
--   9 observation                                 -> inferred with a source
--                                                    reference, else assumed
--  10 assessment_result                           -> NULL: outside the
--                                                    account-fact vocabulary
-- source_verified does NOT raise the basis (it is the disclosure gate, Rule
-- 6), and self-declared confidence never does. A customer-side attester is
-- a non-simulated person of the evidence's own institution.

-- C3 (Brad, 26 Oct 2026): who is customer-side, defined once — the confidence model's derivation and
-- lvrf_evidence_basis both read it, so a score and a badge cannot disagree. A non-simulated person OF the
-- institution, holding a current customer-side role named from a source (customer_role_grants), and not
-- linked as analyst_of_record (the second guard).
CREATE OR REPLACE FUNCTION lvrf_customer_side_reason(p_person uuid, p_institution uuid) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT CASE
    WHEN p.id IS NULL THEN 'no person'
    WHEN p.simulated THEN 'simulated'
    WHEN p.institution_id IS DISTINCT FROM p_institution THEN CASE WHEN p.tenant_id IS NOT NULL THEN 'vendor-side' ELSE 'not of this account' END
    WHEN EXISTS (SELECT 1 FROM account_person_links l WHERE l.person_id = p.id AND l.role = 'analyst_of_record' AND l.retired_at IS NULL)
      THEN 'linked as analyst of record'
    WHEN NOT EXISTS (SELECT 1 FROM customer_role_grants g WHERE g.person_id = p.id AND g.institution_id = p_institution AND g.revoked_at IS NULL)
      THEN 'no customer-side role named from a source'
    ELSE NULL END
    FROM (SELECT 1) one LEFT JOIN persons p ON p.id = p_person
$$;
CREATE OR REPLACE FUNCTION lvrf_customer_side(p_person uuid, p_institution uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT lvrf_customer_side_reason(p_person, p_institution) IS NULL $$;
-- Each current role, with its source: "metric owner per <source>, named by <steward>, <date>".
CREATE OR REPLACE FUNCTION lvrf_customer_roles(p_person uuid, p_institution uuid) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT string_agg(replace(g.role, '_', ' ') || ' per ' || e.provenance || ', named by ' || s.full_name || ', '
                    || to_char(g.granted_at AT TIME ZONE 'UTC', 'FMDD Mon YYYY'), '; ' ORDER BY g.granted_at)
    FROM customer_role_grants g JOIN evidence e ON e.id = g.source_evidence_id JOIN persons s ON s.id = g.granted_by_person_id
   WHERE g.person_id = p_person AND g.institution_id = p_institution AND g.revoked_at IS NULL
$$;

-- C3 (section 28's helpers, defined here: the lineage's SQL functions below read them).
-- The mark on a row, if any, for every surface that shows the row.
CREATE OR REPLACE FUNCTION lvrf_system_exercise_mark(p_table text, p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('reason', m.reason, 'marked_by', p.full_name, 'marked_on', to_char(m.marked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'))
    FROM system_exercise_marks m JOIN persons p ON p.id = m.marked_by_person_id
   WHERE m.subject_table = p_table AND m.subject_id = p_id
$$;

-- C3 (Brad's condition): beside a headline score taken from a run that carries a current erratum, one line.
-- C3b: one erratum's line (lvrf_erratum_line), and the run's current errata joined (lvrf_run_erratum_line).
CREATE OR REPLACE FUNCTION lvrf_erratum_line(p_erratum uuid) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT CASE
           WHEN x.kind = 'non_customer_credit' AND x.points_not_credited = 0 THEN 'erratum: its definition rests on a confirmer not recoverable from the seal'
           WHEN x.kind = 'non_customer_credit' THEN 'erratum: ' || trim(to_char(x.points_not_credited, 'FM999.9'), '.') || ' of these points rest on a person who is not customer-side'
           -- C3b: the figure a seal carries with no source on record.
           WHEN x.kind = 'unsourced_figure' THEN (SELECT 'erratum: its ' || CASE f.field WHEN 'baseline_value' THEN 'baseline' WHEN 'actual_value' THEN 'actual'
                                                          ELSE 'claimed currency impact' END || ', ' || trim_scale(f.value)::text || ', has no source on record'
                                                   FROM figure_findings f WHERE f.id = x.figure_finding_id)
           -- B4 addendum (§35): a sealed finding its own seal contradicts.
           WHEN x.kind = 'misstated_finding' THEN 'erratum: its finding ' || x.finding_code || ' misstates the seal'
           WHEN x.recomputed_score IS NULL THEN 'erratum: a link corrected since sealing; not recomputed'
           ELSE 'erratum: a link corrected since sealing; recomputed ' || trim(to_char(x.recomputed_score, 'FM999.9'), '.') || ' / 100' END
    FROM run_errata x WHERE x.id = p_erratum
$$;
CREATE OR REPLACE FUNCTION lvrf_run_erratum_line(p_run uuid) RETURNS text
LANGUAGE sql STABLE AS $$
  -- C3b: errata of one batch share their moment; the kind, then the id, keep the line's order fixed.
  SELECT string_agg(lvrf_erratum_line(x.id), '; ' ORDER BY x.recorded_at, x.kind, x.id)
    FROM run_errata x
   WHERE x.value_run_id = p_run AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)
$$;

-- L41: what evidence is about, in words: the institution's name, or the company named.
CREATE OR REPLACE FUNCTION lvrf_evidence_about(p_institution uuid, p_other text) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT coalesce((SELECT name FROM institutions WHERE id = p_institution), p_other)
$$;

-- C3b (Brad, 31 Oct 2026, ruling 1): evidence under a finding — it supported the figure when the finding was
-- recorded: a link current then, or withdrawn after it (the finding's own withdrawal keeps it covered). A link
-- withdrawn before the finding supported nothing then. Sealed runs keep their sealed basis.
-- L52: an evidence row and every row that supersedes it, in turn.
CREATE OR REPLACE FUNCTION lvrf_evidence_chain(p_evidence uuid) RETURNS SETOF uuid
LANGUAGE sql STABLE AS $$
  WITH RECURSIVE chain(id) AS (
    SELECT p_evidence
    UNION
    SELECT e.superseded_by_id FROM evidence e JOIN chain c ON e.id = c.id WHERE e.superseded_by_id IS NOT NULL
  )
  SELECT id FROM chain
$$;
CREATE OR REPLACE FUNCTION lvrf_evidence_under_finding(p_evidence uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM value_outcome_evidence l JOIN figure_findings f ON f.value_outcome_id = l.value_outcome_id
                  WHERE l.evidence_id = p_evidence
                    AND l.supports = CASE f.field WHEN 'baseline_value' THEN 'baseline' WHEN 'actual_value' THEN 'actual' ELSE 'impact_basis' END
                    AND (l.withdrawn_at IS NULL OR l.withdrawn_at >= f.recorded_at))
$$;
CREATE OR REPLACE FUNCTION lvrf_evidence_basis(e evidence) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT CASE
    WHEN lvrf_evidence_under_finding(e.id) THEN 'assumed'
    WHEN e.simulated THEN 'assumed'
    WHEN e.ai_sourced AND NOT e.citation_resolved THEN 'assumed'
    WHEN e.kind = 'system_export' THEN 'system_of_record'
    WHEN e.kind = 'public_filing' THEN 'published'
    -- C3: client-stated only when the attester is customer-side (lvrf_customer_side).
    WHEN e.kind = 'attestation' THEN
      CASE WHEN e.attested_at IS NOT NULL AND lvrf_customer_side(e.attested_by_person_id, e.institution_id)
           THEN 'client_stated' ELSE 'assumed' END
    WHEN e.kind = 'vendor_publication' THEN
      CASE WHEN EXISTS (SELECT 1 FROM institutions i WHERE i.id = e.institution_id AND i.is_tenant_self)
           THEN 'published' ELSE 'inferred' END
    WHEN e.kind = 'artifact' THEN
      CASE WHEN lvrf_customer_side(e.attested_by_person_id, e.institution_id)
           THEN 'client_stated' ELSE 'inferred' END
    WHEN e.kind = 'observation' THEN
      CASE WHEN e.source_reference IS NOT NULL AND btrim(e.source_reference) <> ''
           THEN 'inferred' ELSE 'assumed' END
    ELSE NULL  -- assessment_result: no basis (D2 rule 10)
  END
$$;

-- C3b: why the basis reads as it does, where a finding set it.
CREATE OR REPLACE FUNCTION lvrf_evidence_basis_reason(e evidence) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN lvrf_evidence_under_finding(e.id) THEN 'no source on record' END
$$;

-- ------------------------------------------------------------------
-- 22. O2 (0036, 12 Oct 2026) — hypotheses, their computed verdict, the
--     verifier rule, executive summaries, reference-example markers
--     (placed before section 14 so the manifest includes these)
-- ------------------------------------------------------------------
-- value_hypotheses and reference_example_markers are in the governed and
-- supersession loops above (+8). This section adds:
--   value_hypotheses_guard            BEFORE INSERT OR UPDATE — the chain is
--                                     one chain; the author is current,
--                                     non-simulated staff; the reference
--                                     value is COPIED from the outcome row;
--                                     post_hoc COMPUTED; conditions hold no
--                                     digit; after INSERT nothing changes but
--                                     a withdrawal or a supersession, once,
--                                     while the verdict is open.
--   value_outcomes_verifier_not_author BEFORE UPDATE — O2-D1: the person who
--                                     verifies an actual may not have written
--                                     a hypothesis on that outcome.
--   reference_example_markers_steward_only, _one_current (deferred).
--   executive_summaries_audit, _no_delete, _guard (author is the actor's
--                                     kind: current non-simulated staff of
--                                     the tenant; no UPDATE, ever).
-- And the function lvrf_hypothesis_verdict(value_hypotheses): the verdict,
-- derived and never stored (O2-D1).
--
-- CONSEQUENCE: 111 -> 126 (8 from the loops, 7 here).

CREATE OR REPLACE FUNCTION lvrf_value_hypothesis_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  o record;
  lev record;
  inst_tenant uuid;
  author_ok boolean;
  v text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.falsifier_conditions ~ '[0-9]' THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: numbers belong in recorded values, not falsifier conditions (the conditions hold a digit).'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_conditions_no_digits';
    END IF;
    SELECT tenant_id INTO inst_tenant FROM institutions WHERE id = NEW.institution_id;
    IF inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: the account % is not one of your company''s accounts.', NEW.institution_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    SELECT vo.id, vo.institution_id, vo.capability_id, vo.deleted_at, vo.superseded_by_id,
           vo.baseline_value, vo.baseline_measured_at, vo.target_value, vo.committed_by_person_id,
           vo.committed_at, vo.actual_value, vo.verified_by_person_id, bm.industry_measure_id AS entry_id
      INTO o
      FROM value_outcomes vo JOIN business_metrics bm ON bm.id = vo.business_metric_id
     WHERE vo.id = NEW.value_outcome_id;
    IF o.id IS NULL OR o.institution_id IS DISTINCT FROM NEW.institution_id THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: outcome % is not this account''s.', NEW.value_outcome_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    IF o.deleted_at IS NOT NULL OR o.superseded_by_id IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: outcome % is not current (retired or superseded).', NEW.value_outcome_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    SELECT id, tenant_id, industry_measure_id, deleted_at, superseded_by_id INTO lev FROM value_levers WHERE id = NEW.value_lever_id;
    IF lev.id IS NULL OR lev.tenant_id IS DISTINCT FROM NEW.tenant_id OR lev.deleted_at IS NOT NULL OR lev.superseded_by_id IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: lever % is not a current lever of your company.', NEW.value_lever_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    IF o.entry_id IS DISTINCT FROM lev.industry_measure_id THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: the outcome''s metric is not based on the lever''s pack entry; a hypothesis is one chain (capability, lever, pack entry, metric, outcome).'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM capability_industry_measures c
                    WHERE c.capability_id = o.capability_id AND c.industry_measure_id = lev.industry_measure_id) THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: the outcome''s capability does not claim the lever''s pack entry.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    SELECT (p.tenant_id = NEW.tenant_id AND NOT p.simulated AND p.deleted_at IS NULL AND p.superseded_by_id IS NULL)
      INTO author_ok FROM persons p WHERE p.id = NEW.author_person_id;
    IF NOT coalesce(author_ok, false) THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: the author % is not a current, real member of your company''s staff.', NEW.author_person_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    IF o.verified_by_person_id IS NOT DISTINCT FROM NEW.author_person_id THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: % verified this outcome''s actual and cannot author a hypothesis on it; the verifier may not be the author.', NEW.author_person_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_verifier_not_author';
    END IF;
    -- The reference value is QUOTED from the outcome row, here, once.
    IF NEW.falsifier_reference = 'baseline' THEN
      NEW.reference_value := o.baseline_value;
      NEW.reference_recorded_at := o.baseline_measured_at;
    ELSE
      IF o.target_value IS NULL OR o.committed_by_person_id IS NULL THEN
        RAISE EXCEPTION 'LVRF: value_hypotheses: outcome % has no committed target; a falsifier may reference only a target a named person committed to.', NEW.value_outcome_id
          USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
      END IF;
      NEW.reference_value := o.target_value;
      NEW.reference_recorded_at := o.committed_at;
    END IF;
    -- O2-D3: computed, never taken from a request.
    NEW.post_hoc := (now() AT TIME ZONE 'UTC')::date > NEW.falsifier_due OR o.actual_value IS NOT NULL;
    IF NEW.deleted_at IS NOT NULL OR NEW.superseded_by_id IS NOT NULL OR NEW.retired_by_person_id IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: a hypothesis is inserted current.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_guard';
    END IF;
    RETURN NEW;
  END IF;

  -- UPDATE: FROZEN. Only a withdrawal or a supersession, once each, while open.
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.institution_id IS DISTINCT FROM OLD.institution_id OR NEW.value_outcome_id IS DISTINCT FROM OLD.value_outcome_id
     OR NEW.value_lever_id IS DISTINCT FROM OLD.value_lever_id OR NEW.statement IS DISTINCT FROM OLD.statement
     OR NEW.falsifier_reference IS DISTINCT FROM OLD.falsifier_reference OR NEW.falsifier_due IS DISTINCT FROM OLD.falsifier_due
     OR NEW.falsifier_conditions IS DISTINCT FROM OLD.falsifier_conditions
     OR NEW.reference_value IS DISTINCT FROM OLD.reference_value
     OR NEW.reference_recorded_at IS DISTINCT FROM OLD.reference_recorded_at
     OR NEW.post_hoc IS DISTINCT FROM OLD.post_hoc OR NEW.author_person_id IS DISTINCT FROM OLD.author_person_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.version IS DISTINCT FROM OLD.version THEN
    RAISE EXCEPTION 'LVRF: value_hypotheses: hypothesis % is frozen; its statement, chain and falsifier are never edited. Supersede it (POST /api/value-hypotheses/:id/supersede): the old version stays on the record.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_frozen';
  END IF;
  IF (OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS DISTINCT FROM OLD.deleted_at)
     OR (OLD.superseded_by_id IS NOT NULL AND NEW.superseded_by_id IS DISTINCT FROM OLD.superseded_by_id) THEN
    RAISE EXCEPTION 'LVRF: value_hypotheses: hypothesis % is already withdrawn or superseded; that is not undone or amended.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_frozen';
  END IF;
  IF (OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL)
     OR (OLD.superseded_by_id IS NULL AND NEW.superseded_by_id IS NOT NULL) THEN
    v := lvrf_hypothesis_verdict(OLD);
    IF v <> 'open' THEN
      RAISE EXCEPTION 'LVRF: value_hypotheses: hypothesis %''s verdict is in (%); a tested hypothesis is not withdrawn or superseded.', OLD.id, v
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_hypotheses_frozen';
    END IF;
  END IF;
  RETURN NEW;
END $$;

-- The verdict (O2-D1). Derived, never stored; every renderer calls this.
--   superseded / withdrawn     the row says so
--   open                       until the outcome THIS hypothesis names has a
--                              VERIFIED actual (source_verified and a named
--                              verifier) measured on or after the due date
--   refuted                    the actual is no better than the reference,
--                              in the PACK ENTRY's direction (decrease:
--                              actual >= reference; increase: actual <=)
--   survived                   otherwise
--   ..._post_hoc               O2-D3: a post hoc hypothesis never reads
--                              plain 'survived'
-- Created before 0036's guard on value_hypotheses (the guard calls it).
CREATE OR REPLACE FUNCTION lvrf_hypothesis_verdict(h value_hypotheses) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT CASE
    WHEN h.superseded_by_id IS NOT NULL THEN 'superseded'
    WHEN h.deleted_at IS NOT NULL THEN 'withdrawn'
    WHEN NOT (o.source_verified AND o.verified_by_person_id IS NOT NULL AND o.actual_value IS NOT NULL
              AND o.actual_measured_at IS NOT NULL
              AND (o.actual_measured_at AT TIME ZONE 'UTC')::date >= h.falsifier_due) THEN 'open'
    ELSE CASE WHEN (m.direction = 'decrease' AND o.actual_value >= h.reference_value)
                OR (m.direction = 'increase' AND o.actual_value <= h.reference_value)
              THEN 'refuted' ELSE 'survived' END
         || CASE WHEN h.post_hoc THEN '_post_hoc' ELSE '' END
  END
  FROM value_outcomes o, value_levers l JOIN industry_measures m ON m.id = l.industry_measure_id
  WHERE o.id = h.value_outcome_id AND l.id = h.value_lever_id
$$;

DROP TRIGGER IF EXISTS value_hypotheses_guard ON value_hypotheses;
CREATE TRIGGER value_hypotheses_guard
  BEFORE INSERT OR UPDATE ON value_hypotheses
  FOR EACH ROW EXECUTE FUNCTION lvrf_value_hypothesis_guard();

CREATE OR REPLACE FUNCTION lvrf_outcome_verifier_not_author() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.verified_by_person_id IS NOT NULL
     AND NEW.verified_by_person_id IS DISTINCT FROM OLD.verified_by_person_id
     AND EXISTS (SELECT 1 FROM value_hypotheses h
                  WHERE h.value_outcome_id = NEW.id AND h.author_person_id = NEW.verified_by_person_id) THEN
    RAISE EXCEPTION 'LVRF: value_outcomes: % wrote a hypothesis on outcome % and cannot verify its actual; the verifier may not be the hypothesis'' author.', NEW.verified_by_person_id, NEW.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_verifier_not_author';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_outcomes_verifier_not_author ON value_outcomes;
CREATE TRIGGER value_outcomes_verifier_not_author
  BEFORE UPDATE ON value_outcomes
  FOR EACH ROW EXECUTE FUNCTION lvrf_outcome_verifier_not_author();

CREATE OR REPLACE FUNCTION lvrf_reference_marker_steward_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  inst_tenant uuid;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF TG_OP = 'INSERT' THEN
    SELECT tenant_id INTO inst_tenant FROM institutions WHERE id = NEW.institution_id;
    IF inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: reference_example_markers: the account % is not one of your company''s accounts.', NEW.institution_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'reference_example_markers_steward_only';
    END IF;
    IF steward IS NULL OR NEW.marked_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: reference_example_markers: only the steward may mark a reference example.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'reference_example_markers_steward_only';
    END IF;
    IF NEW.deleted_at IS NOT NULL OR NEW.superseded_by_id IS NOT NULL OR NEW.retired_by_person_id IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: reference_example_markers: a marker is inserted current.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'reference_example_markers_steward_only';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.kind IS DISTINCT FROM OLD.kind OR NEW.source_citation IS DISTINCT FROM OLD.source_citation
     OR NEW.note IS DISTINCT FROM OLD.note OR NEW.institution_id IS DISTINCT FROM OLD.institution_id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.marked_by_person_id IS DISTINCT FROM OLD.marked_by_person_id THEN
    RAISE EXCEPTION 'LVRF: reference_example_markers: a marker is not edited; supersede it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'reference_example_markers_steward_only';
  END IF;
  -- L50: every correction is a permanent row and an act, so one that changes nothing is refused.
  IF OLD.superseded_by_id IS NULL AND NEW.superseded_by_id IS NOT NULL AND EXISTS
     (SELECT 1 FROM reference_example_markers n WHERE n.id = NEW.superseded_by_id AND n.kind = OLD.kind
         AND btrim(n.source_citation) = btrim(OLD.source_citation) AND btrim(n.note) = btrim(OLD.note)) THEN
    RAISE EXCEPTION 'LVRF: reference_example_markers: this correction changes nothing: the kind, the citation and the note are what the marker already says.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'reference_example_markers_steward_only';
  END IF;
  IF OLD.retired_by_person_id IS NULL AND NEW.retired_by_person_id IS NOT NULL
     AND (steward IS NULL OR NEW.retired_by_person_id IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: reference_example_markers: only the steward may unmark a reference example.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'reference_example_markers_steward_only';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS reference_example_markers_steward_only ON reference_example_markers;
CREATE TRIGGER reference_example_markers_steward_only
  BEFORE INSERT OR UPDATE ON reference_example_markers
  FOR EACH ROW EXECUTE FUNCTION lvrf_reference_marker_steward_only();

CREATE OR REPLACE FUNCTION lvrf_one_current_reference_marker() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  n int;
BEGIN
  SELECT count(*) INTO n FROM reference_example_markers
   WHERE institution_id = NEW.institution_id AND deleted_at IS NULL AND superseded_by_id IS NULL;
  IF n > 1 THEN
    RAISE EXCEPTION 'LVRF: account % would have % current reference-example markers; it has one. Supersede it instead.', NEW.institution_id, n
      USING ERRCODE = 'unique_violation';
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS reference_example_markers_one_current ON reference_example_markers;
CREATE CONSTRAINT TRIGGER reference_example_markers_one_current
  AFTER INSERT OR UPDATE ON reference_example_markers
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION lvrf_one_current_reference_marker();

CREATE OR REPLACE FUNCTION lvrf_executive_summary_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  inst_tenant uuid;
  author_ok boolean;
  prev record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'LVRF: executive_summaries: summary % is a version on the record and is never edited; write a new version that supersedes it.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'executive_summaries_guard';
  END IF;
  SELECT tenant_id INTO inst_tenant FROM institutions WHERE id = NEW.institution_id;
  IF inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: executive_summaries: the account % is not one of your company''s accounts.', NEW.institution_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'executive_summaries_guard';
  END IF;
  SELECT (p.tenant_id = NEW.tenant_id AND NOT p.simulated AND p.deleted_at IS NULL AND p.superseded_by_id IS NULL)
    INTO author_ok FROM persons p WHERE p.id = NEW.author_person_id;
  IF NOT coalesce(author_ok, false) THEN
    RAISE EXCEPTION 'LVRF: executive_summaries: the author % is not a current, real member of your company''s staff; a summary is written by a named person.', NEW.author_person_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'executive_summaries_guard';
  END IF;
  IF NEW.value_run_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM value_runs r JOIN engagements e ON e.id = r.engagement_id
        WHERE r.id = NEW.value_run_id AND e.institution_id = NEW.institution_id) THEN
    RAISE EXCEPTION 'LVRF: executive_summaries: run % is not this account''s.', NEW.value_run_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'executive_summaries_guard';
  END IF;
  IF NEW.supersedes_id IS NOT NULL THEN
    SELECT institution_id, lens INTO prev FROM executive_summaries WHERE id = NEW.supersedes_id;
    IF prev.institution_id IS DISTINCT FROM NEW.institution_id OR prev.lens IS DISTINCT FROM NEW.lens THEN
      RAISE EXCEPTION 'LVRF: executive_summaries: a new version supersedes a summary of the same account and lens.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'executive_summaries_guard';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS executive_summaries_audit ON executive_summaries;
CREATE TRIGGER executive_summaries_audit
  AFTER INSERT OR UPDATE ON executive_summaries
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS executive_summaries_no_delete ON executive_summaries;
CREATE TRIGGER executive_summaries_no_delete
  BEFORE DELETE ON executive_summaries
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'An executive summary is a version on the record and is never deleted; write a new version that supersedes it.'
  );

DROP TRIGGER IF EXISTS executive_summaries_guard ON executive_summaries;
CREATE TRIGGER executive_summaries_guard
  BEFORE INSERT OR UPDATE ON executive_summaries
  FOR EACH ROW EXECUTE FUNCTION lvrf_executive_summary_guard();

-- ------------------------------------------------------------------
-- 23. W1 fix (0037, 12 Oct 2026) — account_person_links
--     (placed before section 14 so the manifest includes these)
-- ------------------------------------------------------------------
-- An existing person named in a role on an account (analyst of record),
-- with the title stated for that account. A link never makes a person
-- customer-side: commit, verify and attestation read persons.institution_id,
-- which a link does not touch.
--   account_person_links_guard  BEFORE INSERT OR UPDATE —
--     INSERT: the account is of the link's tenant; the person is current,
--             non-simulated STAFF of that tenant (persons.tenant_id); the
--             linker is current staff of it too; inserted current.
--     UPDATE: append-only but for the withdrawal, once.
--   account_person_links_audit, _no_delete.
-- These bind the app's code paths, not yet the lvrf_app role (OWN-1).
--
-- CONSEQUENCE: 126 -> 129.

CREATE OR REPLACE FUNCTION lvrf_account_person_link_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  inst_tenant uuid;
  ok boolean;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT tenant_id INTO inst_tenant FROM institutions WHERE id = NEW.institution_id;
    IF inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: account_person_links: the account % is not one of your company''s accounts.', NEW.institution_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'account_person_links_guard';
    END IF;
    SELECT (p.tenant_id = NEW.tenant_id AND NOT p.simulated AND p.deleted_at IS NULL AND p.superseded_by_id IS NULL)
      INTO ok FROM persons p WHERE p.id = NEW.person_id;
    IF NOT coalesce(ok, false) THEN
      RAISE EXCEPTION 'LVRF: account_person_links: % is not a current, real member of your company''s staff; only your company''s own people are linked to an account (a customer''s people belong to it directly).', NEW.person_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'account_person_links_guard';
    END IF;
    SELECT (p.tenant_id = NEW.tenant_id AND NOT p.simulated AND p.deleted_at IS NULL)
      INTO ok FROM persons p WHERE p.id = NEW.linked_by_person_id;
    IF NOT coalesce(ok, false) THEN
      RAISE EXCEPTION 'LVRF: account_person_links: the linker % is not a current member of your company''s staff.', NEW.linked_by_person_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'account_person_links_guard';
    END IF;
    IF NEW.retired_at IS NOT NULL OR NEW.retired_by_person_id IS NOT NULL OR NEW.retirement_reason IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: account_person_links: a link is inserted current; withdrawal is a later act.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'account_person_links_guard';
    END IF;
    RETURN NEW;
  END IF;
  IF OLD.retired_at IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: account_person_links: link % is already withdrawn; a withdrawal is not amended.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'account_person_links_guard';
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.institution_id IS DISTINCT FROM OLD.institution_id OR NEW.person_id IS DISTINCT FROM OLD.person_id
     OR NEW.role IS DISTINCT FROM OLD.role OR NEW.title IS DISTINCT FROM OLD.title
     OR NEW.linked_by_person_id IS DISTINCT FROM OLD.linked_by_person_id OR NEW.linked_at IS DISTINCT FROM OLD.linked_at THEN
    RAISE EXCEPTION 'LVRF: account_person_links: only the withdrawal may be written after a link is made; withdraw it and link again to change the title.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'account_person_links_guard';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS account_person_links_audit ON account_person_links;
CREATE TRIGGER account_person_links_audit
  AFTER INSERT OR UPDATE ON account_person_links
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS account_person_links_no_delete ON account_person_links;
CREATE TRIGGER account_person_links_no_delete
  BEFORE DELETE ON account_person_links
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A person named on an account stays on record; withdraw the link instead (POST /api/account-person-links/:id/retire).'
  );

DROP TRIGGER IF EXISTS account_person_links_guard ON account_person_links;
CREATE TRIGGER account_person_links_guard
  BEFORE INSERT OR UPDATE ON account_person_links
  FOR EACH ROW EXECUTE FUNCTION lvrf_account_person_link_guard();

-- ------------------------------------------------------------------
-- 24. OWN-1 (19 Oct 2026) — the app role owns nothing and cannot rewrite the rules
-- ------------------------------------------------------------------
-- WHY: until OWN-1, migrations ran as lvrf_app, so the app role OWNED every
-- table and could re-grant itself what section 7 revokes, or drop or disable
-- any trigger in this file (CLAUDE.md rule 3, "Pending OWN-1"). db/ownership.sql
-- hands everything to lvrf_owner (NOLOGIN); migrations run as lvrf_migrate,
-- acting as lvrf_owner. This section ASSERTS the result after every run:
-- any violation fails the run, and the transaction rolls back.
--
-- ONE DEFINITION. lvrf_ownership_violations() lists every violation as a
-- sentence; this section raises if it returns any row, and deploy step 5d
-- (scripts/check_ownership.ts) calls the same function, read-only, as
-- lvrf_app. Owned by the superuser that runs this file, so lvrf_app cannot
-- replace it. It reads only the catalogs.
--
-- ORDER ON A DATABASE: ownership.sql BEFORE this file. On a database not yet
-- converted (real local lvrf, until OWN-1 deploys) this section fails, by
-- design: hardening such a database would certify what is not true.
CREATE OR REPLACE FUNCTION lvrf_ownership_violations() RETURNS SETOF text
LANGUAGE sql STABLE AS $$
  SELECT format('the database %s is owned by %s, not lvrf_owner', d.datname, d.datdba::regrole)
    FROM pg_database d WHERE d.datname = current_database() AND d.datdba <> 'lvrf_owner'::regrole
  UNION ALL
  SELECT format('lvrf_app owns %s %I.%I', CASE c.relkind WHEN 'S' THEN 'sequence' WHEN 'v' THEN 'view' ELSE 'table' END, n.nspname, c.relname)
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname IN ('public', 'drizzle') AND c.relowner = 'lvrf_app'::regrole
  UNION ALL
  SELECT format('lvrf_app owns type %I.%I', n.nspname, t.typname)
    FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
   WHERE n.nspname IN ('public', 'drizzle') AND t.typowner = 'lvrf_app'::regrole
  UNION ALL
  SELECT format('lvrf_app owns function %s', p.oid::regprocedure)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname IN ('public', 'drizzle') AND p.proowner = 'lvrf_app'::regrole
  UNION ALL
  SELECT format('lvrf_app owns schema %I', n.nspname)
    FROM pg_namespace n WHERE n.nspname IN ('public', 'drizzle') AND n.nspowner = 'lvrf_app'::regrole
  UNION ALL
  SELECT format('lvrf_app holds %s on %I.%I', priv, n.nspname, c.relname)
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   CROSS JOIN unnest(ARRAY['DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) priv
   WHERE n.nspname IN ('public', 'drizzle') AND c.relkind IN ('r', 'p')
     AND has_table_privilege('lvrf_app', c.oid, priv)
  UNION ALL
  SELECT format('lvrf_app holds UPDATE on %s', t)
    FROM unnest(ARRAY['audit_log', 'heartbeat_events', 'refusals', 'figure_checks', 'run_errata', 'governance_acts', 'research_imports', 'system_exercise_marks', 'figure_findings',
                      -- B3 (section 33): insert-only at the role, not only by their guards.
                      'policy_values', 'lens_policies', 'monetization_rates', 'roadmap_milestones', 'outcome_withdrawals',
                      -- S2 (section 36): insert-only.
                      'research_clearances', 'research_calls', 'research_call_claims', 'research_process_refusals',
                      -- §46 (section 41): insert-only.
                      'pack_basis_note_corrections', 'research_result_note_corrections', 'story_print_requests']) t
   WHERE to_regclass(format('public.%I', t)) IS NOT NULL AND has_table_privilege('lvrf_app', format('public.%I', t), 'UPDATE')
  UNION ALL
  SELECT format('lvrf_app holds CREATE on schema %s', s)
    FROM unnest(ARRAY['public', 'drizzle']) s
   WHERE EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = s) AND has_schema_privilege('lvrf_app', s, 'CREATE')
  UNION ALL
  SELECT format('lvrf_app holds CREATE on the database %s', current_database())
   WHERE has_database_privilege('lvrf_app', current_database(), 'CREATE')
  UNION ALL
  SELECT format('lvrf_app is a member of %s', m.roleid::regrole)
    FROM pg_auth_members m WHERE m.member = 'lvrf_app'::regrole AND m.roleid IN ('lvrf_owner'::regrole, 'lvrf_migrate'::regrole)
  UNION ALL
  SELECT format('trigger %s on %s is disabled (tgenabled = %s)', tg.tgname, tg.tgrelid::regclass, tg.tgenabled)
    FROM pg_trigger tg WHERE NOT tg.tgisinternal AND tg.tgenabled <> 'O'
  UNION ALL
  -- S2 (section 36): the research process's role (lvrf_research) holds exactly its grants, owns nothing, and is a
  -- member of no LVRF role. SELECT on the four research tables it reads; INSERT on the three it writes.
  SELECT format('lvrf_research holds %s on %I.%I', priv, n.nspname, c.relname)
    FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   CROSS JOIN unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) priv
   WHERE r.rolname = 'lvrf_research' AND n.nspname IN ('public', 'drizzle') AND c.relkind IN ('r', 'p')
     AND has_table_privilege(r.oid, c.oid, priv)
     AND NOT ((priv = 'SELECT' AND c.relname IN ('research_prompts', 'research_calls', 'research_clearances', 'research_call_claims'))
           OR (priv = 'INSERT' AND c.relname IN ('research_calls', 'research_call_claims', 'research_process_refusals')))
  UNION ALL
  SELECT format('lvrf_research owns %I.%I', n.nspname, c.relname)
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace JOIN pg_roles r ON r.oid = c.relowner
   WHERE r.rolname = 'lvrf_research'
  UNION ALL
  SELECT format('lvrf_research is a member of %s', m.roleid::regrole)
    FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member
   WHERE r.rolname = 'lvrf_research' AND m.roleid IN ('lvrf_owner'::regrole, 'lvrf_migrate'::regrole, 'lvrf_app'::regrole)
$$;

DO $$
DECLARE v text[];
BEGIN
  SELECT array_agg(x) INTO v FROM lvrf_ownership_violations() x;
  IF v IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: OWN-1 ownership assertion failed (hardening.sql section 24; run db/ownership.sql first): %', array_to_string(v, '; ');
  END IF;
END $$;

-- ------------------------------------------------------------------
-- 25. P1 (0039, 24 Oct 2026) — the evidence form and the figure check
--     (LVRF_PLAN §8; placed before section 14 so the manifest includes these)
-- ------------------------------------------------------------------
-- evidence_form_shape and evidence_how_read (CHECKs, db/schema.ts) hold one
-- row's shape. This section holds what a CHECK cannot:
--   evidence_form_guard          BEFORE INSERT OR UPDATE — "legacy" only on
--                                rows that existed before 0039 (refused on
--                                INSERT); the form, quote, locator and
--                                how-read never change after INSERT (the
--                                discipline of evidence_resolution_is_final).
--   institution_facts_form_kept  BEFORE UPDATE — a corrected fact keeps its
--                                evidence form: a quote's successor rests on
--                                a quote, a locator's on a locator. A legacy
--                                or statement predecessor may move to either
--                                (an upgrade, not a swap).
--   figure_checks_audit, _no_delete, _immutable, _guard — the figure check is
--                                append-only and names consistent rows: its
--                                evidence is the subject's, of the same
--                                account, never legacy, and "not checkable"
--                                exactly when the evidence is a person's
--                                statement (Brad, 24 Oct 2026).
--
-- CONSEQUENCE: trigger count goes 129 -> 135.

CREATE OR REPLACE FUNCTION lvrf_evidence_form_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.evidence_form = 'legacy' THEN
      RAISE EXCEPTION 'LVRF: evidence: "legacy" is the form of evidence recorded before evidence forms (24 Oct 2026). A new row states what it rests on: a quote, a locator, or a person''s statement.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_form_no_legacy';
    END IF;
    RETURN NEW;
  END IF;
  -- L41: one exception. An opening records what was read: a row from before forms, or a person's statement
  -- attested (condition 1), takes a quote or a locator, once, in the act that opens it.
  IF NOT OLD.citation_resolved AND NEW.citation_resolved AND NEW.evidence_form IN ('quote', 'locator')
     AND (OLD.evidence_form = 'legacy' OR (OLD.evidence_form = 'statement' AND OLD.kind = 'attestation')) THEN
    RETURN NEW;
  END IF;
  IF NEW.evidence_form IS DISTINCT FROM OLD.evidence_form
     OR NEW.quote_text IS DISTINCT FROM OLD.quote_text
     OR NEW.locator IS DISTINCT FROM OLD.locator
     OR NEW.how_read IS DISTINCT FROM OLD.how_read THEN
    RAISE EXCEPTION 'LVRF: evidence %: its form, quote, locator and how-read are final once recorded. Correct the fact it supports instead: the correction records new evidence.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_form_final';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS evidence_form_guard ON evidence;
CREATE TRIGGER evidence_form_guard
  BEFORE INSERT OR UPDATE ON evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_evidence_form_guard();

CREATE OR REPLACE FUNCTION lvrf_fact_form_kept() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  old_form evidence_form;
  new_form evidence_form;
BEGIN
  IF NEW.superseded_by_id IS NOT NULL AND OLD.superseded_by_id IS NULL THEN
    SELECT e.evidence_form INTO old_form FROM evidence e WHERE e.id = OLD.evidence_id;
    SELECT e.evidence_form INTO new_form
      FROM institution_facts f JOIN evidence e ON e.id = f.evidence_id
     WHERE f.id = NEW.superseded_by_id;
    IF old_form IN ('quote', 'locator') AND new_form IS DISTINCT FROM old_form THEN
      RAISE EXCEPTION 'LVRF: institution_facts: a correction keeps its evidence form. This fact rests on a %, so its correction must rest on a % too (it rests on a %).', old_form, old_form, coalesce(new_form::text, 'nothing')
        USING ERRCODE = 'check_violation', CONSTRAINT = 'institution_facts_form_kept';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS institution_facts_form_kept ON institution_facts;
CREATE TRIGGER institution_facts_form_kept
  BEFORE UPDATE ON institution_facts
  FOR EACH ROW EXECUTE FUNCTION lvrf_fact_form_kept();

CREATE OR REPLACE FUNCTION lvrf_figure_check_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION
    'LVRF: figure check % is final. It records what the evidence was compared with, and when. A new write records a new check.', OLD.id
    USING ERRCODE = 'check_violation';
END $$;

CREATE OR REPLACE FUNCTION lvrf_figure_check_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  ev record;
  ok boolean;
BEGIN
  SELECT id, institution_id, evidence_form INTO ev FROM evidence WHERE id = NEW.evidence_id;
  IF ev.id IS NULL OR ev.institution_id IS DISTINCT FROM NEW.institution_id THEN
    RAISE EXCEPTION 'LVRF: figure_checks: evidence % is not this account''s.', NEW.evidence_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_checks_guard';
  END IF;
  IF ev.evidence_form = 'legacy' THEN
    RAISE EXCEPTION 'LVRF: figure_checks: evidence % was recorded before evidence forms; it is not checked.', NEW.evidence_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_checks_guard';
  END IF;
  IF (NEW.result = 'not_checkable') IS DISTINCT FROM (ev.evidence_form = 'statement') THEN
    RAISE EXCEPTION 'LVRF: figure_checks: "not checkable" is the result exactly when the evidence is a person''s statement (evidence % is a %, the result is %).', NEW.evidence_id, ev.evidence_form, NEW.result
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_checks_guard';
  END IF;
  IF NEW.subject_table = 'institution_facts' THEN
    SELECT EXISTS (SELECT 1 FROM institution_facts f WHERE f.id = NEW.subject_id AND f.evidence_id = NEW.evidence_id) INTO ok;
  ELSE
    SELECT EXISTS (SELECT 1 FROM value_outcome_evidence l WHERE l.value_outcome_id = NEW.subject_id AND l.evidence_id = NEW.evidence_id AND l.withdrawn_at IS NULL) INTO ok;
  END IF;
  IF NOT ok THEN
    RAISE EXCEPTION 'LVRF: figure_checks: evidence % does not support % %.', NEW.evidence_id, NEW.subject_table, NEW.subject_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_checks_guard';
  END IF;
  IF lvrf_current_actor() IS NOT NULL AND NEW.checked_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: figure_checks: a check is recorded by the person whose write it checks.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_checks_guard';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS figure_checks_audit ON figure_checks;
CREATE TRIGGER figure_checks_audit
  AFTER INSERT OR UPDATE ON figure_checks
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS figure_checks_no_delete ON figure_checks;
CREATE TRIGGER figure_checks_no_delete
  BEFORE DELETE ON figure_checks
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'A figure check records what a figure was compared with, and when. It cannot be deleted.'
  );

DROP TRIGGER IF EXISTS figure_checks_immutable ON figure_checks;
CREATE TRIGGER figure_checks_immutable
  BEFORE UPDATE ON figure_checks
  FOR EACH ROW EXECUTE FUNCTION lvrf_figure_check_is_final();

DROP TRIGGER IF EXISTS figure_checks_guard ON figure_checks;
CREATE TRIGGER figure_checks_guard
  BEFORE INSERT ON figure_checks
  FOR EACH ROW EXECUTE FUNCTION lvrf_figure_check_guard();

-- ------------------------------------------------------------------
-- 26. C1 (0040, 25 Oct 2026) — correcting what a link supports; errata on
--     sealed runs (LVRF_PLAN §9; Brad's ruling, C1-D1–D4; placed before
--     section 14 so the manifest includes these)
-- ------------------------------------------------------------------
--   value_outcome_evidence_guard      BEFORE INSERT OR UPDATE —
--     INSERT: a link is inserted current. A correcting link (corrects_supports
--       set) is the steward's, and names a link of the same outcome and
--       evidence with that supports — withdrawn first: inserting it before the
--       withdrawal is refused by value_outcome_evidence_one_current (C1-D1).
--       Any other insert on a retired engagement's outcome is refused: the
--       freeze, in the database (C1-D2).
--     UPDATE: the only change is the withdrawal — once, by the steward. A
--       link's outcome, evidence, supports and correction never change.
--   value_outcome_evidence_vendor_impact_only  BEFORE INSERT — a
--     vendor_publication about an account that is not the tenant's own may
--     support the impact basis only (Brad's ruling, point 3).
--   run_errata_audit, _no_delete, _immutable, _steward_only — an erratum is
--     the steward's, on a locked run of their tenant, about that run's
--     outcome and a current corrected link of it; and it is final. One per run
--     and correction (run_errata_one_per_correction); a later one supersedes
--     it, naming it — same run, same correction — at most once (C1 review).
--
-- CONSEQUENCE: trigger count goes 135 -> 141.

CREATE OR REPLACE FUNCTION lvrf_outcome_evidence_link_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  o record;
  steward uuid;
BEGIN
  SELECT i.tenant_id, (g.deleted_at IS NOT NULL OR g.superseded_by_id IS NOT NULL) AS retired
    INTO o
    FROM value_outcomes vo JOIN institutions i ON i.id = vo.institution_id JOIN engagements g ON g.id = vo.engagement_id
   WHERE vo.id = NEW.value_outcome_id;
  SELECT steward_person_id INTO steward FROM tenants WHERE id = o.tenant_id;
  IF TG_OP = 'INSERT' THEN
    IF NEW.withdrawn_at IS NOT NULL OR NEW.withdrawn_by_person_id IS NOT NULL OR NEW.withdrawal_reason IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcome_evidence: a link is recorded current; its withdrawal is a later act.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_guard';
    END IF;
    IF NEW.corrects_supports IS NOT NULL THEN
      IF steward IS NULL OR NEW.corrected_by_person_id IS DISTINCT FROM steward THEN
        RAISE EXCEPTION 'LVRF: value_outcome_evidence: only the steward corrects what a link supports.'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_guard';
      END IF;
      IF NOT EXISTS (SELECT 1 FROM value_outcome_evidence l
                      WHERE l.value_outcome_id = NEW.value_outcome_id AND l.evidence_id = NEW.evidence_id AND l.supports = NEW.corrects_supports) THEN
        RAISE EXCEPTION 'LVRF: value_outcome_evidence: a correction replaces a link of the same outcome and evidence; none supports %.', NEW.corrects_supports
          USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_guard';
      END IF;
      RETURN NEW;
    END IF;
    -- L52 (Brad, 1 Nov 2026): a frozen outcome's link follows its evidence's supersession, and only that: the same
    -- support, from a row this one supersedes, withdrawn in this transaction.
    IF o.retired AND EXISTS (SELECT 1 FROM evidence p JOIN value_outcome_evidence l ON l.evidence_id = p.id
                              WHERE p.superseded_by_id = NEW.evidence_id AND l.value_outcome_id = NEW.value_outcome_id
                                AND l.supports = NEW.supports AND l.withdrawn_at = now()) THEN
      RETURN NEW;
    END IF;
    IF o.retired THEN
      RAISE EXCEPTION 'LVRF: value_outcome_evidence: this outcome belongs to a retired engagement: its outcomes are frozen. Only a correction of what a link supports is recorded on it.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_frozen';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.value_outcome_id IS DISTINCT FROM OLD.value_outcome_id OR NEW.evidence_id IS DISTINCT FROM OLD.evidence_id
     OR NEW.supports IS DISTINCT FROM OLD.supports OR NEW.corrects_supports IS DISTINCT FROM OLD.corrects_supports
     OR NEW.corrected_by_person_id IS DISTINCT FROM OLD.corrected_by_person_id OR NEW.correction_reason IS DISTINCT FROM OLD.correction_reason THEN
    RAISE EXCEPTION 'LVRF: value_outcome_evidence: a link is never edited. Withdraw it; correct what it supports with a new link.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_guard';
  END IF;
  IF OLD.withdrawn_at IS NOT NULL AND (NEW.withdrawn_at IS DISTINCT FROM OLD.withdrawn_at
     OR NEW.withdrawn_by_person_id IS DISTINCT FROM OLD.withdrawn_by_person_id OR NEW.withdrawal_reason IS DISTINCT FROM OLD.withdrawal_reason) THEN
    RAISE EXCEPTION 'LVRF: value_outcome_evidence: this link is already withdrawn; a withdrawal is final.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_guard';
  END IF;
  IF OLD.withdrawn_at IS NULL AND NEW.withdrawn_at IS NOT NULL
     AND (steward IS NULL OR NEW.withdrawn_by_person_id IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: value_outcome_evidence: only the steward withdraws a link.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_guard';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_outcome_evidence_guard ON value_outcome_evidence;
CREATE TRIGGER value_outcome_evidence_guard
  BEFORE INSERT OR UPDATE ON value_outcome_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_outcome_evidence_link_guard();

CREATE OR REPLACE FUNCTION lvrf_vendor_impact_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  ev_kind text;
  own boolean;
BEGIN
  SELECT e.kind::text INTO ev_kind FROM evidence e WHERE e.id = NEW.evidence_id;
  SELECT i.is_tenant_self INTO own FROM value_outcomes vo JOIN institutions i ON i.id = vo.institution_id WHERE vo.id = NEW.value_outcome_id;
  IF ev_kind = 'vendor_publication' AND NOT coalesce(own, false) AND NEW.supports IN ('baseline', 'actual') THEN
    RAISE EXCEPTION 'LVRF: a vendor publication about another company is not evidence of this account''s %: it may support the impact basis only.', NEW.supports
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_vendor_impact_only';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_outcome_evidence_vendor_impact_only ON value_outcome_evidence;
CREATE TRIGGER value_outcome_evidence_vendor_impact_only
  BEFORE INSERT ON value_outcome_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_vendor_impact_only();

CREATE OR REPLACE FUNCTION lvrf_run_erratum_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION
    'LVRF: erratum % is final. It records what a sealed run got wrong, who said so and when. A further finding is a further erratum.', OLD.id
    USING ERRCODE = 'check_violation';
END $$;

-- C2c: two texts are the same once case, runs of white space, and spaces or full stops at either end are set aside.
CREATE OR REPLACE FUNCTION lvrf_same_text(a text, bs text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT EXISTS (SELECT 1 FROM unnest(bs) b
                  WHERE b IS NOT NULL AND a IS NOT NULL
                    AND btrim(regexp_replace(lower(a), '[[:space:]]+', ' ', 'g'), ' .') = btrim(regexp_replace(lower(b), '[[:space:]]+', ' ', 'g'), ' .'))
$$;

-- B4 addendum (§35; Brad, 6 Nov 2026): a sealed finding its own seal contradicts. Until the fix, produce-run sealed an
-- absent committer or verifier as "synthetic" (F2; F3's "the verifier of record is synthetic") and F3 said the outcome
-- "remains 'measured'" whatever its realization. Each row: the finding code, its sealed sentence (false), and the true
-- sentence, composed only from the run's own seal: its committer and verifier factor notes and its realization. The
-- "[SIM] (no sponsor of record)" / "(no verifier of record)" placeholder of early runs is absence (Brad's ruling). A run
-- whose finding is true (e.g. Skillsoft run 1: a named simulated sponsor and verifier, measured) yields no row.
CREATE OR REPLACE FUNCTION lvrf_misstated_findings(p_run uuid) RETURNS TABLE(code text, false_text text, true_text text)
LANGUAGE sql STABLE AS $$
  WITH r AS (
    SELECT v.payload AS p, v.payload->>'realization' AS realization,
           (SELECT f->>'note' FROM jsonb_array_elements(coalesce(v.payload->'confidence'->'factors', '[]'::jsonb)) f
             WHERE f->>'factor' = 'human_commit_of_record' LIMIT 1) AS cnote,
           (SELECT f->>'note' FROM jsonb_array_elements(coalesce(v.payload->'confidence'->'factors', '[]'::jsonb)) f
             WHERE f->>'factor' = 'human_verifier_of_record' LIMIT 1) AS vnote
      FROM value_runs v WHERE v.id = p_run),
  a AS (
    SELECT r.*,
           coalesce(r.cnote LIKE 'No committer of record has been named%' OR r.cnote LIKE '%[SIM] (no sponsor of record)%', false) AS c_absent,
           coalesce(r.cnote LIKE '%[SIM] (no sponsor of record)%', false) AS c_placeholder,
           coalesce(r.vnote LIKE 'No verifier of record has been named%' OR r.vnote LIKE '%[SIM] (no verifier of record)%', false) AS v_absent,
           coalesce(r.vnote LIKE '%[SIM] (no verifier of record)%', false) AS v_placeholder
      FROM r),
  f AS (
    SELECT a.*, x->>'code' AS fcode, x->>'message' AS msg,
           coalesce(x->>'message' LIKE '%the verifier of record is synthetic%', false) AS says_synthetic_verifier,
           coalesce(x->>'message' LIKE '%remains ''measured''%', false) AS says_measured
      FROM a, jsonb_array_elements(coalesce(a.p->'findings', '[]'::jsonb)) x)
  -- The factor note is quoted verbatim, never trimmed. The sentence's own full stop is added only when the sentence does
  -- not already end in one inside the closing quote (Brad, 14 Nov 2026: no "named.”."), so the text is s, closed once.
  SELECT x.code, x.false_text, x.s || CASE WHEN x.s LIKE '%.”' THEN '' ELSE '.' END
    FROM (
      SELECT 'F2'::text AS code, f.msg AS false_text,
             'In this run''s seal no committer of record was named: its committer factor reads “' || f.cnote || '”'
               || CASE WHEN f.c_placeholder THEN ', a placeholder for no one, not a simulated person' ELSE '' END AS s
        FROM f WHERE f.fcode = 'F2' AND f.c_absent
      UNION ALL
      SELECT 'F3'::text, f.msg,
             'In this run''s seal ' || array_to_string(ARRAY[
               CASE WHEN f.v_absent AND f.says_synthetic_verifier THEN 'no verifier of record was named: its verifier factor reads “' || f.vnote || '”'
                      || CASE WHEN f.v_placeholder THEN ', a placeholder for no one, not a simulated person' ELSE '' END END,
               CASE WHEN f.says_measured AND f.realization IS DISTINCT FROM 'measured'
                    THEN 'the outcome was sealed as ' || coalesce(f.realization, 'no realization') || ', not measured' END], '; and ')
        FROM f WHERE f.fcode = 'F3' AND ((f.v_absent AND f.says_synthetic_verifier) OR (f.says_measured AND f.realization IS DISTINCT FROM 'measured'))
    ) x
$$;

CREATE OR REPLACE FUNCTION lvrf_run_erratum_steward_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  r record;
  steward uuid;
BEGIN
  SELECT tenant_id, locked_at, payload->>'valueOutcomeId' AS outcome INTO r FROM value_runs WHERE id = NEW.value_run_id;
  IF r.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: run_errata: run % is not one of your company''s runs.', NEW.value_run_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  IF r.locked_at IS NULL THEN
    RAISE EXCEPTION 'LVRF: run_errata: an erratum is recorded on a locked run; an unlocked run is replaced, not corrected.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- C3: a run sealed before runs carried their outcome (Curia 3-6) is named by its engagement's outcome
  -- (a credit erratum only); every other erratum names the outcome the run sealed.
  -- C3b: an unsourced-figure erratum names the outcome the run sealed, read from the seal or, for a run that
  -- sealed none, the engagement's outcome current at its sealing (lvrf_run_outcome_at_sealing; exact or NULL).
  IF r.outcome IS DISTINCT FROM NEW.value_outcome_id::text
     AND NOT (NEW.kind = 'non_customer_credit' AND r.outcome IS NULL
              AND EXISTS (SELECT 1 FROM value_outcomes vo JOIN value_runs vr ON vr.engagement_id = vo.engagement_id
                           WHERE vr.id = NEW.value_run_id AND vo.id = NEW.value_outcome_id))
     AND NOT (NEW.kind = 'unsourced_figure' AND r.outcome IS NULL AND lvrf_run_outcome_at_sealing(NEW.value_run_id) = NEW.value_outcome_id)
     AND NOT (NEW.kind = 'misstated_finding' AND r.outcome IS NULL AND lvrf_run_outcome_at_sealing(NEW.value_run_id) = NEW.value_outcome_id) THEN
    RAISE EXCEPTION 'LVRF: run_errata: the erratum''s outcome is not the one run % sealed.', NEW.value_run_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- C3b: an unsourced-figure erratum is about its finding: the finding's outcome, and a seal carrying that figure at that value.
  IF NEW.kind = 'unsourced_figure' AND NOT EXISTS (
       SELECT 1 FROM figure_findings f JOIN value_runs vr ON vr.id = NEW.value_run_id
        WHERE f.id = NEW.figure_finding_id AND f.value_outcome_id = NEW.value_outcome_id
          AND (vr.payload->>(CASE f.field WHEN 'baseline_value' THEN 'baselineValue' WHEN 'actual_value' THEN 'actualValue' ELSE 'claimedCurrencyImpact' END))::numeric = f.value) THEN
    RAISE EXCEPTION 'LVRF: run_errata: an unsourced-figure erratum names its finding, beside a run whose seal carries that figure at that value.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- B4 addendum (§35): a misstated-finding erratum states a finding its own seal contradicts, in the words read from the
  -- seal (lvrf_misstated_findings), never typed; a run whose finding is true has none to state.
  IF NEW.kind = 'misstated_finding' AND NOT EXISTS (
       SELECT 1 FROM lvrf_misstated_findings(NEW.value_run_id) m
        WHERE m.code = NEW.finding_code AND m.false_text = NEW.what_was_wrong AND m.true_text = NEW.what_is_right) THEN
    RAISE EXCEPTION 'LVRF: run_errata: run %''s sealed finding % is not contradicted by its own seal in these words; a misstated-finding erratum states only what lvrf_misstated_findings() reads from the seal.',
      NEW.value_run_id, coalesce(NEW.finding_code, '(none)')
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- C3b (condition 3): what the erratum states of the account stays true whenever it is written.
  IF NEW.kind = 'unsourced_figure' AND coalesce(array_length(lvrf_figure_finding_blockers(
       (SELECT f.institution_id FROM figure_findings f WHERE f.id = NEW.figure_finding_id)), 1), 0) > 0 THEN
    RAISE EXCEPTION 'LVRF: run_errata: the record now holds something from this account (%), so "no source on record" cannot be stated.',
      array_to_string(lvrf_figure_finding_blockers((SELECT f.institution_id FROM figure_findings f WHERE f.id = NEW.figure_finding_id)), '; ')
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- An erratum is about a correction: a current, correcting link of that support (C3: a link correction's).
  -- L52 (Brad, 1 Nov 2026): a link that followed its evidence's supersession is still that link, however many
  -- steps on: the correcting link on this row, and a current link of that support somewhere along its chain.
  IF NEW.kind = 'link_correction' AND NOT (
       EXISTS (SELECT 1 FROM value_outcome_evidence l
                WHERE l.value_outcome_id = NEW.value_outcome_id AND l.evidence_id = NEW.evidence_id
                  AND l.supports = NEW.corrected_to_supports AND l.corrects_supports IS NOT NULL)
       AND EXISTS (SELECT 1 FROM value_outcome_evidence l
                    WHERE l.value_outcome_id = NEW.value_outcome_id AND l.evidence_id IN (SELECT lvrf_evidence_chain(NEW.evidence_id))
                      AND l.supports = NEW.corrected_to_supports AND l.withdrawn_at IS NULL)) THEN
    RAISE EXCEPTION 'LVRF: run_errata: an erratum is about a corrected link; this outcome has no current link of that evidence corrected to %.', NEW.corrected_to_supports
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- C1 review (Brad, 25 Oct 2026): an erratum is corrected only by one that supersedes it — same run, same correction.
  IF NEW.supersedes_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM run_errata p WHERE p.id = NEW.supersedes_id AND p.value_run_id = NEW.value_run_id
          AND p.evidence_id = NEW.evidence_id AND p.corrected_to_supports = NEW.corrected_to_supports) THEN
    RAISE EXCEPTION 'LVRF: run_errata: an erratum supersedes one of the same run and the same correction.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  -- C2c (Brad, 26 Oct 2026): the reason for superseding says why the earlier erratum is superseded; it may not
  -- repeat the erratum's own text (this one's, or the one it supersedes). New rows only: runs 13 and 17's stay as recorded.
  IF NEW.supersedes_id IS NOT NULL AND lvrf_same_text(NEW.supersession_reason, ARRAY[NEW.what_was_wrong, NEW.what_is_right, NEW.reason,
       (SELECT p.what_was_wrong FROM run_errata p WHERE p.id = NEW.supersedes_id), (SELECT p.what_is_right FROM run_errata p WHERE p.id = NEW.supersedes_id),
       (SELECT p.reason FROM run_errata p WHERE p.id = NEW.supersedes_id)]) THEN
    RAISE EXCEPTION 'LVRF: run_errata: the reason for superseding repeats the erratum''s own text; say why the earlier erratum is superseded.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF steward IS NULL OR NEW.recorded_by_person_id IS DISTINCT FROM steward
     OR (lvrf_current_actor() IS NOT NULL AND lvrf_current_actor() IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: run_errata: only the steward records an erratum.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'run_errata_steward_only';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS run_errata_audit ON run_errata;
CREATE TRIGGER run_errata_audit
  AFTER INSERT OR UPDATE ON run_errata
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();

DROP TRIGGER IF EXISTS run_errata_no_delete ON run_errata;
CREATE TRIGGER run_errata_no_delete
  BEFORE DELETE ON run_errata
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
    'An erratum records what a sealed run got wrong. It cannot be deleted.'
  );

DROP TRIGGER IF EXISTS run_errata_immutable ON run_errata;
CREATE TRIGGER run_errata_immutable
  BEFORE UPDATE ON run_errata
  FOR EACH ROW EXECUTE FUNCTION lvrf_run_erratum_is_final();

DROP TRIGGER IF EXISTS run_errata_steward_only ON run_errata;
CREATE TRIGGER run_errata_steward_only
  BEFORE INSERT ON run_errata
  FOR EACH ROW EXECUTE FUNCTION lvrf_run_erratum_steward_only();

-- ------------------------------------------------------------------
-- 27. P2 (0041, 25 Oct 2026) — governance acts, research imports, and the
--     presence check (LVRF_PLAN §10; design §2.4/§5.1; P2-D1–D8; Step 0
--     proved the mechanism on a scratch database: scripts/step0_act_presence.sh;
--     placed before section 14 so the manifest includes these)
-- ------------------------------------------------------------------
--   governance_acts_audit, _no_delete, _immutable, _guard — an act is the
--     session actor's, names a subject (and any result) that exists in its
--     tenant, and carries THIS transaction's txid (forced: it cannot be
--     written for another transaction).
--   research_imports_audit, _no_delete, _immutable — the pasted text and its
--     hash are final.
--   research_results_import_matches — a result's import answered the
--     result's own prompt, in its tenant; import_id never changes.
--   <t>_act_present on 18 governed tables (P2-D3) — a DEFERRED constraint
--     trigger: at COMMIT, a governed transition of a row with no act naming
--     it (subject or result) in the same transaction is refused.
--
-- CONSEQUENCE: trigger count goes 141 -> 167 (4 + 3 + 1 + 18).

CREATE OR REPLACE FUNCTION lvrf_governed_row_tenant(p_table text, p_id uuid) RETURNS uuid
LANGUAGE plpgsql STABLE AS $$
DECLARE
  t text := CASE WHEN p_table = 'value_outcome_evidence' THEN 'value_outcomes' ELSE p_table END;
  j jsonb;
BEGIN
  IF t NOT IN ('research_imports', 'research_results', 'evidence', 'value_outcomes', 'value_runs', 'engagements',
               'industry_measures', 'value_levers', 'lever_offerings', 'reference_example_markers', 'value_hypotheses',
               'account_person_links', 'institution_facts', 'institution_entities', 'business_metrics',
               'industry_measure_exclusions', 'run_errata', 'customer_role_grants', 'system_exercise_marks', 'figure_findings', 'industries',
               -- B3 (§19, section 33)
               'policy_values', 'lens_policies', 'monetization_rates', 'roadmap_milestones', 'record_documents', 'outcome_withdrawals',
               -- S2 (§21, section 36)
               'research_clearances',
               -- S7b (§27, section 39)
               'story_records',
               -- §43 (section 40)
               'offerings', 'capability_industry_measures',
               -- §46 (section 41)
               'pack_basis_note_corrections', 'research_result_note_corrections') THEN
    RETURN NULL;
  END IF;
  EXECUTE format('SELECT to_jsonb(x) FROM public.%I x WHERE x.id = $1', t) INTO j USING p_id;
  IF j IS NULL THEN RETURN NULL; END IF;
  IF j ? 'tenant_id' AND j->>'tenant_id' IS NOT NULL THEN RETURN (j->>'tenant_id')::uuid; END IF;
  IF j ? 'institution_id' AND j->>'institution_id' IS NOT NULL THEN
    RETURN (SELECT i.tenant_id FROM institutions i WHERE i.id = (j->>'institution_id')::uuid);
  END IF;
  IF j ? 'industry_id' AND j->>'industry_id' IS NOT NULL THEN
    RETURN (SELECT d.tenant_id FROM industries d WHERE d.id = (j->>'industry_id')::uuid);
  END IF;
  -- §43 (section 40): a claim's company is its capability's account's.
  IF j ? 'capability_id' AND j->>'capability_id' IS NOT NULL THEN
    RETURN (SELECT i.tenant_id FROM capabilities c JOIN institutions i ON i.id = c.institution_id WHERE c.id = (j->>'capability_id')::uuid);
  END IF;
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION lvrf_governance_act_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  st uuid;
  rt uuid;
BEGIN
  -- The transaction's own id, always: an act cannot be written for another transaction.
  NEW.txid := txid_current();
  NEW.at := now();
  IF lvrf_current_actor() IS NOT NULL AND NEW.actor_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: governance_acts: an act is recorded by the person acting; % is not the actor of this request.', NEW.actor_person_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_acts_guard';
  END IF;
  st := lvrf_governed_row_tenant(NEW.subject_table, NEW.subject_id);
  IF st IS NULL THEN
    RAISE EXCEPTION 'LVRF: governance_acts: the act''s subject %.% does not exist, or is not a governed table.', NEW.subject_table, NEW.subject_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_acts_guard';
  END IF;
  IF st IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: governance_acts: the act''s subject is not in your company''s record.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_acts_guard';
  END IF;
  IF NEW.subject_table = 'value_outcome_evidence'
     AND NOT EXISTS (SELECT 1 FROM value_outcome_evidence l WHERE l.value_outcome_id = NEW.subject_id AND l.evidence_id = NEW.result_id) THEN
    RAISE EXCEPTION 'LVRF: governance_acts: an act on a link names its outcome and its evidence; there is no such link.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_acts_guard';
  END IF;
  -- L52: an opening that finds the source does not support the evidence says why. A Yes records a reading; a No has only this.
  IF NEW.act = 'open_citation' AND NEW.subject_table = 'evidence'
     AND EXISTS (SELECT 1 FROM evidence e WHERE e.id = NEW.subject_id AND NOT e.source_verified)
     AND length(btrim(coalesce(NEW.reason, ''))) < 12 THEN
    RAISE EXCEPTION 'LVRF: governance_acts: an opening that does not support the evidence says why, in at least 12 characters.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_acts_no_opening_reason';
  END IF;
  IF NEW.result_table IS NOT NULL AND NEW.subject_table <> 'value_outcome_evidence' THEN
    rt := lvrf_governed_row_tenant(NEW.result_table, NEW.result_id);
    IF rt IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: governance_acts: the act''s result %.% is not in your company''s record.', NEW.result_table, NEW.result_id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_acts_guard';
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION lvrf_governance_act_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'LVRF: % % is final. An act records who did what, when and why; it is never edited.', TG_TABLE_NAME, OLD.id
    USING ERRCODE = 'check_violation';
END $$;

DROP TRIGGER IF EXISTS governance_acts_audit ON governance_acts;
CREATE TRIGGER governance_acts_audit AFTER INSERT OR UPDATE ON governance_acts
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS governance_acts_no_delete ON governance_acts;
CREATE TRIGGER governance_acts_no_delete BEFORE DELETE ON governance_acts
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('An act records who did what, when and why. It cannot be deleted.');
DROP TRIGGER IF EXISTS governance_acts_immutable ON governance_acts;
CREATE TRIGGER governance_acts_immutable BEFORE UPDATE ON governance_acts
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS governance_acts_guard ON governance_acts;
CREATE TRIGGER governance_acts_guard BEFORE INSERT ON governance_acts
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_guard();

DROP TRIGGER IF EXISTS research_imports_audit ON research_imports;
CREATE TRIGGER research_imports_audit AFTER INSERT OR UPDATE ON research_imports
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS research_imports_no_delete ON research_imports;
CREATE TRIGGER research_imports_no_delete BEFORE DELETE ON research_imports
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A research import is the text a result was parsed from. It cannot be deleted.');
DROP TRIGGER IF EXISTS research_imports_immutable ON research_imports;
CREATE TRIGGER research_imports_immutable BEFORE UPDATE ON research_imports
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();

CREATE OR REPLACE FUNCTION lvrf_research_result_import_matches() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  imp record;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.import_id IS DISTINCT FROM OLD.import_id THEN
    RAISE EXCEPTION 'LVRF: research_results: a result''s import is recorded when it is parsed and never changes.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_results_import_matches';
  END IF;
  -- A result with no prompt is research_results_prompt_named's to refuse, not this trigger's.
  IF NEW.import_id IS NOT NULL AND NEW.prompt_id IS NOT NULL THEN
    SELECT prompt_id, tenant_id INTO imp FROM research_imports WHERE id = NEW.import_id;
    IF imp.prompt_id IS DISTINCT FROM NEW.prompt_id OR imp.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'LVRF: research_results: this result''s import answered another prompt; a result is parsed from the import of its own prompt.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_results_import_matches';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_results_import_matches ON research_results;
CREATE TRIGGER research_results_import_matches BEFORE INSERT OR UPDATE ON research_results
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_result_import_matches();

-- The presence check. One function; each table's governed transitions are
-- named here (P2-D3). Runs at COMMIT (deferred), so the act may be written
-- before or after the change, but in the same transaction (Step 0, S1–S8).
CREATE OR REPLACE FUNCTION lvrf_require_act() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  o jsonb := CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE '{}'::jsonb END;
  n jsonb := to_jsonb(NEW);
  what text;
  k uuid;
  r uuid;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    -- Common to every governed table: a retirement or a supersession.
    IF o ? 'deleted_at' AND o->>'deleted_at' IS NULL AND n->>'deleted_at' IS NOT NULL THEN what := 'a retirement';
    ELSIF o ? 'retired_at' AND o->>'retired_at' IS NULL AND n->>'retired_at' IS NOT NULL THEN what := 'a retirement';
    ELSIF o ? 'superseded_by_id' AND o->>'superseded_by_id' IS NULL AND n->>'superseded_by_id' IS NOT NULL THEN what := 'a supersession';
    END IF;
    IF what IS NULL THEN
      CASE TG_TABLE_NAME
        WHEN 'research_results' THEN
          IF o->>'review_state' = 'pending' AND n->>'review_state' <> 'pending' THEN what := 'a review (' || (n->>'review_state') || ')'; END IF;
        WHEN 'evidence' THEN
          IF NOT (o->>'citation_resolved')::boolean AND (n->>'citation_resolved')::boolean THEN what := 'a citation opened';
          ELSIF (o->>'source_verified')::boolean AND NOT (n->>'source_verified')::boolean THEN what := 'a verification withdrawn';
          ELSIF (o->'about_institution_id') IS DISTINCT FROM (n->'about_institution_id')
             OR (o->'about_other_party') IS DISTINCT FROM (n->'about_other_party') THEN what := 'what it is about stated';
          END IF;
        WHEN 'value_outcomes' THEN
          IF (o->'committed_at') IS DISTINCT FROM (n->'committed_at') OR (o->'target_value') IS DISTINCT FROM (n->'target_value') THEN what := 'a commitment';
          ELSIF (o->'actual_value') IS DISTINCT FROM (n->'actual_value') OR (o->'actual_measured_at') IS DISTINCT FROM (n->'actual_measured_at') THEN what := 'a measurement';
          ELSIF (o->'verified_by_person_id') IS DISTINCT FROM (n->'verified_by_person_id') OR (o->'verified_at') IS DISTINCT FROM (n->'verified_at') THEN what := 'a verification';
          END IF;
        WHEN 'value_runs' THEN
          IF o->>'locked_at' IS NULL AND n->>'locked_at' IS NOT NULL THEN what := 'a lock'; END IF;
        WHEN 'value_outcome_evidence' THEN
          IF o->>'withdrawn_at' IS NULL AND n->>'withdrawn_at' IS NOT NULL THEN what := 'a withdrawal'; END IF;
        WHEN 'customer_role_grants' THEN
          IF o->>'revoked_at' IS NULL AND n->>'revoked_at' IS NOT NULL THEN what := 'a revocation'; END IF;
        -- S7b (section 39): a story's withdrawal.
        WHEN 'story_records' THEN
          IF o->>'withdrawn_at' IS NULL AND n->>'withdrawn_at' IS NOT NULL THEN what := 'a story withdrawn'; END IF;
        -- §43 (section 40): a catalog entry's status change, or its source recorded.
        WHEN 'offerings' THEN
          IF (o->'status') IS DISTINCT FROM (n->'status') THEN what := 'the entry made ' || (n->>'status');
          ELSIF (o->'source_refs') IS DISTINCT FROM (n->'source_refs') THEN what := 'a source recorded';
          END IF;
        -- §43 (Brad, 9 Dec 2026): every change of a claim is a governance act.
        WHEN 'capability_industry_measures' THEN
          IF (o->'status') IS DISTINCT FROM (n->'status') THEN what := 'the claim made ' || (n->>'status');
          ELSIF (o->'citation') IS DISTINCT FROM (n->'citation') OR (o->'source_class') IS DISTINCT FROM (n->'source_class') THEN what := 'a source recorded';
          END IF;
        ELSE NULL;
      END CASE;
    END IF;
  ELSE
    CASE TG_TABLE_NAME
      WHEN 'value_levers' THEN what := 'a lever ratified';
      WHEN 'lever_offerings' THEN what := 'a solution linked';
      WHEN 'industry_measure_exclusions' THEN what := 'an exclusion';
      WHEN 'reference_example_markers' THEN what := 'a marker';
      WHEN 'run_errata' THEN what := 'an erratum';
      WHEN 'research_imports' THEN what := 'an import';
      WHEN 'customer_role_grants' THEN what := 'a role named';
      WHEN 'system_exercise_marks' THEN what := 'a mark';
      WHEN 'figure_findings' THEN what := 'a finding';
      WHEN 'industries' THEN what := 'an industry added';
      -- B3 (§19): the value case's governed inputs; a record document only when it is a share for review (D-M21).
      WHEN 'policy_values' THEN what := 'a policy value set';
      WHEN 'lens_policies' THEN what := 'a lens policy ratified';
      WHEN 'monetization_rates' THEN what := 'a monetization rate recorded';
      WHEN 'roadmap_milestones' THEN what := 'a milestone planned';
      WHEN 'outcome_withdrawals' THEN what := 'a ' || (n->>'kind') || ' withdrawn';
      -- S2 (section 36): a clearance for research with Claude, or its withdrawal.
      WHEN 'research_clearances' THEN what := CASE n->>'kind' WHEN 'clearance' THEN 'a clearance for research with Claude' ELSE 'a clearance withdrawn' END;
      -- S7b (section 39): a story of record issued.
      WHEN 'story_records' THEN what := 'a story issued';
      -- §46 (section 41): a basis note or a reviewer's note corrected.
      WHEN 'pack_basis_note_corrections' THEN what := 'a basis note corrected';
      WHEN 'research_result_note_corrections' THEN what := 'a reviewer''s note corrected';
      WHEN 'record_documents' THEN
        IF n->>'kind' = 'share_for_review' THEN what := 'a share for review'; END IF;
      WHEN 'value_outcome_evidence' THEN
        IF n->>'corrects_supports' IS NOT NULL THEN what := 'a correcting link'; END IF;
      ELSE NULL;
    END CASE;
  END IF;
  IF what IS NULL THEN RETURN NULL; END IF;

  IF TG_TABLE_NAME = 'value_outcome_evidence' THEN
    k := (n->>'value_outcome_id')::uuid;
    r := (n->>'evidence_id')::uuid;
    IF EXISTS (SELECT 1 FROM governance_acts a
                WHERE a.txid = txid_current() AND a.subject_table = TG_TABLE_NAME AND a.subject_id = k AND a.result_id = r) THEN
      RETURN NULL;
    END IF;
    RAISE EXCEPTION 'LVRF: value_outcome_evidence (outcome %, evidence %): % with no governance act recorded in this transaction.', k, r, what
      USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_act_present';
  END IF;
  k := (n->>'id')::uuid;
  IF EXISTS (SELECT 1 FROM governance_acts a
              WHERE a.txid = txid_current()
                AND ((a.subject_table = TG_TABLE_NAME AND a.subject_id = k)
                  OR (a.result_table = TG_TABLE_NAME AND a.result_id = k))) THEN
    RETURN NULL;
  END IF;
  RAISE EXCEPTION 'LVRF: % %: % with no governance act recorded in this transaction.', TG_TABLE_NAME, k, what
    USING ERRCODE = 'check_violation', CONSTRAINT = 'governance_act_present';
END $$;

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'industries', 'research_imports', 'research_results', 'evidence', 'value_outcomes', 'value_runs', 'engagements',
    'industry_measures', 'value_levers', 'lever_offerings', 'reference_example_markers', 'value_hypotheses',
    'account_person_links', 'institution_facts', 'institution_entities', 'business_metrics',
    'industry_measure_exclusions', 'value_outcome_evidence', 'run_errata', 'customer_role_grants', 'system_exercise_marks', 'figure_findings',
    'policy_values', 'lens_policies', 'monetization_rates', 'roadmap_milestones', 'record_documents', 'outcome_withdrawals',
    'research_clearances', 'story_records',
    -- §43 (section 40)
    'offerings', 'capability_industry_measures',
    -- §46 (section 41)
    'pack_basis_note_corrections', 'research_result_note_corrections']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_act_present', t);
    EXECUTE format('CREATE CONSTRAINT TRIGGER %I AFTER INSERT OR UPDATE ON %I DEFERRABLE INITIALLY DEFERRED '
                   'FOR EACH ROW EXECUTE FUNCTION lvrf_require_act()', t || '_act_present', t);
  END LOOP;
END $$;

-- lvrf_lineage(table, id[, figure]) — "where did this come from" (P2, design
-- §2.4; P2-D1, D2, D7). Read-only. Each step: what, the row, who, when, and
-- its source: 'act' (a governance act recorded at the time), 'record' (the
-- row's own who/when columns or the audit log — history before governance
-- acts is labelled so, never turned into an act: P2-D2), 'seal' (a run's
-- sealed payload). Outcome evidence in a run is matched by kind, summary and
-- source, labelled so: snapshots carry no evidence id (P2-D7).
CREATE OR REPLACE FUNCTION lvrf_lineage_act(p_table text, p_id uuid, p_acts text[])
RETURNS TABLE (actor text, at timestamptz, reason text, act text, result_table text, result_id uuid)
LANGUAGE sql STABLE AS $$
  SELECT p.full_name, a.at, a.reason, a.act::text, a.result_table, a.result_id
    FROM governance_acts a JOIN persons p ON p.id = a.actor_person_id
   WHERE a.subject_table = p_table AND a.subject_id = p_id AND a.act::text = ANY (p_acts)
   ORDER BY a.at LIMIT 1
$$;

-- C2c (26 Oct 2026): a link's act, by its outcome, its evidence and its moment. An act's `at` is its
-- transaction's now() (forced by the guard), the same moment as the withdrawal it records. Before this,
-- a link step took the outcome's first act whatever its evidence: wrong once an outcome has two.
CREATE OR REPLACE FUNCTION lvrf_lineage_link_act(p_outcome uuid, p_evidence uuid, p_at timestamptz, p_acts text[])
RETURNS TABLE (actor text, at timestamptz)
LANGUAGE sql STABLE AS $$
  SELECT p.full_name, a.at
    FROM governance_acts a JOIN persons p ON p.id = a.actor_person_id
   WHERE a.subject_table = 'value_outcome_evidence' AND a.subject_id = p_outcome AND a.result_id = p_evidence
     AND a.at = p_at AND a.act::text = ANY (p_acts)
   LIMIT 1
$$;

CREATE OR REPLACE FUNCTION lvrf_lineage_research(p_result uuid)
RETURNS TABLE (kind text, row_table text, row_id uuid, actor text, at timestamptz, source text, detail jsonb)
LANGUAGE plpgsql STABLE AS $$
DECLARE
  rr record;
  a record;
BEGIN
  SELECT r.*, pp.full_name AS parser INTO rr FROM research_results r JOIN persons pp ON pp.id = r.parsed_by_person_id WHERE r.id = p_result;
  IF rr.id IS NULL THEN RETURN; END IF;
  IF rr.prompt_id IS NULL THEN
    RETURN QUERY SELECT 'prompt'::text, NULL::text, NULL::uuid, NULL::text, NULL::timestamptz, 'record'::text,
      jsonb_build_object('note', 'untracked: parsed before research prompts were tracked (12 Oct 2026)');
  ELSE
    RETURN QUERY SELECT 'prompt'::text, 'research_prompts'::text, p.id, g.full_name, p.generated_at, 'record'::text,
      jsonb_build_object('phase', p.phase, 'contract_version', p.contract_version, 'template_version', p.template_version,
                         'prompt_sha256', encode(sha256(convert_to(p.prompt_text, 'UTF8')), 'hex'))
      FROM research_prompts p JOIN persons g ON g.id = p.generated_by_person_id WHERE p.id = rr.prompt_id;
  END IF;
  IF rr.import_id IS NULL THEN
    RETURN QUERY SELECT 'import'::text, NULL::text, NULL::uuid, NULL::text, NULL::timestamptz, 'record'::text,
      jsonb_build_object('note', 'no import (before research imports, 25 Oct 2026)');
  ELSE
    SELECT * INTO a FROM lvrf_lineage_act('research_imports', rr.import_id, ARRAY['import']);
    RETURN QUERY SELECT 'import'::text, 'research_imports'::text, i.id, coalesce(a.actor, ip.full_name), coalesce(a.at, i.imported_at),
      CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
      jsonb_build_object('raw_sha256', i.raw_sha256, 'byte_length', i.byte_length)
      FROM research_imports i JOIN persons ip ON ip.id = i.imported_by_person_id WHERE i.id = rr.import_id;
  END IF;
  RETURN QUERY SELECT 'result'::text, 'research_results'::text, rr.id, rr.parser, rr.parsed_at, 'record'::text,
    jsonb_build_object('field', rr.field_name, 'found', rr.found, 'research_tool', rr.research_tool, 'contract_version', rr.contract_version);
  SELECT * INTO a FROM lvrf_lineage_act('research_results', rr.id, ARRAY['accept', 'reject']);
  IF a.actor IS NOT NULL THEN
    RETURN QUERY SELECT a.act, 'research_results'::text, rr.id, a.actor, a.at, 'act'::text, jsonb_build_object('reason', a.reason);
  ELSIF rr.review_state::text <> 'pending' THEN
    RETURN QUERY SELECT (CASE WHEN rr.review_state::text = 'accepted' THEN 'accept' ELSE 'reject' END), 'research_results'::text, rr.id,
      (SELECT full_name FROM persons WHERE id = rr.reviewed_by_person_id), rr.reviewed_at, 'record'::text,
      jsonb_build_object('reason', rr.review_note, 'note', 'recorded before governance acts (25 Oct 2026)');
  ELSE
    RETURN QUERY SELECT 'pending'::text, 'research_results'::text, rr.id, NULL::text, NULL::timestamptz, 'record'::text,
      jsonb_build_object('note', 'not yet reviewed');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION lvrf_lineage_evidence(p_evidence uuid, p_with_research boolean)
RETURNS TABLE (kind text, row_table text, row_id uuid, actor text, at timestamptz, source text, detail jsonb)
LANGUAGE plpgsql STABLE AS $$
DECLARE
  e record;
  a record;
  rid uuid;
BEGIN
  SELECT ev.*, cp.full_name AS captured_by, lvrf_evidence_basis(ev) AS basis INTO e
    FROM evidence ev JOIN persons cp ON cp.id = ev.captured_by_person_id WHERE ev.id = p_evidence;
  IF e.id IS NULL THEN RETURN; END IF;
  IF p_with_research THEN
    SELECT r.id INTO rid FROM research_results r WHERE r.evidence_id = p_evidence ORDER BY r.parsed_at LIMIT 1;
    IF rid IS NOT NULL THEN RETURN QUERY SELECT * FROM lvrf_lineage_research(rid); END IF;
  END IF;
  RETURN QUERY SELECT 'evidence'::text, 'evidence'::text, e.id, e.captured_by, e.created_at, 'record'::text,
    jsonb_build_object('kind', e.kind, 'summary', e.summary, 'provenance', e.provenance, 'basis', e.basis,
                       'basis_reason', CASE WHEN lvrf_evidence_under_finding(e.id) THEN 'no source on record' END,
                       'evidence_form', e.evidence_form, 'quote_text', e.quote_text, 'locator', e.locator, 'how_read', e.how_read,
                       'ai_sourced', e.ai_sourced, 'source_verified', e.source_verified,
                       -- L41: what it is about, as stated; NULL until stated.
                       'about', lvrf_evidence_about(e.about_institution_id, e.about_other_party),
                       'attester_document', e.attester_document,
                       -- C3b (Brad's condition 2): a derived reading, changing nothing: verified, and no citation opened.
                       'verified_unopened', e.source_verified AND NOT e.citation_resolved,
                       -- C3: the row's system-exercise mark; an attester's customer-side role with its source, or why not.
                       'system_exercise', lvrf_system_exercise_mark('evidence', e.id),
                       'attested_by', (SELECT full_name FROM persons WHERE id = e.attested_by_person_id),
                       'attester_roles', CASE WHEN e.attested_by_person_id IS NULL THEN NULL ELSE lvrf_customer_roles(e.attested_by_person_id, e.institution_id) END,
                       'attester_not_customer_side', CASE WHEN e.attested_by_person_id IS NULL THEN NULL ELSE lvrf_customer_side_reason(e.attested_by_person_id, e.institution_id) END);
  -- L41-D7: an update with no actor is a migration's rule, and says so; nothing is written over it.
  RETURN QUERY SELECT 'migration_rule'::text, 'evidence'::text, e.id, NULL::text, al.at, 'record'::text,
    jsonb_build_object('note', 'Set simulated by migration 0011''s rule (provenance beginning [SIM]); no person acted.')
    FROM audit_log al
   WHERE al.table_name = 'evidence' AND al.record_id = e.id::text AND al.operation = 'update' AND al.actor_person_id IS NULL
     AND al.old_row->>'simulated' = 'false' AND al.new_row->>'simulated' = 'true';
  -- L52: a supersession, in both directions: the row this one replaced, and the row that replaced this one.
  RETURN QUERY SELECT 'supersedes'::text, 'evidence'::text, e.id, (SELECT p.full_name FROM persons p WHERE p.id = g.actor_person_id), g.at, 'act'::text,
      jsonb_build_object('other_id', g.subject_id, 'about', (SELECT lvrf_evidence_about(o.about_institution_id, o.about_other_party) FROM evidence o WHERE o.id = g.subject_id), 'reason', g.reason)
    FROM governance_acts g WHERE g.act = 'supersede' AND g.subject_table = 'evidence' AND g.result_table = 'evidence' AND g.result_id = e.id;
  RETURN QUERY SELECT 'superseded_by'::text, 'evidence'::text, e.id, (SELECT p.full_name FROM persons p WHERE p.id = g.actor_person_id), g.at, 'act'::text,
      jsonb_build_object('other_id', g.result_id, 'about', (SELECT lvrf_evidence_about(o.about_institution_id, o.about_other_party) FROM evidence o WHERE o.id = g.result_id), 'reason', g.reason)
    FROM governance_acts g WHERE g.act = 'supersede' AND g.subject_table = 'evidence' AND g.subject_id = e.id;
  SELECT * INTO a FROM lvrf_lineage_act('evidence', e.id, ARRAY['state_about']);
  IF a.actor IS NOT NULL THEN
    RETURN QUERY SELECT 'state_about'::text, 'evidence'::text, e.id, a.actor, a.at, 'act'::text,
      jsonb_build_object('about', lvrf_evidence_about(e.about_institution_id, e.about_other_party), 'reason', a.reason);
  END IF;
  IF e.citation_resolved THEN
    SELECT * INTO a FROM lvrf_lineage_act('evidence', e.id, ARRAY['open_citation']);
    IF a.actor IS NULL THEN
      -- Opened as part of an accept (H1): the accept act names this evidence.
      SELECT p.full_name AS actor, g.at, g.reason, g.act::text AS act, g.result_table, g.result_id INTO a
        FROM governance_acts g JOIN persons p ON p.id = g.actor_person_id
       WHERE e.id = ANY (g.evidence_ids) AND g.act = 'accept' ORDER BY g.at LIMIT 1;
    END IF;
    RETURN QUERY SELECT 'open_citation'::text, 'evidence'::text, e.id,
      coalesce(a.actor, (SELECT full_name FROM persons WHERE id = e.citation_resolved_by_person_id)), coalesce(a.at, e.citation_resolved_at),
      CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
      CASE WHEN a.actor IS NOT NULL THEN jsonb_build_object('source_verified', e.source_verified, 'act', a.act, 'reason', a.reason)
           ELSE jsonb_build_object('source_verified', e.source_verified, 'note', 'recorded before governance acts (25 Oct 2026)') END;
  END IF;
  IF e.attested_by_person_id IS NOT NULL THEN
    -- C3b (Brad, 27 Oct 2026): the step states what was attested, by whom, and whether they are customer-side.
    RETURN QUERY SELECT 'attested'::text, 'evidence'::text, e.id, (SELECT full_name FROM persons WHERE id = e.attested_by_person_id), e.attested_at,
      'record'::text, jsonb_build_object('kind', e.kind, 'summary', e.summary,
        'attester_roles', lvrf_customer_roles(e.attested_by_person_id, e.institution_id),
        'attester_not_customer_side', lvrf_customer_side_reason(e.attested_by_person_id, e.institution_id));
  END IF;
  RETURN QUERY SELECT 'figure_check'::text, 'figure_checks'::text, f.id, (SELECT full_name FROM persons WHERE id = f.checked_by_person_id), f.checked_at,
    'record'::text, jsonb_build_object('result', f.result, 'detail', f.detail, 'subject', f.subject_table || '.' || f.subject_field)
    FROM figure_checks f WHERE f.evidence_id = p_evidence ORDER BY f.checked_at;
END $$;

CREATE OR REPLACE FUNCTION lvrf_lineage_links(p_evidence uuid, p_outcome uuid, p_supports text)
RETURNS TABLE (kind text, row_table text, row_id uuid, actor text, at timestamptz, source text, detail jsonb)
LANGUAGE plpgsql STABLE AS $$
DECLARE
  l record;
  a record;
BEGIN
  FOR l IN
    SELECT v.*, ins.at AS linked_at, (SELECT full_name FROM persons WHERE id = ins.actor_person_id) AS linked_by
      FROM value_outcome_evidence v
      LEFT JOIN LATERAL (SELECT x.at, x.actor_person_id FROM audit_log x
                          WHERE x.table_name = 'value_outcome_evidence' AND x.operation = 'insert'
                            AND x.new_row->>'value_outcome_id' = v.value_outcome_id::text AND x.new_row->>'evidence_id' = v.evidence_id::text
                            AND x.new_row->>'supports' = v.supports ORDER BY x.at LIMIT 1) ins ON true
     WHERE v.evidence_id = p_evidence AND (p_outcome IS NULL OR v.value_outcome_id = p_outcome)
       AND (p_supports IS NULL OR v.supports = p_supports OR v.corrects_supports = p_supports)
     ORDER BY ins.at NULLS FIRST
  LOOP
    -- The correcting act is the one that withdrew this link's predecessor (the same transaction, C1-D1).
    SELECT * INTO a FROM lvrf_lineage_link_act(l.value_outcome_id, l.evidence_id,
      (SELECT pr.withdrawn_at FROM value_outcome_evidence pr
        WHERE pr.value_outcome_id = l.value_outcome_id AND pr.evidence_id = l.evidence_id AND pr.supports = l.corrects_supports AND pr.withdrawn_at IS NOT NULL),
      ARRAY['correct']);
    RETURN QUERY SELECT CASE WHEN l.corrects_supports IS NOT NULL THEN 'correct' ELSE 'link' END, 'value_outcome_evidence'::text, l.value_outcome_id,
      coalesce(CASE WHEN l.corrects_supports IS NOT NULL THEN a.actor END, l.linked_by), coalesce(CASE WHEN l.corrects_supports IS NOT NULL THEN a.at END, l.linked_at),
      CASE WHEN l.corrects_supports IS NOT NULL AND a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
      jsonb_build_object('outcome', l.value_outcome_id, 'evidence', l.evidence_id, 'supports', l.supports,
                         'corrects_supports', l.corrects_supports, 'reason', l.correction_reason, 'current', l.withdrawn_at IS NULL)
        || CASE WHEN l.corrects_supports IS NOT NULL AND a.actor IS NULL THEN jsonb_build_object('note', 'recorded before governance acts (25 Oct 2026)') ELSE '{}'::jsonb END;
    IF l.withdrawn_at IS NOT NULL THEN
      -- Its withdrawal's act: a correction's, or (C2c) a withdrawal's with no replacement.
      SELECT * INTO a FROM lvrf_lineage_link_act(l.value_outcome_id, l.evidence_id, l.withdrawn_at, ARRAY['correct', 'withdraw']);
      RETURN QUERY SELECT 'withdrawn'::text, 'value_outcome_evidence'::text, l.value_outcome_id,
        (SELECT full_name FROM persons WHERE id = l.withdrawn_by_person_id), l.withdrawn_at,
        CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
        jsonb_build_object('supports', l.supports, 'reason', l.withdrawal_reason)
          || CASE WHEN a.actor IS NULL THEN jsonb_build_object('note', 'recorded before governance acts (25 Oct 2026)') ELSE '{}'::jsonb END;
    END IF;
  END LOOP;
END $$;

-- P2 review (Brad, 25 Oct 2026): a run's seal step notes the errata recorded after it —
-- the current ones (a superseded erratum is named by its successor) — beside the seal,
-- never inside it (L37's direction: the sealed record is never changed).
CREATE OR REPLACE FUNCTION lvrf_lineage_run_errata(p_run uuid)
RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'recorded_by', p.full_name, 'recorded_at', x.recorded_at,
           'sealed', x.sealed_score, 'recomputed', x.recomputed_score, 'what_was_wrong', x.what_was_wrong,
           'kind', x.kind, 'points_not_credited', x.points_not_credited,
           'supersedes', x.supersedes_id IS NOT NULL) ORDER BY x.recorded_at, x.kind, x.id), '[]'::jsonb)
    FROM run_errata x JOIN persons p ON p.id = x.recorded_by_person_id
   WHERE x.value_run_id = p_run AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)
$$;

CREATE OR REPLACE FUNCTION lvrf_lineage_seals(p_where text, p_value text)
RETURNS TABLE (kind text, row_table text, row_id uuid, actor text, at timestamptz, source text, detail jsonb)
LANGUAGE sql STABLE AS $$
  SELECT 'seal'::text, 'value_runs'::text, r.id, (SELECT full_name FROM persons WHERE id = coalesce(r.locked_by_person_id, r.walked_by_person_id)),
         coalesce(r.locked_at, r.walked_at), 'seal'::text,
         jsonb_build_object('run_number', r.run_number, 'payload_hash', r.payload->>'payloadHash', 'locked', r.locked_at IS NOT NULL,
                            'errata', lvrf_lineage_run_errata(r.id), 'system_exercise', lvrf_system_exercise_mark('value_runs', r.id))
           || CASE WHEN p_where = 'outcome' THEN jsonb_build_object('sealed_baseline', r.payload->'baselineValue', 'sealed_actual', r.payload->'actualValue') ELSE '{}'::jsonb END
    FROM value_runs r
   WHERE r.deleted_at IS NULL
     AND ((p_where = 'fact' AND r.payload->'institutionFacts' @> jsonb_build_array(jsonb_build_object('id', p_value)))
       OR (p_where = 'entity' AND r.payload->'entity'->>'id' = p_value)
       OR (p_where = 'outcome' AND r.payload->>'valueOutcomeId' = p_value))
   ORDER BY r.run_number
$$;

CREATE OR REPLACE FUNCTION lvrf_lineage_supersession(p_table text, p_id uuid)
RETURNS TABLE (kind text, row_table text, row_id uuid, actor text, at timestamptz, source text, detail jsonb)
LANGUAGE plpgsql STABLE AS $$
DECLARE
  j jsonb;
  pred uuid;
  a record;
BEGIN
  EXECUTE format('SELECT x.id FROM public.%I x WHERE x.superseded_by_id = $1', p_table) INTO pred USING p_id;
  IF pred IS NOT NULL THEN
    EXECUTE format('SELECT to_jsonb(x) FROM public.%I x WHERE x.id = $1', p_table) INTO j USING pred;
    SELECT * INTO a FROM lvrf_lineage_act(p_table, pred, ARRAY['supersede']);
    RETURN QUERY SELECT 'supersedes'::text, p_table, pred, a.actor, a.at, CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
      jsonb_build_object('reason', j->>'supersession_reason', 'note', CASE WHEN a.actor IS NULL THEN 'recorded before governance acts (25 Oct 2026)' END);
  END IF;
  EXECUTE format('SELECT to_jsonb(x) FROM public.%I x WHERE x.id = $1', p_table) INTO j USING p_id;
  IF j->>'superseded_by_id' IS NOT NULL THEN
    SELECT * INTO a FROM lvrf_lineage_act(p_table, p_id, ARRAY['supersede']);
    RETURN QUERY SELECT 'superseded_by'::text, p_table, (j->>'superseded_by_id')::uuid, a.actor, a.at,
      CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END, jsonb_build_object('reason', j->>'supersession_reason');
  END IF;
  IF j->>'deleted_at' IS NOT NULL THEN
    SELECT * INTO a FROM lvrf_lineage_act(p_table, p_id, ARRAY['withdraw', 'retire']);
    RETURN QUERY SELECT 'withdrawn'::text, p_table, p_id, coalesce(a.actor, (SELECT full_name FROM persons WHERE id = (j->>'retired_by_person_id')::uuid)),
      coalesce(a.at, (j->>'deleted_at')::timestamptz), CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
      jsonb_build_object('reason', j->>'retirement_reason');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION lvrf_lineage_rows(p_rows jsonb, p_kind text, p_table text, p_id uuid, p_actor text, p_at timestamptz, p_source text, p_detail jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT p_rows || jsonb_build_array(jsonb_build_object('kind', p_kind, 'row_table', p_table, 'row_id', p_id, 'actor', p_actor,
                                                        'at', p_at, 'source', p_source, 'detail', p_detail))
$$;

CREATE OR REPLACE FUNCTION lvrf_lineage(p_table text, p_id uuid, p_figure text DEFAULT NULL)
RETURNS TABLE (step int, kind text, row_table text, row_id uuid, actor text, at timestamptz, source text, detail jsonb)
LANGUAGE plpgsql STABLE AS $$
DECLARE
  st jsonb := '[]'::jsonb;
  x record;
  o record;
  a record;
  rid uuid;
  ev uuid;
  j jsonb;
  k bigint;
  matched constant text := 'matched by kind, summary and source; not sealed by id';
BEGIN
  IF p_table NOT IN ('institution_facts', 'institution_entities', 'industry_measures', 'evidence', 'value_outcomes') THEN
    RAISE EXCEPTION 'LVRF: lineage is traced for facts, entities, pack measures, evidence and an outcome''s figure; not for %.', p_table
      USING ERRCODE = 'check_violation';
  END IF;
  IF p_table = 'value_outcomes' AND coalesce(p_figure, '') NOT IN ('baseline', 'actual') THEN
    RAISE EXCEPTION 'LVRF: an outcome''s lineage is of its baseline or its actual; name which.' USING ERRCODE = 'check_violation';
  END IF;

  IF p_table IN ('institution_facts', 'institution_entities', 'industry_measures') THEN
    IF p_table = 'institution_facts' THEN
      SELECT f.id, f.evidence_id, f.created_at, p.full_name AS who,
             jsonb_build_object('kind', f.kind, 'value_numeric', f.value_numeric, 'value_text', f.value_text, 'unit', f.unit, 'as_of', f.as_of) AS d
        INTO x FROM institution_facts f JOIN persons p ON p.id = f.captured_by_person_id WHERE f.id = p_id;
      SELECT r.id INTO rid FROM research_results r WHERE r.institution_fact_id = p_id;
    ELSIF p_table = 'institution_entities' THEN
      SELECT e.id, e.evidence_id, e.created_at, p.full_name AS who,
             jsonb_build_object('legal_name', e.legal_name, 'identifier_type', e.identifier_type, 'identifier', e.identifier) AS d
        INTO x FROM institution_entities e JOIN persons p ON p.id = e.captured_by_person_id WHERE e.id = p_id;
      SELECT r.id INTO rid FROM research_results r WHERE r.institution_entity_id = p_id;
    ELSE
      SELECT m.id, NULL::uuid AS evidence_id, m.created_at, NULL::text AS who,
             jsonb_build_object('name', m.name, 'unit', m.unit, 'direction', m.direction, 'citation', m.citation, 'status', m.status) AS d
        INTO x FROM industry_measures m WHERE m.id = p_id;
      SELECT r.id INTO rid FROM research_results r WHERE r.industry_measures_id = p_id;
    END IF;
    IF x.id IS NULL THEN RETURN; END IF;
    IF rid IS NOT NULL THEN
      st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_research(rid)
                              WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    ELSE
      st := lvrf_lineage_rows(st, 'origin', NULL, NULL, NULL, NULL, 'record', jsonb_build_object('note', 'recorded directly, not from a research result'));
    END IF;
    IF x.evidence_id IS NOT NULL THEN
      st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_evidence(x.evidence_id, false)
                              WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    END IF;
    st := lvrf_lineage_rows(st, CASE p_table WHEN 'institution_facts' THEN 'fact' WHEN 'institution_entities' THEN 'entity' ELSE 'measure' END,
                            p_table, x.id, x.who, x.created_at, 'record', x.d);
    st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_supersession(p_table, p_id)
                            WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    IF p_table <> 'industry_measures' THEN
      st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord)
                              FROM lvrf_lineage_seals(CASE WHEN p_table = 'institution_facts' THEN 'fact' ELSE 'entity' END, p_id::text)
                              WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    END IF;

  ELSIF p_table = 'evidence' THEN
    IF NOT EXISTS (SELECT 1 FROM evidence WHERE id = p_id) THEN RETURN; END IF;
    st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_evidence(p_id, true)
                            WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_links(p_id, NULL, NULL)
                            WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    -- Runs that sealed it, through each outcome it was linked to: matched (P2-D7).
    st := st || coalesce((
      SELECT jsonb_agg(jsonb_build_object('kind', 'seal', 'row_table', 'value_runs', 'row_id', r.id,
               'actor', (SELECT full_name FROM persons WHERE id = coalesce(r.locked_by_person_id, r.walked_by_person_id)),
               'at', coalesce(r.locked_at, r.walked_at), 'source', 'seal',
               'detail', jsonb_build_object('run_number', r.run_number, 'payload_hash', r.payload->>'payloadHash', 'locked', r.locked_at IS NOT NULL,
                                            'sealed_supports', item->>'supports',
                                            -- L42: a v3 item names its row; only an older one is matched.
                                            'matched', CASE WHEN item ? 'evidence_id' THEN NULL ELSE matched END, 'errata', lvrf_lineage_run_errata(r.id))) ORDER BY r.run_number)
        FROM evidence e
        JOIN (SELECT DISTINCT value_outcome_id FROM value_outcome_evidence WHERE evidence_id = p_id) lo ON true
        JOIN value_runs r ON r.payload->>'valueOutcomeId' = lo.value_outcome_id::text AND r.deleted_at IS NULL
        CROSS JOIN LATERAL jsonb_array_elements(r.payload->'evidence') item
       WHERE e.id = p_id AND item->>'kind' = e.kind::text AND item->>'summary' = e.summary AND item->>'provenance' = e.provenance), '[]'::jsonb);
    st := st || coalesce((
      SELECT jsonb_agg(jsonb_build_object('kind', 'erratum', 'row_table', 'run_errata', 'row_id', x2.id, 'actor', p.full_name, 'at', x2.recorded_at,
               'source', CASE WHEN ea.id IS NOT NULL THEN 'act' ELSE 'record' END,
               'detail', jsonb_build_object('run_number', r.run_number, 'sealed', x2.sealed_score, 'recomputed', x2.recomputed_score,
                 'supersedes', x2.supersedes_id, 'superseded', EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x2.id))
                 || CASE WHEN ea.id IS NULL THEN jsonb_build_object('note', 'recorded before governance acts (25 Oct 2026)') ELSE '{}'::jsonb END)
               ORDER BY r.run_number, x2.recorded_at, x2.kind, x2.id)
        FROM run_errata x2 JOIN value_runs r ON r.id = x2.value_run_id JOIN persons p ON p.id = x2.recorded_by_person_id
        LEFT JOIN governance_acts ea ON ea.subject_table = 'run_errata' AND ea.subject_id = x2.id AND ea.act = 'record_erratum'
       WHERE x2.evidence_id = p_id), '[]'::jsonb);

  ELSE -- value_outcomes, one figure
    SELECT vo.*, bm.name AS metric, bm.unit INTO o FROM value_outcomes vo JOIN business_metrics bm ON bm.id = vo.business_metric_id WHERE vo.id = p_id;
    IF o.id IS NULL THEN RETURN; END IF;
    SELECT * INTO a FROM lvrf_lineage_act('value_outcomes', p_id, ARRAY['measure']);
    st := lvrf_lineage_rows(st, p_figure, 'value_outcomes', o.id,
            CASE WHEN p_figure = 'actual' AND a.actor IS NOT NULL THEN a.actor
                 ELSE (SELECT pp.full_name FROM audit_log al JOIN persons pp ON pp.id = al.actor_person_id
                        WHERE al.table_name = 'value_outcomes' AND al.record_id = o.id::text AND al.operation = 'insert' ORDER BY al.at LIMIT 1) END,
            CASE WHEN p_figure = 'baseline' THEN o.created_at ELSE o.actual_measured_at END,
            CASE WHEN p_figure = 'actual' AND a.actor IS NOT NULL THEN 'act' ELSE 'record' END,
            jsonb_build_object('metric', o.metric, 'unit', o.unit, 'value', CASE WHEN p_figure = 'baseline' THEN o.baseline_value ELSE o.actual_value END,
                               'measured_at', CASE WHEN p_figure = 'baseline' THEN o.baseline_measured_at ELSE o.actual_measured_at END));
    -- C3b: a steward's finding that this figure has no source on record, with its act.
    st := st || coalesce((
      SELECT jsonb_agg(jsonb_build_object('kind', 'finding', 'row_table', 'figure_findings', 'row_id', f.id, 'actor', fp.full_name, 'at', f.recorded_at,
               'source', CASE WHEN fa.id IS NOT NULL THEN 'act' ELSE 'record' END,
               'detail', jsonb_build_object('finding_text', f.finding_text, 'reason', f.reason, 'value', f.value)))
        FROM figure_findings f JOIN persons fp ON fp.id = f.recorded_by_person_id
        LEFT JOIN governance_acts fa ON fa.subject_table = 'figure_findings' AND fa.subject_id = f.id AND fa.act = 'find'
       WHERE f.value_outcome_id = p_id AND f.field = CASE p_figure WHEN 'baseline' THEN 'baseline_value' ELSE 'actual_value' END), '[]'::jsonb);
    FOR ev IN SELECT v.evidence_id FROM value_outcome_evidence v JOIN evidence e ON e.id = v.evidence_id
               WHERE v.value_outcome_id = p_id AND (v.supports = p_figure OR v.corrects_supports = p_figure)
               GROUP BY v.evidence_id, e.created_at ORDER BY e.created_at, v.evidence_id LOOP
      st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_evidence(ev, true)
                              WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
      st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_links(ev, p_id, p_figure)
                              WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    END LOOP;
    IF p_figure = 'actual' AND o.verified_at IS NOT NULL THEN
      SELECT * INTO a FROM lvrf_lineage_act('value_outcomes', p_id, ARRAY['verify']);
      st := lvrf_lineage_rows(st, 'verify', 'value_outcomes', p_id,
              coalesce(a.actor, (SELECT full_name FROM persons WHERE id = o.verified_by_person_id)), coalesce(a.at, o.verified_at),
              CASE WHEN a.actor IS NOT NULL THEN 'act' ELSE 'record' END, jsonb_build_object('reason', a.reason));
    END IF;
    st := st || coalesce((SELECT jsonb_agg(to_jsonb(t) - 'ord' ORDER BY t.ord) FROM lvrf_lineage_seals('outcome', p_id::text)
                            WITH ORDINALITY AS t(kind, row_table, row_id, actor, at, source, detail, ord)), '[]'::jsonb);
    st := st || coalesce((
      SELECT jsonb_agg(jsonb_build_object('kind', 'erratum', 'row_table', 'run_errata', 'row_id', x2.id, 'actor', p.full_name, 'at', x2.recorded_at,
               'source', CASE WHEN ea.id IS NOT NULL THEN 'act' ELSE 'record' END,
               'detail', jsonb_build_object('run_number', r.run_number, 'sealed', x2.sealed_score, 'recomputed', x2.recomputed_score, 'kind', x2.kind,
                 'line', lvrf_run_erratum_line(r.id),
                 'supersedes', x2.supersedes_id, 'superseded', EXISTS (SELECT 1 FROM run_errata s2 WHERE s2.supersedes_id = x2.id))
                 || CASE WHEN ea.id IS NULL THEN jsonb_build_object('note', 'recorded before governance acts (25 Oct 2026)') ELSE '{}'::jsonb END)
               ORDER BY r.run_number, x2.recorded_at, x2.kind, x2.id)
        FROM run_errata x2 JOIN value_runs r ON r.id = x2.value_run_id JOIN persons p ON p.id = x2.recorded_by_person_id
        LEFT JOIN governance_acts ea ON ea.subject_table = 'run_errata' AND ea.subject_id = x2.id AND ea.act = 'record_erratum'
       WHERE x2.value_outcome_id = p_id), '[]'::jsonb);
  END IF;

  FOR j, k IN SELECT e.v, e.o FROM jsonb_array_elements(st) WITH ORDINALITY AS e(v, o) ORDER BY e.o LOOP
    step := k::int; kind := j->>'kind'; row_table := j->>'row_table'; row_id := (j->>'row_id')::uuid; actor := j->>'actor';
    at := (j->>'at')::timestamptz; source := j->>'source'; detail := j->'detail';
    RETURN NEXT;
  END LOOP;
END $$;

-- ------------------------------------------------------------------
-- 28. C3 (0043, 26 Oct 2026) — customer-side roles from a source; system-exercise marks; headlines
-- ------------------------------------------------------------------
-- customer_role_grants_guard (I+U), _audit (I+U), _no_delete (D), and _act_present (I+U, section 27);
-- system_exercise_marks_guard (I), _immutable (U), _audit (I+U), _no_delete (D), and _act_present (I+U).
-- Brad's guards on a role grant, in the database (26 Oct 2026): the grant names a source of that account;
-- refused for a simulated person, a person not of that account, anyone linked or titled as an analyst of
-- record or external, anyone with a vendor-side role or sign-in credentials, and the steward themself.

CREATE OR REPLACE FUNCTION lvrf_customer_role_grant_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  p record;
  steward uuid;
  inst_tenant uuid;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF TG_OP = 'UPDATE' THEN
    IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.institution_id IS DISTINCT FROM OLD.institution_id
       OR NEW.person_id IS DISTINCT FROM OLD.person_id OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.source_evidence_id IS DISTINCT FROM OLD.source_evidence_id OR NEW.reason IS DISTINCT FROM OLD.reason
       OR NEW.granted_by_person_id IS DISTINCT FROM OLD.granted_by_person_id OR NEW.granted_at IS DISTINCT FROM OLD.granted_at THEN
      RAISE EXCEPTION 'LVRF: customer_role_grants: a role grant is never edited; revoke it, and name the role again from a source.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
    END IF;
    IF OLD.revoked_at IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: customer_role_grants: this role is already revoked; a revocation is final.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
    END IF;
    IF steward IS NULL OR NEW.revoked_by_person_id IS DISTINCT FROM steward
       OR (lvrf_current_actor() IS NOT NULL AND lvrf_current_actor() IS DISTINCT FROM steward) THEN
      RAISE EXCEPTION 'LVRF: customer_role_grants: only the steward revokes a role.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
    END IF;
    RETURN NEW;
  END IF;
  -- §46 item 5: a role is not granted with a date later than today (§31's rule and margin; the grant's date is set
  -- once, at INSERT, and never edited, above).
  IF NEW.granted_at IS NOT NULL AND (NEW.granted_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: A role can''t be granted later than today.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_granted_not_future';
  END IF;
  SELECT tenant_id INTO inst_tenant FROM institutions WHERE id = NEW.institution_id;
  IF inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: the account is not one of your company''s accounts.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  IF steward IS NULL OR NEW.granted_by_person_id IS DISTINCT FROM steward
     OR (lvrf_current_actor() IS NOT NULL AND lvrf_current_actor() IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: only the steward names a customer-side role.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  SELECT * INTO p FROM persons WHERE id = NEW.person_id;
  IF NEW.person_id = steward THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: the steward does not name a customer-side role for themself.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  IF p.simulated THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: a simulated person holds no customer-side role.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  IF p.tenant_id IS NOT NULL
     OR EXISTS (SELECT 1 FROM person_credentials c WHERE c.person_id = p.id)
     OR EXISTS (SELECT 1 FROM person_roles pr WHERE pr.person_id = p.id AND pr.revoked_at IS NULL
                  AND pr.role IN ('value_engineer', 'account_executive', 'revenue_leader', 'ai_steward', 'rule76_steward', 'administrator')) THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: % is vendor-side (your company''s staff, a vendor-side role, or sign-in credentials), not the customer.', p.full_name
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  IF p.institution_id IS DISTINCT FROM NEW.institution_id THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: % is not a person of this account.', p.full_name
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  IF EXISTS (SELECT 1 FROM account_person_links l WHERE l.person_id = p.id AND l.role = 'analyst_of_record')
     OR coalesce(p.title, '') ~* '(analyst|external)' THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: % is an analyst of record or external (linked or titled so), not the customer.', p.full_name
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  -- L41-D6: the source is current, about this account, and opened by a person who says it supports what it states.
  IF NOT EXISTS (SELECT 1 FROM evidence e WHERE e.id = NEW.source_evidence_id AND e.institution_id = NEW.institution_id
                   AND NOT e.simulated AND length(btrim(e.provenance)) >= 3
                   AND e.deleted_at IS NULL AND e.superseded_by_id IS NULL
                   AND e.about_institution_id IS NOT DISTINCT FROM NEW.institution_id
                   AND e.citation_resolved AND e.source_verified) THEN
    RAISE EXCEPTION 'LVRF: customer_role_grants: a role is named from a source: current evidence about this account, not simulated, with its provenance, opened by a person who says it supports what it states.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'customer_role_grants_guard';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS customer_role_grants_guard ON customer_role_grants;
CREATE TRIGGER customer_role_grants_guard BEFORE INSERT OR UPDATE ON customer_role_grants
  FOR EACH ROW EXECUTE FUNCTION lvrf_customer_role_grant_guard();
DROP TRIGGER IF EXISTS customer_role_grants_audit ON customer_role_grants;
CREATE TRIGGER customer_role_grants_audit AFTER INSERT OR UPDATE ON customer_role_grants
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS customer_role_grants_no_delete ON customer_role_grants;
CREATE TRIGGER customer_role_grants_no_delete BEFORE DELETE ON customer_role_grants
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A role named from a source is never deleted; it is revoked, with a reason.');

CREATE OR REPLACE FUNCTION lvrf_system_exercise_mark_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  subject_tenant uuid;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF steward IS NULL OR NEW.marked_by_person_id IS DISTINCT FROM steward
     OR (lvrf_current_actor() IS NOT NULL AND lvrf_current_actor() IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: system_exercise_marks: only the steward marks an item as a system exercise.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'system_exercise_marks_guard';
  END IF;
  subject_tenant := lvrf_governed_row_tenant(NEW.subject_table, NEW.subject_id);
  IF subject_tenant IS NULL OR subject_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: system_exercise_marks: % % is not in your company''s record.', NEW.subject_table, NEW.subject_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'system_exercise_marks_guard';
  END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION lvrf_system_exercise_mark_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'LVRF: system-exercise mark % is final. It records that an item was entered to exercise the system; it is never edited.', OLD.id
    USING ERRCODE = 'check_violation';
END $$;

DROP TRIGGER IF EXISTS system_exercise_marks_guard ON system_exercise_marks;
CREATE TRIGGER system_exercise_marks_guard BEFORE INSERT ON system_exercise_marks
  FOR EACH ROW EXECUTE FUNCTION lvrf_system_exercise_mark_guard();
DROP TRIGGER IF EXISTS system_exercise_marks_immutable ON system_exercise_marks;
CREATE TRIGGER system_exercise_marks_immutable BEFORE UPDATE ON system_exercise_marks
  FOR EACH ROW EXECUTE FUNCTION lvrf_system_exercise_mark_is_final();
DROP TRIGGER IF EXISTS system_exercise_marks_audit ON system_exercise_marks;
CREATE TRIGGER system_exercise_marks_audit AFTER INSERT OR UPDATE ON system_exercise_marks
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS system_exercise_marks_no_delete ON system_exercise_marks;
CREATE TRIGGER system_exercise_marks_no_delete BEFORE DELETE ON system_exercise_marks
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A system-exercise mark is never deleted: the item stays on the record, marked.');

-- ------------------------------------------------------------------
-- 29. C3b (0044, 27 Oct 2026) — figure findings: a figure with no source on record (LVRF_PLAN §15;
--     Brad's rulings and conditions; C3b-D3, D4). Placed before section 14 so the manifest includes it.
-- ------------------------------------------------------------------
--   lvrf_run_outcome_at_sealing(run): the outcome a run sealed — from its seal, or for a run that sealed
--     none, the engagement's one outcome current at the run's created_at (created at or before it, not yet
--     superseded by a successor created at or before it). Exact, or NULL: never a guess (condition 1).
--   lvrf_figure_finding_blockers(institution): which of the three facts a finding's text states is false.
--   figure_findings_guard (I), _immutable (U), _audit (I+U), _no_delete (D), and _act_present (I+U, section 27).
CREATE OR REPLACE FUNCTION lvrf_run_outcome_at_sealing(p_run uuid) RETURNS uuid
LANGUAGE plpgsql STABLE AS $$
DECLARE
  r record;
  found_ids uuid[];
BEGIN
  SELECT id, engagement_id, created_at, payload->>'valueOutcomeId' AS sealed INTO r FROM value_runs WHERE id = p_run;
  IF r.id IS NULL THEN RETURN NULL; END IF;
  IF r.sealed IS NOT NULL THEN RETURN r.sealed::uuid; END IF;
  SELECT array_agg(vo.id) INTO found_ids FROM value_outcomes vo
   WHERE vo.engagement_id = r.engagement_id AND vo.created_at <= r.created_at
     AND NOT EXISTS (SELECT 1 FROM value_outcomes s WHERE s.id = vo.superseded_by_id AND s.created_at <= r.created_at)
     AND (vo.deleted_at IS NULL OR vo.deleted_at > r.created_at);
  RETURN CASE WHEN coalesce(array_length(found_ids, 1), 0) = 1 THEN found_ids[1] ELSE NULL END;
END $$;

CREATE OR REPLACE FUNCTION lvrf_figure_finding_blockers(p_institution uuid) RETURNS text[]
LANGUAGE sql STABLE AS $$
  SELECT array_remove(ARRAY[
    CASE WHEN EXISTS (SELECT 1 FROM persons p WHERE p.institution_id = p_institution AND p.deleted_at IS NULL AND lvrf_customer_side(p.id, p_institution))
         THEN 'a person of this account is customer-side' END,
    CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.institution_id = p_institution AND e.deleted_at IS NULL
                        AND (e.citation_resolved OR (e.attested_by_person_id IS NOT NULL AND lvrf_customer_side(e.attested_by_person_id, p_institution))))
         THEN 'evidence of this account has an opened citation or a customer-side attester' END,
    CASE WHEN EXISTS (SELECT 1 FROM institution_facts f WHERE f.institution_id = p_institution)
           OR EXISTS (SELECT 1 FROM research_results rr WHERE rr.institution_id = p_institution AND rr.review_state = 'accepted')
         THEN 'a research result or fact about this account was accepted' END], NULL)
$$;

CREATE OR REPLACE FUNCTION lvrf_figure_finding_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  vo record;
  blockers text[];
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF steward IS NULL OR NEW.recorded_by_person_id IS DISTINCT FROM steward
     OR (lvrf_current_actor() IS NOT NULL AND lvrf_current_actor() IS DISTINCT FROM steward) THEN
    RAISE EXCEPTION 'LVRF: figure_findings: only the steward records a finding.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_findings_guard';
  END IF;
  SELECT o.id, o.institution_id, i.tenant_id, o.baseline_value, o.actual_value, o.claimed_currency_impact INTO vo
    FROM value_outcomes o JOIN institutions i ON i.id = o.institution_id WHERE o.id = NEW.value_outcome_id;
  IF vo.id IS NULL OR vo.tenant_id IS DISTINCT FROM NEW.tenant_id OR vo.institution_id IS DISTINCT FROM NEW.institution_id THEN
    RAISE EXCEPTION 'LVRF: figure_findings: outcome % is not of this account.', NEW.value_outcome_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_findings_guard';
  END IF;
  IF (CASE NEW.field WHEN 'baseline_value' THEN vo.baseline_value WHEN 'actual_value' THEN vo.actual_value ELSE vo.claimed_currency_impact END)
       IS DISTINCT FROM NEW.value THEN
    RAISE EXCEPTION 'LVRF: figure_findings: the finding names the figure as it stands; the outcome''s % is not %.', NEW.field, NEW.value
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_findings_guard';
  END IF;
  blockers := lvrf_figure_finding_blockers(NEW.institution_id);
  IF coalesce(array_length(blockers, 1), 0) > 0 THEN
    RAISE EXCEPTION 'LVRF: figure_findings: the record holds something from this account (%), so "no source on record" cannot be stated.', array_to_string(blockers, '; ')
      USING ERRCODE = 'check_violation', CONSTRAINT = 'figure_findings_guard';
  END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION lvrf_figure_finding_is_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'LVRF: figure finding % is final. It records that a figure has no source on record; it is never edited.', OLD.id
    USING ERRCODE = 'check_violation';
END $$;

DROP TRIGGER IF EXISTS figure_findings_guard ON figure_findings;
CREATE TRIGGER figure_findings_guard BEFORE INSERT ON figure_findings
  FOR EACH ROW EXECUTE FUNCTION lvrf_figure_finding_guard();
DROP TRIGGER IF EXISTS figure_findings_immutable ON figure_findings;
CREATE TRIGGER figure_findings_immutable BEFORE UPDATE ON figure_findings
  FOR EACH ROW EXECUTE FUNCTION lvrf_figure_finding_is_final();
DROP TRIGGER IF EXISTS figure_findings_audit ON figure_findings;
CREATE TRIGGER figure_findings_audit AFTER INSERT OR UPDATE ON figure_findings
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS figure_findings_no_delete ON figure_findings;
CREATE TRIGGER figure_findings_no_delete BEFORE DELETE ON figure_findings
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A finding is never deleted: the figure stays on the record, with it.');

-- ------------------------------------------------------------------
-- 30. L41 + L42 + L47 (0045, 1 Nov 2026) — evidence the score reads is final (LVRF_PLAN §13; Brad's
--     D1–D8 and four conditions). Placed before section 14 so the manifest includes it.
-- ------------------------------------------------------------------
--   evidence_final (I+U): an allowlist. Every column is final after insert but the few below, so a column
--     added later is final by default. An insert is never verified: only an opening verifies.
--     source_verified moves in an opening, or (true to false, steward) on a row with no opening recorded.
--     A simulated row has no source, so it is never opened (Brad, 1 Nov 2026: in the database, not the route alone).
--     What a row is about is set once, by the steward. A superseded row names no current role grant.
--   value_outcome_evidence_about_guard (I): baseline or actual support is evidence about the outcome's own
--     institution. Unset, another institution and another company are all refused. Impact basis stays open.
--   evidence_verified_opened: a CHECK added here, not in 0045, because a NOT VALID CHECK binds every update
--     of an old row, and the batch must write about on the 4 rows verified with no opening. evidence_final
--     holds the rule until then. This section adds it, and validates evidence_about_stated, on the re-run
--     once no row breaks them (condition 4), and at once on a database with none.
CREATE OR REPLACE FUNCTION lvrf_evidence_final() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  free CONSTANT text[] := ARRAY['updated_at', 'status', 'version', 'deleted_at', 'superseded_by_id',
    'source_verified', 'citation_resolved', 'citation_resolved_by_person_id', 'citation_resolved_at',
    'about_institution_id', 'about_other_party', 'attester_document',
    'evidence_form', 'quote_text', 'locator', 'how_read'];
  opening boolean;
  steward uuid;
  own boolean;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.source_verified THEN
      RAISE EXCEPTION 'LVRF: evidence is recorded unverified. A person verifies it by opening the source, and that act is recorded.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_verified_by_opening';
    END IF;
    IF NEW.attester_document IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: the attester''s document is named when the attestation is opened, not when it is recorded.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_verified_by_opening';
    END IF;
    -- S7a (LVRF_PLAN §33 D2, Brad 25 Nov 2026): what kind of figure a published source gives. Required on a vendor
    -- publication about another account; optional on a public filing; refused on every other kind and on your own
    -- company's account. Rows recorded before the field keep their null.
    own := coalesce((SELECT i.is_tenant_self FROM institutions i WHERE i.id = NEW.institution_id), false);
    IF NEW.published_figure_class IS NULL AND NEW.kind = 'vendor_publication' AND NOT own THEN
      RAISE EXCEPTION 'LVRF: evidence: A vendor publication about another account says what kind of figure it gives.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_published_figure_class_required';
    END IF;
    IF NEW.published_figure_class IS NOT NULL AND (NEW.kind NOT IN ('vendor_publication', 'public_filing') OR own) THEN
      RAISE EXCEPTION 'LVRF: evidence: Only a vendor publication or a public filing about another account says what kind of figure it gives.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_published_figure_class_required';
    END IF;
    RETURN NEW;
  END IF;
  -- S7a (§33 D3): fixed at recording, said in its own words before the general rule below.
  IF NEW.published_figure_class IS DISTINCT FROM OLD.published_figure_class THEN
    RAISE EXCEPTION 'LVRF: evidence %: What kind of figure a source gives is fixed when it is recorded; correct it by supersession.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_published_figure_class_fixed';
  END IF;
  IF (to_jsonb(NEW) - free) IS DISTINCT FROM (to_jsonb(OLD) - free) THEN
    RAISE EXCEPTION 'LVRF: evidence %: what it records is final. Correct it by supersession: a new row, under a person''s act.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_final';
  END IF;
  opening := NOT OLD.citation_resolved AND NEW.citation_resolved;
  SELECT t.steward_person_id INTO steward FROM institutions i JOIN tenants t ON t.id = i.tenant_id WHERE i.id = OLD.institution_id;
  IF NEW.about_institution_id IS DISTINCT FROM OLD.about_institution_id OR NEW.about_other_party IS DISTINCT FROM OLD.about_other_party THEN
    IF OLD.about_institution_id IS NOT NULL OR OLD.about_other_party IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: evidence %: what it is about is stated once. Correct it by supersession.', OLD.id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_about_final';
    END IF;
    IF steward IS NULL OR lvrf_current_actor() IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: evidence %: only the steward states what a row from before this field is about.', OLD.id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_about_final';
    END IF;
  END IF;
  IF NEW.source_verified IS DISTINCT FROM OLD.source_verified AND NOT opening THEN
    IF NOT (OLD.source_verified AND NOT OLD.citation_resolved AND NOT NEW.source_verified) THEN
      RAISE EXCEPTION 'LVRF: evidence %: only a person opening the source verifies it, once.', OLD.id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_verified_by_opening';
    END IF;
    IF steward IS NULL OR lvrf_current_actor() IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: evidence %: only the steward withdraws a verification.', OLD.id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_verified_by_opening';
    END IF;
  END IF;
  IF opening AND NEW.simulated THEN
    RAISE EXCEPTION 'LVRF: evidence %: it is simulated, so there is no source to open.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_verified_by_opening';
  END IF;
  IF opening AND NEW.source_verified AND lvrf_evidence_under_finding(NEW.id) THEN
    RAISE EXCEPTION 'LVRF: evidence %: its figure has no source on record, so this evidence cannot be verified.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_verified_by_opening';
  END IF;
  IF NEW.attester_document IS DISTINCT FROM OLD.attester_document AND NOT opening THEN
    RAISE EXCEPTION 'LVRF: evidence %: the attester''s document is named in the opening, once.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_final';
  END IF;
  IF OLD.superseded_by_id IS NULL AND NEW.superseded_by_id IS NOT NULL AND EXISTS
     (SELECT 1 FROM customer_role_grants g WHERE g.source_evidence_id = OLD.id AND g.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'LVRF: evidence %: a current customer-side role is named from it. Revoke the role first.', OLD.id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_source_of_role';
  END IF;
  -- L52 (Brad, 1 Nov 2026): a mark carries to the successor, and a superseded row supports no live outcome.
  IF OLD.superseded_by_id IS NULL AND NEW.superseded_by_id IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM system_exercise_marks m WHERE m.subject_table = 'evidence' AND m.subject_id = OLD.id)
       AND NOT EXISTS (SELECT 1 FROM system_exercise_marks m WHERE m.subject_table = 'evidence' AND m.subject_id = NEW.superseded_by_id) THEN
      RAISE EXCEPTION 'LVRF: evidence %: it is marked a system exercise, and the mark carries to the row that supersedes it.', OLD.id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_mark_carries';
    END IF;
    IF EXISTS (SELECT 1 FROM value_outcome_evidence l JOIN value_outcomes vo ON vo.id = l.value_outcome_id JOIN engagements g ON g.id = vo.engagement_id
                WHERE l.evidence_id = OLD.id AND l.withdrawn_at IS NULL AND g.deleted_at IS NULL AND g.superseded_by_id IS NULL) THEN
      RAISE EXCEPTION 'LVRF: evidence %: it supports a live outcome, so the link moves to the row that supersedes it.', OLD.id
        USING ERRCODE = 'check_violation', CONSTRAINT = 'evidence_link_moves';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS evidence_final ON evidence;
CREATE TRIGGER evidence_final
  BEFORE INSERT OR UPDATE ON evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_evidence_final();

CREATE OR REPLACE FUNCTION lvrf_outcome_evidence_about_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  own uuid;
  about uuid;
  other text;
BEGIN
  IF NEW.supports IS DISTINCT FROM 'baseline' AND NEW.supports IS DISTINCT FROM 'actual' THEN RETURN NEW; END IF;
  SELECT institution_id INTO own FROM value_outcomes WHERE id = NEW.value_outcome_id;
  SELECT about_institution_id, about_other_party INTO about, other FROM evidence WHERE id = NEW.evidence_id;
  IF about IS NULL OR about IS DISTINCT FROM own THEN
    RAISE EXCEPTION 'LVRF: evidence about %, not about this account, may not support its %: it may support the impact basis only.',
      coalesce(lvrf_evidence_about(about, other), 'nothing yet stated'), NEW.supports
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcome_evidence_about_guard';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_outcome_evidence_about_guard ON value_outcome_evidence;
CREATE TRIGGER value_outcome_evidence_about_guard
  BEFORE INSERT ON value_outcome_evidence
  FOR EACH ROW EXECUTE FUNCTION lvrf_outcome_evidence_about_guard();

-- Condition 4: both are decided by the rows, so a re-run after Brad's acts completes them, and changes nothing
-- before.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'evidence_verified_opened' AND conrelid = 'evidence'::regclass)
     AND NOT EXISTS (SELECT 1 FROM evidence WHERE source_verified AND NOT citation_resolved) THEN
    ALTER TABLE evidence ADD CONSTRAINT evidence_verified_opened CHECK (NOT source_verified OR citation_resolved);
  END IF;
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'evidence_about_stated' AND conrelid = 'evidence'::regclass AND NOT convalidated)
     AND NOT EXISTS (SELECT 1 FROM evidence WHERE about_institution_id IS NULL AND about_other_party IS NULL) THEN
    ALTER TABLE evidence VALIDATE CONSTRAINT evidence_about_stated;
  END IF;
END $$;

-- 31. B1 (0046, 1 Nov 2026) — a steward adds an industry (LVRF_3.0_CRITICAL_PATH item 1).
-- ------------------------------------------------------------------
--   industries_steward_only (I): only the tenant's steward adds one. An industry is still reference data: a name
--     and a slug, no lifecycle (section 11). Its act is held by section 27's act-present trigger.
CREATE OR REPLACE FUNCTION lvrf_industry_steward_only() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF steward IS NULL OR lvrf_current_actor() IS DISTINCT FROM steward THEN
    RAISE EXCEPTION 'LVRF: industries: only the steward adds an industry.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'industries_steward_only';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS industries_steward_only ON industries;
CREATE TRIGGER industries_steward_only
  BEFORE INSERT ON industries
  FOR EACH ROW EXECUTE FUNCTION lvrf_industry_steward_only();

-- 34. B4 (LVRF_PLAN §14, approved by Brad 5 Nov 2026; design §3.2, ruling 2, D1-D4) — commit, measure, withdraw.
-- ------------------------------------------------------------------
--   value_outcomes_spine_guard (U):
--     a commit states the attribution method and the measure class; both are fixed while the commitment stands (D1:
--     a commitment made before B4 keeps none, and is refused a measurement until it is withdrawn and made again);
--     a measurement needs the method, and a current actual-evidence link whose basis is system of record, client-stated
--     or published, and not simulated (D2);
--     a measurement or a commitment is taken back only with its outcome_withdrawals row, written in the same transaction
--     (D3); a verified measurement is never withdrawn; a commitment is withdrawn only once nothing is measured.
--   outcome_withdrawals: the steward's, insert-only; _audit, _no_delete, _guard, _act_present.
--
--   §26 (the promised measurement date; Brad's rulings, 23 Nov 2026, D1-D5), in the same two functions, no new object:
--     a new commit states promised_measured_at (D1), a UTC date after the commit's UTC date and no more than three years
--     after it (D3); it is fixed while the commitment stands, so a commitment made before §26 keeps none (D2); an outcome
--     with no commitment holds none, and a withdrawn commitment takes its date with it; the commitment's withdrawal
--     records the date it takes back (D5).
--
-- CONSEQUENCE: 204 -> 209 (value_outcomes_spine_guard; outcome_withdrawals audit, no_delete, guard, act_present). §26
-- replaces both functions' bodies only: no trigger, no object, the count and the TOC unchanged.

CREATE OR REPLACE FUNCTION lvrf_outcome_spine_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  admitted boolean;
BEGIN
  -- A new commit states both.
  IF OLD.committed_at IS NULL AND NEW.committed_at IS NOT NULL
     AND (NEW.attribution_method IS NULL OR NEW.measure_class IS NULL) THEN
    RAISE EXCEPTION 'LVRF: value_outcomes: a commitment states its attribution method and its measure class.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_commit_states_method';
  END IF;
  -- Fixed while the commitment stands.
  IF OLD.committed_at IS NOT NULL AND NEW.committed_at IS NOT NULL
     AND (NEW.attribution_method IS DISTINCT FROM OLD.attribution_method OR NEW.measure_class IS DISTINCT FROM OLD.measure_class) THEN
    RAISE EXCEPTION 'LVRF: value_outcomes: the attribution method and the measure class are fixed at commit; withdraw the commitment to change them.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_method_fixed';
  END IF;
  -- §26 D1, D3: a new commit states its promised measurement date, a UTC date after the commit's and within three years.
  IF OLD.committed_at IS NULL AND NEW.committed_at IS NOT NULL THEN
    IF NEW.promised_measured_at IS NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: a commitment states the date its outcome will be measured by.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_commit_states_promised_date';
    END IF;
    IF (NEW.promised_measured_at AT TIME ZONE 'UTC')::date <= (NEW.committed_at AT TIME ZONE 'UTC')::date
       OR (NEW.promised_measured_at AT TIME ZONE 'UTC')::date > ((NEW.committed_at AT TIME ZONE 'UTC')::date + interval '3 years')::date THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: the promised measurement date is after the commit date and no more than three years after it.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_promised_date_window';
    END IF;
  END IF;
  -- §26 D2: fixed while the commitment stands (so a commitment made before §26 keeps none).
  IF OLD.committed_at IS NOT NULL AND NEW.committed_at IS NOT NULL
     AND NEW.promised_measured_at IS DISTINCT FROM OLD.promised_measured_at THEN
    RAISE EXCEPTION 'LVRF: value_outcomes: the promised measurement date is fixed at commit; withdraw the commitment to change it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_promised_date_fixed';
  END IF;
  -- §26: an outcome with no commitment holds no promised date; a withdrawn commitment takes its date with it.
  IF NEW.committed_at IS NULL AND NEW.promised_measured_at IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: value_outcomes: a promised measurement date belongs to a commitment; there is none on this outcome.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_promised_date_needs_commit';
  END IF;
  -- A measurement needs the method and admitted evidence.
  IF OLD.actual_value IS NULL AND NEW.actual_value IS NOT NULL THEN
    IF NEW.attribution_method IS NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: no attribution method was stated at commit, so nothing can be measured; withdraw the commitment and commit again, stating the method.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_measure_needs_method';
    END IF;
    SELECT EXISTS (SELECT 1 FROM value_outcome_evidence voe JOIN evidence e ON e.id = voe.evidence_id
                    WHERE voe.value_outcome_id = NEW.id AND voe.supports = 'actual' AND voe.withdrawn_at IS NULL
                      AND e.superseded_by_id IS NULL AND e.deleted_at IS NULL AND NOT e.simulated
                      AND lvrf_evidence_basis(e) IN ('system_of_record', 'client_stated', 'published'))
      INTO admitted;
    IF NOT admitted THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: a measured actual rests on current evidence from a system of record, stated by the client, or published, and not simulated.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_measure_admitted_evidence';
    END IF;
  END IF;
  -- Taking a measurement back.
  IF OLD.actual_value IS NOT NULL AND NEW.actual_value IS NULL THEN
    IF OLD.verified_at IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: a verified measurement is never withdrawn.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_withdrawal_recorded';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM outcome_withdrawals w WHERE w.value_outcome_id = NEW.id AND w.kind = 'measurement' AND w.withdrawn_at = now()) THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: a measurement is withdrawn only with its record of what is withdrawn (outcome_withdrawals).'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_withdrawal_recorded';
    END IF;
  END IF;
  -- Taking a commitment back.
  IF OLD.committed_at IS NOT NULL AND NEW.committed_at IS NULL THEN
    IF NEW.actual_value IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: withdraw the measurement first; a commitment is withdrawn only once nothing is measured.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_withdrawal_recorded';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM outcome_withdrawals w WHERE w.value_outcome_id = NEW.id AND w.kind = 'commitment' AND w.withdrawn_at = now()) THEN
      RAISE EXCEPTION 'LVRF: value_outcomes: a commitment is withdrawn only with its record of what is withdrawn (outcome_withdrawals).'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'value_outcomes_withdrawal_recorded';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_outcomes_spine_guard ON value_outcomes;
CREATE TRIGGER value_outcomes_spine_guard BEFORE UPDATE ON value_outcomes FOR EACH ROW EXECUTE FUNCTION lvrf_outcome_spine_guard();

CREATE OR REPLACE FUNCTION lvrf_outcome_withdrawal_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  o record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'LVRF: outcome_withdrawals: a withdrawal is on the record and is never edited.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'outcome_withdrawals_guard';
  END IF;
  SELECT vo.*, i.tenant_id AS inst_tenant INTO o FROM value_outcomes vo JOIN institutions i ON i.id = vo.institution_id WHERE vo.id = NEW.value_outcome_id;
  IF o.inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: outcome_withdrawals: outcome % is not one of your company''s outcomes.', NEW.value_outcome_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'outcome_withdrawals_guard';
  END IF;
  IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.withdrawn_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: outcome_withdrawals: only the steward withdraws a measurement or a commitment, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'outcome_withdrawals_steward_only';
  END IF;
  -- What is withdrawn is what the outcome holds now, kept exactly.
  IF NEW.kind = 'measurement' AND (o.actual_value IS NULL
     OR (NEW.withdrawn_values->>'actual_value')::numeric IS DISTINCT FROM o.actual_value) THEN
    RAISE EXCEPTION 'LVRF: outcome_withdrawals: there is no measurement to withdraw, or the values recorded are not the outcome''s.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'outcome_withdrawals_values_kept';
  END IF;
  -- §26 D5: the commitment's withdrawal records the promised date it takes back, as its UTC date (null before §26).
  IF NEW.kind = 'commitment' AND (o.committed_at IS NULL
     OR (NEW.withdrawn_values->>'target_value')::numeric IS DISTINCT FROM o.target_value
     OR NOT (NEW.withdrawn_values ? 'promised_measured_on')
     OR (NEW.withdrawn_values->>'promised_measured_on') IS DISTINCT FROM to_char(o.promised_measured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) THEN
    RAISE EXCEPTION 'LVRF: outcome_withdrawals: there is no commitment to withdraw, or the values recorded are not the outcome''s.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'outcome_withdrawals_values_kept';
  END IF;
  NEW.withdrawn_at := now();
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS outcome_withdrawals_audit ON outcome_withdrawals;
CREATE TRIGGER outcome_withdrawals_audit AFTER INSERT OR UPDATE ON outcome_withdrawals FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS outcome_withdrawals_no_delete ON outcome_withdrawals;
CREATE TRIGGER outcome_withdrawals_no_delete BEFORE DELETE ON outcome_withdrawals FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(
  'A withdrawal is on the record and is never deleted.');
DROP TRIGGER IF EXISTS outcome_withdrawals_guard ON outcome_withdrawals;
CREATE TRIGGER outcome_withdrawals_guard BEFORE INSERT OR UPDATE ON outcome_withdrawals FOR EACH ROW EXECUTE FUNCTION lvrf_outcome_withdrawal_guard();

-- 33. B3 (P6; LVRF_PLAN §19, approved by Brad 5 Nov 2026) — the value case's governed inputs.
-- ------------------------------------------------------------------
--   policy_values, lens_policies: the steward's, insert-only, one line of versions per key or persona (0048's
--     one_root index and unique supersedes_id); N (pack_ratification_institutions) never lowered.
--   monetization_rates: insert-only; the account's metric, in the metric's unit; evidence recorded on and about
--     this account; recorded by current staff. Its basis and attester are read by lvrf_cost_of_delay, not here.
--   roadmap_milestones: insert-only; a successor is the same engagement's milestone and says why.
--   record_documents: a print request and a share are never edited; a print request is internal and names its run's
--     hash; a share is the steward's, of a locked run, and only while both banners print (lvrf_run_banners).
--   lvrf_cost_of_delay_amount(), lvrf_cost_of_delay(): the figure, or every reason it is refused (design §5.4).
--   lvrf_case_chain() gains cost_of_delay, roadmap and solutioning (payloadVersion 5); the lock guard compares only
--     the keys a run sealed, so a v4 run locks exactly as before.
-- Each table: _audit, _no_delete, _guard; _act_present comes from P2's loop (lvrf_require_act), where these tables are added.
--
-- CONSEQUENCE: 186 -> 204 (four tables × 4, and record_documents _guard and _act_present); section 34 takes it to 209.

CREATE OR REPLACE FUNCTION lvrf_is_steward(p_tenant uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce((SELECT steward_person_id FROM tenants WHERE id = p_tenant) = lvrf_current_actor(), false)
$$;

CREATE OR REPLACE FUNCTION lvrf_is_current_staff(p_person uuid, p_tenant uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce((SELECT p.tenant_id = p_tenant AND NOT p.simulated AND p.deleted_at IS NULL AND p.superseded_by_id IS NULL
                     FROM persons p WHERE p.id = p_person), false)
$$;

-- The D2 bases, strongest first, for "the weaker of its inputs" (design §3.1, §5.4).
CREATE OR REPLACE FUNCTION lvrf_basis_rank(p_basis text) RETURNS integer
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p_basis WHEN 'system_of_record' THEN 5 WHEN 'published' THEN 4 WHEN 'client_stated' THEN 3
                      WHEN 'inferred' THEN 2 WHEN 'assumed' THEN 1 ELSE 0 END
$$;

CREATE OR REPLACE FUNCTION lvrf_policy_value_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  prev record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'LVRF: policy_values: a policy value is a version on the record and is never edited; set a new one that supersedes it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'policy_values_guard';
  END IF;
  IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.set_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: policy_values: only the steward sets a policy value, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'policy_values_steward_only';
  END IF;
  IF NEW.supersedes_id IS NOT NULL THEN
    SELECT tenant_id, key, value INTO prev FROM policy_values WHERE id = NEW.supersedes_id;
    IF prev.tenant_id IS DISTINCT FROM NEW.tenant_id OR prev.key IS DISTINCT FROM NEW.key THEN
      RAISE EXCEPTION 'LVRF: policy_values: a new value supersedes a value of the same key in your company''s record.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'policy_values_guard';
    END IF;
    IF NEW.key = 'pack_ratification_institutions' AND NEW.value < prev.value THEN
      RAISE EXCEPTION 'LVRF: policy_values: the pack ratification threshold is never lowered (% to %; Brad, 4 Nov 2026).', trim_scale(prev.value), trim_scale(NEW.value)
        USING ERRCODE = 'check_violation', CONSTRAINT = 'policy_values_never_lowered';
    END IF;
  END IF;
  NEW.set_at := now();
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION lvrf_lens_policy_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  prev record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'LVRF: lens_policies: a lens policy is a version on the record and is never edited; ratify a new one that supersedes it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'lens_policies_guard';
  END IF;
  IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.ratified_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: lens_policies: only the steward ratifies a lens policy, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'lens_policies_steward_only';
  END IF;
  IF NEW.supersedes_id IS NOT NULL THEN
    SELECT tenant_id, persona INTO prev FROM lens_policies WHERE id = NEW.supersedes_id;
    IF prev.tenant_id IS DISTINCT FROM NEW.tenant_id OR prev.persona IS DISTINCT FROM NEW.persona THEN
      RAISE EXCEPTION 'LVRF: lens_policies: a new version supersedes a policy of the same persona in your company''s record.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'lens_policies_guard';
    END IF;
  END IF;
  NEW.ratified_at := now();
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION lvrf_monetization_rate_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  inst_tenant uuid;
  m record;
  e record;
  prev record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'LVRF: monetization_rates: a rate is on the record and is never edited; record a correction that supersedes it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_guard';
  END IF;
  SELECT tenant_id INTO inst_tenant FROM institutions WHERE id = NEW.institution_id;
  IF inst_tenant IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: monetization_rates: the account % is not one of your company''s accounts.', NEW.institution_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_guard';
  END IF;
  SELECT institution_id, unit, deleted_at, superseded_by_id INTO m FROM business_metrics WHERE id = NEW.business_metric_id;
  IF m.institution_id IS DISTINCT FROM NEW.institution_id OR m.deleted_at IS NOT NULL OR m.superseded_by_id IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: monetization_rates: the metric % is not a current metric of this account.', NEW.business_metric_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_guard';
  END IF;
  IF NEW.per_unit IS DISTINCT FROM m.unit THEN
    RAISE EXCEPTION 'LVRF: monetization_rates: the rate is per "%", the metric is measured in "%"; a rate is stated in the metric''s own unit.', NEW.per_unit, m.unit
      USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_unit_matches';
  END IF;
  SELECT institution_id, about_institution_id, deleted_at, superseded_by_id INTO e FROM evidence WHERE id = NEW.evidence_id;
  IF e.institution_id IS DISTINCT FROM NEW.institution_id OR e.about_institution_id IS DISTINCT FROM NEW.institution_id
     OR e.deleted_at IS NOT NULL OR e.superseded_by_id IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: monetization_rates: a rate rests on current evidence recorded on and about this account.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_evidence_about_account';
  END IF;
  IF NOT lvrf_is_current_staff(NEW.recorded_by_person_id, NEW.tenant_id) OR NEW.recorded_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: monetization_rates: a rate is recorded by a current, real member of your company''s staff, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_guard';
  END IF;
  IF NEW.supersedes_id IS NOT NULL THEN
    SELECT institution_id, business_metric_id INTO prev FROM monetization_rates WHERE id = NEW.supersedes_id;
    IF prev.institution_id IS DISTINCT FROM NEW.institution_id OR prev.business_metric_id IS DISTINCT FROM NEW.business_metric_id THEN
      RAISE EXCEPTION 'LVRF: monetization_rates: a correction supersedes a rate of the same account and metric.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'monetization_rates_guard';
    END IF;
  END IF;
  NEW.recorded_at := now();
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION lvrf_roadmap_milestone_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  eng record;
  prev record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'LVRF: roadmap_milestones: a milestone is on the record and is never edited; a new date, status or owner supersedes it, with a reason.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'roadmap_milestones_guard';
  END IF;
  SELECT tenant_id, institution_id INTO eng FROM engagements WHERE id = NEW.engagement_id;
  IF eng.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: roadmap_milestones: the engagement % is not one of your company''s engagements.', NEW.engagement_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'roadmap_milestones_guard';
  END IF;
  IF NEW.value_outcome_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM value_outcomes WHERE id = NEW.value_outcome_id AND engagement_id = NEW.engagement_id) THEN
    RAISE EXCEPTION 'LVRF: roadmap_milestones: outcome % is not of this engagement.', NEW.value_outcome_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'roadmap_milestones_guard';
  END IF;
  IF NEW.done_evidence_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM evidence WHERE id = NEW.done_evidence_id AND institution_id = eng.institution_id AND deleted_at IS NULL AND superseded_by_id IS NULL) THEN
    RAISE EXCEPTION 'LVRF: roadmap_milestones: a milestone is shown done by current evidence on this account.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'roadmap_milestones_guard';
  END IF;
  IF NOT lvrf_is_current_staff(NEW.planned_by_person_id, NEW.tenant_id) OR NEW.planned_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: roadmap_milestones: a milestone is planned by a current, real member of your company''s staff, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'roadmap_milestones_guard';
  END IF;
  IF NEW.supersedes_id IS NOT NULL THEN
    SELECT engagement_id INTO prev FROM roadmap_milestones WHERE id = NEW.supersedes_id;
    IF prev.engagement_id IS DISTINCT FROM NEW.engagement_id THEN
      RAISE EXCEPTION 'LVRF: roadmap_milestones: a change supersedes a milestone of the same engagement.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'roadmap_milestones_guard';
    END IF;
  END IF;
  NEW.planned_at := now();
  RETURN NEW;
END $$;

-- The two banners of a run, from its sealed payload only (rule 6; §5 "Outside-in says so"; B4 ruling, Brad 5 Nov 2026):
-- OUTSIDE-IN unless a figure the case prints rests on customer-side evidence (system of record or client-stated): the
-- baseline, the target, the actual, or a computed cost of delay's rate. A sealed customer-side item the case does not
-- print is named in not_shown, with why. UNVERIFIED unless the sealed realization is verified. D-M21's share gate reads
-- these, so it follows the printed banners.
CREATE OR REPLACE FUNCTION lvrf_run_banners(p_run uuid) RETURNS jsonb
LANGUAGE sql STABLE AS $$
  WITH r AS (SELECT payload FROM value_runs WHERE id = p_run),
  cod AS (SELECT r.payload->'case'->'cost_of_delay' AS c FROM r),
  ev AS (
    SELECT x->>'summary' AS summary, x->>'supports' AS supports, x->>'basis' AS basis, x->>'evidence_id' AS evidence_id
      FROM r, jsonb_array_elements(coalesce(r.payload->'evidence', '[]'::jsonb)) x),
  printed AS (
    SELECT 1 FROM ev WHERE ev.basis IN ('system_of_record', 'client_stated') AND ev.supports IN ('baseline', 'actual', 'target_commitment')
    UNION ALL
    SELECT 1 FROM cod WHERE cod.c->>'status' = 'computed' AND cod.c->'inputs'->'rate'->>'basis' IN ('system_of_record', 'client_stated')),
  not_shown AS (
    SELECT ev.summary, CASE
             WHEN ev.evidence_id IS NOT NULL AND ev.evidence_id = (SELECT cod.c->'inputs'->'rate'->>'evidence_id' FROM cod) AND (SELECT cod.c->>'status' FROM cod) IS DISTINCT FROM 'computed'
               THEN 'because cost of delay is refused'
             ELSE 'because the case prints no figure it supports' END AS why
      FROM ev WHERE ev.basis IN ('system_of_record', 'client_stated') AND ev.supports NOT IN ('baseline', 'actual', 'target_commitment')
       AND NOT EXISTS (SELECT 1 FROM cod WHERE cod.c->>'status' = 'computed' AND cod.c->'inputs'->'rate'->>'evidence_id' = ev.evidence_id)
    UNION ALL
    SELECT 'an account fact (' || (x->>'kind') || ')', 'because the case prints no account facts'
      FROM r, jsonb_array_elements(coalesce(r.payload->'institutionFacts', '[]'::jsonb)) x WHERE x->>'basis' IN ('system_of_record', 'client_stated'))
  SELECT jsonb_build_object(
    'outside_in', NOT EXISTS (SELECT 1 FROM printed),
    'unverified', coalesce((SELECT payload->>'realization' FROM r), '') <> 'verified',
    'not_shown', coalesce((SELECT jsonb_agg(jsonb_build_object('summary', summary, 'why', why) ORDER BY summary) FROM not_shown), '[]'::jsonb))
  FROM r
$$;

CREATE OR REPLACE FUNCTION lvrf_record_document_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  run record;
  b jsonb;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.kind <> 'rendering' THEN
      RAISE EXCEPTION 'LVRF: record_documents: a % is on the record and is never edited.', replace(OLD.kind, '_', ' ')
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
    END IF;
    IF NEW.kind IS DISTINCT FROM OLD.kind THEN
      RAISE EXCEPTION 'LVRF: record_documents: what a document records is fixed when it is written.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
    END IF;
  END IF;
  IF NEW.disclosure::text = 'shared_for_review' AND NEW.kind <> 'share_for_review' THEN
    RAISE EXCEPTION 'LVRF: record_documents: "shared for review" is the disclosure of a share for review only.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
  END IF;
  IF TG_OP = 'UPDATE' OR NEW.kind = 'rendering' THEN RETURN NEW; END IF;

  SELECT r.engagement_id, r.payload_hash, r.locked_at, r.payload->>'valueOutcomeId' AS outcome INTO run FROM value_runs r WHERE r.id = NEW.value_run_id;
  IF run.engagement_id IS DISTINCT FROM NEW.engagement_id OR run.outcome IS DISTINCT FROM NEW.value_outcome_id::text THEN
    RAISE EXCEPTION 'LVRF: record_documents: run % is not of this engagement and outcome.', NEW.value_run_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
  END IF;
  IF NEW.content_hash IS DISTINCT FROM run.payload_hash THEN
    RAISE EXCEPTION 'LVRF: record_documents: a % names its run''s payload hash, which is the trace.', replace(NEW.kind, '_', ' ')
      USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
  END IF;
  IF NOT lvrf_is_current_staff(NEW.rendered_by_person_id, NEW.tenant_id) OR NEW.rendered_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: record_documents: a % is recorded by a current member of your company''s staff, in their own name.', replace(NEW.kind, '_', ' ')
      USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
  END IF;
  IF NEW.kind = 'print_request' THEN
    -- B4 addendum (§35; ruling 3): a CFO-lens print request names the CFO lens policy it applied: the tenant's current one,
    -- or none when none is ratified. The lens stays read live (O-D1); this records which row was read.
    IF NEW.lens = 'cfo' AND NEW.lens_policy_id IS DISTINCT FROM (
         SELECT l.id FROM lens_policies l WHERE l.tenant_id = NEW.tenant_id AND l.persona = 'cfo'
            AND NOT EXISTS (SELECT 1 FROM lens_policies s WHERE s.supersedes_id = l.id)) THEN
      RAISE EXCEPTION 'LVRF: record_documents: a CFO-lens print request names the CFO lens policy it applied, your company''s current one.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
    END IF;
    IF NEW.disclosure::text <> 'internal' THEN
      RAISE EXCEPTION 'LVRF: record_documents: a print request is internal; sharing is its own act.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
    END IF;
  ELSE
    IF NOT lvrf_is_steward(NEW.tenant_id) THEN
      RAISE EXCEPTION 'LVRF: record_documents: only the steward shares a run for review.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_share_steward_only';
    END IF;
    IF NEW.disclosure::text <> 'shared_for_review' THEN
      RAISE EXCEPTION 'LVRF: record_documents: a share for review is disclosed "shared for review", never customer-shared.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_guard';
    END IF;
    IF run.locked_at IS NULL THEN
      RAISE EXCEPTION 'LVRF: record_documents: only a locked run is shared for review; lock it first.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_share_gate';
    END IF;
    b := lvrf_run_banners(NEW.value_run_id);
    IF NOT coalesce((b->>'outside_in')::boolean, false) OR NOT coalesce((b->>'unverified')::boolean, false) THEN
      RAISE EXCEPTION 'LVRF: record_documents: a run is shared for review as an outside-in hypothesis only while both banners print (outside-in %, unverified %).',
        coalesce(b->>'outside_in', 'unknown'), coalesce(b->>'unverified', 'unknown')
        USING ERRCODE = 'check_violation', CONSTRAINT = 'record_documents_share_gate';
    END IF;
  END IF;
  NEW.rendered_at := now();
  RETURN NEW;
END $$;

DO $$
DECLARE
  t text;
  remedy text;
BEGIN
  FOREACH t IN ARRAY ARRAY['policy_values', 'lens_policies', 'monetization_rates', 'roadmap_milestones'] LOOP
    remedy := CASE t
      WHEN 'policy_values' THEN 'A policy value is a version on the record and is never deleted; set a new one that supersedes it.'
      WHEN 'lens_policies' THEN 'A lens policy is a version on the record and is never deleted; ratify a new one that supersedes it.'
      WHEN 'monetization_rates' THEN 'A rate is on the record and is never deleted; record a correction that supersedes it.'
      ELSE 'A milestone is on the record and is never deleted; a change supersedes it, with a reason.' END;
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_audit', t);
    EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION lvrf_audit()', t || '_audit', t);
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', t || '_no_delete', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON %I FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete(%L)', t || '_no_delete', t, remedy);
  END LOOP;
END $$;

DROP TRIGGER IF EXISTS policy_values_guard ON policy_values;
CREATE TRIGGER policy_values_guard BEFORE INSERT OR UPDATE ON policy_values FOR EACH ROW EXECUTE FUNCTION lvrf_policy_value_guard();
DROP TRIGGER IF EXISTS lens_policies_guard ON lens_policies;
CREATE TRIGGER lens_policies_guard BEFORE INSERT OR UPDATE ON lens_policies FOR EACH ROW EXECUTE FUNCTION lvrf_lens_policy_guard();
DROP TRIGGER IF EXISTS monetization_rates_guard ON monetization_rates;
CREATE TRIGGER monetization_rates_guard BEFORE INSERT OR UPDATE ON monetization_rates FOR EACH ROW EXECUTE FUNCTION lvrf_monetization_rate_guard();
DROP TRIGGER IF EXISTS roadmap_milestones_guard ON roadmap_milestones;
CREATE TRIGGER roadmap_milestones_guard BEFORE INSERT OR UPDATE ON roadmap_milestones FOR EACH ROW EXECUTE FUNCTION lvrf_roadmap_milestone_guard();
DROP TRIGGER IF EXISTS record_documents_guard ON record_documents;
CREATE TRIGGER record_documents_guard BEFORE INSERT OR UPDATE ON record_documents FOR EACH ROW EXECUTE FUNCTION lvrf_record_document_guard();

-- The current head of a chain of versions: the row nothing supersedes.
CREATE OR REPLACE FUNCTION lvrf_policy_value(p_tenant uuid, p_key text) RETURNS numeric
LANGUAGE sql STABLE AS $$
  SELECT v.value FROM policy_values v
   WHERE v.tenant_id = p_tenant AND v.key = p_key AND NOT EXISTS (SELECT 1 FROM policy_values s WHERE s.supersedes_id = v.id)
$$;

-- Design §5.4: |committed target − baseline| × rate × D / 12, undiscounted. Null when any input is null; never a default.
CREATE OR REPLACE FUNCTION lvrf_cost_of_delay_amount(p_baseline numeric, p_target numeric, p_rate numeric, p_months numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
  SELECT abs(p_target - p_baseline) * p_rate * p_months / 12
$$;

-- The figure, or every reason it is refused (design §5.4, ruling b). Never a vendor claim, a pack value, an effect size
-- or a default. B3: the measure class is stated at commit in B4 (ruling 2); until then every outcome is refused with
-- "no measure class stated at commit", and the rate kind is never read as the class.
CREATE OR REPLACE FUNCTION lvrf_cost_of_delay(p_outcome uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
  o record;
  bm record;
  rt record;
  rate_ev evidence;
  rate_basis text;
  base_basis text;
  months numeric;
  reasons jsonb := '[]'::jsonb;
  amount numeric;
  improving boolean;
BEGIN
  SELECT vo.*, i.tenant_id AS inst_tenant INTO o FROM value_outcomes vo JOIN institutions i ON i.id = vo.institution_id WHERE vo.id = p_outcome;
  IF o.id IS NULL THEN RETURN NULL; END IF;
  SELECT id, name, unit, direction INTO bm FROM business_metrics WHERE id = o.business_metric_id;
  months := lvrf_policy_value(o.inst_tenant, 'cost_of_delay_months');

  IF o.actual_value IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'measured', 'amount', NULL, 'months', trim_scale(months)::text,
      'note', 'The outcome is measured: the case shows the realized value instead, and no cost of delay.', 'reasons', '[]'::jsonb);
  END IF;

  IF months IS NULL THEN reasons := reasons || jsonb_build_object('code', 'no_months', 'text', 'no cost-of-delay months set'); END IF;
  IF o.target_value IS NULL OR o.committed_at IS NULL OR o.committed_by_person_id IS NULL THEN
    reasons := reasons || jsonb_build_object('code', 'no_commitment', 'text', 'no committed target');
  ELSE
    improving := CASE bm.direction WHEN 'decrease' THEN o.target_value < o.baseline_value ELSE o.target_value > o.baseline_value END;
    IF NOT coalesce(improving, false) THEN reasons := reasons || jsonb_build_object('code', 'target_not_improvement', 'text', 'the committed target is not an improvement in the metric''s direction'); END IF;
  END IF;

  SELECT * INTO rt FROM monetization_rates r
   WHERE r.institution_id = o.institution_id AND r.business_metric_id = o.business_metric_id
     AND NOT EXISTS (SELECT 1 FROM monetization_rates s WHERE s.supersedes_id = r.id);
  IF rt.id IS NULL THEN
    reasons := reasons || jsonb_build_object('code', 'no_rate', 'text', 'no monetization rate stated by the client');
  ELSE
    SELECT * INTO rate_ev FROM evidence WHERE id = rt.evidence_id;
    rate_basis := lvrf_evidence_basis(rate_ev);
    IF rate_basis IS NULL OR rate_basis NOT IN ('system_of_record', 'client_stated') THEN
      reasons := reasons || jsonb_build_object('code', 'rate_basis', 'text', format('the rate''s evidence is %s, not client-stated or system of record', coalesce(replace(rate_basis, '_', ' '), 'without a basis')));
    END IF;
    IF rate_ev.attested_by_person_id IS NULL OR rate_ev.attested_at IS NULL OR NOT lvrf_customer_side(rate_ev.attested_by_person_id, o.institution_id) THEN
      reasons := reasons || jsonb_build_object('code', 'rate_not_attested', 'text', 'the rate is not attested by a customer-side person');
    END IF;
    IF rt.per_unit IS DISTINCT FROM bm.unit THEN
      reasons := reasons || jsonb_build_object('code', 'rate_unit', 'text', format('the rate is per %s; the metric is measured in %s', rt.per_unit, bm.unit));
    END IF;
  END IF;
  -- B4 (ruling 2): the class stated at commit; a compliance class is priced only at an exposure rate. Neither is read
  -- from the other.
  IF o.measure_class IS NULL THEN
    reasons := reasons || jsonb_build_object('code', 'no_measure_class', 'text', 'no measure class stated at commit');
  ELSIF o.measure_class = 'compliance_assurance' AND rt.id IS NOT NULL AND rt.rate_kind <> 'exposure' THEN
    reasons := reasons || jsonb_build_object('code', 'class_rate_mismatch', 'text', 'a compliance measure is priced only at the client''s exposure rate, not a performance rate');
  END IF;

  SELECT e_basis INTO base_basis FROM (
    SELECT lvrf_evidence_basis(e) AS e_basis FROM value_outcome_evidence voe JOIN evidence e ON e.id = voe.evidence_id
     WHERE voe.value_outcome_id = o.id AND voe.supports = 'baseline' AND voe.withdrawn_at IS NULL
  ) s ORDER BY lvrf_basis_rank(e_basis) DESC LIMIT 1;

  IF jsonb_array_length(reasons) = 0 THEN
    amount := lvrf_cost_of_delay_amount(o.baseline_value, o.target_value, rt.rate, months);
  END IF;
  RETURN jsonb_build_object(
    'status', CASE WHEN jsonb_array_length(reasons) = 0 THEN 'computed' ELSE 'refused' END,
    'amount', trim_scale(round(amount, 2))::text,
    'months', trim_scale(months)::text,
    'currency', rt.currency,
    'basis', CASE WHEN jsonb_array_length(reasons) = 0 THEN
               (CASE WHEN lvrf_basis_rank(coalesce(base_basis, 'assumed')) <= lvrf_basis_rank(rate_basis) THEN coalesce(base_basis, 'assumed') ELSE rate_basis END) END,
    'inputs', jsonb_build_object(
      'baseline', trim_scale(o.baseline_value)::text, 'baseline_basis', base_basis,
      'target', trim_scale(o.target_value)::text,
      'committed_by', (SELECT full_name FROM persons WHERE id = o.committed_by_person_id),
      'committed_on', to_char(o.committed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      'rate', CASE WHEN rt.id IS NULL THEN NULL ELSE jsonb_build_object(
        'id', rt.id, 'rate', trim_scale(rt.rate)::text, 'currency', rt.currency, 'per_unit', rt.per_unit, 'kind', rt.rate_kind,
        'evidence_id', rt.evidence_id, 'basis', rate_basis,
        'attested_by', (SELECT full_name FROM persons WHERE id = rate_ev.attested_by_person_id),
        'attested_on', to_char(rate_ev.attested_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) END),
    'reasons', reasons);
END $$;

-- 32. §16 (B2, 5 Nov 2026) — the case snapshot: a run seals the whole case (LVRF_PLAN §16; CS-D1–D6).
-- ------------------------------------------------------------------
--   lvrf_case_chain(outcome): the one reader of the case chain. produce-run seals its result as payload.case
--     (payloadVersion 4), and the lock guard compares the two, so the seal and the guard cannot disagree. Every date
--     is UTC text and every list has an order, so the same chain reads the same bytes.
--   value_runs_case_current (U): a v4 run is not locked once its chain has moved since it was produced (CS-D1).
--     A run with no case (v3 and older) locks as before.
CREATE OR REPLACE FUNCTION lvrf_case_chain(p_outcome uuid) RETURNS jsonb
LANGUAGE sql STABLE AS $$
  WITH o AS (
    SELECT vo.id, vo.institution_id, vo.capability_id, bm.industry_measure_id AS entry_id
      FROM value_outcomes vo JOIN business_metrics bm ON bm.id = vo.business_metric_id WHERE vo.id = p_outcome
  )
  SELECT jsonb_build_object(
    -- CS-D2: every version of every hypothesis on the outcome, with its verdict as it reads now.
    'hypotheses', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'id', h.id, 'statement', h.statement, 'verdict', lvrf_hypothesis_verdict(h), 'post_hoc', h.post_hoc,
        'falsifier', jsonb_build_object('reference', h.falsifier_reference, 'value', trim_scale(h.reference_value)::text,
          'recorded_on', to_char(h.reference_recorded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), 'due', to_char(h.falsifier_due, 'YYYY-MM-DD'),
          'conditions', h.falsifier_conditions),
        'author', (SELECT full_name FROM persons WHERE id = h.author_person_id),
        'stated_on', to_char(h.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
        'superseded_by', h.superseded_by_id, 'supersession_reason', h.supersession_reason,
        'withdrawn', h.deleted_at IS NOT NULL, 'withdrawal_reason', h.retirement_reason,
        'lever', (SELECT jsonb_build_object('id', l.id, 'name', l.name, 'mechanism', l.mechanism, 'leading_indicator', l.leading_indicator,
            'citation', l.citation, 'status', l.status,
            -- O-D2a: the steward's proposal is the ratification; sealed beside the stored status (conflict 3).
            'ratification', jsonb_build_object('by', (SELECT full_name FROM persons WHERE id = l.proposed_by_person_id),
                                               'on', to_char(l.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')),
            'withdrawn', l.deleted_at IS NOT NULL,
            'offerings', coalesce((SELECT jsonb_agg(jsonb_build_object('offering_key', f.offering_key, 'name', f.name, 'basis', lo.basis,
                  'withdrawn', lo.retired_at IS NOT NULL) ORDER BY f.offering_key, lo.id)
                FROM lever_offerings lo JOIN offerings f ON f.id = lo.offering_id WHERE lo.value_lever_id = l.id), '[]'::jsonb))
          FROM value_levers l WHERE l.id = h.value_lever_id)
      ) ORDER BY h.created_at, h.id) FROM value_hypotheses h WHERE h.value_outcome_id = o.id), '[]'::jsonb),
    -- The offerings on the outcome's capability.
    'offerings', coalesce((SELECT jsonb_agg(jsonb_build_object('offering_key', f.offering_key, 'name', f.name, 'primary', oc.is_primary,
          'evidence_class', f.evidence_class, 'verification_source', f.verification_source) ORDER BY f.offering_key)
        FROM offering_capabilities oc JOIN offerings f ON f.id = oc.offering_id WHERE oc.capability_id = o.capability_id), '[]'::jsonb),
    -- The current executive summary per lens on the account, with its place in its version chain (conflict 4).
    'summaries', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'lens', s.lens, 'body', s.body,
          'version', (WITH RECURSIVE back(id, sup) AS (SELECT s.id, s.supersedes_id UNION ALL SELECT p.id, p.supersedes_id FROM executive_summaries p JOIN back b ON p.id = b.sup)
                      SELECT count(*) FROM back),
          'author', (SELECT full_name FROM persons WHERE id = s.author_person_id), 'drafted_with_ai', s.drafted_with_ai, 'drafting_tool', s.drafting_tool,
          'written_on', to_char(s.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), 'value_run_id', s.value_run_id) ORDER BY s.lens)
        FROM executive_summaries s WHERE s.institution_id = o.institution_id
         AND NOT EXISTS (SELECT 1 FROM executive_summaries n WHERE n.supersedes_id = s.id)), '[]'::jsonb),
    -- CS-D3: the pack entry itself and a SHA-256 of its fields; null where the metric rests on no entry.
    'pack_entry', (SELECT jsonb_build_object('id', m.id, 'name', m.name, 'unit', m.unit, 'direction', m.direction, 'definition', m.definition,
          'confounders', m.confounders, 'status', m.status, 'version', m.version,
          'fingerprint', encode(sha256(convert_to(jsonb_build_object('name', m.name, 'unit', m.unit, 'direction', m.direction, 'definition', m.definition,
              'why_it_pays', m.why_it_pays, 'addressable', m.addressable, 'addressable_reasoning', m.addressable_reasoning, 'confounders', m.confounders,
              'citation', m.citation, 'status', m.status, 'version', m.version)::text, 'UTF8')), 'hex'))
        FROM industry_measures m WHERE m.id = o.entry_id),
    -- CS-D4: the current reference-example marker, and every figure finding on the outcome.
    'marker', (SELECT jsonb_build_object('kind', k.kind, 'source_citation', k.source_citation, 'note', k.note,
          'marked_by', (SELECT full_name FROM persons WHERE id = k.marked_by_person_id), 'marked_on', to_char(k.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'))
        FROM reference_example_markers k WHERE k.institution_id = o.institution_id AND k.deleted_at IS NULL AND k.superseded_by_id IS NULL),
    'findings', coalesce((SELECT jsonb_agg(jsonb_build_object('field', ff.field, 'value', trim_scale(ff.value)::text, 'finding_text', ff.finding_text,
          'recorded_on', to_char(ff.recorded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ORDER BY ff.field, ff.id)
        FROM figure_findings ff WHERE ff.value_outcome_id = o.id), '[]'::jsonb),
    -- B3 (payloadVersion 5; §19): cost of delay as it reads now (the figure, or every reason it is refused).
    'cost_of_delay', lvrf_cost_of_delay(o.id),
    -- B4 (§14): the attribution method and the measure class, as stated at commit (null before B4, D1).
    'attribution', (SELECT jsonb_build_object('method', vo.attribution_method, 'class', vo.measure_class) FROM value_outcomes vo WHERE vo.id = o.id),
    -- B3: the plan to measure. The current head of each milestone of the engagement, on this outcome or on none, and the
    -- outcome's own committed measurement date. Nothing generated.
    'roadmap', jsonb_build_object(
      'promised_measured_on', (SELECT to_char(vo.promised_measured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') FROM value_outcomes vo WHERE vo.id = o.id),
      'milestones', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'due_on', to_char(m.due_on, 'YYYY-MM-DD'),
            'owner', m.owner_stated, 'planned_by', (SELECT full_name FROM persons WHERE id = m.planned_by_person_id), 'stage', m.stage, 'status', m.status,
            'slipped', EXISTS (SELECT 1 FROM roadmap_milestones a WHERE a.id = m.supersedes_id AND a.due_on <> m.due_on))
            ORDER BY m.due_on, m.id)
          FROM roadmap_milestones m JOIN value_outcomes vo ON vo.engagement_id = m.engagement_id AND vo.id = o.id
         WHERE (m.value_outcome_id IS NULL OR m.value_outcome_id = o.id)
           AND NOT EXISTS (SELECT 1 FROM roadmap_milestones s WHERE s.supersedes_id = m.id)), '[]'::jsonb)),
    -- B3 (§19 choice 1, ruling 5): per current hypothesis, the offerings linked to its lever, read only while the lever
    -- is current. A link under a withdrawn lever never appears on a case.
    'solutioning', coalesce((SELECT jsonb_agg(jsonb_build_object('hypothesis_id', h.id, 'lever_id', l.id, 'lever', l.name,
          'lever_current', (l.deleted_at IS NULL AND l.superseded_by_id IS NULL),
          'offerings', CASE WHEN l.deleted_at IS NULL AND l.superseded_by_id IS NULL THEN coalesce((
            SELECT jsonb_agg(jsonb_build_object('link_id', lo.id, 'offering', f.name, 'offering_key', f.offering_key, 'basis', lo.basis,
                     'evidence_class', f.evidence_class, 'verification_source', f.verification_source, 'evidence_access', f.evidence_access,
                     'linked_by', (SELECT full_name FROM persons WHERE id = lo.linked_by_person_id),
                     'linked_on', to_char(lo.linked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ORDER BY f.name, lo.id)
              FROM lever_offerings lo JOIN offerings f ON f.id = lo.offering_id
             WHERE lo.value_lever_id = l.id AND lo.retired_at IS NULL), '[]'::jsonb) ELSE '[]'::jsonb END) ORDER BY h.created_at, h.id)
        FROM value_hypotheses h JOIN value_levers l ON l.id = h.value_lever_id
       WHERE h.value_outcome_id = o.id AND h.deleted_at IS NULL AND h.superseded_by_id IS NULL), '[]'::jsonb)
  ) FROM o
$$;

CREATE OR REPLACE FUNCTION lvrf_run_case_current() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- B3: only the keys the run sealed are compared, so a v4 run (no cost of delay, roadmap or solutioning) locks as before.
  -- §46 (D2): the chain read is the run's own version's: lvrf_case_chain_v6 for payloadVersion 6, lvrf_case_chain for 4 and 5.
  IF OLD.locked_at IS NULL AND NEW.locked_at IS NOT NULL AND NEW.payload ? 'case'
     AND (NEW.payload->'case') IS DISTINCT FROM (
       SELECT coalesce(jsonb_object_agg(k, c.chain->k), '{}'::jsonb)
         FROM (SELECT CASE WHEN coalesce(NEW.payload->>'payloadVersion', '1')::int >= 6
                           THEN lvrf_case_chain_v6((NEW.payload->>'valueOutcomeId')::uuid)
                           ELSE lvrf_case_chain((NEW.payload->>'valueOutcomeId')::uuid) END AS chain) c,
              jsonb_object_keys(NEW.payload->'case') k) THEN
    RAISE EXCEPTION 'LVRF: value_runs: the case changed after this run was produced; produce a new run and lock that.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_runs_case_current';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_runs_case_current ON value_runs;
CREATE TRIGGER value_runs_case_current
  BEFORE UPDATE ON value_runs
  FOR EACH ROW EXECUTE FUNCTION lvrf_run_case_current();

-- 35. S1 (3.1; LVRF_PLAN §20, R5-3.1a, approved by Brad 15 Nov 2026) — a hypothesis is sealed with every run.
-- ------------------------------------------------------------------
--   value_runs_hypothesis_current (I): a run is not inserted while the outcome it seals (payload.valueOutcomeId)
--     has no current hypothesis: one not withdrawn (deleted_at) and not superseded (superseded_by_id), the same
--     reading lvrf_case_chain()'s solutioning uses. produce-run refuses first (409, the same sentence); this is the
--     database's half, so no writer, route or fixture can seal a run without one.
--   INSERT only: runs already sealed are never read, changed or re-run by this (R5-3.1a). A run naming no outcome,
--     or one that is not an id, is refused too, so a missing key cannot pass the rule (no NULL hole).
--   A post hoc hypothesis (O2-D3) satisfies the rule; where it shows, it is still marked post hoc.
CREATE OR REPLACE FUNCTION lvrf_run_hypothesis_current() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  o uuid;
BEGIN
  IF coalesce(NEW.payload->>'valueOutcomeId', '') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
    RAISE EXCEPTION 'LVRF: value_runs: a run names the outcome it seals; this one names none, so no hypothesis can be found for it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_runs_hypothesis_current';
  END IF;
  o := (NEW.payload->>'valueOutcomeId')::uuid;
  IF NOT EXISTS (SELECT 1 FROM value_hypotheses h
                  WHERE h.value_outcome_id = o AND h.deleted_at IS NULL AND h.superseded_by_id IS NULL) THEN
    RAISE EXCEPTION 'LVRF: value_runs: outcome % has no current hypothesis; a run seals the hypothesis it tests. State a hypothesis on this outcome first, then produce the run.', left(o::text, 8)
      USING ERRCODE = 'check_violation', CONSTRAINT = 'value_runs_hypothesis_current';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS value_runs_hypothesis_current ON value_runs;
CREATE TRIGGER value_runs_hypothesis_current
  BEFORE INSERT ON value_runs
  FOR EACH ROW EXECUTE FUNCTION lvrf_run_hypothesis_current();

-- 36. S2 (3.1; LVRF_PLAN §21, approved by Brad 18 Nov 2026) — research with Claude: clearances and calls (0051).
-- ------------------------------------------------------------------
--   research_clearances_guard (I): the tenant's steward alone clears a subject (an account, or an industry for pack
--     research) or withdraws a clearance, recorded as the person who performs it (rule 10). The subject is current and
--     the tenant's. A withdrawal names a current clearance of the same subject, model and tenant, and says something of
--     its own (its reason is not the clearance's); a clearance's reason is not the subject's name (the 3.1 steward-form
--     item, Brad 15 Nov 2026). _immutable (U), _audit (I+U), _no_delete (D); _act_present from section 27's loop.
--   research_calls_guard (I): a call row is recorded as the person who performs it. Its prompt is the tenant's and its
--     SHA-256 is the prompt's. A `sent` row relies on a clearance of the prompt's subject, for the same model, not
--     withdrawn. A `result` row answers its `sent` row (same prompt, tenant, model, person). _immutable, _audit,
--     _no_delete.
--   research_imports_call_matches (I): an import naming a call is exactly that call's answered text, for its prompt.
--   research_call_claims_guard (I) (Brad's socket question, 18 Nov 2026): the research process (role lvrf_research)
--     claims a call before sending it: a `sent` row, with no result yet, claimed as the person who started it; one
--     claim per call (research_call_claims_once), so nothing is sent twice. _immutable, _audit, _no_delete.
--   research_process_refusals: what that process refused before sending; _immutable and _no_delete. No _audit: a
--     socket request has no person, so its row names none (the row is itself the record).
--
-- CONSEQUENCE: 210 -> 226 (research_clearances five, research_calls four, research_imports one, research_call_claims
--   four, research_process_refusals two).
CREATE OR REPLACE FUNCTION lvrf_research_clearance_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  c research_clearances%ROWTYPE;
  subject_name text;
BEGIN
  IF NOT lvrf_is_steward(NEW.tenant_id) THEN
    RAISE EXCEPTION 'LVRF: research_clearances: only the steward clears an account or an industry for research with Claude, or withdraws a clearance.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_clearances_guard';
  END IF;
  IF NEW.person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: research_clearances: a clearance is recorded as the person who performs it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_clearances_guard';
  END IF;
  IF NEW.institution_id IS NOT NULL THEN
    SELECT i.name INTO subject_name FROM institutions i
     WHERE i.id = NEW.institution_id AND i.tenant_id = NEW.tenant_id AND i.deleted_at IS NULL AND i.superseded_by_id IS NULL;
  ELSE
    SELECT d.name INTO subject_name FROM industries d WHERE d.id = NEW.industry_id AND d.tenant_id = NEW.tenant_id;
  END IF;
  IF subject_name IS NULL THEN
    RAISE EXCEPTION 'LVRF: research_clearances: the account or industry is not a current account or industry of your company.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_clearances_guard';
  END IF;
  IF NEW.kind = 'clearance' THEN
    IF lower(btrim(NEW.reason)) = lower(btrim(subject_name)) THEN
      RAISE EXCEPTION 'LVRF: research_clearances: the reason is the subject''s name; say why it may be researched with Claude.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_clearances_guard';
    END IF;
  ELSE
    SELECT * INTO c FROM research_clearances WHERE id = NEW.withdraws_clearance_id;
    IF NOT FOUND OR c.kind <> 'clearance' OR c.tenant_id <> NEW.tenant_id
       OR c.institution_id IS DISTINCT FROM NEW.institution_id OR c.industry_id IS DISTINCT FROM NEW.industry_id
       OR c.model <> NEW.model OR c.retention_class <> NEW.retention_class THEN
      RAISE EXCEPTION 'LVRF: research_clearances: a withdrawal names a clearance of the same subject and model.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_clearances_guard';
    END IF;
    IF lower(btrim(NEW.reason)) = lower(btrim(c.reason)) THEN
      RAISE EXCEPTION 'LVRF: research_clearances: the withdrawal''s reason repeats the clearance''s; say why it is withdrawn.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_clearances_guard';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_clearances_guard ON research_clearances;
CREATE TRIGGER research_clearances_guard BEFORE INSERT ON research_clearances
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_clearance_guard();
DROP TRIGGER IF EXISTS research_clearances_immutable ON research_clearances;
CREATE TRIGGER research_clearances_immutable BEFORE UPDATE ON research_clearances
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS research_clearances_audit ON research_clearances;
CREATE TRIGGER research_clearances_audit AFTER INSERT OR UPDATE ON research_clearances
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS research_clearances_no_delete ON research_clearances;
CREATE TRIGGER research_clearances_no_delete BEFORE DELETE ON research_clearances
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A research clearance is on the record; it is withdrawn by a new row, never deleted.');

CREATE OR REPLACE FUNCTION lvrf_research_call_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  p research_prompts%ROWTYPE;
  c research_clearances%ROWTYPE;
  s research_calls%ROWTYPE;
BEGIN
  IF NEW.person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: research_calls: a research call is recorded as the person who started it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_calls_guard';
  END IF;
  SELECT * INTO p FROM research_prompts WHERE id = NEW.prompt_id;
  IF NOT FOUND OR p.tenant_id <> NEW.tenant_id OR p.prompt_sha256 <> NEW.prompt_sha256 THEN
    RAISE EXCEPTION 'LVRF: research_calls: the call names a prompt of your company, with that prompt''s SHA-256.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_calls_guard';
  END IF;
  IF NEW.kind = 'sent' THEN
    SELECT * INTO c FROM research_clearances WHERE id = NEW.clearance_id;
    IF NOT FOUND OR c.kind <> 'clearance' OR c.tenant_id <> NEW.tenant_id
       OR c.institution_id IS DISTINCT FROM p.institution_id OR c.industry_id IS DISTINCT FROM p.industry_id THEN
      RAISE EXCEPTION 'LVRF: research_calls: a call relies on a clearance of its prompt''s account or industry.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_calls_guard';
    END IF;
    IF c.model <> NEW.model OR c.retention_class <> NEW.retention_class THEN
      RAISE EXCEPTION 'LVRF: research_calls: the clearance is for %, not %; clear the subject again for this model.', c.model, NEW.model
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_calls_guard';
    END IF;
    IF EXISTS (SELECT 1 FROM research_clearances w WHERE w.withdraws_clearance_id = c.id) THEN
      RAISE EXCEPTION 'LVRF: research_calls: the clearance was withdrawn; nothing is sent.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_calls_guard';
    END IF;
  ELSE
    SELECT * INTO s FROM research_calls WHERE id = NEW.sent_call_id;
    IF NOT FOUND OR s.kind <> 'sent' OR s.prompt_id <> NEW.prompt_id OR s.tenant_id <> NEW.tenant_id
       OR s.model <> NEW.model OR s.retention_class <> NEW.retention_class OR s.person_id <> NEW.person_id THEN
      RAISE EXCEPTION 'LVRF: research_calls: a result answers a sent call of the same prompt, model and person.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_calls_guard';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_calls_guard ON research_calls;
CREATE TRIGGER research_calls_guard BEFORE INSERT ON research_calls
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_call_guard();
DROP TRIGGER IF EXISTS research_calls_immutable ON research_calls;
CREATE TRIGGER research_calls_immutable BEFORE UPDATE ON research_calls
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS research_calls_audit ON research_calls;
CREATE TRIGGER research_calls_audit AFTER INSERT OR UPDATE ON research_calls
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS research_calls_no_delete ON research_calls;
CREATE TRIGGER research_calls_no_delete BEFORE DELETE ON research_calls
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A research call is the record that a prompt left the box. It cannot be deleted.');

CREATE OR REPLACE FUNCTION lvrf_research_import_call_matches() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  r research_calls%ROWTYPE;
BEGIN
  IF NEW.call_id IS NULL THEN RETURN NEW; END IF;
  SELECT * INTO r FROM research_calls WHERE id = NEW.call_id;
  IF NOT FOUND OR r.kind <> 'result' OR r.outcome IS DISTINCT FROM 'answered' OR r.tenant_id <> NEW.tenant_id
     OR r.prompt_id <> NEW.prompt_id OR r.answer_sha256 IS DISTINCT FROM NEW.raw_sha256 THEN
    RAISE EXCEPTION 'LVRF: research_imports: an import naming a call is exactly that call''s answer, for its prompt.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_imports_call_matches';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_imports_call_matches ON research_imports;
CREATE TRIGGER research_imports_call_matches BEFORE INSERT ON research_imports
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_import_call_matches();

CREATE OR REPLACE FUNCTION lvrf_research_call_claim_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  s research_calls%ROWTYPE;
BEGIN
  SELECT * INTO s FROM research_calls WHERE id = NEW.sent_call_id;
  IF NOT FOUND OR s.kind <> 'sent' THEN
    RAISE EXCEPTION 'LVRF: research_call_claims: a claim names a call the API recorded as sent.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_call_claims_guard';
  END IF;
  IF lvrf_current_actor() IS DISTINCT FROM s.person_id THEN
    RAISE EXCEPTION 'LVRF: research_call_claims: a call is claimed as the person who started it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_call_claims_guard';
  END IF;
  IF EXISTS (SELECT 1 FROM research_calls r WHERE r.sent_call_id = s.id) THEN
    RAISE EXCEPTION 'LVRF: research_call_claims: call % already has its result; nothing more is sent.', left(s.id::text, 8)
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_call_claims_guard';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_call_claims_guard ON research_call_claims;
CREATE TRIGGER research_call_claims_guard BEFORE INSERT ON research_call_claims
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_call_claim_guard();
DROP TRIGGER IF EXISTS research_call_claims_immutable ON research_call_claims;
CREATE TRIGGER research_call_claims_immutable BEFORE UPDATE ON research_call_claims
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS research_call_claims_audit ON research_call_claims;
CREATE TRIGGER research_call_claims_audit AFTER INSERT OR UPDATE ON research_call_claims
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS research_call_claims_no_delete ON research_call_claims;
CREATE TRIGGER research_call_claims_no_delete BEFORE DELETE ON research_call_claims
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A claim is the record that the research process sent a call. It cannot be deleted.');
DROP TRIGGER IF EXISTS research_process_refusals_immutable ON research_process_refusals;
CREATE TRIGGER research_process_refusals_immutable BEFORE UPDATE ON research_process_refusals
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS research_process_refusals_no_delete ON research_process_refusals;
CREATE TRIGGER research_process_refusals_no_delete BEFORE DELETE ON research_process_refusals
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A refusal by the research process is on the record. It cannot be deleted.');

-- 37. S4 (3.1; LVRF_PLAN §23, approved by Brad 19 Nov 2026, D3 and D4) — a pack basis note says something of its own.
-- ------------------------------------------------------------------
--   business_metrics_basis_note_own (U, of industry_measure_id and pack_basis_evidence_id): when a metric's basis is
--     set, the note it was set with (pack_basis_evidence_id, 0052) may not repeat the pack entry's name, nor the claim
--     of a capability of the metric's own account on that entry. On 15 Nov 2026 the note on prod (eed11e02) was the
--     capability's claim, character for character. The pack-basis route refuses first (422, the same sentence); this
--     is the database's half. It reads two other tables, so it is a trigger, not a CHECK (Brad, D4).
--   Compared as the CHECKs of 0052 compare: trimmed, whitespace collapsed, lower-cased (D5). An empty or absent note
--     repeats nothing; a metric with no note linked (the three given a basis before 0052) is not read.
CREATE OR REPLACE FUNCTION lvrf_basis_note_own() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  n text;
BEGIN
  IF NEW.pack_basis_evidence_id IS NULL OR NEW.industry_measure_id IS NULL THEN RETURN NEW; END IF;
  IF NEW.pack_basis_evidence_id IS NOT DISTINCT FROM OLD.pack_basis_evidence_id
     AND NEW.industry_measure_id IS NOT DISTINCT FROM OLD.industry_measure_id THEN RETURN NEW; END IF;
  SELECT coalesce(lower(regexp_replace(btrim(e.summary), '[[:space:]]+', ' ', 'g')), '') INTO n
    FROM evidence e WHERE e.id = NEW.pack_basis_evidence_id;
  IF coalesce(n, '') = '' THEN RETURN NEW; END IF;
  IF EXISTS (SELECT 1 FROM industry_measures m WHERE m.id = NEW.industry_measure_id
                AND lower(regexp_replace(btrim(m.name), '[[:space:]]+', ' ', 'g')) = n) THEN
    RAISE EXCEPTION 'LVRF: business_metrics: the pack basis note repeats the entry''s name; say why this metric is an instance of the entry, in your own words.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'business_metrics_basis_note_own';
  END IF;
  IF EXISTS (SELECT 1 FROM capability_industry_measures c JOIN capabilities cap ON cap.id = c.capability_id
              WHERE c.industry_measure_id = NEW.industry_measure_id AND cap.institution_id = NEW.institution_id
                AND lower(regexp_replace(btrim(c.claim), '[[:space:]]+', ' ', 'g')) = n) THEN
    RAISE EXCEPTION 'LVRF: business_metrics: the pack basis note repeats the capability''s claim on this entry; say why this metric is an instance of the entry, in your own words.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'business_metrics_basis_note_own';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS business_metrics_basis_note_own ON business_metrics;
CREATE TRIGGER business_metrics_basis_note_own
  BEFORE UPDATE OF industry_measure_id, pack_basis_evidence_id ON business_metrics
  FOR EACH ROW EXECUTE FUNCTION lvrf_basis_note_own();

-- 38. §32 (3.1; LVRF_PLAN §32, approved by Brad 24 Nov 2026, with two additions) — a person's email is optional (0053).
-- ------------------------------------------------------------------
-- One function on two triggers:
--   person_credentials_needs_email (BEFORE INSERT on person_credentials): a person signs in with their email, so a
--     credential is refused for a person with none (D3).
--   persons_email_rules (BEFORE INSERT OR UPDATE on persons): confirmed_distinct_from (addition 1) is set only when a
--     person is added, each id naming a current person of the same account with the same name (trimmed, case-folded),
--     and never changes after. Who confirmed it and when are persons_audit's.
CREATE OR REPLACE FUNCTION lvrf_person_email_rules() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  p record;
  bad uuid;
BEGIN
  IF TG_TABLE_NAME = 'person_credentials' THEN
    SELECT full_name, email INTO p FROM persons WHERE id = NEW.person_id;
    IF p.email IS NULL OR btrim(p.email) = '' THEN
      RAISE EXCEPTION 'LVRF: person_credentials: A person signs in with their email; % has none. Record an email for them first.', coalesce(p.full_name, 'that person')
        USING ERRCODE = 'check_violation', CONSTRAINT = 'person_credentials_needs_email';
    END IF;
    RETURN NEW;
  END IF;
  -- persons
  IF TG_OP = 'UPDATE' THEN
    IF NEW.confirmed_distinct_from IS DISTINCT FROM OLD.confirmed_distinct_from THEN
      RAISE EXCEPTION 'LVRF: persons: Who a person was confirmed distinct from is recorded when they are added, and never changes.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'persons_distinct_from_fixed';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.confirmed_distinct_from IS NOT NULL THEN
    IF cardinality(NEW.confirmed_distinct_from) = 0 OR NEW.institution_id IS NULL THEN
      RAISE EXCEPTION 'LVRF: persons: A person is confirmed distinct from someone of the same account with the same name.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'persons_distinct_from_same_name';
    END IF;
    SELECT d INTO bad FROM unnest(NEW.confirmed_distinct_from) d
     WHERE NOT EXISTS (SELECT 1 FROM persons x WHERE x.id = d AND x.institution_id = NEW.institution_id
                         AND x.deleted_at IS NULL AND x.superseded_by_id IS NULL
                         AND lower(regexp_replace(btrim(x.full_name), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(NEW.full_name), '\s+', ' ', 'g')))
     LIMIT 1;
    IF bad IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: persons: A person is confirmed distinct from someone of the same account with the same name; % is not.', bad
        USING ERRCODE = 'check_violation', CONSTRAINT = 'persons_distinct_from_same_name';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS person_credentials_needs_email ON person_credentials;
CREATE TRIGGER person_credentials_needs_email BEFORE INSERT ON person_credentials FOR EACH ROW EXECUTE FUNCTION lvrf_person_email_rules();
DROP TRIGGER IF EXISTS persons_email_rules ON persons;
CREATE TRIGGER persons_email_rules BEFORE INSERT OR UPDATE ON persons FOR EACH ROW EXECUTE FUNCTION lvrf_person_email_rules();

-- 39. S7b (3.1; LVRF_PLAN §27, approved by Brad 24 Nov 2026; issuing and withdrawing the steward's acts only, Brad
--     25 Nov 2026) — a story of record is sealed when issued, and withdrawn, never edited or deleted (0055).
-- ------------------------------------------------------------------
-- story_records_guard (BEFORE INSERT OR UPDATE):
--   INSERT: the account is one of the company's, current; the issuer is the steward, as the acting person; the seal is
--     the sha256 of the payload's text (the route never sets it on its own); the payload names the same account, stage
--     and audience as the row; an account with a current reference-example marker is the stage 'reference', and no
--     other account is (D3); no withdrawal yet; and (S7b.2, LVRF_PLAN §36, Brad 26 Nov 2026) no story for the account and
--     audience is current: the same hash is "already issued … nothing on the record has changed since", a changed record
--     is "<id> is the current story for this audience. Withdraw it first …". The race between two issues is closed by
--     story_records_one_current (0056), a partial unique index; this check gives the sentence.
--   UPDATE: only the withdrawal, once, by the steward as the acting person; nothing else ever changes.
-- story_records_audit (AFTER INSERT OR UPDATE), story_records_no_delete (BEFORE DELETE); story_records_act_present is
-- section 27's (an 'issue' act on issuing, a 'withdraw' act on withdrawing, in the same transaction).
CREATE OR REPLACE FUNCTION lvrf_story_record_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  marked boolean;
  cur record;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.withdrawn_at IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: story_records: This story was withdrawn on %; a withdrawn story stays on the record as it is.', to_char(OLD.withdrawn_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')
        USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
    END IF;
    IF (to_jsonb(NEW) - ARRAY['withdrawn_at', 'withdrawn_by_person_id', 'withdrawal_reason'])
       IS DISTINCT FROM (to_jsonb(OLD) - ARRAY['withdrawn_at', 'withdrawn_by_person_id', 'withdrawal_reason']) THEN
      RAISE EXCEPTION 'LVRF: story_records: A story is sealed when it is issued; it is withdrawn, never edited.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
    END IF;
    IF NEW.withdrawn_at IS NULL THEN RETURN NEW; END IF;
    IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.withdrawn_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
      RAISE EXCEPTION 'LVRF: story_records: Only the steward withdraws a story of record, in their own name.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
    END IF;
    NEW.withdrawn_at := now();
    RETURN NEW;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM institutions i WHERE i.id = NEW.institution_id AND i.tenant_id = NEW.tenant_id
                   AND i.deleted_at IS NULL AND i.superseded_by_id IS NULL) THEN
    RAISE EXCEPTION 'LVRF: story_records: The account % is not one of your company''s current accounts.', NEW.institution_id
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.issued_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: story_records: Only the steward issues a story of record, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  IF NEW.withdrawn_at IS NOT NULL OR NEW.withdrawn_by_person_id IS NOT NULL OR NEW.withdrawal_reason IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: story_records: A story is issued first; its withdrawal is a later act.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  IF NEW.payload_hash IS DISTINCT FROM encode(sha256(convert_to(NEW.payload::text, 'UTF8')), 'hex') THEN
    RAISE EXCEPTION 'LVRF: story_records: The story''s hash is not the hash of what it prints.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  IF NEW.payload->'account'->>'id' IS DISTINCT FROM NEW.institution_id::text
     OR NEW.payload->>'stage' IS DISTINCT FROM NEW.stage OR NEW.payload->>'audience' IS DISTINCT FROM NEW.audience THEN
    RAISE EXCEPTION 'LVRF: story_records: The story names a different account, stage or audience from the record it is issued as.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  marked := EXISTS (SELECT 1 FROM reference_example_markers k WHERE k.institution_id = NEW.institution_id
                      AND k.deleted_at IS NULL AND k.superseded_by_id IS NULL);
  IF marked AND NEW.stage <> 'reference' THEN
    RAISE EXCEPTION 'LVRF: story_records: This account is a reference example: its story is a reference story, never a decision or a result.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  IF NOT marked AND NEW.stage = 'reference' THEN
    RAISE EXCEPTION 'LVRF: story_records: Only a reference example''s story is a reference story.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  SELECT s.id, s.payload_hash, s.issued_at INTO cur FROM story_records s
   WHERE s.institution_id = NEW.institution_id AND s.audience = NEW.audience AND s.withdrawn_at IS NULL
   ORDER BY s.issued_at DESC LIMIT 1;
  IF FOUND THEN
    IF cur.payload_hash = NEW.payload_hash THEN
      RAISE EXCEPTION 'LVRF: story_records: This story is already issued as % on % (UTC), and nothing on the record has changed since. Open that one.',
        left(cur.id::text, 8), to_char(cur.issued_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')
        USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
    END IF;
    RAISE EXCEPTION 'LVRF: story_records: % is the current story for this audience. Withdraw it first, giving your reason, then issue the new one.',
      left(cur.id::text, 8)
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_records_guard';
  END IF;
  NEW.issued_at := now();
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS story_records_guard ON story_records;
CREATE TRIGGER story_records_guard BEFORE INSERT OR UPDATE ON story_records
  FOR EACH ROW EXECUTE FUNCTION lvrf_story_record_guard();
DROP TRIGGER IF EXISTS story_records_audit ON story_records;
CREATE TRIGGER story_records_audit AFTER INSERT OR UPDATE ON story_records
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS story_records_no_delete ON story_records;
CREATE TRIGGER story_records_no_delete BEFORE DELETE ON story_records
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A story of record is on the record; it is withdrawn, never deleted.');

-- ------------------------------------------------------------------
-- 40. §43 (0057; LVRF_PLAN §43, approved by Brad 8 Dec 2026; Brad's rulings of 9 Dec 2026) — the solution catalog
--     (placed before section 14 so the manifest includes these)
-- ------------------------------------------------------------------
-- offerings_guard (BEFORE INSERT OR UPDATE) — a catalog entry's legal transitions:
--   INSERT       a draft, with no ratification or retirement marks. A NEW VERSION names the entry it would replace
--                (supersedes_id): a current, ratified or active entry of the same company with the same key.
--   draft        may be edited (its content and its source), proposed, ratified or retired. A ratification is the
--   proposed     steward's, changes nothing but the status and its marks, and, for a new version, follows its
--                predecessor's supersession in the same transaction.
--   ratified     FROZEN (A3: a version is an event, not a state): it may only be activated (from ratified), superseded
--   active       by a version that names it, or retired by the steward. Its SOURCE is frozen by its own clause (CR2).
--   superseded,  final: nothing changes.
--   retired, rejected, archived
-- capability_industry_measures_guard (BEFORE INSERT OR UPDATE) — a claim (Brad, 9 Dec 2026): its text (CT), capability,
--   measure, author and date are frozen from insert; its citation is written once, while a draft; its source class
--   changes only while a draft (CR2); its status moves only forward, draft -> approved -> retired; approving and
--   retiring are the steward's.
-- offerings_act_present, capability_industry_measures_act_present — section 27's loop: every governed change of
--   either table (a status change, a source recorded, a retirement, a supersession) has its act in the transaction.
-- The CHECKs (offerings_source_class_known (CS), offerings_ratified_has_source (CR), offerings_status_requires_marks,
-- offerings_retirement_is_complete, capability_industry_measures_* incl. _no_figure (CF)) are in db/schema.ts.
--
-- CONSEQUENCE: trigger count goes 233 -> 237 (offerings_guard, capability_industry_measures_guard, and the two
-- _act_present from section 27's loop).

CREATE OR REPLACE FUNCTION lvrf_offerings_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
  pred record;
  succ record;
  frozen_keys text[] := ARRAY['status', 'superseded_by_id', 'deleted_at', 'retired_by_person_id', 'retirement_reason',
                              'updated_at', 'source_refs'];
  marks_keys text[] := ARRAY['status', 'ratified_by_person_id', 'ratified_at', 'updated_at'];
BEGIN
  SELECT steward_person_id INTO steward FROM tenants WHERE id = NEW.tenant_id;
  IF TG_OP = 'INSERT' THEN
    IF NEW.status IS DISTINCT FROM 'draft' OR NEW.ratified_by_person_id IS NOT NULL OR NEW.ratified_at IS NOT NULL
       OR NEW.deleted_at IS NOT NULL OR NEW.superseded_by_id IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: offerings: A catalog entry is entered as a draft; proposing, ratifying and retiring it are later acts.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    IF NEW.supersedes_id IS NOT NULL THEN
      SELECT tenant_id, offering_key, status, deleted_at, superseded_by_id INTO pred FROM offerings WHERE id = NEW.supersedes_id;
      IF NOT FOUND OR pred.tenant_id IS DISTINCT FROM NEW.tenant_id OR pred.offering_key IS DISTINCT FROM NEW.offering_key
         OR pred.status NOT IN ('ratified', 'active') OR pred.deleted_at IS NOT NULL OR pred.superseded_by_id IS NOT NULL THEN
        RAISE EXCEPTION 'LVRF: offerings: A new version replaces a current ratified entry of your company, with the same key.'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.supersedes_id IS DISTINCT FROM OLD.supersedes_id THEN
    RAISE EXCEPTION 'LVRF: offerings: A catalog entry''s identity, company, date and the version it replaces never change.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
  END IF;

  IF OLD.status IN ('superseded', 'retired', 'rejected', 'archived') THEN
    RAISE EXCEPTION 'LVRF: offerings: This catalog entry is % and final; nothing on it changes.', OLD.status
      USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
  END IF;

  -- A retirement, from any current state: the steward's, carrying its marks; nothing else changes.
  IF NEW.status = 'retired' THEN
    IF steward IS NULL OR NEW.retired_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: offerings: Only the steward retires a catalog entry.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    IF (to_jsonb(NEW) - ARRAY['status', 'deleted_at', 'retired_by_person_id', 'retirement_reason', 'updated_at'])
       IS DISTINCT FROM (to_jsonb(OLD) - ARRAY['status', 'deleted_at', 'retired_by_person_id', 'retirement_reason', 'updated_at']) THEN
      RAISE EXCEPTION 'LVRF: offerings: A retirement changes nothing else on the entry.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.status IN ('draft', 'proposed') THEN
    IF NEW.status NOT IN ('draft', 'proposed', 'ratified') OR (OLD.status = 'proposed' AND NEW.status = 'draft') THEN
      RAISE EXCEPTION 'LVRF: offerings: A % entry can be edited, proposed, ratified or retired; not made %.', OLD.status, NEW.status
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    IF NEW.deleted_at IS NOT NULL OR NEW.retired_by_person_id IS NOT NULL OR NEW.superseded_by_id IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: offerings: A draft is retired or replaced only by its own act.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    IF NEW.status = 'ratified' THEN
      IF steward IS NULL OR NEW.ratified_by_person_id IS DISTINCT FROM steward THEN
        RAISE EXCEPTION 'LVRF: offerings: Only the steward ratifies a catalog entry.'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
      END IF;
      IF (to_jsonb(NEW) - marks_keys) IS DISTINCT FROM (to_jsonb(OLD) - marks_keys) THEN
        RAISE EXCEPTION 'LVRF: offerings: A ratification changes nothing but the entry''s status: what is ratified is what was reviewed.'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
      END IF;
      IF NEW.supersedes_id IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM offerings p WHERE p.id = NEW.supersedes_id AND p.superseded_by_id = NEW.id) THEN
        RAISE EXCEPTION 'LVRF: offerings: A new version is ratified once the entry it replaces is superseded by it, in the same act.'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
      END IF;
      NEW.ratified_at := now();
    ELSIF NEW.ratified_by_person_id IS NOT NULL OR NEW.ratified_at IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: offerings: Only a ratification records who ratified the entry.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    RETURN NEW;
  END IF;

  -- OLD.status IN ('ratified', 'active'): frozen.
  -- CR2 begin: a ratified entry's source is never cleared or changed (Brad, 9 Dec 2026).
  IF NEW.source_refs IS DISTINCT FROM OLD.source_refs THEN
    RAISE EXCEPTION 'LVRF: offerings: A ratified entry''s source cannot be cleared or changed. To change it, draft a new version.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
  END IF;
  -- CR2 end
  IF (to_jsonb(NEW) - frozen_keys) IS DISTINCT FROM (to_jsonb(OLD) - frozen_keys) THEN
    RAISE EXCEPTION 'LVRF: offerings: A ratified entry is frozen. To change it, draft a new version; the steward ratifies it.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
  END IF;
  IF NEW.status = OLD.status AND NEW.superseded_by_id IS NOT DISTINCT FROM OLD.superseded_by_id
     AND NEW.deleted_at IS NOT DISTINCT FROM OLD.deleted_at THEN
    RETURN NEW;
  END IF;
  IF NEW.status = 'active' AND OLD.status = 'ratified' AND NEW.superseded_by_id IS NULL AND NEW.deleted_at IS NULL THEN
    RETURN NEW;
  END IF;
  IF NEW.status = 'superseded' AND NEW.superseded_by_id IS NOT NULL AND NEW.deleted_at IS NULL THEN
    SELECT tenant_id, supersedes_id INTO succ FROM offerings WHERE id = NEW.superseded_by_id;
    IF NOT FOUND OR succ.tenant_id IS DISTINCT FROM NEW.tenant_id OR succ.supersedes_id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'LVRF: offerings: An entry is superseded only by the new version drafted to replace it.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'LVRF: offerings: A % entry can be activated, superseded by its new version or retired; not made %.', OLD.status, NEW.status
    USING ERRCODE = 'check_violation', CONSTRAINT = 'offerings_guard';
END $$;

DROP TRIGGER IF EXISTS offerings_guard ON offerings;
CREATE TRIGGER offerings_guard BEFORE INSERT OR UPDATE ON offerings
  FOR EACH ROW EXECUTE FUNCTION lvrf_offerings_guard();

CREATE OR REPLACE FUNCTION lvrf_capability_claim_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  steward uuid;
BEGIN
  SELECT t.steward_person_id INTO steward
    FROM capabilities c JOIN institutions i ON i.id = c.institution_id JOIN tenants t ON t.id = i.tenant_id
   WHERE c.id = NEW.capability_id;
  IF TG_OP = 'INSERT' THEN
    IF NEW.status IS DISTINCT FROM 'draft' OR NEW.approved_by_person_id IS NOT NULL OR NEW.approved_at IS NOT NULL
       OR NEW.retired_by_person_id IS NOT NULL OR NEW.retired_at IS NOT NULL OR NEW.retirement_reason IS NOT NULL THEN
      RAISE EXCEPTION 'LVRF: capability_industry_measures: A claim is made as a draft; approving and retiring it are later acts.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
    END IF;
    RETURN NEW;
  END IF;
  -- CT begin: the claim's text never changes (Brad, 9 Dec 2026).
  IF NEW.claim IS DISTINCT FROM OLD.claim THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: A claim''s words never change once it is made. Retire it and make a new claim.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  -- CT end
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.capability_id IS DISTINCT FROM OLD.capability_id
     OR NEW.industry_measure_id IS DISTINCT FROM OLD.industry_measure_id OR NEW.claimed_by_person_id IS DISTINCT FROM OLD.claimed_by_person_id
     OR NEW.claimed_at IS DISTINCT FROM OLD.claimed_at THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: A claim''s capability, measure, author and date never change.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  IF OLD.status = 'retired' THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: This claim is retired and final; nothing on it changes.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  IF NEW.status IS DISTINCT FROM OLD.status
     AND NOT ((OLD.status = 'draft' AND NEW.status IN ('approved', 'retired')) OR (OLD.status = 'approved' AND NEW.status = 'retired')) THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: A claim moves only forward, from draft to approved to retired; never back.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  IF OLD.citation IS NOT NULL AND NEW.citation IS DISTINCT FROM OLD.citation THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: A claim''s citation, once recorded, never changes.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  IF OLD.status <> 'draft' AND OLD.citation IS NULL AND NEW.citation IS NOT NULL THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: A claim''s citation is recorded while it is a draft.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  -- CR2 begin: an approved claim's source class is never changed or cleared (Brad, 9 Dec 2026).
  IF OLD.status <> 'draft' AND NEW.source_class IS DISTINCT FROM OLD.source_class THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: An approved claim''s source cannot be cleared or changed.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  -- CR2 end
  IF OLD.approved_by_person_id IS NOT NULL AND (NEW.approved_by_person_id IS DISTINCT FROM OLD.approved_by_person_id
     OR NEW.approved_at IS DISTINCT FROM OLD.approved_at) THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: Who approved a claim, and when, never changes.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  IF OLD.status = 'draft' AND NEW.status = 'approved' THEN
    IF steward IS NULL OR NEW.approved_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: capability_industry_measures: Only the steward approves a claim.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
    END IF;
    IF NEW.citation IS DISTINCT FROM OLD.citation OR NEW.source_class IS DISTINCT FROM OLD.source_class THEN
      RAISE EXCEPTION 'LVRF: capability_industry_measures: An approval changes nothing but the claim''s status: its source is recorded first.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
    END IF;
    NEW.approved_at := now();
  ELSIF OLD.approved_by_person_id IS NULL AND (NEW.approved_by_person_id IS NOT NULL OR NEW.approved_at IS NOT NULL) THEN
    RAISE EXCEPTION 'LVRF: capability_industry_measures: Only an approval records who approved the claim.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
  END IF;
  IF NEW.status = 'retired' AND OLD.status <> 'retired' THEN
    IF steward IS NULL OR NEW.retired_by_person_id IS DISTINCT FROM steward THEN
      RAISE EXCEPTION 'LVRF: capability_industry_measures: Only the steward retires a claim.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
    END IF;
    IF NEW.citation IS DISTINCT FROM OLD.citation OR NEW.source_class IS DISTINCT FROM OLD.source_class THEN
      RAISE EXCEPTION 'LVRF: capability_industry_measures: A retirement changes nothing else on the claim.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'capability_industry_measures_guard';
    END IF;
    NEW.retired_at := now();
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS capability_industry_measures_guard ON capability_industry_measures;
CREATE TRIGGER capability_industry_measures_guard BEFORE INSERT OR UPDATE ON capability_industry_measures
  FOR EACH ROW EXECUTE FUNCTION lvrf_capability_claim_guard();

-- ------------------------------------------------------------------
-- 41. §46 (D2, record and steward acts; 0058; LVRF_PLAN §46, approved by Brad 18 Dec 2026, D1–D8 as recommended)
-- ------------------------------------------------------------------
-- Retiring a fact (item 1) needs no trigger of its own: institution_facts_retirement_is_complete (0058) holds the four
--   marks together, institution_facts_retired_with_status (REC (b), 0058) the status, and section 27's
--   institution_facts_act_present the act ('withdraw', the route's), as for every retirement.
-- pack_basis_note_corrections (item 2): _guard (I), _immutable (U), _audit (I+U), _no_delete (D); _act_present from
--   section 27's loop ('correct').
-- research_result_note_corrections (item 3, L54 (b)): the same five.
-- research_results_review_final (U, item 3, L54 (a)): once a result is reviewed, its review_state, review_note,
--   reviewed_by_person_id and reviewed_at never change; lvrf_research_results_stamps (section 10) no longer restamps
--   reviewed_at on a reviewed result.
-- story_print_requests (item 6): _guard (I), _immutable (U), _audit (I+U), _no_delete (D); create-only, no act.
-- person_roles_granted_not_future (I+U, item 5): a role's granted_at, §31's rule; customer_role_grants' is in its guard
--   (section 28), and the evidence and baseline dates in lvrf_block_simulated_attestor (section 5d).
-- Every note is compared as section 37 compares: trimmed, whitespace collapsed, lower-cased.
-- CONSEQUENCE: 237 -> 253 (5 + 5 + 4 + 1 + 1).

CREATE OR REPLACE FUNCTION lvrf_norm_text(t text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(lower(regexp_replace(btrim(t), '[[:space:]]+', ' ', 'g')), '') $$;

CREATE OR REPLACE FUNCTION lvrf_pack_basis_note_correction_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  m record;
  e record;
  prev record;
  replaced text;
  n text := lvrf_norm_text(NEW.note);
BEGIN
  SELECT bm.id, bm.institution_id, bm.industry_measure_id, bm.pack_basis_evidence_id, i.tenant_id INTO m
    FROM business_metrics bm JOIN institutions i ON i.id = bm.institution_id
   WHERE bm.id = NEW.business_metric_id AND bm.deleted_at IS NULL AND bm.superseded_by_id IS NULL;
  IF NOT FOUND OR m.tenant_id IS DISTINCT FROM NEW.tenant_id OR m.institution_id IS DISTINCT FROM NEW.institution_id THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: The metric is not a current metric of this account.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  IF m.industry_measure_id IS NULL THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: This metric has no pack basis, so it has no basis note to correct.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.corrected_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: Only the steward corrects a basis note, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  -- D5: the note's row. After 0052 it is the metric's own pack_basis_evidence_id; before, the row the steward names,
  -- which must be an observation of the metric's account recorded at a pack basis.
  SELECT ev.id, ev.summary, ev.institution_id, ev.kind::text AS kind, ev.provenance INTO e FROM evidence ev WHERE ev.id = NEW.note_evidence_id;
  IF NOT FOUND OR (m.pack_basis_evidence_id IS NOT NULL AND e.id IS DISTINCT FROM m.pack_basis_evidence_id)
     OR e.institution_id IS DISTINCT FROM m.institution_id OR e.kind IS DISTINCT FROM 'observation'
     OR e.provenance NOT LIKE 'Asserted at pack basis by %' THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: That evidence row is not this metric''s basis note: the note is the observation recorded when the basis was set ("Asserted at pack basis by …").'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  IF NEW.corrects_id IS NULL THEN
    SELECT c.id INTO prev FROM pack_basis_note_corrections c WHERE c.business_metric_id = NEW.business_metric_id LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: This basis note was already corrected; correct the current note (correction %).', left(prev.id::text, 8)
        USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
    END IF;
    replaced := e.summary;
  ELSE
    SELECT c.id, c.note, c.business_metric_id, c.note_evidence_id INTO prev FROM pack_basis_note_corrections c WHERE c.id = NEW.corrects_id;
    IF NOT FOUND OR prev.business_metric_id IS DISTINCT FROM NEW.business_metric_id OR prev.note_evidence_id IS DISTINCT FROM NEW.note_evidence_id
       OR EXISTS (SELECT 1 FROM pack_basis_note_corrections c WHERE c.corrects_id = NEW.corrects_id) THEN
      RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: A correction replaces the current note of the same metric; this one names another.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
    END IF;
    replaced := prev.note;
  END IF;
  IF n = lvrf_norm_text(replaced) THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: The corrected note is the same as the note it replaces.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  IF EXISTS (SELECT 1 FROM industry_measures im WHERE im.id = m.industry_measure_id AND lvrf_norm_text(im.name) = n) THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: The corrected note repeats the entry''s name; say why this metric is an instance of the entry, in your own words.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  IF EXISTS (SELECT 1 FROM capability_industry_measures c JOIN capabilities cap ON cap.id = c.capability_id
              WHERE c.industry_measure_id = m.industry_measure_id AND cap.institution_id = m.institution_id AND lvrf_norm_text(c.claim) = n) THEN
    RAISE EXCEPTION 'LVRF: pack_basis_note_corrections: The corrected note repeats the capability''s claim on this entry; say why this metric is an instance of the entry, in your own words.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'pack_basis_note_corrections_guard';
  END IF;
  NEW.corrected_at := now();
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS pack_basis_note_corrections_guard ON pack_basis_note_corrections;
CREATE TRIGGER pack_basis_note_corrections_guard BEFORE INSERT ON pack_basis_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_pack_basis_note_correction_guard();
DROP TRIGGER IF EXISTS pack_basis_note_corrections_immutable ON pack_basis_note_corrections;
CREATE TRIGGER pack_basis_note_corrections_immutable BEFORE UPDATE ON pack_basis_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS pack_basis_note_corrections_audit ON pack_basis_note_corrections;
CREATE TRIGGER pack_basis_note_corrections_audit AFTER INSERT OR UPDATE ON pack_basis_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS pack_basis_note_corrections_no_delete ON pack_basis_note_corrections;
CREATE TRIGGER pack_basis_note_corrections_no_delete BEFORE DELETE ON pack_basis_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A basis note''s correction is on the record; a later correction replaces it, it is never deleted.');

CREATE OR REPLACE FUNCTION lvrf_research_result_note_correction_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  r record;
  prev record;
  cur text;
BEGIN
  SELECT rr.id, rr.tenant_id, rr.review_state::text AS review_state, rr.review_note INTO r FROM research_results rr WHERE rr.id = NEW.research_result_id;
  IF NOT FOUND OR r.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: research_result_note_corrections: The research result is not one of your company''s.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
  END IF;
  IF r.review_state = 'pending' THEN
    RAISE EXCEPTION 'LVRF: research_result_note_corrections: This result is not reviewed yet; its note is written when it is accepted or rejected.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
  END IF;
  IF NOT lvrf_is_steward(NEW.tenant_id) OR NEW.corrected_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: research_result_note_corrections: Only the steward corrects a reviewer''s note, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
  END IF;
  IF NEW.corrects_id IS NULL THEN
    SELECT c.id INTO prev FROM research_result_note_corrections c WHERE c.research_result_id = NEW.research_result_id LIMIT 1;
    IF FOUND THEN
      RAISE EXCEPTION 'LVRF: research_result_note_corrections: This note was already corrected; correct the current note (correction %).', left(prev.id::text, 8)
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
    END IF;
    cur := r.review_note;
  ELSE
    SELECT c.id, c.note, c.research_result_id INTO prev FROM research_result_note_corrections c WHERE c.id = NEW.corrects_id;
    IF NOT FOUND OR prev.research_result_id IS DISTINCT FROM NEW.research_result_id
       OR EXISTS (SELECT 1 FROM research_result_note_corrections c WHERE c.corrects_id = NEW.corrects_id) THEN
      RAISE EXCEPTION 'LVRF: research_result_note_corrections: A correction replaces the current note of the same result; this one names another.'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
    END IF;
    cur := prev.note;
  END IF;
  -- The frozen copy is the note as it stands, character for character.
  IF NEW.replaces_note IS DISTINCT FROM coalesce(cur, '') THEN
    RAISE EXCEPTION 'LVRF: research_result_note_corrections: The note it replaces is not the note as it stands now; reload and correct the current note.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
  END IF;
  IF lvrf_norm_text(NEW.note) = lvrf_norm_text(cur) THEN
    RAISE EXCEPTION 'LVRF: research_result_note_corrections: The corrected note is the same as the note it replaces.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_result_note_corrections_guard';
  END IF;
  NEW.corrected_at := now();
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_result_note_corrections_guard ON research_result_note_corrections;
CREATE TRIGGER research_result_note_corrections_guard BEFORE INSERT ON research_result_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_result_note_correction_guard();
DROP TRIGGER IF EXISTS research_result_note_corrections_immutable ON research_result_note_corrections;
CREATE TRIGGER research_result_note_corrections_immutable BEFORE UPDATE ON research_result_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS research_result_note_corrections_audit ON research_result_note_corrections;
CREATE TRIGGER research_result_note_corrections_audit AFTER INSERT OR UPDATE ON research_result_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS research_result_note_corrections_no_delete ON research_result_note_corrections;
CREATE TRIGGER research_result_note_corrections_no_delete BEFORE DELETE ON research_result_note_corrections
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A reviewer''s note correction is on the record; a later correction replaces it, it is never deleted.');

CREATE OR REPLACE FUNCTION lvrf_research_result_review_final() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.review_state::text <> 'pending'
     AND (NEW.review_state IS DISTINCT FROM OLD.review_state OR NEW.review_note IS DISTINCT FROM OLD.review_note
          OR NEW.reviewed_by_person_id IS DISTINCT FROM OLD.reviewed_by_person_id OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at) THEN
    RAISE EXCEPTION 'LVRF: research_results: A reviewed result''s review is final; a wrong note is corrected by "Correct the reviewer''s note", never edited.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'research_results_review_final';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS research_results_review_final ON research_results;
CREATE TRIGGER research_results_review_final BEFORE UPDATE ON research_results
  FOR EACH ROW EXECUTE FUNCTION lvrf_research_result_review_final();

CREATE OR REPLACE FUNCTION lvrf_story_print_request_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  s record;
BEGIN
  SELECT sr.tenant_id, sr.payload_hash INTO s FROM story_records sr WHERE sr.id = NEW.story_record_id;
  IF NOT FOUND OR s.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'LVRF: story_print_requests: The story is not one of your company''s.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_print_requests_guard';
  END IF;
  IF NEW.payload_hash IS DISTINCT FROM s.payload_hash THEN
    RAISE EXCEPTION 'LVRF: story_print_requests: The print names a different hash from the story''s.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_print_requests_guard';
  END IF;
  IF lvrf_current_actor() IS NULL OR NEW.requested_by_person_id IS DISTINCT FROM lvrf_current_actor() THEN
    RAISE EXCEPTION 'LVRF: story_print_requests: A print is requested by the person printing, in their own name.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'story_print_requests_guard';
  END IF;
  NEW.requested_at := now();
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS story_print_requests_guard ON story_print_requests;
CREATE TRIGGER story_print_requests_guard BEFORE INSERT ON story_print_requests
  FOR EACH ROW EXECUTE FUNCTION lvrf_story_print_request_guard();
DROP TRIGGER IF EXISTS story_print_requests_immutable ON story_print_requests;
CREATE TRIGGER story_print_requests_immutable BEFORE UPDATE ON story_print_requests
  FOR EACH ROW EXECUTE FUNCTION lvrf_governance_act_is_final();
DROP TRIGGER IF EXISTS story_print_requests_audit ON story_print_requests;
CREATE TRIGGER story_print_requests_audit AFTER INSERT OR UPDATE ON story_print_requests
  FOR EACH ROW EXECUTE FUNCTION lvrf_audit();
DROP TRIGGER IF EXISTS story_print_requests_no_delete ON story_print_requests;
CREATE TRIGGER story_print_requests_no_delete BEFORE DELETE ON story_print_requests
  FOR EACH ROW EXECUTE FUNCTION lvrf_block_delete('A print request is on the record; it is never deleted.');

CREATE OR REPLACE FUNCTION lvrf_role_granted_not_future() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.granted_at IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.granted_at IS DISTINCT FROM OLD.granted_at)
     AND (NEW.granted_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN
    RAISE EXCEPTION 'LVRF: person_roles: A role can''t be granted later than today.'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'person_roles_granted_not_future';
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS person_roles_granted_not_future ON person_roles;
CREATE TRIGGER person_roles_granted_not_future BEFORE INSERT OR UPDATE ON person_roles
  FOR EACH ROW EXECUTE FUNCTION lvrf_role_granted_not_future();

-- 42. §46 commit 2 (LVRF_PLAN §46 items 7–10, D2, D3) — what a new run seals: payloadVersion 6.
-- ------------------------------------------------------------------
--   lvrf_case_chain stays byte-identical (D2: the same md5(prosrc)); version 6 is lvrf_case_chain_v6, its copy with two
--   changes: case.measurement (the outcome's actual_measured_at and verified_at, UTC dates, or null), and the forward
--   walk (D3): every offering entry reads from the current version of the offering its link names (superseded_by_id
--   followed to the head, lvrf_offering_head), with offering_id (the version read) and linked_offering_id (the row the
--   link names); a head that is retired reads withdrawn. The lock guard (section 32) calls the function for the run's
--   own payloadVersion, so a v4 or v5 run locks exactly as before.
CREATE OR REPLACE FUNCTION lvrf_offering_head(p_offering uuid) RETURNS uuid
LANGUAGE sql STABLE AS $$
  WITH RECURSIVE w(id) AS (
    SELECT p_offering
    UNION ALL
    SELECT o.superseded_by_id FROM w JOIN offerings o ON o.id = w.id WHERE o.superseded_by_id IS NOT NULL
  )
  SELECT w.id FROM w JOIN offerings o ON o.id = w.id WHERE o.superseded_by_id IS NULL LIMIT 1
$$;

CREATE OR REPLACE FUNCTION lvrf_case_chain_v6(p_outcome uuid) RETURNS jsonb
LANGUAGE sql STABLE AS $$
  WITH o AS (
    SELECT vo.id, vo.institution_id, vo.capability_id, bm.industry_measure_id AS entry_id
      FROM value_outcomes vo JOIN business_metrics bm ON bm.id = vo.business_metric_id WHERE vo.id = p_outcome
  )
  SELECT jsonb_build_object(
    -- CS-D2: every version of every hypothesis on the outcome, with its verdict as it reads now.
    'hypotheses', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'id', h.id, 'statement', h.statement, 'verdict', lvrf_hypothesis_verdict(h), 'post_hoc', h.post_hoc,
        'falsifier', jsonb_build_object('reference', h.falsifier_reference, 'value', trim_scale(h.reference_value)::text,
          'recorded_on', to_char(h.reference_recorded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), 'due', to_char(h.falsifier_due, 'YYYY-MM-DD'),
          'conditions', h.falsifier_conditions),
        'author', (SELECT full_name FROM persons WHERE id = h.author_person_id),
        'stated_on', to_char(h.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
        'superseded_by', h.superseded_by_id, 'supersession_reason', h.supersession_reason,
        'withdrawn', h.deleted_at IS NOT NULL, 'withdrawal_reason', h.retirement_reason,
        'lever', (SELECT jsonb_build_object('id', l.id, 'name', l.name, 'mechanism', l.mechanism, 'leading_indicator', l.leading_indicator,
            'citation', l.citation, 'status', l.status,
            -- O-D2a: the steward's proposal is the ratification; sealed beside the stored status (conflict 3).
            'ratification', jsonb_build_object('by', (SELECT full_name FROM persons WHERE id = l.proposed_by_person_id),
                                               'on', to_char(l.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')),
            'withdrawn', l.deleted_at IS NOT NULL,
            -- §46 item 8 (D3): the forward walk. The entry reads from the current version of the offering its link names,
            -- with both ids; the link withdrawn, or the current version retired, reads withdrawn.
            'offerings', coalesce((SELECT jsonb_agg(jsonb_build_object('offering_key', f.offering_key, 'name', f.name, 'basis', lo.basis,
                  'withdrawn', lo.retired_at IS NOT NULL OR f.deleted_at IS NOT NULL, 'offering_id', f.id, 'linked_offering_id', lo.offering_id)
                  ORDER BY f.offering_key, lo.id)
                FROM lever_offerings lo JOIN offerings f ON f.id = lvrf_offering_head(lo.offering_id) WHERE lo.value_lever_id = l.id), '[]'::jsonb))
          FROM value_levers l WHERE l.id = h.value_lever_id)
      ) ORDER BY h.created_at, h.id) FROM value_hypotheses h WHERE h.value_outcome_id = o.id), '[]'::jsonb),
    -- The offerings on the outcome's capability.
    'offerings', coalesce((SELECT jsonb_agg(jsonb_build_object('offering_key', f.offering_key, 'name', f.name, 'primary', oc.is_primary,
          'evidence_class', f.evidence_class, 'verification_source', f.verification_source,
          'withdrawn', f.deleted_at IS NOT NULL, 'offering_id', f.id, 'linked_offering_id', oc.offering_id) ORDER BY f.offering_key, oc.offering_id)
        FROM offering_capabilities oc JOIN offerings f ON f.id = lvrf_offering_head(oc.offering_id) WHERE oc.capability_id = o.capability_id), '[]'::jsonb),
    -- The current executive summary per lens on the account, with its place in its version chain (conflict 4).
    'summaries', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'lens', s.lens, 'body', s.body,
          'version', (WITH RECURSIVE back(id, sup) AS (SELECT s.id, s.supersedes_id UNION ALL SELECT p.id, p.supersedes_id FROM executive_summaries p JOIN back b ON p.id = b.sup)
                      SELECT count(*) FROM back),
          'author', (SELECT full_name FROM persons WHERE id = s.author_person_id), 'drafted_with_ai', s.drafted_with_ai, 'drafting_tool', s.drafting_tool,
          'written_on', to_char(s.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'), 'value_run_id', s.value_run_id) ORDER BY s.lens)
        FROM executive_summaries s WHERE s.institution_id = o.institution_id
         AND NOT EXISTS (SELECT 1 FROM executive_summaries n WHERE n.supersedes_id = s.id)), '[]'::jsonb),
    -- CS-D3: the pack entry itself and a SHA-256 of its fields; null where the metric rests on no entry.
    'pack_entry', (SELECT jsonb_build_object('id', m.id, 'name', m.name, 'unit', m.unit, 'direction', m.direction, 'definition', m.definition,
          'confounders', m.confounders, 'status', m.status, 'version', m.version,
          'fingerprint', encode(sha256(convert_to(jsonb_build_object('name', m.name, 'unit', m.unit, 'direction', m.direction, 'definition', m.definition,
              'why_it_pays', m.why_it_pays, 'addressable', m.addressable, 'addressable_reasoning', m.addressable_reasoning, 'confounders', m.confounders,
              'citation', m.citation, 'status', m.status, 'version', m.version)::text, 'UTF8')), 'hex'))
        FROM industry_measures m WHERE m.id = o.entry_id),
    -- CS-D4: the current reference-example marker, and every figure finding on the outcome.
    'marker', (SELECT jsonb_build_object('kind', k.kind, 'source_citation', k.source_citation, 'note', k.note,
          'marked_by', (SELECT full_name FROM persons WHERE id = k.marked_by_person_id), 'marked_on', to_char(k.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'))
        FROM reference_example_markers k WHERE k.institution_id = o.institution_id AND k.deleted_at IS NULL AND k.superseded_by_id IS NULL),
    'findings', coalesce((SELECT jsonb_agg(jsonb_build_object('field', ff.field, 'value', trim_scale(ff.value)::text, 'finding_text', ff.finding_text,
          'recorded_on', to_char(ff.recorded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ORDER BY ff.field, ff.id)
        FROM figure_findings ff WHERE ff.value_outcome_id = o.id), '[]'::jsonb),
    -- B3 (payloadVersion 5; §19): cost of delay as it reads now (the figure, or every reason it is refused).
    'cost_of_delay', lvrf_cost_of_delay(o.id),
    -- B4 (§14): the attribution method and the measure class, as stated at commit (null before B4, D1).
    'attribution', (SELECT jsonb_build_object('method', vo.attribution_method, 'class', vo.measure_class) FROM value_outcomes vo WHERE vo.id = o.id),
    -- §46 item 7: the measurement's dates, UTC, or null: the outcome's actual_measured_at and verified_at.
    'measurement', (SELECT jsonb_build_object('measured_on', to_char(vo.actual_measured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                                              'verified_on', to_char(vo.verified_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'))
                      FROM value_outcomes vo WHERE vo.id = o.id),
    -- B3: the plan to measure. The current head of each milestone of the engagement, on this outcome or on none, and the
    -- outcome's own committed measurement date. Nothing generated.
    'roadmap', jsonb_build_object(
      'promised_measured_on', (SELECT to_char(vo.promised_measured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') FROM value_outcomes vo WHERE vo.id = o.id),
      'milestones', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'due_on', to_char(m.due_on, 'YYYY-MM-DD'),
            'owner', m.owner_stated, 'planned_by', (SELECT full_name FROM persons WHERE id = m.planned_by_person_id), 'stage', m.stage, 'status', m.status,
            'slipped', EXISTS (SELECT 1 FROM roadmap_milestones a WHERE a.id = m.supersedes_id AND a.due_on <> m.due_on))
            ORDER BY m.due_on, m.id)
          FROM roadmap_milestones m JOIN value_outcomes vo ON vo.engagement_id = m.engagement_id AND vo.id = o.id
         WHERE (m.value_outcome_id IS NULL OR m.value_outcome_id = o.id)
           AND NOT EXISTS (SELECT 1 FROM roadmap_milestones s WHERE s.supersedes_id = m.id)), '[]'::jsonb)),
    -- B3 (§19 choice 1, ruling 5): per current hypothesis, the offerings linked to its lever, read only while the lever
    -- is current. A link under a withdrawn lever never appears on a case.
    'solutioning', coalesce((SELECT jsonb_agg(jsonb_build_object('hypothesis_id', h.id, 'lever_id', l.id, 'lever', l.name,
          'lever_current', (l.deleted_at IS NULL AND l.superseded_by_id IS NULL),
          'offerings', CASE WHEN l.deleted_at IS NULL AND l.superseded_by_id IS NULL THEN coalesce((
            SELECT jsonb_agg(jsonb_build_object('link_id', lo.id, 'offering', f.name, 'offering_key', f.offering_key, 'basis', lo.basis,
                     'evidence_class', f.evidence_class, 'verification_source', f.verification_source, 'evidence_access', f.evidence_access,
                     'linked_by', (SELECT full_name FROM persons WHERE id = lo.linked_by_person_id),
                     'linked_on', to_char(lo.linked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                     'withdrawn', f.deleted_at IS NOT NULL, 'offering_id', f.id, 'linked_offering_id', lo.offering_id) ORDER BY f.name, lo.id)
              FROM lever_offerings lo JOIN offerings f ON f.id = lvrf_offering_head(lo.offering_id)
             WHERE lo.value_lever_id = l.id AND lo.retired_at IS NULL), '[]'::jsonb) ELSE '[]'::jsonb END) ORDER BY h.created_at, h.id)
        FROM value_hypotheses h JOIN value_levers l ON l.id = h.value_lever_id
       WHERE h.value_outcome_id = o.id AND h.deleted_at IS NULL AND h.superseded_by_id IS NULL), '[]'::jsonb)
  ) FROM o
$$;

-- ------------------------------------------------------------------
-- 14. 2.0 item 4 — hardening manifest: what THIS run applied
-- ------------------------------------------------------------------
-- WHY: on 23 August five triggers sat DECLARED above and ABSENT from the
-- database for weeks, while the trigger count reconciled by coincidence
-- (see Verification below). The lesson was: compare lists, not totals.
-- hardening_manifest (db/schema.ts) is what makes that comparison possible
-- from SQL, going forward.
--
-- DERIVED, NOT ENUMERATED: this does not repeat any trigger name that was
-- already typed in a CREATE TRIGGER statement above, whether from the
-- `governed` loop, the `supersession_governed` loop, or one of the
-- individually-declared triggers in sections 5a/5b/5c/5d/8/9/10. It reads back
-- from information_schema.triggers — the same catalog the Verification
-- block below already treats as ground truth for the trigger count — which
-- by now, inside this same transaction, reflects every CREATE TRIGGER this
-- run just executed. A hand-maintained list here, or in a future checking
-- script, would be exactly the second, driftable declaration this feature
-- exists to prevent. DISTINCT collapses the per-event-manipulation rows
-- information_schema.triggers emits (see Verification below) down to one
-- row per (trigger, table), matching the manifest's unique constraint.
--
-- TRUNCATE, not append — the one exception to "no hard deletes on governed
-- objects" (CLAUDE.md rule 2) in this entire system, and it needs its
-- reason stated because every other table here forbids exactly this.
-- hardening_manifest's contract is "what hardening.sql applied, as of its
-- last run" — not history. A row surviving from a previous run, for a
-- trigger this file no longer declares, would be a false claim about the
-- present: that the database still needs to satisfy something it no longer
-- must. The manifest describes now, not a history of every run there ever
-- was, so it is truncated before every repopulation.
TRUNCATE hardening_manifest;

INSERT INTO hardening_manifest (trigger_name, table_name)
SELECT DISTINCT trigger_name, event_object_table
FROM information_schema.triggers
WHERE trigger_schema = 'public';

-- CONSEQUENCE: trigger count is unaffected by this section — stays 68.
-- hardening_manifest carries no triggers of its own (see the
-- "Known ungoverned tables" note above: no _audit, no _touch, no
-- _no_delete), so this section adds rows to a table, not triggers to the
-- count the Verification block checks below.

COMMIT;

-- ------------------------------------------------------------------
-- Verification
-- ------------------------------------------------------------------
-- A prior version of this comment reconciled 41 by arithmetic and declared
-- "no divergence" — the arithmetic matched production by coincidence while
-- five triggers below the loop (value_runs_audit, value_runs_touch,
-- value_runs_no_delete, record_documents_audit, record_documents_no_delete)
-- had never actually been applied. A count that reconciles is not proof the
-- right things are present. Do not re-derive a total here and trust it —
-- diff the SELECT below against the full list this file declares:
--
--   19 governed tables (0005 added 'offerings'; 0019 added
--   'industry_measures'; 0024 added 'institution_facts'; 0034 added
--   'institution_entities'; 0035 added 'value_levers'; 0036 added
--   'value_hypotheses', 'reference_example_markers') × 3 (_audit, _touch,
--   _no_delete) — 57
--   value_outcome_evidence_no_ai_actual, value_runs_locked_immutable — 2
--   5c: value_runs_audit, value_runs_touch, value_runs_no_delete,
--   record_documents_audit, record_documents_no_delete — 5
--   5d: assessments_no_simulated_attestor, evidence_no_simulated_attestor,
--   value_outcomes_no_simulated_attestor — 3
--   5e: <table>_supersession_sane × 20 (assessments, business_metrics,
--   capabilities, engagements, evidence, heartbeats, institutions,
--   offerings, persons, reflections, stewardship_returns, tenants,
--   value_outcomes, value_runs, industry_measures, institution_facts,
--   institution_entities, value_levers, value_hypotheses,
--   reference_example_markers) — 20
--   19: institution_entities_one_current (a deferred constraint trigger) — 1
--   20: lever_offerings_audit, lever_offerings_no_delete,
--   lever_offerings_steward_only, value_levers_steward_only — 4
--   22: value_hypotheses_guard, value_outcomes_verifier_not_author,
--   reference_example_markers_steward_only,
--   reference_example_markers_one_current (deferred),
--   executive_summaries_audit, executive_summaries_no_delete,
--   executive_summaries_guard — 7
--   23: account_person_links_audit, account_person_links_no_delete,
--   account_person_links_guard — 3
--   8: refusals_no_delete — 1
--   9: evidence_resolution_is_final — 1
--   10: research_results_audit, research_results_touch,
--   research_results_no_delete — 3
--   11: industries_audit, industries_no_delete — 2
--   12: industry_measure_exclusions_audit,
--   industry_measure_exclusions_no_delete — 2
--   13: capability_industry_measures_audit,
--   capability_industry_measures_no_delete — 2
--   15: person_credentials_no_delete, sessions_no_delete — 2
--   16: access_grants_audit, access_grants_no_delete,
--   access_grants_steward_only — 3
--   17: <t>_audit, <t>_no_delete for value_outcome_evidence,
--   offering_capabilities, person_roles, reflection_evidence — 8
--   18: research_prompts_audit, research_prompts_no_delete,
--   research_prompts_immutable — 3
--   25: evidence_form_guard, institution_facts_form_kept,
--   figure_checks_audit, figure_checks_no_delete, figure_checks_immutable,
--   figure_checks_guard — 6
--   26: value_outcome_evidence_guard, value_outcome_evidence_vendor_impact_only,
--   run_errata_audit, run_errata_no_delete, run_errata_immutable,
--   run_errata_steward_only — 6
--   27: governance_acts_audit, _no_delete, _immutable, _guard,
--   research_imports_audit, _no_delete, _immutable,
--   research_results_import_matches, and <t>_act_present on 18 tables
--   (deferred constraint triggers) — 26
--   28: customer_role_grants_guard, _audit, _no_delete, _act_present;
--   system_exercise_marks_guard, _immutable, _audit, _no_delete, _act_present — 9
--   29: figure_findings_guard, _immutable, _audit, _no_delete, _act_present — 5
--   30: evidence_final, value_outcome_evidence_about_guard — 2
--   37: business_metrics_basis_note_own — 1
--   38: person_credentials_needs_email, persons_email_rules — 2
--   39: story_records_guard, _audit, _no_delete, _act_present (section 27's loop) — 4
--   40: offerings_guard, capability_industry_measures_guard, and offerings_act_present and
--   capability_industry_measures_act_present (section 27's loop) — 4
--   41: pack_basis_note_corrections_guard, _immutable, _audit, _no_delete, _act_present (section 27's loop);
--   research_result_note_corrections' same five; research_results_review_final; story_print_requests_guard,
--   _immutable, _audit, _no_delete; person_roles_granted_not_future — 16
--   Total: 253 distinct triggers (237 before section 41: the two note corrections' ten, the final review, the story print's four and the role's date, +16; 233 before section 40: the catalog's two guards and two act checks, +4; 229 before section 39: story_records' four, +4; 227 before section 38: person_credentials_needs_email and persons_email_rules, +2; 226 before section 37: business_metrics_basis_note_own, +1; 210 before section 36: research_clearances' five, research_calls' four,
--   research_imports_call_matches, research_call_claims' four and research_process_refusals' two, +16; 209 before section 35: value_runs_hypothesis_current, +1; 204 before section 34: value_outcomes_spine_guard and outcome_withdrawals' four, +5;
--   186 before section 33: four tables × audit, no_delete, guard, act_present, and
--   record_documents guard and act_present, +18). (0024 took it 78 -> 82: institution_facts
--   _audit, _touch, _no_delete, _supersession_sane. 0027 took it 82 -> 84.
--   0029 took it 84 -> 87. Section 17, L16, took it 87 -> 95.
--   Section 18, Q4b (0031), took it 95 -> 98. 0034 (Q4h) took it 98 -> 102:
--   institution_entities _audit, _touch, _no_delete, _supersession_sane.
--   Section 19 took it 102 -> 103: institution_entities_one_current.
--   0035 (O1) took it 103 -> 111: value_levers' four, section 20's four.
--   0036 (O2) took it 111 -> 126: value_hypotheses' and
--   reference_example_markers' four each, section 22's seven.
--   0037 (W1 fix) took it 126 -> 129: section 23's three.
--   0039 (P1) took it 129 -> 135: section 25's six.
--   0040 (C1) took it 135 -> 141: section 26's six.
--   0041 (P2) took it 141 -> 167: section 27's twenty-six.
--   0043 (C3) took it 167 -> 176: section 28's nine.
--   0044 (C3b) took it 176 -> 181: section 29's five.
--   0045 (L41) took it 181 -> 183: section 30's two. 0046 (B1) took it 183 -> 185: industries_steward_only and
--   industries_act_present.)
--
-- 14's hardening_manifest table adds no entry to this arithmetic: it is a
-- new table, not a new trigger, and it deliberately carries none of its
-- own (see "Known ungoverned tables" above) — a _no_delete guard on the
-- table this file truncates and repopulates every run would make the
-- TRUNCATE in section 14 fail. Total stays 229.
--
-- Expect 368 rows here, read on a clone at §43 (360 before section 40: offerings_guard I and U, capability_industry_measures_guard I and U,
-- and the two _act_present I and U, +8; the 333 below predates sections 36 and 39 and was not updated by them. Was: 330 before section 38: person_credentials_needs_email I, persons_email_rules I and U, +3. 329 before section 37: business_metrics_basis_note_own U, +1. 328 before section 35: value_runs_hypothesis_current I, +1. 320 before section 34: value_outcomes_spine_guard U, outcome_withdrawals audit I+U, no_delete D,
-- guard I+U, act_present I+U, +8. 288 before section 33: +32, the four tables' audit I+U, no_delete D, guard I+U, act_present I+U
-- (7 each), and record_documents guard I+U and act_present I+U. 287 before section 32: value_runs_case_current U, +1. 284 before 0046: industries_act_present I+U, industries_steward_only I: +3. 281 before 0045; section 30 adds evidence_final I+U, the about guard I: +3. 274 before 0044; section 29 adds figure_findings guard I, immutable U, audit I+U,
-- no_delete D, act_present I+U: +7. 260 before 0043; section 28 adds customer_role_grants guard I+U, audit I+U, no_delete D,
-- act_present I+U, and system_exercise_marks guard I, immutable U, audit I+U, no_delete D, act_present I+U: +14):
-- information_schema.triggers emits one row per event
-- manipulation. Each governed table contributes 4 rows (2 + 1 + 1), ×19 = 76;
-- no_ai_actual fires on INSERT and UPDATE (+2), locked_immutable on UPDATE
-- (+1); value_runs's 5c triad contributes 4 (2 + 1 + 1); record_documents
-- contributes 3 (2 + 1); each 5d trigger fires on INSERT and UPDATE, ×3 (+6);
-- each 5e trigger fires on INSERT and UPDATE, ×18 (+36); refusals_no_delete
-- fires on DELETE only (+1); evidence_resolution_is_final fires on UPDATE
-- only (+1); research_results_audit fires on INSERT and UPDATE (+2),
-- research_results_touch on INSERT and UPDATE (+2, since Q4b), research_results_no_delete on
-- DELETE only (+1); industries_audit fires on INSERT and UPDATE (+2),
-- industries_no_delete on DELETE only (+1);
-- industry_measure_exclusions_audit fires on INSERT and UPDATE (+2),
-- industry_measure_exclusions_no_delete on DELETE only (+1);
-- capability_industry_measures_audit fires on INSERT and UPDATE (+2),
-- capability_industry_measures_no_delete on DELETE only (+1);
-- person_credentials_no_delete and sessions_no_delete on DELETE only (+2);
-- access_grants_steward_only and access_grants_audit on INSERT and UPDATE
-- (+4), access_grants_no_delete on DELETE only (+1); section 17's four
-- _audit triggers on INSERT and UPDATE (+8) and four _no_delete on DELETE
-- only (+4); research_prompts_audit on INSERT and UPDATE (+2),
-- research_prompts_no_delete on DELETE only (+1),
-- research_prompts_immutable on UPDATE only (+1).
-- 68 + 2 + 1 + 4 + 3 + 6 + 36 + 1 + 1 + 2 + 1 + 1 + 2 + 1 + 2 + 1 + 2 + 1 + 2 + 4 + 1 + 8 + 4 + 2 + 1 + 1 + 1 + 2 + 3 + 4 = 168 before 0036; 0036 adds the two governed tables (+8), their 5e triggers (+4) and section 22's (guard I+U, verifier U, marker steward_only I+U, one_current I+U, summaries audit I+U, no_delete D, guard I+U: +12) = 192; 0037's section 23 adds audit I+U, no_delete D, guard I+U: +5 = 197; 0039's section 25 adds evidence_form_guard I+U, institution_facts_form_kept U, figure_checks audit I+U, no_delete D, immutable U, guard I: +8 = 205; 0040's section 26 adds the link guard I+U, vendor_impact_only I, run_errata audit I+U, no_delete D, immutable U, steward_only I: +8 = 213; 0041's section 27 adds governance_acts audit I+U, no_delete D, immutable U, guard I, research_imports audit I+U, no_delete D, immutable U, research_results_import_matches I+U, and 18 _act_present I+U: +47 = 260 (the governed 68 and the 5e 36 include 0034's institution_entities and 0035's value_levers; then Q4b's research_results_touch on INSERT, +1; section 19's one_current on INSERT and UPDATE, +2; section 20's lever_offerings _audit on INSERT and UPDATE and _no_delete on DELETE, +3; section 20's two _steward_only triggers on INSERT and UPDATE, +4).
SELECT event_object_table AS tbl, trigger_name, event_manipulation
FROM information_schema.triggers
WHERE trigger_schema = 'public'
ORDER BY tbl, trigger_name;

-- Expect no UPDATE or DELETE for lvrf_app on these two tables.
SELECT table_name, privilege_type
FROM information_schema.table_privileges
WHERE grantee = 'lvrf_app' AND table_name IN ('audit_log','heartbeat_events')
ORDER BY table_name, privilege_type;
