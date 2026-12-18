#!/usr/bin/env bash
# Seal a gate's evidence folder (LVRF_PLAN §45 item 8; Brad, 18 Dec 2026: evidence folders keep logs, PDFs, checksums and
# diffs, not build trees — f74497f's was 841 MB and 71,570 files, 71,038 of them the regression scripts' tmp/ folders).
#
#   scripts/lib/seal_evidence.sh DIR
#
# Refuses, naming each, a folder holding a Chrome profile (a folder with "Local State"), a node_modules, a compile cache
# (node-compile-cache, tsx-<uid>, .vite), a worktree (a folder with a .git file) or a .git folder: nothing is changed.
# Otherwise sets every file 600 and every folder 700, writes SHA256SUMS (every file but itself, sorted, paths from DIR),
# sets it 600, and prints the file count and size. Exit 0 sealed, 1 refused, 2 usage.
set -euo pipefail
[ "$#" = 1 ] && [ -d "$1" ] || { echo "usage: seal_evidence.sh DIR"; exit 2; }
cd "$1"
BAD="$( { find . -name 'Local State' -type f | sed 's#/Local State$#  (a Chrome profile)#'
          find . -name node_modules -prune -print | sed 's#$#  (node_modules)#'
          find . \( -name node-compile-cache -o -name 'tsx-*' -o -name .vite \) -type d -prune -print | sed 's#$#  (a compile cache)#'
          find . -name .git -type f | sed 's#/\.git$#  (a worktree)#'
          find . -name .git -type d -prune -print | sed 's#$#  (a .git folder)#'; } | sort -u)"
if [ -n "$BAD" ]; then
  echo "REFUSED: $PWD holds what evidence must not (nothing changed):"
  echo "$BAD" | sed 's/^/  /'
  exit 1
fi
find . -type d -exec chmod 700 {} +
find . -type f -exec chmod 600 {} +
rm -f SHA256SUMS
find . -type f ! -name SHA256SUMS -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 > SHA256SUMS
chmod 600 SHA256SUMS
echo "sealed $PWD: $(wc -l < SHA256SUMS | tr -d ' ') files in SHA256SUMS, $(du -sh . | cut -f1); files 600, folders 700"
