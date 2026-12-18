#!/usr/bin/env bash
#
# Sign-in P3 — every /api route answers for the actor's tenant only.
# Local verification, dev Mac only.
#
#   ./scripts/verify_tenant_scope.sh
#
# Clone `lvrf_verifyp3` (make_clone: createdb -T lvrf, then db/ownership.sql), migrated to the
# latest and hardened, dropped on exit. Every address is a placeholder.
# Stop `npm run dev` first.
#
# Tenant A is the tenant of the first current vendor-staff person (in
# local lvrf, Skillsoft, which holds the data). Tenant B is created here,
# with one staff person, one account, one engagement and one industry.
# Both sign in; NO header is used — the session is the actor.
#
# The cases themselves are in verify_tenant_scope_cases.mjs, which this
# script runs once the server is up:
#   - COVERAGE GUARD: every route list_api_routes.mjs reads from the source
#     (all of /api except /api/health and /api/auth) must have a case, and
#     every case must be a real route;
#   - B against A's ids: the route's own not-found answer, and the SAME
#     request from A does not get it (so the row exists — only the tenant
#     differs); lists show B none of A's rows;
#   - ids of another tenant inside a request body: answered exactly as an
#     unknown id is;
#   - nothing written by B's requests (audit_log), no mismatch recorded as
#     a refusal, and every mismatch logged at warn with actor, tenant,
#     route and target id — and without the request body.

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
. scripts/lib/hypothesis.sh  # S1 (§20, D4): a hypothesis before every produce
. scripts/lib/acts.sh
EXPECT_TRIGGERS="$(grep -oE '^--   Total: [0-9]+ distinct triggers' db/hardening.sql | grep -oE '[0-9]+')"
[ -n "$EXPECT_TRIGGERS" ] || { echo "REFUSING: no 'Total: N distinct triggers' line in db/hardening.sql"; exit 1; }

LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac

VERIFY_DB=lvrf_verifyp3
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3087
LOG=/tmp/lvrf_p3_server.log
PASS=0; FAIL=0; SERVER_PID=""
ok()  { PASS=$((PASS + 1)); echo "  PASS  $*"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL  $*"; }
step() { echo; echo "==> $*"; }
cleanup() { [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true; sleep 1; dropdb --if-exists "$VERIFY_DB" 2>/dev/null || true; rm -f "$LOG"; }
. scripts/lib/finish.sh
trap finish EXIT
q() { psql -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -c "$1"; }

step "1. Typecheck, and the route list reads cleanly"
npx tsc -p tsconfig.json --noEmit && ok "server tsc" || bad "server tsc"
ROUTES="$(node scripts/list_api_routes.mjs)" && ok "list_api_routes: $(echo "$ROUTES" | wc -l | tr -d ' ') routes under requireActor" || { bad "list_api_routes refused"; exit 1; }

step "2. Clone, migrate to latest, harden"
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" && ok "cloned"
migrate_clone "$VERIFY_DB" > /dev/null && ok "migrated"
psql -v ON_ERROR_STOP=1 -q -d "$VERIFY_DB" -f db/hardening.sql > /dev/null 2>&1 && ok "hardened" || { bad "hardening failed"; exit 1; }
T="$(q "SELECT count(DISTINCT trigger_name) FROM information_schema.triggers WHERE trigger_schema = 'public'")"
[ "$T" = "$EXPECT_TRIGGERS" ] && ok "$T triggers (no migration in P3)" || bad "triggers $T (expected $EXPECT_TRIGGERS)"

step "3. Fixtures: tenant A (existing), tenant B (created)"
TS="$(date +%s)"
STAFF_A="$(q "SELECT id FROM persons WHERE tenant_id IS NOT NULL AND simulated = false AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY created_at LIMIT 1")"
TENANT_A="$(q "SELECT tenant_id FROM persons WHERE id = '$STAFF_A'")"
EMAIL_A="$(q "SELECT email FROM persons WHERE id = '$STAFF_A'")"
TENANT_B="$(q "INSERT INTO tenants (name) VALUES ('Tenant B (P3 verification $TS)') RETURNING id" | head -1)"
EMAIL_B="staff.b.$TS@tenant-b.example"
STAFF_B="$(q "INSERT INTO persons (tenant_id, full_name, email) VALUES ('$TENANT_B', 'Staff B (verification)', '$EMAIL_B') RETURNING id" | head -1)"
INST_B="$(q "INSERT INTO institutions (tenant_id, name) VALUES ('$TENANT_B', 'Account B (verification $TS)') RETURNING id" | head -1)"
CUST_B="$(q "INSERT INTO persons (institution_id, full_name, email) VALUES ('$INST_B', 'Customer B (verification)', 'customer.b.$TS@account-b.example') RETURNING id" | head -1)"
ENG_B="$(q "INSERT INTO engagements (tenant_id, institution_id, name, owner_person_id) VALUES ('$TENANT_B', '$INST_B', 'Engagement B (verification)', '$CUST_B') RETURNING id" | head -1)"
SLUG_B="tenant-b-only-$TS"
# B1: an industry is the steward's act, with its act, as on prod.
q "UPDATE tenants SET steward_person_id = '$STAFF_B' WHERE id = '$TENANT_B'" > /dev/null
IND_B="$(q "SELECT gen_random_uuid()" | head -1)"
printf "BEGIN;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\nINSERT INTO industries (id, tenant_id, name, slug) VALUES ('%s', '%s', 'Tenant B industry', '%s');\nINSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, actor_person_id, route) VALUES ('%s', 'add_industry', 'industries', '%s', '%s', 'POST /api/industries');\nCOMMIT;\n" "$STAFF_B" "$IND_B" "$TENANT_B" "$SLUG_B" "$TENANT_B" "$IND_B" "$STAFF_B" | psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" > /dev/null
# A live pack measure of tenant B's — a fixture, labelled as one in every
# text column, on the throwaway clone only.
MEASURE_OTHER="$(q "INSERT INTO industry_measures (tenant_id, industry_id, name, unit, direction, definition, why_it_pays, addressable, addressable_reasoning, confounders, citation)
  VALUES ('$TENANT_B', '$IND_B', 'Tenant B measure (verification)', 'count', 'increase', 'Verification fixture.', 'Verification fixture.', true, 'Verification fixture.', 'Verification fixture.', 'Verification fixture, not a source.') RETURNING id" | head -1)"
PW="verification-password-$TS"
HASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
q "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$STAFF_A', '$HASH', 'verify'), ('$STAFF_B', '$HASH', 'verify')" > /dev/null
# Band A deploy B: sign-in needs a current access grant. Name A's staff person the
# tenant's steward (if none) and grant them access — the steward's own
# grant, the bootstrap shape access_grants_steward_only allows.
q "UPDATE tenants SET steward_person_id = '$STAFF_A' WHERE id = (SELECT tenant_id FROM persons WHERE id = '$STAFF_A') AND steward_person_id IS NULL" > /dev/null
q "INSERT INTO access_grants (person_id, tenant_id, granted_by_person_id, reason) SELECT p.id, p.tenant_id, t.steward_person_id, 'Verification fixture grant' FROM persons p JOIN tenants t ON t.id = p.tenant_id WHERE p.id = '$STAFF_A'" > /dev/null
# And B's staff person, the same way, for tenant B.
q "UPDATE tenants SET steward_person_id = '$STAFF_B' WHERE id = (SELECT tenant_id FROM persons WHERE id = '$STAFF_B') AND steward_person_id IS NULL" > /dev/null
q "INSERT INTO access_grants (person_id, tenant_id, granted_by_person_id, reason) SELECT p.id, p.tenant_id, t.steward_person_id, 'Verification fixture grant' FROM persons p JOIN tenants t ON t.id = p.tenant_id WHERE p.id = '$STAFF_B'" > /dev/null

# Tenant A's rows, each the kind a route takes by id.
A1() { q "$1" | head -1; }
INST_A="$(A1 "SELECT id FROM institutions WHERE tenant_id = '$TENANT_A' AND NOT is_tenant_self AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY created_at")"
INST_A_NAME="$(q "SELECT name FROM institutions WHERE id = '$INST_A'")"
INST_A_UNCLASSIFIED="$(q "INSERT INTO institutions (tenant_id, name) VALUES ('$TENANT_A', 'Unclassified A (verification $TS)') RETURNING id" | head -1)"
CUST_A="$(A1 "SELECT id FROM persons WHERE institution_id = '$INST_A' AND NOT simulated AND deleted_at IS NULL ORDER BY created_at")"
EV_A="$(q "INSERT INTO evidence (evidence_form, institution_id, kind, summary, provenance, confidence, captured_by_person_id, about_institution_id) VALUES ('statement', '$INST_A', 'observation', 'System: Fact A (verification)', 'Verification fixture, not a source', 'low', '$STAFF_A', '$INST_A') RETURNING id" | head -1)"
FACT_A="$(q "INSERT INTO institution_facts (institution_id, kind, value_text, as_of, evidence_id, captured_by_person_id) VALUES ('$INST_A', 'system', 'Fact A (verification)', '2026-10-01', '$EV_A', '$STAFF_A') RETURNING id" | head -1)"
CAPNAME_A="$(A1 "SELECT name FROM capabilities WHERE institution_id = '$INST_A' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY created_at")"
ENG_A="$(A1 "SELECT e.id FROM engagements e WHERE e.tenant_id = '$TENANT_A' AND e.deleted_at IS NULL AND e.superseded_by_id IS NULL AND (SELECT count(*) FROM value_runs v WHERE v.engagement_id = e.id AND v.locked_at IS NOT NULL) >= 2 ORDER BY e.created_at")"
ENG_A_RETIRE="$(q "INSERT INTO engagements (tenant_id, institution_id, name, owner_person_id) VALUES ('$TENANT_A', '$INST_A', 'Retire target A (verification $TS)', '$CUST_A') RETURNING id" | head -1)"
RUN_A="$(A1 "SELECT id FROM value_runs WHERE engagement_id = '$ENG_A' AND locked_at IS NOT NULL AND deleted_at IS NULL ORDER BY run_number DESC")"
RUN_A2="$(A1 "SELECT id FROM value_runs WHERE engagement_id = '$ENG_A' AND locked_at IS NOT NULL AND deleted_at IS NULL AND id <> '$RUN_A' ORDER BY run_number DESC")"
OUTCOME_A="$(A1 "SELECT vo.id FROM value_outcomes vo JOIN engagements e ON e.id = vo.engagement_id WHERE e.id = '$ENG_A' AND vo.deleted_at IS NULL AND vo.superseded_by_id IS NULL ORDER BY vo.created_at")"
# C1: a current evidence link of OUTCOME_A, for the correct-support route.
LINKEV_A="$(A1 "SELECT evidence_id FROM value_outcome_evidence WHERE value_outcome_id = '$OUTCOME_A' AND withdrawn_at IS NULL ORDER BY evidence_id")"
# Uncommitted, so a commit reaches its committed_by check.
OUTCOME_A_OPEN="$(A1 "SELECT vo.id FROM value_outcomes vo JOIN institutions i ON i.id = vo.institution_id WHERE i.tenant_id = '$TENANT_A' AND vo.committed_at IS NULL AND vo.deleted_at IS NULL AND vo.superseded_by_id IS NULL ORDER BY vo.created_at")"
CAP_A="$(A1 "SELECT c.id FROM capabilities c JOIN institutions i ON i.id = c.institution_id WHERE i.tenant_id = '$TENANT_A' AND c.deleted_at IS NULL AND c.superseded_by_id IS NULL ORDER BY c.created_at")"
METRIC_A="$(A1 "SELECT bm.id FROM business_metrics bm JOIN institutions i ON i.id = bm.institution_id WHERE i.tenant_id = '$TENANT_A' AND NOT i.is_tenant_self AND bm.industry_measure_id IS NULL AND bm.deleted_at IS NULL AND bm.superseded_by_id IS NULL ORDER BY bm.created_at")"
METRIC_A_SELF="$(A1 "SELECT bm.id FROM business_metrics bm JOIN institutions i ON i.id = bm.institution_id WHERE i.tenant_id = '$TENANT_A' AND i.is_tenant_self AND bm.deleted_at IS NULL AND bm.superseded_by_id IS NULL ORDER BY bm.created_at")"
IND_A="$(A1 "SELECT id FROM industries WHERE tenant_id = '$TENANT_A' ORDER BY slug")"
SLUG_A="$(q "SELECT slug FROM industries WHERE id = '$IND_A'")"
# Q4c1b: a live pack entry of tenant A's, for the retire route's case — a
# fixture, labelled as one in every text column, on the throwaway clone only.
# Q4h: two pending account-research results of tenant A's (not-found
# fields, so accept needs no citation), for the account review routes' cases.
ARP_A="$(q "INSERT INTO research_prompts (tenant_id, institution_id, result_kind, phase, contract_version, template_version, prompt_text, prompt_sha256, generated_by_person_id)
  VALUES ('$TENANT_A', '$INST_A', 'institution_fact', 'entity', 1, 1, 'tenant scope fixture', encode(sha256(convert_to('tenant scope fixture', 'UTF8')), 'hex'), '$STAFF_A') RETURNING id" | head -1)"
# P2: results written by SQL after the cutover name an import (with its act); levers, links and
# markers written by SQL carry their acts (scripts/lib/acts.sh). Throwaway clone only.
IMP_A="$(newid)"
q "$(import_sql "$IMP_A" "$ARP_A" "$STAFF_A" '{"tenant scope fixture":true}')" > /dev/null
ARR_A="$(q "INSERT INTO research_results (tenant_id, result_kind, institution_id, field_name, found, not_found_reason, raw_response, research_query, query_as_executed, research_tool, parsed_by_person_id, prompt_id, contract_version, import_id)
  VALUES ('$TENANT_A', 'institution_fact', '$INST_A', 'entity', false, 'Verification fixture.', '{\"subject\":\"not_found\",\"item\":{\"kind\":\"entity\",\"reason\":\"Verification fixture.\"},\"ai_sourced\":false}'::jsonb, 'q', 'qe', 't', '$STAFF_A', '$ARP_A', 1, '$IMP_A') RETURNING id" | head -1)"
ARR_A2="$(q "INSERT INTO research_results (tenant_id, result_kind, institution_id, field_name, found, not_found_reason, raw_response, research_query, query_as_executed, research_tool, parsed_by_person_id, prompt_id, contract_version, import_id)
  VALUES ('$TENANT_A', 'institution_fact', '$INST_A', 'disclosure_regime', false, 'Verification fixture.', '{\"subject\":\"not_found\",\"item\":{\"kind\":\"disclosure_regime\",\"reason\":\"Verification fixture.\"},\"ai_sourced\":false}'::jsonb, 'q', 'qe', 't', '$STAFF_A', '$ARP_A', 1, '$IMP_A') RETURNING id" | head -1)"
MEASURE_A="$(q "INSERT INTO industry_measures (tenant_id, industry_id, name, unit, direction, definition, why_it_pays, addressable, addressable_reasoning, confounders, citation)
  VALUES ('$TENANT_A', '$IND_A', 'Tenant A measure (verification $TS)', 'count', 'increase', 'Verification fixture.', 'Verification fixture.', true, 'Verification fixture.', 'Verification fixture.', 'Verification fixture, not a source.') RETURNING id" | head -1)"
# O1: a lever on that entry and a link on it, for the lever routes' cases.
# Proposed and linked by tenant A's steward: the database refuses anyone
# else (value_levers_steward_only, lever_offerings_steward_only).
STEW_A="$(q "SELECT steward_person_id FROM tenants WHERE id = '$TENANT_A'")"
LEVER_A="$(newid)"
q "INSERT INTO value_levers (id, tenant_id, industry_measure_id, name, mechanism, leading_indicator, citation, proposed_by_person_id)
  VALUES ('$LEVER_A', '$TENANT_A', '$MEASURE_A', 'Tenant A lever (verification $TS)', 'Verification fixture.', 'Verification fixture.', 'Verification fixture, not a source.', '$STEW_A'); $(act_sql ratify value_levers "$LEVER_A" "$STEW_A" 'POST /api/industry-measures/:id/levers')" > /dev/null
LINK_A="$(newid)"
q "INSERT INTO lever_offerings (id, tenant_id, value_lever_id, offering_id, basis, linked_by_person_id)
  SELECT '$LINK_A', '$TENANT_A', '$LEVER_A', o.id, 'Verification fixture link.', t.steward_person_id FROM offerings o JOIN tenants t ON t.id = o.tenant_id
   WHERE o.tenant_id = '$TENANT_A' AND o.deleted_at IS NULL AND o.superseded_by_id IS NULL ORDER BY o.offering_key LIMIT 1; $(act_sql link lever_offerings "$LINK_A" "$STEW_A" 'POST /api/value-levers/:id/offerings')" > /dev/null
# The account OUTCOME_A belongs to (not necessarily INST_A), for the body-id case.
OUTCOME_A_INST="$(q "SELECT institution_id FROM value_outcomes WHERE id = '$OUTCOME_A'")"
MARKER_A="$(newid)"
q "INSERT INTO reference_example_markers (id, tenant_id, institution_id, kind, source_citation, note, marked_by_person_id)
  VALUES ('$MARKER_A', '$TENANT_A', '$INST_A', 'demonstration', 'Verification fixture citation.', 'Verification fixture marker.', '$STEW_A'); $(act_sql mark reference_example_markers "$MARKER_A" "$STEW_A" 'POST /api/institutions/:institutionId/reference-example')" > /dev/null
# W1 fix: tenant A's staff named analyst of record on A's account (the
# guard admits it: A's own staff, linked by A's staff).
APL_A="$(q "INSERT INTO account_person_links (tenant_id, institution_id, person_id, role, title, linked_by_person_id)
  VALUES ('$TENANT_A', '$INST_A', '$STAFF_A', 'analyst_of_record', 'Verification analyst of record', '$STAFF_A') RETURNING id" | head -1)"
# Tenant B's own lever and summary, for the body-id cases.
LEVER_B="$(newid)"
q "INSERT INTO value_levers (id, tenant_id, industry_measure_id, name, mechanism, leading_indicator, citation, proposed_by_person_id)
  SELECT '$LEVER_B', tenant_id, id, 'Tenant B lever (verification)', 'Verification fixture.', 'Verification fixture.', 'Verification fixture, not a source.', '$STAFF_B' FROM industry_measures WHERE id = '$MEASURE_OTHER'; $(act_sql ratify value_levers "$LEVER_B" "$STAFF_B" 'POST /api/industry-measures/:id/levers')" > /dev/null
SUMMARY_B="$(q "INSERT INTO executive_summaries (tenant_id, institution_id, lens, body, author_person_id, drafted_with_ai)
  VALUES ('$TENANT_B', '$INST_B', 'general', 'Tenant B summary, a verification fixture of sufficient length.', '$STAFF_B', false) RETURNING id" | head -1)"
RR_A="$(A1 "SELECT id FROM research_results WHERE tenant_id = '$TENANT_A' ORDER BY id")"
RR_A2="$(A1 "SELECT id FROM research_results WHERE tenant_id = '$TENANT_A' AND id <> '$RR_A' ORDER BY id")"
for v in STAFF_A TENANT_A TENANT_B STAFF_B INST_B CUST_B ENG_B IND_B MEASURE_OTHER INST_A INST_A_UNCLASSIFIED CUST_A CAPNAME_A FACT_A ENG_A ENG_A_RETIRE RUN_A RUN_A2 OUTCOME_A OUTCOME_A_OPEN CAP_A METRIC_A METRIC_A_SELF IND_A RR_A RR_A2 MEASURE_A LEVER_A LINK_A MARKER_A LEVER_B SUMMARY_B OUTCOME_A_INST APL_A EV_A ARR_A ARR_A2 LINKEV_A; do
  [ -n "${!v}" ] || { bad "fixture $v is empty"; exit 1; }
done
[ "$(q "SELECT count(*) FROM industries WHERE tenant_id = '$TENANT_B' AND slug = '$SLUG_A'")" = "0" ] || { bad "tenant B unexpectedly has slug $SLUG_A"; exit 1; }
ok "tenant A $TENANT_A (staff, account, engagement with 2 locked runs, outcome, capability, metrics, industry, research results)"
ok "tenant B $TENANT_B (staff, account, customer, engagement, industry); a measure of another tenant"

step "4. Server: development, header OFF — sessions only"
env -u LVRF_PUBLIC_ORIGIN NODE_ENV=development LVRF_ALLOW_ACTOR_HEADER=0 DATABASE_URL="$VERIFY_URL" PORT="$PORT" npx tsx server/index.ts > "$LOG" 2>&1 &
SERVER_PID=$!
for _ in $(seq 1 30); do curl -s -o /dev/null "http://127.0.0.1:$PORT/api/health" && break; sleep 0.5; done
curl -s "http://127.0.0.1:$PORT/api/health" | has '"actor_header":"off"' && ok "server up, actor_header off" || { bad "server did not start"; cat "$LOG"; exit 1; }

step "4b. A hypothesis of tenant A's, through the real routes (no guard switched off)"
# Signed in as A's staff (by session). The chain is built by the routes
# that build it in use: an account in A's pack industry, a capability, its
# claim on MEASURE_A (a pack entry with a direction), an outcome with a
# recorded baseline, the metric's pack basis, then the hypothesis itself,
# on LEVER_A. value_hypotheses_guard checks it like any other.
JAR_A="$(mktemp "${TMPDIR:-/tmp}/lvrf_p3_jar.XXXXXX")"
PA() {  # PATH BODY — as A; status in $CODE, body in $PA_OUT
  PA_OUT="$(curl -s -b "$JAR_A" -c "$JAR_A" -w '\n%{http_code}' -X POST -H 'content-type: application/json' -d "$2" "http://127.0.0.1:$PORT$1")"
  CODE="${PA_OUT##*$'\n'}"; PA_OUT="${PA_OUT%$'\n'*}"
}
pj() { node -e "console.log(JSON.parse(process.argv[1])$1)" "$PA_OUT"; }
PA /api/auth/login "{\"email\":\"$EMAIL_A\",\"password\":\"$PW\"}"; [ "$CODE" = "200" ] || { bad "A sign-in: $CODE $PA_OUT"; exit 1; }
OFFERING_KEY_A="$(q "SELECT offering_key FROM offerings WHERE tenant_id = '$TENANT_A' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY offering_key LIMIT 1")"
PA /api/account-inputs "{\"institution\":{\"name\":\"Tenant A hypothesis account (verification $TS)\",\"industry_slug\":\"$SLUG_A\",\"classification_note\":\"Verification: classified for the hypothesis fixture.\"},\"persons\":[{\"full_name\":\"Hypothesis owner (verification)\",\"email\":\"hyp.owner.$TS@account-a.example\",\"title\":\"Owner\"}]}"
[ "$CODE" = "201" ] || { bad "fixture account: $CODE $PA_OUT"; exit 1; }
INST_H="$(pj .institution_id)"; OWNER_H="$(pj .person_ids[0])"
PA "/api/institutions/$INST_H/offerings" "{\"offering_key\":\"$OFFERING_KEY_A\",\"capability_name\":\"Hypothesis capability (verification)\",\"owner_person_id\":\"$OWNER_H\",\"is_primary\":false,\"basis\":\"Verification: attached for the hypothesis fixture.\"}"
[ "$CODE" = "201" ] || { bad "fixture capability: $CODE $PA_OUT"; exit 1; }
CAP_H="$(pj .capability_id)"
PA "/api/capabilities/$CAP_H/industry-measures" "{\"industry_measure_id\":\"$MEASURE_A\",\"claim\":\"Verification: the capability claims the fixture entry.\"}"
[ "$CODE" = "201" ] || { bad "fixture claim: $CODE $PA_OUT"; exit 1; }
PA "/api/institutions/$INST_H/value-outcomes" "{\"engagement_name\":\"Hypothesis engagement (verification)\",\"engagement_owner_person_id\":\"$OWNER_H\",\"capability_name\":\"Hypothesis capability (verification)\",\"metric\":{\"name\":\"Hypothesis metric $TS\",\"unit\":\"count\",\"direction\":\"increase\",\"source_system\":\"verification system of record\",\"owner_person_id\":\"$OWNER_H\"},\"baseline_value\":0,\"baseline_measured_at\":\"2026-09-30T00:00:00Z\"}"
[ "$CODE" = "201" ] || { bad "fixture outcome: $CODE $PA_OUT"; exit 1; }
OUTCOME_H="$(pj .value_outcome_id)"; METRIC_H="$(pj .business_metric_id)"
PA "/api/business-metrics/$METRIC_H/pack-basis" "{\"industry_measure_id\":\"$MEASURE_A\",\"basis_note\":\"Verification: the fixture metric is the fixture entry.\"}"
[ "$CODE" = "201" ] || { bad "fixture pack basis: $CODE $PA_OUT"; exit 1; }
PA "/api/institutions/$INST_H/hypotheses" "{\"value_outcome_id\":\"$OUTCOME_H\",\"value_lever_id\":\"$LEVER_A\",\"statement\":\"Tenant A hypothesis, stated through the route for the checks.\",\"falsifier_reference\":\"baseline\",\"falsifier_due\":\"2030-01-01\",\"falsifier_conditions\":\"on the same population\"}"
[ "$CODE" = "201" ] || { bad "fixture hypothesis: $CODE $PA_OUT"; exit 1; }
HYP_A="$(pj .value_hypothesis_id)"
# C3: a customer-side role of A's, named through the steward's act (no SQL role inserts, even on a clone),
# from A's own evidence row: the revoke case's target.
q "UPDATE evidence SET citation_resolved = true, citation_resolved_by_person_id = '$STAFF_A', citation_resolved_at = now(), source_verified = true WHERE id = '$EV_A'; $(act_sql open_citation evidence "$EV_A" "$STAFF_A" 'POST /api/evidence/:id/open-citation')" > /dev/null  # L41-D6: a role's source is opened
PA "/api/institutions/$INST_A/customer-roles" "{\"person_id\":\"$CUST_A\",\"role\":\"metric_owner\",\"source_evidence_id\":\"$EV_A\",\"reason\":\"Verification: a role named for the tenant scope checks.\"}"
[ "$CODE" = "201" ] || { bad "fixture role grant: $CODE $PA_OUT"; exit 1; }
GRANT_A="$(pj .customer_role_grant_id)"
curl -s -b "$JAR_A" -o /dev/null -X POST -H 'content-type: application/json' -d '{}' "http://127.0.0.1:$PORT/api/auth/logout"; rm -f "$JAR_A"
[ "$(q "SELECT reference_value::text || '|' || (SELECT direction FROM industry_measures WHERE id = '$MEASURE_A') || '|' || author_person_id || '|' || lvrf_hypothesis_verdict(h) FROM value_hypotheses h WHERE id = '$HYP_A'")" = "0.0000|increase|$STAFF_A|open" ] \
  && ok "HYP_A $HYP_A stated by A through the route: reference 0 (recorded baseline), the entry's direction increase, verdict open" || { bad "HYP_A row"; exit 1; }
# B3 (§19): one of A's roadmap milestones, for the change route's case. Planned by A's staff, as themself (the guard).
MS_A="$(newid)"
q "SELECT set_config('lvrf.actor_person_id', '$STAFF_A', true); INSERT INTO roadmap_milestones (id, tenant_id, engagement_id, title, due_on, owner_stated, planned_by_person_id)
  VALUES ('$MS_A', '$TENANT_A', '$ENG_A', 'Tenant A milestone (verification $TS)', '2030-01-01', 'A owner (verification)', '$STAFF_A'); $(act_sql plan roadmap_milestones "$MS_A" "$STAFF_A" 'POST /api/engagements/:engagementId/milestones')" > /dev/null
[ "$(q "SELECT count(*) FROM roadmap_milestones WHERE id = '$MS_A'")" = "1" ] && ok "MS_A: a milestone of A, with its act" || { bad "MS_A"; exit 1; }
[ "$(q "SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal AND tgenabled <> 'O'")" = "0" ] && ok "no trigger is disabled on the clone" || bad "a disabled trigger"

# S2 (§21): tenant A's research-ai rows, for its cases: a pack prompt, the steward's clearance of that pack (with its
# act) and one sent call. SQL on the clone, as A's steward, in one transaction each (the act-present trigger holds).
PIND_A="$IND_A"
PROMPT_A="$(q "INSERT INTO research_prompts (tenant_id, industry_id, result_kind, contract_version, template_version, prompt_text, prompt_sha256, listed_measure_ids, listed_exclusion_ids, generated_by_person_id) VALUES ('$TENANT_A', '$IND_A', 'industry_measure', 4, 1, 'P3 fixture prompt (S2)', encode(sha256(convert_to('P3 fixture prompt (S2)', 'UTF8')), 'hex'), '{}', '{}', '$STEW_A') RETURNING id" | head -1)"
CLR_A="$(printf "BEGIN;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\nWITH k AS (INSERT INTO research_clearances (tenant_id, kind, industry_id, model, retention_class, disclosure_text, disclosure_sha256, reason, person_id) VALUES ('%s', 'clearance', '%s', 'claude-opus-5-5', 'standard', repeat('d', 120), encode(sha256(convert_to(repeat('d', 120), 'UTF8')), 'hex'), 'Verification fixture clearance (P3).', '%s') RETURNING id), a AS (INSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, actor_person_id, route) SELECT '%s', 'clear', 'research_clearances', id, '%s', 'POST /api/research-ai/industries/:industryId/clearances' FROM k) SELECT id FROM k;\nCOMMIT;\n" "$STEW_A" "$TENANT_A" "$PIND_A" "$STEW_A" "$TENANT_A" "$STEW_A" | psql -X -q -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" | grep -E '^[0-9a-f-]{36}$' | tail -1)"
CALL_A="$(printf "BEGIN;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\nINSERT INTO research_calls (tenant_id, kind, prompt_id, prompt_sha256, clearance_id, model, retention_class, settings, person_id) SELECT tenant_id, 'sent', id, prompt_sha256, '%s', 'claude-opus-5-5', 'standard', '{}'::jsonb, '%s' FROM research_prompts WHERE id = '%s' RETURNING id;\nCOMMIT;\n" "$STEW_A" "$CLR_A" "$STEW_A" "$PROMPT_A" | psql -X -q -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" | grep -E '^[0-9a-f-]{36}$' | tail -1)"
[ -n "$PROMPT_A" ] && [ -n "$CLR_A" ] && [ -n "$CALL_A" ] && ok "S2: A's pack prompt ${PROMPT_A:0:8}, its clearance ${CLR_A:0:8} and a sent call ${CALL_A:0:8}" || bad "S2 fixtures: '$PROMPT_A' '$CLR_A' '$CALL_A'"

step "5. The cases"
export PROMPT_A CLR_A CALL_A
# §43: tenant A's catalog rows, for the catalog routes' cases: an offering (a seeded draft), a claim on A's capability
# (a draft, by SQL on the clone; a claim's insert needs no act), and a pending catalog research result naming its
# offering prompt and import (with the import's act). Tenant B's own offering prompt, for the paste's body case.
OFF_A="$(A1 "SELECT id FROM offerings WHERE tenant_id = '$TENANT_A' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY offering_key")"
CLAIM_A="$(q "INSERT INTO capability_industry_measures (capability_id, industry_measure_id, claim, claimed_by_person_id) VALUES ('$CAP_A', '$MEASURE_A', 'Verification fixture: a claim for the tenant scope checks.', '$STAFF_A') RETURNING id" | head -1)"
OPROMPT_A="$(q "INSERT INTO research_prompts (tenant_id, result_kind, contract_version, template_version, prompt_text, prompt_sha256, generated_by_person_id)
  VALUES ('$TENANT_A', 'offering', 1, 1, 'tenant scope fixture (catalog)', encode(sha256(convert_to('tenant scope fixture (catalog)', 'UTF8')), 'hex'), '$STAFF_A') RETURNING id" | head -1)"
OIMP_A="$(newid)"
q "$(import_sql "$OIMP_A" "$OPROMPT_A" "$STAFF_A" '{"tenant scope fixture":"catalog"}')" > /dev/null
RRO_A="$(q "INSERT INTO research_results (tenant_id, result_kind, field_name, found, raw_response, research_query, query_as_executed, research_tool, parsed_by_person_id, prompt_id, contract_version, import_id)
  VALUES ('$TENANT_A', 'offering', 'verify_scope_offering', true, '{\"offering_key\":\"verify_scope_offering\"}'::jsonb, 'q', 'qe', 't', '$STAFF_A', '$OPROMPT_A', 1, '$OIMP_A') RETURNING id" | head -1)"
OPROMPT_B="$(q "INSERT INTO research_prompts (tenant_id, result_kind, contract_version, template_version, prompt_text, prompt_sha256, generated_by_person_id)
  VALUES ('$TENANT_B', 'offering', 1, 1, 'tenant scope fixture (catalog, B)', encode(sha256(convert_to('tenant scope fixture (catalog, B)', 'UTF8')), 'hex'), '$STAFF_B') RETURNING id" | head -1)"
for v in OFF_A CLAIM_A OPROMPT_A RRO_A OPROMPT_B; do [ -n "${!v}" ] || { bad "§43 fixture $v empty"; exit 1; }; done
ok "§43: A's offering ${OFF_A:0:8}, claim ${CLAIM_A:0:8}, catalog research result ${RRO_A:0:8}; B's catalog prompt ${OPROMPT_B:0:8}"
export OFF_A CLAIM_A RRO_A OPROMPT_B
# S7b (§27): a story of A's, issued by A's steward in its own transaction with its act, as the route does: sealed
# (the hash is the sha256 of its payload's text), on A's account, for internal use, at the stage its marker allows (a reference
# example's story is a reference story; section 39 refuses any other). Its payload is a fixture: the tenant cases read only that the row exists and whose it is.
STORY_A="$(printf "BEGIN;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\nWITH st AS (SELECT CASE WHEN EXISTS (SELECT 1 FROM reference_example_markers k WHERE k.institution_id = '%s' AND k.deleted_at IS NULL AND k.superseded_by_id IS NULL) THEN 'reference' ELSE 'decision' END AS stage), p AS (SELECT st.stage, jsonb_build_object('account', jsonb_build_object('id', '%s'), 'stage', st.stage, 'audience', 'internal', 'fixture', 'P3 tenant scope (S7b)') AS j FROM st), s AS (INSERT INTO story_records (tenant_id, institution_id, audience, stage, payload, payload_hash, issued_by_person_id) SELECT '%s', '%s', 'internal', p.stage, j, encode(sha256(convert_to(j::text, 'UTF8')), 'hex'), '%s' FROM p RETURNING id), a AS (INSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, actor_person_id, route) SELECT '%s', 'issue', 'story_records', id, '%s', 'POST /api/institutions/:institutionId/stories' FROM s) SELECT id FROM s;\nCOMMIT;\n" "$STEW_A" "$INST_A" "$INST_A" "$TENANT_A" "$INST_A" "$STEW_A" "$TENANT_A" "$STEW_A" | psql -X -q -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" | grep -E '^[0-9a-f-]{36}$' | tail -1)"
[ -n "$STORY_A" ] && ok "S7b: A's story ${STORY_A:0:8}, issued by A's steward with its act" || bad "S7b fixture story: '$STORY_A'"
export STORY_A
export BASE="http://127.0.0.1:$PORT" VERIFY_DB LOG PW EMAIL_A EMAIL_B TS
export STAFF_A TENANT_A TENANT_B STAFF_B INST_B CUST_B ENG_B IND_B SLUG_B MEASURE_OTHER INST_A INST_A_NAME INST_A_UNCLASSIFIED CUST_A CAPNAME_A FACT_A
export MS_A ENG_A ENG_A_RETIRE RUN_A RUN_A2 OUTCOME_A OUTCOME_A_OPEN CAP_A METRIC_A METRIC_A_SELF IND_A SLUG_A RR_A RR_A2 MEASURE_A LEVER_A LINK_A HYP_A MARKER_A LEVER_B SUMMARY_B OUTCOME_A OUTCOME_A_INST APL_A EV_A ARR_A ARR_A2 LINKEV_A GRANT_A
export ROUTES
if node scripts/verify_tenant_scope_cases.mjs; then CASES_OK=1; else CASES_OK=0; fi
# The driver prints its own PASS/FAIL lines and a final count line.

step "5c. The misstated-finding errata, two tenants (Brad, 14 Nov 2026): B's misstated run never reaches A"
# A real negative case on the clone. Each tenant gets a locked run whose sealed F3 calls an absent verifier "synthetic":
# produce-run is broken back to its pre-fix line (absence sealed as synthetic, as prod's old runs were), each run is
# produced and locked through the routes by its own tenant's staff, and the file is restored. Then A's dry run must not
# list B's run, and A's batch must record A's errata only. Under the tenant filter removed from the dry run's query, both
# must fail: that filter is what keeps them apart.
PRODUCE=server/routes/produceRun.ts; CREDIT=server/routes/creditAndMarks.ts
B5="$(mktemp -d "${TMPDIR:-/tmp}/lvrf_p3_5c.XXXXXX")"; cp "$PRODUCE" "$B5/produceRun.ts"; cp "$CREDIT" "$B5/creditAndMarks.ts"
restore5c() { for f in "$PRODUCE" "$CREDIT"; do [ -f "$B5/$(basename "$f")" ] && { cmp -s "$B5/$(basename "$f")" "$f" || cp "$B5/$(basename "$f")" "$f"; }; done; true; }
cleanup() { restore5c; stop_port "$PORT"; [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true; sleep 1; dropdb --if-exists "$VERIFY_DB" 2>/dev/null || true; rm -f "$LOG"; }
# stop_port and by_port are scripts/lib/ports.sh's (sourced by finish.sh): a listener is stopped only if it is this script's own.
restart() {
  stop_port "$PORT"; [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true; sleep 1
  env -u LVRF_PUBLIC_ORIGIN NODE_ENV=development LVRF_ALLOW_ACTOR_HEADER=0 DATABASE_URL="$VERIFY_URL" PORT="$PORT" npx tsx server/index.ts > "$LOG" 2>&1 < /dev/null &
  SERVER_PID=$!
  for _ in $(seq 1 40); do curl -s -o /dev/null "http://127.0.0.1:$PORT/api/health" && return 0; sleep 0.5; done
  bad "server did not restart: $(tail -3 "$LOG")"; exit 1
}
brk() {  # FILE OLD NEW
  python3 - "$1" "$2" "$3" <<'PYB'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) == 1, a; open(p, 'w').write(s.replace(a, b))
PYB
}
JAR="$(mktemp "${TMPDIR:-/tmp}/lvrf_p3_jar5c.XXXXXX")"
AS() {  # EMAIL — sign in by session
  rm -f "$JAR"; PA /api/auth/login "{\"email\":\"$1\",\"password\":\"$PW\"}"; [ "$CODE" = "200" ] || { bad "sign-in as $1: $CODE $PA_OUT"; exit 1; }
}
JAR_A="$JAR"
GA() { PA_OUT="$(curl -s -b "$JAR" -w '\n%{http_code}' "http://127.0.0.1:$PORT$1")"; CODE="${PA_OUT##*$'\n'}"; PA_OUT="${PA_OUT%$'\n'*}"; }
EVBASE() { printf '{"kind":"public_filing","provenance":"Fixture source for: %s (not a source)","summary":"%s","supports":"baseline","confidence":"medium","source_verified":false,"ai_sourced":false,"simulated":false,"about":"account","evidence_form":"quote","quote_text":"Verification fixture quote, not a source.","how_read":"Verification fixture: read from the fixture quote as written."}' "$1" "$1"; }
mk_run() {  # ENGAGEMENT LABEL -> RUN (produced and locked by the signed-in tenant's steward)
  HYP_COOKIE="$JAR" state_hypothesis "$1" || bad "S1: no hypothesis stated on $1"  # as the signed-in steward
  PA "/api/engagements/$1/produce-run" "{\"banner_title\":\"OUTSIDE-IN HYPOTHESIS\",\"note\":\"Verification: $2, absence sealed as synthetic (5c).\",\"source_fixture\":\"p3_misstated_fixture\"}"
  [ "$CODE" = "201" ] || { bad "$2: produce -> $CODE $PA_OUT"; exit 1; }
  RUN="$(pj .value_run_id)"
  PA "/api/value-runs/$RUN/lock" '{"lock_reason":"Verification: locked for the misstated-finding tenant case."}'
  [ "$CODE" = "200" ] || { bad "$2: lock -> $CODE $PA_OUT"; exit 1; }
}
brk "$PRODUCE" "        committerSynthetic = false;
        committerName = null;" "        committerSynthetic = true;
        committerName = null;"
brk "$PRODUCE" "        verifierSynthetic = false;
        verifierName = null;" "        verifierSynthetic = true;
        verifierName = null;"
brk "$PRODUCE" "        verifierAbsent: verifierName === null," "        verifierAbsent: false,"
restart
# Tenant A: the hypothesis fixture's engagement (4b), with a published baseline.
AS "$EMAIL_A"
ENG_H="$(q "SELECT engagement_id FROM value_outcomes WHERE id = '$OUTCOME_H'")"
PA "/api/value-outcomes/$OUTCOME_H/evidence" "$(EVBASE 'Tenant A baseline (5c fixture)')"; [ "$CODE" = "201" ] || { bad "A baseline: $CODE $PA_OUT"; exit 1; }
mk_run "$ENG_H" "tenant A"; RUN_MA="$RUN"
# Tenant B: one offering of its own (B's fixtures are written on the clone, as above), then a capability, an outcome
# with a published baseline, a run and its lock, all through the routes as B's staff.
OFF_B="offering-b-$TS"
q "INSERT INTO offerings SELECT (jsonb_populate_record(NULL::offerings, to_jsonb(o) || jsonb_build_object('id', gen_random_uuid(), 'tenant_id', '$TENANT_B', 'offering_key', '$OFF_B', 'name', 'Offering B (verification)', 'steward_person_id', '$STAFF_B'))).* FROM offerings o WHERE o.tenant_id = '$TENANT_A' AND o.deleted_at IS NULL AND o.superseded_by_id IS NULL ORDER BY o.offering_key LIMIT 1" > /dev/null
AS "$EMAIL_B"
PA "/api/institutions/$INST_B/offerings" "{\"offering_key\":\"$OFF_B\",\"capability_name\":\"Capability B (verification)\",\"owner_person_id\":\"$CUST_B\",\"is_primary\":false,\"basis\":\"Verification: attached for the 5c fixture.\"}"
[ "$CODE" = "201" ] || { bad "B capability: $CODE $PA_OUT"; exit 1; }
PA "/api/institutions/$INST_B/value-outcomes" "{\"engagement_name\":\"Engagement B5c (verification)\",\"engagement_owner_person_id\":\"$CUST_B\",\"capability_name\":\"Capability B (verification)\",\"metric\":{\"name\":\"Metric B $TS\",\"unit\":\"count\",\"direction\":\"increase\",\"source_system\":\"verification system of record\",\"owner_person_id\":\"$CUST_B\"},\"baseline_value\":0,\"baseline_measured_at\":\"2026-09-30T00:00:00Z\"}"
[ "$CODE" = "201" ] || { bad "B outcome: $CODE $PA_OUT"; exit 1; }
OUTCOME_B="$(pj .value_outcome_id)"; ENG_B5="$(pj .engagement_id)"
PA "/api/value-outcomes/$OUTCOME_B/evidence" "$(EVBASE 'Tenant B baseline (5c fixture)')"; [ "$CODE" = "201" ] || { bad "B baseline: $CODE $PA_OUT"; exit 1; }
mk_run "$ENG_B5" "tenant B"; RUN_MB="$RUN"
restore5c; restart
cmp -s "$B5/produceRun.ts" "$PRODUCE" && ok "produce-run restored byte-identical; the server restarted on it" || bad "produce-run differs after restore"
MIS() { q "SELECT count(*) FILTER (WHERE code = 'F3') || '|' || count(*) FROM lvrf_misstated_findings('$1')"; }
[ "$(q "SELECT tenant_id FROM value_runs WHERE id = '$RUN_MA'")|$(q "SELECT tenant_id FROM value_runs WHERE id = '$RUN_MB'")" = "$TENANT_A|$TENANT_B" ] \
  && [ "$(MIS "$RUN_MA" | cut -d'|' -f1)" = "1" ] && [ "$(MIS "$RUN_MB" | cut -d'|' -f1)" = "1" ] \
  && ok "A's run ${RUN_MA:0:8} and B's run ${RUN_MB:0:8}, each locked by its tenant's steward, each sealing an absent verifier as synthetic (F3 misstated)" || bad "the 5c runs: A $(MIS "$RUN_MA"), B $(MIS "$RUN_MB")"
CHECK5C() {  # LABEL -> sets OK5C=1 when both hold: A's dry run lists no run of B's; A's batch records A's errata only
  OK5C=1
  AS "$EMAIL_A"; GA /api/errata/misstated-findings
  local acount; acount="$(pj .count)"
  if [ "$CODE" = "200" ] && [ "$(pj ".errata.some(e=>e.run_id==='$RUN_MB')")" = "false" ] && [ "$(pj ".errata.some(e=>e.run_id==='$RUN_MA')")" = "true" ]; then echo "  ...$1: A's dry run lists A's run and not B's ($acount)"; else OK5C=0; echo "  ...$1: A's dry run lists B's run ${RUN_MB:0:8} (or not A's): $(printf '%s' "$PA_OUT" | head -c 200)"; fi
  local before_b; before_b="$(q "SELECT count(*) FROM run_errata WHERE value_run_id = '$RUN_MB'")"
  PA /api/errata/misstated-findings "{\"expected_count\":${acount:-0},\"reason\":\"Verification: A records its own misstated findings (5c).\"}"
  local code="$CODE" onb; onb="$(q "SELECT count(*) FROM run_errata WHERE value_run_id = '$RUN_MB'")"
  if [ "$code" = "201" ] && [ "$onb" = "$before_b" ] && [ "$(q "SELECT count(*) FROM run_errata x JOIN value_runs r ON r.id = x.value_run_id WHERE x.kind = 'misstated_finding' AND x.tenant_id = '$TENANT_A' AND r.tenant_id <> '$TENANT_A'")" = "0" ]; then echo "  ...$1: A's batch -> 201, recording on A's runs only; none on B's"; else OK5C=0; echo "  ...$1: A's batch -> $code; errata on B's run $before_b -> $onb: $(printf '%s' "$PA_OUT" | head -c 200)"; fi
}
CHECK5C "clean"
[ "$OK5C" = "1" ] && ok "A's dry run lists A's run ${RUN_MA:0:8} and never B's ${RUN_MB:0:8}; A's batch records on A's runs only" || bad "the tenant case fails"
AS "$EMAIL_B"; GA /api/errata/misstated-findings
[ "$(pj ".errata.some(e=>e.run_id==='$RUN_MB')")|$(pj ".errata.some(e=>e.run_id==='$RUN_MA')")" = "true|false" ] && ok "  ...and B's dry run still lists B's run, untouched by A's batch, and not A's" || bad "  ...B's dry run: $(printf '%s' "$PA_OUT" | head -c 200)"
# The break: the tenant filter removed from the dry run's query. A's own run is recorded now, so A's dry run should
# read none; under the break it reads B's run, and A's batch is sent with that count.
brk "$CREDIT" "      WHERE r.tenant_id = \$1 AND r.deleted_at IS NULL AND r.locked_at IS NOT NULL" "      WHERE (\$1::uuid IS NOT NULL) AND r.deleted_at IS NULL AND r.locked_at IS NOT NULL"
restart
CHECK5C "under the break"
LANDED="$(q "SELECT count(*) FROM run_errata WHERE value_run_id = '$RUN_MB'")"
[ "$OK5C" = "0" ] && ok "BREAK: the tenant filter removed from the misstated dry run → caught: A's dry run lists B's run ${RUN_MB:0:8}" || bad "BREAK not caught: with the tenant filter removed, A still saw only its own"
[ "$LANDED" = "0" ] && echo "  INFO  under the break A's batch landed nothing on B's run: the database guard refused the cross-tenant erratum" \
  || echo "  INFO  under the break A's batch recorded $LANDED erratum/errata on B's run: the route's tenant filter is the only thing that stops it"
restore5c; restart
git diff --quiet -- "$CREDIT" && ok "  ...creditAndMarks.ts restored byte-identical" || bad "  ...creditAndMarks.ts differs"
AS "$EMAIL_A"; GA /api/errata/misstated-findings
[ "$(pj ".errata.some(e=>e.run_id==='$RUN_MB')")" = "false" ] && ok "  ...restored: A's dry run lists no run of B's again" || bad "  ...restored: A still sees B's run"
rm -f "$JAR"; rm -rf "$B5"

step "6. Unchanged"
T="$(q "SELECT count(DISTINCT trigger_name) FROM information_schema.triggers WHERE trigger_schema = 'public'")"
[ "$T" = "$EXPECT_TRIGGERS" ] && ok "trigger count unchanged ($T)" || bad "triggers: $T"

echo
echo "==> setup ${PASS} passed, ${FAIL} failed; cases $([ "$CASES_OK" = 1 ] && echo passed || echo FAILED)"
REACHED_TALLY=1
[ "$FAIL" -eq 0 ] && [ "$CASES_OK" = 1 ]
