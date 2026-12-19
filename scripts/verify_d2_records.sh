#!/usr/bin/env bash
#
# §46 (D2, record and steward acts; LVRF_PLAN §46, approved by Brad, 18 Dec 2026, D1–D8 as recommended, with three
# additions) — Test 1, commit 1's records and acts, on a clone of lvrf_prodcopy (the 14 Nov copy), migrated to 0058,
# owned and hardened; dropped on exit.
#
#   ./scripts/verify_d2_records.sh [out_dir]
#
#   RF   a fact retired (item 1): three marks of four refused, each way; a reason under 12 characters refused; a NULL
#        reason or retirer refused (the CHECK is definite under NULL); the route without a steward 403; the steward
#        retires f1e2385e THROUGH THE PAGE (its confirmation, then Confirm): the four marks, a withdraw act; the run
#        sealed before keeps it, a run produced after does not seal it.
#   PB   a pack-basis note corrected (item 2): through the page, on Curia's LAR (set before 0052, so its first correction
#        names the note's row, D5); the evidence row and the metric unchanged; a second correction replaces the first;
#        identical, the entry's name and the claim refused (route and database); the row named must be the basis note
#        (D5, before and after 0052); UPDATE and DELETE refused (lvrf_app and the owner); NULL note or reason refused.
#   L54  a reviewed note final (item 3): an UPDATE of a reviewed result's review refused, as lvrf_app and as the owner; an
#        UPDATE of another column keeps reviewed_at; CAIDI's note corrected THROUGH THE PAGE, its correct act, the accept
#        act unchanged; a second correction freezes the first's note; identical refused; a pending result refused;
#        UPDATE and DELETE of a correction refused.
#   RR   REC (b) (item 4): deleted_at alone and the status retired alone refused on each of the 14 tables, by its own
#        CHECK; a NULL-input refusal per new CHECK.
#   FD   the five dates (item 5): each refused at today + 2 and admitted at today + 1, by route (422, the sentence) where
#        a route takes it and by SQL (the constraint's name); a row already holding a later date not re-read; W4's
#        "Baseline measured at" carries the local today as max (no form takes an attestation date).
#   SP   the story print record (item 6): the issued story's Print writes one story_print_requests row and the printed
#        record line names it; before and after, the line says "not a recorded print"; a failed request prints nothing;
#        the database's guard (the story's hash, the actor), UPDATE and DELETE refused.
#
# Fixture acts by route, on the clone only, each named "not proven through the page": two fixture accounts (persons,
# a capability, a claim; one with an outcome and its pack basis), Curia's story issued, the next run on Skillsoft's
# engagement (and its hypothesis), the second corrections, the date rows.
#
# DELIBERATE BREAKS, each caught, restored byte-identical (cmp; the EXIT trap too) or rolled back, with its control:
#   RF  the retire route skips the status          PB  the page shows the recorded note as current
#   L54 the finality trigger disabled              RR  one <table>_retired_with_status CHECK dropped
#   FD  each of the five clauses removed           SP  the record line names no request

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
. scripts/lib/customer_side.sh
. scripts/lib/hypothesis.sh
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
psql -X -At -d lvrf_prodcopy -c "SELECT 1" > /dev/null 2>&1 || { echo "REFUSING: lvrf_prodcopy is missing (run scripts/restore_prod_copy.sh)"; exit 1; }

VERIFY_DB=lvrf_verifyd2records
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3446; VITE_PORT=5446; CDP_PORT=9546
BASE="http://127.0.0.1:${PORT}"
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_d2r.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
WRITER=server/lib/institutionFactWriter.ts; BNOTE=client/src/components/BasisNote.tsx; SPAGE=client/src/pages/StoryPage.tsx
EDITED=("$WRITER" "$BNOTE" "$SPAGE")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
PASS=0; FAIL=0; CHROME_PID=""
step() { echo; echo "==> $*"; }
ok()   { PASS=$((PASS + 1)); echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL  $*"; }
cleanup() {
  stop_port "$PORT"; stop_port "$VITE_PORT"
  [ -n "$CHROME_PID" ] && kill "$CHROME_PID" 2>/dev/null || true
  for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" || { cp "$W/$(basename "$f").orig" "$f"; echo "  (EXIT trap restored $f)"; }; done
  sleep 1; [ -n "${KEEP_DB:-}" ] || dropdb --if-exists "$VERIFY_DB" 2>/dev/null || true
  rm -rf "$W/chrome"
}
. scripts/lib/finish.sh
trap finish EXIT
q() { psql -X -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -c "$1"; }
J() { node -e 'const a=process.argv.slice(1);const o={};for(let i=0;i<a.length;i+=2){let v=a[i+1];try{if(/^[\[{]|^-?\d+(\.\d+)?$|^(true|false|null)$/.test(v))v=JSON.parse(v)}catch{}o[a[i]]=v}console.log(JSON.stringify(o))' "$@"; }
req() {  # METHOD PATH [BODY] [ACTOR] — status in $CODE, body in $W/r.json (the verify header, on the clone only)
  if [ "$1" = GET ]; then CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -H "x-actor-person-id: ${4:-$S}" "$BASE$2")"
  else CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "Origin: http://localhost:$VITE_PORT" -H "x-actor-person-id: ${4:-$S}" -d "$3" "$BASE$2")"; fi
}
rj() { node -e "const b=require('$W/r.json'); console.log($1)"; }
said() { node -e "try{const b=require('$W/r.json');console.log(b.message!==undefined?b.message:JSON.stringify(b))}catch{console.log('')}"; }
expect() {  # METHOD PATH BODY STATUS LABEL [SUBSTRING] [ACTOR]
  req "$1" "$2" "$3" "${7:-}"; local m; m="$(said)"
  if [ "$CODE" = "$4" ] && { [ -z "${6:-}" ] || printf '%s' "$m" | has -F -- "$6"; }; then ok "$5 -> $CODE${6:+: \"$(printf '%s' "$m" | cut -c1-140)\"}"; else bad "$5 -> $CODE (expected $4${6:+ naming \"$6\"})  $(printf '%s' "$m" | head -c 300)"; fi
}
# SQL in a transaction always rolled back: ROLE (lvrf_app, lvrf_owner or superuser), the actor set, then SQL. Verbose, so
# a refusal shows its constraint's name.
tx() {  # ROLE SQL [ACTOR] [SETUP]
  printf "\\\\set VERBOSITY verbose\nBEGIN;\n%s\n%s\nSELECT set_config('lvrf.actor_person_id', '%s', true);\n%s;\nSELECT 'ACCEPTED';\nROLLBACK;\n" \
    "${4:-}" "$([ "$1" = superuser ] || echo "SET LOCAL ROLE $1;")" "${3:-$S}" "$2" | psql -X -q -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" 2>&1 || true
}
refused() {  # LABEL ROLE SQL NEEDLE [ACTOR] [SETUP] — refused, the output naming NEEDLE (a sentence or a constraint)
  local out; out="$(tx "$2" "$3" "${5:-}" "${6:-}")"
  if printf '%s' "$out" | has -F ACCEPTED; then bad "$1: accepted"; return; fi
  printf '%s' "$out" | has -F -- "$4" && ok "$1 → refused ($2): \"$(printf '%s' "$out" | grep -m1 -o 'ERROR: .*' | cut -c8-170)\"" || bad "$1: refused, not by \"$4\": $(printf '%s' "$out" | grep -m2 -E 'ERROR|CONSTRAINT' | tr '\n' ' ' | cut -c1-300)"
}
admitted() {  # LABEL ROLE SQL [ACTOR] [SETUP]
  local out; out="$(tx "$2" "$3" "${4:-}" "${5:-}")"
  printf '%s' "$out" | has -F ACCEPTED && ok "$1 → admitted ($2)" || bad "$1: $(printf '%s' "$out" | grep -m1 ERROR | cut -c1-240)"
}
trig() { q "SELECT count(DISTINCT t.tgname) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal"; }
reharden() {
  psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/hard2.log" 2>&1 && [ "$(trig)" = "253" ] \
    && ok "  ...hardening.sql re-applied: every function as declared, 253 triggers" || bad "  ...re-harden: $(grep -m2 ERROR "$W/hard2.log")"
}
fnbreak() {  # FUNCTION OLD NEW — a hardening.sql function with one piece replaced, on the clone only
  python3 - "$W/fnbreak.sql" "$1" "$2" "$3" <<'PY'
import re, sys
out, name, a, b = sys.argv[1:5]
s = open('db/hardening.sql').read()
m = re.search(r"CREATE OR REPLACE FUNCTION " + name + r"\(.*?\n(?:END )?\$\$;\n", s, re.S)
fn = m.group(0); assert fn.count(a) == 1, a
open(out, 'w').write(fn.replace(a, b))
PY
  psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f "$W/fnbreak.sql" > /dev/null
}
edit() { local _tok; _tok="$(served_token "$1")"; python3 - "$1" "$2" "$3" <<'PY'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) == 1, (p, a, s.count(a)); open(p, 'w').write(s.replace(a, b))
PY
  local _rc=$?; [ "$_rc" = 0 ] || return "$_rc"
  served_wait "$1" "$_tok" || true
}
restore() { local _tok; _tok="$(served_token "$1")"; cp "$W/$(basename "$1").orig" "$1"; cmp -s "$W/$(basename "$1").orig" "$1" && ok "  ...$1 restored byte-identical" || bad "  ...$1 restore differs"; served_wait "$1" "$_tok" || true; }
start_server() {
  LVRF_PUBLIC_ORIGIN="http://localhost:$VITE_PORT" NODE_ENV=development LVRF_ALLOW_ACTOR_HEADER=1 DATABASE_URL="$VERIFY_URL" PORT="$PORT" npx tsx server/index.ts > "$W/server.log" 2>&1 &
  for _ in $(seq 1 60); do curl -s -o /dev/null "$BASE/api/health" && return 0; sleep 0.5; done; return 1
}
restart_server() { stop_port "$PORT"; sleep 1; start_server || bad "server restart: $(tail -3 "$W/server.log")"; }
walk() {  # MODE TAG [ENV...] — the log in $W/<tag>.log, kept in $OUT
  local mode="$1" tag="$2"; shift 2
  env VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" "$@" node scripts/lib/d2_walk.mjs "$mode" > "$W/$tag.log" 2>&1 \
    || echo "FAIL  $mode: the walk crashed: $(tail -3 "$W/$tag.log" | tr '\n' ' ')" >> "$W/$tag.log"
  cp "$W/$tag.log" "$OUT/$tag.log"
}
tally() {
  while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; esac; done < "$1"
  grep -q '^DONE' "$1" || bad "the walk did not finish: $(tail -3 "$1" | tr '\n' ' ')"
}
caught() {  # LOG REGEX LABEL — a break's walk must FAIL on that check
  grep -Eq "^FAIL  .*($2)" "$1" && ok "$3 → caught: $(grep -m1 -E "^FAIL  .*($2)" "$1" | cut -c7-170)" || bad "$3: not caught: $(grep -m3 '^FAIL' "$1" | tr '\n' ' ' | cut -c1-300)"
}
clean() {  # LOG LABEL — a control: no FAIL, and the walk finished
  ! grep -q '^FAIL' "$1" && grep -q '^DONE' "$1" && ok "$2" || bad "$2: $(grep -m2 '^FAIL' "$1" | tr '\n' ' ' | cut -c1-300)"
}
md5row() { q "SELECT md5(to_jsonb(x)::text) FROM $1 x WHERE id = '$2'"; }

step "1. Typecheck; plain words"
(cd client && npx tsc -b) > "$W/tsc.log" 2>&1 && ok "client tsc -b" || bad "client tsc: $(head -5 "$W/tsc.log")"
npx tsc --noEmit -p tsconfig.json > "$W/tsc_s.log" 2>&1 && ok "server tsc" || bad "server tsc: $(head -5 "$W/tsc_s.log")"
node scripts/check_plain_words.mjs > "$W/plain.log" 2>&1 && ok "plain words: $(tail -1 "$W/plain.log")" || bad "plain words: $(grep -m3 HIT "$W/plain.log")"

step "2. Clone the 14 Nov copy, migrate to 0058, own, harden; the steward's session; servers"
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" lvrf_prodcopy || { bad "clone"; exit 1; }
RUNS0="$(q "SELECT md5(string_agg(md5(r::text), '' ORDER BY id)) FROM value_runs r")"
migrate_clone "$VERIFY_DB" > "$W/migrate.log" 2>&1 && ok "migrated to 0058" || { bad "migrate: $(tail -5 "$W/migrate.log")"; exit 1; }
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/ownership.sql > /dev/null 2>&1 && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/hard.log" 2>&1 \
  && ok "owned and hardened (0 ERROR lines)" || { bad "hardening: $(grep -m2 ERROR "$W/hard.log")"; exit 1; }
[ "$(trig)" = "253" ] && ok "253 triggers (§46 section 41: +16)" || bad "triggers: $(trig)"
DRIFT="$(DATABASE_URL="$VERIFY_URL" node scripts/check_schema_drift.mjs 2>&1 | tail -1)"
printf '%s' "$DRIFT" | has "schema drift: none (journal 59 migrations, newest 0058_d2_records" && ok "drift: none ($DRIFT)" || bad "drift: $DRIFT"
[ "$(q "SELECT md5(string_agg(md5(r::text), '' ORDER BY id)) FROM value_runs r")" = "$RUNS0" ] && ok "every run byte-identical after 0058 and hardening ($(q "SELECT count(*) FROM value_runs") runs)" || bad "a run changed"
S="$(q "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id LIMIT 1")"; S_EMAIL="$(q "SELECT email FROM persons WHERE id = '$S'")"
S_NAME="$(q "SELECT full_name FROM persons WHERE id = '$S'")"
TEN="$(q "SELECT tenant_id FROM persons WHERE id = '$S'")"; TS="$(date +%s)"
PW="verification-password-$TS"
HASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
q "UPDATE person_credentials SET revoked_at = now() WHERE person_id = '$S' AND revoked_at IS NULL" > /dev/null
q "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$S', '$HASH', 'verify')" > /dev/null
X="$(q "INSERT INTO persons (tenant_id, full_name, email) VALUES ('$TEN', 'Staff X (§46 fixture, invented)', 'x.$TS@k46.example') RETURNING id" | head -1)"
start_server && ok "API up on $PORT" || { bad "server: $(tail -5 "$W/server.log")"; exit 1; }
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 80); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
ok "vite $VITE_PORT, Chrome $CDP_PORT"
d() { q "SELECT to_char((now() AT TIME ZONE 'UTC')::date + ($1), 'YYYY-MM-DD')"; }  # a UTC date, N days from today
D1="$(d 1)"; D2="$(d 2)"
SKILL="$(q "SELECT id FROM institutions WHERE name = 'Skillsoft' AND deleted_at IS NULL")"
CURIA="$(q "SELECT id FROM institutions WHERE name = 'Curia' AND deleted_at IS NULL AND superseded_by_id IS NULL")"
FACT="$(q "SELECT id FROM institution_facts WHERE id::text LIKE 'f1e2385e%'")"
[ -n "$FACT" ] && [ -n "$SKILL" ] && [ -n "$CURIA" ] && ok "the copy holds f1e2385e (Skillsoft), Curia" || { bad "fixtures missing"; exit 1; }

step "3. RF: a fact retired"
NC="institution_facts_retire"   # both CHECKs' names begin so: _retired_with_status and _retirement_is_complete
F2="$(q "SELECT id FROM institution_facts WHERE institution_id <> '$SKILL' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY id LIMIT 1")"
RS="'Verification: retired by SQL, rolled back.'"
refused "three marks: no reason" lvrf_app "UPDATE institution_facts SET deleted_at = now(), status = 'retired', retired_by_person_id = '$S' WHERE id = '$F2'" "$NC"
refused "three marks: no retirer" lvrf_app "UPDATE institution_facts SET deleted_at = now(), status = 'retired', retirement_reason = $RS WHERE id = '$F2'" "$NC"
refused "three marks: no status retired" lvrf_app "UPDATE institution_facts SET deleted_at = now(), retired_by_person_id = '$S', retirement_reason = $RS WHERE id = '$F2'" "$NC"
refused "three marks: no deleted_at" lvrf_app "UPDATE institution_facts SET status = 'retired', retired_by_person_id = '$S', retirement_reason = $RS WHERE id = '$F2'" "$NC"
refused "a reason of 11 characters" lvrf_app "UPDATE institution_facts SET deleted_at = now(), status = 'retired', retired_by_person_id = '$S', retirement_reason = 'Eleven char' WHERE id = '$F2'" "institution_facts_retirement_is_complete"
refused "NULL input: the reason NULL with the other three set" lvrf_app "UPDATE institution_facts SET deleted_at = now(), status = 'retired', retired_by_person_id = '$S', retirement_reason = NULL WHERE id = '$F2'" "institution_facts_retirement_is_complete"
refused "NULL input: the retirer NULL with the other three set" lvrf_app "UPDATE institution_facts SET deleted_at = now(), status = 'retired', retired_by_person_id = NULL, retirement_reason = $RS WHERE id = '$F2'" "institution_facts_retirement_is_complete"
refused "NULL input: the status NULL with the other three marks set (NOT NULL and the REC (b) CHECK set aside; the four-mark CHECK refuses)" superuser "UPDATE institution_facts SET deleted_at = now(), status = NULL, retired_by_person_id = '$S', retirement_reason = $RS WHERE id = '$F2'" "\"institution_facts_retirement_is_complete\"" "$S" "ALTER TABLE institution_facts ALTER COLUMN status DROP NOT NULL; ALTER TABLE institution_facts DROP CONSTRAINT institution_facts_retired_with_status; SET LOCAL session_replication_role = replica;"
refused "NULL input: a current fact with a NULL status (both CHECKs read NULL as not retired, definitely true; the column's NOT NULL refuses it)" lvrf_app "UPDATE institution_facts SET status = NULL WHERE id = '$F2'" "null value in column \"status\""
refused "a reason on a current fact (the marks of a retirement without one)" lvrf_app "UPDATE institution_facts SET retirement_reason = $RS WHERE id = '$F2'" "institution_facts_retirement_is_complete"
admitted "  ...control: the four marks together (rolled back)" lvrf_app "UPDATE institution_facts SET deleted_at = now(), status = 'retired', retired_by_person_id = '$S', retirement_reason = $RS WHERE id = '$F2'"
RETIRE="/api/institutions/$SKILL/facts/$FACT/retire"
expect POST "$RETIRE" "$(J retirement_reason 'Too short.')" 422 "the route: a reason under 12 characters" "at least 12 characters"
expect POST "$RETIRE" "$(J retirement_reason 'Verification: by a member of staff who is not the steward.')" 403 "the route without a steward (X, staff)" "steward" "$X"
SKILL_ENG="$(q "SELECT r.engagement_id FROM value_runs r WHERE r.payload::text LIKE '%$FACT%' ORDER BY r.created_at DESC LIMIT 1")"
SEALED="$(q "SELECT id FROM value_runs WHERE payload::text LIKE '%$FACT%' ORDER BY created_at DESC LIMIT 1")"; SEALED_MD5="$(q "SELECT md5(payload::text) FROM value_runs WHERE id = '$SEALED'")"
[ -n "$SEALED" ] && ok "run ${SEALED:0:8} sealed f1e2385e before its retirement" || bad "no run seals f1e2385e on this copy"
R_REASON="Verification: this fact has no source on record (§46 rehearsal on the clone)."
F_VALUE="$(q "SELECT value_text FROM institution_facts WHERE id = '$FACT'")"
A0="$(q "SELECT count(*) FROM governance_acts WHERE subject_id = '$FACT' AND act = 'withdraw'")"
walk retire rf INST="$SKILL" FACT="$FACT" VALUE="$F_VALUE" REASON="$R_REASON"; tally "$W/rf.log"
[ "$(q "SELECT (deleted_at IS NOT NULL) || '|' || status || '|' || retired_by_person_id || '|' || retirement_reason FROM institution_facts WHERE id = '$FACT'")" = "true|retired|$S|$R_REASON" ] \
  && ok "  ...f1e2385e carries the four marks: deleted_at, retired, by the steward, the reason" || bad "  ...marks: $(q "SELECT deleted_at, status, retired_by_person_id, retirement_reason FROM institution_facts WHERE id = '$FACT'")"
[ "$(q "SELECT count(*) FROM governance_acts WHERE subject_table = 'institution_facts' AND subject_id = '$FACT' AND act = 'withdraw' AND actor_person_id = '$S' AND reason = '$R_REASON' AND route = 'POST /api/institutions/:institutionId/facts/:factId/retire'")" = "$((A0 + 1))" ] \
  && ok "  ...one withdraw act, by the steward, with the reason, naming the route" || bad "  ...acts: $(q "SELECT act, route FROM governance_acts WHERE subject_id = '$FACT'")"
[ "$(q "SELECT md5(payload::text) FROM value_runs WHERE id = '$SEALED'")" = "$SEALED_MD5" ] && ok "  ...run ${SEALED:0:8}, sealed before, keeps it (its payload byte-identical)" || bad "  ...the sealed run changed"
expect POST "$RETIRE" "$(J retirement_reason 'Verification: a second retirement of the same fact.')" 409 "  ...a second retirement" "already retired"
# The next run on Skillsoft's engagement (a fixture by route, not proven through the page): it does not seal the fact.
req POST "/api/engagements/$SKILL_ENG/produce-run" "$(J note 'Verification: the run after the retirement (§46 RF).' source_fixture verify_d2_records)"
if [ "$CODE" = "409" ] && said | has -i "hypothes"; then state_hypothesis "$SKILL_ENG" > "$W/hyp.log" 2>&1 || bad "hypothesis: $(tail -2 "$W/hyp.log")"
  req POST "/api/engagements/$SKILL_ENG/produce-run" "$(J note 'Verification: the run after the retirement (§46 RF).' source_fixture verify_d2_records)"; fi
NEXT="$(rj 'b.value_run_id ?? ""' 2>/dev/null || true)"
[ "$CODE" = "201" ] && [ -n "$NEXT" ] && ok "the next run on Skillsoft's engagement, ${NEXT:0:8} (by route, not proven through the page)" || bad "produce-run: $CODE $(said)"
[ -n "$NEXT" ] && [ "$(q "SELECT (payload::text LIKE '%$FACT%')::text FROM value_runs WHERE id = '$NEXT'")" = "false" ] && [ "$(q "SELECT jsonb_typeof(payload->'institutionFacts') FROM value_runs WHERE id = '$NEXT'")" = "array" ] \
  && ok "  ...it does not seal the retired fact (its institutionFacts holds $(q "SELECT jsonb_array_length(payload->'institutionFacts') FROM value_runs WHERE id = '$NEXT'"))" || bad "  ...the next run seals f1e2385e, or has no institutionFacts"
# RF break: the retire route skips the status.
edit "$WRITER" "SET deleted_at = now(), status = 'retired', retired_by_person_id = \$2" "SET deleted_at = now(), retired_by_person_id = \$2"
restart_server
F3="$(q "SELECT id FROM institution_facts WHERE institution_id = '$CURIA' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY id LIMIT 1")"
[ -z "$F3" ] && F3="$F2"
F3_INST="$(q "SELECT institution_id FROM institution_facts WHERE id = '$F3'")"
req POST "/api/institutions/$F3_INST/facts/$F3/retire" "$(J retirement_reason 'Verification: the break, the status skipped.')"
[ "$CODE" != "200" ] && said | has "institution_facts_retire\|retired\|Retir" && [ "$(q "SELECT deleted_at IS NULL FROM institution_facts WHERE id = '$F3'")" = "t" ] \
  && ok "RF: the route skips the status → caught: $CODE \"$(said | cut -c1-150)\"; nothing written" || bad "RF: not caught: $CODE $(said)"
restore "$WRITER"; restart_server

step "4. PB: a pack-basis note corrected"
LAR="$(q "SELECT id FROM business_metrics WHERE id::text LIKE '42727e05%'")"; TRIR="$(q "SELECT id FROM business_metrics WHERE id::text LIKE 'af2c9062%'")"
LAR_EV="$(q "SELECT id FROM evidence WHERE id::text LIKE '4738c751%'")"; TRIR_EV="$(q "SELECT id FROM evidence WHERE id::text LIKE '4734d5fe%'")"
LAR_INST="$(q "SELECT institution_id FROM business_metrics WHERE id = '$LAR'")"
[ "$LAR_INST" = "$CURIA" ] && [ "$(q "SELECT pack_basis_evidence_id IS NULL FROM business_metrics WHERE id = '$LAR'")" = "t" ] && ok "LAR is Curia's, its basis set before 0052 (no pack_basis_evidence_id); its note is observation ${LAR_EV:0:8}" || bad "LAR fixture"
OLD_NOTE="$(q "SELECT summary FROM evidence WHERE id = '$LAR_EV'")"
EV_MD5="$(md5row evidence "$LAR_EV")"; M_MD5="$(md5row business_metrics "$LAR")"
PB_NOTE="Verification: Curia's lot acceptance rate is the entry's measure, computed over lots started (§46 rehearsal on the clone)."
PB_REASON="Verification: the recorded note does not say why the metric is an instance of the entry."
walk basis pb INST="$CURIA" METRIC="$LAR" ROW="$LAR_EV" NOTE="$PB_NOTE" REASON="$PB_REASON" OLD="$OLD_NOTE"; tally "$W/pb.log"
C1="$(q "SELECT id FROM pack_basis_note_corrections WHERE business_metric_id = '$LAR' AND corrects_id IS NULL")"
[ -n "$C1" ] && [ "$(q "SELECT note_evidence_id || '|' || note || '|' || reason || '|' || corrected_by_person_id FROM pack_basis_note_corrections WHERE id = '$C1'")" = "$LAR_EV|$PB_NOTE|$PB_REASON|$S" ] \
  && ok "  ...one correction ${C1:0:8}: the note's row ${LAR_EV:0:8}, the note, the reason, by the steward" || bad "  ...the correction: $(q "SELECT * FROM pack_basis_note_corrections WHERE business_metric_id = '$LAR'")"
[ "$(q "SELECT count(*) FROM governance_acts WHERE act = 'correct' AND subject_table = 'business_metrics' AND subject_id = '$LAR' AND result_table = 'pack_basis_note_corrections' AND result_id = '$C1' AND actor_person_id = '$S'")" = "1" ] \
  && ok "  ...its correct act, the metric its subject, the correction its result" || bad "  ...no correct act"
[ "$(md5row evidence "$LAR_EV")" = "$EV_MD5" ] && [ "$(md5row business_metrics "$LAR")" = "$M_MD5" ] && ok "  ...the evidence row holding the note and the metric byte-identical" || bad "  ...the evidence row or the metric changed"
PBR="/api/business-metrics/$LAR/basis-note-corrections"
expect POST "$PBR" "$(J note "$PB_NOTE" reason 'Verification: the same note again.')" 422 "the route: a correction identical to the note it replaces" "The corrected note is the same as the note it replaces."
expect POST "$PBR" "$(J note "  $(printf '%s' "$PB_NOTE" | tr '[:lower:]' '[:upper:]' | sed 's/ /   /g')  " reason 'Verification: the same note, other case and spaces.')" 422 "  ...the same note in other case and spacing" "the same as the note it replaces"
LAR_MEASURE="$(q "SELECT im.name FROM business_metrics bm JOIN industry_measures im ON im.id = bm.industry_measure_id WHERE bm.id = '$LAR'")"
expect POST "$PBR" "$(J note "$LAR_MEASURE" reason "Verification: the entry's name as the note.")" 422 "  ...one repeating the entry's name" "repeats the entry's name"
LAR_CLAIM="$(q "SELECT c.claim FROM capability_industry_measures c JOIN capabilities cap ON cap.id = c.capability_id JOIN business_metrics bm ON bm.industry_measure_id = c.industry_measure_id WHERE bm.id = '$LAR' AND cap.institution_id = bm.institution_id LIMIT 1")"
if [ -n "$LAR_CLAIM" ]; then expect POST "$PBR" "$(J note "$LAR_CLAIM" reason "Verification: the capability's claim as the note.")" 422 "  ...one repeating the capability's claim" "repeats the capability's claim"
else bad "no capability claims LAR's entry on this copy"; fi
expect POST "$PBR" "$(J note 'Verification: a corrected note on the wrong row.' reason 'Verification: D5, another row named.' note_evidence_id "$TRIR_EV")" 422 "  ...naming a row that is not this metric's note (D5)" "is not this metric's basis note"
expect POST "$PBR" "$(J note 'Verification: the second correction replaces the first.' reason 'Verification: a later correction.')" 201 "a second correction (by route, not proven through the page)"
C2="$(rj b.correction_id)"
[ "$(q "SELECT corrects_id FROM pack_basis_note_corrections WHERE id = '$C2'")" = "$C1" ] && ok "  ...it replaces the first (corrects_id ${C1:0:8})" || bad "  ...corrects_id"
# The database's half, as lvrf_app (the steward the actor), rolled back.
PBI() { printf "INSERT INTO pack_basis_note_corrections (tenant_id, institution_id, business_metric_id, note_evidence_id, corrects_id, note, reason, corrected_by_person_id) VALUES ('%s', '%s', '%s', '%s', %s, %s, %s, '%s')" "$TEN" "$1" "$2" "$3" "$4" "$5" "$6" "${7:-$S}"; }
TRIR_INST="$(q "SELECT institution_id FROM business_metrics WHERE id = '$TRIR'")"
TRIR_OLD="$(q "SELECT summary FROM evidence WHERE id = '$TRIR_EV'" | sed "s/'/''/g")"
refused "SQL: a note identical to the one it replaces" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$TRIR_EV" NULL "'$TRIR_OLD'" "'Verification: identical, by SQL.'")" "The corrected note is the same as the note it replaces."
TRIR_MEASURE="$(q "SELECT im.name FROM business_metrics bm JOIN industry_measures im ON im.id = bm.industry_measure_id WHERE bm.id = '$TRIR'" | sed "s/'/''/g")"
refused "SQL: the entry's name" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$TRIR_EV" NULL "'$TRIR_MEASURE'" "'Verification: the name, by SQL.'")" "repeats the entry's name"
TRIR_CLAIM="$(q "SELECT c.claim FROM capability_industry_measures c JOIN capabilities cap ON cap.id = c.capability_id JOIN business_metrics bm ON bm.industry_measure_id = c.industry_measure_id WHERE bm.id = '$TRIR' AND cap.institution_id = bm.institution_id LIMIT 1" | sed "s/'/''/g")"
[ -n "$TRIR_CLAIM" ] && refused "SQL: the capability's claim" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$TRIR_EV" NULL "'$TRIR_CLAIM'" "'Verification: the claim, by SQL.'")" "repeats the capability's claim" || bad "no claim on TRIR's entry"
refused "SQL (D5, before 0052): another account's observation named" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$LAR_EV" NULL "'Verification: the wrong row.'" "'Verification: D5 by SQL.'")" "is not this metric's basis note"
NOT_OBS="$(q "SELECT id FROM evidence WHERE institution_id = '$TRIR_INST' AND kind <> 'observation' LIMIT 1")"
refused "SQL (D5, before 0052): an evidence row that is not an observation at a pack basis" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$NOT_OBS" NULL "'Verification: the wrong row.'" "'Verification: D5 by SQL.'")" "is not this metric's basis note"
refused "SQL: a correction by someone not the steward" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$TRIR_EV" NULL "'Verification: by X.'" "'Verification: by X, by SQL.'" "$X")" "Only the steward corrects a basis note" "$X"
refused "SQL: a first correction when one exists (a fork)" lvrf_app "$(PBI "$CURIA" "$LAR" "$LAR_EV" NULL "'Verification: a fork.'" "'Verification: a fork, by SQL.'")" "already corrected"
refused "SQL: a correction of an earlier correction (a fork)" lvrf_app "$(PBI "$CURIA" "$LAR" "$LAR_EV" "'$C1'" "'Verification: a fork.'" "'Verification: a fork, by SQL.'")" "names another"
refused "NULL input: the note NULL" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$TRIR_EV" NULL NULL "'Verification: a NULL note.'")" "null value in column \"note\""
refused "NULL input: the reason NULL" lvrf_app "$(PBI "$TRIR_INST" "$TRIR" "$TRIR_EV" NULL "'Verification: a NULL reason.'" NULL)" "null value in column \"reason\""
refused "  ...pack_basis_note_corrections_note_stated, NOT NULL set aside (definite under NULL)" superuser "INSERT INTO pack_basis_note_corrections SELECT (jsonb_populate_record(NULL::pack_basis_note_corrections, to_jsonb(c) || jsonb_build_object('id', gen_random_uuid(), 'note', NULL))).* FROM pack_basis_note_corrections c WHERE id = '$C1'" "pack_basis_note_corrections_note_stated" "$S" "ALTER TABLE pack_basis_note_corrections ALTER COLUMN note DROP NOT NULL; SET LOCAL session_replication_role = replica;"
refused "  ...pack_basis_note_corrections_reason_stated, NOT NULL set aside" superuser "INSERT INTO pack_basis_note_corrections SELECT (jsonb_populate_record(NULL::pack_basis_note_corrections, to_jsonb(c) || jsonb_build_object('id', gen_random_uuid(), 'reason', NULL))).* FROM pack_basis_note_corrections c WHERE id = '$C1'" "pack_basis_note_corrections_reason_stated" "$S" "ALTER TABLE pack_basis_note_corrections ALTER COLUMN reason DROP NOT NULL; SET LOCAL session_replication_role = replica;"
refused "SQL: UPDATE of a correction (lvrf_app)" lvrf_app "UPDATE pack_basis_note_corrections SET note = 'x' WHERE id = '$C1'" "permission denied"
refused "SQL: UPDATE of a correction (the owner)" lvrf_owner "UPDATE pack_basis_note_corrections SET note = 'x' WHERE id = '$C1'" "is final"
refused "SQL: DELETE of a correction (lvrf_app)" lvrf_app "DELETE FROM pack_basis_note_corrections WHERE id = '$C1'" "permission denied"
refused "SQL: DELETE of a correction (the owner)" lvrf_owner "DELETE FROM pack_basis_note_corrections WHERE id = '$C2'" "never deleted"
# D5 after 0052: a metric whose basis was set since names its note's row; another observation of its account is refused.
expect POST /api/account-inputs "$(J institution "$(J name "Linden Works (§46 fixture, invented)" industry_slug manufacturing classification_note 'Verification: classified for §46.')" persons "[$(J full_name 'K46 owner (invented)' email "owner.$TS@k46.example" title Owner)]")" 201 "fixture account B (by route, not proven through the page)"
IB="$(rj b.institution_id)"; OWNER="$(rj b.person_ids[0])"
make_customer_side "$IB" "$OWNER"
expect POST "/api/institutions/$IB/offerings" "$(J offering_key skillsoft_compliance_suite capability_name 'K46 capability' owner_person_id "$OWNER" is_primary false basis 'Verification: EHS solution.')" 201 "  ...an offering, with its capability"
CAPB="$(q "SELECT id FROM capabilities WHERE institution_id = '$IB' AND name = 'K46 capability'")"
ENTRY="$(q "SELECT im.id FROM industry_measures im JOIN industries i ON i.id = im.industry_id WHERE i.slug = 'manufacturing' AND im.deleted_at IS NULL AND im.superseded_by_id IS NULL ORDER BY im.name LIMIT 1")"
CLAIMB="Verification: the capability moves this entry through its training (a K46 claim)."
expect POST "/api/capabilities/$CAPB/industry-measures" "$(J industry_measure_id "$ENTRY" claim "$CLAIMB")" 201 "  ...a claim on ${ENTRY:0:8}"
expect POST "/api/institutions/$IB/value-outcomes" "$(J engagement_name 'K46 engagement' engagement_owner_person_id "$OWNER" capability_name 'K46 capability' metric "$(J name 'K46 metric' unit 'per lot.' direction increase source_system 'verification system of record' owner_person_id "$OWNER")" baseline_value 0 baseline_measured_at "${D1}T00:00:00Z")" 201 "  ...an outcome, its baseline 0 dated $D1 (today + 1, admitted)"
MB="$(rj b.business_metric_id)"; OB="$(rj b.value_outcome_id)"
expect POST "/api/business-metrics/$MB/pack-basis" "$(J industry_measure_id "$ENTRY" basis_note 'Verification: the K46 metric is the entry measured on this account.')" 201 "  ...its pack basis (after 0052: the metric names its note)"
MB_EV="$(q "SELECT pack_basis_evidence_id FROM business_metrics WHERE id = '$MB'")"
OTHER_OBS="$(q "INSERT INTO evidence (evidence_form, institution_id, kind, summary, provenance, confidence, captured_by_person_id, about_institution_id) VALUES ('statement', '$IB', 'observation', 'Verification: a second pack-basis observation.', 'Asserted at pack basis by $S_NAME', 'low', '$S', '$IB') RETURNING id" | head -1)"
refused "SQL (D5, after 0052): another observation at a pack basis on the same account" lvrf_app "$(PBI "$IB" "$MB" "$OTHER_OBS" NULL "'Verification: the wrong row after 0052.'" "'Verification: D5 by SQL.'")" "is not this metric's basis note"
admitted "  ...control: the metric's own note row" lvrf_app "$(PBI "$IB" "$MB" "$MB_EV" NULL "'Verification: the right row after 0052.'" "'Verification: D5 control.'")"
expect POST "/api/business-metrics/$MB/basis-note-corrections" "$(J note "$CLAIMB" reason "Verification: the claim as the note.")" 422 "the route, account B: the claim as the note" "repeats the capability's claim"
# PB break: the page shows the recorded note as current.
walk basis-read pb_c0 INST="$CURIA" METRIC="$LAR" NOTE='Verification: the second correction replaces the first.' OLD="$OLD_NOTE"; clean "$W/pb_c0.log" "the page shows the second correction as the note, the recorded one beside it"
edit "$BNOTE" "const current = note.current?.note ?? note.recorded_note;" "const current = note.recorded_note;"
walk basis-read pb_b INST="$CURIA" METRIC="$LAR" NOTE='Verification: the second correction replaces the first.' OLD="$OLD_NOTE"
caught "$W/pb_b.log" "the note as it stands is the correction" "PB: the page shows the recorded note as current"
restore "$BNOTE"
walk basis-read pb_c INST="$CURIA" METRIC="$LAR" NOTE='Verification: the second correction replaces the first.' OLD="$OLD_NOTE"; clean "$W/pb_c.log" "  ...control: restored, the correction shows as the note again"

step "5. L54: a reviewed note final; corrected"
CAIDI="$(q "SELECT id FROM research_results WHERE id::text LIKE 'e9360c7a%'")"; NHR="$(q "SELECT id FROM research_results WHERE id::text LIKE '8cb6523a%'")"
CAIDI_M="$(q "SELECT industry_measures_id FROM research_results WHERE id = '$CAIDI'")"
SLUG="$(q "SELECT i.slug FROM industry_measures m JOIN industries i ON i.id = m.industry_id WHERE m.id = '$CAIDI_M'")"
CAIDI_OLD="$(q "SELECT review_note FROM research_results WHERE id = '$CAIDI'")"
RR_MD5="$(md5row research_results "$CAIDI")"
ACC_MD5="$(q "SELECT md5(string_agg(to_jsonb(a)::text, '' ORDER BY a.id)) FROM governance_acts a WHERE a.subject_id = '$CAIDI' OR a.result_id = '$CAIDI'")"
[ -n "$CAIDI" ] && [ -n "$SLUG" ] && ok "CAIDI's result ${CAIDI:0:8} (accepted, on the $SLUG pack), Net heat rate's ${NHR:0:8}" || bad "L54 fixtures"
refused "an UPDATE of a reviewed note (lvrf_app)" lvrf_app "UPDATE research_results SET review_note = 'Verification: rewritten.' WHERE id = '$CAIDI'" "research_results_review_final"
refused "  ...as the owner" lvrf_owner "UPDATE research_results SET review_note = 'Verification: rewritten.' WHERE id = '$CAIDI'" "research_results_review_final"
refused "an UPDATE of reviewed_at" lvrf_owner "UPDATE research_results SET reviewed_at = now() WHERE id = '$CAIDI'" "research_results_review_final"
refused "an UPDATE of review_state" lvrf_owner "UPDATE research_results SET review_state = 'rejected' WHERE id = '$CAIDI'" "research_results_review_final"
refused "an UPDATE of the reviewer" lvrf_owner "UPDATE research_results SET reviewed_by_person_id = '$X' WHERE id = '$CAIDI'" "research_results_review_final"
out="$(tx lvrf_owner "UPDATE research_results SET field_name = field_name WHERE id = '$CAIDI'; SELECT 'KEPT:' || (reviewed_at = (SELECT reviewed_at FROM research_results WHERE id = '$CAIDI'))::text FROM research_results WHERE id = '$CAIDI'")"
printf '%s' "$out" | has -F ACCEPTED && printf '%s' "$out" | has -F "KEPT:true" && ok "an UPDATE of another column of a reviewed result is admitted, and reviewed_at is kept (not restamped)" || bad "another column: $(printf '%s' "$out" | grep -m2 -E 'ERROR|KEPT')"
L_NOTE="Verification: isolates restoration speed (§46 rehearsal on the clone)."
L_REASON="Verification: the accepted note is SAIDI's, not CAIDI's."
walk review l54 SLUG="$SLUG" MEASURE="$CAIDI_M" RESULT="$CAIDI" NOTE="$L_NOTE" REASON="$L_REASON" OLD="$CAIDI_OLD"; tally "$W/l54.log"
LC1="$(q "SELECT id FROM research_result_note_corrections WHERE research_result_id = '$CAIDI' AND corrects_id IS NULL")"
[ -n "$LC1" ] && [ "$(q "SELECT note || '|' || replaces_note || '|' || reason || '|' || corrected_by_person_id FROM research_result_note_corrections WHERE id = '$LC1'")" = "$L_NOTE|$CAIDI_OLD|$L_REASON|$S" ] \
  && ok "  ...one correction ${LC1:0:8}: the note, the note it replaces frozen, the reason, by the steward" || bad "  ...the correction: $(q "SELECT * FROM research_result_note_corrections WHERE research_result_id = '$CAIDI'")"
[ "$(q "SELECT count(*) FROM governance_acts WHERE act = 'correct' AND subject_table = 'research_results' AND subject_id = '$CAIDI' AND result_table = 'research_result_note_corrections' AND result_id = '$LC1'")" = "1" ] \
  && ok "  ...its correct act" || bad "  ...no correct act"
[ "$(md5row research_results "$CAIDI")" = "$RR_MD5" ] && [ "$(q "SELECT md5(string_agg(to_jsonb(a)::text, '' ORDER BY a.id)) FROM governance_acts a WHERE (a.subject_id = '$CAIDI' OR a.result_id = '$CAIDI') AND a.act <> 'correct'")" = "$ACC_MD5" ] \
  && ok "  ...the result and its accept act byte-identical" || bad "  ...the result or its accept act changed"
LR="/api/research-results/$CAIDI/note-corrections"
expect POST "$LR" "$(J note "$L_NOTE" reason 'Verification: the same again.')" 422 "the route: a correction identical to the current note" "The corrected note is the same as the note it replaces."
expect POST "$LR" "$(J note 'Verification: the second correction.' reason 'Verification: a later correction.')" 201 "a second correction (by route, not proven through the page)"
LC2="$(rj b.correction_id)"
[ "$(q "SELECT corrects_id || '|' || replaces_note FROM research_result_note_corrections WHERE id = '$LC2'")" = "$LC1|$L_NOTE" ] && ok "  ...it replaces the first, the first's note frozen in it" || bad "  ...chain: $(q "SELECT corrects_id, replaces_note FROM research_result_note_corrections WHERE id = '$LC2'")"
expect POST "$LR" "$(J note 'Verification: by X.' reason 'Verification: by a member of staff.')" 403 "the route without a steward" "steward" "$X"
PENDING="$(q "SELECT id FROM research_results WHERE review_state = 'pending' LIMIT 1")"
if [ -n "$PENDING" ]; then expect POST "/api/research-results/$PENDING/note-corrections" "$(J note 'Verification: a pending note.' reason 'Verification: not reviewed yet.')" 409 "a pending result's note" "not reviewed yet"
else echo "    (no pending result on this copy: the pending refusal is read by SQL below)"; fi
RRI() { printf "INSERT INTO research_result_note_corrections (tenant_id, research_result_id, corrects_id, note, replaces_note, reason, corrected_by_person_id) VALUES ('%s', '%s', %s, %s, %s, %s, '%s')" "$TEN" "$1" "$2" "$3" "$4" "$5" "${6:-$S}"; }
NHR_OLD="$(q "SELECT review_note FROM research_results WHERE id = '$NHR'" | sed "s/'/''/g")"
refused "SQL: replaces_note not the note as it stands" lvrf_app "$(RRI "$NHR" NULL "'Verification: a note.'" "'Not the note.'" "'Verification: wrong frozen copy.'")" "is not the note as it stands now"
refused "SQL: identical to the note it replaces" lvrf_app "$(RRI "$NHR" NULL "'$NHR_OLD'" "'$NHR_OLD'" "'Verification: identical.'")" "The corrected note is the same as the note it replaces."
refused "SQL: by someone not the steward" lvrf_app "$(RRI "$NHR" NULL "'Verification: by X.'" "'$NHR_OLD'" "'Verification: by X, by SQL.'" "$X")" "Only the steward corrects" "$X"
refused "SQL: a pending result" superuser "$(RRI "$NHR" NULL "'Verification: pending.'" "'$NHR_OLD'" "'Verification: pending, by SQL.'")" "is not reviewed yet" "$S" "SET LOCAL session_replication_role = replica; UPDATE research_results SET review_state = 'pending' WHERE id = '$NHR'; SET LOCAL session_replication_role = origin;"
admitted "  ...control: Net heat rate's correction, the note as it stands frozen" lvrf_app "$(RRI "$NHR" NULL "'Verification: thermal-generation utilities only.'" "'$NHR_OLD'" "'Verification: the accepted note is the SSO note.'")"
refused "NULL input: the note NULL" lvrf_app "$(RRI "$NHR" NULL NULL "'$NHR_OLD'" "'Verification: a NULL note.'")" "null value in column \"note\""
refused "  ...research_result_note_corrections_note_stated, NOT NULL set aside (definite under NULL)" superuser "INSERT INTO research_result_note_corrections SELECT (jsonb_populate_record(NULL::research_result_note_corrections, to_jsonb(c) || jsonb_build_object('id', gen_random_uuid(), 'note', NULL))).* FROM research_result_note_corrections c WHERE id = '$LC1'" "research_result_note_corrections_note_stated" "$S" "ALTER TABLE research_result_note_corrections ALTER COLUMN note DROP NOT NULL; SET LOCAL session_replication_role = replica;"
refused "  ...research_result_note_corrections_reason_stated, NOT NULL set aside" superuser "INSERT INTO research_result_note_corrections SELECT (jsonb_populate_record(NULL::research_result_note_corrections, to_jsonb(c) || jsonb_build_object('id', gen_random_uuid(), 'reason', NULL))).* FROM research_result_note_corrections c WHERE id = '$LC1'" "research_result_note_corrections_reason_stated" "$S" "ALTER TABLE research_result_note_corrections ALTER COLUMN reason DROP NOT NULL; SET LOCAL session_replication_role = replica;"
refused "SQL: UPDATE of a correction (the owner)" lvrf_owner "UPDATE research_result_note_corrections SET note = 'x' WHERE id = '$LC1'" "is final"
refused "SQL: DELETE of a correction (the owner)" lvrf_owner "DELETE FROM research_result_note_corrections WHERE id = '$LC2'" "never deleted"
refused "SQL: UPDATE or DELETE (lvrf_app)" lvrf_app "DELETE FROM research_result_note_corrections WHERE id = '$LC2'" "permission denied"
walk review-read l54_c0 SLUG="$SLUG" MEASURE="$CAIDI_M" NOTE='Verification: the second correction.' REASON='Verification: a later correction.' OLD="$CAIDI_OLD"; clean "$W/l54_c0.log" "the pack page shows the current note, who corrected it and why, and the note as accepted"
# L54 break: the finality trigger disabled (rolled back): the UPDATE goes through.
out="$(tx superuser "UPDATE research_results SET review_note = 'Verification: rewritten under the break.' WHERE id = '$CAIDI'" "$S" "ALTER TABLE research_results DISABLE TRIGGER research_results_review_final;")"
printf '%s' "$out" | has -F ACCEPTED && ok "L54: the finality trigger disabled → caught: the reviewed note is rewritten (rolled back)" || bad "L54: not caught: $(printf '%s' "$out" | grep -m1 ERROR)"
refused "  ...control: with it in force" superuser "UPDATE research_results SET review_note = 'Verification: rewritten.' WHERE id = '$CAIDI'" "research_results_review_final"
[ "$(q "SELECT tgenabled FROM pg_trigger WHERE tgname = 'research_results_review_final'")" = "O" ] && ok "  ...the trigger enabled (the break was rolled back)" || bad "  ...the trigger is not enabled"

step "6. RR: REC (b), on the 14 tables"
RR_TABLES=(assessments business_metrics capabilities engagements heartbeats institution_entities institution_facts institutions persons reflections stewardship_returns tenants value_outcomes value_runs)
fixture_row() {  # TABLE — an INSERT for a current row, or nothing when the table has one (as verify_record_invariants.sh)
  q "SELECT CASE WHEN EXISTS (SELECT 1 FROM $1 WHERE deleted_at IS NULL) THEN '' ELSE
       'INSERT INTO $1 (' || string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum) || ') VALUES (' || string_agg(
         CASE WHEN t.typtype = 'e' THEN quote_literal((SELECT e.enumlabel FROM pg_enum e WHERE e.enumtypid = t.oid ORDER BY e.enumsortorder LIMIT 1)) || '::' || format_type(a.atttypid, NULL)
              WHEN t.typname = 'uuid' THEN 'gen_random_uuid()' WHEN t.typname IN ('text', 'varchar') THEN quote_literal('RR fixture, rolled back')
              WHEN t.typname IN ('int2', 'int4', 'int8', 'numeric', 'float4', 'float8') THEN '0' WHEN t.typname = 'bool' THEN 'false'
              WHEN t.typname IN ('timestamptz', 'timestamp') THEN 'now()' WHEN t.typname = 'date' THEN 'current_date'
              WHEN t.typname IN ('json', 'jsonb') THEN quote_literal('{}') ELSE 'NULL' END, ', ' ORDER BY a.attnum) || ');' END
       FROM pg_attribute a JOIN pg_type t ON t.oid = a.atttypid LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
      WHERE a.attrelid = '$1'::regclass AND a.attnum > 0 AND NOT a.attisdropped AND a.attnotnull AND d.adbin IS NULL"
}
for t in "${RR_TABLES[@]}"; do
  FX="$(fixture_row "$t")"; ROW="ctid = (SELECT ctid FROM $t WHERE deleted_at IS NULL LIMIT 1)"; RP="SET LOCAL session_replication_role = replica; $FX"
  refused "$t: deleted_at alone" superuser "UPDATE $t SET deleted_at = now() WHERE $ROW" "\"${t}_retired_with_status\"" "$S" "$RP"
  refused "$t: the status retired alone" superuser "UPDATE $t SET status = 'retired' WHERE $ROW" "\"${t}_retired_with_status\"" "$S" "$RP"
  refused "$t: NULL input (the status NULL with deleted_at set; NOT NULL set aside, the CHECK refuses)" superuser "UPDATE $t SET deleted_at = now(), status = NULL WHERE $ROW" "\"${t}_retired_with_status\"" "$S" "ALTER TABLE $t ALTER COLUMN status DROP NOT NULL; $RP"
done
refused "RR break control: business_metrics deleted_at alone" superuser "UPDATE business_metrics SET deleted_at = now() WHERE ctid = (SELECT ctid FROM business_metrics WHERE deleted_at IS NULL LIMIT 1)" "business_metrics_retired_with_status" "$S" "SET LOCAL session_replication_role = replica;"
out="$(tx superuser "UPDATE business_metrics SET deleted_at = now() WHERE ctid = (SELECT ctid FROM business_metrics WHERE deleted_at IS NULL LIMIT 1)" "$S" "ALTER TABLE business_metrics DROP CONSTRAINT business_metrics_retired_with_status; SET LOCAL session_replication_role = replica;")"
printf '%s' "$out" | has -F ACCEPTED && ok "RR: business_metrics_retired_with_status dropped → caught: deleted_at alone goes through (rolled back)" || bad "RR: not caught: $(printf '%s' "$out" | grep -m1 ERROR)"
[ "$(q "SELECT count(*) FROM pg_constraint WHERE conname IN ($(printf "'%s_retired_with_status'," "${RR_TABLES[@]}" | sed 's/,$//'))")" = "14" ] && ok "  ...the 14 CHECKs in place (the break was rolled back)" || bad "  ...a CHECK is missing"

step "7. FD: no future evidence, baseline or role dates"
SA="The attestation date can't be later than today."; SCAP="The capture date can't be later than today."; SB="The baseline date can't be later than today."; SG="A role can't be granted later than today."
expect POST "/api/institutions/$IB/evidence" "$(J about account kind attestation provenance 'Fixture source for: a K46 attestation (not a source)' summary 'K46 attested statement (fixture)' evidence_form statement attested_by_person_id "$OWNER" attested_at "${D2}T12:00:00Z")" 422 "accountEvidence: an attestation dated $D2 (today + 2)" "$SA"
expect POST "/api/institutions/$IB/evidence" "$(J about account kind attestation provenance 'Fixture source for: a K46 attestation (not a source)' summary 'K46 attested statement (fixture)' evidence_form statement attested_by_person_id "$OWNER" attested_at "${D1}T12:00:00Z")" 201 "  ...dated $D1 (today + 1)"
EA="$(rj b.evidence_id)"
expect POST "/api/value-outcomes/$OB/evidence" "$(J kind attestation provenance 'Fixture source for: a K46 baseline attestation (not a source)' summary 'K46 baseline attested (fixture)' supports baseline confidence medium source_verified false ai_sourced false simulated false evidence_form statement attested_by_person_id "$OWNER" attested_at "${D2}T12:00:00Z")" 422 "outcomeEvidence: an attestation dated $D2" "$SA"
expect POST "/api/value-outcomes/$OB/evidence" "$(J kind attestation provenance 'Fixture source for: a K46 baseline attestation (not a source)' summary 'K46 baseline attested (fixture)' supports baseline confidence medium source_verified false ai_sourced false simulated false evidence_form statement attested_by_person_id "$OWNER" attested_at "${D1}T12:00:00Z")" 201 "  ...dated $D1"
expect POST "/api/institutions/$IB/value-outcomes" "$(J engagement_name 'K46 engagement 2' engagement_owner_person_id "$OWNER" capability_name 'K46 capability' metric "$(J name 'K46 metric 2' unit 'per lot.' direction increase source_system 'verification system of record' owner_person_id "$OWNER")" baseline_value 1 baseline_measured_at "${D2}T00:00:00Z")" 422 "valueOutcomes: a baseline dated $D2" "$SB"
expect POST "/api/business-metrics/$MB/validate" "$(J metric "$(J unit 'per lot.' direction increase source_system 'verification system of record')" baseline_value 0 baseline_measured_at "${D2}T00:00:00Z" confirmed_by_person_id "$OWNER" supersession_reason 'Verification: the customer confirmed the definition.')" 422 "validateMetric: a baseline dated $D2" "$SB"
expect POST "/api/business-metrics/$MB/validate" "$(J metric "$(J unit 'per lot.' direction increase source_system 'verification system of record')" baseline_value 0 baseline_measured_at "${D1}T00:00:00Z" confirmed_by_person_id "$OWNER" supersession_reason 'Verification: the customer confirmed the definition.')" 201 "  ...dated $D1"
EVC() { printf "INSERT INTO evidence SELECT (jsonb_populate_record(NULL::evidence, to_jsonb(e) || jsonb_build_object('id', gen_random_uuid(), '%s', '%sT12:00:00Z'))).* FROM evidence e WHERE e.id = '%s'" "$1" "$2" "$EA"; }
refused "SQL: an evidence row attested $D2" lvrf_app "$(EVC attested_at "$D2")" "CONSTRAINT NAME:  evidence_attested_not_future"
admitted "  ...attested $D1" lvrf_app "$(EVC attested_at "$D1")"
refused "SQL: an evidence row captured $D2 (no route takes it)" lvrf_app "$(EVC captured_at "$D2")" "CONSTRAINT NAME:  evidence_captured_not_future"
admitted "  ...captured $D1" lvrf_app "$(EVC captured_at "$D1")"
refused "SQL: a baseline dated $D2" lvrf_app "UPDATE value_outcomes SET baseline_measured_at = '${D2}T00:00:00Z' WHERE id = '$OB'" "CONSTRAINT NAME:  value_outcomes_baseline_not_future"
admitted "  ...dated $D1" lvrf_app "UPDATE value_outcomes SET baseline_measured_at = '${D1}T00:00:00Z' WHERE id = '$OB'"
GRANT="$(q "SELECT id FROM customer_role_grants WHERE institution_id = '$IB' AND person_id = '$OWNER' AND revoked_at IS NULL LIMIT 1")"
CRG() { printf "INSERT INTO customer_role_grants SELECT (jsonb_populate_record(NULL::customer_role_grants, to_jsonb(g) || jsonb_build_object('id', gen_random_uuid(), 'role', 'executive_sponsor', 'granted_at', '%sT12:00:00Z'))).* FROM customer_role_grants g WHERE g.id = '%s'" "$1" "$GRANT"; }
refused "SQL: a customer-side role granted $D2 (no route takes the date)" lvrf_app "$(CRG "$D2")" "CONSTRAINT NAME:  customer_role_grants_granted_not_future"
admitted "  ...granted $D1" lvrf_app "$(CRG "$D1")"
PRI() { printf "INSERT INTO person_roles (person_id, role, granted_at) VALUES ('%s', 'value_engineer', '%sT12:00:00Z')" "$X" "$1"; }
refused "SQL: a person's role granted $D2 (no route takes the date)" superuser "$(PRI "$D2")" "CONSTRAINT NAME:  person_roles_granted_not_future"
admitted "  ...granted $D1" superuser "$(PRI "$D1")"
# Not re-read: a row already holding a later date (set with the triggers off), saved again for another column.
q "BEGIN; SET LOCAL session_replication_role = replica; UPDATE value_outcomes SET baseline_measured_at = '$(d 5)T00:00:00Z' WHERE id = '$OB'; COMMIT;" > /dev/null
admitted "a baseline already dated $(d 5), saved again for another column, is not re-read" lvrf_app "UPDATE value_outcomes SET confidence = 'low' WHERE id = '$OB'"
q "BEGIN; SET LOCAL session_replication_role = replica; UPDATE value_outcomes SET baseline_measured_at = '${D1}T00:00:00Z' WHERE id = '$OB'; COMMIT;" > /dev/null
admitted "an evidence row attested and captured $(d 5) (set with the triggers off), saved again for another column, is not re-read" lvrf_app "UPDATE evidence SET updated_at = now() WHERE id = '$EA'" "$S" "SET LOCAL session_replication_role = replica; UPDATE evidence SET attested_at = '$(d 5)T12:00:00Z', captured_at = '$(d 5)T12:00:00Z' WHERE id = '$EA'; SET LOCAL session_replication_role = origin;"
admitted "a customer-side grant dated $(d 5) (set with the triggers off), revoked by the steward, is not re-read" lvrf_app "UPDATE customer_role_grants SET revoked_at = now(), revoked_by_person_id = '$S', revocation_reason = 'Verification: revoked, not re-read.' WHERE id = '$GRANT'" "$S" "SET LOCAL session_replication_role = replica; UPDATE customer_role_grants SET granted_at = '$(d 5)T12:00:00Z' WHERE id = '$GRANT'; SET LOCAL session_replication_role = origin;"
# The form's max: W4 on a fixture account with a claim and no outcome (by route, not proven through the page).
expect POST /api/account-inputs "$(J institution "$(J name "Quarry Mills (§46 fixture, invented)" industry_slug manufacturing classification_note 'Verification: classified for §46 W4.')" persons "[$(J full_name 'K46 owner A (invented)' email "owner.a.$TS@k46.example" title Owner)]")" 201 "fixture account A, for W4"
IA="$(rj b.institution_id)"; OWNA="$(rj b.person_ids[0])"
expect POST "/api/institutions/$IA/offerings" "$(J offering_key skillsoft_compliance_suite capability_name 'K46 capability A' owner_person_id "$OWNA" is_primary false basis 'Verification: EHS solution.')" 201 "  ...an offering, with its capability"
CAPA="$(q "SELECT id FROM capabilities WHERE institution_id = '$IA' AND name = 'K46 capability A'")"
expect POST "/api/capabilities/$CAPA/industry-measures" "$(J industry_measure_id "$ENTRY" claim 'Verification: a K46 A claim on the entry.')" 201 "  ...a claim, so W4 is next"
walk w4max w4 INST="$IA"; tally "$W/w4.log"
# FD breaks: each clause removed on the clone; today + 2 then admitted; re-hardened; refused again.
fd_break() {  # FUNCTION OLD LABEL ROLE SQL CONSTRAINT
  fnbreak "$1" "$2" "AND false THEN"
  out="$(tx "$4" "$5")"; printf '%s' "$out" | has -F ACCEPTED && ok "FD: $3's clause removed → caught: today + 2 admitted" || bad "FD: $3: not caught: $(printf '%s' "$out" | grep -m1 ERROR)"
  reharden; refused "  ...control: $3 at today + 2" "$4" "$5" "$6"
}
fd_break lvrf_block_simulated_attestor "       AND (NEW.attested_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN" "the attestation date" lvrf_app "$(EVC attested_at "$D2")" "evidence_attested_not_future"
fd_break lvrf_block_simulated_attestor "       AND (NEW.captured_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN" "the capture date" lvrf_app "$(EVC captured_at "$D2")" "evidence_captured_not_future"
fd_break lvrf_block_simulated_attestor "       AND (NEW.baseline_measured_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN" "the baseline date" lvrf_app "UPDATE value_outcomes SET baseline_measured_at = '${D2}T00:00:00Z' WHERE id = '$OB'" "value_outcomes_baseline_not_future"
fnbreak lvrf_customer_role_grant_guard "  IF NEW.granted_at IS NOT NULL AND (NEW.granted_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN" "  IF false THEN"
out="$(tx lvrf_app "$(CRG "$D2")")"; printf '%s' "$out" | has -F ACCEPTED && ok "FD: the customer-side grant's clause removed → caught: today + 2 admitted" || bad "FD: the customer-side grant: not caught: $(printf '%s' "$out" | grep -m1 ERROR)"
reharden; refused "  ...control: a customer-side role at today + 2" lvrf_app "$(CRG "$D2")" "customer_role_grants_granted_not_future"
fnbreak lvrf_role_granted_not_future "     AND (NEW.granted_at AT TIME ZONE 'UTC')::date > (now() AT TIME ZONE 'UTC')::date + 1 THEN" "     AND false THEN"
out="$(tx superuser "$(PRI "$D2")")"; printf '%s' "$out" | has -F ACCEPTED && ok "FD: the person's role clause removed → caught: today + 2 admitted" || bad "FD: the person's role: not caught: $(printf '%s' "$out" | grep -m1 ERROR)"
reharden; refused "  ...control: a person's role at today + 2" superuser "$(PRI "$D2")" "person_roles_granted_not_future"

step "8. SP: the story print record"
expect POST "/api/institutions/$CURIA/stories" "$(J audience internal)" 201 "Curia's story issued (by route, not proven through the page)"
STORY="$(rj 'b.id ?? b.story_id')"; SHASH="$(q "SELECT payload_hash FROM story_records WHERE id = '$STORY'")"
P0="$(q "SELECT count(*) FROM story_print_requests")"
walk print sp STORY="$STORY"; tally "$W/sp.log"
LINE_ID="$(grep -m1 '^LINE ' "$W/sp.log" | cut -c6-)"
[ "$(q "SELECT count(*) FROM story_print_requests")" = "$((P0 + 1))" ] && ok "  ...one story_print_requests row (the failed request wrote none)" || bad "  ...rows: $(q "SELECT count(*) FROM story_print_requests") (were $P0)"
[ "$(q "SELECT left(id::text, 8) || '|' || payload_hash || '|' || form || '|' || requested_by_person_id FROM story_print_requests WHERE story_record_id = '$STORY'")" = "$LINE_ID|$SHASH|full|$S" ] \
  && ok "  ...the printed line names it ($LINE_ID), the story's hash, the full form, by the steward" || bad "  ...row $(q "SELECT id, payload_hash, form FROM story_print_requests WHERE story_record_id = '$STORY'") vs line $LINE_ID"
[ "$(q "SELECT count(*) FROM governance_acts WHERE route = 'POST /api/stories/:id/print-request'")" = "0" ] && ok "  ...create-only: no act" || bad "  ...an act was written"
SPI() { printf "INSERT INTO story_print_requests (tenant_id, story_record_id, payload_hash, form, requested_by_person_id) VALUES ('%s', '%s', '%s', '%s', '%s')" "$TEN" "$STORY" "$1" "${2:-full}" "${3:-$S}"; }
refused "SQL: a print naming another hash" lvrf_app "$(SPI "$(printf '0%.0s' $(seq 1 64))")" "names a different hash"
refused "SQL: a print recorded for someone else" lvrf_app "$(SPI "$SHASH" full "$X")" "in their own name"
refused "SQL: a form not known" lvrf_app "$(SPI "$SHASH" half)" "story_print_requests_form_known"
refused "NULL input: story_print_requests_form_known, NOT NULL set aside (definite under NULL)" superuser "INSERT INTO story_print_requests SELECT (jsonb_populate_record(NULL::story_print_requests, to_jsonb(p) || jsonb_build_object('id', gen_random_uuid(), 'form', NULL))).* FROM story_print_requests p WHERE story_record_id = '$STORY'" "story_print_requests_form_known" "$S" "ALTER TABLE story_print_requests ALTER COLUMN form DROP NOT NULL; SET LOCAL session_replication_role = replica;"
refused "SQL: UPDATE of a print request (the owner)" lvrf_owner "UPDATE story_print_requests SET form = 'onepage' WHERE story_record_id = '$STORY'" "is final"
refused "SQL: DELETE of a print request (the owner)" lvrf_owner "DELETE FROM story_print_requests WHERE story_record_id = '$STORY'" "never deleted"
refused "SQL: DELETE (lvrf_app)" lvrf_app "DELETE FROM story_print_requests WHERE story_record_id = '$STORY'" "permission denied"
# SP break: the line names no request.
edit "$SPAGE" '${printRequest ? `print request ${printRequest.slice(0, 8)} · printed' '${printRequest ? `printed'
walk print sp_b STORY="$STORY"; caught "$W/sp_b.log" "with the record line naming the request" "SP: the line names no request"
restore "$SPAGE"
walk print sp_c STORY="$STORY"; clean "$W/sp_c.log" "  ...control: restored, the printed line names the request again"

step "9. The files restored"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
node scripts/check_plain_words.mjs > "$W/plain2.log" 2>&1 && ok "plain words: $(tail -1 "$W/plain2.log")" || bad "plain words: $(grep -m3 HIT "$W/plain2.log")"

echo
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
