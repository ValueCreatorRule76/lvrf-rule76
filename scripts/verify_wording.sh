#!/usr/bin/env bash
#
# §40 (wording; LVRF_PLAN §40, approved by Brad, 8 Dec 2026) — plain words and small layout. Local verification.
#
#   ./scripts/verify_wording.sh [out_dir]
#
# Clones `lvrf_prodcopy` (restored by restore_prod_copy.sh) to `lvrf_verifywording` with make_clone, migrated and
# hardened, dropped on exit. The steward signs in THROUGH THE PAGE (a fixture credential on the clone only); the walk is
# scripts/lib/wording_walk.mjs. One fixture act, by route, on the clone: Curia's reference-example marker retired, so the
# War Room has a member (as verify_s6_war_room.sh does). The value case is printed by its Print button (a print request
# on the clone). Expectations come from SQL, apart from the client.
#
# DELIBERATE BREAKS edit a client file in place and restore it byte-identical (cmp; the EXIT trap too):
#   H     item 1: the actor bar forced wider than the window         WK  item 2: Walked back to r.walked_at
#   DA    item 3: a "–" back on a War Room tile                       CF  item 3: "25.0" back on Runs
#   PV    item 4: the badge's uppercase back on the recorded text     HE  item 5: the health sentence removed
#   SP12  item 6: the old spread sentence back                        E2  item 6: the tiles shown with the empty sentence
#   PK1   item 7: the old group title back                            PK2 item 7: the full name back in the heading
#   PK3   item 7: a measure missing from the contents                 ER  item 8: one kind's sentence missing
#   LN    item 9: the line's name removed                             AK  item 10: the asks' order reversed
#   AL    item 10: the asks back on one line (Brad, 8 Dec 2026: a short list)
#   DT    item 13: the date joiner removed, caught on the button-printed value case's PDF
# (PC is verify_plain_words.sh's; RF verify_plain_refusals.sh's; U20 verify_access_grants.sh's.)

set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
psql -X -At -d lvrf_prodcopy -c "SELECT 1" > /dev/null 2>&1 || { echo "REFUSING: lvrf_prodcopy is missing (run scripts/restore_prod_copy.sh)"; exit 1; }

VERIFY_DB=lvrf_verifywording
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3412; VITE_PORT=5412; CDP_PORT=9522
BASE="http://127.0.0.1:${PORT}"
# Its real path (pwd -P): the port stops match a process by the directory in its command line.
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_wording.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
HEADER=client/src/components/AppHeader.tsx; RUNS=client/src/components/RunsTable.tsx; WAR=client/src/pages/WarRoomPage.tsx
HEALTH=client/src/components/workbench/HealthCard.tsx; PACK=client/src/pages/IndustryPackPage.tsx; MEAN=client/src/lib/erratumMeaning.ts
FRAME=client/src/components/AccountFrame.tsx; ASKS=client/src/components/TopAsks.tsx; PTEXT=client/src/components/print/printText.ts
EDITED=("$HEADER" "$RUNS" "$WAR" "$HEALTH" "$PACK" "$MEAN" "$FRAME" "$ASKS" "$PTEXT")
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
walk() {  # SECTIONS TAG LOG
  VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" OUT="$OUT" S_EMAIL="$S_EMAIL" PW="$PW" EXP="$W/exp.json" TAG="$2" node scripts/lib/wording_walk.mjs "$1" > "$3" 2>&1 \
    || echo "FAIL  $2: the walk crashed: $(tail -3 "$3" | tr '\n' ' ')" >> "$3"
}
tally() {
  while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; esac; done < "$1"
  grep -q '^DONE' "$1" || bad "the walk did not finish: $(tail -3 "$1" | tr '\n' ' ')"
}
cover() {  # LOG PHRASE... — every section's checks ran (a section printing nothing must not pass)
  local log="$1"; shift
  for want in "$@"; do grep -qF -- "$want" "$log" && ok "coverage: ran — $want" || bad "coverage: no line for — $want"; done
}
broke() {  # SECTIONS TAG EXPECTED_FAILURE_TEXT LABEL — the walk after a break must FAIL on that check
  sleep 4; walk "$1" "$2" "$W/$2.log"; cp "$W/$2.log" "$OUT/$2.log"
  grep -Eq "^FAIL  $2: .*($3)" "$W/$2.log" && ok "$4 → caught: $(grep -m1 -E "^FAIL  $2: .*($3)" "$W/$2.log" | cut -c1-150)" || bad "$4: not caught: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
# The record line's date, whole on one line of each page of a PDF (U+2060 removed before comparing).
datecheck() {  # PDF — prints PASS/FAIL
  [ -s "$1" ] || { echo "FAIL  $(basename "$1"): no PDF was printed"; return 0; }
  python3 -I - "$1" <<'PY'
import sys, subprocess, re
pdf = sys.argv[1]
pages = int(re.search(r'Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout).group(1))
broken = []
for p in range(1, pages + 1):
    t = subprocess.run(['pdftotext', '-f', str(p), '-l', str(p), '-layout', pdf, '-'], capture_output=True, text=True).stdout.replace('⁠', '')
    for l in t.split('\n'):
        if re.search(r'\b\d{4}-(\d{2}-)?\s*$', l): broken.append((p, l.strip()[-40:]))
name = pdf.split('/')[-1]
print(('PASS' if not broken else 'FAIL') + f'  {name}: no date broken at a hyphen, on any of its {pages} pages' + (f' — {broken[:3]}' if broken else ''))
PY
}

step "1. Typecheck"
(cd client && npx tsc -b) > "$W/tsc.log" 2>&1 && ok "client tsc -b" || bad "client tsc: $(head -5 "$W/tsc.log")"
npx tsc --noEmit -p tsconfig.json > "$W/tsc_s.log" 2>&1 && ok "server tsc" || bad "server tsc: $(head -5 "$W/tsc_s.log")"
# Item 3: no confidence score renders bare in the client's source: each goes through scoreWords, ConfidenceBadge, or
# is followed by " / 100" (the rendered checks below read the screens).
BARE="$(grep -rnE '[^=]\{[A-Za-z_.!?]*(confidence_score|min_confidence_score)\}' client/src --include='*.tsx' | grep -v ' / 100' || true)"
[ -z "$BARE" ] && ok "source: no confidence_score rendered bare" || bad "source: a bare score: $BARE"

step "2. Clone the prod copy, migrate, harden; a session; the expectations"
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" lvrf_prodcopy && migrate_clone "$VERIFY_DB" > "$W/migrate.log" 2>&1 \
  && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > /dev/null 2>&1 && ok "cloned the prod copy, migrated, hardened" || { bad "clone"; exit 1; }
S="$(q "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id LIMIT 1")"; S_EMAIL="$(q "SELECT email FROM persons WHERE id = '$S'")"
TENANT="$(q "SELECT tenant_id FROM persons WHERE id = '$S'")"
PW="verification-password-$(date +%s)"
HASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
q "UPDATE person_credentials SET revoked_at = now() WHERE person_id = '$S' AND revoked_at IS NULL" > /dev/null
q "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$S', '$HASH', 'verify')" > /dev/null
start_server && ok "the server" || { bad "server: $(tail -5 "$W/server.log")"; exit 1; }
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
CURIA="$(q "SELECT id FROM institutions WHERE name = 'Curia' AND deleted_at IS NULL AND superseded_by_id IS NULL")"
q "WITH cur AS (SELECT x.* FROM run_errata x WHERE NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)),
     -- §44 item 2: a run's kinds in its erratum line's order (recorded_at, then kind), each at its first erratum.
     runs AS (SELECT vr.*, ARRAY(SELECT kind::text FROM cur WHERE cur.value_run_id = vr.id GROUP BY kind ORDER BY min(recorded_at), kind) AS kinds
                FROM value_runs vr WHERE vr.deleted_at IS NULL AND vr.tenant_id = '$TENANT'),
     eng AS (SELECT e.* FROM engagements e WHERE e.institution_id = '$CURIA' AND e.deleted_at IS NULL AND e.superseded_by_id IS NULL
               AND EXISTS (SELECT 1 FROM value_outcomes o WHERE o.engagement_id = e.id AND o.deleted_at IS NULL) ORDER BY e.created_at DESC LIMIT 1),
     outc AS (SELECT o.* FROM value_outcomes o JOIN eng ON o.engagement_id = eng.id WHERE o.deleted_at IS NULL ORDER BY o.created_at DESC LIMIT 1),
     head AS (SELECT r.* FROM runs r JOIN eng ON r.engagement_id = eng.id WHERE r.locked_at IS NOT NULL AND lvrf_system_exercise_mark('value_runs', r.id) IS NULL
               ORDER BY r.run_number DESC LIMIT 1),
     errrun AS (SELECT r.* FROM runs r WHERE cardinality(r.kinds) > 1 ORDER BY cardinality(r.kinds) DESC, r.walked_at DESC LIMIT 1)
   SELECT json_build_object(
     'runs', (SELECT json_agg(json_build_object('id', r.id, 'source_fixture', r.source_fixture, 'health_band', r.health_band, 'health_coverage_pct', r.health_coverage_pct,
                'erratum_line', lvrf_run_erratum_line(r.id), 'kinds', r.kinds) ORDER BY r.walked_at DESC) FROM runs r),
     'curia', (SELECT json_build_object('id', '$CURIA', 'line', eng.name || ' · ' || bm.name, 'run_number', head.run_number, 'outcome_id', outc.id,
                'erratum_line', lvrf_run_erratum_line(head.id), 'kinds', head.kinds)
                 FROM eng, outc JOIN business_metrics bm ON bm.id = outc.business_metric_id, head),
     'case_run', (SELECT id FROM head),
     'err_run', (SELECT json_build_object('id', r.id, 'coverage_pct', (r.payload->'health'->>'coverage_pct')::numeric,
                 'errata', (SELECT json_agg(c.kind ORDER BY c.recorded_at, c.id) FROM cur c WHERE c.value_run_id = r.id)) FROM errrun r),
     'pack', (SELECT json_build_object('slug', ind.slug, 'names', (SELECT json_agg(m.name) FROM industry_measures m WHERE m.industry_id = ind.id))
                FROM institutions i JOIN industries ind ON ind.id = i.industry_id WHERE i.id = '$CURIA'))" > "$W/exp.json"
node -e "const e=require('$W/exp.json');console.log('   runs:',e.runs.length,'| Curia:',e.curia.line,'run',e.curia.run_number,'| errata run:',e.err_run.errata.join(','),'| pack:',e.pack.slug,e.pack.names.length)"
node -e "const e=require('$W/exp.json');process.exit(e.runs.length>0&&e.curia&&e.curia.run_number&&e.err_run&&e.pack&&e.case_run?0:1)" && ok "expectations read from SQL" || { bad "expectations: $(head -c 400 "$W/exp.json")"; exit 1; }
cp "$W/exp.json" "$OUT/exp.json"

step "3. The walk, on the copy as it is (an empty book, as on prod)"
walk header,widths,runs,run,frame,workspace,war-empty,pack wording "$W/w1.log"; cp "$W/w1.log" "$OUT/w1.log"; tally "$W/w1.log"
cover "$W/w1.log" 'header: at all 97 widths' 'widths @390' 'widths @1024' 'widths @1250' 'widths @1440' 'runs: every Walked cell' 'runs: every score reads' \
  'runs: each of the 5 code-like labels' 'runs: each health badge' 'runs: each of the' 'run: the health sentence' 'run: each of its' \
  'frame: "Latest locked run on' 'workspace: under the score' 'war-empty: the one sentence, once' 'war-empty: no tiles' 'pack: "What you can claim' \
  'pack: no heading contains' 'pack: the contents list' 'pack: no citation in mono'

step "3b. E2, on the empty book: the tiles' guard removed, so the tiles show with the empty sentence"
edit "$WAR" '      {b.account_count > 0 && <>
      <div className="mt-[18px] grid' '      {b.account_count >= 0 && <>
      <div className="mt-[18px] grid'
broke war-empty e2 'war-empty: no tiles' 'E2: the tiles shown with the empty sentence'; restore "$WAR"

step "4. One member: the steward unmarks Curia (a fixture act on the clone, by route)"
MARK="$(q "SELECT id FROM reference_example_markers WHERE institution_id = '$CURIA' AND deleted_at IS NULL AND superseded_by_id IS NULL")"
CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "x-actor-person-id: $S" -d '{"retirement_reason":"§40 Gate A fixture on a throwaway clone: Curia counted as a live customer account for the War Room."}' "$BASE/api/reference-examples/$MARK/retire")"
[ "$CODE" = "200" ] || [ "$CODE" = "201" ] && ok "Curia unmarked, by the steward's route ($CODE)" || bad "unmark -> $CODE $(cat "$W/r.json")"
walk war,case wording2 "$W/w2.log"; cp "$W/w2.log" "$OUT/w2.log"; tally "$W/w2.log"
cover "$W/w2.log" 'war: one member row' 'war: the tiles shown' 'war: the gap sentence' "war: the row's first two asks" "war @390: the card's" 'case: the record line' 'case: printed by its Print button'
CASE_RUN="$(node -e "console.log(require('$W/exp.json').case_run)")"
PR="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request' AND value_run_id = '$CASE_RUN' AND rendered_at > now() - interval '10 minutes'")"
[ "$PR" = "1" ] && ok "  ...the Print button recorded one print request on the clone" || bad "  ...print requests: $PR"
D="$(datecheck "$OUT/wording2_case.pdf")"; case "$D" in PASS*) ok "${D#PASS  }" ;; *) bad "${D#FAIL  }" ;; esac

step "5. Deliberate breaks, each with its control"
# H — item 1 did not reproduce on the copy (no width from 640 to 1600 px hides Sign out on any of the four pages), so
# there is no fix to take out: the break instead forces the actor bar wider than the window, and the sweep must catch it.
edit "$HEADER" '<div className="min-w-[260px] flex-1">' '<div className="min-w-[1400px] flex-1">'
broke header h 'header: at all' 'H: the actor bar forced wider than the window (Sign out pushed out of view)'; restore "$HEADER"
# WK — Walked back to the ISO string.
edit "$RUNS" '{localToday(new Date(r.walked_at))}' '{r.walked_at}'
broke runs wk 'runs: every Walked cell' 'WK: Walked back to r.walked_at'; restore "$RUNS"
# CF — "25.0" back on Runs.
edit "$RUNS" 'data-testid="runs-score">{scoreWords(r.confidence_score)}</span>' 'data-testid="runs-score">{r.confidence_score}</span>'
broke runs cf 'runs: every score reads' 'CF: "25.0" back on Runs'; restore "$RUNS"
# PV — the badge's uppercase back on the recorded text.
edit "$RUNS" 'className="block text-[11px] text-ink-45" data-testid="runs-source-recorded"' 'className="block text-[11px] uppercase text-ink-45" data-testid="runs-source-recorded"'
broke runs pv 'runs: each of the 5 code-like labels' 'PV: the uppercase back on the recorded text'; restore "$RUNS"
# HE — the health sentence removed.
edit "$HEALTH" 'text-ink-45" data-testid="health-coverage-meaning"' 'text-ink-45" hidden data-testid="health-coverage-meaning"'
broke run he 'run: the health sentence' 'HE: the health sentence removed'; restore "$HEALTH"
# DA — a "–" back on a tile (with the member).
edit "$WAR" '<span className={NUM}>{b.account_count}</span>' '<span className={NUM}>–</span>'
broke war da 'war: the tiles shown' 'DA: a "–" back on a tile'; restore "$WAR"
# SP12 — the old spread sentence back.
edit "$WAR" 'and its spread is not given until there are {gap.dispersion_needs}.' 'its spread not below {gap.dispersion_needs}.'
broke war sp12 'war: the gap sentence' 'SP12: the old spread sentence back'; restore "$WAR"
# PK1 — the old group title back.
edit "$PACK" 'What you can claim, as a hypothesis, not as a result' 'What you can claim against'
broke pack pk1 'pack: "What you can claim' 'PK1: the old group title back'; restore "$PACK"
# PK2 — the full name back in the heading.
edit "$PACK" 'data-testid="measure-heading">{splitMeasureName(m.name).short}' 'data-testid="measure-heading">{m.name}'
broke pack pk2 'pack: no heading contains' 'PK2: the full name back in the heading'; restore "$PACK"
# PK3 — a measure missing from the contents.
edit "$PACK" '{ms.map((m) => <li key={m.id}>' '{ms.slice(1).map((m) => <li key={m.id}>'
broke pack pk3 'pack: the contents list' 'PK3: a measure missing from the contents'; restore "$PACK"
# ER — one kind's sentence missing.
edit "$MEAN" "  unsourced_figure: \"A figure in this run has no source on record, so it can't be relied on.\"," ''
broke runs er 'runs: each of the' "ER: unsourced_figure's sentence missing"; restore "$MEAN"
# LN — the line's name removed.
edit "$FRAME" '{d.confidence.line ? <>' '{false ? <>'
broke frame ln 'frame: "Latest locked run on' "LN: the line's name removed"; restore "$FRAME"
# AK — the asks' order reversed.
edit "$ASKS" "asks.asks.slice(0, TOP_ASKS).map(" "[...asks.asks].reverse().slice(0, TOP_ASKS).map("
broke workspace ak 'workspace: under the score' "AK: the asks' order reversed"; restore "$ASKS"
# AL — the asks run on one line again (Brad, 8 Dec 2026: each ask on its own line).
edit "$ASKS" '<span key={i} className="block" data-testid="top-ask">' '<span key={i} className="inline" data-testid="top-ask">'
broke workspace al 'workspace: under the score' "AL: the asks back on one line"; restore "$ASKS"
# DT — a date broken at its hyphen. §44 item 3 replaced §40's joiner: the code now breaks the record line into rows at
# its " · " joints only. The break makes it break each date after its year, so the button-printed value case's date
# ends a row at "2026-".
edit "$PTEXT" "export function recordRows(lines: string[], maxPt: number): string[] {" "export function recordRows(lines: string[], maxPt: number): string[] { if (maxPt > 0) return lines.flatMap((l) => l.replace(/(\\d{4}-)/g, '\$1\\n').split('\\n'));"
sleep 4; walk case dt "$W/dt.log"; cp "$W/dt.log" "$OUT/dt.log"
D="$(datecheck "$OUT/dt_case.pdf")"
case "$D" in FAIL*) ok "DT: each date broken after its year → caught on the button-printed value case: ${D#FAIL  }" ;; *) bad "DT: not caught: $D" ;; esac
grep -q "^FAIL  dt: case: the record line" "$W/dt.log" && ok "  ...and the walk's own check of the margin box fails too" || bad "  ...the walk's margin-box check did not fail"
restore "$PTEXT"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
echo "  out: $OUT"

echo
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
