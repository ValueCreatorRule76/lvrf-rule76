#!/usr/bin/env bash
#
# §43 (LVRF_PLAN §43.7, Test 2) — the record invariants, generic by construction: for each table in TABLES (today the
# four §43 touches; 3.1 widens the list to every governed table) and for the catalog as a whole:
#
#   RI-D  a delete is refused, even as the owner (lvrf_owner): the table's _no_delete trigger raises
#   RI-F  every foreign key in the catalog is RESTRICT on delete (and every one on a listed table)
#   RI-R  a table with deleted_at and a status enforces its status change: deleted_at set without the status retired is
#         refused by its CHECK (the triggers off, so the CHECK is what refuses), and the status retired without
#         deleted_at; on the four and, since §46 (REC (b), 0058), on 14 more tables
#   RI-H  a write to hardening_manifest as lvrf_app is refused
#
# Each part has a break, made inside a transaction that is rolled back, caught, then its control passing again:
#   RI-D  the no-delete trigger dropped;  RI-F  one FK set back to CASCADE;  RI-R  the retirement CHECK dropped;
#   RI-H  a grant on the manifest.
#
#   ./scripts/verify_record_invariants.sh        on the 14 Nov copy (lvrf_prodcopy), migrated and hardened; dropped on exit
#
# Nothing is written: every statement runs in a transaction that is rolled back.

set -euo pipefail
has() { grep "$@" > /dev/null; }   # §45 item 5: grep reads all its input (no SIGPIPE to the producer under pipefail)
cd "$(dirname "$0")/.."
. scripts/lib/clone.sh
psql -X -At -d lvrf_prodcopy -c "SELECT 1" > /dev/null 2>&1 || { echo "REFUSING: lvrf_prodcopy is missing (run scripts/restore_prod_copy.sh)"; exit 1; }
VERIFY_DB=lvrf_verifyinvariants
TABLES=(offerings offering_capabilities capability_industry_measures lever_offerings)
# §46 (Test 5; REC (b), 0058): RI-R also runs on the 14 tables 0058 gave a <table>_retired_with_status CHECK.
RR_TABLES=(assessments business_metrics capabilities engagements heartbeats institution_entities institution_facts
  institutions persons reflections stewardship_returns tenants value_outcomes value_runs)
PASS=0; FAIL=0
step() { echo; echo "==> $*"; }
# Each result is also appended to a file: lines_of runs at the end of a pipe, in a subshell, where PASS and FAIL do
# not reach this shell; the tally is read from the file, so a FAIL printed in a pipe fails the run.
TALLY_FILE="$(mktemp -t lvrf_tally)"
ok()   { PASS=$((PASS + 1)); echo P >> "$TALLY_FILE"; echo "  PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo F >> "$TALLY_FILE"; echo "  FAIL  $*"; }
cleanup() { [ -n "${KEEP_DB:-}" ] || dropdb --if-exists "$VERIFY_DB" 2>/dev/null || true; }
. scripts/lib/finish.sh
trap finish EXIT
q() { psql -X -At -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -c "$1"; }
# SQL in a transaction that is always rolled back: SETUP as the superuser (a break), then ROLE, then SQL.
tx() {  # ROLE SQL [SETUP]
  printf 'BEGIN;\n%s\n%s\n%s\nSELECT %s;\nROLLBACK;\n' "${3:-}" "$([ "$1" = superuser ] || echo "SET LOCAL ROLE $1;")" "$2" "'TX-REACHED-END'" \
    | psql -X -At -d "$VERIFY_DB" 2>&1 || true
}
refused() { printf '%s' "$1" | has ERROR && ! printf '%s' "$1" | has TX-REACHED-END; }
went() { printf '%s' "$1" | has TX-REACHED-END && ! printf '%s' "$1" | has ERROR; }
first() { printf '%s' "$1" | grep -m1 ERROR | cut -c1-170; }

step "1. Clone the 14 Nov copy, migrate, harden"
dropdb --if-exists "$VERIFY_DB"
make_clone "$VERIFY_DB" lvrf_prodcopy && migrate_clone "$VERIFY_DB" > /dev/null 2>&1 \
  && psql -X -q -v ON_ERROR_STOP=1 -d "$VERIFY_DB" -f db/hardening.sql > /dev/null 2>&1 && ok "cloned, migrated, hardened" || { bad "clone"; exit 1; }
for t in "${TABLES[@]}"; do [ "$(q "SELECT count(*) FROM $t")" -gt 0 ] || { bad "$t has no row to test on"; exit 1; }; done
ok "each table has a row to test on: $(for t in "${TABLES[@]}"; do printf '%s %s; ' "$t" "$(q "SELECT count(*) FROM $t")"; done)"

# The checks, as functions, so each break can rerun exactly its check under the break's setup.
check_delete() {  # TABLE [SETUP] — prints the outcome as PASS/FAIL
  # The row by ctid (not every table has an id); refused by the no-delete trigger itself ("hard DELETE is prohibited").
  local out; out="$(tx lvrf_owner "DELETE FROM $1 WHERE ctid = (SELECT ctid FROM $1 LIMIT 1);" "${2:-}")"
  refused "$out" && printf '%s' "$out" | has 'hard DELETE is prohibited' && echo "PASS  RI-D $1: a delete as the owner (lvrf_owner) is refused: $(first "$out")" || echo "FAIL  RI-D $1: a delete as the owner went through"
}
check_fks() {  # [SETUP]
  local sql="SELECT count(*) FILTER (WHERE confdeltype = 'r') || ' of ' || count(*) || '|' || coalesce(string_agg(conrelid::regclass || '.' || conname, ', ') FILTER (WHERE confdeltype <> 'r'), '') FROM pg_constraint WHERE contype = 'f';"
  local out; out="$(tx superuser "$sql" "${1:-}" | grep ' of ')"
  local n="${out%%|*}" rest="${out#*|}"
  local a="${n%% of *}" b="${n##* of }"
  [ -n "$a" ] && [ "$a" = "$b" ] && echo "PASS  RI-F: every foreign key in the catalog is RESTRICT on delete: $n" || echo "FAIL  RI-F: $n RESTRICT; not: $rest"
  for t in "${TABLES[@]}"; do
    local o; o="$(tx superuser "SELECT count(*) || '|' || count(*) FILTER (WHERE confdeltype <> 'r') FROM pg_constraint WHERE contype = 'f' AND (conrelid = '$t'::regclass OR confrelid = '$t'::regclass);" "${1:-}" | grep '|' | head -1)"
    [ "${o#*|}" = "0" ] && echo "PASS  RI-F $t: its ${o%%|*} foreign keys (from it and to it) are RESTRICT" || echo "FAIL  RI-F $t: ${o#*|} of ${o%%|*} are not RESTRICT"
  done
}
# §46 (Test 5): a table with no current row on this copy gets one, inside the same rolled-back transaction with the
# triggers off (and so its foreign keys): every NOT NULL column without a default filled by a value of its type.
fixture_row() {  # TABLE — an INSERT for a current row, or nothing when the table has one
  q "SELECT CASE WHEN EXISTS (SELECT 1 FROM $1 WHERE deleted_at IS NULL) THEN '' ELSE
       'INSERT INTO $1 (' || string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum) || ') VALUES (' || string_agg(
         CASE WHEN t.typtype = 'e' THEN quote_literal((SELECT e.enumlabel FROM pg_enum e WHERE e.enumtypid = t.oid ORDER BY e.enumsortorder LIMIT 1)) || '::' || format_type(a.atttypid, NULL)
              WHEN t.typname = 'uuid' THEN 'gen_random_uuid()'
              WHEN t.typname IN ('text', 'varchar') THEN quote_literal('RI-R fixture, rolled back')
              WHEN t.typname IN ('int2', 'int4', 'int8', 'numeric', 'float4', 'float8') THEN '0'
              WHEN t.typname = 'bool' THEN 'false'
              WHEN t.typname IN ('timestamptz', 'timestamp') THEN 'now()'
              WHEN t.typname = 'date' THEN 'current_date'
              WHEN t.typname IN ('json', 'jsonb') THEN quote_literal('{}')
              ELSE 'NULL' END, ', ' ORDER BY a.attnum) || ');' END
       FROM pg_attribute a JOIN pg_type t ON t.oid = a.atttypid
       LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
      WHERE a.attrelid = '$1'::regclass AND a.attnum > 0 AND NOT a.attisdropped AND a.attnotnull AND d.adbin IS NULL"
}
# RI-R refuses both halves alone (§46, REC (b)): deleted_at without the status retired, and the status retired without
# deleted_at. A refusal counts only when it names the table's CHECK, so a fixture refused for another reason fails.
check_status() {  # TABLE [SETUP]
  local chk; chk="$(q "SELECT conname FROM pg_constraint WHERE conrelid = '$1'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ~ 'deleted_at' AND pg_get_constraintdef(oid) ~ 'status' ORDER BY conname LIMIT 1")"
  local fx; fx="$(fixture_row "$1")"
  local out; out="$(tx superuser "SET LOCAL session_replication_role = replica; $fx UPDATE $1 SET deleted_at = now() WHERE ctid = (SELECT ctid FROM $1 WHERE deleted_at IS NULL LIMIT 1);" "${2:-}")"
  refused "$out" && [ -n "$chk" ] && printf '%s' "$out" | has -F "\"$chk\"" && echo "PASS  RI-R $1: deleted_at set without the status retired is refused by its CHECK ($chk)${fx:+, on a fixture row rolled back}: $(first "$out")" || echo "FAIL  RI-R $1: deleted_at set without the status change was not refused by its CHECK (${chk:-none}): $(first "$out")"
  out="$(tx superuser "SET LOCAL session_replication_role = replica; $fx UPDATE $1 SET status = 'retired' WHERE ctid = (SELECT ctid FROM $1 WHERE deleted_at IS NULL LIMIT 1);" "${2:-}")"
  refused "$out" && [ -n "$chk" ] && printf '%s' "$out" | has -F "\"$chk\"" && echo "PASS  RI-R $1: the status retired without deleted_at is refused by its CHECK ($chk): $(first "$out")" || echo "FAIL  RI-R $1: the status retired without deleted_at was not refused by its CHECK (${chk:-none}): $(first "$out")"
}
check_manifest() {  # [SETUP]
  local out; out="$(tx lvrf_app "INSERT INTO hardening_manifest (trigger_name, table_name) VALUES ('verify_ri_h', 'offerings');" "${1:-}")"
  refused "$out" && echo "PASS  RI-H: a write to hardening_manifest as lvrf_app is refused: $(first "$out")" || echo "FAIL  RI-H: a write to hardening_manifest as lvrf_app went through"
}
lines_of() { while IFS= read -r line; do case "$line" in PASS*) ok "${line#PASS  }" ;; FAIL*) bad "${line#FAIL  }" ;; *) echo "$line" ;; esac; done; }
caught() {  # LABEL OUTPUT — a break is caught when the check's output FAILs
  case "$2" in *FAIL*) ok "$1 → caught: $(printf '%s' "$2" | grep -m1 FAIL | cut -c1-200)" ;; *) bad "$1: not caught: $(printf '%s' "$2" | head -2 | tr '\n' ' ')" ;; esac
}

step "2. RI-D: a delete is refused, even as the owner"
for t in "${TABLES[@]}"; do
  [ "$(q "SELECT count(*) FROM pg_trigger WHERE tgrelid = '$t'::regclass AND tgname = '${t}_no_delete' AND tgenabled <> 'D'")" = "1" ] && ok "RI-D $t: ${t}_no_delete is installed and enabled" || bad "RI-D $t: no ${t}_no_delete"
  check_delete "$t" | lines_of
done

step "3. RI-F: every foreign key RESTRICT"
check_fks | lines_of

step "4. RI-R: a table with deleted_at and a status enforces its status change"
WITH_DA=()
for t in "${TABLES[@]}" "${RR_TABLES[@]}"; do
  if [ "$(q "SELECT count(*) FROM information_schema.columns WHERE table_name = '$t' AND column_name IN ('deleted_at', 'status')")" = "2" ]; then WITH_DA+=("$t"); check_status "$t" | lines_of
  else echo "    ($t has no deleted_at with a status: $(q "SELECT coalesce(string_agg(column_name, ', '), 'neither') FROM information_schema.columns WHERE table_name = '$t' AND column_name IN ('deleted_at', 'status', 'retired_at')"); its retirement is covered by RI-D and its own guard)"; fi
done
[ "${#WITH_DA[@]}" -ge 1 ] && ok "RI-R ran on: ${WITH_DA[*]}" || bad "RI-R ran on no table"
for t in "${RR_TABLES[@]}"; do printf ' %s ' "${WITH_DA[@]}" | has -F " $t " || bad "RI-R did not run on $t (REC (b))"; done
[ "$(q "SELECT count(*) FROM pg_constraint WHERE contype = 'c' AND conname IN ($(printf "'%s_retired_with_status'," "${RR_TABLES[@]}" | sed 's/,$//'))")" = "${#RR_TABLES[@]}" ] \
  && ok "RI-R: each of the ${#RR_TABLES[@]} tables carries its <table>_retired_with_status CHECK (0058)" || bad "RI-R: a <table>_retired_with_status CHECK is missing"

step "5. RI-H: the manifest is not lvrf_app's to write"
[ "$(q "SELECT has_table_privilege('lvrf_app', 'hardening_manifest', 'INSERT') OR has_table_privilege('lvrf_app', 'hardening_manifest', 'UPDATE') OR has_table_privilege('lvrf_app', 'hardening_manifest', 'DELETE')")" = "f" ] && ok "RI-H: lvrf_app holds no INSERT, UPDATE or DELETE on hardening_manifest" || bad "RI-H: lvrf_app holds a write privilege on hardening_manifest"
check_manifest | lines_of

step "6. Breaks, each inside a rolled-back transaction, caught, then the control"
# The break's table: one whose row no other row references, so only the trigger can refuse its delete.
T0="$(for t in "${TABLES[@]}"; do [ "$(q "SELECT count(*) FROM pg_constraint WHERE contype = 'f' AND confrelid = '$t'::regclass")" = "0" ] && { echo "$t"; break; }; done)"
[ -n "$T0" ] || { bad "no listed table is unreferenced"; exit 1; }
caught "RI-D: ${T0}_no_delete dropped" "$(check_delete "$T0" "DROP TRIGGER ${T0}_no_delete ON $T0;")"
check_delete "$T0" | sed 's/^PASS  /PASS  control: /' | lines_of
FK="$(q "SELECT conname FROM pg_constraint WHERE contype = 'f' AND conrelid = 'offering_capabilities'::regclass AND confrelid = 'offerings'::regclass")"
FKDEF="$(q "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = '$FK'")"
CASCADE="ALTER TABLE offering_capabilities DROP CONSTRAINT $FK; ALTER TABLE offering_capabilities ADD CONSTRAINT $FK ${FKDEF/ON DELETE RESTRICT/} ON DELETE CASCADE;"
caught "RI-F: $FK set back to CASCADE (as it was before 0057)" "$(check_fks "$CASCADE")"
check_fks | sed 's/^PASS  /PASS  control: /' | lines_of
RCHK="$(q "SELECT conname FROM pg_constraint WHERE conrelid = '${WITH_DA[0]}'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ~ 'deleted_at' AND pg_get_constraintdef(oid) ~ 'status' ORDER BY conname LIMIT 1")"
caught "RI-R: $RCHK dropped" "$(check_status "${WITH_DA[0]}" "ALTER TABLE ${WITH_DA[0]} DROP CONSTRAINT $RCHK;")"
check_status "${WITH_DA[0]}" | sed 's/^PASS  /PASS  control: /' | lines_of
caught "RI-H: INSERT on hardening_manifest granted to lvrf_app" "$(check_manifest "GRANT INSERT ON hardening_manifest TO lvrf_app;")"
check_manifest | sed 's/^PASS  /PASS  control: /' | lines_of
[ "$(q "SELECT has_table_privilege('lvrf_app', 'hardening_manifest', 'INSERT')")" = "f" ] && [ "$(q "SELECT confdeltype FROM pg_constraint WHERE conname = '$FK'")" = "r" ] \
  && [ "$(q "SELECT count(*) FROM pg_constraint WHERE conname = '$RCHK'")" = "1" ] && [ "$(q "SELECT count(*) FROM pg_trigger WHERE tgname = '${T0}_no_delete'")" = "1" ] \
  && ok "after the breaks: each was rolled back (the trigger, the FK's RESTRICT, the CHECK and the manifest's grants as hardened)" || bad "after the breaks: the state differs"

PASS="$(grep -c P "$TALLY_FILE" || true)"; FAIL="$(grep -c F "$TALLY_FILE" || true)"; rm -f "$TALLY_FILE"
echo
echo "==> ${PASS} passed, ${FAIL} failed"
REACHED_TALLY=1
[ "$FAIL" = "0" ]
