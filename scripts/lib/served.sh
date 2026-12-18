# A break is walked only once it is served (LVRF_PLAN §45 item 3; Brad, 7 Dec 2026, from §39's Gate A, where
# verify_steward_safety's break S2 went uncaught once in four runs, as if never applied). Sourced by finish.sh, so every
# verify script has it. Each script's edit() and restore() call it in place of a fixed sleep:
#
#   tok="$(served_token FILE)"        before the file is written
#   served_wait FILE "$tok"           after: returns once the change is served, or prints a FAIL naming the file as
#                                     "not applied" and returns 1 (callers add `|| true`: the FAIL is the result)
#
#   - a client file (client/…): served when the module Vite serves for it (http://localhost:$VITE_PORT/<path>) differs
#     from the one served before the write. Not served within 20 s, the file is touched once to raise a fresh change
#     event and waited for 20 s more (verify_run_page's helper, made shared). If Vite is not answering, nothing is
#     served yet and the next start serves the file as written: no wait.
#   - a server file (server/…): the API runs as `npx tsx server/index.ts`, with no watcher, so a server edit is served
#     when the script restarts its API. served_wait records it; served_api_restarted, run after every start of the
#     API (finish.sh wraps each script's start_server), confirms the API listening on $PORT now is a new process
#     (another pid than at the write) and answers, or fails each recorded file as "not applied" (§45 D2: a pid change
#     and an answer; the §45 plan said tsx watch restarts its child, but no script runs a watcher).
#   - any other file (db/, scripts/, a fixture): read when it is next used; no wait.
#   - a write that leaves the file as it was (a restore of a file never changed): nothing to serve; no wait.
SERVED_PENDING=""
served_rel() {  # FILE — its path from the repo root
  local f="$1"
  case "$f" in /*) f="${f#"$PORTS_ROOT"/}" ;; ./*) f="${f#./}" ;; esac
  echo "$f"
}
served_module() {  # REL — what Vite answers for it (status and body), hashed; empty if Vite does not answer at all
  # An error answer counts: a break made in two edits passes through a file Vite cannot transform, and its error shows
  # Vite read the new file (verify_d1's FL, §45's trial regression).
  local vp="${SERVED_VITE_PORT:-${VITE_PORT:-}}" body code
  [ -n "$vp" ] || return 0
  body="$(curl -s --max-time 5 -w '\n%{http_code}' "http://localhost:$vp/${1#client/}" 2>/dev/null || true)"
  code="${body##*$'\n'}"
  case "$code" in ''|000) return 0 ;; esac
  printf '%s' "$body" | shasum | cut -c1-40
}
served_token() {  # FILE — "<file's sha>|<what is served now>"
  local rel fsha; rel="$(served_rel "$1")"
  fsha="$(shasum "$1" 2>/dev/null | cut -c1-40)"
  case "$rel" in
    client/*) echo "$fsha|$(served_module "$rel")" ;;
    server/*) echo "$fsha|$(by_port "${SERVED_API_PORT:-${PORT:-0}}" | head -1)" ;;
    *) echo "$fsha|" ;;
  esac
}
served_wait() {  # FILE TOKEN
  local rel fsha before i now; rel="$(served_rel "$1")"
  fsha="$(shasum "$1" 2>/dev/null | cut -c1-40)"
  [ "$fsha" = "${2%%|*}" ] && return 0
  before="${2#*|}"
  case "$rel" in
    client/*)
      [ -n "$before" ] || return 0
      for i in $(seq 1 40); do now="$(served_module "$rel")"; [ -n "$now" ] && [ "$now" != "$before" ] && return 0; sleep 0.5; done
      touch "$1"
      for i in $(seq 1 40); do now="$(served_module "$rel")"; [ -n "$now" ] && [ "$now" != "$before" ] && return 0; sleep 0.5; done
      echo "  FAIL  $1: not applied: Vite never served the change (40 s), so the walk would read the old code"
      FAIL=$((${FAIL:-0} + 1)); return 1 ;;
    server/*)
      local fn; for fn in ${SERVED_START_FNS:-start_server restart}; do served_wrap "$fn"; done
      SERVED_PENDING="$SERVED_PENDING $rel|${before:--}"; return 0 ;;
    *) return 0 ;;
  esac
}
served_api_restarted() {  # after the API starts: every server file written since its last start is served by it
  local e rel pid now port="${SERVED_API_PORT:-${PORT:-0}}"
  [ -n "$SERVED_PENDING" ] || return 0
  now="$(by_port "$port" | head -1)"
  for e in $SERVED_PENDING; do
    rel="${e%%|*}"; pid="${e##*|}"
    if [ -n "$now" ] && [ "$now" != "$pid" ] && port_answers "$port"; then :
    else echo "  FAIL  $rel: not applied: the API on $port is ${now:+still pid $now, }not a process started after the write"; FAIL=$((${FAIL:-0} + 1)); fi
  done
  SERVED_PENDING=""
}
served_wrap() {  # FUNCTION — after each call, run served_api_restarted; keep the function's own status
  declare -F "$1" > /dev/null || return 0
  declare -F "_served_orig_$1" > /dev/null && return 0
  eval "_served_orig_$(declare -f "$1")"
  eval "$1() { local _rc=0; _served_orig_$1 \"\$@\" || _rc=\$?; served_api_restarted; return \$_rc; }"
}
# Each break's walk log under its own name (§45 item 3): keep_log FILE LABEL copies FILE beside itself as
# <name>_<NN>_<label>.<ext>, NN counting up, so the next walk writing FILE cannot overwrite it; finish.sh's
# keep_evidence then carries every copy into the run's evidence.
SERVED_LOGS=0
keep_log() {  # FILE LABEL
  [ -f "$1" ] || return 0
  SERVED_LOGS=$((SERVED_LOGS + 1))
  local base="${1%.*}" ext="${1##*.}" label; label="$(printf '%s' "${2:-walk}" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-60)"
  cp -p "$1" "${base}_$(printf '%02d' "$SERVED_LOGS")_${label}.${ext}"
}
