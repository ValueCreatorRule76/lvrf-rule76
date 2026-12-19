#!/usr/bin/env bash
#
# S7b (LVRF_PLAN §27, approved by Brad 24 Nov 2026; issuing and withdrawing the steward's acts only, and Compounding
# ruled, 25 Nov 2026) — the story of record.
#
#   ./scripts/verify_story.sh [out_dir]
#
#   Exit 3, "not run: needs a prod copy with Brad's six Curia rows": the copy predates them; nothing was checked.
#
#   1. A clone of the prod copy (taken after Brad's six Curia rows) migrated to 0055 and hardened: story_records and its
#      four triggers, 233 in all; every run and evidence row byte-identical; drift none at 0055.
#   2. Curia's draft, read against SQL: stage Reference, never Decision; the six real runs and none of the sixteen
#      exercises; each run's current errata, in lvrf_erratum_line's words; the 214 finding; the six current classed rows,
#      each with its class's ruled lines, basis inferred, verified; no commitment; every figure a ledger entry; the
#      client copy refused.
#   3. The page: the draft (DRAFT, no Print, the headline's errata beside its score at the same size and weight, no
#      result words, every ledger number with its entry, 390); issued through the page by the steward; the issued
#      story re-rendered twice byte-identical; the full hash and "Prepared by … with LVRF" on every printed page.
#   4. Issuing and withdrawing: the hash is the database's sha256 of what it prints; the act with its evidence heads; a
#      re-read byte-identical; another staff member refused (403); withdrawal the only change, once; "Newer evidence
#      exists" once a cited row is superseded, nothing else changing.
#   5. The database, as lvrf_app, rolled back: a wrong hash, a reference account issued as Decision, a client copy of a
#      reference example, a non-steward issuer, an edit, a second withdrawal, a delete, and a story with no act.
#   6. A fixture account (not a reference example): Decision ("Story of record: decision", no Results, no result
#      words); a verified actual opens Realization ("Success story", Results); a correction of the same row sealed in
#      a second run is still ONE measurement (Realization); a second engagement verified on its own row opens
#      Compounding.
#   6b. S7b.1 (LVRF_PLAN §35, Brad 25 Nov 2026): a placement fixture, one account with two engagements and a finding on
#      the first: the finding prints inside the first engagement's block. Version 2 throughout: each finding seals its
#      engagement; the ledger in reading order; the finding's figure with its unit; no "in the platform's wording";
#      "Prepared by Rule 76 Consulting LLC for {tenant}, with LVRF"; "composer version 2"; the banners' 16 px gutter; a
#      printed two-digit # on one line; "line", not "engagement". A version-1 story in the copy (Curia's cf99dbf3) keeps
#      its payload and hash, and renders as version 1: its findings under "Findings on the record".
#   3c. S7b.1 (Brad, 26 Nov 2026): the printed pages, read from the PDFs of a version-1 and a version-2 story, both forms,
#      at 100, 95, 90 and 85%: the record line, whole, with the full hash, on every page; each ledger row on one page;
#      each heading on the page of what follows it. Breaks: RL the story page taken out of the Letter page setup; ROW a
#      ledger row free to split; HEAD a heading free to end a page.
#   Breaks: B1 the headline score printed without its adjacent errata; B2 "Results" (and its words) below Realization;
#   B3 a figure with no ledger entry; B4 a reference example computed as Decision (the database refuses issuing it,
#   its refusal recorded); B5 Print on a draft; B6 an erratum dropped; B7 a plan code on screen; B8 "Success story"
#   below Realization; B9 a corrected row counted as a second measurement (on undated copies of A's runs, §46 D4); S7b.1: P a finding printed after every
#   engagement, under none; R the ledger numbered findings-first (version 1's order); G the banners at 4 px; C the
#   ledger # free to break.

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
. scripts/lib/hypothesis.sh
. scripts/lib/customer_side.sh
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
psql -X -At -d lvrf_prodcopy -c "SELECT 1" > /dev/null 2>&1 || { echo "REFUSING: lvrf_prodcopy is missing (run scripts/restore_prod_copy.sh)"; exit 1; }
# The precondition (Brad, 25 Nov 2026): this script reads Curia's story from the real record, so it needs a prod copy taken
# after Brad's six Curia rows: six current, verified rows on Curia with a published figure's class. Without them it stops
# here, before any check and before its EXIT trap, with exit 3 and the sentence below; a regression counts exit 3 as not
# run, never as passed or failed. (The class is read through to_jsonb, so a copy older than 0054 reads 0, not an error.)
EXIT_NOT_RUN=3
SIX="$(psql -X -At -d lvrf_prodcopy -c "SELECT count(*) FROM evidence e JOIN institutions i ON i.id = e.institution_id WHERE i.name LIKE 'Curia%' AND i.deleted_at IS NULL AND e.deleted_at IS NULL AND e.superseded_by_id IS NULL AND e.source_verified AND to_jsonb(e)->>'published_figure_class' IS NOT NULL" 2>/dev/null || echo 0)"
[ "$SIX" = "6" ] || { echo "not run: needs a prod copy with Brad's six Curia rows (lvrf_prodcopy holds $SIX)"; exit "$EXIT_NOT_RUN"; }

VERIFY_DB=lvrf_verifystory
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3461; VITE_PORT=5461; CDP_PORT=9581
BASE="http://127.0.0.1:${PORT}"
W="$(mktemp -d "${TMPDIR:-/tmp}/lvrf_story.XXXXXX")"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
PAGE=client/src/pages/StoryPage.tsx; COMP=server/lib/story.ts; CSS=client/src/index.css; ROUTE=server/routes/stories.ts
EDITED=("$PAGE" "$COMP" "$CSS" "$ROUTE")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
PASS=0; FAIL=0; CHROME_PID=""
step() { echo; echo "==> $*"; }
ok()   { PASS=$((PASS + 1)); echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL  $*"; }
# stop_port and by_port are scripts/lib/ports.sh's (sourced by finish.sh): a listener is stopped only if it is this script's own.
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
ACT="${S:-}"
req() {  # METHOD PATH [BODY] — status in $CODE, body in $W/r.json, as $ACT (the steward unless set)
  local who="${ACT:-$S}"
  if [ "$1" = GET ]; then CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -H "x-actor-person-id: $who" "$BASE$2")"
  else CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "x-actor-person-id: $who" -d "$3" "$BASE$2")"; fi
}
rj() { node -e "const b=require('$W/r.json'); console.log($1)"; }
said() { node -e "try{const b=require('$W/r.json');console.log(b.message!==undefined?b.message:JSON.stringify(b))}catch{console.log('')}"; }
expect() {  # METHOD PATH BODY STATUS LABEL [SUBSTRING]
  req "$1" "$2" "$3"; local m; m="$(said)"
  if [ "$CODE" = "$4" ] && { [ -z "${6:-}" ] || printf '%s' "$m" | has -F -- "$6"; }; then ok "$5 -> $CODE"; else bad "$5 -> $CODE (expected $4${6:+ naming \"$6\"})  $(printf '%s' "$m" | head -c 300)"; fi
}
sqlrefused() {  # LABEL SQL NEEDLE [ACTOR]
  local out; out="$(printf "BEGIN;\nSET LOCAL ROLE lvrf_app;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\n%s;\nSET CONSTRAINTS ALL IMMEDIATE;\nROLLBACK;\n" "${4:-$S}" "$2" | psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" 2>&1 || true)"
  printf '%s' "$out" | has -F -- "$3" && ok "$1 → refused by the database: \"$3\"" || bad "$1: not refused as expected: $(printf '%s' "$out" | tail -2)"
}
trig() { q "SELECT count(DISTINCT t.tgname) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal"; }
editall() { python3 - "$1" "$2" "$3" <<'PY'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) >= 1, a; open(p, 'w').write(s.replace(a, b))
PY
}
edit() { local _tok; _tok="$(served_token "$1")"; python3 - "$1" "$2" "$3" <<'PY'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) == 1, a; open(p, 'w').write(s.replace(a, b))
PY
  local _rc=$?; [ "$_rc" = 0 ] || return "$_rc"
  served_wait "$1" "$_tok" || true
}
restore() { local _tok; _tok="$(served_token "$1")"; cp "$W/$(basename "$1").orig" "$1"; cmp -s "$W/$(basename "$1").orig" "$1" && ok "  ...$1 restored byte-identical" || bad "  ...$1 restore differs"; served_wait "$1" "$_tok" || true; }
start_server() {
  LVRF_PUBLIC_ORIGIN="http://localhost:$VITE_PORT" NODE_ENV=development LVRF_ALLOW_ACTOR_HEADER=1 DATABASE_URL="$VERIFY_URL" PORT="$PORT" npx tsx server/index.ts > "$W/server.log" 2>&1 &
  for _ in $(seq 1 60); do curl -s -o /dev/null "$BASE/api/health" && return 0; sleep 0.5; done; return 1
}
restart_server() { stop_port "$PORT"; start_server; }
walk() {  # SECTIONS TAG LOG [ENV=VALUE...]
  local s="$1" tag="$2" log="$3"; shift 3
  env VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" OUT_DIR="$OUT" S_EMAIL="$S_EMAIL" PW="$PW" TAG="$tag" "$@" node scripts/lib/story_walk.mjs "$s" > "$log" 2>&1 \
    || echo "FAIL  $tag: the walk crashed: $(tail -3 "$log" | tr '\n' ' ')" >> "$log"
}
tally() {
  while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; esac; done < "$1"
  grep -q '^DONE' "$1" || bad "the walk did not finish: $(tail -3 "$1" | tr '\n' ' ')"
}
fails() { grep -c '^FAIL' "$1" || true; }
broke() {  # LABEL LOG NEEDLE — a break is caught when the walk FAILS on the named check
  grep -q "^FAIL .*$3" "$2" && ok "$1: caught — $(grep -m1 "^FAIL .*$3" "$2" | cut -c1-200)" || bad "$1: NOT caught ($(fails "$2") failures): $(grep -m1 '^FAIL' "$2" | cut -c1-200)"
}
draft() { req GET "/api/institutions/$1/story-draft${2:+?audience=$2}"; cp "$W/r.json" "$W/draft.json"; }
# S7b.2 (LVRF_PLAN §36): one current story per account and audience, and its two sentences (Brad's wording, 26 Nov 2026).
SAME_SAYS() { echo "This story is already issued as ${1:0:8} on $2 (UTC), and nothing on the record has changed since. Open that one."; }
CHANGED_SAYS() { echo "${1:0:8} is the current story for this audience. Withdraw it first, giving your reason, then issue the new one."; }
INSA() {  # INSTITUTION AUDIENCE STAGE PAYLOAD HASH_SQL ISSUER — an INSERT for any account
  printf "INSERT INTO story_records (tenant_id, institution_id, audience, stage, payload, payload_hash, issued_by_person_id) VALUES ('%s', '%s', '%s', '%s', \$p\$%s\$p\$::jsonb, %s, '%s')" "$TEN" "$1" "$2" "$3" "$4" "$5" "$6"; }
HXOF() { printf "encode(sha256(convert_to(\$p\$%s\$p\$::jsonb::text, 'UTF8')), 'hex')" "$1"; }
DPAY() { node -e "console.log(JSON.stringify(require('$W/draft.json').payload))"; }
day_of() { q "SELECT to_char(issued_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') FROM story_records WHERE id = '$1'"; }
counts() { q "SELECT (SELECT count(*) FROM story_records) || '/' || (SELECT count(*) FROM governance_acts WHERE subject_table = 'story_records')"; }
route_refusals() { q "SELECT count(*) FROM refusals WHERE source = 'route' AND endpoint = 'POST /api/institutions/:institutionId/stories' AND message = \$m\$$1\$m\$"; }
dj() { node -e "const b=require('$W/draft.json'); const p=b.payload; console.log($1)"; }
LOG="$W/main.log"; exec > >(tee "$LOG") 2>&1

step "1. Clone the prod copy, migrate to 0057, harden"
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" lvrf_prodcopy || { bad "clone"; exit 1; }
RUNS0="$(q "SELECT md5(string_agg(md5(r::text), '' ORDER BY id)) FROM value_runs r")"
EV0="$(q "SELECT md5(string_agg(md5(e::text), '' ORDER BY id)) FROM evidence e")"
migrate_clone "$VERIFY_DB" > "$W/migrate.log" 2>&1 && ok "migrated to 0057 (S7b.2: the copy's story rows satisfy one current story per account and audience)" || { bad "migrate: $(tail -5 "$W/migrate.log")"; exit 1; }
[ "$(q "SELECT indexdef FROM pg_indexes WHERE indexname = 'story_records_one_current'")" = "CREATE UNIQUE INDEX story_records_one_current ON public.story_records USING btree (institution_id, audience) WHERE (withdrawn_at IS NULL)" ] \
  && ok "S7b.2: story_records_one_current, UNIQUE (institution_id, audience) WHERE withdrawn_at IS NULL" || bad "the index: $(q "SELECT indexdef FROM pg_indexes WHERE indexname = 'story_records_one_current'")"
[ "$(q "SELECT count(*) FROM (SELECT 1 FROM story_records WHERE withdrawn_at IS NULL GROUP BY institution_id, audience HAVING count(*) > 1) x")" = 0 ] \
  && ok "  ...SQL: no account and audience with two current stories in the copy ($(q "SELECT count(*) FROM story_records") rows, $(q "SELECT count(*) FROM story_records WHERE withdrawn_at IS NULL") current)" || bad "  ...two current stories"

psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/ownership.sql > /dev/null 2>&1 && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/hard.log" 2>&1 \
  && ok "hardened (0 ERROR lines)" || { bad "hardening: $(grep -m2 ERROR "$W/hard.log")"; exit 1; }
[ "$(trig)" = "253" ] && ok "253 triggers (§46 section 41: +16) (§43 section 40: +4) (section 39: +4)" || bad "triggers: $(trig)"
[ "$(q "SELECT string_agg(tgname, ',' ORDER BY tgname) FROM pg_trigger WHERE tgrelid = 'story_records'::regclass AND NOT tgisinternal")" = "story_records_act_present,story_records_audit,story_records_guard,story_records_no_delete" ] \
  && ok "story_records: guard, audit, no_delete, act_present" || bad "story_records triggers: $(q "SELECT string_agg(tgname, ',') FROM pg_trigger WHERE tgrelid = 'story_records'::regclass AND NOT tgisinternal")"
[ "$(q "SELECT has_table_privilege('lvrf_app','story_records','INSERT')::text || has_table_privilege('lvrf_app','story_records','UPDATE')::text || has_table_privilege('lvrf_app','story_records','DELETE')::text")" = "truetruefalse" ] \
  && ok "lvrf_app: insert and update on story_records, never delete" || bad "story_records grants"
DRIFT="$(DATABASE_URL="$VERIFY_URL" node scripts/check_schema_drift.mjs 2>&1 | tail -1)"
printf '%s' "$DRIFT" | has "schema drift: none (journal 59 migrations, newest 0058_d2_records" && ok "drift: none" || bad "drift: $DRIFT"
[ "$(q "SELECT md5(string_agg(md5(r::text), '' ORDER BY id)) FROM value_runs r")" = "$RUNS0" ] && ok "every run byte-identical" || bad "a run changed"
[ "$(q "SELECT md5(string_agg(md5(e::text), '' ORDER BY id)) FROM evidence e")" = "$EV0" ] && ok "every evidence row byte-identical" || bad "an evidence row changed"

step "2. Curia's draft, read against SQL"
S="$(q "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id LIMIT 1")"; S_EMAIL="$(q "SELECT email FROM persons WHERE id = '$S'")"; ACT="$S"
TEN="$(q "SELECT tenant_id FROM persons WHERE id = '$S'")"
PW="verification-password-$(date +%s)"; TS="$(date +%s)"
HASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
q "UPDATE person_credentials SET revoked_at = now() WHERE person_id = '$S' AND revoked_at IS NULL" > /dev/null
q "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$S', '$HASH', 'verify')" > /dev/null
start_server && ok "API up on $PORT" || { bad "server: $(tail -5 "$W/server.log")"; exit 1; }
C="$(q "SELECT id FROM institutions WHERE name = 'Curia' AND deleted_at IS NULL AND superseded_by_id IS NULL")"
REAL="lvrf_system_exercise_mark('value_runs', r.id) IS NULL"
RUNS_SQL="$(q "SELECT string_agg(r.id::text, ',' ORDER BY r.id) FROM value_runs r JOIN engagements g ON g.id = r.engagement_id WHERE g.institution_id = '$C' AND r.locked_at IS NOT NULL AND r.deleted_at IS NULL AND $REAL")"
EXER="$(q "SELECT count(*) FROM value_runs r JOIN engagements g ON g.id = r.engagement_id WHERE g.institution_id = '$C' AND NOT ($REAL)")"
draft "$C"
[ "$CODE" = 200 ] && ok "Curia's draft composes -> 200" || bad "draft -> $CODE $(said)"
[ "$(dj 'p.stage')" = reference ] && ok "stage: reference (its marker), never Decision" || bad "stage: $(dj 'p.stage')"
[ "$(dj 'p.title')" = "Story of record" ] && ok "title: \"Story of record\"" || bad "title: $(dj 'p.title')"
[ "$(dj 'p.engagements.flatMap(g=>g.runs.map(r=>r.id)).sort().join(",")')" = "$RUNS_SQL" ] \
  && ok "the runs read are Curia's $(echo "$RUNS_SQL" | tr ',' '\n' | wc -l | tr -d ' ') real locked runs, none of its $EXER system exercises" || bad "runs differ from SQL"
ERR_SQL="$(q "SELECT string_agg(x.id::text || '=' || regexp_replace(lvrf_erratum_line(x.id), '^erratum: ', ''), '|' ORDER BY x.id) FROM run_errata x WHERE x.value_run_id IN (SELECT unnest(string_to_array('$RUNS_SQL', ','))::uuid) AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)")"
ERR_API="$(dj 'p.engagements.flatMap(g=>g.runs.flatMap(r=>r.errata.map(x=>x.id+"="+x.line))).sort().join("|")')"
[ "$ERR_API" = "$ERR_SQL" ] && ok "every current erratum on those runs ($(echo "$ERR_SQL" | tr '|' '\n' | wc -l | tr -d ' ')), each in lvrf_erratum_line's words; no superseded one" || bad "errata differ from SQL"
[ "$(dj 'p.findings.map(f=>f.line).join("|")')" = "the baseline, 214 days, has no source on record" ] && ok "the finding: \"the baseline, 214 days, has no source on record\"" || bad "findings: $(dj 'p.findings.map(f=>f.line).join("|")')"
PUB_SQL="$(q "SELECT string_agg(id::text || ':' || published_figure_class || ':' || lvrf_evidence_basis(e) || ':' || source_verified::text, ',' ORDER BY id) FROM evidence e WHERE institution_id = '$C' AND deleted_at IS NULL AND superseded_by_id IS NULL AND published_figure_class IS NOT NULL")"
[ "$(dj 'p.published.map(e=>e.id+":"+e.class+":"+e.basis+":"+(e.open_state==="verified")).sort().join(",")')" = "$PUB_SQL" ] \
  && ok "the published rows: Curia's six current classed rows, each with its class, basis inferred, verified" || bad "published rows differ: $(dj 'p.published.map(e=>e.id.slice(0,8)+":"+e.class).join(",")')"
LINES="$(node -e "
const src=require('fs').readFileSync('server/lib/figureClass.ts','utf8');
const m=[...src.matchAll(/value: '([a-z_]+)', label: '[^']+',\s*can: (['\"])(.*?)\2,\s*cannot: (['\"])(.*?)\4/gs)].map(x=>[x[1],x[3],x[5]]);
const p=require('$W/draft.json').payload; console.log(p.published.every(e=>{const r=m.find(x=>x[0]===e.class);return r&&r[1]===e.can&&r[2]===e.cannot}) && m.length===5)")"
[ "$LINES" = true ] && ok "each row's can and cannot lines are the ruled table's, word for word" || bad "the class lines differ from server/lib/figureClass.ts"
[ "$(dj 'p.engagements.every(g=>g.commitment===null)')" = true ] && ok "no commitment carried for a reference example (D3)" || bad "a commitment is carried"
[ "$(dj 'Object.values(p.refs).every(n=>p.ledger.some(l=>l.n===n)) && p.ledger.length===new Set(p.ledger.map(l=>l.n)).size')" = true ] && ok "every ledger reference has its entry ($(dj 'p.ledger.length') entries)" || bad "a ledger reference without its entry"
[ "$(dj 'p.engagements.every(g=>g.runs.every(r=>p.refs["run:"+r.id]!==undefined && r.errata.every(x=>p.refs["erratum:"+x.group]!==undefined))) && p.findings.every(f=>p.refs["finding:"+f.id]!==undefined) && p.published.every(e=>p.refs["evidence:"+e.id]!==undefined)')" = true ] \
  && ok "every figure the story prints is a ledger entry: each score, erratum, finding and published row" || bad "a figure without a ledger entry"
SC_SQL="$(q "SELECT string_agg(r.id::text || '=' || trim_scale(r.confidence_score)::text || '|' || r.payload_hash, ',' ORDER BY r.id) FROM value_runs r WHERE r.id IN (SELECT unnest(string_to_array('$RUNS_SQL', ','))::uuid)")"
[ "$(dj 'p.engagements.flatMap(g=>g.runs.map(r=>r.id+"="+r.score+"|"+r.payload_hash)).sort().join(",")')" = "$SC_SQL" ] && ok "each sealed score and hash as sealed, never recomputed" || bad "scores differ from SQL"
TENANT="$(q "SELECT name FROM tenants WHERE id = '$TEN'")"
OWNERS_C="$(q "SELECT json_object_agg(f.id, vo.engagement_id) FROM figure_findings f JOIN value_outcomes vo ON vo.id = f.value_outcome_id WHERE f.institution_id = '$C'")"
[ "$(dj 'p.storyVersion')" = 2 ] && ok "S7b.1: composer version 2" || bad "storyVersion: $(dj 'p.storyVersion')"
[ "$(dj 'JSON.stringify(Object.fromEntries(p.findings.map(f=>[f.id,f.engagement_id])))')" = "$(node -e "const o=JSON.parse(process.argv[1]);console.log(JSON.stringify(Object.fromEntries(Object.keys(o).sort().map(k=>[k,o[k]]))))" "$OWNERS_C")" ] \
  && ok "S7b.1: each finding seals the engagement that owns its outcome (SQL)" || bad "finding engagements: $(dj 'JSON.stringify(p.findings.map(f=>[f.id.slice(0,8),f.engagement_id]))') vs $OWNERS_C"
[ "$(dj 'p.findings.map(f=>p.ledger.find(l=>l.n===p.refs["finding:"+f.id]).figure).join("|")')" = "214 days, no source on record" ] && ok "S7b.1: the finding's ledger figure carries its unit: \"214 days, no source on record\"" || bad "finding figure: $(dj 'p.findings.map(f=>p.ledger.find(l=>l.n===p.refs["finding:"+f.id]).figure).join("|")')"
[ "$(dj 'p.ledger.filter(l=>/platform.s wording/.test(l.source)).length')" = 0 ] && ok "S7b.1: no ledger source says \"in the platform's wording\"" || bad "a ledger source still says it"
[ "$(dj 'p.prepared_by+"|"+p.tenant')" = "Rule 76 Consulting LLC for $TENANT|$TENANT" ] && ok "S7b.1: prepared by \"Rule 76 Consulting LLC for $TENANT\"; the tenant sealed on its own" || bad "preparer: $(dj 'p.prepared_by+"|"+p.tenant')"
draft "$C" client
[ "$CODE" = 409 ] && grep -q "no client copy" "$W/r.json" && ok "the client copy of a reference example is refused (D4) -> 409" || bad "client copy -> $CODE $(said)"

step "3. The page: the draft, issued through the page, the issued story"
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
R13="$(q "SELECT r.id FROM value_runs r JOIN engagements g ON g.id = r.engagement_id WHERE g.institution_id = '$C' AND r.payload_hash LIKE 'b15dd9b7209e%'")"
HE="$(q "SELECT json_agg(id) FROM run_errata x WHERE value_run_id = '$R13' AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)")"
CURIA=(INST="$C" STAGE=reference TITLE="Story of record" HEADLINE_ERRATA="$HE" FINDING_OWNERS="$OWNERS_C" TENANT="$TENANT")
for w in 1280 390; do walk draft,refused "draft $w" "$W/d$w.log" WIDTH=$w "${CURIA[@]}"; tally "$W/d$w.log"; done
step "3a. S7b.2: Curia's current story (one current story per account and audience)"
CUR="$(q "SELECT id FROM story_records WHERE institution_id = '$C' AND audience = 'internal' AND withdrawn_at IS NULL")"
if [ -z "$CUR" ]; then
  echo "  NOT CHECKED  this copy holds no current internal story for Curia"
else
  draft "$C"; DP="$(DPAY)"
  SAME="$(q "SELECT (payload_hash = $(HXOF "$DP"))::text FROM story_records WHERE id = '$CUR'")"
  [ "$SAME" = true ] && WANT=same || WANT=changed
  CUR_ON="$(day_of "$CUR")"
  [ "$(dj 'b.current_story && b.current_story.id')" = "$CUR" ] && [ "$(dj 'String(b.current_story && b.current_story.same)')" = "$SAME" ] \
    && ok "the draft names Curia's current story ${CUR:0:8}, and SQL agrees its hash is $([ "$SAME" = true ] && echo "the draft's (nothing has changed)" || echo "not the draft's (the record has changed)")" \
    || bad "the draft's current story: $(dj 'JSON.stringify(b.current_story)') (SQL: $CUR, same $SAME)"
  for w in 1280 390; do walk current "current $w" "$W/c$w.log" WIDTH=$w INST="$C" EXPECT_CURRENT="$WANT" CURRENT="$CUR" CURRENT_ON="$CUR_ON"; tally "$W/c$w.log"; done
  [ "$WANT" = same ] && SAYS="$(SAME_SAYS "$CUR" "$CUR_ON")" || SAYS="$(CHANGED_SAYS "$CUR")"
  K0="$(counts)"; RR0="$(route_refusals "$SAYS")"
  req POST "/api/institutions/$C/stories" '{"audience":"internal"}'
  [ "$CODE" = 409 ] && [ "$(said)" = "$SAYS" ] && ok "issuing again is refused by the route -> 409: \"$SAYS\"" || bad "issue again -> $CODE $(said)"
  [ "$(counts)" = "$K0" ] && ok "  ...no story row and no act written" || bad "  ...rows/acts: $(counts) (were $K0)"
  [ "$(route_refusals "$SAYS")" = "$((RR0 + 1))" ] && ok "  ...the refusal recorded, as the route's, with its sentence" || bad "  ...route refusals: $(route_refusals "$SAYS")"
  sqlrefused "an issue while ${CUR:0:8} is current, by SQL (the guard)" "$(INSA "$C" internal reference "$DP" "$(HXOF "$DP")" "$S")" "$SAYS"
  RSN="Verification: withdrawn on the clone so Curia's story can be issued again (S7b.2)."
  walk withdraw "withdraw ${CUR:0:8}" "$W/wc.log" STORY="$CUR" REASON="$RSN"; tally "$W/wc.log"
  [ "$(q "SELECT (withdrawn_at IS NOT NULL)::text || ':' || withdrawal_reason FROM story_records WHERE id = '$CUR'")" = "true:$RSN" ] \
    && [ "$(q "SELECT count(*) FROM governance_acts WHERE subject_id = '$CUR' AND act = 'withdraw' AND actor_person_id = '$S'")" = 1 ] \
    && ok "  ...${CUR:0:8} withdrawn through the page, by the steward, with its act" || bad "  ...the withdrawal: $(q "SELECT withdrawn_at FROM story_records WHERE id = '$CUR'")"
  walk current "current none" "$W/cn.log" INST="$C" EXPECT_CURRENT=none; tally "$W/cn.log"
fi
N0="$(q "SELECT count(*) FROM story_records")"
walk issue "issue" "$W/issue.log" "${CURIA[@]}"; tally "$W/issue.log"
ST="$(grep '^ISSUED' "$W/issue.log" | cut -d' ' -f2)"
[ "$(q "SELECT count(*) FROM story_records")" = "$((N0 + 1))" ] && ok "one story record written by issuing" || bad "story records: $(q "SELECT count(*) FROM story_records")"
SH="$(q "SELECT payload_hash FROM story_records WHERE id = '$ST'")"
for w in 1280 390; do walk issued "issued $w" "$W/i$w.log" WIDTH=$w STORY="$ST" HASH="$SH" "${CURIA[@]}"; tally "$W/i$w.log"; done
walk html "render 1" "$W/h1.log" STORY="$ST"; walk html "render 2" "$W/h2.log" STORY="$ST"
H1="$(grep '^HTML' "$W/h1.log" | cut -d' ' -f2)"; H2="$(grep '^HTML' "$W/h2.log" | cut -d' ' -f2)"
[ -n "$H1" ] && [ "$H1" = "$H2" ] && ok "the issued story re-renders byte-identical (its body's markup, md5 $H1)" || bad "re-render differs: $H1 vs $H2"

step "3b. A version-1 story in the copy (S7b.1, D3): its payload and hash unchanged; it renders as version 1"
V1="$(q "SELECT id FROM story_records WHERE institution_id = '$C' AND payload->>'storyVersion' = '1' ORDER BY issued_at LIMIT 1")"
if [ -z "$V1" ]; then
  echo "  NOT CHECKED  this copy holds no version-1 story (Curia's cf99dbf3 was issued 25 Nov 2026, 23:06 UTC)"
else
  [ "$(q "SELECT md5(payload::text) || payload_hash FROM story_records WHERE id = '$V1'")" = "$(psql -X -At -d lvrf_prodcopy -c "SELECT md5(payload::text) || payload_hash FROM story_records WHERE id = '$V1'")" ] \
    && ok "version-1 story ${V1:0:8}: payload and hash as in the prod copy" || bad "version-1 story ${V1:0:8} changed"
  [ "$(q "SELECT (payload_hash = encode(sha256(convert_to(payload::text, 'UTF8')), 'hex'))::text FROM story_records WHERE id = '$V1'")" = true ] \
    && ok "version-1 story ${V1:0:8}: its hash is still the sha256 of its payload" || bad "version-1 story ${V1:0:8}: hash mismatch"
  V1H="$(q "SELECT payload_hash FROM story_records WHERE id = '$V1'")"
  walk issued "v1" "$W/v1.log" WIDTH=1280 STORY="$V1" HASH="$V1H" EXPECT_V=1 INST="$C" STAGE=reference TITLE="Story of record" FINDING_OWNERS="$OWNERS_C" TENANT="$TENANT"; tally "$W/v1.log"
fi

step "3c. The printed pages (S7b.1): the record line on every page; each ledger row whole; each heading with what follows"
command -v pdftotext > /dev/null && command -v pdfinfo > /dev/null || { bad "poppler not found (pdftotext, pdfinfo)"; exit 1; }
SCALES=1,0.95,0.9,0.85
pcheck() {  # LOG — the checker's PASS/FAIL lines into the tally
  while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; esac; done < "$1"
}
printed() {  # NAME STORY HASH SCALES TAG — print both forms to PDF, then read every page
  rm -f "$OUT/$1"_*.pdf "$OUT/$1"_*.json
  walk pdf "$5" "$W/$1.walk.log" STORY="$2" PDF_NAME="$1" SCALES="$4"
  grep -q '^DONE' "$W/$1.walk.log" && ! grep -q '^FAIL' "$W/$1.walk.log" || bad "$5: the PDF walk: $(grep -m1 '^FAIL' "$W/$1.walk.log")"
  python3 -I scripts/lib/story_pdf_check.py "$OUT" "$1" "$3" > "$W/$1.check.log" 2>&1
}
printed v2 "$ST" "$SH" "$SCALES" "pdf v2"; pcheck "$W/v2.check.log"
if [ -n "${V1:-}" ]; then printed v1 "$V1" "$V1H" "$SCALES" "pdf v1"; pcheck "$W/v1.check.log"; else echo "  NOT CHECKED  no version-1 story in this copy"; fi
[ "$(ls "$OUT"/v2_*.pdf | wc -l | tr -d ' ')" = 8 ] && ok "  ...8 PDFs of the version-2 story read (2 forms x 4 scales)" || bad "  ...PDFs of v2: $(ls "$OUT"/v2_*.pdf | wc -l)"
pbroke() {  # LABEL NEEDLE LOG... — a break is caught when a checker FAILs on the named check
  local f; for f in "${@:3}"; do grep -q "^FAIL .*$2" "$f" && { ok "$1: caught — $(grep -m1 "^FAIL .*$2" "$f" | cut -c7-220)"; return; }; done
  bad "$1: NOT caught ($(cat "${@:3}" | grep -c '^FAIL' || true) failures)"
}
echo "  RL: the story page taken out of the Letter page setup"
edit "$CSS" "[data-testid='pov'], [data-testid='issued-story-page'] { page: letter; }" "[data-testid='pov'] { page: letter; }"
printed rl "$ST" "$SH" 1 "RL"; pbroke "RL" "the record line, whole" "$W/rl.check.log"; restore "$CSS"
echo "  ROW: a ledger row free to split across pages"
edit "$PAGE" 'data-testid="ledger-entry" data-n={l.n} className="print:break-inside-avoid"' 'data-testid="ledger-entry" data-n={l.n}'
printed row2 "$ST" "$SH" "$SCALES" "ROW v2"; ROWLOGS=("$W/row2.check.log")
if [ -n "${V1:-}" ]; then printed row1 "$V1" "$V1H" "$SCALES" "ROW v1"; ROWLOGS+=("$W/row1.check.log"); fi
pbroke "ROW" "ledger rows on one page" "${ROWLOGS[@]}"; restore "$PAGE"
echo "  HEAD: a heading free to end a page"
editall "$PAGE" " print:break-after-avoid';" "';"; sleep 3
printed head2 "$ST" "$SH" "$SCALES" "HEAD v2"; HEADLOGS=("$W/head2.check.log")
if [ -n "${V1:-}" ]; then printed head1 "$V1" "$V1H" "$SCALES" "HEAD v1"; HEADLOGS+=("$W/head1.check.log"); fi
pbroke "HEAD" "headings on the page of what follows it" "${HEADLOGS[@]}"; restore "$PAGE"
echo "  HASH (§39): a run hash in the ledger free to break across lines"
edit "$PAGE" 'className="print:whitespace-nowrap print:[overflow-wrap:normal]" data-testid="ledger-hash"' 'data-testid="ledger-hash"'
printed hash2 "$ST" "$SH" "$SCALES" "HASH v2"; pbroke "HASH" "run hashes whole on one line" "$W/hash2.check.log"; restore "$PAGE"
echo "  PUB (§39): a published-figure row free to split across pages"
edit "$PAGE" 'data-class={e.class} className="print:break-inside-avoid">' 'data-class={e.class}>'
printed pub2 "$ST" "$SH" "$SCALES" "PUB v2"; pbroke "PUB" "published rows on one page" "$W/pub2.check.log"; restore "$PAGE"

step "4. Issuing and withdrawing"
[ "$(q "SELECT (payload_hash = encode(sha256(convert_to(payload::text, 'UTF8')), 'hex'))::text || stage || audience FROM story_records WHERE id = '$ST'")" = "truereferenceinternal" ] \
  && ok "the hash is sha256 of what the story prints; reference, internal" || bad "the seal"
[ "$(q "SELECT act || ':' || cardinality(evidence_ids) || ':' || (actor_person_id = '$S')::text FROM governance_acts WHERE subject_table = 'story_records' AND subject_id = '$ST'")" = "issue:6:true" ] \
  && ok "the steward's 'issue' act, naming the six evidence heads it sealed" || bad "the act: $(q "SELECT act || ':' || cardinality(evidence_ids) FROM governance_acts WHERE subject_id = '$ST'")"
req GET "/api/stories/$ST"; cp "$W/r.json" "$W/s1.json"; req GET "/api/stories/$ST"; cmp -s "$W/s1.json" "$W/r.json" && ok "a re-read is byte-identical" || bad "a re-read differs"
OTHER="$(q "INSERT INTO persons (tenant_id, full_name, email, simulated) VALUES ('$TEN', 'K7b staff member (invented)', 'staff.$TS@k7b.example', false) RETURNING id" | head -1)"
ACT="$OTHER"
expect POST "/api/institutions/$C/stories" '{"audience":"internal"}' 403 "another staff member issuing a story" "steward's act"
expect POST "/api/stories/$ST/withdraw" '{"reason":"Verification: not the steward."}' 403 "another staff member withdrawing it" "steward's act"
ACT="$S"
expect POST "/api/stories/$ST/withdraw" '{"reason":"short"}' 422 "a withdrawal without a 12-character reason" "at least 12 characters"
P0="$(q "SELECT md5(payload::text) || payload_hash FROM story_records WHERE id = '$ST'")"
expect POST "/api/stories/$ST/withdraw" '{"reason":"Verification: withdrawn, to prove it is the only change."}' 200 "the steward withdraws it"
[ "$(q "SELECT md5(payload::text) || payload_hash FROM story_records WHERE id = '$ST'")" = "$P0" ] && ok "withdrawal changes nothing it printed" || bad "the payload changed on withdrawal"
[ "$(q "SELECT count(*) FROM governance_acts WHERE subject_id = '$ST' AND act = 'withdraw'")" = 1 ] && ok "the 'withdraw' act" || bad "no withdraw act"
expect POST "/api/stories/$ST/withdraw" '{"reason":"Verification: a second withdrawal."}' 409 "a second withdrawal" "stays on the record"
req GET "/api/stories/$ST"; [ "$(rj 'b.withdrawn && b.withdrawn.reason')" = "Verification: withdrawn, to prove it is the only change." ] && ok "read back withdrawn, with its reason" || bad "withdrawn read: $(said)"
expect POST "/api/institutions/$C/stories" '{"audience":"internal"}' 201 "a second issue, for the newer-evidence check"; ST2="$(rj b.id)"
req GET "/api/stories/$ST2"; [ "$(rj 'b.newer_evidence')" = null ] && ok "no newer evidence while its rows are current" || bad "newer evidence early"
ROW="$(q "SELECT id FROM evidence WHERE institution_id = '$C' AND superseded_by_id IS NULL AND deleted_at IS NULL AND published_figure_class = 'activity_count' ORDER BY created_at LIMIT 1")"
SUP="$(node -e "const [kind,summary,prov,ref,q,how]=process.argv.slice(1);console.log(JSON.stringify({about:'account',kind,published_figure_class:'activity_count',summary:summary+' (verification restatement)',provenance:prov,source_reference:ref,evidence_form:'quote',quote_text:q,how_read:how,reason:'Verification: a newer head, so the story says so.'}))" \
  "$(q "SELECT kind FROM evidence WHERE id = '$ROW'")" "$(q "SELECT summary FROM evidence WHERE id = '$ROW'")" "$(q "SELECT provenance FROM evidence WHERE id = '$ROW'")" "$(q "SELECT source_reference FROM evidence WHERE id = '$ROW'")" "$(q "SELECT quote_text FROM evidence WHERE id = '$ROW'")" "$(q "SELECT how_read FROM evidence WHERE id = '$ROW'")")"
P2="$(q "SELECT md5(payload::text) FROM story_records WHERE id = '$ST2'")"
expect POST "/api/evidence/$ROW/supersede" "$SUP" 201 "  ...one of its cited rows superseded"
req GET "/api/stories/$ST2"; [ "$(rj 'b.newer_evidence && b.newer_evidence.note')" = "Newer evidence exists: withdraw this story, then issue the new one to include it." ] && ok "\"Newer evidence exists: withdraw this story, then issue the new one to include it.\" (S7b.2)" || bad "newer evidence: $(said)"
[ "$(q "SELECT md5(payload::text) FROM story_records WHERE id = '$ST2'")" = "$P2" ] && ok "...and the issued story is unchanged" || bad "the story changed"

step "5. The database, as lvrf_app (rolled back)"
PAY="$(q "SELECT payload::text FROM story_records WHERE id = '$ST2'")"
INS() { printf "INSERT INTO story_records (tenant_id, institution_id, audience, stage, payload, payload_hash, issued_by_person_id) VALUES ('%s', '%s', '%s', '%s', \$p\$%s\$p\$::jsonb, %s, '%s')" "$TEN" "$C" "$1" "$2" "$3" "$4" "$5"; }
HX="encode(sha256(convert_to(\$p\$$PAY\$p\$::jsonb::text, 'UTF8')), 'hex')"
sqlrefused "a story whose hash is not what it prints" "$(INS internal reference "$PAY" "repeat('a', 64)" "$S")" "The story's hash is not the hash of what it prints."
PAYD="$(node -e "const p=JSON.parse(process.argv[1]);p.stage='decision';console.log(JSON.stringify(p))" "$PAY")"
sqlrefused "a reference example issued as Decision" "$(INS internal decision "$PAYD" "encode(sha256(convert_to(\$p\$$PAYD\$p\$::jsonb::text, 'UTF8')), 'hex')" "$S")" "This account is a reference example: its story is a reference story"
PAYC="$(node -e "const p=JSON.parse(process.argv[1]);p.audience='client';console.log(JSON.stringify(p))" "$PAY")"
sqlrefused "a client copy of a reference example" "$(INS client reference "$PAYC" "encode(sha256(convert_to(\$p\$$PAYC\$p\$::jsonb::text, 'UTF8')), 'hex')" "$S")" "story_records_reference_internal"
sqlrefused "a story issued by someone other than the steward" "$(INS internal reference "$PAY" "$HX" "$OTHER")" "Only the steward issues a story of record" "$OTHER"
# (S7b.2: "a story issued with no act recorded" moved to step 6c: here ${ST2:0:8} is current, and the guard refuses first.)
sqlrefused "S7b.2 NULL input: a NULL hash while ${ST2:0:8} is current" "$(INS internal reference "$PAY" "NULL" "$S")" "The story's hash is not the hash of what it prints."
sqlrefused "S7b.2 NULL input: a NULL audience" "$(printf "INSERT INTO story_records (tenant_id, institution_id, audience, stage, payload, payload_hash, issued_by_person_id) VALUES ('%s', '%s', NULL, 'reference', \$p\$%s\$p\$::jsonb, %s, '%s')" "$TEN" "$C" "$PAY" "$HX" "$S")" "The story names a different account, stage or audience"
sqlrefused "an issued story edited" "UPDATE story_records SET audience = 'internal', payload = payload || '{\"title\":\"Edited\"}'::jsonb WHERE id = '$ST2'" "A story is sealed when it is issued; it is withdrawn, never edited."
sqlrefused "a withdrawn story withdrawn again" "UPDATE story_records SET withdrawal_reason = 'Verification: again, and again.' WHERE id = '$ST'" "a withdrawn story stays on the record as it is"
sqlrefused "a withdrawal by someone other than the steward" "UPDATE story_records SET withdrawn_at = now(), withdrawn_by_person_id = '$OTHER', withdrawal_reason = 'Verification: not the steward.' WHERE id = '$ST2'" "Only the steward withdraws a story of record" "$OTHER"
sqlrefused "a story deleted, as lvrf_app" "DELETE FROM story_records WHERE id = '$ST2'" "permission denied for table story_records"
DEL="$(printf "BEGIN;\nDELETE FROM story_records WHERE id = '%s';\nROLLBACK;\n" "$ST2" | psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" 2>&1 || true)"
printf '%s' "$DEL" | has -F "A story of record is on the record; it is withdrawn, never deleted." && ok "a story deleted, as the owner → refused by story_records_no_delete" || bad "the owner's delete: $(printf '%s' "$DEL" | tail -2)"

step "6. A fixture account: Decision, Realization, one measurement corrected, Compounding"
expect POST /api/account-inputs "$(J institution "$(J name "Corbel Freight (S7b fixture, invented)" industry_slug manufacturing classification_note 'Verification: classified for S7b.')" persons "[$(J full_name 'K7b owner (invented)' email "owner.$TS@k7b.example" title Owner)]")" 201 "a fixture account"
INST="$(rj b.institution_id)"; OWNER="$(rj b.person_ids[0])"
make_customer_side "$INST" "$OWNER"
expect POST "/api/institutions/$INST/offerings" "$(J offering_key skillsoft_compliance_suite capability_name 'K7b capability' owner_person_id "$OWNER" is_primary false basis 'Verification: EHS solution.')" 201 "  ...an offering, with its capability"
d() { q "SELECT to_char((now() AT TIME ZONE 'UTC')::date + ($1), 'YYYY-MM-DD')"; }
DM="$(d -30)"; DV="$(d -1)"; DVB="$(d -2)"   # §46 D4: B is measured on its own date, so A and B are two measurements
outcome() {  # NAME -> stdout: outcome id, engagement id
  req POST "/api/institutions/$INST/value-outcomes" "$(J engagement_name "K7b engagement $1" engagement_owner_person_id "$OWNER" capability_name 'K7b capability' metric "$(J name "K7b TRIR $1" unit 'incidents per 200,000 hours' direction decrease source_system 'verification system of record' owner_person_id "$OWNER")" baseline_value 1.4 baseline_measured_at 2025-09-30T00:00:00Z)"
  [ "$CODE" = "201" ] && echo "$(rj b.value_outcome_id) $(rj b.engagement_id)" || { echo "ERR $CODE $(said)"; return 1; }
}
read -r OA EA <<< "$(outcome A)"; read -r OB EB <<< "$(outcome B)"
case "$OA$OB" in *ERR*) bad "outcomes: $OA $OB"; exit 1 ;; esac
CB() { J target_value 1.0 committed_by_person_id "$OWNER" committed_at "${DM}T12:00:00Z" promised_measured_on "$(d 200)" commitment_note 'Verification: committed (S7b fixture).' attribution_method contribution_only measure_class capability_performance; }
EVA() { J kind system_export provenance "Fixture source for: K7b actual $1 (not a source)" summary "K7b TRIR extract $1 (fixture)" supports actual confidence medium source_verified true ai_sourced false simulated false evidence_form quote quote_text "Verification fixture quote $1, not a source." how_read 'Verification fixture: read from the fixture quote as written.'; }
VB() { J verified_by_person_id "$OWNER" verified_at "${DV}T13:00:00Z" attestation_note 'Verification: checked against the fixture system of record.'; }
seal() { state_hypothesis "$1" > /dev/null 2>&1 || true; expect POST "/api/engagements/$1/produce-run" "$(J banner_title 'OUTSIDE-IN HYPOTHESIS' note "$2" source_fixture s7b)" 201 "  ...produced: $2"; local run; run="$(rj b.value_run_id)"; expect POST "/api/value-runs/$run/lock" "$(J lock_reason 'Verification: sealed.')" 200 "  ...locked"; }
stage_is() {  # LABEL STAGE TITLE
  draft "$INST"
  [ "$(dj 'p.stage')" = "$2" ] && [ "$(dj 'p.title')" = "$3" ] && ok "$1: stage $2, \"$3\"" || bad "$1: stage $(dj 'p.stage'), \"$(dj 'p.title')\" (expected $2, \"$3\")"
}
expect POST "/api/value-outcomes/$OA/commit" "$(CB)" 201 "  ...A committed"
seal "$EA" "Verification: A committed"
stage_is "a locked run, no verified actual" decision "Story of record: decision"
walk draft "decision" "$W/dec.log" INST="$INST" STAGE=decision TITLE="Story of record: decision"; tally "$W/dec.log"
expect POST "/api/value-outcomes/$OA/evidence" "$(EVA a)" 201 "  ...A's actual evidence, row a"; RA="$(rj b.evidence_id)"
expect POST "/api/value-outcomes/$OA/measure" "$(J actual_value 1.1 actual_measured_at "${DV}T12:00:00Z")" 200 "  ...A measured"
expect POST "/api/value-outcomes/$OA/verify" "$(VB)" 200 "  ...A verified by a customer-side person"
seal "$EA" "Verification: A verified"
stage_is "a verified actual in a sealed run" realization "Success story"
walk draft "realization" "$W/rea.log" INST="$INST" STAGE=realization TITLE="Success story"; tally "$W/rea.log"
RES="$(dj 'p.engagements.filter(g=>g.result).length')"
[ "$RES" = 1 ] && ok "the result is carried for A's engagement" || bad "results: $RES"
SUPA="$(J about account kind system_export summary 'K7b TRIR extract a, corrected (fixture)' provenance 'Fixture source for: K7b actual a, corrected (not a source)' evidence_form quote quote_text 'Verification fixture quote a, corrected, not a source.' how_read 'Verification fixture: read from the corrected fixture quote as written.' reason 'Verification: the same measurement, corrected.')"
expect POST "/api/evidence/$RA/supersede" "$SUPA" 201 "  ...row a corrected by supersession (row a')"; RA2="$(rj b.evidence_id)"
seal "$EA" "Verification: A again, on the corrected row"
LAST="$(q "SELECT r.payload FROM value_runs r WHERE r.engagement_id = '$EA' ORDER BY r.run_number DESC LIMIT 1" | node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const p=JSON.parse(s);console.log(p.realization+':'+(p.evidence||[]).filter(e=>e.supports==='actual').map(e=>e.evidence_id).join(','))})")"
[ "$LAST" = "verified:$RA2" ] && ok "the second verified run seals the corrected row a' as its actual" || bad "the second run seals: $LAST (expected verified:$RA2)"
stage_is "a row and its correction in two verified runs: one measurement" realization "Success story"
expect POST "/api/value-outcomes/$OB/commit" "$(CB)" 201 "  ...B committed"
expect POST "/api/value-outcomes/$OB/evidence" "$(EVA b)" 201 "  ...B's actual evidence, its own row b"
expect POST "/api/value-outcomes/$OB/measure" "$(J actual_value 1.05 actual_measured_at "${DVB}T12:00:00Z")" 200 "  ...B measured, on its own date"
expect POST "/api/value-outcomes/$OB/verify" "$(VB)" 200 "  ...B verified"
seal "$EB" "Verification: B verified"
stage_is "a second verified run on a separate measurement" compounding "Success story"
walk draft "compounding" "$W/com.log" INST="$INST" STAGE=compounding TITLE="Success story"; tally "$W/com.log"
grep -q 'results-heading' "$PAGE" && ok "\"Results\" renders only at Realization and above (the walks above: absent at Decision)" || bad "no Results section in the page"

step "6c. S7b.2 on the fixture account: one current story per account and audience, every act through the page"
walk current "fixture: none" "$W/f0.log" INST="$INST" EXPECT_CURRENT=none; tally "$W/f0.log"
walk issue "fixture: issue" "$W/f1.log" INST="$INST"; tally "$W/f1.log"; SF1="$(grep '^ISSUED' "$W/f1.log" | cut -d' ' -f2)"
[ -n "$SF1" ] && [ "$(q "SELECT audience || ':' || (withdrawn_at IS NULL)::text FROM story_records WHERE id = '$SF1'")" = "internal:true" ] && ok "  ...${SF1:0:8} issued through the page, internal, current" || bad "  ...fixture issue: $SF1"
SF1_ON="$(day_of "$SF1")"
walk current "fixture: same" "$W/f2.log" INST="$INST" EXPECT_CURRENT=same CURRENT="$SF1" CURRENT_ON="$SF1_ON"; tally "$W/f2.log"
K0="$(counts)"
expect POST "/api/institutions/$INST/stories" '{"audience":"internal"}' 409 "the same story again (nothing changed)" "$(SAME_SAYS "$SF1" "$SF1_ON")"
[ "$(said)" = "$(SAME_SAYS "$SF1" "$SF1_ON")" ] && ok "  ...in exactly Brad's words" || bad "  ...said: $(said)"
[ "$(counts)" = "$K0" ] && ok "  ...no story row and no act written" || bad "  ...rows/acts: $(counts) (were $K0)"
walk issue "fixture: client" "$W/f3.log" INST="$INST" AUDIENCE=client; tally "$W/f3.log"; SC1="$(grep '^ISSUED' "$W/f3.log" | cut -d' ' -f2)"
[ "$(q "SELECT string_agg(audience, ',' ORDER BY audience) FROM story_records WHERE institution_id = '$INST' AND withdrawn_at IS NULL")" = "client,internal" ] \
  && ok "  ...the client audience issued (${SC1:0:8}) beside it: one current story for each audience" || bad "  ...current: $(q "SELECT string_agg(audience, ',') FROM story_records WHERE institution_id = '$INST' AND withdrawn_at IS NULL")"
seal "$EB" "Verification: S7b.2, the record changes"
draft "$INST"
[ "$(dj 'b.current_story.id + ":" + b.current_story.same')" = "$SF1:false" ] && ok "the record changed (a new locked run): the draft names ${SF1:0:8}, its hash no longer the draft's" || bad "draft current: $(dj 'JSON.stringify(b.current_story)')"
walk current "fixture: changed" "$W/f4.log" INST="$INST" EXPECT_CURRENT=changed CURRENT="$SF1"; tally "$W/f4.log"
K0="$(counts)"
expect POST "/api/institutions/$INST/stories" '{"audience":"internal"}' 409 "a changed record while ${SF1:0:8} is current" "$(CHANGED_SAYS "$SF1")"
[ "$(said)" = "$(CHANGED_SAYS "$SF1")" ] && ok "  ...in exactly Brad's words" || bad "  ...said: $(said)"
[ "$(counts)" = "$K0" ] && ok "  ...no story row and no act written" || bad "  ...rows/acts: $(counts) (were $K0)"
FP1="$(DPAY)"; FST="$(dj 'p.stage')"
sqlrefused "a changed record while ${SF1:0:8} is current, by SQL (the guard)" "$(INSA "$INST" internal "$FST" "$FP1" "$(HXOF "$FP1")" "$S")" "$(CHANGED_SAYS "$SF1")"
walk withdraw "fixture: withdraw ${SF1:0:8}" "$W/f5.log" STORY="$SF1" REASON="Verification: the record changed; withdrawn to issue the new story."; tally "$W/f5.log"
sqlrefused "a story issued with no act recorded (none current now)" "$(INSA "$INST" internal "$FST" "$FP1" "$(HXOF "$FP1")" "$S")" "a story issued with no governance act recorded"
walk current "fixture: none again" "$W/f6.log" INST="$INST" EXPECT_CURRENT=none; tally "$W/f6.log"
walk issue "fixture: the new story" "$W/f7.log" INST="$INST"; tally "$W/f7.log"; SF2="$(grep '^ISSUED' "$W/f7.log" | cut -d' ' -f2)"
[ -n "$SF2" ] && [ "$(q "SELECT (a.payload_hash <> b.payload_hash)::text FROM story_records a, story_records b WHERE a.id = '$SF1' AND b.id = '$SF2'")" = true ] \
  && ok "  ...after the withdrawal the new story issues (${SF2:0:8}), with the changed record's hash" || bad "  ...the new story: $SF2"
walk withdraw "fixture: withdraw ${SF2:0:8}" "$W/f8.log" STORY="$SF2" REASON="Verification: withdrawn, to issue the identical story again."; tally "$W/f8.log"
for w in 1280 390; do walk withdrawn "fixture: ${SF2:0:8} withdrawn, $w" "$W/f8w$w.log" WIDTH=$w STORY="$SF2"; tally "$W/f8w$w.log"; done
walk issue "fixture: identical to a withdrawn one" "$W/f9.log" INST="$INST"; tally "$W/f9.log"; SF3="$(grep '^ISSUED' "$W/f9.log" | cut -d' ' -f2)"
[ -n "$SF3" ] && [ "$(q "SELECT (a.payload_hash = b.payload_hash)::text FROM story_records a, story_records b WHERE a.id = '$SF2' AND b.id = '$SF3'")" = true ] \
  && ok "  ...a story identical to a withdrawn one issues (${SF3:0:8}, ${SF2:0:8}'s hash): the rule is about current stories" || bad "  ...identical after withdrawal: $SF3"
[ "$(q "SELECT count(*) FROM story_records WHERE institution_id = '$INST' AND withdrawn_at IS NULL")" = 2 ] && ok "  ...SQL: two current stories on the account, one per audience" || bad "  ...current count"

step "6b. The placement fixture (S7b.1): one account, two engagements, a finding on the first"
expect POST /api/account-inputs "$(J institution "$(J name "Tessel Mills (S7b.1 fixture)" industry_slug manufacturing classification_note 'Verification: classified for S7b.1.')" persons "[$(J full_name 'K7p owner (fixture)' email "ownerp.$TS@k7b.example" title Owner)]")" 201 "a fixture account (no one customer-side, so a finding can be stated)"
INSTP="$(rj b.institution_id)"; OWNERP="$(rj b.person_ids[0])"
expect POST "/api/institutions/$INSTP/offerings" "$(J offering_key skillsoft_compliance_suite capability_name 'K7p capability' owner_person_id "$OWNERP" is_primary false basis 'Verification: EHS solution.')" 201 "  ...an offering, with its capability"
outp() {  # NAME -> stdout: outcome id, engagement id
  req POST "/api/institutions/$INSTP/value-outcomes" "$(J engagement_name "K7p engagement $1" engagement_owner_person_id "$OWNERP" capability_name 'K7p capability' metric "$(J name "K7p TRIR $1" unit 'incidents per 200,000 hours' direction decrease source_system 'verification system of record' owner_person_id "$OWNERP")" baseline_value 1.4 baseline_measured_at 2025-09-30T00:00:00Z)"
  [ "$CODE" = "201" ] && echo "$(rj b.value_outcome_id) $(rj b.engagement_id)" || { echo "ERR $CODE $(said)"; return 1; }
}
read -r OPA EPA <<< "$(outp first)"; read -r OPB EPB <<< "$(outp second)"
case "$OPA$OPB" in *ERR*) bad "fixture outcomes: $OPA $OPB"; exit 1 ;; esac
seal "$EPA" "Verification: the first engagement sealed"; seal "$EPB" "Verification: the second engagement sealed"
expect POST "/api/value-outcomes/$OPA/figure-findings" "$(J field baseline_value reason 'Verification: the first engagement baseline has no source on record.')" 201 "  ...a finding on the first engagement's baseline"
FP="$(rj b.figure_finding_id)"
OWNERS_P="$(q "SELECT json_object_agg(f.id, vo.engagement_id) FROM figure_findings f JOIN value_outcomes vo ON vo.id = f.value_outcome_id WHERE f.institution_id = '$INSTP'")"
[ "$OWNERS_P" = "{ \"$FP\" : \"$EPA\" }" ] && ok "  ...SQL: the finding's outcome belongs to the first engagement" || bad "  ...owners: $OWNERS_P"
draft "$INSTP"
[ "$(dj 'p.engagements.map(g=>g.id).join(",")')" = "$EPA,$EPB" ] && ok "the draft reads two engagements, the first first" || bad "engagements: $(dj 'p.engagements.map(g=>g.id.slice(0,8)).join(",")')"
[ "$(dj 'p.findings.map(f=>f.engagement_id).join(",")')" = "$EPA" ] && ok "the finding seals the first engagement" || bad "finding engagement: $(dj 'p.findings.map(f=>f.engagement_id).join(",")')"
FIXP=(INST="$INSTP" STAGE=decision TITLE="Story of record: decision" FINDING_OWNERS="$OWNERS_P" TENANT="$TENANT")
for w in 1280 390; do walk draft "placement $w" "$W/p$w.log" WIDTH=$w "${FIXP[@]}"; tally "$W/p$w.log"; done

step "7. Breaks"
CURIA_HE=(INST="$C" STAGE=reference TITLE="Story of record" HEADLINE_ERRATA="$HE")
echo "  B1: the headline score printed without its adjacent errata"
edit "$PAGE" "      {r.errata.map((x) => (" "      {(testid === 'headline-score' ? [] : r.errata).map((x) => ("
sleep 3; walk draft "B1" "$W/b1.log" "${CURIA_HE[@]}"; broke "B1" "$W/b1.log" "errata prints beside its score"; restore "$PAGE"
echo "  B2: \"Results\" below Realization"
edit "$PAGE" "      {reachedResult && (" "      {(reachedResult || true) && ("
sleep 3; walk draft "B2" "$W/b2.log" "${CURIA_HE[@]}"; broke "B2" "$W/b2.log" '"Results" does not render'; restore "$PAGE"
echo "  B3: a figure with no ledger entry"
edit "$COMP" "    for (const f of findings.filter((x) => x.engagement_id === g.id)) findingEntry(f);" "    for (const f of findings.filter((x) => x.engagement_id === g.id).slice(1)) findingEntry(f);"
restart_server; walk draft "B3" "$W/b3.log" "${CURIA_HE[@]}"; broke "B3" "$W/b3.log" "ledger number"; restore "$COMP"; restart_server
echo "  B4: a reference example computed as Decision"
edit "$COMP" "  if (marker) stage = 'reference';" "  if (marker && false) stage = 'reference';"
restart_server; draft "$C"; [ "$(dj 'p.stage')" = decision ] && ok "B4: caught by the draft check — stage $(dj 'p.stage'), not reference" || bad "B4: stage $(dj 'p.stage')"
# S7b.2: ${ST2:0:8} is Curia's current story, and the route refuses any issue while it is; withdrawn first through the
# page, so this issue reaches the database's reference check, as B4 was built to show.
walk withdraw "B4 setup: withdraw ${ST2:0:8}" "$W/b4w.log" STORY="$ST2" REASON="Verification: withdrawn so B4's issue reaches the database (S7b.2)."; tally "$W/b4w.log"
RF0="$(q "SELECT count(*) FROM refusals WHERE message LIKE '%its story is a reference story%'")"
expect POST "/api/institutions/$C/stories" '{"audience":"internal"}' 422 "B4: ...and issuing it is refused by the database" "reference story"
[ "$(q "SELECT count(*) FROM refusals WHERE message LIKE '%its story is a reference story%'")" = "$((RF0 + 1))" ] && ok "B4: ...the database's refusal recorded" || bad "B4: no refusal recorded"
restore "$COMP"; restart_server
echo "  B5: Print on a draft"
edit "$PAGE" '                {issued && <p className="m-0 mb-2' '                <button type="button" data-testid="print-story">Print</button>{issued && <p className="m-0 mb-2'
sleep 3; walk draft "B5" "$W/b5.log" "${CURIA_HE[@]}"; broke "B5" "$W/b5.log" "no Print control"; restore "$PAGE"
echo "  B6: an erratum dropped"
edit "$COMP" "      WHERE x.value_run_id = ANY(\$1::uuid[]) AND NOT EXISTS" "      WHERE x.value_run_id = ANY(\$1::uuid[]) AND x.kind::text <> 'misstated_finding' AND NOT EXISTS"
restart_server; draft "$C"
[ "$(dj 'p.engagements.flatMap(g=>g.runs.flatMap(r=>r.errata.map(x=>x.id+"="+x.line))).sort().join("|")')" != "$ERR_SQL" ] && ok "B6: caught by the SQL comparison — the errata no longer match the record" || bad "B6: not caught"
walk draft "B6" "$W/b6.log" "${CURIA_HE[@]}"; broke "B6" "$W/b6.log" "errata prints beside its score"; restore "$COMP"; restart_server
echo "  B7: a plan code on screen"
edit "$PAGE" "the story of record</span>" "the story of record §27</span>"
node scripts/check_plain_words.mjs > "$W/b7.log" 2>&1 && bad "B7: not caught by check_plain_words" || ok "B7: caught — $(grep -m1 -i 'StoryPage' "$W/b7.log" | cut -c1-160)"
restore "$PAGE"; node scripts/check_plain_words.mjs > /dev/null 2>&1 && ok "  ...check_plain_words passes again" || bad "  ...check_plain_words fails after the restore"
echo "  B8: \"Success story\" below Realization"
edit "$COMP" "  if (stage === 'decision') return 'Story of record: decision';" "  if (stage === 'decision') return 'Success story';"
restart_server
expect POST /api/account-inputs "$(J institution "$(J name "Halden Works (S7b fixture, invented)" industry_slug manufacturing classification_note 'Verification: classified for S7b B8.')" persons "[$(J full_name 'K7b8 owner (invented)' email "owner8.$TS@k7b.example" title Owner)]")" 201 "  ...a Decision account for B8"
INST8="$(rj b.institution_id)"; OWNER8="$(rj b.person_ids[0])"; make_customer_side "$INST8" "$OWNER8"
expect POST "/api/institutions/$INST8/offerings" "$(J offering_key skillsoft_compliance_suite capability_name 'K7b8 capability' owner_person_id "$OWNER8" is_primary false basis 'Verification: EHS solution.')" 201 "  ...its offering"
req POST "/api/institutions/$INST8/value-outcomes" "$(J engagement_name "K7b8 engagement" engagement_owner_person_id "$OWNER8" capability_name 'K7b8 capability' metric "$(J name "K7b8 TRIR" unit 'incidents per 200,000 hours' direction decrease source_system 'verification system of record' owner_person_id "$OWNER8")" baseline_value 1.4 baseline_measured_at 2025-09-30T00:00:00Z)"
E8="$(rj b.engagement_id)"; seal "$E8" "Verification: B8 Decision"
walk draft "B8" "$W/b8.log" INST="$INST8" STAGE=decision TITLE="Story of record: decision"; broke "B8" "$W/b8.log" 'no "Success story"'
restore "$COMP"; restart_server
echo "  B9: a corrected row counted as a second measurement (read on undated copies of A's two verified runs: a row and its correction)"
# §46 D4 (Brad's ruling, 19 Dec 2026): A's row and its correction share A's sealed measurement date, so on A's own v6 runs the
# date rule alone keeps the story at Realization. The condition still decides runs that seal no date, so B9 reads copies of
# A's two verified runs with case.measurement removed, by SQL on this clone (triggers off), on a fixture engagement of a
# fixture account of their own (so the account above keeps its story).
expect POST /api/account-inputs "$(J institution "$(J name "Torvane Mills (S7b fixture, invented)" industry_slug manufacturing classification_note 'Verification: classified for S7b B9.')" persons "[$(J full_name 'K7b9 owner (invented)' email "owner9.$TS@k7b.example" title Owner)]")" 201 "  ...a fixture account for B9"
INST9="$(rj b.institution_id)"
E9="$(psql -X -q -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" <<SQL | tail -1
SET session_replication_role = replica;
INSERT INTO engagements SELECT (jsonb_populate_record(NULL::engagements, to_jsonb(g) || jsonb_build_object('id', gen_random_uuid(), 'institution_id', '$INST9', 'name', g.name || ' (§46 B9 fixture: undated copies)'))).* FROM engagements g WHERE g.id = '$EA' RETURNING id;
SQL
)"
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" > /dev/null <<SQL
SET session_replication_role = replica;
INSERT INTO value_runs SELECT (jsonb_populate_record(NULL::value_runs, to_jsonb(r) || jsonb_build_object('id', gen_random_uuid(), 'engagement_id', '$E9',
  'payload_hash', encode(sha256((r.payload_hash || ' B9 copy')::bytea), 'hex'),
  'payload', jsonb_set(r.payload, '{case}', (r.payload->'case') - 'measurement')))).* FROM value_runs r
 WHERE r.engagement_id = '$EA' AND r.payload->>'realization' = 'verified';
SQL
B9C="$(q "SELECT count(*) || ':' || count(*) FILTER (WHERE payload->'case' ? 'measurement') FROM value_runs WHERE engagement_id = '$E9'")"
[ "$B9C" = "2:0" ] && ok "  ...A's two verified runs copied to ${E9:0:8}, neither sealing a measurement date" || bad "  ...B9 copies: $B9C (expected 2:0)"
STAGE_9C="$(DATABASE_URL="$VERIFY_URL" npx tsx scripts/lib/story_stage.mts "$TEN" "$INST9" "$E9" 2>&1 | tail -1)"
[ "$STAGE_9C" = realization ] && ok "  ...control: the undated copies of a row and its correction are one measurement (realization)" || bad "  ...control B9: the undated copies read $STAGE_9C"
edit "$COMP" ".map((e) => rootOf.get(e.evidence_id as string) ?? (e.evidence_id as string))));" ".map((e) => (e.evidence_id as string))));"
restart_server
STAGE_9="$(DATABASE_URL="$VERIFY_URL" npx tsx scripts/lib/story_stage.mts "$TEN" "$INST9" "$E9" 2>&1 | tail -1)"
[ "$STAGE_9" = compounding ] && ok "B9: caught — with the condition removed, the undated row and its correction read as two measurements (compounding)" || bad "B9: not caught — the undated copies read $STAGE_9"
STAGE_A="$(DATABASE_URL="$VERIFY_URL" npx tsx scripts/lib/story_stage.mts "$TEN" "$INST" "$EA" 2>&1 | tail -1)"
[ "$STAGE_A" = realization ] && ok "  ...A's own v6 runs stay realization with the condition removed: their one sealed date holds them (D4)" || bad "  ...A's own runs with the condition removed read $STAGE_A"
restore "$COMP"; restart_server
STAGE_A2="$(DATABASE_URL="$VERIFY_URL" npx tsx scripts/lib/story_stage.mts "$TEN" "$INST9" "$E9" 2>&1 | tail -1)"
[ "$STAGE_A2" = realization ] && ok "  ...restored: the undated row and its correction are one measurement (realization)" || bad "  ...restored, the undated copies read $STAGE_A2"

echo "  P: a finding printed after every engagement, under none (S7b.1)"
edit "$PAGE" "  const placed = p.findings.filter((f) => f.engagement_id !== undefined" "  const placed = p.findings.filter((f) => false && f.engagement_id !== undefined"
sleep 3; walk draft "P" "$W/bp.log" WIDTH=1280 "${FIXP[@]}"; broke "P" "$W/bp.log" "inside the block of the engagement"; restore "$PAGE"
echo "  R: the ledger numbered findings-first, version 1's order (S7b.1)"
edit "$COMP" "    scoreEntry(g, latest);
    errataEntries(latest);
  }" "    scoreEntry(g, latest);
    errataEntries(latest);
  }
  for (const f of findings) findingEntry(f);"
restart_server; walk draft "R" "$W/br.log" WIDTH=1280 "${CURIA_HE[@]}" FINDING_OWNERS="$OWNERS_C" TENANT="$TENANT"; broke "R" "$W/br.log" "reading order"; restore "$COMP"; restart_server
echo "  G: the banners at 4 px (S7b.1)"
editall "$PAGE" "px-4 py-1 font-mono sm:px-6 print:px-1" "px-1 py-1 font-mono"
sleep 3; walk draft "G" "$W/bg.log" WIDTH=1280 "${CURIA_HE[@]}"; broke "G" "$W/bg.log" "16 px from the left edge"; restore "$PAGE"
echo "  C: the ledger # free to break (S7b.1)"
edit "$PAGE" "w-[3.2em] whitespace-nowrap font-mono text-gold-ink [overflow-wrap:normal]" "font-mono text-gold-ink"; edit "$PAGE" "<th className={TH + ' w-[3.2em]'}>#</th>" "<th className={TH}>#</th>"
sleep 3; walk draft "C" "$W/bc.log" WIDTH=1280 "${CURIA_HE[@]}"; broke "C" "$W/bc.log" "two-digit ledger # is one line"; restore "$PAGE"

step "7b. S7b.2 breaks"
SF3_ON="$(day_of "$SF3")"
echo "  S7b.2 B1: the route's check removed"
edit "$ROUTE" "      if (current) {" "      if (current && false) {"
restart_server; K0="$(counts)"
expect POST "/api/institutions/$INST/stories" '{"audience":"internal"}' 422 "S7b.2 B1: caught — the guard refuses" "$(SAME_SAYS "$SF3" "$SF3_ON")"
[ "$(counts)" = "$K0" ] && ok "  ...S7b.2 B1: no story row and no act written" || bad "  ...S7b.2 B1: rows/acts $(counts)"
restore "$ROUTE"; restart_server
echo "  S7b.2 B2: the guard's check removed, on the clone"
q "SELECT pg_get_functiondef('lvrf_story_record_guard'::regproc)" > "$W/guard.sql"; G0="$(q "SELECT md5(prosrc) FROM pg_proc WHERE proname = 'lvrf_story_record_guard'")"
python3 - "$W/guard.sql" "$W/guard_broken.sql" <<'PYB'
import sys, re; s = open(sys.argv[1]).read()
a = s.index("  SELECT s.id, s.payload_hash, s.issued_at INTO cur"); b = s.index("  NEW.issued_at := now();", a)
open(sys.argv[2], 'w').write(s[:a] + s[b:])
PYB
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f "$W/guard_broken.sql" > /dev/null && [ "$(q "SELECT md5(prosrc) FROM pg_proc WHERE proname = 'lvrf_story_record_guard'")" != "$G0" ] && ok "  ...S7b.2 B2: the guard replaced without its check" || bad "  ...S7b.2 B2: the broken guard did not apply"
expect POST "/api/institutions/$INST/stories" '{"audience":"internal"}' 409 "S7b.2 B2: caught — the route refuses" "$(SAME_SAYS "$SF3" "$SF3_ON")"
FP3="$(q "SELECT payload::text FROM story_records WHERE id = '$SF3'")"
sqlrefused "S7b.2 B2: ...and by SQL the index still refuses it" "$(INSA "$INST" internal "$FST" "$FP3" "$(HXOF "$FP3")" "$S")" "story_records_one_current"
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f "$W/guard.sql" > /dev/null; [ "$(q "SELECT md5(prosrc) FROM pg_proc WHERE proname = 'lvrf_story_record_guard'")" = "$G0" ] && ok "  ...S7b.2 B2: the guard restored (md5 of its source as before)" || bad "  ...S7b.2 B2: the guard not restored"
echo "  S7b.2 B3: the race, two sessions on one account and audience (the B8 account, no story)"
draft "$INST8"; P8="$(DPAY)"
race() {  # -> stdout: session B's result. A inserts with its act and holds 6 s, then commits; B inserts 2 s in.
  local a="$W/race_a.sql" b="$W/race_b.sql"
  printf "BEGIN;\nSET LOCAL ROLE lvrf_app;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\nWITH s AS (%s RETURNING id) INSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, evidence_ids, actor_person_id, route) SELECT '%s', 'issue', 'story_records', s.id, '{}', '%s', 'POST /api/institutions/:institutionId/stories' FROM s;\nSELECT pg_sleep(6);\nCOMMIT;\n" \
    "$S" "$(INSA "$INST8" internal decision "$P8" "$(HXOF "$P8")" "$S")" "$TEN" "$S" > "$a"
  printf "BEGIN;\nSET LOCAL ROLE lvrf_app;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\n%s;\nSELECT 'B LANDED';\nROLLBACK;\n" "$S" "$(INSA "$INST8" internal decision "$P8" "$(HXOF "$P8")" "$S")" > "$b"
  psql -X -q -d "$VERIFY_DB" -f "$a" > "$W/race_a.out" 2>&1 & local ap=$!
  sleep 2; local t0; t0=$(date +%s)
  psql -X -q -At -d "$VERIFY_DB" -f "$b" > "$W/race_b.out" 2>&1 || true
  echo "waited $(( $(date +%s) - t0 ))s: $(tr '\n' ' ' < "$W/race_b.out" | cut -c1-600)"  # §39 Gate A: 200 cut the constraint's name when the session's id printed first
  wait "$ap"
}
R1="$(race)"
WAITED="$(printf '%s' "$R1" | sed -E 's/^waited ([0-9]+)s.*/\1/')"
printf '%s' "$R1" | has "story_records_one_current" && ! printf '%s' "$R1" | has "B LANDED" && [ "$WAITED" -ge 3 ] \
  && ok "S7b.2 B3: the second session waited ${WAITED}s for the first, then failed on story_records_one_current" || bad "S7b.2 B3: B: $R1 (A: $(tr '\n' ' ' < "$W/race_a.out" | cut -c1-200))"
RACED="$(q "SELECT id FROM story_records WHERE institution_id = '$INST8' AND withdrawn_at IS NULL")"
[ "$(q "SELECT count(*) FROM story_records WHERE institution_id = '$INST8'")" = 1 ] && ok "  ...one story for the account (the first session's, ${RACED:0:8})" || bad "  ...rows on the B8 account: $(q "SELECT count(*) FROM story_records WHERE institution_id = '$INST8'")"
psql -X -q -d "$VERIFY_DB" -c "BEGIN; SELECT set_config('lvrf.actor_person_id', '$S', true); UPDATE story_records SET withdrawn_at = now(), withdrawn_by_person_id = '$S', withdrawal_reason = 'Verification: the race fixture, withdrawn.' WHERE id = '$RACED'; INSERT INTO governance_acts (tenant_id, act, subject_table, subject_id, evidence_ids, actor_person_id, reason, route) VALUES ('$TEN', 'withdraw', 'story_records', '$RACED', '{}', '$S', 'Verification: the race fixture, withdrawn.', 'POST /api/stories/:id/withdraw'); COMMIT;" > "$W/race_w.out" 2>&1
[ "$(q "SELECT count(*) FROM story_records WHERE institution_id = '$INST8' AND withdrawn_at IS NULL")" = 0 ] && ok "  ...the race fixture withdrawn (by SQL on the clone, not proven through the page), so the break starts clean" || bad "  ...not withdrawn: $(cat "$W/race_w.out")"
q "DROP INDEX story_records_one_current" > /dev/null && ok "  ...S7b.2 B3: the index dropped, on the clone"
R2="$(race)"
printf '%s' "$R2" | has "B LANDED" && ok "S7b.2 B3: caught — without the index the second session's insert lands beside the first's ($R2)" || bad "S7b.2 B3: not caught: $R2"
q "CREATE UNIQUE INDEX story_records_one_current ON story_records USING btree (institution_id, audience) WHERE withdrawn_at IS NULL" > /dev/null 2>&1 \
  && ok "  ...S7b.2 B3: the index re-created (the first session's row is the only current one)" || bad "  ...S7b.2 B3: the index could not be re-created"
echo "  S7b.2 B4: the draft route names no current story"
edit "$ROUTE" "current_story: await currentStory(pool, institutionId, audience, payload) });" "current_story: null });"
restart_server; walk current "S7b.2 B4" "$W/o4.log" INST="$INST" EXPECT_CURRENT=same CURRENT="$SF3" CURRENT_ON="$SF3_ON"; broke "S7b.2 B4" "$W/o4.log" "no issue control"
restore "$ROUTE"; restart_server
walk current "S7b.2 B4 restored" "$W/o4r.log" INST="$INST" EXPECT_CURRENT=same CURRENT="$SF3" CURRENT_ON="$SF3_ON"; [ "$(fails "$W/o4r.log")" = 0 ] && ok "  ...S7b.2 B4: restored, the page shows \"Issued as ${SF3:0:8}\" and no button" || bad "  ...S7b.2 B4 restored: $(grep -m1 '^FAIL' "$W/o4r.log")"

step "7c. §39 breaks: the list, the withdrawal line, the matching draft, the story's record line"
SF3_ON="$(day_of "$SF3")"; WD="$(q "SELECT id FROM story_records WHERE institution_id = '$INST' AND withdrawn_at IS NOT NULL ORDER BY withdrawn_at DESC LIMIT 1")"
cur() { walk current "$1" "$2" INST="$INST" EXPECT_CURRENT="${3:-same}" CURRENT="$SF3" CURRENT_ON="$SF3_ON"; }
cur "§39 control" "$W/s0.log"; [ "$(fails "$W/s0.log")" = 0 ] && ok "  ...§39 control: the fixture's page passes before the breaks (${SF3:0:8} current, ${WD:0:8} withdrawn)" || bad "  ...§39 control: $(grep -m1 '^FAIL' "$W/s0.log")"
echo "  L1: the current mark taken off"
edit "$PAGE" '{!s.withdrawn_at && <> · <span className="font-semibold text-ink" data-testid="issued-story-current">current</span></>}' ''
cur "L1" "$W/l1.log"; broke "L1" "$W/l1.log" "the current mark on exactly"; restore "$PAGE"
echo "  L2: the list's (UTC) dropped"
edit "$PAGE" '· issued {s.issued_at.slice(0, 10)} (UTC) by' '· issued {s.issued_at.slice(0, 10)} by'
cur "L2" "$W/l2.log"; broke "L2" "$W/l2.log" 'every date says'; restore "$PAGE"
echo "  L3: the withdrawal line's (UTC) dropped"
edit "$PAGE" 'Withdrawn {s.withdrawn.at.slice(0, 10)} (UTC) by' 'Withdrawn {s.withdrawn.at.slice(0, 10)} by'
walk withdrawn "L3" "$W/l3.log" STORY="$WD"; broke "L3" "$W/l3.log" 'withdrawal line says'; restore "$PAGE"
echo "  D1: the matching banner shown when the record has changed (the composer reports every draft changed, on the clone)"
edit "$COMP" "'hex') AS same" "'hex') AND false AS same"; restart_server
cur "D1 control" "$W/d1c.log" changed; [ "$(fails "$W/d1c.log")" = 0 ] && ok "  ...D1 control: with the record reported changed, the page shows DRAFT and \"a draft, not issued\"" || bad "  ...D1 control: $(grep -m1 '^FAIL' "$W/d1c.log")"
edit "$PAGE" "const sameAs: SameAs = current?.same ? {" "const sameAs: SameAs = current ? {"
cur "D1" "$W/d1.log" changed; broke "D1" "$W/d1.log" "the DRAFT banner, not the issued one"; restore "$PAGE"; restore "$COMP"; restart_server
echo "  D2: \"a draft, not issued\" kept when the draft matches"
edit "$PAGE" ' : sameAs ? ` · issued as ${sameAs.id.slice(0, 8)} on ${sameAs.issued_on} (UTC), unchanged`' ''
cur "D2" "$W/d2.log"; broke "D2" "$W/d2.log" 'the stage line reads "issued as'; restore "$PAGE"
echo "  SP: the story's record line without \"not a recorded print\""
# §46 (Test 12): retargeted; the line names a print request when the Print button recorded one, and otherwise says this.
edit "$PAGE" '(UTC) · ${NOT_RECORDED}`}`;' '(UTC)`}`;'
walk issued "SP" "$W/sp.log" WIDTH=1280 STORY="$ST" HASH="$SH" "${CURIA[@]}"; broke "SP" "$W/sp.log" "not a recorded print"; restore "$PAGE"

step "8. The code restored, and the page passes again"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to the start" || bad "$f differs"; done
walk draft "after the breaks" "$W/after.log" "${CURIA_HE[@]}"; [ "$(fails "$W/after.log")" = 0 ] && ok "Curia's draft passes again after the breaks" || bad "after the breaks: $(grep -m1 '^FAIL' "$W/after.log")"

echo
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
