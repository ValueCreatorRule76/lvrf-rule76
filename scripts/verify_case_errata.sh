#!/usr/bin/env bash
#
# §41 (the value case discloses its run's current errata; LVRF_PLAN §41, approved by Brad, 8 Dec 2026, D1–D5 as
# recommended, D4's ask reworded). Local verification.
#
#   ./scripts/verify_case_errata.sh [out_dir]           on the 14 Nov copy (lvrf_prodcopy restored from it)
#   ./scripts/verify_case_errata.sh --story [out_dir]   story mode, on the 26 Nov copy (lvrf-pre-os-20261126T161631Z.dump)
#
# Clones `lvrf_prodcopy` to `lvrf_verifycaseerrata` with make_clone, migrated and hardened, dropped on exit. The steward
# signs in THROUGH THE PAGE (a fixture credential on the clone only); the walk is scripts/lib/case_errata_walk.mjs.
# Expectations come from SQL, apart from the route and the client.
#
# Acts on the clone, all by route as the clone's steward (the actor header, which only this throwaway server accepts),
# and so NOT PROVEN THROUGH THE PAGE: one current erratum superseded; the CFO fixture (s3_cfo_fixture.sh); one link of
# the fixture's corrected, and a link-correction erratum recorded on its run. The value cases are printed by their Print
# buttons (a print request each, on the clone) and by the browser's print (nothing written).
#
# DELIBERATE BREAKS, each caught, then restored byte-identical (cmp; the EXIT trap too) with its control passing again:
#   EB  the errata line taken out of the print header (print:hidden)        client, the walk and the PDFs
#   ES  the superseded filter removed from the route                        server, the route check
#   EM  a plain sentence missing                                            client, the walk
#   EC  the CFO lens's current_errata reason removed                        server, the CFO route check
#   EO  the route's order reversed                                          server, the route check
#   EP  the old pointer back (§41 finding F1): "What would meet them is under …" and "the N asks on the first page" on a
#       case with no customer ask                                           client, the walk (nocust)
#
# §41 finding F1 (Brad, 8 Dec 2026, fixed within §41): refused under the CFO lens with no customer ask, the page never
# points to asks that don't exist. The fixture after its erratum is the vendor-only state ("This case waits on us");
# then the steward marks its account a reference example (by route, on the clone; not proven through the page), and it
# is the mixed state ("No ask is open with you").
#
# Exit 3 (NOT-RUN) in story mode when the copy holds no issued Curia story (it is not the 26 Nov copy).

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
MODE=default; [ "${1:-}" = "--story" ] && { MODE=story; shift; }
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
psql -X -At -d lvrf_prodcopy -c "SELECT 1" > /dev/null 2>&1 || { echo "REFUSING: lvrf_prodcopy is missing (run scripts/restore_prod_copy.sh)"; exit 1; }

VERIFY_DB=lvrf_verifycaseerrata
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3413; VITE_PORT=5413; CDP_PORT=9523
BASE="http://127.0.0.1:${PORT}"
# Its real path (pwd -P): the port stops match a process by the directory in its command line.
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_caseerrata.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
PAGE=client/src/pages/ValueCasePage.tsx; ROUTE=server/routes/valueCase.ts
EDITED=("$PAGE" "$ROUTE")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
PASS=0; FAIL=0; CHROME_PID=""
step() { echo; echo "==> $*"; }
# Each result is also appended to a file: lines_of runs at the end of a pipe, in a subshell, where PASS and FAIL do
# not reach this shell; the tally is read from the file, so a FAIL printed in a pipe fails the run (§43 Gate A, Brad,
# 9 Dec 2026).
TALLY_FILE="$(mktemp -t lvrf_tally)"
ok()   { PASS=$((PASS + 1)); echo P >> "$TALLY_FILE"; echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo F >> "$TALLY_FILE"; echo "  FAIL  $*"; }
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
restart_server() { stop_port "$PORT"; sleep 1; start_server && ok "  ...the server restarted" || bad "  ...the server did not restart: $(tail -5 "$W/server.log")"; }
get() {  # PATH OUTFILE — GET as the steward; prints the status
  curl -s -o "$2" -w '%{http_code}' -H "x-actor-person-id: $S" "$BASE$1"
}
post() {  # PATH BODY — POST as the steward; the body in $W/r.json; prints the status
  curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "x-actor-person-id: $S" -d "$2" "$BASE$1"
}
J() { node -e 'const a=process.argv.slice(1),o={};for(let i=0;i<a.length;i+=2)o[a[i]]=a[i+1];console.log(JSON.stringify(o))' "$@"; }
walk() {  # SECTIONS TAG LOG [EXP]
  VITE_PORT="$VITE_PORT" CDP_PORT="$CDP_PORT" OUT="$OUT" S_EMAIL="$S_EMAIL" PW="$PW" EXP="${4:-$W/exp.json}" TAG="$2" node scripts/lib/case_errata_walk.mjs "$1" > "$3" 2>&1 \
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
broke() {  # SECTIONS TAG EXPECTED_FAILURE_TEXT LABEL EXP — the walk after a break must FAIL on that check
  sleep 4; walk "$1" "$2" "$W/$2.log" "$5"; cp "$W/$2.log" "$OUT/$2.log"
  grep -Eq "^FAIL  $2: .*($3)" "$W/$2.log" && ok "$4 → caught: $(grep -m1 -E "^FAIL  $2: .*($3)" "$W/$2.log" | cut -c1-160)" || bad "$4: not caught: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
control() {  # SECTIONS TAG LABEL EXP — the same walk after the restore must pass every check
  sleep 4; walk "$1" "$2" "$W/$2.log" "$4"; cp "$W/$2.log" "$OUT/$2.log"
  { ! grep -q '^FAIL' "$W/$2.log" && grep -q '^DONE' "$W/$2.log"; } && ok "$3: control passes after the restore ($(grep -c '^PASS' "$W/$2.log") checks)" || bad "$3: control: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
# The route against SQL, for every run: errata = the current errata only, lvrf_erratum_line with "erratum: " dropped, in
# (recorded_at, kind, id) order, [] where none. Prints PASS/FAIL lines.
SQL_ERRATA="SELECT coalesce(json_agg(json_build_object('id', x.id, 'kind', x.kind, 'line', regexp_replace(lvrf_erratum_line(x.id), '^erratum: ', ''),
              'recorded_on', to_char(x.recorded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ORDER BY x.recorded_at, x.kind, x.id), '[]'::json)
              FROM run_errata x WHERE x.value_run_id = r.id AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)"
routecheck() {  # TAG
  q "SELECT json_agg(json_build_object('id', r.id, 'errata', ($SQL_ERRATA)) ORDER BY r.walked_at) FROM value_runs r WHERE r.deleted_at IS NULL AND r.tenant_id = '$TENANT'" > "$W/sql_errata.json"
  node - "$W/sql_errata.json" "$BASE" "$S" "$1" <<'JS'
const [file, base, s, tag] = process.argv.slice(2);
const runs = JSON.parse(require('fs').readFileSync(file, 'utf8'));
(async () => {
  const bad = []; let withErrata = 0, total = 0;
  for (const r of runs) {
    const res = await fetch(`${base}/api/value-runs/${r.id}/case`, { headers: { 'x-actor-person-id': s } });
    const b = await res.json().catch(() => null);
    if (res.status !== 200 || !b) { bad.push(`${r.id}: ${res.status}`); continue; }
    if (JSON.stringify(b.errata) !== JSON.stringify(r.errata)) bad.push(`${r.id}: ${JSON.stringify(b.errata)?.slice(0, 160)} vs ${JSON.stringify(r.errata).slice(0, 160)}`);
    if (r.errata.length) withErrata++; total += r.errata.length;
  }
  console.log(`${bad.length ? 'FAIL' : 'PASS'}  ${tag}: for all ${runs.length} runs, the route's errata equal SQL (current only, lvrf_erratum_line, in order, [] where none; ${withErrata} runs with ${total} current errata)${bad.length ? ' — ' + bad.slice(0, 3).join(' | ') : ''}`);
})();
JS
}
lines_of() { while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; *) echo "$line" ;; esac; done; }
# A value case's PDF, page by page: the full record hash and the record line on every page; the errata line on every
# page where the run has errata (none where it has none); each plain sentence once, on the page titled "Errata on this
# run"; the record line's date whole. Prints PASS/FAIL lines.
pdfcheck() {  # PDF HASH RUN_NUMBER N_ERRATA KINDS(comma)
  [ -s "$1" ] || { echo "FAIL  $(basename "$1"): no PDF was printed"; return 0; }
  python3 -I - "$@" <<'PY'
import sys, subprocess, re
pdf, h, rn, ne, kinds = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), [k for k in sys.argv[5].split(',') if k]
M = {
  'non_customer_credit': "Some of this score's points rest on someone who doesn't work at the customer; under today's rules they would not count.",
  'unsourced_figure': "A figure in this run has no source on record, so it can't be relied on.",
  'misstated_finding': "One of this run's findings says something its sealed record doesn't support.",
  'link_correction': 'Evidence links were corrected after the run was sealed; the sealed score stays as it was.',
}
name = pdf.split('/')[-1]
pages = int(re.search(r'Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout).group(1))
def text(p, layout=False):
    a = ['pdftotext', '-f', str(p), '-l', str(p)] + (['-layout'] if layout else []) + [pdf, '-']
    return subprocess.run(a, capture_output=True, text=True).stdout.replace('⁠', '').replace('’', "'")
norm = lambda s: re.sub(r'\s+', ' ', s)
lead = 'ERRATUM, recorded after sealing' if ne == 1 else f'{ne} ERRATA, recorded after sealing'
nohash, noline, noerr, extra, broken = [], [], [], [], []
where = {k: [] for k in kinds}
for p in range(1, pages + 1):
    t = text(p); n = norm(t); flat = re.sub(r'\s+', '', t)
    if h not in flat: nohash.append(p)
    if f'value case, run {rn}' not in n: noline.append(p)
    if ne and lead not in n: noerr.append(p)
    if not ne and 'recorded after sealing' in n: extra.append(p)
    for k in kinds:
        # The heading prints letter-spaced ("E R R ATA O N …"): read it with the whitespace removed.
        if M[k] in n: where[k].append((p, 'errataonthisrun' in flat.lower()))
    for l in text(p, True).split('\n'):
        if re.search(r'\b\d{4}-(\d{2}-)?\s*$', l): broken.append(p)
def out(c, m): print(('PASS' if c else 'FAIL') + f'  {name}: {m}')
out(not nohash, f'the full record hash on every one of its {pages} pages' + (f' — missing on {nohash}' if nohash else ''))
out(not noline, f'the record line on every page' + (f' — missing on {noline}' if noline else ''))
out(not broken, f'the record line\'s date whole on every page' + (f' — broken on {broken}' if broken else ''))
if ne:
    out(not noerr, f'the errata line ("{lead}") on every page' + (f' — missing on {noerr}' if noerr else ''))
    for k in kinds:
        w = where[k]
        out(len(w) == 1 and w[0][1], f'{k}\'s plain sentence once, on the page with "Errata on this run"' + (f' — {w}' if not (len(w) == 1 and w[0][1]) else ''))
else:
    out(not extra, 'no errata line on any page' + (f' — on {extra}' if extra else ''))
PY
}

step "1. Typecheck"
(cd client && npx tsc -b) > "$W/tsc.log" 2>&1 && ok "client tsc -b" || bad "client tsc: $(head -5 "$W/tsc.log")"
npx tsc --noEmit -p tsconfig.json > "$W/tsc_s.log" 2>&1 && ok "server tsc" || bad "server tsc: $(head -5 "$W/tsc_s.log")"

step "2. Clone the prod copy, migrate, harden; a session"
if [ "$MODE" = story ]; then
  STORY_N="$(psql -X -At -d lvrf_prodcopy -c "SELECT count(*) FROM story_records s JOIN institutions i ON i.id = s.institution_id WHERE i.name = 'Curia' AND s.withdrawn_at IS NULL" 2>/dev/null || echo 0)"
  [ "${STORY_N:-0}" -ge 1 ] || { echo "NOT RUN: story mode needs the 26 Nov copy (an issued Curia story); lvrf_prodcopy holds none"; REACHED_TALLY=1; exit 3; }
fi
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
CURIA="$(q "SELECT id FROM institutions WHERE name = 'Curia' AND deleted_at IS NULL AND superseded_by_id IS NULL")"

if [ "$MODE" = story ]; then
  step "3. Story mode: for every run in Curia's issued story, the value case's errata lines are byte-equal to the story's"
  q "SELECT payload FROM story_records WHERE institution_id = '$CURIA' AND audience = 'internal' AND withdrawn_at IS NULL ORDER BY issued_at DESC LIMIT 1" > "$W/issued.json"
  [ "$(get "/api/institutions/$CURIA/story-draft?audience=internal" "$W/draft.json")" = "200" ] && ok "the story draft (internal) read" || bad "story draft: $(head -c 300 "$W/draft.json")"
  node - "$W/issued.json" "$W/draft.json" "$BASE" "$S" <<'JS' | lines_of
const fs = require('fs');
const [issuedF, draftF, base, s] = process.argv.slice(2);
const issued = JSON.parse(fs.readFileSync(issuedF, 'utf8')), draft = JSON.parse(fs.readFileSync(draftF, 'utf8')).payload;
const runsOf = (p) => new Map(p.engagements.flatMap((e) => e.runs).map((r) => [r.id, r.errata.map((x) => ({ id: x.id, kind: x.kind, line: x.line }))]));
const I = runsOf(issued), D = runsOf(draft);
(async () => {
  const bad = []; const kinds = new Set(); let n = 0, withErr = 0;
  for (const [id, errata] of I) {
    const b = await (await fetch(`${base}/api/value-runs/${id}/case`, { headers: { 'x-actor-person-id': s } })).json();
    const c = b.errata.map((x) => ({ id: x.id, kind: x.kind, line: x.line }));
    if (JSON.stringify(c) !== JSON.stringify(errata)) bad.push(`${id} issued: ${JSON.stringify(c).slice(0, 200)} vs ${JSON.stringify(errata).slice(0, 200)}`);
    if (JSON.stringify(c) !== JSON.stringify(D.get(id) ?? null)) bad.push(`${id} draft differs`);
    c.forEach((x) => kinds.add(x.kind)); n++; if (c.length) withErr++;
  }
  console.log(`${bad.length || !n ? 'FAIL' : 'PASS'}  story: for all ${n} runs in Curia's issued story (${withErr} with errata), the value case's errata lines are byte-equal to the issued story's and the draft's, in order${bad.length ? ' — ' + bad.slice(0, 3).join(' | ') : ''}`);
  console.log(`${kinds.has('misstated_finding') ? 'PASS' : 'FAIL'}  story: misstated_finding among them (kinds: ${[...kinds].sort().join(', ')})`);
})();
JS
  echo
  PASS="$(grep -c P "$TALLY_FILE" || true)"; FAIL="$(grep -c F "$TALLY_FILE" || true)"; rm -f "$TALLY_FILE"
  echo "==> ${PASS} passed, ${FAIL} failed"
  REACHED_TALLY=1
  [ "$FAIL" = "0" ]
  exit $?
fi

step "3. One current erratum superseded through its route; then only its successor shows"
# A current link-correction erratum whose evidence's current link is the one it records, on a locked run.
read -r OLD_E OLD_RUN OLD_EV <<<"$(q "SELECT x.id, x.value_run_id, x.evidence_id FROM run_errata x JOIN value_runs r ON r.id = x.value_run_id
  WHERE x.kind = 'link_correction' AND r.tenant_id = '$TENANT' AND r.locked_at IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)
    AND EXISTS (SELECT 1 FROM value_outcome_evidence l WHERE l.value_outcome_id = x.value_outcome_id AND l.evidence_id = x.evidence_id
                  AND l.withdrawn_at IS NULL AND l.supports = x.corrected_to_supports)
  ORDER BY x.recorded_at, x.id LIMIT 1" | tr '|' ' ')"
[ -n "${OLD_E:-}" ] && ok "a current link-correction erratum to supersede: ${OLD_E:0:8} on run ${OLD_RUN:0:8}" || { bad "no link-correction erratum to supersede"; exit 1; }
CODE="$(post "/api/value-runs/$OLD_RUN/errata" "$(J evidence_id "$OLD_EV" what_was_wrong '§41 verification: the run sealed this link as it was before its correction.' what_is_right 'The corrected link, as recorded; the sealed score is unchanged.' reason '§41 verification on a throwaway clone: a successor erratum.' supersedes_erratum_id "$OLD_E" supersession_reason 'Restated so the case shows only the successor (fixture).')")"
NEW_E="$(node -e "try{console.log(require('$W/r.json').erratum_id??'')}catch{console.log('')}")"
[ "$CODE" = "201" ] && [ -n "$NEW_E" ] && ok "the steward supersedes it, by route on the clone (not proven through the page): ${NEW_E:0:8}" || { bad "supersede -> $CODE $(cat "$W/r.json")"; exit 1; }
[ "$(get "/api/value-runs/$OLD_RUN/case" "$W/old.json")" = "200" ] && node -e "const b=require('$W/old.json');const ids=b.errata.map(x=>x.id);process.exit(ids.includes('$NEW_E')&&!ids.includes('$OLD_E')?0:1)" \
  && ok "  ...the case shows the successor, not the superseded erratum" || bad "  ...case errata: $(head -c 400 "$W/old.json")"

step "4. The CFO fixture: shown under the CFO lens; then a link-correction erratum; then refused with current_errata"
. scripts/lib/s3_cfo_fixture.sh
cfo_fixture 2> "$W/fixture.err" && ok "the CFO fixture, by route on the clone: run ${FX_RUN:0:8} (Northwind Fabrication (fictional))" || { bad "fixture: $(cat "$W/fixture.err")"; exit 1; }
[ "$(get "/api/value-runs/$FX_RUN/case?lens=cfo" "$W/fx0.json")" = "200" ] && node -e "const b=require('$W/fx0.json');process.exit(b.cfo&&b.cfo.refused===false&&b.errata.length===0?0:1)" \
  && ok "  ...shown under the CFO lens, with no errata (route)" || bad "  ...before its erratum: $(head -c 400 "$W/fx0.json")"
OC="$(q "SELECT payload->>'valueOutcomeId' FROM value_runs WHERE id = '$FX_RUN'")"
EV_A="$(q "SELECT l.evidence_id FROM value_outcome_evidence l WHERE l.value_outcome_id = '$OC' AND l.supports = 'actual' AND l.withdrawn_at IS NULL")"
CODE="$(post "/api/value-outcomes/$OC/evidence/$EV_A/correct-support" '{"supports":"impact_basis","reason":"§41 verification on a throwaway clone: the link corrected so the run can carry an erratum."}')"
[ "$CODE" = "201" ] && ok "  ...the actual's link corrected to the impact basis, by route (not proven through the page)" || bad "  ...correct-support -> $CODE $(cat "$W/r.json")"
CODE="$(post "/api/value-runs/$FX_RUN/errata" "$(J evidence_id "$EV_A" what_was_wrong 'The run sealed the export as support for the actual.' what_is_right 'It supports the impact basis, as the corrected link records.' reason '§41 verification on a throwaway clone: an erratum on a CFO-shown run.')")"
FX_E="$(node -e "try{console.log(require('$W/r.json').erratum_id??'')}catch{console.log('')}")"
[ "$CODE" = "201" ] && ok "  ...a link-correction erratum recorded on its run through POST /api/value-runs/:runId/errata as the steward, by route (not proven through the page)" || bad "  ...erratum -> $CODE $(cat "$W/r.json")"
cfo_check() {  # prints PASS/FAIL: the fixture refused under the CFO lens with current_errata and its D4 ask; the general lens shows the erratum
  local c1 c2
  c1="$(get "/api/value-runs/$FX_RUN/case?lens=cfo" "$W/fx1.json")"; c2="$(get "/api/value-runs/$FX_RUN/case" "$W/fx2.json")"
  node - "$W/fx1.json" "$W/fx2.json" "$c1$c2" "$FX_E" <<'JS'
const [f1, f2, codes, e] = process.argv.slice(2);
const a = JSON.parse(require('fs').readFileSync(f1, 'utf8')), g = JSON.parse(require('fs').readFileSync(f2, 'utf8'));
const ask = (a.cfo?.reasons ?? []).find((x) => x.code === 'current_errata');
const need = 'A new run, sealed after this run’s errata, so the CFO lens shows a score with no errata standing against it.';
const question = 'This is ours to fix before the review: can the corrected record be sealed in a new run?';
const okC = codes === '200200' && a.cfo?.refused === true && !!ask && ask.need === need && ask.question === question;
console.log(`${okC ? 'PASS' : 'FAIL'}  cfo: refused under the CFO lens with current_errata and its ask, as reworded by Brad (D4)${okC ? '' : ' — ' + JSON.stringify(a.cfo?.reasons ?? a).slice(0, 400)}`);
const okG = g.errata?.length === 1 && g.errata[0].id === e && g.errata[0].kind === 'link_correction' && g.cfo === null;
console.log(`${okG ? 'PASS' : 'FAIL'}  cfo: the general lens shows the case with its erratum${okG ? '' : ' — ' + JSON.stringify(g.errata)}`);
JS
}
cfo_check | lines_of

step "5. The route against SQL, every run"
routecheck route | lines_of

step "6. The expectations, from SQL"
q "WITH runs AS (SELECT r.*, ($SQL_ERRATA) AS errata FROM value_runs r WHERE r.deleted_at IS NULL AND r.tenant_id = '$TENANT'),
     -- Curia holds two run 1s (the reference engagement's and the lot-acceptance engagement's, its current one, whose
     -- run 1 is the case printed this week); each run number is taken from the newest engagement that has it.
     cur AS (SELECT * FROM (SELECT r.*, row_number() OVER (PARTITION BY r.run_number ORDER BY e.created_at DESC) AS k
               FROM runs r JOIN engagements e ON e.id = r.engagement_id WHERE e.institution_id = '$CURIA') z WHERE k = 1),
     c AS (SELECT * FROM (VALUES ('curia_run1_general', 1, 'general'), ('curia_run1_cfo', 1, 'cfo'), ('curia_run13_general', 13, 'general'), ('curia_run13_cfo', 13, 'cfo')) v(label, rn, lens))
   SELECT json_build_object(
     'cases', (SELECT json_agg(x ORDER BY o) FROM (
        SELECT 1 AS o, json_build_object('label', c.label, 'id', cur.id, 'lens', c.lens, 'errata', cur.errata, 'hash', cur.payload_hash, 'rn', cur.run_number) AS x
          FROM c JOIN cur ON cur.run_number = c.rn
        UNION ALL SELECT 2, json_build_object('label', 'fixture_cfo', 'id', r.id, 'lens', 'cfo', 'errata', r.errata, 'hash', r.payload_hash, 'rn', r.run_number) FROM runs r WHERE r.id = '$FX_RUN'
        UNION ALL SELECT 3, json_build_object('label', 'fixture_general', 'id', r.id, 'lens', 'general', 'errata', r.errata, 'hash', r.payload_hash, 'rn', r.run_number) FROM runs r WHERE r.id = '$FX_RUN'
        UNION ALL SELECT 4, json_build_object('label', 'none_general', 'id', r.id, 'lens', 'general', 'errata', r.errata, 'hash', r.payload_hash, 'rn', r.run_number)
          FROM (SELECT * FROM runs r WHERE json_array_length(r.errata) = 0 AND r.locked_at IS NOT NULL AND r.id <> '$FX_RUN' ORDER BY r.walked_at DESC LIMIT 1) r) y),
     'fixture', '$FX_RUN',
     'wide', (SELECT json_build_object('id', r.id, 'n', json_array_length(r.errata)) FROM runs r WHERE json_array_length(r.errata) >= 3
               ORDER BY length(r.errata::text) DESC LIMIT 1))" > "$W/exp.json"
node -e "const e=require('$W/exp.json');for(const c of e.cases)console.log('   ',c.label,c.id.slice(0,8),'run',c.rn,c.errata.length,'errata:',c.errata.map(x=>x.kind).join(','));console.log('    wide:',e.wide&&e.wide.id.slice(0,8),e.wide&&e.wide.n)"
node -e "const e=require('$W/exp.json');const L=e.cases.map(c=>c.label).sort().join();process.exit(e.cases.length===7&&L==='curia_run13_cfo,curia_run13_general,curia_run1_cfo,curia_run1_general,fixture_cfo,fixture_general,none_general'&&e.cases.find(c=>c.label==='curia_run13_general').errata.length>=3&&e.wide?0:1)" \
  && ok "expectations read from SQL: seven cases (Curia runs 1 and 13 under both lenses, the fixture under both, a run with none) and a run with three or more errata" || { bad "expectations: $(head -c 600 "$W/exp.json")"; exit 1; }
cp "$W/exp.json" "$OUT/exp.json"
node -e "const e=require('$W/exp.json');const one=(l)=>({...e,cases:e.cases.filter(c=>c.label===l)});require('fs').writeFileSync('$W/exp_c13.json',JSON.stringify(one('curia_run13_general')));require('fs').writeFileSync('$W/exp_fx.json',JSON.stringify(one('fixture_cfo')))"

step "7. The walk: each case on screen, printed by its Print button and by the browser's print; the widths"
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
PR0="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
walk cases,widths errata "$W/w1.log"; cp "$W/w1.log" "$OUT/w1.log"; tally "$W/w1.log"
cover "$W/w1.log" 'curia_run1_general: the value case loads' 'curia_run1_cfo: no current_errata among the CFO reasons' 'curia_run13_general: "Errata on this run"' \
  'curia_run13_cfo: refused under the CFO lens' 'fixture_cfo: refused under the CFO lens' 'fixture_general: on screen' 'none_general: no errata line and no list' \
  "the browser's print names no print request" 'under print media the print header carries the errata line' 'widths @390' 'widths @1024' 'widths @1250' 'widths @1440'
PR1="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
NC="$(node -e "console.log(require('$W/exp.json').cases.length)")"
[ "$((PR1 - PR0))" = "$NC" ] && ok "  ...each Print button recorded one print request ($NC), and the browser's print none" || bad "  ...print requests written: $((PR1 - PR0)), expected $NC"
node -e "const e=require('$W/exp.json');for(const c of e.cases)console.log([c.label,c.hash,c.rn,c.errata.length,[...new Set(c.errata.map(x=>x.kind))].join(',')].join(' '))" > "$W/cases.txt"
while read -r label hash rn ne kinds; do
  for how in button browser; do pdfcheck "$OUT/errata_${label}_${how}.pdf" "$hash" "$rn" "$ne" "$kinds" | lines_of; done
done < "$W/cases.txt"

step "7b. Refused with no customer ask (§41 finding F1): the vendor-only state, break EP, then the mixed state"
get "/api/value-runs/$FX_RUN/case?lens=cfo" "$W/fx3.json" > /dev/null
node -e "const b=require('$W/fx3.json');process.exit(b.asks.length===0&&b.cfo.refused&&JSON.stringify(b.cfo.reasons.map(r=>[r.code,r.ours]))==='[[\"current_errata\",true]]'?0:1)" \
  && ok "route: the fixture, no customer ask; its one CFO reason current_errata, marked ours" || bad "route: $(node -e "const b=require('$W/fx3.json');console.log(JSON.stringify({asks:b.asks,reasons:b.cfo&&b.cfo.reasons}))")"
node -e "require('fs').writeFileSync('$W/exp_ours.json',JSON.stringify({fixture:'$FX_RUN',nocust:'ours',n:1}))"
walk nocust nc1 "$W/nc1.log" "$W/exp_ours.json"; cp "$W/nc1.log" "$OUT/nc1.log"; tally "$W/nc1.log"
cover "$W/nc1.log" 'nocust_ours: the asks section reads' 'nocust_ours: followed by the vendor-side ask' "nocust_ours: the refusal box's last line" "nocust_ours: nowhere on the page"
# EP — the old pointer back.
edit "$PAGE" "{d.cfo!.reasons.length === 1 ? 'with' : 'each with'} the question that clears it.{d.asks.length > 0 && ' What would meet them is under “What we need from you: the asks”, below.'}</p>" "each with the question that clears it. What would meet them is under “What we need from you: the asks”, below.</p>"
edit "$PAGE" "data-testid=\"cfo-asks-pointer\">{oursOnly ? 'Nothing is needed from your side; what would meet it is ours to do.' : noAsks ? 'No ask is open with you; the reasons above say why.' : \`What" "data-testid=\"cfo-asks-pointer\">{\`What"
broke nocust ep "nowhere on the page a pointer|the refusal box's last line" 'EP: the old pointer back on a case with no customer ask' "$W/exp_ours.json"
restore "$PAGE"; control nocust ep_ctl EP "$W/exp_ours.json"
CODE="$(post "/api/institutions/$FX_INST/reference-example" "$(J kind demonstration source_citation '§41 verification fixture (fictional).' note '§41 F1 verification on a throwaway clone: a customer-side CFO reason with no customer ask.')")"
[ "$CODE" = "201" ] && ok "the steward marks the fixture's account a reference example, by route on the clone (not proven through the page)" || bad "mark -> $CODE $(cat "$W/r.json")"
get "/api/value-runs/$FX_RUN/case?lens=cfo" "$W/fx4.json" > /dev/null
node -e "const b=require('$W/fx4.json');process.exit(b.asks.length===0&&b.cfo.refused&&JSON.stringify(b.cfo.reasons.map(r=>[r.code,r.ours]))==='[[\"reference_example\",false],[\"current_errata\",true]]'?0:1)" \
  && ok "route: the mixed state, no customer ask; reference_example (not ours) and current_errata (ours)" || bad "route: $(node -e "const b=require('$W/fx4.json');console.log(JSON.stringify({asks:b.asks,reasons:b.cfo&&b.cfo.reasons}))")"
node -e "require('fs').writeFileSync('$W/exp_mixed.json',JSON.stringify({fixture:'$FX_RUN',nocust:'mixed',n:2}))"
walk nocust nc2 "$W/nc2.log" "$W/exp_mixed.json"; cp "$W/nc2.log" "$OUT/nc2.log"; tally "$W/nc2.log"
cover "$W/nc2.log" 'nocust_mixed: the asks section reads' 'nocust_mixed: a customer-side reason' "nocust_mixed: the refusal box's last line" "nocust_mixed: nowhere on the page"
FXH="$(q "SELECT payload_hash FROM value_runs WHERE id = '$FX_RUN'")"
for f in nc1_nocust_ours nc2_nocust_mixed; do for how in button browser; do pdfcheck "$OUT/${f}_${how}.pdf" "$FXH" 1 1 link_correction | lines_of; done; done
for f in nc1_nocust_ours nc2_nocust_mixed; do pdftotext "$OUT/${f}_button.pdf" - | tr -s ' \n' ' ' | has -E 'the 0 asks|What would meet them is under' && bad "$f: a pointer to asks that don't exist, in the PDF" || ok "$f: no pointer to asks that don't exist, in the PDF"; done

step "8. Deliberate breaks, each caught, then restored with its control"
# EB — the errata line taken out of the print header (and so off every printed page): the screen keeps it.
edit "$PAGE" 'border-b border-warning px-1 py-1 font-mono text-warning [overflow-wrap:anywhere]" data-testid="banner-errata"' 'border-b border-warning px-1 py-1 font-mono text-warning [overflow-wrap:anywhere] print:hidden" data-testid="banner-errata"'
broke cases eb 'under print media the print header carries the errata line' 'EB: the errata line taken out of the print header' "$W/exp_c13.json"
D="$(pdfcheck "$OUT/eb_curia_run13_general_button.pdf" "$(sed -n 's/^curia_run13_general \([0-9a-f]*\) .*/\1/p' "$W/cases.txt")" 13 "$(awk '$1=="curia_run13_general"{print $4}' "$W/cases.txt")" "$(awk '$1=="curia_run13_general"{print $5}' "$W/cases.txt")" | grep 'errata line' || true)"
case "$D" in FAIL*) ok "  ...and the PDF's page check fails too: ${D#FAIL  }" ;; *) bad "  ...EB not caught on the PDF: $D" ;; esac
restore "$PAGE"; control cases eb_ctl EB "$W/exp_c13.json"
# EM — a plain sentence missing.
edit "$PAGE" '{ERRATUM_MEANING[x.kind] && <span className="block text-[12.5px] text-ink" data-testid="case-erratum-meaning">' '{false && <span className="block text-[12.5px] text-ink" data-testid="case-erratum-meaning">'
broke cases em '"Errata on this run": each line with its plain sentence' 'EM: the plain sentences missing' "$W/exp_c13.json"
restore "$PAGE"; control cases em_ctl EM "$W/exp_c13.json"
# ES — the superseded filter removed: the superseded erratum shows again (the route; a server restart).
edit "$ROUTE" "WHERE x.value_run_id = \$1 AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)" "WHERE x.value_run_id = \$1"
restart_server
D="$(routecheck es)"; case "$D" in FAIL*) ok "ES: the superseded filter removed → caught: $(echo "$D" | cut -c1-200)" ;; *) bad "ES: not caught: $D" ;; esac
restore "$ROUTE"; restart_server; routecheck es_ctl | lines_of
# EO — the order reversed.
edit "$ROUTE" "ORDER BY x.recorded_at, x.kind, x.id\`, [r.id]);" "ORDER BY x.recorded_at DESC, x.kind DESC, x.id DESC\`, [r.id]);"
restart_server
D="$(routecheck eo)"; case "$D" in FAIL*) ok "EO: the order reversed → caught: $(echo "$D" | cut -c1-200)" ;; *) bad "EO: not caught: $D" ;; esac
restore "$ROUTE"; restart_server; routecheck eo_ctl | lines_of
# EC — the CFO lens's current_errata reason removed: the fixture shown under the CFO lens with its erratum standing.
edit "$ROUTE" "        if (errata.length > 0) reasons.push('current_errata');" ""
restart_server
D="$(cfo_check | head -1)"; case "$D" in FAIL*) ok "EC: the CFO errata reason removed → caught: $(echo "$D" | cut -c1-200)" ;; *) bad "EC: not caught: $D" ;; esac
broke cases ec 'fixture_cfo: refused under the CFO lens' '  ...and the walk catches it on the page' "$W/exp_fx.json"
restore "$ROUTE"; restart_server; cfo_check | lines_of; control cases ec_ctl EC "$W/exp_fx.json"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
echo "  out: $OUT"

echo
PASS="$(grep -c P "$TALLY_FILE" || true)"; FAIL="$(grep -c F "$TALLY_FILE" || true)"; rm -f "$TALLY_FILE"
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
