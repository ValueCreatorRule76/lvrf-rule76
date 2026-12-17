// §40 item 8 (D2, Brad, 8 Dec 2026): a one-line plain meaning beside each erratum. The platform's line
// (lvrf_erratum_line) is shown exactly as it is; these sentences sit beside it, on screen and in the printed
// value case. Never in the story: an issued story's words are what its hash covers.
export const ERRATUM_MEANING: Record<string, string> = {
  non_customer_credit: "Some of this score's points rest on someone who doesn't work at the customer; under today's rules they would not count.",
  unsourced_figure: "A figure in this run has no source on record, so it can't be relied on.",
  misstated_finding: "One of this run's findings says something its sealed record doesn't support.",
  link_correction: 'Evidence links were corrected after the run was sealed; the sealed score stays as it was.',
};

/**
 * The sentences for a run's current errata kinds, each once, in the order given: the order of the run's erratum line
 * (§44 item 2, from §42's Gate B: the server sends the kinds as lvrf_run_erratum_line orders the errata).
 */
export function erratumMeanings(kinds: readonly string[]): string[] {
  return [...new Set(kinds)].filter((k) => k in ERRATUM_MEANING).map((k) => ERRATUM_MEANING[k]);
}
