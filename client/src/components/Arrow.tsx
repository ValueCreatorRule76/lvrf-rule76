/**
 * → drawn, not typed (LVRF_PLAN §44, Gate A ruling, Brad 17 Dec 2026). No face the app self-hosts carries U+2192, so a
 * typed arrow printed in a fallback Type 3 face, out of order in the PDF's text. Here the word "to" is laid out in the
 * line, painted transparent so the PDF keeps it in order ("Run 1 to run 2" searches and copies whole) and a screen reader
 * reads it, and the arrow is drawn over it in the text's own colour. Chrome culls clipped text (`sr-only`) from a
 * print, so the word stays in flow and unclipped.
 */
export function Arrow() {
  return (
    <span className="relative inline-block" data-testid="arrow">
      <span className="text-transparent" data-arrow-word="">to</span>
      <svg viewBox="0 0 12 8" preserveAspectRatio="none" aria-hidden="true" className="absolute left-0 top-1/2 h-[.6em] w-full -translate-y-1/2 overflow-visible">
        <path d="M0 4h11M8 1l3 3-3 3" fill="none" stroke="currentColor" strokeWidth={1.2} vectorEffect="non-scaling-stroke" />
      </svg>
    </span>
  );
}
