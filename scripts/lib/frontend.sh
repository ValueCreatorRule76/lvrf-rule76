# The page server for a verify script's browser walk (deps-dec's Gate A, Brad 7 Dec 2026: prove the production build,
# not only the dev server, whenever the bundler changes). Sourced after the script's ok/bad, VITE_PORT and BASE, and
# after its EXIT trap; it adds nothing to a script run as before.
#
#   LVRF_PREVIEW_DIST unset   start_frontend starts the vite dev server, as every script always has.
#   LVRF_PREVIEW_DIST=<dir>   preview_first serves that built folder with `vite preview` (the same /api proxy, to the
#   LVRF_PREVIEW_BUNDLE=       script's own API) BEFORE ANY CHECK, fetches the page's HTML and requires it to reference
#     "index-X.js index-Y.css" exactly the clean build's bundle names: every index-*.js and index-*.css the page names,
#                            as a set, equal to LVRF_PREVIEW_BUNDLE. Anything else fails the script and stops it there.
#                            start_frontend then starts nothing (the preview is already serving). Breaks that edit source
#                            need the dev server's reload, so a script skips them under preview_mode and says so.
preview_mode() { [ -n "${LVRF_PREVIEW_DIST:-}" ]; }

preview_first() {  # LOG — in preview mode only: serve the build, check its bundle names, before any other check
  preview_mode || return 0
  [ -n "${LVRF_PREVIEW_BUNDLE:-}" ] || { bad "preview: LVRF_PREVIEW_BUNDLE is not set (the clean build's index-*.js and index-*.css): stopped before any other check"; exit 1; }
  [ -f "$LVRF_PREVIEW_DIST/index.html" ] || { bad "preview: $LVRF_PREVIEW_DIST/index.html not found: stopped before any other check"; exit 1; }
  (cd client && LVRF_API_PROXY="$BASE" npx vite preview --outDir "$LVRF_PREVIEW_DIST" --port "$VITE_PORT" --strictPort > "$1" 2>&1 < /dev/null &)
  for _ in $(seq 1 60); do /usr/bin/curl -s -o /dev/null "http://localhost:$VITE_PORT/" && break; sleep 0.5; done
  local got want
  got="$(/usr/bin/curl -s "http://localhost:$VITE_PORT/" | grep -oE 'index-[A-Za-z0-9_-]+\.(js|css)' | sort -u | tr '\n' ' ' | sed 's/ $//')"
  want="$(printf '%s\n' $LVRF_PREVIEW_BUNDLE | sort -u | tr '\n' ' ' | sed 's/ $//')"
  if [ -n "$got" ] && [ "$got" = "$want" ]; then
    ok "preview: the page references exactly the clean build's bundle ($got), served by vite preview from $LVRF_PREVIEW_DIST"
  else
    bad "preview: the page references [$got], not the clean build's [$want]: stopped before any other check"
    exit 1
  fi
}

start_frontend() {  # LOG — the dev server, unless the preview is already serving
  preview_mode && return 0
  (cd client && LVRF_API_PROXY="$BASE" npx vite --port "$VITE_PORT" --strictPort > "$1" 2>&1 < /dev/null &)
}
