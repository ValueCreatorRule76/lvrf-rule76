#!/usr/bin/env bash
#
# §44 (D1, pages and wording; LVRF_PLAN §44, approved by Brad, 17 Dec 2026, D1–D7 as recommended, with three changes).
# Local verification.
#
#   ./scripts/verify_d1.sh [out_dir]                 the full run, on a clone of lvrf_prodcopy (the 14 Nov copy)
#   COPY_DB=<db> ./scripts/verify_d1.sh [out_dir]    copy mode (Test 2): on a clone of COPY_DB (the 26 Nov copy, restored
#                                                    and migrated to 0057), the catalog's source phrase, the story's
#                                                    one-page and full prints with whole footer dates, and every story's
#                                                    payload hash unchanged
#
# The clone is migrated, made owned (ownership.sql) and hardened, and dropped on exit. The steward signs in THROUGH THE
# PAGE (a fixture credential on the clone only); the walk is scripts/lib/d1_walk.mjs, the prints scripts/lib/d1_print.mjs
# (US Letter and A4, by Page.printToPDF: nothing is recorded) and scripts/lib/d1_footer.py (footers; --faces: every print
# lists only the app's faces and Menlo, no Type 3), the AA check
# scripts/lib/aa_sweep.mjs. Fixture acts by route, on the clone only, each named "not proven through the page": the
# fixture account with its capability (for W3's claim form) and a person whose title ends in a full stop; a lever on
# Curia's outcome metric's pack entry (its pack has none) and a hypothesis on that outcome, then the next run after W6's link; the offering's second version (source, ratification, a version drafted by another of the company's
# people, its ratification); a link withdrawn twice. Expectations come from SQL, apart from the client.
#
# DELIBERATE BREAKS edit one file in place and restore it byte-identical (cmp; the EXIT trap too), each with its control:
#   SEP  a separator back on its own, out of its item           ORD  the sentences in key order
#   FJ   the joiners back in the record line's dates             FC   the record line's row width far too wide
#   W6L  W6's label removed                                       AA   Card's number back to text-gold
#   FL   a label removed from the snapshots page's "From"        SVG  one legend glyph back
#   FWD  the outcome's offerings back on the original row         WD   a bracketed column name back in a hardening message
#   ST   "(checklist stage 10)" back                              CF   one form recording without its confirmation (×6)
#   SN   the same-name title run in again                         AP   `assessments` accepted again
#   SRC  the old source phrase back                               ARW  one → typed back in Arrow (Gate A ruling, 17 Dec 2026):
#                                                                      fails the snapshots and run page prints, both sizes
#   DT   the nowrap span taken out of keepDates (Gate A ruling, 17 Dec 2026): each date forced onto its line's end
#        breaks there, on US Letter and A4, and the coverage check names every page (both modes: the story's in copy mode)

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
SOURCE_DB="${COPY_DB:-lvrf_prodcopy}"
psql -X -At -d "$SOURCE_DB" -c "SELECT 1" > /dev/null 2>&1 || { echo "REFUSING: $SOURCE_DB is missing"; exit 1; }
for x in pdftotext pdffonts pdfinfo; do command -v "$x" > /dev/null || { echo "REFUSING: $x not found (poppler)"; exit 1; }; done

VERIFY_DB=lvrf_verifyd1
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3447; VITE_PORT=5447; MAIN_PORT=5448; CDP_PORT=9547
BASE="http://127.0.0.1:${PORT}"
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_d1.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
FRAME=client/src/components/AccountFrame.tsx; MEAN=client/src/lib/erratumMeaning.ts; PTEXT=client/src/components/print/printText.ts
WALK6=client/src/components/OutsideInWalk.tsx; CARD=client/src/components/workbench/Card.tsx; SNAP=client/src/pages/SnapshotsPage.tsx
CURVE=client/src/components/snapshots/ConfidenceCurve.tsx; ARROW=client/src/components/Arrow.tsx; KEEP=client/src/components/print/KeepDates.tsx; VHYP=server/routes/valueHypotheses.ts; HARD=db/hardening.sql
CASEIN=client/src/components/valueCase/CaseInputs.tsx; POVA=client/src/components/PovAuthoring.tsx; BENCH=client/src/components/workbench/Workbench.tsx
FACTS=client/src/components/AccountFactsCard.tsx; ADDP=client/src/components/AddPerson.tsx; ACIN=server/routes/accountInputs.ts; CATA=client/src/api/catalog.ts
EDITED=("$FRAME" "$MEAN" "$PTEXT" "$WALK6" "$CARD" "$SNAP" "$CURVE" "$ARROW" "$KEEP" "$VHYP" "$HARD" "$CASEIN" "$POVA" "$BENCH" "$FACTS" "$ADDP" "$ACIN" "$CATA")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
PASS=0; FAIL=0; CHROME_PID=""
step() { echo; echo "==> $*"; }
ok()   { PASS=$((PASS + 1)); echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL  $*"; }
cleanup() {
  stop_port "$PORT"; stop_port "$VITE_PORT"; stop_port "$MAIN_PORT"
  [ -n "$CHROME_PID" ] && kill "$CHROME_PID" 2>/dev/null || true
  for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" || { cp "$W/$(basename "$f").orig" "$f"; echo "  (EXIT trap restored $f)"; }; done
  [ -d "$W/main" ] && git worktree remove --force "$W/main" > /dev/null 2>&1 || true
  git worktree prune > /dev/null 2>&1 || true
  sleep 1; [ -n "${KEEP_DB:-}" ] || dropdb --if-exists "$VERIFY_DB" 2>/dev/null || true
  rm -rf "$W/chrome"
}
. scripts/lib/finish.sh
trap finish EXIT
q() { psql -X -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -c "$1"; }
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
# A route call as a named person (the verify header, on the clone only): CODE and $W/r.json.
req() {  # METHOD PATH BODY [ACTOR]
  CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -X "$1" -H 'content-type: application/json' -H "Origin: http://localhost:$VITE_PORT" -H "x-actor-person-id: ${4:-$S}" ${3:+-d "$3"} "$BASE$2")"
}
said() { node -e "try{const b=require('$W/r.json');console.log(b.message??JSON.stringify(b))}catch{console.log(require('fs').readFileSync('$W/r.json','utf8').slice(0,300))}"; }
rj() { node -e "const b=require('$W/r.json');const v=$1;console.log(v??'')" 2>/dev/null; }
J() { node -e 'const a=process.argv.slice(1);const o={};for(let i=0;i<a.length;i+=2){let v=a[i+1];try{if(/^[\[{]/.test(v)||/^(true|false|null)$/.test(v))v=JSON.parse(v)}catch{}o[a[i]]=v}console.log(JSON.stringify(o))' "$@"; }
walk() {  # MODE TAG [ENV...] — the log in $W/<tag>.log
  local mode="$1" tag="$2"; shift 2
  env VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" CURIA="$CURIA" TAG="$tag" "$@" node scripts/lib/d1_walk.mjs "$mode" > "$W/$tag.log" 2>&1 \
    || echo "FAIL  $mode: the walk crashed: $(tail -3 "$W/$tag.log" | tr '\n' ' ')" >> "$W/$tag.log"
  cp "$W/$tag.log" "$OUT/$tag.log"
}
tally() {
  while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; esac; done < "$1"
  grep -q '^DONE' "$1" || bad "the walk did not finish: $(tail -3 "$1" | tr '\n' ' ')"
}
caught() {  # LOG REGEX LABEL [REACHED] — a break's walk must FAIL on that check, having first PASSed REACHED (it reached what it breaks)
  if [ -n "${4:-}" ] && ! grep -Eq "^PASS  .*($4)" "$1"; then bad "$3: the walk did not reach what the break changes ($4): $(grep -m2 '^FAIL' "$1" | tr '\n' ' ' | cut -c1-240)"; return; fi
  grep -Eq "^FAIL  .*($2)" "$1" && ok "$3 → caught: $(grep -m1 -E "^FAIL  .*($2)" "$1" | cut -c7-170)" || bad "$3: not caught: $(grep -m3 '^FAIL' "$1" | tr '\n' ' ' | cut -c1-300)"
}
prints() {  # TAG "name path"... — prints each on US Letter and A4 into $OUT/<tag>/
  local tag="$1"; shift; mkdir -p "$OUT/$tag"; printf '%s\n' "$@" > "$W/$tag.prints"
  env VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" PRINTS="$W/$tag.prints" OUT="$OUT/$tag" node scripts/lib/d1_print.mjs > "$W/$tag.print.log" 2>&1 || true
  cp "$W/$tag.print.log" "$OUT/$tag.print.log"
}
footer() {  # TAG — the footer check over $OUT/<tag>/*.pdf, into $W/<tag>.footer.log
  python3 -I scripts/lib/d1_footer.py "$OUT/$1"/*.pdf > "$W/$1.footer.log" 2>&1 || true
  cp "$W/$1.footer.log" "$OUT/$1.footer.log"
}
dates() {  # MODE TAG FILE — scripts/lib/d1_dates.mjs coverage|force into $OUT/<tag>/ and $W/<tag>.log
  mkdir -p "$OUT/$2"; env VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" OUT="$OUT/$2" PAGES="$3" TARGETS="$3" WIDTH=300 node scripts/lib/d1_dates.mjs "$1" > "$W/$2.log" 2>&1 || true
  cp "$W/$2.log" "$OUT/$2.log"
}
forced() {  # TAG — the forced dates read from the PDFs, into $W/<tag>.forced.log
  python3 -I scripts/lib/d1_footer.py --forced "$OUT/$1" > "$W/$1.forced.log" 2>&1 || true; cp "$W/$1.forced.log" "$OUT/$1.forced.log"
}
dtbreak() {  # TAG TARGETS_FILE PAGES_FILE NAMES… — DT: the span taken out of keepDates; each forced date must break on both
  # sizes, and the coverage check must name every page; then restored, with its control.
  local tag="$1" tf="$2" pf="$3"; shift 3
  edit "$KEEP" '    out.push(<span key={out.length} className="whitespace-nowrap" data-date="">{m[0]}</span>);' '    out.push(m[0]);'
  sleep 4; dates force "$tag" "$tf"; forced "$tag"; dates coverage "${tag}_cov" "$pf"
  for n in "$@"; do for size in letter a4; do
    grep -q "^FAIL  forced: $n.$size: .* broken" "$W/$tag.forced.log" && ok "DT: the span taken out → caught on $n.$size: $(grep "^FAIL  forced: $n.$size" "$W/$tag.forced.log" | cut -c14-140)" || bad "DT: not caught on $n.$size: $(grep "$n.$size" "$W/$tag.forced.log" | cut -c1-200)"
  done; done
  local np nf; np="$(wc -l < "$pf" | tr -d ' ')"; nf="$(grep -c '^FAIL  dates: .*kept whole' "$W/${tag}_cov.log" || true)"
  [ "$nf" = "$np" ] && ok "DT: the coverage check names every page ($nf of $np): $(grep -m1 '^FAIL  dates:' "$W/${tag}_cov.log" | cut -c14-150)…" || bad "DT: coverage caught $nf of $np pages"
  restore "$KEEP"
  dates force "${tag}_c" "$tf"; forced "${tag}_c"
  grep -q '^FAIL' "$W/${tag}_c.forced.log" "$W/${tag}_c.log" && bad "DT control: $(grep -h -m2 '^FAIL' "$W/${tag}_c.forced.log" "$W/${tag}_c.log" | tr '\n' ' ')" || ok "DT control: restored, every forced date moves whole again ($(grep -c '^PASS  forced' "$W/${tag}_c.forced.log") prints)"
}
aa() {  # TAG PATHS_FILE [WIDTHS] — the AA sweep into $W/<tag>.log
  env VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" PATHS="$2" WIDTHS="${3:-1280,390}" node scripts/lib/aa_sweep.mjs > "$W/$1.log" 2>&1 || true
  cp "$W/$1.log" "$OUT/$1.log"
}
raised() {  # LABEL SQL NEEDLE [ACTOR] — as lvrf_app, rolled back; the raw message must contain NEEDLE
  local out raw; out="$(printf "BEGIN;\nSET LOCAL ROLE lvrf_app;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\n%s;\nROLLBACK;\n" "${4:-$S}" "$2" | psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" 2>&1 || true)"
  raw="$(printf '%s' "$out" | grep -m1 -o 'ERROR:  .*' | sed 's/^ERROR:  //')"
  printf '%s' "$raw" | has -F -- "$3" && ok "$1: \"$raw\"" || bad "$1: raised \"$raw\", wanted \"$3\""
}

step "1. Typecheck; plain words"
(cd client && npx tsc -b) > "$W/tsc.log" 2>&1 && ok "client tsc -b" || bad "client tsc: $(head -5 "$W/tsc.log")"
npx tsc --noEmit -p tsconfig.json > "$W/tsc_s.log" 2>&1 && ok "server tsc" || bad "server tsc: $(head -5 "$W/tsc_s.log")"
node scripts/check_plain_words.mjs > "$W/plain.log" 2>&1 && ok "plain words: $(tail -1 "$W/plain.log")" || bad "plain words: $(grep -m3 HIT "$W/plain.log")"

step "2. Clone $SOURCE_DB, migrate, own, harden; the steward's session; servers"
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" "$SOURCE_DB" && migrate_clone "$VERIFY_DB" > "$W/migrate.log" 2>&1 \
  && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/ownership.sql > /dev/null 2>&1 \
  && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/hardening1.log" 2>&1 && ok "cloned $SOURCE_DB, migrated, owned, hardened" || { bad "clone: $(tail -3 "$W/migrate.log" "$W/hardening1.log")"; exit 1; }
S="$(q "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id LIMIT 1")"; S_EMAIL="$(q "SELECT email FROM persons WHERE id = '$S'")"
TEN="$(q "SELECT tenant_id FROM persons WHERE id = '$S'")"; TS="$(date +%s)"
PW="verification-password-$TS"
HASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
q "UPDATE person_credentials SET revoked_at = now() WHERE person_id = '$S' AND revoked_at IS NULL" > /dev/null
q "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$S', '$HASH', 'verify')" > /dev/null
start_server && ok "the server" || { bad "server: $(tail -5 "$W/server.log")"; exit 1; }
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 80); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
ok "API $PORT, vite $VITE_PORT, Chrome $CDP_PORT"
CURIA="$(q "SELECT id FROM institutions WHERE name = 'Curia' AND deleted_at IS NULL AND superseded_by_id IS NULL")"
FA="$(q "SELECT id FROM offerings WHERE tenant_id = '$TEN' AND offering_key = 'skillsoft_compliance_suite' AND superseded_by_id IS NULL")"

if [ -n "${COPY_DB:-}" ]; then
  step "3. Copy mode: the catalog's source phrase; the story's prints; every story's payload hash"
  [ "${FA:0:8}" = "fa6534f9" ] && ok "skillsoft_compliance_suite is fa6534f9 on this copy" || bad "skillsoft_compliance_suite is ${FA:0:8} here, not fa6534f9"
  walk source source; tally "$W/source.log"
  HASH0="$(q "SELECT string_agg(id || ':' || payload_hash, ',' ORDER BY id) FROM story_records")"
  STORIES=(); while IFS= read -r id; do [ -n "$id" ] && STORIES+=("story_${id:0:8}_full /stories/$id" "story_${id:0:8}_one /stories/$id?form=onepage"); done < <(q "SELECT id FROM story_records WHERE withdrawn_at IS NULL ORDER BY id")
  [ "${#STORIES[@]}" -gt 0 ] && ok "$(( ${#STORIES[@]} / 2 )) current stor$([ "${#STORIES[@]}" = 2 ] && echo y || echo ies): each printed full and on one page" || bad "no current story on $COPY_DB"
  prints story "${STORIES[@]}"; tally "$W/story.print.log"
  footer story; tally "$W/story.footer.log"
  python3 -I scripts/lib/d1_footer.py --faces client/public/fonts/barlow/Barlow-Regular.ttf "$OUT/story"/*.pdf > "$W/story.faces.log" 2>&1 || true; cp "$W/story.faces.log" "$OUT/story.faces.log"; tally "$W/story.faces.log"
  # Dates (Gate A ruling, Brad 17 Dec 2026): the story's printed dates kept whole; the closing paragraph's date, where the
  # break was found, forced onto its line's end in both forms, with its break DT.
  printf '%s\n' "${STORIES[@]}" > "$W/sdates.pages"; dates coverage sdcov "$W/sdates.pages"; tally "$W/sdcov.log"
  : > "$W/sdates.targets"; while read -r nm pth; do printf '%s_close %s [data-testid=close-disclaimer]\n' "$nm" "$pth" >> "$W/sdates.targets"; done < "$W/sdates.pages"
  dates force sdforce "$W/sdates.targets"; tally "$W/sdforce.log"; forced sdforce; tally "$W/sdforce.forced.log"
  dtbreak sdt "$W/sdates.targets" "$W/sdates.pages" $(cut -d' ' -f1 "$W/sdates.targets")
  HASH1="$(q "SELECT string_agg(id || ':' || payload_hash, ',' ORDER BY id) FROM story_records")"
  [ "$HASH0" = "$HASH1" ] && ok "every story's payload hash unchanged ($(q "SELECT count(*) FROM story_records") stories)" || bad "a story's hash changed"
  for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
  echo; echo "==> ${PASS} passed, ${FAIL} failed"; REACHED_TALLY=1; [ "$FAIL" = "0" ]; exit $?
fi

step "3. Item 9: each changed hardening message, in its function and raised on the clone (as lvrf_app, rolled back)"
X="$(q "INSERT INTO persons (tenant_id, full_name, email) VALUES ('$TEN', 'Staff X (§44 fixture, invented)', 'x.$TS@k44.example') RETURNING id" | head -1)"
[ -n "$X" ] && ok "X: current staff of your company, not the steward (a fixture on the clone)" || bad "no X"
SRC_OK=1
while IFS='|' read -r fn new old; do
  body="$(q "SELECT prosrc FROM pg_proc WHERE proname = '$fn'")"
  if printf '%s' "$body" | has -F -- "$new" && ! printf '%s' "$body" | has -F -- "$old"; then :; else SRC_OK=0; bad "$fn: its message is not the new text (\"$new\")"; fi
done <<'LIST'
lvrf_access_grant_steward_only|may grant access.'|(granted_by % is not the steward)
lvrf_access_grant_steward_only|may revoke access.'|(revoked_by % is not the steward)
lvrf_value_lever_steward_only|may propose a lever.'|(proposed_by % is not the steward)
lvrf_value_lever_steward_only|may withdraw a lever.'|(retired_by % is not the steward)
lvrf_lever_offering_steward_only|may link a solution to a lever.'|(linked_by % is not the steward)
lvrf_lever_offering_steward_only|may withdraw a link.'|(retired_by % is not the steward)
lvrf_reference_marker_steward_only|may mark a reference example.'|(marked_by % is not the steward)
lvrf_outcome_withdrawal_guard|a measurement or a commitment, in their own name.|as themself
lvrf_policy_value_guard|sets a policy value, in their own name.|as themself
lvrf_lens_policy_guard|ratifies a lens policy, in their own name.|as themself
lvrf_monetization_rate_guard|member of your company''s staff, in their own name.|as themself
lvrf_roadmap_milestone_guard|member of your company''s staff, in their own name.|as themself
lvrf_record_document_guard|member of your company''s staff, in their own name.|as themself
lvrf_research_clearance_guard|not a current account or industry of your company.|not a current one of your company
LIST
[ "$SRC_OK" = "1" ] && ok "the 14 messages read their new text in their functions' source, and none its old"
ENTRY="$(q "SELECT id FROM industry_measures WHERE tenant_id = '$TEN' AND deleted_at IS NULL LIMIT 1")"
LEVER="$(q "SELECT id FROM value_levers WHERE tenant_id = '$TEN' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY created_at LIMIT 1")"
LINK="$(q "SELECT id FROM lever_offerings WHERE tenant_id = '$TEN' AND retired_at IS NULL ORDER BY linked_at LIMIT 1")"
ENG="$(q "SELECT id FROM engagements WHERE institution_id = '$CURIA' AND deleted_at IS NULL AND superseded_by_id IS NULL ORDER BY created_at LIMIT 1")"
RUN1="$(q "SELECT id FROM value_runs WHERE engagement_id = '$ENG' AND locked_at IS NOT NULL ORDER BY run_number LIMIT 1")"
OUT1="$(q "SELECT payload->>'valueOutcomeId' FROM value_runs WHERE id = '$RUN1'")"
raised "a lever proposed by X" "INSERT INTO value_levers (tenant_id, industry_measure_id, name, mechanism, leading_indicator, citation, proposed_by_person_id) VALUES ('$TEN', '$ENTRY', 'y', 'A mechanism long enough.', 'x', 'Verification citation.', '$X')" "LVRF: value_levers: only the steward may propose a lever." "$X"
raised "a lever withdrawn by X" "UPDATE value_levers SET deleted_at = now(), status = 'retired', retired_by_person_id = '$X', retirement_reason = 'Verification: by X directly.' WHERE id = '$LEVER'" "LVRF: value_levers: only the steward may withdraw a lever." "$X"
raised "a solution linked by X" "INSERT INTO lever_offerings (tenant_id, value_lever_id, offering_id, basis, linked_by_person_id) SELECT '$TEN', '$LEVER', id, 'A basis long enough.', '$X' FROM offerings WHERE tenant_id = '$TEN' AND offering_key = 'skillsoft_percipio_platform'" "LVRF: lever_offerings: only the steward may link a solution to a lever." "$X"
raised "a link withdrawn by X" "UPDATE lever_offerings SET retired_at = now(), retired_by_person_id = '$X', retirement_reason = 'Verification: by X directly.' WHERE id = '$LINK'" "LVRF: lever_offerings: only the steward may withdraw a link." "$X"
raised "a reference example marked by X" "INSERT INTO reference_example_markers (tenant_id, institution_id, kind, source_citation, note, marked_by_person_id) VALUES ('$TEN', '$CURIA', 'demonstration', 'A citation long enough.', 'A note long enough.', '$X')" "LVRF: reference_example_markers: only the steward may mark a reference example." "$X"
raised "a measurement withdrawn by X" "INSERT INTO outcome_withdrawals (tenant_id, value_outcome_id, kind, withdrawn_values, reason, withdrawn_by_person_id) VALUES ('$TEN', '$OUT1', 'measurement', '{\"actual_value\":\"1.1\"}', 'Verification: by X.', '$X')" "only the steward withdraws a measurement or a commitment, in their own name." "$X"
raised "a policy value set by X" "INSERT INTO policy_values (tenant_id, key, value, reason, set_by_person_id) VALUES ('$TEN', 'cost_of_delay_months', 7, 'Verification: X.', '$X')" "only the steward sets a policy value, in their own name." "$X"
raised "a lens ratified by X" "INSERT INTO lens_policies (tenant_id, persona, min_confidence_score, admitted_bases, suppresses, refusal_text, reason, ratified_by_person_id) VALUES ('$TEN', 'cfo', 50, '{published}', '{}', 'Verification refusal text, long enough.', 'Verification: X.', '$X')" "only the steward ratifies a lens policy, in their own name." "$X"
raised "a milestone planned for X by the steward" "INSERT INTO roadmap_milestones (tenant_id, engagement_id, title, due_on, owner_stated, planned_by_person_id) VALUES ('$TEN', '$ENG', 'Verification milestone', '2027-01-01', 'Verification owner', '$X')" "a milestone is planned by a current, real member of your company's staff, in their own name."
raised "a print request recorded for X by the steward" "INSERT INTO record_documents (tenant_id, engagement_id, value_outcome_id, disclosure, content_hash, payload, rendered_by_person_id, value_run_id, kind) SELECT '$TEN', r.engagement_id, (r.payload->>'valueOutcomeId')::uuid, 'internal', r.payload_hash, '{}'::jsonb, '$X', r.id, 'print_request' FROM value_runs r WHERE r.id = '$RUN1'" "a print request is recorded by a current member of your company's staff, in their own name."
raised "a clearance for an account not of your company" "INSERT INTO research_clearances (tenant_id, kind, institution_id, model, retention_class, disclosure_text, disclosure_sha256, reason, person_id) VALUES ('$TEN', 'account', gen_random_uuid(), 'claude', 'standard', 'Verification disclosure.', repeat('0', 64), 'Verification: an unknown account.', '$S')" "the account or industry is not a current account or industry of your company."
echo "  (access_grants' two messages and monetization_rates' are read in their functions' source above, not raised: access_grants is written by scripts only, and a rate needs a metric with evidence about its account)"
# WD: a bracketed column name back; hardening re-run on the clone; the check catches it; restored and re-run.
edit "$HARD" "only the steward may propose a lever.'" "only the steward may propose a lever (proposed_by % is not the steward).', NEW.proposed_by_person_id"
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > /dev/null 2>&1
out="$(printf "BEGIN;\nSET LOCAL ROLE lvrf_app;\nSELECT set_config('lvrf.actor_person_id', '%s', true);\nINSERT INTO value_levers (tenant_id, industry_measure_id, name, mechanism, leading_indicator, citation, proposed_by_person_id) VALUES ('%s', '%s', 'y', 'A mechanism long enough.', 'x', 'Verification citation.', '%s');\nROLLBACK;\n" "$X" "$TEN" "$ENTRY" "$X" | psql -X -q -d "$VERIFY_DB" 2>&1 || true)"
printf '%s' "$out" | has -F "only the steward may propose a lever." && bad "WD: the bracketed name back, not caught: $out" || ok "WD: a bracketed column name back → caught: \"$(printf '%s' "$out" | grep -m1 -o 'ERROR:  .*' | cut -c9-150)\""
restore "$HARD"
psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > "$W/hardening2.log" 2>&1 && ok "  ...hardening re-run with the file restored" || bad "  ...hardening re-run: $(tail -3 "$W/hardening2.log")"
raised "  ...control: a lever proposed by X" "INSERT INTO value_levers (tenant_id, industry_measure_id, name, mechanism, leading_indicator, citation, proposed_by_person_id) VALUES ('$TEN', '$ENTRY', 'y', 'A mechanism long enough.', 'x', 'Verification citation.', '$X')" "LVRF: value_levers: only the steward may propose a lever." "$X"
# ST: "(checklist stage 10)" back is refused by check_plain_words.
edit "$CASEIN" "Check the printed PDF against the record first." "Check the printed PDF against the record first (checklist stage 10)."
node scripts/check_plain_words.mjs > "$W/st.log" 2>&1 && bad "ST: not caught" || { grep -q 'stage 1' "$W/st.log" && ok "ST: \"(checklist stage 10)\" back → caught: $(grep -m1 HIT "$W/st.log" | cut -c1-140)" || bad "ST: caught for another reason: $(grep -m1 HIT "$W/st.log")"; }
restore "$CASEIN"
node scripts/check_plain_words.mjs > /dev/null 2>&1 && ok "  ...control: plain words clean again" || bad "  ...control: plain words"

step "4. Item 1: the frame band at 390, 768 and 1024 px"
walk frame frame; tally "$W/frame.log"
edit "$FRAME" "      <Sep />
      </span>
      <span data-testid=\"frame-meta-item\">" "      </span>
      <Sep />
      <span data-testid=\"frame-meta-item\">"
sleep 4; walk frame frame_sep; caught "$W/frame_sep.log" "every \"·\" is the last child of its item" "SEP: a separator back on its own" "the band has its separators"
restore "$FRAME"; walk frame frame_c; grep -q '^FAIL' "$W/frame_c.log" && bad "SEP control: $(grep -m2 '^FAIL' "$W/frame_c.log")" || ok "SEP control: the band passes again"

step "5. Item 2: the erratum sentences in the line's order"
RUN13="$(q "SELECT r.id FROM value_runs r JOIN engagements e ON e.id = r.engagement_id WHERE e.institution_id = '$CURIA' AND r.run_number = 13")"
KINDS="$(q "SELECT json_agg(k ORDER BY f, k) FROM (SELECT x.kind::text AS k, min(x.recorded_at) AS f FROM run_errata x WHERE x.value_run_id = '$RUN13' AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id) GROUP BY x.kind) t")"
ORDER="$(node -e "const src=require('fs').readFileSync('$MEAN','utf8');const m={};for(const x of src.matchAll(/^\s*(\w+): (['\"])(.*)\2,$/gm))m[x[1]]=x[3].replace(/\\\\'/g,\"'\");const k=JSON.parse(process.argv[1]);console.log(JSON.stringify(k.filter(x=>m[x]).map(x=>m[x])))" "$KINDS")"
KEYORD="$(node -e "const k=JSON.parse(process.argv[1]);const key=['non_customer_credit','unsourced_figure','misstated_finding','link_correction'];console.log(JSON.stringify([...k].sort((a,b)=>key.indexOf(a)-key.indexOf(b))))" "$KINDS")"
[ "$KINDS" != "$KEYORD" ] && ok "run 13 (${RUN13:0:8}) on this copy: its errata first recorded $KINDS, not key order $KEYORD (the copy's own record, not a fixture: run 13 is the proof, Brad's ruling, 18 Dec 2026)" || bad "run 13's errata are in key order: $KINDS"
walk order order RUN13="$RUN13" ORDER="$ORDER"; tally "$W/order.log"
edit "$MEAN" "return [...new Set(kinds)].filter((k) => k in ERRATUM_MEANING).map((k) => ERRATUM_MEANING[k]);" "return Object.keys(ERRATUM_MEANING).filter((k) => kinds.includes(k)).map((k) => ERRATUM_MEANING[k]);"
sleep 4; walk order order_ord RUN13="$RUN13" ORDER="$ORDER"; caught "$W/order_ord.log" "in the order its errata were first recorded" "ORD: the sentences in key order" "row shows its [0-9]+ sentences"
restore "$MEAN"; walk order order_c RUN13="$RUN13" ORDER="$ORDER"; grep -q '^FAIL' "$W/order_c.log" && bad "ORD control: $(grep -m2 '^FAIL' "$W/order_c.log")" || ok "ORD control: the line's order again"

step "6. Item 4: W6 after the lock: the form, labelled; a link through the page; the seal unchanged; the next run seals it"
HASH_R1="$(q "SELECT payload_hash FROM value_runs WHERE id = '$RUN1'")"
N_LINKS="$(q "SELECT count(*) FROM value_outcome_evidence WHERE value_outcome_id = '$OUT1'")"
walk w6 w6_d1; tally "$W/w6_d1.log"
LINKED="$(q "SELECT count(*) FROM value_outcome_evidence l JOIN evidence e ON e.id = l.evidence_id WHERE l.value_outcome_id = '$OUT1' AND e.summary LIKE 'W6 after the lock (w6_d1)%'")"
[ "$LINKED" = "1" ] && [ "$(q "SELECT count(*) FROM value_outcome_evidence WHERE value_outcome_id = '$OUT1'")" = "$((N_LINKS + 1))" ] && ok "the link added through the page lands on the outcome (${OUT1:0:8}): one row, $N_LINKS links before" || bad "the link: $LINKED rows"
[ "$(q "SELECT payload_hash FROM value_runs WHERE id = '$RUN1'")" = "$HASH_R1" ] && ok "the locked run's (${RUN1:0:8}) payload hash is unchanged: ${HASH_R1:0:16}…" || bad "run 1's hash changed"
ENTRY1="$(q "SELECT bm.industry_measure_id FROM value_outcomes vo JOIN business_metrics bm ON bm.id = vo.business_metric_id WHERE vo.id = '$OUT1'")"
req POST "/api/industry-measures/$ENTRY1/levers" "$(J name 'D1 verification lever (§44 fixture)' mechanism 'Verification: a lever on the pack entry of the outcome metric, so a hypothesis can be stated.' leading_indicator 'Verification indicator' citation 'Verification: a fixture on the clone, no source.')"
LEVER1="$(rj 'b.id ?? b.value_lever_id')"
[ "$CODE" = "201" ] && [ -n "$LEVER1" ] && ok "a lever on the outcome metric's pack entry (by route, a fixture: not proven through the page): ${LEVER1:0:8}" || bad "lever fixture: $CODE $(said)"
req POST "/api/institutions/$CURIA/hypotheses" "$(J value_outcome_id "$OUT1" value_lever_id "$LEVER1" statement 'Verification: a hypothesis so the next run has one to seal (§44 item 4, a fixture).' falsifier_reference baseline falsifier_due 2027-09-30 falsifier_conditions 'on the same denominator, among the covered population')"
[ "$CODE" = "201" ] && ok "a hypothesis on the outcome, so a run can be produced (by route, a fixture: not proven through the page)" || bad "hypothesis fixture: $CODE $(said)"
req POST "/api/engagements/$ENG/produce-run" "$(J note 'Verification: the next run, after a link added on W6 after the lock (§44 item 4).' source_fixture verify_d1)"
NEXT="$(rj 'b.value_run_id ?? b.id ?? b.run?.id')"
[ "$CODE" = "201" ] || [ "$CODE" = "200" ] && ok "the next run produced (by route, a fixture: not proven through the page): ${NEXT:0:8}" || bad "produce: $CODE $(said)"
[ "$(q "SELECT count(*) FROM value_runs r, jsonb_array_elements(r.payload->'evidence') e WHERE r.id = '$NEXT' AND e->>'summary' LIKE 'W6 after the lock (w6_d1)%'")" = "1" ] && ok "  ...and it seals the link" || bad "  ...the next run does not seal the link"
edit "$WALK6" "data-testid=\"w6-after-lock\">Counts from the next run; the locked run's seal is unchanged.</p>" "data-testid=\"w6-after-lock\"></p>"
sleep 4; walk w6 w6_l; caught "$W/w6_l.log" "W6 is labelled" "W6L: the form without its label" "W6 is shown"
restore "$WALK6"

step "7. Item 10: the six forms confirm every field in full, with its count and short id; Back writes nothing"
req POST /api/account-inputs "$(J institution "$(J name "D1 Fixture Mill (§44 fixture, invented) $TS" industry_slug "$(q "SELECT d.slug FROM industries d JOIN institutions i ON i.industry_id = d.id WHERE i.id = '$CURIA'")" classification_note 'Verification: classified for §44.')" persons "[$(J full_name 'K44 Robin Example (invented)' title 'Asserting from published material.')]")"
FX_INST="$(rj b.institution_id)"
[ "$CODE" = "201" ] && ok "the fixture account (by route, not proven through the page): ${FX_INST:0:8}, with a person whose title ends in a full stop" || bad "fixture account: $CODE $(said)"
req POST "/api/institutions/$FX_INST/offerings" "$(J offering_key skillsoft_percipio_platform capability_name 'K44 capability' owner_person_id "$(rj 'b.person_ids?.[0]')" is_primary false basis 'Verification: a capability for the W3 form.')"
FX_CAP="$(q "SELECT id FROM capabilities WHERE institution_id = '$FX_INST' AND name = 'K44 capability'")"
[ -n "$FX_CAP" ] && ok "  ...its capability, by attaching an offering (by route): ${FX_CAP:0:8}" || bad "  ...no capability: $(said)"
SCOTTS="$(q "SELECT id FROM institutions WHERE name = 'Scotts Miracle-Gro' AND deleted_at IS NULL")"
CITE_EV="$(q "SELECT e.id FROM evidence e JOIN value_outcome_evidence l ON l.evidence_id = e.id JOIN value_outcomes o ON o.id = l.value_outcome_id WHERE o.institution_id = '$SCOTTS' AND e.ai_sourced AND NOT e.citation_resolved AND e.superseded_by_id IS NULL AND l.withdrawn_at IS NULL LIMIT 1")"
CITE_SUMMARY="$(q "SELECT left(summary, 40) FROM evidence WHERE id = '$CITE_EV'")"
ERR_RUN="$(q "SELECT r.id FROM value_runs r WHERE r.locked_at IS NOT NULL AND EXISTS (SELECT 1 FROM value_outcome_evidence l WHERE l.value_outcome_id = (r.payload->>'valueOutcomeId')::uuid AND l.corrects_supports IS NOT NULL AND l.withdrawn_at IS NULL) ORDER BY r.locked_at LIMIT 1")"
WRITES="SELECT (SELECT count(*) FROM capability_industry_measures) || '/' || (SELECT count(*) FROM evidence WHERE citation_resolved) || '/' || (SELECT count(*) FROM value_hypotheses) || '/' || (SELECT count(*) FROM executive_summaries) || '/' || (SELECT count(*) FROM run_errata) || '/' || (SELECT count(*) FROM institution_facts)"
W0="$(q "$WRITES")"
for f in claim citation hypothesis summary erratum fact; do
  case "$f" in claim) SID="$FX_CAP" ;; citation) SID="$CITE_EV" ;; erratum) SID="$ERR_RUN" ;; *) SID="$CURIA" ;; esac
  walk "confirm-$f" "cf_$f" FX_INST="$FX_INST" FX_CAP="$FX_CAP" SCOTTS="$SCOTTS" CITE_SUMMARY="$CITE_SUMMARY" ERR_RUN="$ERR_RUN" SID="$SID"; tally "$W/cf_$f.log"
done
[ "$(q "$WRITES")" = "$W0" ] && ok "nothing written by the six confirmations and their Backs (claims/openings/hypotheses/summaries/errata/facts: $W0)" || bad "a row was written: $W0 -> $(q "$WRITES")"
# CF: each form's confirm removed, one at a time; the walk must fail on its confirmation.
cf_break() {  # FORM FILE OLD NEW
  edit "$2" "$3" "$4"
  case "$1" in claim) SID="$FX_CAP" ;; citation) SID="$CITE_EV" ;; erratum) SID="$ERR_RUN" ;; *) SID="$CURIA" ;; esac
  walk "confirm-$1" "cf_${1}_b" FX_INST="$FX_INST" FX_CAP="$FX_CAP" SCOTTS="$SCOTTS" CITE_SUMMARY="$CITE_SUMMARY" ERR_RUN="$ERR_RUN" SID="$SID"
  caught "$W/cf_${1}_b.log" "a confirmation with every field" "CF-$1: the form recording without its confirmation" "every field typed"
  restore "$2"
}
cf_break claim "$WALK6" "      confirm={<ConfirmFields lead={<>Record the claim of capability" "      data-x={<ConfirmFields lead={<>Record the claim of capability"
cf_break citation "$WALK6" "        confirm={<ConfirmFields lead={<>Record that you opened the citation" "        data-x={<ConfirmFields lead={<>Record that you opened the citation"
cf_break hypothesis "$POVA" "        confirm={<ConfirmFields lead={<>State a hypothesis on outcome" "        data-x={<ConfirmFields lead={<>State a hypothesis on outcome"
cf_break summary "$POVA" "        confirm={<ConfirmFields lead={<>Record a summary for account" "        data-x={<ConfirmFields lead={<>Record a summary for account"
cf_break erratum "$BENCH" "        confirm={<ConfirmFields lead={<>Record an erratum beside run" "        data-x={<ConfirmFields lead={<>Record an erratum beside run"
cf_break fact "$FACTS" "      confirm={<ConfirmFields
        lead={correcting" "      data-x={<ConfirmFields
        lead={correcting"
echo "  (each break's one press recorded its row, on the clone: the break is that the form records without confirming)"

step "8. Items 3 and 6: the prints on US Letter and A4 — footer dates whole, no line clipped; the legend's faces"
SNAP_ENG="$(q "SELECT engagement_id FROM value_runs WHERE id = '$RUN13'")"
DOCS=("case1 /runs/$RUN1/case" "run13 /runs/$RUN13" "pov /accounts/$CURIA/pov" "snapshots /engagements/$SNAP_ENG/snapshots")
prints prints "${DOCS[@]}"; tally "$W/prints.print.log"
[ "$(ls "$OUT/prints"/*.pdf 2>/dev/null | wc -l | tr -d ' ')" = "8" ] && ok "8 PDFs: 4 documents, each on US Letter and A4" || bad "PDFs: $(ls "$OUT/prints" | tr '\n' ' ')"
footer prints; tally "$W/prints.footer.log"
# Faces (Test 10 as amended by Brad's Gate A ruling, 17 Dec 2026): every print, on both sizes, lists only the app's faces
# (and Menlo, where code is printed); any other face, or any Type 3 font, fails, named with its pages and characters.
BARLOW=client/public/fonts/barlow/Barlow-Regular.ttf
facecheck() { python3 -I scripts/lib/d1_footer.py --faces "$BARLOW" "$OUT/$1"/*.pdf > "$W/$1.faces.log" 2>&1 || true; cp "$W/$1.faces.log" "$OUT/$1.faces.log"; }
faces() { pdffonts "$1" | tail -n +3 | awk '{print $1}' | sed 's/^[A-Z]\{6\}+//' | sort -u | tr '\n' ' '; }
facecheck prints; tally "$W/prints.faces.log"
# The arrow (the same ruling): → is drawn, and the text layer reads "to" in its place, in order, so the line searches whole.
arrowtext() {  # TAG — no U+2192 in any print's text; the snapshots and run page lines read whole with "to"
  local f t n; for f in "$OUT/$1"/*.pdf; do n="$(basename "$f")"; pdftotext "$f" "$W/$1.$n.txt"
    grep -q '→' "$W/$1.$n.txt" && echo "FAIL  arrow: $n: → is typed in the text ($(grep -o '→' "$W/$1.$n.txt" | wc -l | tr -d ' ')×)" || echo "PASS  arrow: $n: no → in the text"
    case "$n" in
      snapshots.*) t="$(grep -oE 'Run [0-9]+ to run [0-9]+: [0-9]+ to [0-9]+ / 100' "$W/$1.$n.txt" | head -1 || true)"
        [ -n "$t" ] && echo "PASS  arrow: $n: reads \"$t\" whole ($(grep -cE 'Run [0-9]+ to run [0-9]+: [0-9]+ to [0-9]+ / 100' "$W/$1.$n.txt") line(s))" || echo "FAIL  arrow: $n: no \"Run N to run M: a to b / 100\" in the text: $(grep -m2 -E 'Run [0-9]+' "$W/$1.$n.txt" | tr '\n' ' ')" ;;
      # The compare badge is set in capitals (Badge's uppercase), so the run page's lines match without case.
      run13.*) for re in 'run [0-9]+ to run [0-9]+' '[0-9]+ / 100 to [0-9]+ / 100' '[0-9]+% to [0-9]+%'; do t="$(grep -oiE "$re" "$W/$1.$n.txt" | head -1 || true)"
          [ -n "$t" ] && echo "PASS  arrow: $n: reads \"$t\" whole" || echo "FAIL  arrow: $n: nothing matching \"$re\" in the text"; done ;;
    esac; done > "$W/$1.arrow.log"; echo DONE >> "$W/$1.arrow.log"; cp "$W/$1.arrow.log" "$OUT/$1.arrow.log"
}
arrowtext prints; tally "$W/prints.arrow.log"
LEGEND_GLYPHS='●|○|◆|┆|◇'
pdftotext "$OUT/prints/snapshots.letter.pdf" "$W/snap.txt"; grep -qE "$LEGEND_GLYPHS" "$W/snap.txt" && bad "the legend's glyphs are in the snapshots print's text" || ok "the legend's markers are drawn, not typed: none of ● ○ ◆ ┆ in the print's text"
# ARW: one → typed back in, in place of the arrow's word: both the snapshots and the run page's prints fail, on both sizes.
edit "$ARROW" '<span className="text-transparent" data-arrow-word="">to</span>' '<span data-arrow-word="">→</span>'
sleep 4; prints arw "run13 /runs/$RUN13" "snapshots /engagements/$SNAP_ENG/snapshots"; facecheck arw; arrowtext arw
for n in run13.letter run13.a4 snapshots.letter snapshots.a4; do
  grep -q "^FAIL  faces: $n.pdf: .*Type 3" "$W/arw.faces.log" && grep -q "^FAIL  arrow: $n.pdf: → is typed" "$W/arw.arrow.log" \
    && ok "ARW: → typed back → caught on $n.pdf: $(grep "^FAIL  faces: $n.pdf" "$W/arw.faces.log" | cut -c7-230)" || bad "ARW: not caught on $n.pdf: $(grep "$n.pdf" "$W/arw.faces.log" "$W/arw.arrow.log" | tr '\n' ' ' | cut -c1-300)"
done
restore "$ARROW"
prints arw_c "run13 /runs/$RUN13" "snapshots /engagements/$SNAP_ENG/snapshots"; facecheck arw_c; arrowtext arw_c
grep -q '^FAIL' "$W/arw_c.faces.log" "$W/arw_c.arrow.log" && bad "ARW control: $(grep -h -m3 '^FAIL' "$W/arw_c.faces.log" "$W/arw_c.arrow.log" | tr '\n' ' ')" || ok "ARW control: restored, the run page and snapshots prints pass faces and arrow on both sizes again"
# FJ: the joiners back in the record line's dates.
edit "$PTEXT" "    rows.push(row);
  }
  return rows;" "    rows.push(row.replace(/(\\d{4})-(\\d{2})-(\\d{2})/g, '\$1-⁠\$2-⁠\$3'));
  }
  return rows;"
sleep 4; prints fj "case1 /runs/$RUN1/case"; footer fj
grep -q "^FAIL  footer: case1.a4.pdf" "$W/fj.footer.log" && grep -q "^FAIL  footer: case1.letter.pdf" "$W/fj.footer.log" && grep -q "a joiner character is left" "$W/fj.footer.log" \
  && ok "FJ: the joiners back in the dates → caught on both sizes: $(grep -m1 "not whole" "$W/fj.footer.log" | sed 's/^ *//' | cut -c1-110)…" || bad "FJ: not caught on both: $(grep '^[PF]' "$W/fj.footer.log" | tr '\n' ' ')"
restore "$PTEXT"
# FC: the record line's row width far too wide: a footer line runs off the page, on either size.
edit "$PTEXT" "export const ROW_PT = { body: 410, cover: 370 };" "export const ROW_PT = { body: 2000, cover: 2000 };"
sleep 4; prints fc "case1 /runs/$RUN1/case"; footer fc
grep -q "^FAIL  footer: case1.a4.pdf" "$W/fc.footer.log" && grep -q "^FAIL  footer: case1.letter.pdf" "$W/fc.footer.log" && ok "FC: the row width too wide → caught on both sizes: $(grep -m1 'outside the page' "$W/fc.footer.log" | sed 's/^ *//' | cut -c1-120)" || bad "FC: not caught on both: $(grep '^[PF]' "$W/fc.footer.log" | tr '\n' ' ')"
restore "$PTEXT"
prints fc_c "case1 /runs/$RUN1/case"; footer fc_c; grep -q '^FAIL' "$W/fc_c.footer.log" && bad "FJ/FC control: $(grep -m2 '^FAIL' "$W/fc_c.footer.log")" || ok "FJ/FC control: the value case's footer whole on both sizes again"
# SVG: one legend glyph back: the print embeds a fallback face.
edit "$CURVE" "<span><Mark kind=\"exercise\" />system exercise</span>" "<span>○ system exercise</span>"
sleep 4; prints svg "snapshots /engagements/$SNAP_ENG/snapshots"
pdftotext "$OUT/svg/snapshots.letter.pdf" "$W/svg.txt"; facecheck svg; grep -qE "$LEGEND_GLYPHS" "$W/svg.txt" && grep -q "^FAIL  faces: snapshots.letter.pdf" "$W/svg.faces.log" && ok "SVG: one glyph back → caught: ○ is in the print's text again, and $(grep "^FAIL  faces: snapshots.letter.pdf" "$W/svg.faces.log" | cut -c7-200)" || bad "SVG: not caught: $(grep -h '^[PF]' "$W/svg.faces.log" | tr '\n' ' ' | cut -c1-200)"
restore "$CURVE"

step "8b. Dates kept whole in printed body text (Gate A ruling, Brad 17 Dec 2026)"
# Coverage: every date in each print family's visible print text sits in a nowrap span. Then one date per family forced
# onto its line's end (fixed width, padded), printed on US Letter and A4: each must move whole past the line end.
printf '%s\n' "${DOCS[@]}" > "$W/dates.pages"
dates coverage dcov "$W/dates.pages"; tally "$W/dcov.log"
cat > "$W/dates.targets" <<T
case_meta /runs/$RUN1/case [data-testid=cover-meta]
pov_locked /accounts/$CURIA/pov [data-testid=locked-run]
run_errata /runs/$RUN13 [data-testid=print-errata-in-full]
snap_locked /engagements/$SNAP_ENG/snapshots [data-testid=snapshot-run]
T
dates force dforce "$W/dates.targets"; tally "$W/dforce.log"; forced dforce; tally "$W/dforce.forced.log"
dtbreak dt "$W/dates.targets" "$W/dates.pages" case_meta pov_locked run_errata snap_locked

step "9. Item 5: AA contrast, labels and focus on every route at 1280 and 390"
{
  echo /; echo /book; echo /runs; echo /packs; echo /policies; echo /catalog
  q "SELECT '/accounts/' || id FROM institutions WHERE tenant_id = '$TEN' AND deleted_at IS NULL AND id <> '$FX_INST'"
  q "SELECT '/accounts/' || id || '/pov' FROM institutions WHERE tenant_id = '$TEN' AND deleted_at IS NULL AND id <> '$FX_INST'"
  q "SELECT '/accounts/' || id || '/story' FROM institutions WHERE tenant_id = '$TEN' AND deleted_at IS NULL AND id <> '$FX_INST'"
  q "SELECT '/stories/' || id FROM story_records WHERE tenant_id = '$TEN'"
  q "SELECT '/packs/' || slug FROM industries"
  q "SELECT '/engagements/' || e.id || '/snapshots' FROM engagements e JOIN institutions i ON i.id = e.institution_id WHERE i.tenant_id = '$TEN' AND i.id <> '$FX_INST'"
  q "SELECT '/runs/' || r.id FROM value_runs r WHERE lvrf_system_exercise_mark('value_runs', r.id) IS NULL"
  q "SELECT '/runs/' || r.id || '/case' FROM value_runs r WHERE lvrf_system_exercise_mark('value_runs', r.id) IS NULL AND r.locked_at IS NOT NULL"
  q "SELECT '/lineage/value_outcomes/' || id FROM value_outcomes WHERE deleted_at IS NULL"
} | grep -v '^$' > "$W/paths.txt"
cp "$W/paths.txt" "$OUT/aa_paths.txt"
NP="$(wc -l < "$W/paths.txt" | tr -d ' ')"
aa aa "$W/paths.txt"; tally "$W/aa.log"
[ "$(grep -c '^PAGE ' "$W/aa.log")" = "$((NP * 2))" ] && ok "the pages read equal the routes listed: $NP routes × 2 widths = $((NP * 2)) readings ($OUT/aa_paths.txt)" || bad "readings: $(grep -c '^PAGE ' "$W/aa.log") of $((NP * 2))"
{ grep -E '^(AA|UNKNOWN|LABEL|FOCUS|FOCUSWEAK) ' "$W/aa.log" || true; } | head -5 | while IFS= read -r l; do echo "        $l" | cut -c1-220; done
echo "/accounts/$CURIA" > "$W/one.txt"; echo "/engagements/$SNAP_ENG/snapshots" > "$W/snap.txt"
edit "$CARD" "{n && <span className=\"mr-1.5 text-gold-ink\">{n}</span>}" "{n && <span className=\"mr-1.5 text-gold\">{n}</span>}"
sleep 4; aa aa_b "$W/one.txt" 1280; grep -qi '^AA .*"fg":"#C9A24A"' "$W/aa_b.log" && ok "AA: Card's number back to text-gold → caught: $(grep -m1 '^AA ' "$W/aa_b.log" | cut -c1-150)" || bad "AA: not caught: $(tail -3 "$W/aa_b.log" | tr '\n' ' ')"
restore "$CARD"
edit "$SNAP" "<label key={k} className=\"block\"><span className=\"mb-1 block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45\">{k === 'a' ? 'From' : 'To'}</span>" "<div key={k} className=\"block\"><span className=\"mb-1 block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45\">{k === 'a' ? 'From' : 'To'}</span>"
edit "$SNAP" "                    </select></label>))}" "                    </select></div>))}"
sleep 4; aa aa_fl "$W/snap.txt" 1280; grep -q '^LABEL ' "$W/aa_fl.log" && ok "FL: a label removed → caught: $(grep -m1 '^LABEL ' "$W/aa_fl.log" | cut -c1-150)" || bad "FL: not caught: $(tail -3 "$W/aa_fl.log" | tr '\n' ' ')"
restore "$SNAP"
aa aa_c "$W/one.txt" 1280; aa aa_c2 "$W/snap.txt" 1280
grep -q '^PASS  aa: 0 findings' "$W/aa_c.log" && grep -q '^PASS  aa: 0 findings' "$W/aa_c2.log" && ok "AA/FL control: both pages clean again" || bad "AA/FL control: $(grep -m2 -E '^(AA|LABEL|FAIL)' "$W/aa_c.log" "$W/aa_c2.log" | tr '\n' ' ')"

step "10. Item 7: readers follow an offering link forward to its current version"
CAP_GMP="$(q "SELECT c.id FROM capabilities c JOIN offering_capabilities oc ON oc.capability_id = c.id WHERE oc.offering_id = '$FA' AND c.institution_id = '$CURIA' LIMIT 1")"
req POST "/api/offerings/$FA/source" '{"source":{"class":"published_catalog","url":"https://www.skillsoft.com/compliance-leaders","retrieved_at":"2026-12-01"}}'; C1=$CODE
req POST "/api/offerings/$FA/ratify" '{}'; C2=$CODE
req POST "/api/offerings/$FA/versions" '{"name":"Skillsoft Compliance Suite (D1 verification version)"}' "$X"; C3=$CODE; FA2="$(rj b.id)"
req POST "/api/offerings/$FA2/ratify" '{}'; C4=$CODE
[ "$C1|$C2|$C3|$C4" = "200|200|201|200" ] && [ "$(q "SELECT superseded_by_id FROM offerings WHERE id = '$FA'")" = "$FA2" ] \
  && ok "the offering versioned (by route, a fixture: not proven through the page): ${FA:0:8} superseded by ${FA2:0:8}" || bad "versioning: $C1 $C2 $C3 $C4 $(said)"
PACK="$(q "SELECT d.slug FROM lever_offerings lo JOIN value_levers l ON l.id = lo.value_lever_id JOIN industry_measures m ON m.id = l.industry_measure_id JOIN industries d ON d.id = m.industry_id WHERE lo.offering_id = '$FA' AND lo.retired_at IS NULL ORDER BY lo.linked_at LIMIT 1")"
fwd() {  # TAG — prints the readers' views, one line each (the pack: that of the offering's first current lever link)
  curl -s -H "x-actor-person-id: $S" "$BASE/api/institutions/$CURIA/pov" > "$W/pov_$1.json"
  curl -s -H "x-actor-person-id: $S" "$BASE/api/industries/$PACK/pack" > "$W/pack_$1.json"
  node - "$W/pov_$1.json" "$W/pack_$1.json" <<'JS'
const fs = require('fs'); const [pov, pack] = process.argv.slice(2).map((p) => JSON.parse(fs.readFileSync(p, 'utf8')));
const names = (a) => (a ?? []).map((o) => o.name);
const outs = []; JSON.stringify(pov, (k, v) => { if (k === 'offerings' && Array.isArray(v) && v.every((o) => o && o.offering_key)) outs.push(names(v)); return v; });
const levers = []; JSON.stringify(pack, (k, v) => { if (k === 'solutions' && Array.isArray(v)) levers.push(names(v)); return v; });
const outs0 = outs.filter((l) => l.some((n) => /Compliance Suite/.test(n)));
console.log(JSON.stringify({ outcomes: outs0, levers: levers.filter((l) => l.some((n) => /Compliance Suite/.test(n))) }));
JS
}
V="$(fwd a)"; echo "$V" > "$OUT/fwd_views.json"
node -e "const v=JSON.parse(process.argv[1]);const one=(l)=>l.filter(n=>/Compliance Suite/.test(n));const all=[...v.outcomes,...v.levers];process.exit(v.outcomes.length>0&&v.levers.length>0&&all.every(l=>one(l).length===1&&one(l)[0]==='Skillsoft Compliance Suite (D1 verification version)')?0:1)" "$V" \
  && ok "the outcome's offerings and the levers' solutions each show the current version, once: $(echo "$V" | cut -c1-200)" || bad "readers: $V"
req POST "/api/institutions/$CURIA/offerings" "$(J offering_key skillsoft_compliance_suite capability_name "$(q "SELECT name FROM capabilities WHERE id = '$CAP_GMP'")" owner_person_id "$(q "SELECT owner_person_id FROM capabilities WHERE id = '$CAP_GMP'")" is_primary false basis 'Verification: the held pair, after the version.')"
[ "$CODE" = "200" ] && [ "$(q "SELECT count(*) FROM offering_capabilities WHERE capability_id = '$CAP_GMP' AND offering_id IN ('$FA', '$FA2')")" = "1" ] && ok "the attachment route answers the held pair with 200 and writes nothing (the link stays on ${FA:0:8})" || bad "attach held pair: $CODE $(said)"
LINKV="$(q "SELECT id FROM lever_offerings WHERE offering_id = '$FA' AND retired_at IS NULL ORDER BY linked_at LIMIT 1")"
req POST "/api/lever-offerings/$LINKV/retire" "$(J retirement_reason 'Verification: withdrawn to read the second answer (§44 item 7).')"; C5=$CODE
req POST "/api/lever-offerings/$LINKV/retire" "$(J retirement_reason 'Verification: withdrawn again (§44 item 7).')"
[ "$C5" = "200" ] && [ "$CODE" = "409" ] && said | has -F '"Skillsoft Compliance Suite (D1 verification version)"' && ok "a link withdrawn twice (by route): the second answer names the current version: $(said | cut -c1-120)" || bad "lever retire: $C5 $CODE $(said)"
edit "$VHYP" "FROM offerings o WHERE o.id IN (SELECT \${CURRENT_OFFERING('oc.offering_id')} FROM offering_capabilities oc WHERE oc.capability_id = c.id)" "FROM offerings o WHERE o.id IN (SELECT oc.offering_id FROM offering_capabilities oc WHERE oc.capability_id = c.id)"
restart_server; V2="$(fwd b)"
node -e "const v=JSON.parse(process.argv[1]);process.exit(v.outcomes.some(l=>l.includes('Skillsoft Compliance Suite (D1 verification version)'))?0:1)" "$V2" && bad "FWD: not caught: $V2" || ok "FWD: the outcome's offerings back on the original row → caught: $(echo "$V2" | cut -c1-160)"
restore "$VHYP"; restart_server

step "11. Item 8: the own-company view's DOM equals main's"
SELF="$(q "SELECT id FROM institutions WHERE tenant_id = '$TEN' AND is_tenant_self AND deleted_at IS NULL")"
# "main" here is main before D1 (§45's trial regression: once D1 merged, main itself held D1). Derived as verify_catalog's
# state before 0057 is: the first parent of the commit that brought KeepDates.tsx into main (953ac4b, 3789ed1's code).
PRE_D1="$(c="$(git log --first-parent --diff-merges=first-parent --diff-filter=A --format=%H --name-only main -- client/src/components/print/KeepDates.tsx | grep -E '^[0-9a-f]{40}$' | tail -1)"; [ -n "$c" ] && git rev-parse --short "$c^1" || echo main)"
git cat-file -e "$PRE_D1:client/src/components/print/KeepDates.tsx" 2> /dev/null && bad "the commit before D1 ($PRE_D1) already holds KeepDates.tsx"
git worktree add -q --detach "$W/main" "$PRE_D1" 2> /dev/null && ln -s "$PWD/client/node_modules" "$W/main/client/node_modules" \
  && (cd "$W/main/client" && LVRF_API_PROXY="$BASE" npx vite --port "$MAIN_PORT" --strictPort > "$W/vite_main.log" 2>&1 < /dev/null &) \
  && ok "main's client before D1 ($PRE_D1, derived from KeepDates.tsx's history on main) from a worktree, on $MAIN_PORT" || bad "main worktree"
for _ in $(seq 1 80); do curl -s -o /dev/null "http://localhost:$MAIN_PORT/" && break; sleep 0.5; done
walk dom dom_branch DOM_APP="http://localhost:$VITE_PORT" DOM_PATH="/accounts/$SELF" DOM_OUT="$OUT/self_branch.dom"; tally "$W/dom_branch.log"
walk dom dom_main DOM_APP="http://localhost:$MAIN_PORT" DOM_PATH="/accounts/$SELF" DOM_OUT="$OUT/self_main.dom"; tally "$W/dom_main.log"
diff "$OUT/self_main.dom" "$OUT/self_branch.dom" > "$OUT/self_dom.diff" 2>&1 || true
# Item 1 changes the frame band on every account page, this one included: each item and its separator in a
# frame-meta-item wrapper, the separator marked frame-sep. The comparison takes those two out of the branch's tree
# (the wrapper's children moved up a level; the separator's test id dropped), and the date spans (below). §46 (D2) adds
# a steward's Retire to each current account fact (fact-retire-*: the button, and its form when opened); those elements,
# with their children, are taken out too, and nothing else; the raw diff is kept.
python3 -I -c '
import re, sys
out, skip, retire = [], [], []
for line in open(sys.argv[1]).read().split("\n"):
    d = len(line) - len(line.lstrip(" "))
    while skip and d <= skip[-1]: skip.pop()
    while retire and d <= retire[-1]: retire.pop()
    if retire: continue
    if re.fullmatch(r"[a-z0-9]+\[fact-retire(-[a-z-]+)?\]", line.strip()): retire.append(d); continue
    if line.strip() == "span[frame-meta-item]": skip.append(d); continue
    out.append(line[len(skip):].replace("span[frame-sep]", "span"))
open(sys.argv[2], "w").write("\n".join(out))
' "$OUT/self_branch.dom.nodates" "$OUT/self_branch.norm.dom"
# The Gate A ruling on dates (Brad, 17 Dec 2026): a date shown here by a shared component (KeepDates) sits in a nowrap
# span. The second dump takes those spans out and merges adjacent text nodes, on both sides (d1_walk.mjs); main must
# have none.
ND_MAIN="$(grep -o 'dates: [0-9]* date span' "$W/dom_main.log" | grep -o '[0-9]*')"; ND_BR="$(grep -o 'dates: [0-9]* date span' "$W/dom_branch.log" | grep -o '[0-9]*')"
[ "$ND_MAIN" = "0" ] && ok "main's own-company view has no date span; the branch's has $ND_BR, taken out for the comparison" || bad "date spans: main $ND_MAIN, branch $ND_BR"
echo "  (the raw diff, item 1's frame band and the date spans: $(grep -c '^[<>]' "$OUT/self_dom.diff") lines in $OUT/self_dom.diff)"
diff "$OUT/self_main.dom.nodates" "$OUT/self_branch.norm.dom" > "$OUT/self_dom.norm.diff" 2>&1 && ok "the own-company view's DOM (tags, test ids, text) is identical to main's, item 1's frame wrappers, the date spans and §46's Retire elements aside: $(wc -l < "$OUT/self_branch.dom" | tr -d ' ') lines" \
  || bad "the own-company DOM differs from main's ($(grep -c '^[<>]' "$OUT/self_dom.diff") lines; $OUT/self_dom.norm.diff): $(grep -m4 '^[<>]' "$OUT/self_dom.norm.diff" | tr '\n' ' ' | cut -c1-300)"

step "12. Item 11: the same-name warning; account inputs refuse assessments"
walk samename samename FX_INST="$FX_INST" SN_NAME='K44 Robin Example (invented)' SN_TITLE='Asserting from published material.'; tally "$W/samename.log"
edit "$ADDP" "  return \`\${p.full_name}\${inner ? \` (\${inner})\` : ''}\`;" "  return \`\${p.full_name}\${p.title ? \`, \${p.title}\` : ''}\`;"
sleep 4; walk samename samename_b FX_INST="$FX_INST" SN_NAME='K44 Robin Example (invented)' SN_TITLE='Asserting from published material.'
caught "$W/samename_b.log" "the warning puts the title in brackets" "SN: the title run in again" "the same name typed"
restore "$ADDP"
N_INST="$(q "SELECT count(*) FROM institutions")"
AP_BODY="$(J institution "$(J name "D1 Assessments (§44 fixture, invented) $TS")" persons "[$(J full_name 'K44 learner (invented)' email "learner.$TS@k44.example")]" assessments "[$(J person_email "learner.$TS@k44.example" capability_name 'K44 capability' score 3 ai_assisted false)]")"
req POST /api/account-inputs "$AP_BODY"
[ "$CODE" = "422" ] && said | has -F "Assessments are not taken when an account is created: an account starts with its people, and an assessment needs a capability the account already has." \
  && [ "$(q "SELECT count(*) FROM institutions")" = "$N_INST" ] && ok "account inputs carrying assessments: refused in its sentence (422), nothing written" || bad "assessments: $CODE $(said)"
edit "$ACIN" "      if ('assessments' in body) {" "      if (false) {"
restart_server; req POST /api/account-inputs "$AP_BODY"
[ "$CODE" != "422" ] && ok "AP: assessments accepted → caught: $CODE, the request not refused" || bad "AP: not caught: $CODE $(said)"
restore "$ACIN"; restart_server
req POST /api/account-inputs "$(J institution "$(J name "D1 Assessments two (§44 fixture, invented) $TS")" assessments '[]')"
[ "$CODE" = "422" ] && ok "  ...control: refused again, even an empty list" || bad "  ...control: $CODE $(said)"

step "13. Item 12: the source phrase"
walk source source; tally "$W/source.log"
edit "$CATA" "return \`Source recorded before source types (1 Aug 2026)\${" "return \`A source with no class recorded\${"
sleep 4; walk source source_b; caught "$W/source_b.log" "first source reads" "SRC: the old phrase back"
restore "$CATA"

step "14. The tree"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done

echo
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
