# A section that prints no lines fails (LVRF_PLAN §45 item 4; Brad, 19 Nov 2026, from S5's Gate A, where a walk's
# deep checks never ran and the script still reported 180/0).
#
#   empty_sections LOG   prints each section header ("==> …", as every verify script's step() writes it) followed by no
#                        PASS or FAIL line before the next header or the end; the tally lines ("==> N passed, M
#                        failed", "==> setup …", "==> cases …") are not sections.
#
# run_regression.sh applies it to every script's log (EMPTY-SECTION), so every section of every script is held to it on
# every run, rather than a call placed in each section. The audit behind it (every log kept since 65abbb7, all modes):
# two sections ever ended empty, verify_cleanup_dec's "2b. The client and the browser" and verify_runs_list's
# "3. Server", both starting servers with no check that they answered; each now checks.
empty_sections() {
  awk '/^==> [0-9]+ passed|^==> setup|^==> cases/ { next }
       /^==> / { if (h != "" && n == 0) print h; h = $0; n = 0; next }
       /^ *(PASS|FAIL) / { n++ }
       END { if (h != "" && n == 0) print h }' "$1"
}
