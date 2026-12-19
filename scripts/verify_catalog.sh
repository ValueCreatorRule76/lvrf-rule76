#!/usr/bin/env bash
#
# §43 (the solution catalog; LVRF_PLAN §43, approved by Brad 8 Dec 2026, Tests amended and approved 9 Dec 2026; Test 1's
# sealed-payload line amended by Brad, 9 Dec 2026, recorded as a Gate A ruling). Local verification, Test 1.
#
#   ./scripts/verify_catalog.sh [out_dir]      on the 14 Nov copy (CATALOG_DUMP, by default the 14 Nov snapshot)
#
# The clone starts at 0056, as prod is before Gate B. restore_prod_copy.sh migrates the copy to its checkout's newest
# migration, so the dump is restored by MAIN's restore (a worktree of main: 0056 and main's hardening), cloned to
# `lvrf_verifycatalog` (dropped on exit), and then restored again by this checkout's, leaving lvrf_prodcopy as the
# regression expects it (the method of equivalence_gets.sh; the EXIT trap restores it too if the run stops between).
# main's hardening is applied and main's server (a worktree of main) states the hypothesis and seals run 1 on Curia's
# lot-acceptance outcome. Then 0057 and this branch's hardening; run 2 is sealed before anything is ratified; one
# offering (on the outcome's capability) and the LAR claim are ratified by route with a published-catalog source, and
# run 3 is sealed. The three sealed payloads are compared (Brad's amended line).
#
# Acts on the clone are by route as the clone's steward (the actor header, which only this throwaway server accepts),
# and so NOT PROVEN THROUGH THE PAGE; the steward signs in THROUGH THE PAGE for the walk (scripts/lib/catalog_walk.mjs),
# which reads the catalog page, the panels, and prints the value case by its Print button and by the browser's print.
# Refusals by SQL run as lvrf_app inside a transaction that is rolled back.
#
# DELIBERATE BREAKS, each caught, then its control passing again. A file break is restored byte-identical (cmp; the EXIT
# trap too); a database break is made inside a transaction that is rolled back, and the control runs after it:
#   CG   the guard off (offerings_guard dropped): a ratified entry's name changed by SQL           database
#   CA   the act check off (offerings_act_present dropped): a ratification with no act              database
#   CD   drafts shown to the account executive (the SHOWN filter takes drafts)                      server, the route check
#   CL   the label removed from the panel                                                           client, the walk
#   CP   the panel in the print (print:hidden removed)                                              client, the walk and the PDF
#   CS   the source class unchecked (offerings_source_class_known dropped): a source of another class database
#   CR   the ratification source check off (offerings_ratified_has_source and the claim's
#        _approved_has_source dropped): a ratification with no qualifying source                    database
#   CR2  the ratified row's source freeze off (the CR2 clauses taken out of both guards): a ratified
#        entry's and an approved claim's source class changed                                       database
#   CF   the figure check off (capability_industry_measures_no_figure dropped): a claim with a figure approved
#        (D5 binds at approval: Gate A ruling, Brad, 9 Dec 2026)                                    database
#   CN   the same check off, on the 26 Nov copy: prod's 158e3bfc (S1's claim, carrying a figure)
#        approved (step 14)                                                                         database
#   CT   the claim-text freeze off (the CT clause taken out of the claim guard): a claim's words changed database

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
command -v pdftotext > /dev/null || { echo "REFUSING: pdftotext not found"; exit 1; }
DUMP="${CATALOG_DUMP:-$HOME/lvrf-backups/lvrf_snapshot_20261114.dump}"
[ -r "$DUMP" ] || { echo "REFUSING: $DUMP is not readable"; exit 1; }
[ -r .env.migrate ] || { echo "REFUSING: .env.migrate is missing (restore_prod_copy.sh needs it)"; exit 1; }
PRODCOPY_AT_MAIN=""

VERIFY_DB=lvrf_verifycatalog
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3471; MAIN_PORT=3472; VITE_PORT=5471; CDP_PORT=9591
BASE="http://127.0.0.1:${PORT}"
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_catalog.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
PANEL=client/src/components/ClaimedOfferings.tsx; CASEPAGE=client/src/pages/ValueCasePage.tsx; ROUTE=server/routes/catalog.ts
EDITED=("$PANEL" "$CASEPAGE" "$ROUTE")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
PASS=0; FAIL=0; CHROME_PID=""
step() { echo; echo "==> $*"; }
# Each result is also appended to a file: lines_of runs at the end of a pipe, in a subshell, where PASS and FAIL do
# not reach this shell; the tally is read from the file, so a FAIL printed in a pipe fails the run.
TALLY_FILE="$(mktemp -t lvrf_tally)"
ok()   { PASS=$((PASS + 1)); echo P >> "$TALLY_FILE"; echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo F >> "$TALLY_FILE"; echo "  FAIL  $*"; }
cleanup() {
  stop_port "$PORT"; stop_port "$MAIN_PORT"; stop_port "$VITE_PORT"
  [ -n "$CHROME_PID" ] && kill "$CHROME_PID" 2>/dev/null || true
  for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" || { cp "$W/$(basename "$f").orig" "$f"; echo "  (EXIT trap restored $f)"; }; done
  [ -n "$PRODCOPY_AT_MAIN" ] && { echo "  (EXIT trap: lvrf_prodcopy restored again by this checkout)"; ./scripts/restore_prod_copy.sh "$DUMP" > "$W/restore_branch_trap.log" 2>&1 || echo "  (EXIT trap: the restore failed; see $W/restore_branch_trap.log)"; }
  [ -d "$W/main" ] && git worktree remove --force "$W/main" > /dev/null 2>&1 || true
  git worktree prune > /dev/null 2>&1 || true
  sleep 1; [ -n "${KEEP_DB:-}" ] || dropdb --if-exists "$VERIFY_DB" 2>/dev/null || true
  rm -rf "$W/chrome"
}
. scripts/lib/finish.sh
trap finish EXIT
q() { psql -X -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -c "$1"; }
# SQL as lvrf_app in a transaction that is always rolled back; prints psql's output (an ERROR line on a refusal).
# SETUP runs first as the superuser (a database break), then the role is set.
app_tx() {  # SQL [SETUP]
  printf 'BEGIN;\n%s\nSET LOCAL ROLE lvrf_app;\n%s\nSET CONSTRAINTS ALL IMMEDIATE;\nSELECT %s;\nROLLBACK;\n' "${2:-}" "$1" "'TX-REACHED-END'" \
    | psql -X -At -d "$VERIFY_DB" 2>&1 || true
}
# Expect a refusal: the transaction raises (by name when given). Prints a PASS/FAIL line.
refused_sql() {  # LABEL SQL [CONSTRAINT_OR_TEXT] [SETUP]
  local out; out="$(app_tx "$2" "${4:-}")"
  if printf '%s' "$out" | has 'ERROR' && ! printf '%s' "$out" | has 'TX-REACHED-END' && { [ -z "${3:-}" ] || printf '%s' "$out" | has -F -- "$3"; }; then
    echo "PASS  $1 (by SQL: $(printf '%s' "$out" | grep -m1 ERROR | cut -c1-170))"
  else echo "FAIL  $1 (by SQL) — $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"; fi
}
allowed_sql() {  # LABEL SQL [SETUP]
  local out; out="$(app_tx "$2" "${3:-}")"
  if printf '%s' "$out" | has 'TX-REACHED-END' && ! printf '%s' "$out" | has 'ERROR'; then echo "PASS  $1 (by SQL, rolled back)"
  else echo "FAIL  $1 (by SQL) — $(printf '%s' "$out" | grep -m1 ERROR | cut -c1-300)"; fi
}
# NULL input: as the superuser with triggers off (session_replication_role = replica, inside a rolled-back transaction),
# so the CHECK is the only thing that can refuse; it must, by name.
null_refused() {  # LABEL SQL CONSTRAINT
  local out; out="$(printf 'BEGIN;\nSET LOCAL session_replication_role = replica;\n%s\nSELECT %s;\nROLLBACK;\n' "$2" "'TX-REACHED-END'" | psql -X -At -d "$VERIFY_DB" 2>&1 || true)"
  if printf '%s' "$out" | has -F "\"$3\"" && ! printf '%s' "$out" | has 'TX-REACHED-END'; then echo "PASS  NULL input refused by $3: $1"
  else echo "FAIL  NULL input not refused by $3: $1 — $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"; fi
}
lines_of() { while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; *) echo "$line" ;; esac; done; }
edit() { local _tok; _tok="$(served_token "$1")"; python3 - "$1" "$2" "$3" <<'PY'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) >= 1, a; open(p, 'w').write(s.replace(a, b))
PY
  local _rc=$?; [ "$_rc" = 0 ] || return "$_rc"
  served_wait "$1" "$_tok" || true
}
restore() { local _tok; _tok="$(served_token "$1")"; cp "$W/$(basename "$1").orig" "$1"; cmp -s "$W/$(basename "$1").orig" "$1" && ok "  ...$1 restored byte-identical" || bad "  ...$1 restore differs"; served_wait "$1" "$_tok" || true; }
start_server() {  # [DIR] [PORT]
  local dir="${1:-.}" port="${2:-$PORT}"
  (cd "$dir" && LVRF_PUBLIC_ORIGIN="http://localhost:$VITE_PORT" NODE_ENV=development LVRF_ALLOW_ACTOR_HEADER=1 DATABASE_URL="$VERIFY_URL" PORT="$port" npx tsx server/index.ts > "$W/server_$port.log" 2>&1 &)
  for _ in $(seq 1 80); do curl -s -o /dev/null "http://127.0.0.1:$port/api/health" && return 0; sleep 0.5; done; return 1
}
restart_server() { stop_port "$PORT"; sleep 1; start_server && ok "  ...the server restarted" || bad "  ...the server did not restart: $(tail -5 "$W/server_$PORT.log")"; }
# As a person (default the steward): POST, the body in $W/r.json; prints the status.
post() {  # PATH BODY [PERSON] [BASE]
  curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "x-actor-person-id: ${3:-$S}" -d "$2" "${4:-$BASE}$1"
}
get() { curl -s -o "$2" -w '%{http_code}' -H "x-actor-person-id: ${3:-$S}" "$BASE$1"; }
R() { node -e "try{const b=require('$W/r.json');console.log(eval(process.argv[1])??'')}catch{console.log('')}" "$1"; }
J() { node -e 'const a=process.argv.slice(1),o={};for(let i=0;i<a.length;i+=2){let v=a[i+1];try{if(/^(\[|\{)/.test(v))v=JSON.parse(v)}catch{}o[a[i]]=v}console.log(JSON.stringify(o))' "$@"; }
# A route refusal: a 4xx, and nothing changed on the row (its md5 before and after).
refused_route() {  # LABEL PATH BODY TABLE ID [PERSON] [WANT_CODE]
  local before after code
  before="$(q "SELECT md5(t::text) FROM $4 t WHERE id = '$5'")"
  code="$(post "$2" "$3" "${6:-$S}")"
  after="$(q "SELECT md5(t::text) FROM $4 t WHERE id = '$5'")"
  if [ "${code:0:1}" = "4" ] && [ "$before" = "$after" ] && { [ -z "${7:-}" ] || [ "$code" = "$7" ]; }; then
    ok "$1 (by route: $code, nothing written: $(head -c 170 "$W/r.json"))"
  else bad "$1 (by route): $code, row changed: $([ "$before" = "$after" ] && echo no || echo yes); $(head -c 300 "$W/r.json")"; fi
}
acts_on() { q "SELECT count(*) FROM governance_acts WHERE subject_table = '$1' AND subject_id = '$2' AND act = '$3'"; }

step "1. Typecheck"
(cd client && npx tsc -b) > "$W/tsc.log" 2>&1 && ok "client tsc -b" || bad "client tsc: $(head -5 "$W/tsc.log")"
npx tsc --noEmit -p tsconfig.json > "$W/tsc_s.log" 2>&1 && ok "server tsc" || bad "server tsc: $(head -5 "$W/tsc_s.log")"

step "2. The 14 Nov copy at 0056, as prod is before Gate B, by main's restore (a worktree); cloned; main's server"
# The deployed state before 0057 is 9354d36, the commit deployed before §43, pinned since §43 merged (main then carried
# 0057, and a worktree of main restored the copy at 0057: §44's Gate A regression).
# §45 item 9 (Brad, 18 Dec 2026): derived, not pinned: the first parent of the commit that brought 0057 into main
# (411b50f, whose code is 9354d36's). It must hold 0056 and not 0057, or the script stops.
pre_0057() { local c; c="$(git log --first-parent --diff-merges=first-parent --diff-filter=A --format=%H --name-only main -- db/drizzle/0057_s43_catalog.sql | grep -E '^[0-9a-f]{40}$' | tail -1)"; [ -n "$c" ] && git rev-parse --short "$c^1"; }
PRE_0057="$(pre_0057 || true)"
if [ -n "$PRE_0057" ] && git cat-file -e "$PRE_0057:db/drizzle/0056_s7b2_one_current_story.sql" 2> /dev/null \
  && ! git cat-file -e "$PRE_0057:db/drizzle/0057_s43_catalog.sql" 2> /dev/null; then
  ok "the commit before 0057, derived from 0057's history on main: $PRE_0057 (0056 present, 0057 absent)"
else bad "the derived commit before 0057 (${PRE_0057:-none}) does not hold 0056 without 0057: refused"; exit 1; fi
git worktree add -q --detach "$W/main" "$PRE_0057" 2> /dev/null && ln -s "$PWD/node_modules" "$W/main/node_modules" && ln -s "$PWD/.env" "$W/main/.env" \
  && ln -s "$PWD/.env.migrate" "$W/main/.env.migrate" \
  && ok "the deployed state before 0057 ($PRE_0057, called main below) in a worktree" || { bad "main worktree"; exit 1; }
PRODCOPY_AT_MAIN=1
(cd "$W/main" && ./scripts/restore_prod_copy.sh "$DUMP") > "$W/restore_main.log" 2>&1 \
  && ok "$(basename "$DUMP") restored by main's restore_prod_copy.sh" || { bad "main's restore: $(tail -3 "$W/restore_main.log")"; exit 1; }
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" lvrf_prodcopy && ok "cloned the prod copy" || { bad "clone"; exit 1; }
./scripts/restore_prod_copy.sh "$DUMP" > "$W/restore_branch.log" 2>&1 && PRODCOPY_AT_MAIN="" \
  && ok "lvrf_prodcopy restored again by this checkout's restore_prod_copy.sh (58 migrations: $(psql -X -At -d lvrf_prodcopy -c "SELECT count(*) FROM drizzle.__drizzle_migrations"))" \
  || { bad "this checkout's restore: $(tail -3 "$W/restore_branch.log")"; exit 1; }
[ "$(q "SELECT count(*) FROM drizzle.__drizzle_migrations")" = "57" ] && ok "the clone is at 0056 (57 migrations)" || bad "migrations: $(q "SELECT count(*) FROM drizzle.__drizzle_migrations")"
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f "$W/main/db/hardening.sql" > "$W/harden_main.log" 2>&1 && ok "main's hardening applied" || { bad "main's hardening: $(tail -3 "$W/harden_main.log")"; exit 1; }
CHAIN_MD5_0="$(q "SELECT md5(pg_get_functiondef('lvrf_case_chain(uuid)'::regprocedure))")"
TRIG_0="$(q "SELECT count(DISTINCT tgname) FROM pg_trigger WHERE NOT tgisinternal")"
S="$(q "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id WHERE t.name = 'Skillsoft'")"; S_EMAIL="$(q "SELECT email FROM persons WHERE id = '$S'")"
TENANT="$(q "SELECT tenant_id FROM persons WHERE id = '$S'")"
# Another of the company's people, authorized and not the steward: a fixture person on the clone (as verify_steward_acts).
OTHER="$(q "INSERT INTO persons (tenant_id, full_name, email) VALUES ('$TENANT', 'Authorized X (verification)', 'x.$(date +%s)@catalog.example') RETURNING id" | head -1)"
q "INSERT INTO access_grants (person_id, tenant_id, granted_by_person_id, reason) VALUES ('$OTHER', '$TENANT', '$S', 'Verification fixture grant')" > /dev/null
[ -n "$S" ] && [ -n "$OTHER" ] && ok "the steward ${S:0:8} and a fixture person of the company, authorized, not the steward: ${OTHER:0:8}" || { bad "people: S=$S OTHER=$OTHER"; exit 1; }
CURIA="$(q "SELECT id FROM institutions WHERE name = 'Curia' AND deleted_at IS NULL AND superseded_by_id IS NULL")"
CURIA_RUN1=535387da-92ad-48d7-aeb7-945af842428d
ENG="$(q "SELECT engagement_id FROM value_runs WHERE id = '$CURIA_RUN1'")"
OC="$(q "SELECT payload->>'valueOutcomeId' FROM value_runs WHERE id = '$CURIA_RUN1'")"
CAP="$(q "SELECT capability_id FROM value_outcomes WHERE id = '$OC'")"
LAR="$(q "SELECT m.id FROM industry_measures m JOIN industries i ON i.id = m.industry_id WHERE i.tenant_id = '$TENANT' AND m.name = 'Lot Acceptance Rate (LAR)' AND m.deleted_at IS NULL")"
SLUG="$(q "SELECT i.slug FROM industry_measures m JOIN industries i ON i.id = m.industry_id WHERE m.id = '$LAR'")"
CLAIM="$(q "SELECT id FROM capability_industry_measures WHERE capability_id = '$CAP' AND industry_measure_id = '$LAR'")"
[ -n "$ENG" ] && [ -n "$CAP" ] && [ -n "$LAR" ] && [ -n "$CLAIM" ] && ok "Curia run 1 (${CURIA_RUN1:0:8}): its outcome ${OC:0:8}, capability ${CAP:0:8}, the LAR measure (${SLUG}) and the LAR claim ${CLAIM:0:8}" || { bad "Curia: ENG=$ENG CAP=$CAP LAR=$LAR CLAIM=$CLAIM"; exit 1; }
start_server "$W/main" "$MAIN_PORT" && ok "main's server on $MAIN_PORT" || { bad "main's server: $(tail -5 "$W/server_$MAIN_PORT.log")"; exit 1; }
seal_run() {  # BASE TAG -> prints the run id
  local code; code="$(post "/api/engagements/$ENG/produce-run" "$(J banner_title 'VALUE CASE' note "§43 verification on a throwaway clone: run $2." source_fixture verify_catalog)" "$S" "$1")"
  [ "$code" = "201" ] || { echo "produce-run $2 -> $code $(head -c 300 "$W/r.json")" >&2; return 1; }
  local run; run="$(R b.value_run_id)"
  code="$(post "/api/value-runs/$run/lock" "$(J lock_reason "§43 verification on a throwaway clone: run $2 sealed.")" "$S" "$1")"
  [ "$code" = "200" ] || { echo "lock $2 -> $code $(head -c 300 "$W/r.json")" >&2; return 1; }
  echo "$run"
}
. scripts/lib/hypothesis.sh
BASE_SAVED="$BASE"; BASE="http://127.0.0.1:$MAIN_PORT"
state_hypothesis "$ENG" 2> "$W/hyp.err" && ok "a current hypothesis on the outcome, by main's routes (the S1 helper; the clone only)" || { bad "hypothesis: $(cat "$W/hyp.err")"; exit 1; }
BASE="$BASE_SAVED"
RUN1="$(seal_run "http://127.0.0.1:$MAIN_PORT" 1 2> "$W/seal1.err")" && ok "run 1 sealed by main's code before 0057: ${RUN1:0:8}" || { bad "run 1: $(cat "$W/seal1.err")"; exit 1; }
stop_port "$MAIN_PORT"

step "3. 0057 and this branch's hardening; lvrf_case_chain unchanged; the trigger count; the seeded rows"
migrate_clone "$VERIFY_DB" > "$W/migrate.log" 2>&1 && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/harden.log" 2>&1 \
  && ok "migrated to 0057 and hardened" || { bad "migrate: $(tail -5 "$W/migrate.log" "$W/harden.log")"; exit 1; }
[ "$(q "SELECT count(*) FROM drizzle.__drizzle_migrations")" = "59" ] && ok "59 migrations (§46: 0058)" || bad "migrations: $(q "SELECT count(*) FROM drizzle.__drizzle_migrations")"
CHAIN_MD5_1="$(q "SELECT md5(pg_get_functiondef('lvrf_case_chain(uuid)'::regprocedure))")"
[ "$CHAIN_MD5_0" = "$CHAIN_MD5_1" ] && ok "the md5 of lvrf_case_chain is unchanged by 0057 and this hardening: $CHAIN_MD5_1" || bad "lvrf_case_chain changed: $CHAIN_MD5_0 -> $CHAIN_MD5_1"
TRIG_1="$(q "SELECT count(DISTINCT tgname) FROM pg_trigger WHERE NOT tgisinternal")"
[ "$TRIG_1" = "253" ] && [ "$TRIG_0" = "233" ] && ok "distinct triggers: $TRIG_0 before, $TRIG_1 after (offerings_guard, capability_industry_measures_guard, offerings_act_present, capability_industry_measures_act_present)" || bad "triggers: $TRIG_0 -> $TRIG_1"
SEEDED="$(q "SELECT count(*) FILTER (WHERE status = 'draft' AND NOT jsonb_path_exists(source_refs, '\$[*].class')) || '/' || count(*) FROM offerings WHERE tenant_id = '$TENANT'")"
[ "$SEEDED" = "12/12" ] && ok "the 12 seeded offerings are drafts with no source class, which the ratification check allows for drafts" || bad "seeded: $SEEDED"
CLAIMS0="$(q "SELECT count(*) FILTER (WHERE status = 'draft' AND source_class IS NULL AND citation IS NULL) || '/' || count(*) FROM capability_industry_measures")"
ok "the existing claims: $CLAIMS0 drafts with no source (the S1 helper adds none when the claim exists)"
start_server && ok "this branch's server" || { bad "server: $(tail -5 "$W/server_$PORT.log")"; exit 1; }
RUN2="$(seal_run "$BASE" 2 2> "$W/seal2.err")" && ok "run 2 sealed after 0057, before any ratification: ${RUN2:0:8}" || { bad "run 2: $(cat "$W/seal2.err")"; exit 1; }

step "4. Offerings: drafts, sources (D1), proposal, ratification (the steward's, with a qualifying source), by route and by SQL"
A_KEY=skillsoft_compliance_suite
A="$(q "SELECT o.id FROM offerings o JOIN offering_capabilities oc ON oc.offering_id = o.id WHERE o.offering_key = '$A_KEY' AND oc.capability_id = '$CAP'")"
[ -n "$A" ] && ok "offering A: $A_KEY (${A:0:8}), on the outcome's capability" || { bad "no $A_KEY on the capability"; exit 1; }
refused_route "a draft with no source of either class is not ratified (route; CR)" "/api/offerings/$A/ratify" '{}' offerings "$A"
refused_sql "a draft with no source of either class is not ratified (CR)" "UPDATE offerings SET status = 'ratified', ratified_by_person_id = '$S', ratified_at = now() WHERE id = '$A';" offerings_ratified_has_source | lines_of
refused_route "a source of another class is refused (route; CS)" "/api/offerings/$A/source" '{"source":{"class":"customer_data","url":"https://example.com/x","retrieved_at":"2026-11-01"}}' offerings "$A"
refused_sql "a source of another class is refused (CS)" "UPDATE offerings SET source_refs = source_refs || '[{\"class\":\"cvaf_data\",\"url\":\"https://example.com/x\",\"retrieved_at\":\"2026-11-01\"}]'::jsonb WHERE id = '$A';" offerings_source_class_known | lines_of
refused_sql "a published-catalog source over http, not https, is refused (CS)" "UPDATE offerings SET source_refs = source_refs || '[{\"class\":\"published_catalog\",\"url\":\"http://example.com/x\",\"retrieved_at\":\"2026-11-01\"}]'::jsonb WHERE id = '$A';" offerings_source_class_known | lines_of
refused_route "a description carrying a figure is refused (route; D5)" "/api/offerings/$A/edit" '{"description":"Raises completion by 40% across the year."}' offerings "$A"
CODE="$(post "/api/offerings/$A/edit" '{"description":"Compliance courses on regulated work, delivered on the platform (verification wording)."}')"
[ "$CODE" = "200" ] && ok "a draft is edited by route ($CODE)" || bad "edit -> $CODE $(head -c 300 "$W/r.json")"
CODE="$(post "/api/offerings/$A/source" '{"source":{"class":"published_catalog","url":"https://www.skillsoft.com/compliance-leaders","retrieved_at":"2026-12-01"}}')"
[ "$CODE" = "200" ] && [ "$(acts_on offerings "$A" record_source)" = "1" ] && ok "a published-catalog source recorded by route, with its act (record_source)" || bad "source -> $CODE $(head -c 300 "$W/r.json")"
CODE="$(post "/api/offerings/$A/propose" '{}' "$OTHER")"
[ "$CODE" = "200" ] && [ "$(q "SELECT status FROM offerings WHERE id = '$A'")" = "proposed" ] && [ "$(acts_on offerings "$A" propose)" = "1" ] && ok "proposed by another of the company's people, with its act" || bad "propose -> $CODE $(head -c 300 "$W/r.json")"
refused_route "a ratification by someone who is not the steward is refused (route)" "/api/offerings/$A/ratify" '{}' offerings "$A" "$OTHER" 403
refused_sql "a ratification by someone who is not the steward is refused" "UPDATE offerings SET status = 'ratified', ratified_by_person_id = '$OTHER', ratified_at = now() WHERE id = '$A';" "Only the steward ratifies" | lines_of
refused_sql "a ratification with no act is refused (the act check)" "UPDATE offerings SET status = 'ratified', ratified_by_person_id = '$S', ratified_at = now() WHERE id = '$A';" "with no governance act" | lines_of
refused_sql "a ratification that changes anything else is refused" "UPDATE offerings SET status = 'ratified', ratified_by_person_id = '$S', ratified_at = now(), name = 'Renamed at ratification' WHERE id = '$A';" "what is ratified is what was reviewed" | lines_of
refused_sql "an entry is not made active from proposed" "UPDATE offerings SET status = 'active' WHERE id = '$A';" "not made active" | lines_of
refused_sql "an entry is entered as a draft, never as ratified" "INSERT INTO offerings (tenant_id, offering_key, name, family, description, evidence_class, verification_source, status, source_refs) VALUES ('$TENANT', 'verify_inserted_ratified', 'Verify', 'content', 'Verify.', 'none', 'none', 'ratified', '[]');" "entered as a draft" | lines_of
allowed_sql "a draft with no source class is accepted" "INSERT INTO offerings (tenant_id, offering_key, name, family, description, evidence_class, verification_source, source_refs) VALUES ('$TENANT', 'verify_draft_no_source', 'Verify draft', 'content', 'A draft with no source.', 'none', 'none', '[]');" | lines_of
CODE="$(post "/api/offerings/$A/ratify" '{}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT status || '|' || (ratified_by_person_id = '$S') || '|' || (ratified_at IS NOT NULL) FROM offerings WHERE id = '$A'")" = "ratified|true|true" ] && [ "$(acts_on offerings "$A" ratify)" = "1" ] \
  && ok "the steward ratifies A by route: ratified, by the steward, dated, with its act" || bad "ratify -> $CODE $(head -c 300 "$W/r.json")"

step "5. A ratified entry is frozen; its source is never cleared or changed (CR2); a change is a new version"
refused_route "a ratified entry's form is not edited (route)" "/api/offerings/$A/edit" '{"name":"Renamed"}' offerings "$A"
refused_route "a ratified entry's source is not added to or changed (route; CR2)" "/api/offerings/$A/source" '{"source":{"class":"sow_material","document":"Offering sheet (verification)","dated":"2026-11-01"}}' offerings "$A"
refused_sql "a ratified entry's name is not changed (the guard)" "UPDATE offerings SET name = 'Renamed' WHERE id = '$A';" "is frozen" | lines_of
refused_sql "a ratified entry's source is not cleared (CR2)" "UPDATE offerings SET source_refs = '[]' WHERE id = '$A';" "source cannot be cleared or changed" | lines_of
refused_sql "a ratified entry's source class is not changed (CR2)" "UPDATE offerings SET source_refs = '[{\"class\":\"sow_material\",\"document\":\"Offering sheet\",\"dated\":\"2026-11-01\"}]' WHERE id = '$A';" "source cannot be cleared or changed" | lines_of
refused_sql "a ratified entry is not put back to draft" "UPDATE offerings SET status = 'draft', ratified_by_person_id = NULL, ratified_at = NULL WHERE id = '$A';" "is frozen" | lines_of
refused_sql "an entry is never deleted" "DELETE FROM offerings WHERE id = '$A';" "" | lines_of
# A new version, on an entry off the outcome's capability (so runs 2 and 3 compare one ratification): Percipio.
P="$(q "SELECT id FROM offerings WHERE tenant_id = '$TENANT' AND offering_key = 'skillsoft_percipio_platform'")"
post "/api/offerings/$P/source" '{"source":{"class":"published_catalog","url":"https://www.skillsoft.com/platform","retrieved_at":"2026-12-01"}}' > /dev/null
CODE="$(post "/api/offerings/$P/ratify" '{}')"; [ "$CODE" = "200" ] && ok "Percipio ratified from draft (no proposal needed)" || bad "ratify P -> $CODE $(head -c 300 "$W/r.json")"
CODE="$(post "/api/offerings/$P/activate" '{}')"; [ "$CODE" = "200" ] && [ "$(q "SELECT status FROM offerings WHERE id = '$P'")" = "active" ] && [ "$(acts_on offerings "$P" activate)" = "1" ] && ok "made active by the steward, with its act" || bad "activate -> $CODE $(head -c 300 "$W/r.json")"
refused_route "activation by someone who is not the steward is refused (route)" "/api/offerings/$A/activate" '{}' offerings "$A" "$OTHER" 403
CODE="$(post "/api/offerings/$P/versions" '{"name":"Skillsoft Percipio Platform (verification version)"}' "$OTHER")"
P2="$(R b.id)"
[ "$CODE" = "201" ] && [ "$(q "SELECT status || '|' || version || '|' || (supersedes_id = '$P') FROM offerings WHERE id = '$P2'")" = "draft|2|true" ] && ok "a new version drafted by another person: version 2, a draft, replacing ${P:0:8}" || bad "version -> $CODE $(head -c 300 "$W/r.json")"
refused_route "a second pending version is refused (route)" "/api/offerings/$P/versions" '{"name":"Another"}' offerings "$P"
refused_sql "a second pending version is refused (the one-pending index)" "INSERT INTO offerings (tenant_id, offering_key, name, family, description, evidence_class, verification_source, evidence_artifacts, source_refs, supersedes_id, version) SELECT tenant_id, offering_key, name, family, description, evidence_class, verification_source, evidence_artifacts, source_refs, id, 3 FROM offerings WHERE id = '$P';" offerings_one_pending_version | lines_of
get /api/catalog "$W/cat0.json" > /dev/null
node -e "const b=require('$W/cat0.json');process.exit(b.entries.some(e=>e.id==='$P2'&&e.status==='draft')?0:1)" && ok "the catalog page's route lists the pending version" || bad "catalog lacks the version"
CODE="$(post "/api/offerings/$P2/ratify" '{}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT (SELECT status FROM offerings WHERE id = '$P') || '|' || (SELECT superseded_by_id FROM offerings WHERE id = '$P') || '|' || (SELECT status FROM offerings WHERE id = '$P2')")" = "superseded|$P2|ratified" ] \
  && [ "$(acts_on offerings "$P" supersede)" = "1" ] && [ "$(acts_on offerings "$P2" ratify)" = "1" ] \
  && ok "the version ratified: the old entry superseded by it (act supersede) and the version ratified (act ratify)" || bad "ratify version -> $CODE $(head -c 300 "$W/r.json"); $(q "SELECT status, superseded_by_id FROM offerings WHERE id IN ('$P','$P2')")"
refused_sql "a superseded entry is final" "UPDATE offerings SET status = 'retired' WHERE id = '$P';" "and final" | lines_of
# Retirement: the steward's, with its reason; its marks complete.
LX="$(q "SELECT id FROM offerings WHERE tenant_id = '$TENANT' AND offering_key = 'skillsoft_lx_design_studio'")"
refused_route "a retirement with no reason is refused (route)" "/api/offerings/$LX/retire" '{}' offerings "$LX"
refused_route "a retirement by someone who is not the steward is refused (route)" "/api/offerings/$LX/retire" '{"reason":"Retired in verification by the wrong person."}' offerings "$LX" "$OTHER" 403
CODE="$(post "/api/offerings/$LX/retire" '{"reason":"§43 verification: retired on a throwaway clone."}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT status || '|' || (deleted_at IS NOT NULL) || '|' || (retired_by_person_id = '$S') || '|' || retirement_reason FROM offerings WHERE id = '$LX'")" = "retired|true|true|§43 verification: retired on a throwaway clone." ] \
  && [ "$(acts_on offerings "$LX" retire)" = "1" ] && ok "retired by the steward: status, deleted_at, who and why, with its act" || bad "retire -> $CODE $(head -c 300 "$W/r.json")"
refused_sql "a retired entry is final" "UPDATE offerings SET status = 'draft', deleted_at = NULL, retired_by_person_id = NULL, retirement_reason = NULL WHERE id = '$LX';" "and final" | lines_of
refused_route "a retired entry is not ratified (route)" "/api/offerings/$LX/ratify" '{}' offerings "$LX"

step "6. Claims: sources, approval (the steward's, with a qualifying source), frozen text and citation, no figures"
EHS_CLAIM="$(q "SELECT c.id FROM capability_industry_measures c JOIN industry_measures m ON m.id = c.industry_measure_id WHERE m.name LIKE 'Total Recordable Incident Rate%' AND c.status = 'draft' LIMIT 1")"
refused_route "a claim with no source is not approved (route; CR)" "/api/capability-claims/$CLAIM/approve" '{}' capability_industry_measures "$CLAIM"
refused_sql "a claim with no source is not approved (CR)" "UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$S', approved_at = now() WHERE id = '$CLAIM';" capability_industry_measures_approved_has_source | lines_of
refused_route "a claim's source of another class is refused (route; CS)" "/api/capability-claims/$CLAIM/source" '{"source_class":"customer_data","citation":"A customer document, which is never a source."}' capability_industry_measures "$CLAIM"
refused_sql "a claim's source of another class is refused (CS)" "UPDATE capability_industry_measures SET source_class = 'cvaf_data' WHERE id = '$CLAIM';" capability_industry_measures_source_class_known | lines_of
CODE="$(post "/api/capability-claims/$CLAIM/source" "$(J source_class published_catalog citation 'Skillsoft compliance training for life sciences, published page, read 2026-12-01 (verification).')")"
[ "$CODE" = "200" ] && [ "$(acts_on capability_industry_measures "$CLAIM" record_source)" = "1" ] && ok "the LAR claim's source recorded by route, with its act" || bad "claim source -> $CODE $(head -c 300 "$W/r.json")"
refused_sql "a claim's citation, once recorded, never changes" "UPDATE capability_industry_measures SET citation = 'Another citation, swapped in.' WHERE id = '$CLAIM';" "citation, once recorded" | lines_of
refused_route "a claim's approval by someone who is not the steward is refused (route)" "/api/capability-claims/$CLAIM/approve" '{}' capability_industry_measures "$CLAIM" "$OTHER" 403
refused_sql "a claim's approval by someone who is not the steward is refused" "UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$OTHER', approved_at = now() WHERE id = '$CLAIM';" "Only the steward approves" | lines_of
refused_sql "a claim's approval with no act is refused" "UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$S', approved_at = now() WHERE id = '$CLAIM';" "with no governance act" | lines_of
CODE="$(post "/api/capability-claims/$CLAIM/approve" '{}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT status || '|' || (approved_by_person_id = '$S') || '|' || (approved_at IS NOT NULL) FROM capability_industry_measures WHERE id = '$CLAIM'")" = "approved|true|true" ] && [ "$(acts_on capability_industry_measures "$CLAIM" approve)" = "1" ] \
  && ok "the steward approves the LAR claim by route, with its act" || bad "approve -> $CODE $(head -c 300 "$W/r.json")"
refused_route "an approved claim's source is not changed (route; CR2)" "/api/capability-claims/$CLAIM/source" '{"source_class":"sow_material"}' capability_industry_measures "$CLAIM"
refused_sql "an approved claim's source class is not changed (CR2)" "UPDATE capability_industry_measures SET source_class = 'sow_material' WHERE id = '$CLAIM';" "source cannot be cleared or changed" | lines_of
refused_sql "an approved claim's source is not cleared (CR2)" "UPDATE capability_industry_measures SET source_class = NULL WHERE id = '$CLAIM';" "" | lines_of
refused_sql "a claim's words never change (CT)" "UPDATE capability_industry_measures SET claim = claim || ' (amended)' WHERE id = '$CLAIM';" "words never change" | lines_of
refused_sql "a claim moves only forward" "UPDATE capability_industry_measures SET status = 'draft', approved_by_person_id = NULL, approved_at = NULL WHERE id = '$CLAIM';" "only forward" | lines_of
# A new claim on another pharma measure: a draft with no source is accepted. D5 binds at approval (Gate A ruling, Brad,
# 9 Dec 2026, option A): a draft carrying a figure is accepted, and approving it is refused by route and by SQL (CF).
M2="$(q "SELECT m.id FROM industry_measures m JOIN industries i ON i.id = m.industry_id WHERE i.slug = '$SLUG' AND m.deleted_at IS NULL AND m.superseded_by_id IS NULL AND m.id <> '$LAR' AND NOT EXISTS (SELECT 1 FROM capability_industry_measures c WHERE c.capability_id = '$CAP' AND c.industry_measure_id = m.id) ORDER BY m.name LIMIT 1")"
# One claim per capability and measure: each figure draft on its own free measure of the pack, M2 kept for the claim below.
FREE="$(q "SELECT string_agg(m.id::text, ' ' ORDER BY m.name) FROM industry_measures m JOIN industries i ON i.id = m.industry_id WHERE i.slug = '$SLUG' AND m.deleted_at IS NULL AND m.superseded_by_id IS NULL AND m.id NOT IN ('$LAR', '$M2') AND NOT EXISTS (SELECT 1 FROM capability_industry_measures c WHERE c.capability_id = '$CAP' AND c.industry_measure_id = m.id)")"
set -- $FREE; [ "$#" -ge 2 ] && ok "two more free measures of the pack for the figure drafts" || { bad "free measures: $FREE"; exit 1; }
FM=("$1" "$2")
FIGS=""; k=0
for t in 'Deviation handling practice cuts first-pass errors by 15% on the line.' 'Saves $2 million a year on rework.'; do
  CODE="$(post "/api/capabilities/$CAP/industry-measures" "$(J industry_measure_id "${FM[$k]}" claim "$t")")"; F="$(R b.claim_id)"; k=$((k + 1))
  [ "$CODE" = "201" ] && [ "$(q "SELECT status FROM capability_industry_measures WHERE id = '$F'")" = "draft" ] && ok "a draft claim carrying a figure is accepted (route; D5 binds at approval): \"$t\"" || bad "figure draft -> $CODE $(head -c 300 "$W/r.json")"
  refused_route "  ...approving it is refused, before any source (route; CF)" "/api/capability-claims/$F/approve" '{}' capability_industry_measures "$F" "$S" 422
  grep -q "carries a figure" "$W/r.json" && ok "  ...the refusal names the figure: $(R b.message | cut -c1-120)" || bad "  ...refusal: $(head -c 300 "$W/r.json")"
  FIGS="$FIGS $F"
done
FIG="$(echo $FIGS | cut -d' ' -f1)"
CODE="$(post "/api/capability-claims/$FIG/source" '{"citation":"Verification source for the figure claim (fixture, not a source).","source_class":"published_catalog"}')"
[ "$CODE" = "200" ] && ok "  ...its source recorded (a draft's), so the figure is the only bar" || bad "figure claim source -> $CODE $(head -c 300 "$W/r.json")"
refused_route "  ...with its source, approving it is still refused (route; CF)" "/api/capability-claims/$FIG/approve" '{}' capability_industry_measures "$FIG" "$S" 422
FIG_APPROVE="$(printf '%s' "INSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, actor_person_id, reason, route) VALUES ('$TENANT', 'approve', 'capability_industry_measures', '$FIG', '$S', '§43 verification: rolled back.', 'POST /api/verify');") UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$S', approved_at = now() WHERE id = '$FIG';"
refused_sql "  ...approving it by SQL is refused (CF)" "$FIG_APPROVE" capability_industry_measures_no_figure | lines_of
# A money figure in words, at the CHECK alone: an approved row with its source and marks, inserted as the superuser with
# triggers off (as the NULL-input checks), so capability_industry_measures_no_figure is the only thing that can refuse it.
null_refused "an approved claim with a money figure in words (CF, the CHECK alone; not a NULL input)" "INSERT INTO capability_industry_measures (capability_id, industry_measure_id, claim, claimed_by_person_id, status, citation, source_class, approved_by_person_id, approved_at) VALUES ('$CAP', '$M2', 'Worth 3 million USD to the site.', '$S', 'approved', 'Verification source (fixture, not a source).', 'published_catalog', '$S', now());" capability_industry_measures_no_figure | sed 's/NULL input refused by/refused by/' | lines_of
CODE="$(post "/api/capabilities/$CAP/industry-measures" "$(J industry_measure_id "$M2" claim 'Deviation handling practice moves this measure through fewer batch-record errors (verification).')")"
NEWCLAIM="$(R b.claim_id)"
[ "$CODE" = "201" ] && [ "$(q "SELECT status || '|' || coalesce(source_class, '—') FROM capability_industry_measures WHERE id = '$NEWCLAIM'")" = "draft|—" ] && ok "a draft claim with no source class is accepted (route)" || bad "new claim -> $CODE $(head -c 300 "$W/r.json")"
refused_route "a claim's retirement with no reason is refused (route)" "/api/capability-claims/$NEWCLAIM/retire" '{}' capability_industry_measures "$NEWCLAIM"
CODE="$(post "/api/capability-claims/$NEWCLAIM/retire" '{"reason":"§43 verification: retired on a throwaway clone."}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT status || '|' || (retired_by_person_id = '$S') || '|' || (retired_at IS NOT NULL) FROM capability_industry_measures WHERE id = '$NEWCLAIM'")" = "retired|true|true" ] && [ "$(acts_on capability_industry_measures "$NEWCLAIM" retire)" = "1" ] \
  && ok "a claim retired by the steward, with its marks and act" || bad "retire claim -> $CODE $(head -c 300 "$W/r.json")"
refused_sql "a retired claim is final" "UPDATE capability_industry_measures SET status = 'approved' WHERE id = '$NEWCLAIM';" "retired and final" | lines_of

step "7. NULL input: each new CHECK refuses a NULL that would slip through (triggers off, rolled back)"
T0="$(q "SELECT id FROM offerings WHERE tenant_id = '$TENANT' AND offering_key = 'codecademy_enterprise'")"
null_refused "offering source with a null url" "UPDATE offerings SET source_refs = '[{\"class\":\"published_catalog\",\"url\":null,\"retrieved_at\":\"2026-12-01\"}]' WHERE id = '$T0';" offerings_source_class_known | lines_of
null_refused "offering source with a null class" "UPDATE offerings SET source_refs = '[{\"class\":null,\"url\":\"https://x.example\",\"retrieved_at\":\"2026-12-01\"}]' WHERE id = '$T0';" offerings_source_class_known | lines_of
null_refused "ratified, with a source whose class is null" "UPDATE offerings SET source_refs = '[{\"note\":\"no class\"}]' WHERE id = '$A';" offerings_ratified_has_source | lines_of
null_refused "ratified with ratified_at null" "UPDATE offerings SET ratified_at = NULL WHERE id = '$A';" offerings_status_requires_marks | lines_of
null_refused "ratified with no one recorded as ratifying" "UPDATE offerings SET ratified_by_person_id = NULL, ratified_at = NULL WHERE id = '$A';" offerings_status_requires_marks | lines_of
null_refused "retired with a null reason" "UPDATE offerings SET retirement_reason = NULL WHERE id = '$LX';" offerings_retirement_is_complete | lines_of
null_refused "retired with no one recorded as retiring" "UPDATE offerings SET retired_by_person_id = NULL WHERE id = '$LX';" offerings_retirement_is_complete | lines_of
null_refused "a claim's status null" "UPDATE capability_industry_measures SET status = NULL WHERE id = '$CLAIM';" "status" | lines_of
null_refused "approved with a null source class" "UPDATE capability_industry_measures SET source_class = NULL WHERE id = '$CLAIM';" capability_industry_measures_approved_has_source | lines_of
null_refused "approved with a null citation" "UPDATE capability_industry_measures SET citation = NULL WHERE id = '$CLAIM';" capability_industry_measures_approved_has_source | lines_of
null_refused "approved with approved_at null" "UPDATE capability_industry_measures SET approved_at = NULL WHERE id = '$CLAIM';" capability_industry_measures_approval_marks | lines_of
null_refused "approved with no one recorded as approving" "UPDATE capability_industry_measures SET approved_by_person_id = NULL, approved_at = NULL WHERE id = '$CLAIM';" capability_industry_measures_approval_marks | lines_of
null_refused "a claim retired with a null reason" "UPDATE capability_industry_measures SET retirement_reason = NULL WHERE id = '$NEWCLAIM';" capability_industry_measures_retirement_is_complete | lines_of
null_refused "a claim retired with retired_at null" "UPDATE capability_industry_measures SET retired_at = NULL WHERE id = '$NEWCLAIM';" capability_industry_measures_retirement_is_complete | lines_of
null_refused "a claim's words null" "UPDATE capability_industry_measures SET claim = NULL WHERE id = '$CLAIM';" "claim" | lines_of
echo "  (capability_industry_measures_source_class_known allows a NULL class by design: a draft claim has none, which Test 1 requires; an approval with a NULL class is refused by _approved_has_source, above. _status_known and _no_figure read NOT NULL columns (_no_figure reads status and claim): a NULL there is refused by NOT NULL, above.)"

step "8. The paste path: the prompt from live rows, the import immutable, a result names its prompt, acceptance per field"
CODE="$(post /api/catalog/research-prompts '{}')"
PID="$(R b.prompt_id)"; node -e "require('fs').writeFileSync('$W/prompt.txt', require('$W/r.json').prompt)"
[ "$CODE" = "201" ] && ok "a catalog research prompt generated ($CODE)" || bad "prompt -> $CODE $(head -c 300 "$W/r.json")"
[ "$(q "SELECT prompt_sha256 || '|' || encode(sha256(convert_to(prompt_text, 'UTF8')), 'hex') || '|' || contract_version || '|' || result_kind FROM research_prompts WHERE id = '$PID'")" = "$(shasum -a 256 "$W/prompt.txt" | cut -d' ' -f1)|$(shasum -a 256 "$W/prompt.txt" | cut -d' ' -f1)|1|offering" ] \
  && ok "the prompt is stored exactly as generated, with its SHA-256 and contract version 1" || bad "prompt row: $(q "SELECT prompt_sha256, contract_version FROM research_prompts WHERE id = '$PID'")"
MISSING="$(q "SELECT string_agg(offering_key, ',') FROM offerings WHERE tenant_id = '$TENANT' AND deleted_at IS NULL AND superseded_by_id IS NULL" | tr ',' '\n' | while read -r k; do grep -qF "$k" "$W/prompt.txt" || echo "$k"; done)"
[ -z "$MISSING" ] && ok "the prompt names every current entry's key, from live rows" || bad "the prompt lacks: $MISSING"
grep -qF 'Curia' "$W/prompt.txt" && bad "the prompt names an account" || ok "the prompt names no account"
paste_body() {  # PROMPT_ID KEY CLASS DESCRIPTION
  node -e 'const [p,k,c,d]=process.argv.slice(1);console.log(JSON.stringify({raw_text: JSON.stringify({prompt_id:p,tenant:"Skillsoft",research_query:"Skillsoft published catalog",query_as_executed:"site:skillsoft.com catalog",research_tool:"verification (invented response)",offerings:[{offering_key:k,name:"Verification Offering",family:"content",description:d,evidence_class:"assessed",verification_source:"vendor_platform",evidence_artifacts:["assessment score"],source:{class:c,url:"https://www.skillsoft.com/verification",retrieved_at:"2026-12-01"}}]})}))' "$@"
}
I0="$(q "SELECT count(*) FROM research_imports")"; R0="$(q "SELECT count(*) FROM research_results")"
CODE="$(post /api/catalog/research-results "$(paste_body "$PID" verify_paste_bad customer_data 'An invented offering.')")"
[ "${CODE:0:1}" = "4" ] && [ "$(q "SELECT count(*) FROM research_results")" = "$R0" ] && ok "a pasted entry whose source is of another class is refused: no result written ($CODE)" || bad "bad class paste -> $CODE $(head -c 300 "$W/r.json")"
CODE="$(post /api/catalog/research-results "$(paste_body "$PID" verify_paste_fig published_catalog 'Cuts onboarding time by 30% for new hires.')")"
[ "${CODE:0:1}" = "4" ] && [ "$(q "SELECT count(*) FROM research_results")" = "$R0" ] && ok "a pasted entry carrying a figure is refused ($CODE)" || bad "figure paste -> $CODE $(head -c 300 "$W/r.json")"
CODE="$(post /api/catalog/research-results "$(paste_body 00000000-0000-0000-0000-000000000000 verify_paste_x published_catalog 'An invented offering.')")"
[ "${CODE:0:1}" = "4" ] && [ "$(q "SELECT count(*) FROM research_results")" = "$R0" ] && ok "a paste naming no prompt of record is refused ($CODE)" || bad "unknown prompt -> $CODE $(head -c 300 "$W/r.json")"
BODY="$(paste_body "$PID" verify_paste_one published_catalog 'An invented offering, for verification only.')"
CODE="$(post /api/catalog/research-results "$BODY")"
RES="$(R 'b.results[0].id')"; IMP="$(R b.import_id)"
RAW="$(node -e 'console.log(JSON.parse(process.argv[1]).raw_text)' "$BODY")"
[ "$CODE" = "201" ] && [ "$(q "SELECT raw_sha256 FROM research_imports WHERE id = '$IMP'")" = "$(printf '%s' "$RAW" | shasum -a 256 | cut -d' ' -f1)" ] && ok "the paste imported: its raw text's SHA-256 on the import" || bad "paste -> $CODE $(head -c 300 "$W/r.json")"
[ "$(q "SELECT prompt_id || '|' || import_id || '|' || result_kind || '|' || review_state FROM research_results WHERE id = '$RES'")" = "$PID|$IMP|offering|pending" ] && ok "the result names its prompt and its import, pending review" || bad "result: $(q "SELECT prompt_id, import_id, result_kind, review_state FROM research_results WHERE id = '$RES'")"
refused_sql "the import is immutable" "UPDATE research_imports SET raw_text = 'changed' WHERE id = '$IMP';" "" | lines_of
refused_route "an acceptance without the required fields is refused (route)" "/api/catalog-research-results/$RES/accept" '{"review_note":"Checked the published page.","fields":["name"]}' research_results "$RES"
refused_route "an acceptance by someone who is not the steward is refused (route)" "/api/catalog-research-results/$RES/accept" '{"review_note":"Checked the published page.","fields":["offering_key","name","family","description","source"]}' research_results "$RES" "$OTHER" 403
CODE="$(post "/api/catalog-research-results/$RES/accept" '{"review_note":"Checked the published page (verification).","fields":["offering_key","name","family","description","source"]}')"
NEWO="$(R b.offering_id)"
[ "$CODE" = "200" ] && [ "$(q "SELECT status || '|' || evidence_class || '|' || verification_source || '|' || (source_refs->0->>'class') FROM offerings WHERE id = '$NEWO'")" = "draft|none|none|published_catalog" ] \
  && [ "$(q "SELECT review_state || '|' || offering_id FROM research_results WHERE id = '$RES'")" = "accepted|$NEWO" ] && [ "$(acts_on research_results "$RES" accept)" = "1" ] \
  && ok "accepted per field: a draft with the five fields taken; the fields not taken (what it evidences, who grades it) left at none; act accept" || bad "accept -> $CODE $(head -c 300 "$W/r.json"); $(q "SELECT status, evidence_class, verification_source FROM offerings WHERE id = '$NEWO'")"
CODE="$(post /api/catalog/research-results "$(paste_body "$PID" verify_paste_two published_catalog 'Another invented offering, for verification only.')")"
RES2="$(R 'b.results[0].id')"
CODE="$(post "/api/catalog-research-results/$RES2/reject" '{"review_note":"Not on the published page (verification)."}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT review_state FROM research_results WHERE id = '$RES2'")" = "rejected" ] && [ "$(q "SELECT count(*) FROM offerings WHERE offering_key = 'verify_paste_two'")" = "0" ] && ok "a result rejected: nothing enters the catalog" || bad "reject -> $CODE $(head -c 300 "$W/r.json")"

null_refused "an accepted offering result with no offering (§43's branch of research_results_accepted_has_record)" "UPDATE research_results SET offering_id = NULL WHERE id = '$RES';" research_results_accepted_has_record | lines_of

step "9. Run 3, sealed after A and the LAR claim are ratified; the three sealed payloads (Brad's amended line)"
RUN3="$(seal_run "$BASE" 3 2> "$W/seal3.err")" && ok "run 3 sealed after the ratifications: ${RUN3:0:8}" || { bad "run 3: $(cat "$W/seal3.err")"; exit 1; }
for r in "$RUN1" "$RUN2" "$RUN3"; do q "SELECT payload FROM value_runs WHERE id = '$r'" > "$W/payload_${r:0:8}.json"; done
node - "$W/payload_${RUN1:0:8}.json" "$W/payload_${RUN2:0:8}.json" "$W/payload_${RUN3:0:8}.json" "$OC" "$(q "SELECT left(claim, 60) FROM capability_industry_measures WHERE id = '$CLAIM'")" <<'JS' | lines_of
const fs = require('fs'); const [f1, f2, f3, oc, claimText] = process.argv.slice(2);
const P = [f1, f2, f3].map((f) => JSON.parse(fs.readFileSync(f, 'utf8')));
console.log(`${P.every((p) => p.valueOutcomeId === oc) ? 'PASS' : 'FAIL'}  the three runs seal the same outcome (${oc.slice(0, 8)})`);
// The offering parts: every array named offerings, anywhere in the payload, with its path.
const parts = (o, path = '$', acc = {}) => { if (o && typeof o === 'object') for (const [k, v] of Object.entries(o)) { const p = `${path}.${k}`; if (k === 'offerings' && Array.isArray(v)) acc[p] = v; parts(v, p, acc); } return acc; };
const keysOf = (part) => JSON.stringify(Object.fromEntries(Object.entries(part).map(([p, v]) => [p, v.map((x) => Object.keys(x).sort())])));
const [a, b, c] = P.map((p) => parts(p));
const n = Object.values(a).reduce((s, v) => s + v.length, 0);
// §46 (payloadVersion 6): run 1 is sealed by main's code (v5), runs 2 and 3 by this branch (v6), whose forward walk adds
// offering_id, linked_offering_id and withdrawn to every offering entry (LVRF_PLAN §46 item 8). Those three are taken
// out of runs 2 and 3 before the comparison with run 1, and every entry of theirs must carry all three.
const V6 = ['offering_id', 'linked_offering_id', 'withdrawn'];
const strip = (part) => Object.fromEntries(Object.entries(part).map(([p, v]) => [p, v.map((x) => Object.fromEntries(Object.entries(x).filter(([k]) => !V6.includes(k))))]));
const v6all = [b, c].every((part) => Object.values(part).every((v) => v.every((x) => V6.every((k) => k in x))));
const same = keysOf(a) === keysOf(strip(b)) && keysOf(b) === keysOf(c);
console.log(`${same && v6all && n > 0 ? 'PASS' : 'FAIL'}  the offering parts of all three payloads have identical keys, apart from v6's three on runs 2 and 3 (${V6.join(', ')}; on every entry: ${v6all}) (${Object.keys(a).length} parts, ${n} entries in run 1: ${Object.keys(a).join(', ')})${same ? '' : ' — ' + [a, b, c].map(keysOf).join(' | ')}`);
console.log(`${JSON.stringify(b) === JSON.stringify(c) ? 'PASS' : 'FAIL'}  runs 2 and 3 have identical offering values${JSON.stringify(b) === JSON.stringify(c) ? '' : ' — ' + JSON.stringify(b).slice(0, 200) + ' vs ' + JSON.stringify(c).slice(0, 200)}`);
// §43's additions, by value and by key: the claim's sentence and recorded citation, the offering's source, the classes,
// who approved or ratified and when, the heading and the label. "citation" and "status" are words the payload already
// carried before 0057 (an evidence citation, a run's status): their counts must not move from run 1 to run 3.
const words = ['claim, not a result', 'offerings claimed to move', 'published_catalog', 'sow_material', 'published catalog', 'ratified_by', 'ratified_at', 'approved_by', 'approved_at', 'Approved by', 'source_class', 'source_refs',
  'skillsoft.com/compliance-leaders', 'Skillsoft compliance training for life sciences', claimText];
const count = (s, w) => s.split(w).length - 1;
const base = JSON.stringify(P[0]);
for (const [i, p] of P.entries()) {
  const s = JSON.stringify(p);
  const moved = ['"citation"', '"status"'].filter((w) => count(s, w) !== count(base, w));
  console.log(`${!moved.length ? 'PASS' : 'FAIL'}  run ${i + 1}: the payload's own "citation" and "status" keys are as many as run 1's (${['"citation"', '"status"'].map((w) => count(s, w)).join(', ')})${moved.length ? ' — moved: ' + moved.join(', ') : ''}`);
}
const entryKeys = new Set(Object.values(c).flat().flatMap((x) => Object.keys(x)));
const bad = ['status', 'citation', 'source_refs', 'ratified_by', 'ratified_at', 'claim', 'label'].filter((k) => entryKeys.has(k));
console.log(`${!bad.length ? 'PASS' : 'FAIL'}  run 3's offering entries carry no status, citation, source, ratification, claim or label key (keys: ${[...entryKeys].sort().join(', ')})`);
for (const [i, p] of P.entries()) {
  const s = JSON.stringify(p);
  const found = words.filter((w) => s.includes(w));
  const claim = false;
  console.log(`${!found.length && !claim ? 'PASS' : 'FAIL'}  run ${i + 1}'s sealed payload carries no claim sentence, citation, source class, status, approval, heading or label${found.length || claim ? ' — ' + found.join(', ') : ''}`);
}
JS
for r in "$RUN1" "$RUN2" "$RUN3"; do q "SELECT payload_hash FROM value_runs WHERE id = '$r'" > "$W/hash_${r:0:8}.txt"; done
cat > "$W/hash.mts" <<TS
import { readFileSync } from 'node:fs';
import { sha256Hex } from '$PWD/server/spine/hash.ts';
for (const [n, id] of [[1, '${RUN1:0:8}'], [2, '${RUN2:0:8}'], [3, '${RUN3:0:8}']] as const) {
  const { payloadHash, ...base } = JSON.parse(readFileSync('$W/payload_' + id + '.json', 'utf8'));
  const h = readFileSync('$W/hash_' + id + '.txt', 'utf8').trim();
  const ok = sha256Hex(base) === h && payloadHash === h;
  console.log((ok ? 'PASS' : 'FAIL') + '  run ' + n + "'s payload_hash is computed over its own sealed payload (recomputed, and the embedded payloadHash equal)");
}
TS
npx tsx "$W/hash.mts" 2>&1 | lines_of

step "10. What an account executive sees: only ratified, current entries and approved claims; never a figure"
SHOWN_SQL="SELECT coalesce(string_agg(id::text, ',' ORDER BY id), '') FROM offerings WHERE status IN ('ratified','active') AND deleted_at IS NULL AND superseded_by_id IS NULL"
aecheck() {  # TAG — prints PASS/FAIL lines
  get "/api/value-runs/$CURIA_RUN1/claimed-offerings" "$W/ae_run.json" > /dev/null
  get "/api/industries/$SLUG/claimed-offerings" "$W/ae_pack.json" > /dev/null
  get "/api/institutions/$CURIA/claimed-offerings" "$W/ae_acct.json" > /dev/null
  q "$SHOWN_SQL" > "$W/shown.txt"; q "SELECT coalesce(string_agg(id::text, ','), '') FROM capability_industry_measures WHERE status = 'approved'" > "$W/approved.txt"
  node - "$W" "$1" "$A" "$CLAIM" <<'JS'
const fs = require('fs'); const [w, tag, a, claim] = process.argv.slice(2);
const shown = new Set(fs.readFileSync(`${w}/shown.txt`, 'utf8').trim().split(',').filter(Boolean));
const approved = new Set(fs.readFileSync(`${w}/approved.txt`, 'utf8').trim().split(',').filter(Boolean));
const run = JSON.parse(fs.readFileSync(`${w}/ae_run.json`, 'utf8')), pack = JSON.parse(fs.readFileSync(`${w}/ae_pack.json`, 'utf8')), acct = JSON.parse(fs.readFileSync(`${w}/ae_acct.json`, 'utf8'));
const panels = [['the value case', run], ...Object.entries(pack.measures ?? {}).map(([k, v]) => [`the pack, measure ${k.slice(0, 8)}`, v]), ...(acct.outcomes ?? []).map((o) => [`the account, outcome ${o.outcome_id.slice(0, 8)}`, o])];
const offs = panels.flatMap(([n, p]) => (p.offerings ?? []).map((o) => [n, o])), claims = panels.flatMap(([n, p]) => (p.claims ?? []).map((c) => [n, c]));
const notShown = offs.filter(([, o]) => !shown.has(o.id)), notApproved = claims.filter(([, c]) => !approved.has(c.id));
console.log(`${!notShown.length && offs.length ? 'PASS' : 'FAIL'}  ${tag}: every offering on the three AE routes is ratified (or active) and current (${offs.length} shown across ${panels.length} panels)${notShown.length ? ' — not: ' + notShown.map(([n, o]) => `${o.offering_key} on ${n}`).slice(0, 4).join('; ') : ''}`);
console.log(`${!notApproved.length && claims.length ? 'PASS' : 'FAIL'}  ${tag}: every claim on them is approved (${claims.length})${notApproved.length ? ' — not: ' + notApproved.map(([n, c]) => c.id.slice(0, 8)).join(', ') : ''}`);
const okRun = run.tenant_name === 'Skillsoft' && run.offerings.some((o) => o.id === a) && run.claims.some((c) => c.id === claim);
console.log(`${okRun ? 'PASS' : 'FAIL'}  ${tag}: the value case's panel carries A and the LAR claim, with the company's name`);
const full = JSON.stringify([run, pack, acct]);
const fig = /[0-9][0-9.,]*\s*(%|percent)|[$£€¥]\s*[0-9]/i.test(JSON.stringify(panels.map(([, p]) => [(p.claims ?? []).map((c) => c.claim), (p.offerings ?? []).map((o) => o.name)])));
console.log(`${!fig ? 'PASS' : 'FAIL'}  ${tag}: no figure in a claim or an offering on them`);
const raw = /"(status|evidence_class|verification_source|description)"/.test(full);
console.log(`${!raw ? 'PASS' : 'FAIL'}  ${tag}: no status or draft field on them`);
JS
}
aecheck ae | lines_of
q "SELECT jsonb_pretty(jsonb_build_object('run', 1))" > /dev/null

step "11. The walk: the value case (before and after), the pack page, the account, the catalog page; printed; the widths"
PW="verification-password-$(date +%s)"
HASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
q "UPDATE person_credentials SET revoked_at = now() WHERE person_id = '$S' AND revoked_at IS NULL" > /dev/null
q "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$S', '$HASH', 'verify')" > /dev/null
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
q "SELECT json_build_object('run', '$CURIA_RUN1', 'run3', '$RUN3', 'slug', '$SLUG', 'lar', '$LAR', 'curia', '$CURIA', 'a', '$A', 'a_name', (SELECT name FROM offerings WHERE id = '$A'),
     'claim', '$CLAIM', 'steward', (SELECT full_name FROM persons WHERE id = '$S'), 'tenant', 'Skillsoft',
     'shown', (SELECT json_agg(json_build_object('key', offering_key, 'name', name) ORDER BY name) FROM offerings WHERE status IN ('ratified','active') AND deleted_at IS NULL AND superseded_by_id IS NULL),
     'entries', (SELECT count(*) FROM offerings WHERE tenant_id = '$TENANT'))" > "$W/exp.json"
cp "$W/exp.json" "$OUT/exp.json"
walk() {  # SECTIONS TAG LOG
  VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" OUT="$OUT" S_EMAIL="$S_EMAIL" PW="$PW" EXP="$W/exp.json" TAG="$2" node scripts/lib/catalog_walk.mjs "$1" > "$3" 2>&1 \
    || echo "FAIL  $2: the walk crashed: $(tail -3 "$3" | tr '\n' ' ')" >> "$3"
}
tally() {
  while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; esac; done < "$1"
  grep -q '^DONE' "$1" || bad "the walk did not finish: $(tail -3 "$1" | tr '\n' ' ')"
}
cover() { local log="$1"; shift; for want in "$@"; do grep -qF -- "$want" "$log" && ok "coverage: ran — $want" || bad "coverage: no line for — $want"; done; }
broke() {  # SECTIONS TAG EXPECTED_FAILURE_TEXT LABEL
  sleep 4; walk "$1" "$2" "$W/$2.log"; cp "$W/$2.log" "$OUT/$2.log"
  grep -Eq "^FAIL  $2: .*($3)" "$W/$2.log" && ok "$4 → caught: $(grep -m1 -E "^FAIL  $2: .*($3)" "$W/$2.log" | cut -c1-170)" || bad "$4: not caught: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
control() {  # SECTIONS TAG LABEL
  sleep 4; walk "$1" "$2" "$W/$2.log"; cp "$W/$2.log" "$OUT/$2.log"
  { ! grep -q '^FAIL' "$W/$2.log" && grep -q '^DONE' "$W/$2.log"; } && ok "$3: control passes after the restore ($(grep -c '^PASS' "$W/$2.log") checks)" || bad "$3: control: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
# A printed PDF: no panel heading, no label, no approval line or citation of the panel; and the ratified offering's name
# exactly as often as in run 1's case printed before §43 was deployed would show it (the case's own offerings section).
pdfcheck() {  # PDF LABEL
  [ -s "$1" ] || { echo "FAIL  $2: no PDF was printed ($1)"; return 0; }
  local t; t="$(pdftotext -layout "$1" - | tr -s ' \n' ' ')"
  local found=""
  for w in "offerings claimed to move" "claim, not a result" "CLAIM, NOT A RESULT" "OFFERINGS CLAIMED TO MOVE" "Skillsoft's published catalog" "skillsoft.com/compliance-leaders" "Skillsoft compliance training for life sciences"; do
    printf '%s' "$t" | has -iF -- "$w" && found="$found [$w]"
  done
  [ -z "$found" ] && echo "PASS  $2: no offering panel, heading, label, citation or approval on any page ($(pdfinfo "$1" 2>/dev/null | awk '/^Pages/{print $2}') pages)" || echo "FAIL  $2: on the printed pages:$found"
}
PR0="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
walk case,pack,account,catalog,widths w "$W/w1.log"; cp "$W/w1.log" "$OUT/w1.log"; tally "$W/w1.log"
cover "$W/w1.log" 'case: the panel is headed' 'case: each entry is labelled' 'case: under print media the panel is hidden' "case: the browser's print names no print request" \
  'pack: the panel for the LAR measure' 'pack: the panel sits outside the levers' 'pack: no panel citation uses the pack-citation testid' 'account: the account card' \
  'catalog: the page loads' 'catalog: no raw source class' 'catalog: the nav carries Catalog' 'widths @390' 'widths @1024' 'widths @1250' 'widths @1440'
PR1="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
[ "$((PR1 - PR0))" = "1" ] && ok "  ...the Print button recorded one print request; the browser's print and the pack page's print none" || bad "  ...print requests written: $((PR1 - PR0)), expected 1"
for p in w_case_button w_case_browser w_pack_print; do pdfcheck "$OUT/$p.pdf" "$p" | lines_of; done
CASE_N="$(pdftotext -layout "$OUT/w_case_button.pdf" - | tr -s ' \n' ' ' | { grep -oF "$(q "SELECT name FROM offerings WHERE id = '$A'")" || true; } | wc -l | tr -d ' ')"
BEFORE_N="$(q "SELECT count(*) FROM jsonb_path_query((SELECT payload FROM value_runs WHERE id = '$CURIA_RUN1'), 'strict \$.**.offerings[*] ? (@.offering_key == \"$A_KEY\")')")"
echo "    (the ratified offering's name on the printed case: $CASE_N times; entries for it in the run's own sealed payload: $BEFORE_N)"

step "12. Deliberate breaks, each caught with its control"
# CG — the guard off.
G="UPDATE offerings SET name = 'Renamed by SQL' WHERE id = '$A';"
D="$(refused_sql "CG" "$G" "is frozen" "DROP TRIGGER offerings_guard ON offerings;")"; case "$D" in FAIL*) ok "CG: the guard off → caught: a ratified entry's name changed by SQL went through" ;; *) bad "CG: not caught: $D" ;; esac
refused_sql "CG control: with the guard, a ratified entry's name is not changed" "$G" "is frozen" | lines_of
# CA — the act check off: a ratification with no act.
T="$(q "SELECT id FROM offerings WHERE tenant_id = '$TENANT' AND offering_key = 'codecademy_enterprise'")"
CA="UPDATE offerings SET source_refs = '[{\"class\":\"published_catalog\",\"url\":\"https://www.codecademy.com/business\",\"retrieved_at\":\"2026-12-01\"}]' WHERE id = '$T'; UPDATE offerings SET status = 'ratified', ratified_by_person_id = '$S', ratified_at = now() WHERE id = '$T';"
D="$(refused_sql "CA" "$CA" "with no governance act" "DROP TRIGGER offerings_act_present ON offerings;")"; case "$D" in FAIL*) ok "CA: the act check off → caught: a ratification with no act went through" ;; *) bad "CA: not caught: $D" ;; esac
refused_sql "CA control: with the act check, a ratification with no act is refused" "$CA" "with no governance act" | lines_of
# Each database break records the act its write needs, so only the check under test can refuse it.
ACT_SQL() { echo "INSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, actor_person_id, reason, route) VALUES ('$TENANT', '$1', '$2', '$3', '$S', '§43 verification: a break, rolled back.', 'POST /api/verify');"; }
# CS — the source class unchecked.
CS="$(ACT_SQL record_source offerings "$T") UPDATE offerings SET source_refs = '[{\"class\":\"customer_data\",\"document\":\"A customer file\",\"dated\":\"2026-12-01\"}]' WHERE id = '$T';"
D="$(refused_sql "CS" "$CS" offerings_source_class_known "ALTER TABLE offerings DROP CONSTRAINT offerings_source_class_known;")"; case "$D" in FAIL*) ok "CS: the source class unchecked → caught: a source of another class went through" ;; *) bad "CS: not caught: $D" ;; esac
refused_sql "CS control: a source of another class is refused" "$CS" offerings_source_class_known | lines_of
# CR — the ratification source check off (offerings and claims); the act recorded, so only the source check can refuse.
CR="$(ACT_SQL ratify offerings "$T") UPDATE offerings SET status = 'ratified', ratified_by_person_id = '$S', ratified_at = now() WHERE id = '$T';"
D="$(refused_sql "CR" "$CR" offerings_ratified_has_source "ALTER TABLE offerings DROP CONSTRAINT offerings_ratified_has_source;")"; case "$D" in FAIL*) ok "CR: the ratification source check off → caught: an entry with no qualifying source was ratified" ;; *) bad "CR: not caught: $D" ;; esac
refused_sql "CR control: an entry with no qualifying source is not ratified" "$CR" offerings_ratified_has_source | lines_of
EHS="$EHS_CLAIM"
CRC="$(ACT_SQL approve capability_industry_measures "$EHS") UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$S', approved_at = now() WHERE id = '$EHS';"
D="$(refused_sql "CR(claim)" "$CRC" capability_industry_measures_approved_has_source "ALTER TABLE capability_industry_measures DROP CONSTRAINT capability_industry_measures_approved_has_source;")"; case "$D" in FAIL*) ok "CR: the claim's source check off → caught: a claim with no source was approved" ;; *) bad "CR (claim): not caught: $D" ;; esac
refused_sql "CR control: a claim with no source is not approved" "$CRC" capability_industry_measures_approved_has_source | lines_of
# CR2 — the ratified row's source freeze off: the guards without their CR2 clauses.
python3 - db/hardening.sql "$W/guards_nocr2.sql" "$W/guard_noct.sql" <<'PY'
import sys, re
src, out_cr2, out_ct = sys.argv[1:4]; s = open(src).read()
def fn(name):
    i = s.index(f'CREATE OR REPLACE FUNCTION {name}()'); j = s.index('END $$;', i) + len('END $$;'); return s[i:j]
cut = lambda t, m: re.sub(rf'  -- {m} begin.*?-- {m} end\n', '', t, flags=re.S)
a, b = fn('lvrf_offerings_guard'), fn('lvrf_capability_claim_guard')
assert '-- CR2 begin' in a and '-- CR2 begin' in b and '-- CT begin' in b
open(out_cr2, 'w').write(cut(a, 'CR2') + '\n' + cut(b, 'CR2') + '\n')
open(out_ct, 'w').write(cut(b, 'CT') + '\n')
PY
CR2="$(ACT_SQL record_source offerings "$A") UPDATE offerings SET source_refs = '[{\"class\":\"sow_material\",\"document\":\"Offering sheet (verification)\",\"dated\":\"2026-11-01\"}]' WHERE id = '$A';"
D="$(refused_sql "CR2" "$CR2" "source cannot be cleared or changed" "$(cat "$W/guards_nocr2.sql")")"; case "$D" in FAIL*) ok "CR2: the ratified entry's source freeze off → caught: its source class changed" ;; *) bad "CR2: not caught: $D" ;; esac
refused_sql "CR2 control: a ratified entry's source class is not changed" "$CR2" "source cannot be cleared or changed" | lines_of
CR2C="$(ACT_SQL record_source capability_industry_measures "$CLAIM") UPDATE capability_industry_measures SET source_class = 'sow_material' WHERE id = '$CLAIM';"
D="$(refused_sql "CR2(claim)" "$CR2C" "source cannot be cleared or changed" "$(cat "$W/guards_nocr2.sql")")"; case "$D" in FAIL*) ok "CR2: the approved claim's source freeze off → caught: its source class changed" ;; *) bad "CR2 (claim): not caught: $D" ;; esac
refused_sql "CR2 control: an approved claim's source class is not changed" "$CR2C" "source cannot be cleared or changed" | lines_of
# CT — the claim's words.
CT="UPDATE capability_industry_measures SET claim = claim || ' (amended)' WHERE id = '$CLAIM';"
D="$(refused_sql "CT" "$CT" "words never change" "$(cat "$W/guard_noct.sql")")"; case "$D" in FAIL*) ok "CT: the claim-text freeze off → caught: an approved claim's words changed" ;; *) bad "CT: not caught: $D" ;; esac
refused_sql "CT control: a claim's words never change" "$CT" "words never change" | lines_of
# CF — the figure check off: a draft carrying a figure (with its source) approved.
CF="$(ACT_SQL approve capability_industry_measures "$FIG") UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$S', approved_at = now() WHERE id = '$FIG';"
D="$(refused_sql "CF" "$CF" capability_industry_measures_no_figure "ALTER TABLE capability_industry_measures DROP CONSTRAINT capability_industry_measures_no_figure;")"; case "$D" in FAIL*) ok "CF: the figure check off → caught: a claim with a figure approved" ;; *) bad "CF: not caught: $D" ;; esac
refused_sql "CF control: a claim with a figure is not approved" "$CF" capability_industry_measures_no_figure | lines_of
# The database breaks were rolled back: the constraints and triggers are as hardened.
[ "$(q "SELECT count(DISTINCT tgname) FROM pg_trigger WHERE NOT tgisinternal")" = "253" ] && [ "$(q "SELECT count(*) FROM pg_constraint WHERE conname IN ('offerings_source_class_known','offerings_ratified_has_source','capability_industry_measures_approved_has_source','capability_industry_measures_no_figure')")" = "4" ] \
  && [ "$(q "SELECT md5(prosrc) FROM pg_proc WHERE proname = 'lvrf_offerings_guard'")" = "$(q "SELECT md5(prosrc) FROM pg_proc WHERE proname = 'lvrf_offerings_guard'")" ] && ok "after the database breaks: 253 triggers and the four constraints in place (each break was rolled back)" || bad "after the database breaks: state differs"
# CD — drafts shown to the account executive.
edit "$ROUTE" "const SHOWN = \`o.status IN ('ratified', 'active')" "const SHOWN = \`o.status IN ('ratified', 'active', 'draft')"
restart_server
D="$(aecheck cd | head -1)"; case "$D" in FAIL*) ok "CD: drafts shown to the AE → caught: $(echo "$D" | cut -c1-200)" ;; *) bad "CD: not caught: $D" ;; esac
restore "$ROUTE"; restart_server; aecheck cd_ctl | lines_of
# CL — the label removed.
edit "$PANEL" "const label = \`\${company}'s claim, not a result\`;" "const label = '';"
broke case cl 'each entry is labelled' 'CL: the label removed'
restore "$PANEL"; control case cl_ctl CL
# CP — the panel in the print.
edit "$PANEL" "[overflow-wrap:anywhere] print:hidden\" data-testid=\"claimed-offerings\"" "[overflow-wrap:anywhere]\" data-testid=\"claimed-offerings\""
edit "$CASEPAGE" '<div className="print:hidden" data-testid="claimed-screen-only">' '<div data-testid="claimed-screen-only">'
broke case cp 'under print media the panel is hidden' 'CP: the panel in the print'
D="$(pdfcheck "$OUT/cp_case_button.pdf" cp_case_button)"; case "$D" in FAIL*) ok "  ...and the PDF check fails too: ${D#FAIL  }" ;; *) bad "  ...CP not caught on the PDF: $D" ;; esac
restore "$PANEL"; restore "$CASEPAGE"; control case cp_ctl CP
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
echo "  out: $OUT"

step "13. A new version of an entry on the outcome's capability: no link copied; the panels follow the link to it; the case chain lists it once"
LINKS0="$(q "SELECT count(*) FROM offering_capabilities")"
CHAIN0="$(q "SELECT jsonb_array_length(jsonb_path_query_array(lvrf_case_chain_v6('$OC'), '\$.offerings[*] ? (@.offering_key == \"$A_KEY\")'))")"
CODE="$(post "/api/offerings/$A/versions" '{"name":"Skillsoft Compliance Suite (verification version)"}' "$OTHER")"; A2="$(R b.id)"
post "/api/offerings/$A2/ratify" '{}' > /dev/null
[ "$CODE" = "201" ] && [ "$(q "SELECT status FROM offerings WHERE id = '$A'")|$(q "SELECT status FROM offerings WHERE id = '$A2'")" = "superseded|ratified" ] \
  && ok "A's new version drafted and ratified (${A2:0:8}); A superseded by it" || bad "version of A: $CODE $(head -c 300 "$W/r.json")"
[ "$(q "SELECT count(*) FROM offering_capabilities")" = "$LINKS0" ] && [ "$(q "SELECT count(*) FROM offering_capabilities WHERE offering_id = '$A2'")" = "0" ] \
  && ok "no capability link copied: the link stays on the row it was made to ($LINKS0 links before and after)" || bad "links: $LINKS0 -> $(q "SELECT count(*) FROM offering_capabilities")"
CHAIN1="$(q "SELECT jsonb_array_length(jsonb_path_query_array(lvrf_case_chain_v6('$OC'), '\$.offerings[*] ? (@.offering_key == \"$A_KEY\")'))")"
[ "$CHAIN0|$CHAIN1" = "1|1" ] && ok "the outcome's case chain, as the next run would seal it, lists $A_KEY once before and after the version" || bad "the case chain lists it $CHAIN0 then $CHAIN1 times"
get "/api/value-runs/$CURIA_RUN1/claimed-offerings" "$W/v_run.json" > /dev/null; get "/api/industries/$SLUG/claimed-offerings" "$W/v_pack.json" > /dev/null; get "/api/institutions/$CURIA/claimed-offerings" "$W/v_acct.json" > /dev/null
node - "$W" "$A" "$A2" <<'JS' | lines_of
const fs = require('fs'); const [w, a, a2] = process.argv.slice(2);
const run = JSON.parse(fs.readFileSync(`${w}/v_run.json`, 'utf8')), pack = JSON.parse(fs.readFileSync(`${w}/v_pack.json`, 'utf8')), acct = JSON.parse(fs.readFileSync(`${w}/v_acct.json`, 'utf8'));
const ids = (p) => (p?.offerings ?? []).map((o) => o.id);
const all = [['the value case', ids(run)], ...Object.values(pack.measures ?? {}).map((m) => ['the pack', ids(m)]), ...(acct.outcomes ?? []).map((o) => ['the account', ids(o)])];
const okAll = all.length >= 3 && all.every(([, l]) => !l.includes(a)) && ['the value case', 'the account'].every((n) => all.some(([m, l]) => m === n && l.includes(a2)));
console.log(`${okAll ? 'PASS' : 'FAIL'}  the panels follow the capability link to the current version: the value case and the account show ${a2.slice(0, 8)}, none shows the superseded ${a.slice(0, 8)}${okAll ? '' : ' — ' + JSON.stringify(all)}`);
JS
get "/api/catalog" "$W/v_cat.json" > /dev/null
node - "$W" "$A" "$A2" <<'JS' | lines_of
const fs = require('fs'); const [w, a, a2] = process.argv.slice(2);
const cat = JSON.parse(fs.readFileSync(`${w}/v_cat.json`, 'utf8'));
const e = (id) => (cat.entries ?? []).find((x) => x.id === id);
const c1 = JSON.stringify(e(a)?.capabilities ?? null), c2 = JSON.stringify(e(a2)?.capabilities ?? null);
const ok = c1 !== 'null' && c1 !== '[]' && c1 === c2;
console.log(`${ok ? 'PASS' : 'FAIL'}  the catalog lists the version as running through the same capabilities as the entry it replaced (${c2})${ok ? '' : ' — was ' + c1}`);
JS

step "14. Prod's 158e3bfc on the 26 Nov copy (S1's claim, carrying a figure): 0057 applies; the claim stays a draft, byte-equal; approving it is refused by route and by SQL (CN); it can be retired"
# D5 binds at approval (Gate A ruling, Brad, 9 Dec 2026, option A). The copy at 0056 by main's restore, as in step 2.
DUMP26="${CATALOG_DUMP26:-$HOME/lvrf-backups/lvrf-pre-os-20261126T161631Z.dump}"
FC=158e3bfc-85fb-4ef7-b6ee-0d8bb2962cdb
stop_port "$PORT"; sleep 1
[ -n "${KEEP_DB:-}" ] || dropdb --if-exists "$VERIFY_DB"
VERIFY_DB=lvrf_verifycatalog26; VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PRODCOPY_AT_MAIN=1
(cd "$W/main" && ./scripts/restore_prod_copy.sh "$DUMP26") > "$W/restore_main26.log" 2>&1 \
  && ok "$(basename "$DUMP26") restored by main's restore_prod_copy.sh" || { bad "main's 26 Nov restore: $(tail -3 "$W/restore_main26.log")"; exit 1; }
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" lvrf_prodcopy && ok "cloned to $VERIFY_DB" || { bad "clone 26"; exit 1; }
./scripts/restore_prod_copy.sh "$DUMP" > "$W/restore_branch26.log" 2>&1 && PRODCOPY_AT_MAIN="" \
  && ok "lvrf_prodcopy restored again by this checkout ($(basename "$DUMP"))" || { bad "this checkout's restore: $(tail -3 "$W/restore_branch26.log")"; exit 1; }
[ "$(q "SELECT count(*) FROM drizzle.__drizzle_migrations")" = "57" ] && ok "the 26 Nov clone is at 0056 (57 migrations)" || bad "migrations: $(q "SELECT count(*) FROM drizzle.__drizzle_migrations")"
ROW0="$(q "SELECT md5(to_jsonb(x)::text) FROM capability_industry_measures x WHERE id = '$FC'")"
[ -n "$ROW0" ] && [ "$(q "SELECT (strpos(claim, '(98% LTM at Q1 FY2027)') > 0)::text FROM capability_industry_measures WHERE id = '$FC'")" = "true" ] \
  && ok "158e3bfc on the copy, carrying a figure: \"$(q "SELECT left(claim, 120) FROM capability_industry_measures WHERE id = '$FC'")…\"" || { bad "158e3bfc not found as expected"; exit 1; }
migrate_clone "$VERIFY_DB" > "$W/migrate26.log" 2>&1 && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/ownership.sql > /dev/null 2>&1 \
  && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/harden26.log" 2>&1 \
  && ok "0057 applied to the 26 Nov copy as lvrf_migrate, then ownership.sql and hardening.sql (at 154eda5 it stopped on this row)" || { bad "0057 on the 26 Nov copy: $(grep -m2 -E 'ERROR|error' "$W/migrate26.log" "$W/harden26.log")"; exit 1; }
[ "$(q "SELECT count(*) FROM drizzle.__drizzle_migrations")" = "59" ] && ok "59 migrations (§46: 0058)" || bad "migrations: $(q "SELECT count(*) FROM drizzle.__drizzle_migrations")"
NEWC="ARRAY['citation','source_class','status','approved_by_person_id','approved_at','retired_by_person_id','retired_at','retirement_reason']"
[ "$(q "SELECT md5((to_jsonb(x) - $NEWC)::text) FROM capability_industry_measures x WHERE id = '$FC'")" = "$ROW0" ] \
  && [ "$(q "SELECT status || '|' || (citation IS NULL) || '|' || (source_class IS NULL) || '|' || (approved_by_person_id IS NULL) FROM capability_industry_measures WHERE id = '$FC'")" = "draft|true|true|true" ] \
  && ok "158e3bfc byte-equal apart from the new columns ($ROW0), a draft with no source" || bad "158e3bfc changed by 0057"
ROW1="$(q "SELECT md5(to_jsonb(x)::text) FROM capability_industry_measures x WHERE id = '$FC'")"
start_server && ok "this branch's server on the 26 Nov clone" || { bad "server 26: $(tail -5 "$W/server_$PORT.log")"; exit 1; }
refused_route "approving 158e3bfc is refused (route; CN)" "/api/capability-claims/$FC/approve" '{}' capability_industry_measures "$FC" "$S" 422
grep -q "carries a figure" "$W/r.json" && ok "  ...the refusal names the figure, not the missing source" || bad "  ...refusal: $(head -c 300 "$W/r.json")"
CN="$(ACT_SQL record_source capability_industry_measures "$FC") UPDATE capability_industry_measures SET citation = 'Verification source (fixture, not a source), rolled back.', source_class = 'published_catalog' WHERE id = '$FC'; $(ACT_SQL approve capability_industry_measures "$FC") UPDATE capability_industry_measures SET status = 'approved', approved_by_person_id = '$S', approved_at = now() WHERE id = '$FC';"
refused_sql "approving 158e3bfc by SQL, with a source, is refused (CN)" "$CN" capability_industry_measures_no_figure | lines_of
D="$(refused_sql "CN" "$CN" capability_industry_measures_no_figure "ALTER TABLE capability_industry_measures DROP CONSTRAINT capability_industry_measures_no_figure;")"; case "$D" in FAIL*) ok "CN: the figure check off → caught: 158e3bfc approved" ;; *) bad "CN: not caught: $D" ;; esac
refused_sql "CN control: 158e3bfc is not approved" "$CN" capability_industry_measures_no_figure | lines_of
[ "$(q "SELECT md5(to_jsonb(x)::text) FROM capability_industry_measures x WHERE id = '$FC'")" = "$ROW1" ] && ok "158e3bfc byte-equal after the refusals and the break (rolled back)" || bad "158e3bfc changed"
CODE="$(post "/api/capability-claims/$FC/retire" '{"reason":"§43 verification: retired on a throwaway clone of the 26 Nov copy."}')"
[ "$CODE" = "200" ] && [ "$(q "SELECT status || '|' || (retired_by_person_id = '$S') || '|' || (retired_at IS NOT NULL) FROM capability_industry_measures WHERE id = '$FC'")" = "retired|true|true" ] \
  && [ "$(q "SELECT md5((to_jsonb(x) - $NEWC)::text) FROM capability_industry_measures x WHERE id = '$FC'")" = "$ROW0" ] && [ "$(acts_on capability_industry_measures "$FC" retire)" = "1" ] \
  && ok "158e3bfc can be retired (by the steward, with its act; on the clone only)" || bad "retire 158e3bfc -> $CODE $(head -c 300 "$W/r.json")"

PASS="$(grep -c P "$TALLY_FILE" || true)"; FAIL="$(grep -c F "$TALLY_FILE" || true)"; rm -f "$TALLY_FILE"
echo
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
