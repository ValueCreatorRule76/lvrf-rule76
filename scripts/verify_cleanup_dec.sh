#!/usr/bin/env bash
#
# §42 (3.1 cleanup; LVRF_PLAN §42, approved by Brad, 8 Dec 2026, D1–D3 as recommended). Local verification.
#
#   ./scripts/verify_cleanup_dec.sh [out_dir]           on the 14 Nov copy (lvrf_prodcopy restored from it)
#   ./scripts/verify_cleanup_dec.sh --story [out_dir]   story mode, on the 26 Nov copy (lvrf-pre-os-20261126T161631Z.dump)
#
# Clones `lvrf_prodcopy` to `lvrf_verifycleanupdec` with make_clone, migrated and hardened, dropped on exit. The steward
# signs in THROUGH THE PAGE (a fixture credential on the clone only); the walk is scripts/lib/cleanup_dec_walk.mjs.
# Expectations come from SQL, apart from the client.
#
# What it checks (the plan's items): 1 Accounts home's erratum lines with their sentences; 2 its band, "No live customer
# accounts yet"; 3 W7's erratum lines with their sentences; 4 the record line's "printed" on the line of its date (the
# value case by its Print button and by the browser's print, the story one page and full, the point of view); 5 (D1) the
# one-page story's ledger keeps its sealed numbers and says where the left-out ones are; 6 (D2) a run with two or more
# current errata prints them briefly on page one and in full at the end, and a run with one prints page one as main does
# (compared with main's client, built from a worktree of main and served against the same clone).
#
# Acts on the clone, by route as the clone's steward (the actor header, which only this throwaway server accepts), and
# so NOT PROVEN THROUGH THE PAGE: in default mode Curia's internal story is issued (the 14 Nov copy holds none). The
# value case's Print button writes one print request on the clone per print; the browser's print writes nothing.
#
# DELIBERATE BREAKS, each caught, then restored byte-identical (cmp; the EXIT trap too) with its control passing again:
#   AS  Accounts home's sentence removed                            client, the walk (home)
#   WS  W7's sentence removed                                       client, the walk (w7)
#   AW  "engagements" back in the band                              client, the walk (home)
#   RP  the "printed"/date joiner removed                           client, the PDFs (where the line would break there)
#   LG  the one-page ledger's gap rows removed                      client, the walk (story)
#   RE  two or more errata back in full on page one                 client, the walk (run) and the PDF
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

VERIFY_DB=lvrf_verifycleanupdec
VERIFY_URL="${LOCAL_URL%/*}/${VERIFY_DB}"
PORT=3414; VITE_PORT=5414; CDP_PORT=9524
BASE="http://127.0.0.1:${PORT}"
# Its real path (pwd -P): the port stops match a process by the directory in its command line.
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_cleanupdec.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
HOME_PAGE=client/src/pages/AccountsIndexPage.tsx; WALK7=client/src/components/OutsideInWalk.tsx; WAR=client/src/pages/WarRoomPage.tsx
PTEXT=client/src/components/print/printText.ts; STORY=client/src/pages/StoryPage.tsx; WB=client/src/components/workbench/Workbench.tsx
EDITED=("$HOME_PAGE" "$WALK7" "$WAR" "$PTEXT" "$STORY" "$WB")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
PASS=0; FAIL=0; CHROME_PID=""; MAINWT=""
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
  [ -n "$MAINWT" ] && git worktree remove --force "$MAINWT" 2>/dev/null || true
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
post() {  # PATH BODY — POST as the steward; the body in $W/r.json; prints the status
  curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "x-actor-person-id: $S" -d "$2" "$BASE$1"
}
walk() {  # SECTIONS TAG LOG [EXP] [VITE_PORT]
  VITE_PORT="${5:-$VITE_PORT}" CDP_PORT="$CDP_PORT" OUT="$OUT" S_EMAIL="$S_EMAIL" PW="$PW" EXP="${4:-$W/exp.json}" TAG="$2" node scripts/lib/cleanup_dec_walk.mjs "$1" > "$3" 2>&1 \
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
  grep -Eq "^FAIL  $2: .*($3)" "$W/$2.log" && ok "$4 → caught: $(grep -m1 -E "^FAIL  $2: .*($3)" "$W/$2.log" | cut -c1-160)" || bad "$4: not caught: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
control() {  # SECTIONS TAG LABEL — the same walk after the restore must pass every check
  sleep 4; walk "$1" "$2" "$W/$2.log"; cp "$W/$2.log" "$OUT/$2.log"
  { ! grep -q '^FAIL' "$W/$2.log" && grep -q '^DONE' "$W/$2.log"; } && ok "$3: control passes after the restore ($(grep -c '^PASS' "$W/$2.log") checks)" || bad "$3: control: $(grep -m3 '^FAIL' "$W/$2.log" | tr '\n' ' ')"
}
lines_of() { while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; *) echo "$line" ;; esac; done; }
# A PDF's record line, page by page (item 4): "printed" (or "Printed") never ends a text line, and on every page where
# it appears its date follows on the same line; no date broken at a hyphen (§40). Prints PASS/FAIL lines.
recordcheck() {  # PDF
  [ -s "$1" ] || { echo "FAIL  $(basename "$1"): no PDF was printed"; return 0; }
  python3 -I - "$1" <<'PY'
import sys, subprocess, re
pdf = sys.argv[1]; name = pdf.split('/')[-1]
pages = int(re.search(r'Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout).group(1))
alone, nodate, broken, seen = [], [], [], 0
for p in range(1, pages + 1):
    t = subprocess.run(['pdftotext', '-f', str(p), '-l', str(p), '-layout', pdf, '-'], capture_output=True, text=True).stdout.replace('⁠', '').replace(' ', ' ')
    ls = t.split('\n')
    if any(re.search(r'\b[Pp]rinted\s*$', l) for l in ls): alone.append(p)
    # pdftotext may set spaces inside a date's digits ("2026-1 2-0 8"): the line is read with its whitespace removed.
    rec = [l for l in ls if re.search(r'[Pp]rinted(\d{4}-\d{2}-\d{2}|\d{1,2}[A-Z][a-z]{2}\d{4})', re.sub(r'\s+', '', l))]
    if rec: seen += 1
    else: nodate.append(p)
    if any(re.search(r'\b\d{4}-(\d{2}-)?\s*$', l) for l in ls): broken.append(p)
def out(c, m): print(('PASS' if c else 'FAIL') + f'  {name}: {m}')
out(not alone, f'"printed" never ends a line, on any of its {pages} pages' + (f' — it does on {alone}' if alone else ''))
out(not nodate, f'"printed" and its date on one line on every page ({seen} of {pages})' + (f' — not on {nodate}' if nodate else ''))
out(not broken, 'no date broken at a hyphen' + (f' — on {broken}' if broken else ''))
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
HASHES="SELECT string_agg(id || ':' || payload_hash || ':' || (payload_hash = encode(sha256(convert_to(payload::text, 'UTF8')), 'hex'))::text, ',' ORDER BY id) FROM story_records"
H0="$(q "$HASHES")"

step "2b. The client and the browser"
(cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
curl -s -o /dev/null "http://localhost:$VITE_PORT/" && curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" \
  && ok "the client ($VITE_PORT) and Chrome ($CDP_PORT) answer" || bad "the client or Chrome did not answer: $(tail -3 "$W/vite.log" | tr '\n' ' ')"   # §45 item 4: this section printed no check

if [ "$MODE" != story ]; then
  step "3. One erratum: page one as main prints it (main's client from a worktree, against the same clone; before any act on it)"
  SINGLE="$(q "SELECT json_build_object('single', (SELECT json_build_object('id', r.id, 'rn', r.run_number) FROM value_runs r WHERE r.deleted_at IS NULL AND r.tenant_id = '$TENANT' AND r.locked_at IS NOT NULL AND (SELECT count(*) FROM run_errata x WHERE x.value_run_id = r.id AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)) = 1 ORDER BY r.walked_at DESC LIMIT 1), 'lines', '[]'::json)")"
  echo "$SINGLE" > "$W/exp_single.json"
  node -e "process.exit(require('$W/exp_single.json').single?0:1)" && ok "a run with one current erratum, from SQL: run $(node -e "console.log(require('$W/exp_single.json').single.rn)")" || { bad "no run with one current erratum"; exit 1; }
  walk single cleanup "$W/single.log" "$W/exp_single.json"; cp "$W/single.log" "$OUT/single.log"; tally "$W/single.log"
  MAINWT="$W/main"
  git worktree add -q --detach "$MAINWT" main && ln -s "$PWD/client/node_modules" "$MAINWT/client/node_modules" && ln -s "$PWD/node_modules" "$MAINWT/node_modules" \
    && ok "main's client in a worktree at $(git -C "$MAINWT" rev-parse --short HEAD)" || bad "main worktree"
  # Served on the same port as the branch's (the server's same-origin check names one origin): the branch's vite stops,
  # main's serves the walk, then the branch's starts again.
  stop_port "$VITE_PORT"; sleep 1
  (cd "$MAINWT/client" && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite_main.log" 2>&1 < /dev/null) &
  for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && break; sleep 0.5; done
  walk single main "$W/main.log" "$W/exp_single.json"; cp "$W/main.log" "$OUT/main.log"; tally "$W/main.log"
  cmp -s "$OUT/cleanup_single_pageone.json" "$OUT/main_single_pageone.json" \
    && ok "run $(node -e "console.log(require('$W/exp_single.json').single.rn)"), one erratum: page one and the print header byte-equal to main's ($(wc -c < "$OUT/main_single_pageone.json" | tr -d ' ') bytes)" \
    || bad "one erratum: page one differs from main's: $(diff <(tr ',' '\n' < "$OUT/main_single_pageone.json") <(tr ',' '\n' < "$OUT/cleanup_single_pageone.json") | head -6 | tr '\n' ' ')"
  stop_port "$VITE_PORT"; sleep 1; git worktree remove --force "$MAINWT" && MAINWT="" && ok "  ...main's worktree removed"
  (cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1 < /dev/null) &
  for _ in $(seq 1 60); do curl -s -o /dev/null "http://localhost:$VITE_PORT/" && break; sleep 0.5; done
fi

step "3b. The story to read"
if [ "$MODE" = story ]; then
  STORY_ID="$(q "SELECT id FROM story_records WHERE institution_id = '$CURIA' AND audience = 'internal' AND withdrawn_at IS NULL ORDER BY issued_at DESC LIMIT 1")"
  ok "Curia's issued story on the copy: ${STORY_ID:0:8}"
else
  # The 14 Nov copy predates the misstated-findings batch (recorded on prod on 26 Nov) that gave Curia run 1, its
  # current engagement's run and so W7's, its errata: the steward records it here, dry-run count then one confirmation.
  curl -s -o "$W/mf.json" -H "x-actor-person-id: $S" "$BASE/api/errata/misstated-findings"
  MF="$(node -e "console.log(require('$W/mf.json').count ?? 0)")"
  CODE="$(post "/api/errata/misstated-findings" "{\"expected_count\":$MF,\"reason\":\"§42 verification on a throwaway clone: the batch prod recorded on 26 Nov, so W7 shows errata.\"}")"
  [ "$MF" -ge 1 ] && [ "$CODE" = "201" ] && ok "the misstated-findings batch ($MF errata) recorded by the steward, by route on the clone (not proven through the page)" || { bad "misstated batch ($MF) -> $CODE $(cat "$W/r.json")"; exit 1; }
  CODE="$(post "/api/institutions/$CURIA/stories" '{"audience":"internal"}')"
  STORY_ID="$(node -e "try{console.log(require('$W/r.json').id??'')}catch{console.log('')}")"
  [ "$CODE" = "201" ] && [ -n "$STORY_ID" ] && ok "Curia's internal story issued by the steward, by route on the clone (not proven through the page): ${STORY_ID:0:8}" || { bad "issue -> $CODE $(cat "$W/r.json")"; exit 1; }
  H0="$(q "$HASHES")"
fi

step "4. The expectations, from SQL"
# §44 item 2: a run's kinds in its erratum line's order (recorded_at, then kind), each at its first erratum.
KINDS="SELECT coalesce(json_agg(k ORDER BY f, k), '[]'::json) FROM (SELECT x.kind AS k, min(x.recorded_at) AS f FROM run_errata x WHERE x.value_run_id = r.id AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id) GROUP BY x.kind) g"
CUR="SELECT x.* FROM run_errata x WHERE x.value_run_id = r.id AND NOT EXISTS (SELECT 1 FROM run_errata s WHERE s.supersedes_id = x.id)"
q "WITH runs AS (SELECT r.*, (SELECT count(*) FROM ($CUR) c) AS ne FROM value_runs r WHERE r.deleted_at IS NULL AND r.tenant_id = '$TENANT'),
     -- Curia holds two run 1s; each run number is taken from its newest engagement (as §41's check does).
     cur AS (SELECT * FROM (SELECT r.*, row_number() OVER (PARTITION BY r.run_number ORDER BY e.created_at DESC) AS k
               FROM runs r JOIN engagements e ON e.id = r.engagement_id WHERE e.institution_id = '$CURIA') z WHERE k = 1)
   SELECT json_build_object(
     'curia', '$CURIA', 'story', '$STORY_ID',
     'lines', (SELECT json_agg(DISTINCT jsonb_build_object('line', lvrf_run_erratum_line(r.id), 'kinds', ($KINDS)::jsonb)) FROM runs r WHERE lvrf_run_erratum_line(r.id) IS NOT NULL),
     'run1', (SELECT id FROM cur WHERE run_number = 1),
     'ledger', (SELECT json_agg((l->>'n')::int ORDER BY (l->>'n')::int) FROM story_records s, jsonb_array_elements(s.payload->'ledger') l WHERE s.id = '$STORY_ID'),
     'run13', (SELECT json_build_object('id', r.id, 'rn', r.run_number, 'errata', (SELECT json_agg(json_build_object('kind', c.kind, 'line', regexp_replace(lvrf_erratum_line(c.id), '^erratum: ', ''), 'right', c.what_is_right)
                 ORDER BY c.recorded_at, c.kind, c.id) FROM ($CUR) c)) FROM cur r WHERE r.ne >= 2 ORDER BY (r.run_number = 13) DESC, r.ne DESC, r.run_number DESC LIMIT 1),
     'single', (SELECT json_build_object('id', r.id, 'rn', r.run_number) FROM runs r WHERE r.ne = 1 AND r.locked_at IS NOT NULL ORDER BY r.walked_at DESC LIMIT 1))" > "$W/exp.json"
node -e "const e=require('$W/exp.json');console.log('    lines',e.lines.length,'· run1',(e.run1||'').slice(0,8),'· run13',e.run13&&e.run13.rn,e.run13&&e.run13.errata.length,'errata · single',e.single&&e.single.id.slice(0,8),'· ledger',e.ledger&&e.ledger.length)"
node -e "const e=require('$W/exp.json');const L=new Map();for(const x of e.lines){if(L.has(x.line)&&JSON.stringify(L.get(x.line))!==JSON.stringify(x.kinds))process.exit(2);L.set(x.line,x.kinds)}process.exit(e.lines.length&&e.run1&&e.run13&&e.ledger&&e.ledger.length?0:1)" \
  && ok "expectations read from SQL: every erratum line and its kinds (one meaning per line), Curia run 1, a run with two or more errata (run $(node -e "console.log(require('$W/exp.json').run13.rn)")), the story's sealed ledger" \
  || { bad "expectations: $(head -c 600 "$W/exp.json")"; exit 1; }
cp "$W/exp.json" "$OUT/exp.json"
R13H="$(q "SELECT payload_hash FROM value_runs WHERE id = '$(node -e "console.log(require('$W/exp.json').run13.id)")'")"

step "5. The walk"
PR0="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
if [ "$MODE" = story ]; then SECTIONS=story,home,w7; else SECTIONS=home,w7,widths,case,pov,story,run; fi
walk "$SECTIONS" cleanup "$W/w1.log"; cp "$W/w1.log" "$OUT/w1.log"; tally "$W/w1.log"
if [ "$MODE" = story ]; then
  cover "$W/w1.log" 'story: the ledger' 'story: every ledger reference' 'row(s) say where the left-out numbers are' 'story: the full story lists all' 'home: each of its' 'home: the band reads' 'w7: each of its'
else
  cover "$W/w1.log" 'home: each of its' 'home: the band reads' 'w7: each of its' 'widths @390' 'widths @1024' 'widths @1250' 'widths @1440' \
    'case: printed by its Print button' "case: the browser's print" "pov: Curia's point of view" 'story: the ledger' 'row(s) say where the left-out numbers are' \
    'run: page one carries' 'run: "Errata, in full"' 'run: the print header says'
  PR1="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
  [ "$((PR1 - PR0))" = 1 ] && ok "  ...the value case's Print button recorded one print request; the browser's print, the story and the point of view none" || bad "  ...print requests written: $((PR1 - PR0)), expected 1"
fi

step "6. The PDFs"
PDFS=(story_onepage story_full); [ "$MODE" = story ] || PDFS=(case_button case_browser pov story_onepage story_full)
for f in "${PDFS[@]}"; do recordcheck "$OUT/cleanup_$f.pdf" | lines_of; done
GAPS="$(node -e "console.log(require('$OUT/cleanup_story_gaps.json').map(t=>t.replace(/\s+/g,'')).join('\n'))")"
python3 -I - "$OUT/cleanup_story_onepage.pdf" "$OUT/cleanup_story_full.pdf" "$GAPS" <<'PY' | lines_of
import sys, subprocess, re
one, full, gaps = sys.argv[1], sys.argv[2], [g for g in sys.argv[3].split('\n') if g]
flat = lambda p: re.sub(r'\s+', '', subprocess.run(['pdftotext', p, '-'], capture_output=True, text=True).stdout.replace('⁠', '').replace(' ', ' '))
a, b = flat(one), flat(full)
print(('PASS' if gaps and all(g in a for g in gaps) else 'FAIL') + f'  story, one page, printed: each gap row in the PDF ({len(gaps)})')
print(('PASS' if not any('inthefullstory' in x for x in [b]) else 'FAIL') + '  story, full, printed: no gap row')
PY
if [ "$MODE" != story ]; then
  python3 -I - "$OUT/cleanup_run13.pdf" "$W/exp.json" "$R13H" <<'PY' | lines_of
import sys, subprocess, re, json
pdf, e, h = sys.argv[1], json.load(open(sys.argv[2])), sys.argv[3]
R = e['run13']; n = len(R['errata'])
pages = int(re.search(r'Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout).group(1))
txt = lambda p: subprocess.run(['pdftotext', '-f', str(p), '-l', str(p), pdf, '-'], capture_output=True, text=True).stdout
flat = lambda s: re.sub(r'\s+', '', s).lower()
p1 = flat(txt(1)); allf = flat(''.join(txt(p) for p in range(1, pages + 1)))
print(('PASS' if f'realizationrecord·run{R["rn"]}' in p1 and f'{n}errataonthisrun' in p1 else 'FAIL') + f'  run {R["rn"]} printed: page 1 carries the brief errata and the run itself begins there ({pages} pages)')
i = allf.find('errata,infull')
rights = [flat(x['right'])[:50] for x in R['errata']]  # a prefix: a page break (its header and footer) may split a full text
print(('PASS' if i > allf.find(f'realizationrecord·run{R["rn"]}') >= 0 and all(allf.find(r, i) > i for r in rights) and not any(r in p1 for r in rights) else 'FAIL')
      + f'  run {R["rn"]} printed: each of its {n} full texts after "Errata, in full", none on page 1')
print(('PASS' if all(h in flat(txt(p)) for p in range(1, pages + 1)) else 'FAIL') + f'  run {R["rn"]} printed: the full record hash on every page')
PY


  step "7. Deliberate breaks, each caught, then restored with its control"
  # AS — Accounts home's sentence removed.
  edit "$HOME_PAGE" '<ErratumMeaning kinds={kinds?.get(e.run.id)} />' ''
  broke home as 'home: each of its' 'AS: Accounts home'"'"'s sentence removed'
  restore "$HOME_PAGE"; control home as_ctl AS
  # WS — W7's sentence removed.
  edit "$WALK7" '<ErratumMeaning kinds={errataKinds?.get(r.id)} />' ''
  broke w7 ws 'w7: each of its' "WS: W7's sentence removed"
  restore "$WALK7"; control w7 ws_ctl WS
  # AW — "engagements" back in the band.
  edit "$WAR" "{compact ? 'No live customer accounts yet'" "{compact ? 'No live customer engagements yet'"
  broke home aw 'home: the band reads|engagements yet' 'AW: "engagements" back in the band'
  restore "$WAR"; control home aw_ctl AW
  # RP — "printed" parted from its date. §44 item 3 replaced §42's no-break space: the code breaks the record line into
  # rows at its " · " joints only. The break makes it break after "printed", so "printed" ends a row.
  edit "$PTEXT" "export function recordRows(lines: string[], maxPt: number): string[] {" "export function recordRows(lines: string[], maxPt: number): string[] { if (maxPt > 0) return lines.flatMap((l) => l.replace(/([Pp]rinted) /g, '\$1\\n').split('\\n'));"
  sleep 4; walk case,pov rp "$W/rp.log"; cp "$W/rp.log" "$OUT/rp.log"
  D="$(for f in case_button case_browser pov; do recordcheck "$OUT/rp_$f.pdf"; done | grep '^FAIL' | grep 'printed' || true)"
  [ -n "$D" ] && ok "RP: \"printed\" parted from its date → caught on the PDF: $(echo "$D" | head -1 | cut -c1-160)" \
    || bad "RP: not caught: no record line in these PDFs breaks after \"printed\""
  restore "$PTEXT"; walk case,pov rp_ctl "$W/rp_ctl.log"; cp "$W/rp_ctl.log" "$OUT/rp_ctl.log"
  C="$(for f in case_button case_browser pov; do recordcheck "$OUT/rp_ctl_$f.pdf"; done)"
  echo "$C" | has '^FAIL' && bad "RP: control: $(echo "$C" | grep '^FAIL' | head -2 | tr '\n' ' ')" || ok "RP: control passes after the restore ($(echo "$C" | grep -c '^PASS') PDF checks)"
  # LG — the one-page ledger's gap rows removed.
  edit "$STORY" "{ledgerRows().map((row) => row.kind === 'gap' ? (" "{ledgerRows().filter((row) => row.kind !== 'gap').map((row) => row.kind === 'gap' ? ("
  broke story lg 'the ledger.s rows cover its sealed numbers' 'LG: the gap rows removed'
  restore "$STORY"; control story lg_ctl LG
  # RE — two or more errata back in full on page one (C1b as before §42).
  edit "$WB" "const ERRATA_AT_END = 2;" "const ERRATA_AT_END = 99;"
  broke run re 'run: page one carries' 'RE: two or more errata back in full on page one'
  D="$(python3 -I -c "import subprocess,re,sys;t=re.sub(r'\s+','',subprocess.run(['pdftotext','-f','1','-l','1','$OUT/re_run13.pdf','-'],capture_output=True,text=True).stdout).lower();print('runonp1' if 'realizationrecord·run' in t else 'runnotonp1')")"
  [ "$D" = runnotonp1 ] && ok "  ...and on the PDF the run no longer begins on page 1" || bad "  ...RE on the PDF: the run still begins on page 1"
  restore "$WB"; control run re_ctl RE
  PR2="$(q "SELECT count(*) FROM record_documents WHERE kind = 'print_request'")"
  [ "$((PR2 - PR1))" = 2 ] && ok "  ...the breaks' two value case prints (RP and its control) recorded one print request each" || bad "  ...print requests in the breaks: $((PR2 - PR1)), expected 2"
fi

step "8. Every story's hash as sealed"
[ "$(q "$HASHES")" = "$H0" ] && ! q "$HASHES" | has ':false' && ok "every story's payload hash unchanged and recomputing to its payload ($(q "SELECT count(*) FROM story_records") stories)" || bad "story hashes: $(q "$HASHES")"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
echo "  out: $OUT"

echo
PASS="$(grep -c P "$TALLY_FILE" || true)"; FAIL="$(grep -c F "$TALLY_FILE" || true)"; rm -f "$TALLY_FILE"
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
