#!/usr/bin/env bash
# LVRF_PLAN §45, H1 harness (approved by Brad, 18 Dec 2026): Test 1. Each harness check, its break caught, its control
# passing, and every file a break edits restored byte-identical. Reads no database (the harness has none of its own);
# runs from the repo root on a clean tree.
#
#   TR  a tracked file left changed by a script mid-run fails the run, naming the file (run_regression.sh, item 1)
#   ZR  a script that exits 0 with no PASS line fails in the runner (item 4)
#   ZS  a section that prints no PASS or FAIL line fails the script in the runner (item 4, sections.sh)
#   GQ  a pipe ending in grep -q under pipefail stops the runner before it starts (item 5)
#   PS  the trailing-slash work dir: without pwd -P, a listener started by cd into it is not owned (ports.sh, item 2)
#   SV  a client edit Vite never serves is reported "not applied" (served.sh, item 3)
#   SV2 a server edit with no new API process after it is reported "not applied" (served.sh, item 3, D2)
#   PP  a 100 KB producer with its match on line 1, read right by has(), positive and negated; the grep -q form misreads
#   DS  the stub API up from the start in F makes verify_deploy_steps' F fail (item 7)
#   EV  a Chrome profile in an evidence folder makes the seal refuse (item 8)
#   CT  a commit holding 0057 is refused as verify_catalog's state before 0057 (item 9)
set -euo pipefail
cd "$(dirname "$0")/.."
has() { grep "$@" > /dev/null; }
VITE_PORT=5231; STALE_PORT=5232; PORT=5233
W="$(mktemp -d "${TMPDIR:-/tmp}/lvrf_h1.XXXXXX")"
PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  PASS  $*"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL  $*"; }
step() { echo; echo "==> $*"; }
EDITED=""
save()    { cp -p "$1" "$W/$(basename "$1").orig"; EDITED="$EDITED $1"; }
restore() { cp -p "$W/$(basename "$1").orig" "$1"; cmp -s "$W/$(basename "$1").orig" "$1" && ok "  ...$1 restored byte-identical" || bad "  ...$1 restore differs"; }
edit() {  # FILE OLD NEW
  python3 - "$1" "$2" "$3" <<'PY'
import sys; p, a, b = sys.argv[1:4]; s = open(p).read()
assert s.count(a) == 1, (p, a); open(p, 'w').write(s.replace(a, b))
PY
}
cleanup() {
  local f; for f in $EDITED; do [ -f "$W/$(basename "$f").orig" ] && cp -p "$W/$(basename "$f").orig" "$f"; done
  rm -rf "$W"
}
. scripts/lib/finish.sh
trap finish EXIT
[ -z "$(git status --porcelain)" ] || { bad "the tree is not clean at the start: $(git status --porcelain | head -3 | tr '\n' ' ')"; }

step "TR and ZR: the runner, on scripts written here"
cat > "$W/ok_script.sh" <<'SH'
#!/usr/bin/env bash
echo "  PASS  a check"; echo "==> 1 passed, 0 failed"
SH
cat > "$W/silent_script.sh" <<'SH'
#!/usr/bin/env bash
echo "==> 0 passed, 0 failed"
SH
TOUCHED=docs/GATE_B_STEPS.md; save "$TOUCHED"
cat > "$W/touch_script.sh" <<SH
#!/usr/bin/env bash
echo "  PASS  a check"; echo "an edit left behind (verify_h1 TR)" >> "$PWD/$TOUCHED"; echo "==> 1 passed, 0 failed"
SH
set +e; bash scripts/run_regression.sh "$W/ok_script.sh" > "$W/rr_ok.out" 2>&1; RC=$?; set -e
[ "$RC" = 0 ] && has -E '^01 +ok_script +PASS' "$W/rr_ok.out" && has 'tree: HEAD' "$W/rr_ok.out" \
  && ok "control: a script that passes and leaves the tree alone passes the run, the tree as at the start" || bad "control: exit $RC: $(tail -4 "$W/rr_ok.out" | tr '\n' ' ')"
set +e; bash scripts/run_regression.sh "$W/touch_script.sh" > "$W/rr_tr.out" 2>&1; RC=$?; set -e
[ "$RC" != 0 ] && has -F "TREE" "$W/rr_tr.out" && has -F "$TOUCHED" "$W/rr_tr.out" \
  && ok "TR: a file left changed mid-run fails the run, naming it ($TOUCHED)" || bad "TR: not caught: exit $RC: $(tail -4 "$W/rr_tr.out" | tr '\n' ' ')"
restore "$TOUCHED"
set +e; bash scripts/run_regression.sh "$W/silent_script.sh" > "$W/rr_zr.out" 2>&1; RC=$?; set -e
[ "$RC" != 0 ] && has -F "NO-CHECKS" "$W/rr_zr.out" && ok "ZR: exit 0 with no PASS line fails in the runner (NO-CHECKS)" || bad "ZR: not caught: exit $RC: $(tail -4 "$W/rr_zr.out" | tr '\n' ' ')"
cat > "$W/emptysec_script.sh" <<'SH'
#!/usr/bin/env bash
echo; echo "==> 1. A section with a check"; echo "  PASS  a check"
echo; echo "==> 2. A section that checks nothing"; echo "  info  started something"
echo; echo "==> 1 passed, 0 failed"
SH
set +e; bash scripts/run_regression.sh "$W/emptysec_script.sh" > "$W/rr_zs.out" 2>&1; RC=$?; set -e
[ "$RC" != 0 ] && has -F "EMPTY-SECTION: 2. A section that checks nothing" "$W/rr_zs.out" && ok "ZS: a section that prints no PASS or FAIL line fails the script, named (EMPTY-SECTION)" || bad "ZS: not caught: exit $RC: $(tail -4 "$W/rr_zs.out" | tr '\n' ' ')"
GQF=scripts/verify_hygiene.sh; save "$GQF"
BAR='|'; printf '%s\n' "true $BAR grep -q x   # verify_h1 GQ" >> "$GQF"
set +e; bash scripts/run_regression.sh "$W/ok_script.sh" > "$W/rr_gq.out" 2>&1; RC=$?; set -e
[ "$RC" != 0 ] && has -F "these pipes end in grep -q under pipefail" "$W/rr_gq.out" && has -F "$GQF:" "$W/rr_gq.out" && ok "GQ: a pipe ending in grep -q under pipefail stops the runner before it starts, naming $GQF" || bad "GQ: not caught: exit $RC: $(head -3 "$W/rr_gq.out" | tr '\n' ' ')"
restore "$GQF"
DIRTY=docs/GATE_B_STEPS.md; save "$DIRTY"; echo "dirty (verify_h1)" >> "$DIRTY"
set +e; bash scripts/run_regression.sh "$W/ok_script.sh" > "$W/rr_d.out" 2>&1; RC=$?; set -e
[ "$RC" != 0 ] && has -F "not declared in LVRF_DECLARED_DIRTY" "$W/rr_d.out" && ok "D1: an undeclared dirty path refuses the run before it starts" || bad "D1: exit $RC: $(head -3 "$W/rr_d.out" | tr '\n' ' ')"
set +e; LVRF_DECLARED_DIRTY="$DIRTY" bash scripts/run_regression.sh "$W/ok_script.sh" > "$W/rr_d2.out" 2>&1; RC=$?; set -e
[ "$RC" = 0 ] && ok "D1: the same path declared in LVRF_DECLARED_DIRTY: the run goes on, and the tree is as at its start" || bad "D1 declared: exit $RC: $(tail -4 "$W/rr_d2.out" | tr '\n' ' ')"
restore "$DIRTY"

step "PS: ports.sh's real path (item 2), by verify_port_stops' trailing-slash case"
PORTSH=scripts/lib/ports.sh; save "$PORTSH"
edit "$PORTSH" '  if [ -n "${W:-}" ]; then marks+=("$W/" "$(real_dir "$W")/"); fi' '  if [ -n "${W:-}" ]; then marks+=("$W/"); fi'
set +e; bash scripts/verify_port_stops.sh > "$W/ps_break.out" 2>&1; set -e
has -F "not its own (the //-path leak)" "$W/ps_break.out" && ok "PS: without pwd -P, the listener started by cd into the //-dir is not owned → caught" || bad "PS: not caught: $(grep -E 'FAIL|==>' "$W/ps_break.out" | tail -3 | tr '\n' ' ')"
restore "$PORTSH"
set +e; bash scripts/verify_port_stops.sh > "$W/ps_ctl.out" 2>&1; RC=$?; set -e
[ "$RC" = 0 ] && ok "PS control: verify_port_stops passes: $(grep -E '^==> [0-9]+ passed' "$W/ps_ctl.out")" || bad "PS control: exit $RC: $(grep FAIL "$W/ps_ctl.out" | head -3 | tr '\n' ' ')"

step "SV: a client edit Vite never serves (item 3)"
CF=client/src/lib/shortId.ts; save "$CF"
(cd client && exec npx vite --port "$VITE_PORT" --strictPort > "$W/vite.log" 2>&1) & disown $! 2>/dev/null || true
for _ in $(seq 1 120); do port_answers "$VITE_PORT" && break; sleep 0.25; done
curl -s -o /dev/null "http://localhost:$VITE_PORT/src/lib/shortId.ts" || true
T0="$(served_token "$CF")"
edit "$CF" "id.slice(0, 8)" "id.slice(0, 9)"
F0=$FAIL; S=$(date +%s); served_wait "$CF" "$T0" > "$W/sv_ctl.out" 2>&1 && R=0 || R=$?
[ "$R" = 0 ] && [ "$FAIL" = "$F0" ] && ok "SV control: Vite serves the edit; served_wait returns in $(( $(date +%s) - S )) s" || bad "SV control: $(cat "$W/sv_ctl.out")"
restore "$CF"
node -e "require('http').createServer((q,r)=>r.end('stale module')).listen($STALE_PORT,'127.0.0.1')" > /dev/null 2>&1 & STALE=$!; disown "$STALE" 2>/dev/null || true
for _ in $(seq 1 40); do port_answers "$STALE_PORT" && break; sleep 0.25; done
T1="$(SERVED_VITE_PORT=$STALE_PORT served_token "$CF")"
edit "$CF" "id.slice(0, 8)" "id.slice(0, 9)"
F0=$FAIL; SERVED_VITE_PORT=$STALE_PORT served_wait "$CF" "$T1" > "$W/sv_break.out" 2>&1 && R=0 || R=$?
FAIL=$F0
[ "$R" = 1 ] && has -F "$CF: not applied" "$W/sv_break.out" && ok "SV: a server that never serves the change → \"not applied\": $(sed 's/^ *FAIL  //' "$W/sv_break.out")" || bad "SV: not caught (exit $R): $(cat "$W/sv_break.out")"
restore "$CF"
kill "$STALE" 2>/dev/null || true; stop_port "$VITE_PORT"

step "SV2: a server edit with no new API process after it (item 3, D2)"
listen() { node -e "require('http').createServer((q,r)=>r.end('ok')).listen($PORT,'127.0.0.1')" > /dev/null 2>&1 & echo $! > "$W/api.pid"; disown 2>/dev/null || true; for _ in $(seq 1 40); do port_answers "$PORT" && return 0; sleep 0.25; done; return 1; }
SVF=server/index.ts; save "$SVF"
listen
start_server() { kill "$(cat "$W/api.pid")" 2>/dev/null || true; for _ in $(seq 1 40); do port_answers "$PORT" || break; sleep 0.25; done; listen; }
T2="$(served_token "$SVF")"; printf '\n// verify_h1 SV2\n' >> "$SVF"; served_wait "$SVF" "$T2"
F0=$FAIL; start_server > "$W/sv2_ctl.out" 2>&1
[ "$FAIL" = "$F0" ] && [ -z "$SERVED_PENDING" ] && ok "SV2 control: the API restarted as a new process after the edit: served" || bad "SV2 control: $(cat "$W/sv2_ctl.out")"
restore "$SVF"; start_server > /dev/null 2>&1
unset -f start_server _served_orig_start_server
start_server() { port_answers "$PORT"; }   # the break: "restarts" without a new process
T3="$(served_token "$SVF")"; printf '\n// verify_h1 SV2\n' >> "$SVF"; served_wait "$SVF" "$T3"
F0=$FAIL; start_server > "$W/sv2_break.out" 2>&1 || true; FAIL=$F0
has -F "$SVF: not applied" "$W/sv2_break.out" && ok "SV2: the same API process after a server edit → \"not applied\": $(sed 's/^ *FAIL  //' "$W/sv2_break.out")" || bad "SV2: not caught: $(cat "$W/sv2_break.out")"
restore "$SVF"; SERVED_PENDING=""
kill "$(cat "$W/api.pid")" 2>/dev/null || true; for _ in $(seq 1 40); do port_answers "$PORT" || break; sleep 0.25; done

step "PP: a 100 KB producer, its match on line 1, under pipefail (item 5)"
big() { echo "MATCH on line 1"; head -c 100000 /dev/zero | tr '\0' 'x'; echo; }
if big | has -F "MATCH"; then ok "PP positive: has() reads it as a match"; else bad "PP positive: has() misread it"; fi
if ! big | has -F "MATCH"; then bad "PP negated: has() read no match"; else ok "PP negated: ! has() reads it as a match, so a negated check fails rightly"; fi
N="$(printf '' | grep -c . || true)"; [ "$N" = 0 ] && ok "PP counts: a count of 0 under set -e with || true reads 0 and the script goes on" || bad "PP counts: $N"
QUIET_GREP="grep -q"   # the old form on purpose (held in a variable, so the runner's pipe refusal does not read it as a pipe)
MIS=0; for _ in $(seq 1 10); do big 2> /dev/null | $QUIET_GREP -F "MATCH" || MIS=$((MIS + 1)); done
[ "$MIS" -gt 0 ] && ok "PP break: the grep -q form misreads the same pipe $MIS of 10 times (the defect has() removes)" || bad "PP break: grep -q never misread here: the case does not reproduce"

step "DS: verify_deploy_steps' F with the stub up from the start (item 7)"
DSF=scripts/verify_deploy_steps.sh; save "$DSF"
edit "$DSF" 'F_STUB=never   #' 'F_STUB=0   #'
set +e; bash "$DSF" > "$W/ds_break.out" 2>&1; RC=$?; set -e
[ "$RC" != 0 ] && sed -n '/==> F\./,$p' "$W/ds_break.out" | has -E '^  FAIL ' && ok "DS: F fails when the stub answers at once: $(sed -n '/==> F\./,$p' "$W/ds_break.out" | grep -m1 FAIL | sed 's/^ *FAIL  //')" || bad "DS: not caught (exit $RC)"
restore "$DSF"
set +e; bash "$DSF" > "$W/ds_ctl.out" 2>&1; RC=$?; set -e
[ "$RC" = 0 ] && ok "DS control: $(grep -E '^==> [0-9]+ passed' "$W/ds_ctl.out")" || bad "DS control: exit $RC"

step "EV: the seal refuses a Chrome profile (item 8)"
mkdir -p "$W/ev/run/01/kept" "$W/ev/run/01/chrome"; echo log > "$W/ev/run/01/kept/a.log"; touch "$W/ev/run/01/chrome/Local State"
set +e; bash scripts/lib/seal_evidence.sh "$W/ev" > "$W/ev_break.out" 2>&1; RC=$?; set -e
[ "$RC" = 1 ] && has -F "a Chrome profile" "$W/ev_break.out" && [ ! -f "$W/ev/SHA256SUMS" ] && ok "EV: refused, naming ./run/01/chrome, nothing written" || bad "EV: exit $RC: $(cat "$W/ev_break.out")"
rm -rf "$W/ev/run/01/chrome"
set +e; bash scripts/lib/seal_evidence.sh "$W/ev" > "$W/ev_ctl.out" 2>&1; RC=$?; set -e
[ "$RC" = 0 ] && [ "$(stat -f %Lp "$W/ev/run/01/kept/a.log")" = 600 ] && [ "$(stat -f %Lp "$W/ev/run")" = 700 ] && has -F "a.log" "$W/ev/SHA256SUMS" \
  && ok "EV control: sealed: $(cat "$W/ev_ctl.out" | sed "s#$W/##")" || bad "EV control: exit $RC: $(cat "$W/ev_ctl.out")"

step "CT: verify_catalog's state before 0057 (item 9)"
CAT=scripts/verify_catalog.sh
sed -n '/^pre_0057() {/,/^else bad "the derived commit/p' "$CAT" > "$W/ct_block.sh"
[ "$(wc -l < "$W/ct_block.sh")" -ge 5 ] && ok "the derivation block read from $CAT ($(wc -l < "$W/ct_block.sh" | tr -d ' ') lines)" || bad "the derivation block not found in $CAT"
ct() { ( PASS=0; FAIL=0; exit() { echo "EXIT $1"; return 0; }; . "$1" ) 2>&1; }
OUT="$(ct "$W/ct_block.sh")"
echo "$OUT" | has -F "PASS  the commit before 0057, derived from 0057's history on main: 411b50f" && ok "CT control: derives 411b50f, 0056 present and 0057 absent" || bad "CT control: $OUT"
sed 's/git rev-parse --short "\$c\^1"/git rev-parse --short main/' "$W/ct_block.sh" > "$W/ct_break.sh"
OUT="$(ct "$W/ct_break.sh")"
echo "$OUT" | has -F "does not hold 0056 without 0057: refused" && ok "CT: a commit holding 0057 (main) is refused: $(echo "$OUT" | grep -m1 FAIL | sed 's/^ *FAIL  //')" || bad "CT: not caught: $OUT"

step "The tree"
[ -z "$(git status --porcelain)" ] && ok "the tree is clean at the end (every edited file restored)" || bad "the tree differs: $(git status --porcelain | tr '\n' ' ')"

echo
echo "==> $PASS passed, $FAIL failed"
REACHED_TALLY=1
[ "$FAIL" = 0 ]
