/** S3 (LVRF_PLAN §22): the print family's constants and helpers, apart from its components (PrintFamily.tsx). */

/** A CSS string literal: the record line is set as a margin box's `content`, so it is escaped as CSS, not HTML. */
export function cssString(s: string): string {
  return '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\r?\n/g, '\\A ') + '"';
}

/** The kicker on paper: Barlow Condensed (CLAUDE.md's condensed face), in --gold-ink (AMENDMENT-004: small gold text on light). */
export const KICKER_PRINT = 'print:font-condensed print:text-[8pt] print:font-semibold print:tracking-[.2em] print:text-gold-ink';

/**
 * The bottom margins that hold a record line of these lines, in points: the body pages' and the cover's. The record line
 * is set at 7pt Barlow Condensed, about 2.8pt a character and 3.2pt a hex digit, 9.75pt a line (measured, 19 Nov 2026);
 * it wraps at about 430pt on a body page and 390pt on the cover, where "Page 1 of N" shares the band. Never smaller
 * than the page's own margin (0.75in body, 0.6in cover), so a one-line record line prints as before.
 */
export function recordLineFeet(lines: string[]): { body: number; cover: number } {
  const width = (l: string) => { const hex = (l.match(/[0-9a-f]{64}/g) ?? []).length * 64; return (l.length - hex) * 2.8 + hex * 3.2; };
  const rows = (w: number) => lines.reduce((n, l) => n + Math.max(1, Math.ceil(width(l) / w)), 0);
  return { body: Math.max(54, rows(430) * 9.75 + 26), cover: Math.max(43.2, rows(390) * 9.75 + 26) };
}

/**
 * §40 item 13 (D7, Brad 8 Dec 2026): a date in the record line never breaks across lines ("2026-" then "12-08"). A word
 * joiner (U+2060) after each of its hyphens forbids the break; the text a reader copies is otherwise the same, and the
 * PDF checks compare with U+2060 removed.
 */
export const DATE_JOINER = '\u2060';
/**
 * §42 item 4 (Brad, 8 Dec 2026): "printed" stays on the line of the date it introduces. The space between them is a
 * no-break space (U+00A0); so are the spaces inside a date written as a day ("8 Dec 2026", the point of view's). The
 * PDF checks read it as a space.
 */
export const PRINTED_JOINER = '\u00A0';
export function joinDates(s: string): string {
  return s.replace(/\b(\d{4})-(\d{2})-(\d{2})\b/g, `$1-${DATE_JOINER}$2-${DATE_JOINER}$3`)
    .replace(/\b([Pp]rinted) (?=\d)/g, `$1${PRINTED_JOINER}`)
    .replace(/\b(\d{1,2}) ([A-Z][a-z]{2}) (\d{4})\b/g, `$1${PRINTED_JOINER}$2${PRINTED_JOINER}$3`);
}

export const TAGLINE = 'Rule 76 — No Excuses. Play Like A Champion.';

/**
 * §39 (Brad, 7 Dec 2026, D1 and its addition): only a value case's Print button records a print (a print_request, O4).
 * The browser's own print, and any print of a story (whose print record is still on 3.1), records nothing, and the
 * record line on every printed page says so.
 */
export const NOT_RECORDED = 'not a recorded print: only LVRF’s Print button records one';
/** §39 (D3): with Margins: None the browser drops the @page margin boxes that carry the banners and the record line. */
export const MARGINS_NOTE = 'Print with Margins: Default. With Margins: None the browser drops the banners and the record line from every page.';
