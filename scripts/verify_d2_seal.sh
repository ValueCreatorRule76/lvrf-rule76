#!/usr/bin/env bash
#
# §46 (D2, commit 2: what a new run seals, payloadVersion 6; LVRF_PLAN §46 items 7–11, D2–D4, D7) — Test 2. Local
# verification on throwaway clones only (rule 9); nothing here touches prod or the local lvrf.
#
#   ./scripts/verify_d2_seal.sh [out_dir]
#
# On BOTH dumps, the 18 Dec dump (lvrf-pre-s44-20261218T120604Z.dump, prod that morning) and the 14 Nov copy
# (lvrf_snapshot_20261114.dump), section 4's proofs that older runs read as today:
#   (a) md5(prosrc) of lvrf_case_chain and of every other function, main's state against the branch's: unchanged, but
#       for the stated changes (commit 2's lock guard; commit 1's five functions, named), and the added functions listed;
#   (b) every run's md5(payload::text) and payload_hash, before and after the migration: identical; check_run_hashes
#       recomputes every one on the branch's side;
#   (c) every GET over every row, main's server against the branch's (scripts/equivalence_gets.sh): every run's value
#       case, run page, snapshots, story and POV identical; any other difference only a key the branch adds (named);
#   (d) the rendered value case, run page and story for every run and story, main's client and server against the
#       branch's: identical, but for commit 1's declared line beside the story's Print;
#   (e) an unlocked v5 run produced on main's server, the copy then migrated: it locks on the branch; after an offering
#       gets a second version, the branch answers a v5 run's lock and its case as main does;
#   (f) lvrf_case_chain(outcome) for every outcome: the same bytes on both sides.
# On the 14 Nov copy, the branch's v6 seal:
#   V6  a v6 run seals case.measurement and the forward walk's ids (offering_id the current version, linked_offering_id
#       the row the link names); an offering given a second version after a v6 run is produced refuses that run's lock;
#   CD  Compounding by D4 (fixture runs by SQL, triggers off, on fixture engagements of the clone): two v6 runs on the
#       same date with different rows do not compound; different dates and rows compound; the same rows on different
#       dates do not; a v5 pair compounds as today;
#   SL  the verified case's status line on every printed page, US Letter and A4, of S3's verified fixture (a v6 run:
#       "on <date>"), and of a v5 copy of it (by SQL: "the date is not sealed in this run").
#
# DELIBERATE BREAKS, each caught, rolled back or restored byte-identical (cmp; the EXIT trap too), with its control:
#   G   the guard calls lvrf_case_chain_v6 for a v5 run: the v5 run's lock refused (caught by (e))
#   W   the walk stops at the linked row (lvrf_offering_head returns its argument): a run after the version seals the
#       old row
#   SL  the status line dropped from the printed pages (print:hidden)
#   CD  Compounding ignores the date
#
# Needs both dumps in ~/lvrf-backups; without them it stops before any check with exit 3 (not run).

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
. scripts/lib/hypothesis.sh
. scripts/lib/s3_cfo_fixture.sh
LOCAL_URL="$(grep '^DATABASE_URL=' .env | cut -d= -f2-)"
case "$LOCAL_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "REFUSING: .env is not localhost"; exit 1 ;; esac
case "$LOCAL_URL" in */lvrf) ;; *) echo "REFUSING: .env does not name lvrf"; exit 1 ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "REFUSING: Chrome not found"; exit 1; }
D18="$HOME/lvrf-backups/lvrf-pre-s44-20261218T120604Z.dump"; D14="$HOME/lvrf-backups/lvrf_snapshot_20261114.dump"
EXIT_NOT_RUN=3
[ -r "$D18" ] && [ -r "$D14" ] || { echo "not run: needs both dumps, $D18 and $D14"; exit "$EXIT_NOT_RUN"; }
git rev-parse --verify -q main > /dev/null || { echo "REFUSING: no main branch"; exit 1; }

API_A_PORT=3447; API_B_PORT=3448; VITE_A_PORT=5447; VITE_B_PORT=5448; CDP_PORT=9547
EQUIV_A_PORT=3449; EQUIV_B_PORT=3450
A_BASE="http://127.0.0.1:$API_A_PORT"; B_BASE="http://127.0.0.1:$API_B_PORT"
W="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lvrf_d2s.XXXXXX")" && pwd -P)"
OUT="${1:-$W/out}"; mkdir -p "$OUT"
CASEPAGE=client/src/pages/ValueCasePage.tsx; COMP=server/lib/story.ts
EDITED=("$CASEPAGE" "$COMP")
for f in "${EDITED[@]}"; do cp "$f" "$W/$(basename "$f").orig"; done
CLONES="lvrf_d2sa lvrf_d2sb lvrf_d2sca lvrf_d2scb lvrf_d2sce lvrf_equiva lvrf_equivb"
PASS=0; FAIL=0; CHROME_PID=""
step() { echo; echo "==> $*"; }
ok()   { PASS=$((PASS + 1)); echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL  $*"; }
cleanup() {
  stop_port "$API_A_PORT"; stop_port "$API_B_PORT"; stop_port "$VITE_A_PORT"; stop_port "$VITE_B_PORT"
  [ -n "$CHROME_PID" ] && kill "$CHROME_PID" 2>/dev/null || true
  for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" || { cp "$W/$(basename "$f").orig" "$f"; echo "  (EXIT trap restored $f)"; }; done
  [ -d "$W/main" ] && git worktree remove --force "$W/main" > /dev/null 2>&1 || true
  git worktree prune > /dev/null 2>&1 || true
  sleep 1; if [ -z "${KEEP_DB:-}" ]; then for d in $CLONES; do dropdb --if-exists "$d" 2>/dev/null || true; done; fi
  rm -rf "$W/chrome"
}
. scripts/lib/finish.sh
trap finish EXIT

DB=""   # the clone q() reads
q() { psql -X -At -v ON_ERROR_STOP=1 -d "$DB" -c "$1"; }
qa() { psql -X -At -v ON_ERROR_STOP=1 -d "$1" -c "$2"; }
J() { node -e 'const a=process.argv.slice(1);const o={};for(let i=0;i<a.length;i+=2){let v=a[i+1];try{if(/^[\[{]|^-?\d+(\.\d+)?$|^(true|false|null)$/.test(v))v=JSON.parse(v)}catch{}o[a[i]]=v}console.log(JSON.stringify(o))' "$@"; }
req() {  # BASE METHOD PATH [BODY] [ACTOR] — status in $CODE, body in $W/r.json (the verify header, on clones only)
  if [ "$2" = GET ]; then CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -H "x-actor-person-id: ${5:-$S}" "$1$3")"
  else CODE="$(curl -s -o "$W/r.json" -w '%{http_code}' -X POST -H 'content-type: application/json' -H "Origin: http://localhost:$(orig_port "${1##*:}")" -H "x-actor-person-id: ${5:-$S}" -d "$4" "$1$3")"; fi
}
rj() { node -e "const b=require('$W/r.json'); console.log($1)"; }
said() { node -e "try{const b=require('$W/r.json');console.log(b.message!==undefined?b.message:JSON.stringify(b))}catch{console.log('')}"; }
trig() { q "SELECT count(DISTINCT t.tgname) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal"; }
harden() {  # DB — this checkout's migrations as lvrf_migrate, then ownership.sql and hardening.sql (Gate B's steps)
  migrate_clone "$1" > "$W/migrate_$1.log" 2>&1 || return 1
  psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f db/ownership.sql > /dev/null 2>&1 && psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f db/hardening.sql > "$W/hard_$1.log" 2>&1
}
reharden() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f db/hardening.sql > "$W/hard2.log" 2>&1 && [ "$(trig)" = "253" ] && ok "  ...hardening.sql re-applied: every function as declared, 253 triggers" || bad "  ...re-harden: $(grep -m2 ERROR "$W/hard2.log")"; }
fnbreak() {  # FUNCTION OLD NEW — a hardening.sql function with one piece replaced, on $DB only
  python3 - "$W/fnbreak.sql" "$1" "$2" "$3" <<'PY'
import re, sys
out, name, a, b = sys.argv[1:5]
s = open('db/hardening.sql').read()
m = re.search(r"CREATE OR REPLACE FUNCTION " + name + r"\(.*?\n(?:END )?\$\$;\n", s, re.S)
fn = m.group(0); assert fn.count(a) == 1, a
open(out, 'w').write(fn.replace(a, b))
PY
  psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$W/fnbreak.sql" > /dev/null
}
edit() { local _tok; _tok="$(served_token "$1")"; python3 - "$1" "$2" "$3" <<'PY'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) == 1, (p, a, s.count(a)); open(p, 'w').write(s.replace(a, b))
PY
  local _rc=$?; [ "$_rc" = 0 ] || return "$_rc"
  served_wait "$1" "$_tok" || true
}
restore() { local _tok; _tok="$(served_token "$1")"; cp "$W/$(basename "$1").orig" "$1"; cmp -s "$W/$(basename "$1").orig" "$1" && ok "  ...$1 restored byte-identical" || bad "  ...$1 restore differs"; served_wait "$1" "$_tok" || true; }
start_api() {  # DIR DB PORT LOG — the server of DIR (main's worktree or this checkout) on DB
  # Its public origin is its own vite's: main's API answers main's client on $VITE_A_PORT, the branch's the branch's;
  # req() sends the origin of the API it calls (orig_port).
  (cd "$1" && LVRF_PUBLIC_ORIGIN="http://localhost:$(orig_port "$3")" NODE_ENV=development LVRF_ALLOW_ACTOR_HEADER=1 DATABASE_URL="${LOCAL_URL%/*}/$2" PORT="$3" npx tsx server/index.ts) < /dev/null > "$4" 2>&1 &
  for _ in $(seq 1 80); do curl -s -o /dev/null "http://127.0.0.1:$3/api/health" && return 0; sleep 0.5; done; return 1
}
orig_port() { [ "$1" = "$API_A_PORT" ] && echo "$VITE_A_PORT" || echo "$VITE_B_PORT"; }
credentials() {  # DB — the steward signs in on that clone with $PW
  qa "$1" "UPDATE person_credentials SET revoked_at = now() WHERE person_id = '$S' AND revoked_at IS NULL" > /dev/null
  qa "$1" "INSERT INTO person_credentials (person_id, password_hash, set_via) VALUES ('$S', '$PWHASH', 'verify')" > /dev/null
}
nonce() { node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"; }
SR="SET session_replication_role = replica"   # fixture rows by SQL, triggers and foreign keys off, on the clone only

step "1. Typecheck; main's worktree (the deployed code's server and client); Chrome"
(cd client && npx tsc -b) > "$W/tsc.log" 2>&1 && ok "client tsc -b" || bad "client tsc: $(head -5 "$W/tsc.log")"
npx tsc --noEmit -p tsconfig.json > "$W/tsc_s.log" 2>&1 && ok "server tsc" || bad "server tsc: $(head -5 "$W/tsc_s.log")"
git worktree add -q --detach "$W/main" main 2> /dev/null && ln -s "$PWD/node_modules" "$W/main/node_modules" && ln -s "$PWD/client/node_modules" "$W/main/client/node_modules" && cp .env .env.migrate "$W/main/" \
  && ok "main ($(git rev-parse --short main)) in a worktree, its server and client beside this checkout's" || { bad "main worktree"; exit 1; }
"$CHROME" --headless=new --remote-debugging-port="$CDP_PORT" --user-data-dir="$W/chrome" --no-first-run --window-size=1280,900 about:blank > /dev/null 2>&1 & CHROME_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && break; sleep 0.5; done
curl -s -o /dev/null "http://127.0.0.1:$CDP_PORT/json/version" && ok "Chrome on $CDP_PORT" || { bad "Chrome"; exit 1; }
TS="$(date +%s)"; PW="verification-password-$TS"
PWHASH="$(node -e "import('argon2').then(a=>a.default.hash(process.argv[1],{type:a.default.argon2id})).then(h=>console.log(h))" "$PW")"
(cd "$W/main/client" && LVRF_API_PROXY="$A_BASE" npx vite --port "$VITE_A_PORT" --strictPort > "$W/vite_a.log" 2>&1 < /dev/null) &
(cd client && LVRF_API_PROXY="$B_BASE" npx vite --port "$VITE_B_PORT" --strictPort > "$W/vite_b.log" 2>&1 < /dev/null) &
for _ in $(seq 1 80); do curl -s -o /dev/null "http://localhost:$VITE_A_PORT/" && curl -s -o /dev/null "http://localhost:$VITE_B_PORT/" && break; sleep 0.5; done
curl -s -o /dev/null "http://localhost:$VITE_A_PORT/" && curl -s -o /dev/null "http://localhost:$VITE_B_PORT/" && ok "vite: main's on $VITE_A_PORT (API $API_A_PORT), the branch's on $VITE_B_PORT (API $API_B_PORT)" || { bad "vite"; exit 1; }

# The functions the branch changes, by name (proof (a)): commit 2's lock guard; commit 1's five (§46 items 3, 5 and the new
# tables' act and tenant lists, and section 24's insert-only list, which names the three new tables).
STATED="lvrf_block_simulated_attestor() lvrf_customer_role_grant_guard() lvrf_governed_row_tenant(text,uuid) lvrf_ownership_violations() lvrf_require_act() lvrf_research_results_stamps() lvrf_run_case_current()"
ADDED_FNS="lvrf_case_chain_v6(uuid) lvrf_norm_text(text) lvrf_offering_head(uuid) lvrf_pack_basis_note_correction_guard() lvrf_research_result_note_correction_guard() lvrf_research_result_review_final() lvrf_role_granted_not_future() lvrf_story_print_request_guard()"

proofs() {  # DUMP LABEL — (a) to (f) on that dump
  local dump="$1" L="$2" rep runs n same diffs
  step "$L: (c) every GET, main's server against the branch's (equivalence_gets.sh; it keeps its two clones)"
  KEEP_CLONES=1 EQUIV_PORT_A="$EQUIV_A_PORT" EQUIV_PORT_B="$EQUIV_B_PORT" bash scripts/equivalence_gets.sh main "$dump" "$W/equiv_$L" > "$W/equiv_$L.log" 2>&1 \
    && ok "equivalence_gets.sh ran: $(tail -2 "$W/equiv_$L.log" | head -1)" || { bad "equivalence_gets.sh: $(tail -4 "$W/equiv_$L.log" | tr '\n' ' ')"; return 1; }
  cp "$W/equiv_$L.log" "$OUT/equiv_$L.log"; rep="$W/equiv_$L/report.txt"; cp "$rep" "$OUT/equiv_$L.report.txt"
  runs="$(grep -E ' /api/(value-runs|stories|institutions/[^/ ]+/(story|stories|pov)|engagements/[^/ ]+/snapshots)' "$rep" || true)"
  n="$(printf '%s\n' "$runs" | grep -c . || true)"; same="$(printf '%s\n' "$runs" | grep -c '^SAME' || true)"
  [ "$n" -gt 0 ] && [ "$n" = "$same" ] && ok "(c) every run's value case, run page and snapshots, and every story and POV GET: identical ($same of $n)" \
    || bad "(c) runs, stories, POV: $same of $n identical: $(printf '%s\n' "$runs" | grep -v '^SAME' | head -3 | tr '\n' ' ')"
  diffs="$(grep '^DIFF' "$rep" || true)"
  if [ -z "$diffs" ]; then ok "(c) no other GET differs"
  else
    printf '%s\n' "$diffs" | awk '{print $NF}' > /dev/null
    local bare; bare="$(printf '%s\n' "$diffs" | grep -v ' +\$' || true)"
    local removed; removed="$(printf '%s\n' "$diffs" | grep -E ' -\$' || true)"
    [ -z "$bare" ] && [ -z "$removed" ] && ok "(c) the other $(printf '%s\n' "$diffs" | grep -c .) differing GETs differ only by keys the branch adds, none removed: $(printf '%s\n' "$diffs" | grep -oE '\+[^ ]+' | tr ',' '\n' | sed 's/^+//' | sort -u | tr '\n' ' ')" \
      || bad "(c) a GET differs by more than an added key: $(printf '%s\n' "$bare" "$removed" | grep . | head -3 | tr '\n' ' ')"
  fi
  dropdb --if-exists lvrf_d2sa; dropdb --if-exists lvrf_d2sb
  make_clone lvrf_d2sa lvrf_equiva && make_clone lvrf_d2sb lvrf_equivb && dropdb lvrf_equiva && dropdb lvrf_equivb \
    && ok "main's state (A: main's restore, migrations and hardening) and the branch's (B: A migrated to 0058, owned, hardened)" || { bad "clones of A and B"; return 1; }

  step "$L: (a) every function, main's state against the branch's"
  local fa="$W/fn_a_$L.txt" fb="$W/fn_b_$L.txt"
  FNQ="SELECT p.oid::regprocedure::text || ' ' || md5(p.prosrc) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' ORDER BY 1"
  qa lvrf_d2sa "$FNQ" > "$fa"; qa lvrf_d2sb "$FNQ" > "$fb"; cp "$fa" "$fb" "$OUT/"
  [ "$(grep '^lvrf_case_chain(uuid) ' "$fa")" = "$(grep '^lvrf_case_chain(uuid) ' "$fb")" ] && [ -n "$(grep '^lvrf_case_chain(uuid) ' "$fa")" ] \
    && ok "(a) lvrf_case_chain byte-identical: md5(prosrc) $(grep '^lvrf_case_chain(uuid) ' "$fb" | cut -d' ' -f2) on both sides (D2)" || bad "(a) lvrf_case_chain changed"
  local changed added removed_f
  changed="$(join -j1 -o 1.1,1.2,2.2 <(sort "$fa") <(sort "$fb") | awk '$2 != $3 {print $1}' | sort | tr '\n' ' ' | sed 's/ $//')"
  added="$(comm -13 <(cut -d' ' -f1 "$fa" | sort) <(cut -d' ' -f1 "$fb" | sort) | tr '\n' ' ' | sed 's/ $//')"
  removed_f="$(comm -23 <(cut -d' ' -f1 "$fa" | sort) <(cut -d' ' -f1 "$fb" | sort) | tr '\n' ' ' | sed 's/ $//')"
  [ "$changed" = "$STATED" ] && ok "(a) every other function unchanged but the stated seven: $changed" || bad "(a) changed: [$changed]; stated: [$STATED]"
  [ "$added" = "$ADDED_FNS" ] && [ -z "$removed_f" ] && ok "(a) added: $added; none removed" || bad "(a) added: [$added] (expected [$ADDED_FNS]); removed: [$removed_f]"
  [ "$(qa lvrf_d2sa "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public'")" -gt 50 ] && ok "(a) $(wc -l < "$fa" | tr -d ' ') functions on main's side, $(wc -l < "$fb" | tr -d ' ') on the branch's" || bad "(a) too few functions read"

  step "$L: (b) every run, before and after the migration; (f) every outcome's lvrf_case_chain"
  local RQ="SELECT id || ' ' || md5(payload::text) || ' ' || payload_hash FROM value_runs ORDER BY id"
  [ "$(qa lvrf_d2sa "$RQ" | md5)" = "$(qa lvrf_d2sb "$RQ" | md5)" ] && ok "(b) every run's payload and payload_hash identical ($(qa lvrf_d2sb "SELECT count(*) FROM value_runs") runs; payload versions $(qa lvrf_d2sb "SELECT string_agg(DISTINCT coalesce(payload->>'payloadVersion', '1'), ', ') FROM value_runs"))" || bad "(b) a run differs"
  local H; H="$(DATABASE_URL="${LOCAL_URL%/*}/lvrf_d2sb" npx tsx scripts/check_run_hashes.ts 2>&1 | tail -1)"
  printf '%s' "$H" | has -E "differs 0; embedded payloadHash matches [0-9]+, differs 0" && ok "(b) check_run_hashes on the branch's side: $H" || bad "(b) hashes: $H"
  local CQ="SELECT vo.id || ' ' || md5(lvrf_case_chain(vo.id)::text) FROM value_outcomes vo ORDER BY vo.id"
  [ "$(qa lvrf_d2sa "$CQ" | md5)" = "$(qa lvrf_d2sb "$CQ" | md5)" ] && ok "(f) lvrf_case_chain(outcome) the same bytes for every one of $(qa lvrf_d2sb "SELECT count(*) FROM value_outcomes") outcomes" || bad "(f) a chain differs"

  step "$L: (d) the rendered value case, run page and story, main's client and server against the branch's"
  dropdb --if-exists lvrf_d2sca; dropdb --if-exists lvrf_d2scb
  make_clone lvrf_d2sca lvrf_d2sa && make_clone lvrf_d2scb lvrf_d2sb || { bad "render clones"; return 1; }
  S="$(qa lvrf_d2scb "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id ORDER BY t.created_at LIMIT 1")"; S_EMAIL="$(qa lvrf_d2scb "SELECT email FROM persons WHERE id = '$S'")"
  credentials lvrf_d2sca; credentials lvrf_d2scb
  start_api "$W/main" lvrf_d2sca "$API_A_PORT" "$W/api_a_$L.log" && start_api "$PWD" lvrf_d2scb "$API_B_PORT" "$W/api_b_$L.log" && ok "main's API on lvrf_d2sca, the branch's on lvrf_d2scb" || { bad "APIs: $(tail -3 "$W/api_b_$L.log")"; return 1; }
  qa lvrf_d2scb "SELECT 'run_' || left(id::text, 8) || ' /runs/' || id || E'\ncase_' || left(id::text, 8) || ' /runs/' || id || '/case' FROM value_runs WHERE deleted_at IS NULL ORDER BY id" > "$W/pages_$L.txt"
  qa lvrf_d2scb "SELECT 'story_' || left(id::text, 8) || ' /stories/' || id FROM story_records ORDER BY id" >> "$W/pages_$L.txt"
  mkdir -p "$W/d_$L/A" "$W/d_$L/B"
  env VITE_PORT="$VITE_A_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" OUT="$W/d_$L/A" PAGES="$W/pages_$L.txt" node scripts/lib/d2_seal_walk.mjs > "$W/d_$L/A.log" 2>&1 || true
  env VITE_PORT="$VITE_B_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" OUT="$W/d_$L/B" PAGES="$W/pages_$L.txt" node scripts/lib/d2_seal_walk.mjs > "$W/d_$L/B.log" 2>&1 || true
  local np; np="$(grep -c . "$W/pages_$L.txt")"
  for s in A B; do grep -q '^DONE' "$W/d_$L/$s.log" && ! grep -q '^FAIL' "$W/d_$L/$s.log" && ok "(d) $s: all $np pages rendered and settled ($([ $s = A ] && echo main || echo the branch))" || bad "(d) $s: $(grep -m2 '^FAIL' "$W/d_$L/$s.log" | tr '\n' ' ')"; done
  # §46 commit 1, declared: the story's line beside Print gains "Only this button records a print." (the record of the
  # print). It is taken out of the branch's text, at most once per story page; every other line must match.
  local d1='Only this button records a print. ' nd=0 nsame=0 f c
  for f in "$W/d_$L/B"/story_*.txt; do [ -f "$f" ] || continue; c="$(grep -c "^$d1" "$f" || true)"; [ "$c" -le 1 ] || bad "(d) $(basename "$f"): the declared line more than once"
    nd=$((nd + c)); sed -i '' "s/^$d1//" "$f"; done
  for f in "$W/d_$L/A"/*.txt; do cmp -s "$f" "$W/d_$L/B/$(basename "$f")" && nsame=$((nsame + 1)) || { bad "(d) $(basename "$f" .txt) differs: $(diff "$f" "$W/d_$L/B/$(basename "$f")" | head -4 | tr '\n' ' ' | cut -c1-300)"; }; done
  [ "$nsame" = "$np" ] && ok "(d) all $np pages word for word the same on both sides (story pages: commit 1's declared line, $nd)" || bad "(d) $nsame of $np pages the same"
  cp -R "$W/d_$L" "$OUT/"
  stop_port "$API_A_PORT"; stop_port "$API_B_PORT"; sleep 1
}

# A part heading, not a section: its sections follow, and scripts/lib/sections.sh counts only "==> " lines.
part() { echo; echo "--- $*"; }
part "2. The 18 Dec dump"
proofs "$D18" dec18
part "3. The 14 Nov copy"
proofs "$D14" nov14

step "4. (e) on the 14 Nov copy: v5 runs produced on main's server, the copy then migrated, locked on the branch"
DB=lvrf_d2sca
S="$(q "SELECT p.id FROM persons p JOIN tenants t ON t.steward_person_id = p.id ORDER BY t.created_at LIMIT 1")"; S_EMAIL="$(q "SELECT email FROM persons WHERE id = '$S'")"
TEN="$(q "SELECT tenant_id FROM persons WHERE id = '$S'")"
X="$(q "INSERT INTO persons (tenant_id, full_name, email) VALUES ('$TEN', 'Staff X (§46 seal fixture, invented)', 'x.$TS@k46s.example') RETURNING id" | head -1)"
ENG="$(q "SELECT g.id FROM engagements g JOIN institutions i ON i.id = g.institution_id WHERE i.name = 'Curia' AND g.deleted_at IS NULL ORDER BY g.created_at LIMIT 1")"
[ -n "$ENG" ] && ok "Curia's engagement ${ENG:0:8}; staff X ${X:0:8} (a fixture row)" || { bad "no Curia engagement"; exit 1; }
start_api "$W/main" lvrf_d2sca "$API_A_PORT" "$W/api_a_e.log" || { bad "main's API"; exit 1; }
VERIFY_DB="$DB"; BASE="$A_BASE"
state_hypothesis "$ENG" > "$W/hyp_e.log" 2>&1 && ok "a hypothesis on it (main's server, by route)" || bad "hypothesis: $(tail -2 "$W/hyp_e.log")"
produce() {  # BASE ENG NOTE -> RUN
  req "$1" POST "/api/engagements/$2/produce-run" "$(J note "$3" source_fixture verify_d2_seal)"; RUN="$(rj 'b.value_run_id ?? ""' 2>/dev/null || true)"
  [ "$CODE" = "201" ] && [ -n "$RUN" ]
}
produce "$A_BASE" "$ENG" "Verification: a v5 run on main (§46 (e), a)." && R5A="$RUN" && produce "$A_BASE" "$ENG" "Verification: a v5 run on main (§46 (e), b)." && R5B="$RUN" \
  && [ "$(q "SELECT string_agg(coalesce(payload->>'payloadVersion', '1') || ':' || (locked_at IS NULL)::text, ',' ORDER BY run_number) FROM value_runs WHERE id IN ('$R5A', '$R5B')")" = "5:true,5:true" ] \
  && ok "two unlocked v5 runs produced on main's server (by route, fixtures): ${R5A:0:8}, ${R5B:0:8}" || { bad "v5 runs: $CODE $(said)"; exit 1; }
stop_port "$API_A_PORT"; sleep 1
dropdb --if-exists lvrf_d2sce; make_clone lvrf_d2sce lvrf_d2sca && harden lvrf_d2sce && ok "the copy then migrated to 0058, owned and hardened (lvrf_d2sce)" || { bad "migrate the copy: $(tail -3 "$W/migrate_lvrf_d2sce.log")"; exit 1; }
start_api "$W/main" lvrf_d2sca "$API_A_PORT" "$W/api_a_e2.log" && start_api "$PWD" lvrf_d2sce "$API_B_PORT" "$W/api_b_e.log" && ok "main's API on the unmigrated copy, the branch's on the migrated one" || { bad "APIs"; exit 1; }
DB=lvrf_d2sce
lock() { req "$1" POST "/api/value-runs/$2/lock" "$(J lock_reason "${3:-Verification: sealed (§46 seal).}")"; }
lock "$B_BASE" "$R5A"; [ "$CODE" = "200" ] && ok "(e) the v5 run ${R5A:0:8}, produced on main, locks on the branch" || bad "(e) lock on the branch: $CODE $(said)"
# Break G: the guard calls lvrf_case_chain_v6 for a v5 run.
fnbreak lvrf_run_case_current "CASE WHEN coalesce(NEW.payload->>'payloadVersion', '1')::int >= 6" "CASE WHEN true"
lock "$B_BASE" "$R5B"; [ "$CODE" = "422" ] && said | has "case changed" && ok "G: the guard calls _v6 for a v5 run → caught by (e): the v5 run's lock refused (\"$(said | cut -c1-90)\")" || bad "G: not caught: $CODE $(said)"
reharden
# An offering on Curia's outcome's capability gets a second version, the same acts on each side, by route (fixtures).
O="$(q "SELECT f.id FROM value_outcomes vo JOIN offering_capabilities oc ON oc.capability_id = vo.capability_id JOIN offerings f ON f.id = oc.offering_id WHERE vo.engagement_id = '$ENG' AND vo.deleted_at IS NULL AND vo.superseded_by_id IS NULL AND f.superseded_by_id IS NULL AND f.deleted_at IS NULL ORDER BY f.offering_key LIMIT 1")"
version() {  # BASE OFFERING -> V (the ratified second version)
  local st; st="$(qa "$2" "SELECT status FROM offerings WHERE id = '$3'")"
  if [ "$st" = draft ] || [ "$st" = proposed ]; then
    [ "$st" = draft ] && { req "$1" POST "/api/offerings/$3/source" '{"source":{"class":"published_catalog","url":"https://www.skillsoft.com/compliance-leaders","retrieved_at":"2026-12-01"}}'; [ "$CODE" = 200 ] || { echo "source $CODE $(said)"; return 1; }
      req "$1" POST "/api/offerings/$3/propose" '{}' "$X"; [ "$CODE" = 200 ] || { echo "propose $CODE $(said)"; return 1; }; }
    req "$1" POST "/api/offerings/$3/ratify" '{}'; [ "$CODE" = 200 ] || { echo "ratify $CODE $(said)"; return 1; }
  fi
  req "$1" POST "/api/offerings/$3/versions" '{"name":"Verification version of the entry (§46 seal)"}' "$X"; [ "$CODE" = 201 ] || { echo "versions $CODE $(said)"; return 1; }
  V="$(rj b.id)"; req "$1" POST "/api/offerings/$V/ratify" '{}'; [ "$CODE" = 200 ] || { echo "ratify the version $CODE $(said)"; return 1; }
}
[ -n "$O" ] || { bad "no offering on Curia's outcome's capability"; exit 1; }
version "$A_BASE" lvrf_d2sca "$O" > "$W/ver_a.log" 2>&1 && VA="$V" && version "$B_BASE" lvrf_d2sce "$O" > "$W/ver_b.log" 2>&1 && VB="$V" \
  && ok "offering ${O:0:8} given a second version on each side (main ${VA:0:8}, the branch ${VB:0:8}; source, proposal, ratification by route, fixtures)" || bad "versions: $(cat "$W/ver_a.log" "$W/ver_b.log" | tr '\n' ' ')"
req "$A_BASE" GET "/api/value-runs/$R5B/case"; cp "$W/r.json" "$W/case_r5b_a.json"; req "$B_BASE" GET "/api/value-runs/$R5B/case"; cp "$W/r.json" "$W/case_r5b_b.json"
cmp -s "$W/case_r5b_a.json" "$W/case_r5b_b.json" && ok "(e) after the version, the v5 run's case reads the same on both sides" || bad "(e) the v5 run's case differs: $(diff <(node -e "console.log(JSON.stringify(require('$W/case_r5b_a.json'),null,1))") <(node -e "console.log(JSON.stringify(require('$W/case_r5b_b.json'),null,1))") | head -4 | tr '\n' ' ')"
lock "$A_BASE" "$R5B"; CA_CODE="$CODE"; lock "$B_BASE" "$R5B"; CB_CODE="$CODE"
[ "$CA_CODE" = "$CB_CODE" ] && [ "$CB_CODE" = "200" ] && ok "(e) after the version, the v5 run ${R5B:0:8}'s lock answers as main does: $CA_CODE on both (a v5 run reads the linked row)" || bad "(e) lock: main $CA_CODE, the branch $CB_CODE"
stop_port "$API_A_PORT"

step "5. V6 on the branch: the measurement and the forward walk sealed; a second version refuses a v6 run's lock (break W)"
VERIFY_DB="$DB"; BASE="$B_BASE"
produce "$B_BASE" "$ENG" "Verification: a v6 run (§46 V6)." && R6="$RUN" && ok "a v6 run on the branch, ${R6:0:8} (by route, a fixture)" || bad "v6 run: $CODE $(said)"
[ "$(q "SELECT payload->>'payloadVersion' FROM value_runs WHERE id = '$R6'")" = "6" ] && ok "  ...payloadVersion 6" || bad "  ...version: $(q "SELECT payload->>'payloadVersion' FROM value_runs WHERE id = '$R6'")"
OUTC="$(q "SELECT payload->>'valueOutcomeId' FROM value_runs WHERE id = '$R6'")"
[ "$(q "SELECT (payload->'case'->'measurement') = jsonb_build_object('measured_on', (SELECT to_char(actual_measured_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') FROM value_outcomes WHERE id = '$OUTC'), 'verified_on', (SELECT to_char(verified_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') FROM value_outcomes WHERE id = '$OUTC')) FROM value_runs WHERE id = '$R6'")" = "t" ] \
  && ok "  ...case.measurement sealed: $(q "SELECT payload->'case'->'measurement' FROM value_runs WHERE id = '$R6'") (the outcome's dates, UTC, or null)" || bad "  ...measurement: $(q "SELECT payload->'case'->'measurement' FROM value_runs WHERE id = '$R6'")"
[ "$(q "SELECT (payload->'case') = lvrf_case_chain_v6('$OUTC') FROM value_runs WHERE id = '$R6'")" = "t" ] && ok "  ...payload.case is lvrf_case_chain_v6(), the function the guard reads for it" || bad "  ...case differs from lvrf_case_chain_v6"
WALK="$(q "SELECT string_agg(DISTINCT (x->>'offering_id') || '<-' || (x->>'linked_offering_id'), ',') FROM value_runs r, jsonb_array_elements(r.payload->'case'->'offerings') x WHERE r.id = '$R6' AND x->>'linked_offering_id' = '$O'")"
[ "$WALK" = "$VB<-$O" ] && ok "  ...the forward walk: the link to ${O:0:8} reads its current version ${VB:0:8} (offering_id), naming the linked row (linked_offering_id)" || bad "  ...walk: [$WALK], expected $VB<-$O"
[ "$(q "SELECT count(*) FROM value_runs r, jsonb_array_elements(r.payload->'case'->'offerings') x WHERE r.id = '$R6' AND NOT (x ? 'offering_id' AND x ? 'linked_offering_id' AND x ? 'withdrawn')")" = "0" ] \
  && ok "  ...every case.offerings entry carries offering_id, linked_offering_id and withdrawn" || bad "  ...an entry without the walk's keys"
produce "$B_BASE" "$ENG" "Verification: a v6 run, then a version (§46 V6)." && R6B="$RUN" || bad "v6 run b: $CODE $(said)"
version "$B_BASE" lvrf_d2sce "$VB" > "$W/ver_b2.log" 2>&1 && VB2="$V" && ok "the current version ${VB:0:8} given a further version ${VB2:0:8} after run ${R6B:0:8} was produced" || bad "version 2: $(cat "$W/ver_b2.log")"
lock "$B_BASE" "$R6B"; [ "$CODE" = "422" ] && said | has "case changed" && ok "  ...the v6 run's lock refused: \"$(said | cut -c1-100)\"" || bad "  ...lock: $CODE $(said)"
produce "$B_BASE" "$ENG" "Verification: a v6 run after the version (§46 V6)." && R6C="$RUN" || bad "v6 run c: $CODE $(said)"
[ "$(q "SELECT string_agg(DISTINCT x->>'offering_id', ',') FROM value_runs r, jsonb_array_elements(r.payload->'case'->'offerings') x WHERE r.id = '$R6C' AND x->>'linked_offering_id' = '$O'")" = "$VB2" ] \
  && ok "  ...a run produced after it reads the newest version, ${VB2:0:8}" || bad "  ...the run after: $(q "SELECT payload->'case'->'offerings' FROM value_runs WHERE id = '$R6C'" | cut -c1-200)"
lock "$B_BASE" "$R6C"; [ "$CODE" = "200" ] && ok "  ...and locks" || bad "  ...lock: $CODE $(said)"
# Break W: the walk stops at the linked row.
fnbreak lvrf_offering_head "  SELECT w.id FROM w JOIN offerings o ON o.id = w.id WHERE o.superseded_by_id IS NULL LIMIT 1" "  SELECT p_offering"
produce "$B_BASE" "$ENG" "Verification: break W (§46)." && RW="$RUN" || true
[ -n "${RW:-}" ] && [ "$(q "SELECT string_agg(DISTINCT x->>'offering_id', ',') FROM value_runs r, jsonb_array_elements(r.payload->'case'->'offerings') x WHERE r.id = '$RW' AND x->>'linked_offering_id' = '$O'")" = "$O" ] \
  && ok "W: the walk stopped at the linked row → caught: the run seals ${O:0:8}, not the current version ${VB2:0:8}" || bad "W: not caught"
reharden
produce "$B_BASE" "$ENG" "Verification: control W (§46)." && [ "$(q "SELECT string_agg(DISTINCT x->>'offering_id', ',') FROM value_runs r, jsonb_array_elements(r.payload->'case'->'offerings') x WHERE r.id = '$RUN' AND x->>'linked_offering_id' = '$O'")" = "$VB2" ] \
  && ok "  ...control: re-hardened, a run reads the current version again" || bad "  ...control W"

step "6. CD: Compounding by D4 (fixture runs by SQL, triggers off; the stage read as the composer reads it)"
RL="$(q "SELECT r.id FROM value_runs r JOIN engagements g ON g.id = r.engagement_id WHERE r.locked_at IS NOT NULL AND r.deleted_at IS NULL AND lvrf_system_exercise_mark('value_runs', r.id) IS NULL AND NOT EXISTS (SELECT 1 FROM reference_example_markers k WHERE k.institution_id = g.institution_id AND k.deleted_at IS NULL AND k.superseded_by_id IS NULL) AND r.payload ? 'case' ORDER BY r.created_at DESC LIMIT 1")"
CIN="$(q "SELECT g.institution_id FROM value_runs r JOIN engagements g ON g.id = r.engagement_id WHERE r.id = '$RL'")"; CTEN="$(q "SELECT tenant_id FROM institutions WHERE id = '$CIN'")"
EVS="$(q "SELECT string_agg(id::text, ' ') FROM (SELECT e.id FROM evidence e WHERE e.institution_id = '$CIN' AND e.superseded_by_id IS NULL AND NOT EXISTS (SELECT 1 FROM evidence p WHERE p.superseded_by_id = e.id) ORDER BY e.id LIMIT 2) x")"
EV1="${EVS%% *}"; EV2="${EVS##* }"
[ -n "$RL" ] && [ -n "$EV1" ] && [ "$EV1" != "$EV2" ] && ok "a sealed run to copy (${RL:0:8}) on an account with no reference marker; two unrelated evidence rows, ${EV1:0:8} and ${EV2:0:8}" || { bad "CD fixtures: run [$RL], rows [$EVS]"; exit 1; }
cd_eng() {  # LABEL VERSION EV_A DATE_A EV_B DATE_B -> CE (a fixture engagement with two verified runs)
  CE="$(psql -X -q -At -v ON_ERROR_STOP=1 -d "$DB" <<SQL | tail -1
$SR;
INSERT INTO engagements SELECT (jsonb_populate_record(NULL::engagements, to_jsonb(g) || jsonb_build_object('id', gen_random_uuid(), 'name', g.name || ' (§46 D4 fixture: $1)'))).* FROM engagements g WHERE g.id = (SELECT engagement_id FROM value_runs WHERE id = '$RL') RETURNING id;
SQL
)"
  local k ev dt
  for k in 1 2; do
    if [ $k = 1 ]; then ev="$3"; dt="$4"; else ev="$5"; dt="$6"; fi
    psql -X -q -v ON_ERROR_STOP=1 -d "$DB" <<SQL
$SR;
INSERT INTO value_runs SELECT (jsonb_populate_record(NULL::value_runs, to_jsonb(r) || jsonb_build_object('id', gen_random_uuid(), 'engagement_id', '$CE', 'run_number', $k,
  'payload_hash', '$(nonce)',
  'payload', (r.payload || jsonb_build_object('payloadVersion', $2, 'realization', 'verified', 'actualValue', 1,
     'evidence', jsonb_build_array(jsonb_build_object('supports', 'actual', 'evidence_id', '$ev')),
     'case', CASE WHEN $2 >= 6 THEN (r.payload->'case') || jsonb_build_object('measurement', jsonb_build_object('measured_on', '$dt', 'verified_on', '$dt'))
                  ELSE (r.payload->'case') - 'measurement' END))))).* FROM value_runs r WHERE r.id = '$RL';
SQL
  done
}
stage() { DATABASE_URL="${LOCAL_URL%/*}/$DB" npx tsx scripts/lib/story_stage.mts "$CTEN" "$CIN" "$1" 2>&1 | tail -1; }
cd_eng "v6, one date, two rows" 6 "$EV1" 2026-11-02 "$EV2" 2026-11-02; E_SAME="$CE"
cd_eng "v6, two dates, two rows" 6 "$EV1" 2026-11-02 "$EV2" 2026-12-02; E_DIFF="$CE"
cd_eng "v6, two dates, one row" 6 "$EV1" 2026-11-02 "$EV1" 2026-12-02; E_ONE="$CE"
cd_eng "v5 pair, two rows" 5 "$EV1" 2026-11-02 "$EV2" 2026-12-02; E_V5="$CE"
[ "$(stage "$E_SAME")" = realization ] && ok "two v6 runs on the same date with different rows: not compounding (realization)" || bad "same date: $(stage "$E_SAME")"
[ "$(stage "$E_DIFF")" = compounding ] && ok "two v6 runs on different dates with different rows: compounding" || bad "different dates: $(stage "$E_DIFF")"
[ "$(stage "$E_ONE")" = realization ] && ok "two v6 runs on different dates with the same row: one measurement (realization)" || bad "one row: $(stage "$E_ONE")"
[ "$(stage "$E_V5")" = compounding ] && ok "a v5 pair with different rows: compounding, as today (no date sealed)" || bad "v5 pair: $(stage "$E_V5")"
# Break CD: Compounding ignores the date.
edit "$COMP" "        if (differ && (!dated || measuredOn[i] !== measuredOn[j])) compounds = true;" "        if (differ) compounds = true;"
[ "$(stage "$E_SAME")" = compounding ] && ok "CD: Compounding ignores the date → caught: the same-date pair reads compounding" || bad "CD: not caught: $(stage "$E_SAME")"
restore "$COMP"
[ "$(stage "$E_SAME")" = realization ] && ok "  ...control: restored, the same-date pair is realization again" || bad "  ...control CD: $(stage "$E_SAME")"

step "7. SL: the verified case's status line on every printed page (S3's verified fixture, a v6 run; a v5 copy of it)"
cfo_fixture > "$W/fx.log" 2>&1 && ok "S3's verified fixture (by route, on the branch: a v6 run), ${FX_RUN:0:8}" || { bad "cfo_fixture: $(tail -3 "$W/fx.log")"; }
if [ -n "${FX_RUN:-}" ]; then
  FXV5="$(psql -X -q -At -v ON_ERROR_STOP=1 -d "$DB" <<SQL | tail -1
$SR;
INSERT INTO value_runs SELECT (jsonb_populate_record(NULL::value_runs, to_jsonb(r) || jsonb_build_object('id', gen_random_uuid(),
  'run_number', (SELECT max(run_number) + 1 FROM value_runs WHERE engagement_id = r.engagement_id), 'payload_hash', '$(nonce)',
  'payload', r.payload || jsonb_build_object('payloadVersion', 5, 'case', (r.payload->'case') - 'measurement')))).* FROM value_runs r WHERE r.id = '$FX_RUN' RETURNING id;
SQL
)"
  [ -n "$FXV5" ] && ok "  ...a v5 copy of it by SQL (no date sealed), ${FXV5:0:8}" || bad "  ...the v5 copy"
  req "$B_BASE" GET "/api/value-runs/$FX_RUN/case"; SL6="$(rj 'b.status_line ?? ""')"
  printf '%s' "$SL6" | has -E '^VERIFIED: measured result verified by .+ on [0-9]{4}-[0-9]{2}-[0-9]{2} against .+$' && ok "  ...the v6 case's line: \"$SL6\"" || bad "  ...v6 line: [$SL6]"
  [ "$(q "SELECT payload->'case'->'measurement'->>'verified_on' FROM value_runs WHERE id = '$FX_RUN'")" = "$(printf '%s' "$SL6" | grep -oE ' on [0-9-]{10} ' | tr -d ' on')" ] && ok "  ...its date is the sealed verified_on" || bad "  ...its date is not the seal's"
  req "$B_BASE" GET "/api/value-runs/$FXV5/case"; SL5="$(rj 'b.status_line ?? ""')"
  printf '%s' "$SL5" | has -E '^VERIFIED: measured result verified by .+ against .+; the date is not sealed in this run$' && ok "  ...the v5 case's line: \"$SL5\" (D7: never a date read live)" || bad "  ...v5 line: [$SL5]"
  RU="$(q "SELECT id FROM value_runs WHERE payload->>'realization' <> 'verified' AND deleted_at IS NULL LIMIT 1")"
  req "$B_BASE" GET "/api/value-runs/$RU/case"; [ "$(rj '"status_line" in b')" = "false" ] && ok "  ...an unverified case carries no status_line key (its answer as before)" || bad "  ...an unverified case has a status line"
  credentials "$DB"
  printf 'fx6 /runs/%s/case\nfx5 /runs/%s/case\n' "$FX_RUN" "$FXV5" > "$W/prints.txt"; mkdir -p "$W/sl"
  slcheck() {  # NAME LINE — the line on every page of NAME's Letter and A4 PDFs
    python3 -I - "$W/sl" "$1" "$2" <<'PY'
import sys, subprocess, re
d, name, line = sys.argv[1:4]; nows = lambda s: re.sub(r'\s+', '', s.replace('⁠', ''))
for size in ('letter', 'a4'):
    pdf = f'{d}/{name}.{size}.pdf'
    try: pages = int(re.search(r'Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout).group(1))
    except Exception: print(f'FAIL  {name} on {size}: no PDF'); continue
    miss = [p for p in range(1, pages + 1) if nows(line) not in nows(subprocess.run(['pdftotext', '-f', str(p), '-l', str(p), '-layout', pdf, '-'], capture_output=True, text=True).stdout)]
    print(('PASS' if not miss else 'FAIL') + f'  {name}: the status line on every one of its {pages} pages, {"A4" if size == "a4" else "US Letter"}' + (f' — missing on {miss}' if miss else ''))
PY
  }
  sltally() { while IFS= read -r l; do case "$l" in PASS*) ok "  ${l#PASS  }" ;; FAIL*) bad "  ${l#FAIL  }" ;; esac; done; }
  env VITE_PORT="$VITE_B_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" OUT="$W/sl" PRINTS="$W/prints.txt" node scripts/lib/d1_print.mjs > "$W/sl/print.log" 2>&1 || true
  grep -q '^DONE' "$W/sl/print.log" && ! grep -q '^FAIL' "$W/sl/print.log" && ok "  ...both printed, US Letter and A4 (Page.printToPDF; nothing recorded)" || bad "  ...print: $(grep -m2 '^FAIL' "$W/sl/print.log")"
  slcheck fx6 "$SL6" | sltally; slcheck fx5 "$SL5" | sltally
  # Break SL: the status line dropped from the printed pages.
  edit "$CASEPAGE" 'border-b border-healthy px-1 py-1 font-mono text-healthy [overflow-wrap:anywhere]" data-testid="banner-verified"' 'border-b border-healthy px-1 py-1 font-mono text-healthy [overflow-wrap:anywhere] print:hidden" data-testid="banner-verified"'
  printf 'fx6 /runs/%s/case\n' "$FX_RUN" > "$W/prints1.txt"; rm -f "$W/sl/fx6."*.pdf
  env VITE_PORT="$VITE_B_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" OUT="$W/sl" PRINTS="$W/prints1.txt" node scripts/lib/d1_print.mjs > "$W/sl/print_b.log" 2>&1 || true
  slcheck fx6 "$SL6" | has '^FAIL' && ok "SL: the status line dropped from the printed pages → caught: $(slcheck fx6 "$SL6" | grep -m1 '^FAIL' | cut -c7-160)" || bad "SL: not caught"
  restore "$CASEPAGE"; rm -f "$W/sl/fx6."*.pdf
  env VITE_PORT="$VITE_B_PORT" CDP_PORT="$CDP_PORT" S_EMAIL="$S_EMAIL" PW="$PW" OUT="$W/sl" PRINTS="$W/prints1.txt" node scripts/lib/d1_print.mjs > "$W/sl/print_c.log" 2>&1 || true
  ! slcheck fx6 "$SL6" | has '^FAIL' && ok "  ...control: restored, the line on every page again" || bad "  ...control SL: $(slcheck fx6 "$SL6" | grep -m1 FAIL)"
  cp -R "$W/sl" "$OUT/"
fi

step "8. The files restored"
for f in "${EDITED[@]}"; do cmp -s "$W/$(basename "$f").orig" "$f" && ok "$f byte-identical to before the run" || bad "$f differs"; done
echo "  out: $OUT"
echo
echo "==> $PASS passed, $FAIL failed"
REACHED_TALLY=1
[ "$FAIL" = 0 ]
