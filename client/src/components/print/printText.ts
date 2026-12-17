/** S3 (LVRF_PLAN §22): the print family's constants and helpers, apart from its components (PrintFamily.tsx). */

/** A CSS string literal: the record line is set as a margin box's `content`, so it is escaped as CSS, not HTML. */
export function cssString(s: string): string {
  return '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\r?\n/g, '\\A ') + '"';
}

/** The kicker on paper: Barlow Condensed (CLAUDE.md's condensed face), in --gold-ink (AMENDMENT-004: small gold text on light). */
export const KICKER_PRINT = 'print:font-condensed print:text-[8pt] print:font-semibold print:tracking-[.2em] print:text-gold-ink';

/** The record line's estimated width in points: 7pt Barlow Condensed, about 2.8pt a character and 3.2pt a hex digit. */
function linePt(l: string): number {
  const hex = (l.match(/[0-9a-f]{64}/g) ?? []).length * 64;
  return (l.length - hex) * 2.8 + hex * 3.2;
}

/**
 * §44 item 3 (D1, Brad 17 Dec 2026; from §42's Gate B): the record line is broken into rows by the code, only at its
 * " · " joints, and its margin box is `white-space: pre`, so the browser never wraps inside a part. No joiner character
 * is left in the text (the earlier joiners, U+2060 and the no-break spaces, are gone), so a date searches and copies as typed. Each
 * row is kept under the narrower of US Letter's and A4's boxes (Brad's change: the check covers both): about 433pt on a
 * body page and 397pt on the cover at A4, so the rows are set to 410pt and 370pt. A row that ends at a joint keeps its
 * "·", with the part it follows.
 */
export const ROW_PT = { body: 410, cover: 370 };
export function recordRows(lines: string[], maxPt: number): string[] {
  const rows: string[] = [];
  for (const line of lines) {
    const parts = line.split(' · ');
    let row = '';
    parts.forEach((part, i) => {
      const piece = i === parts.length - 1 ? part : part + ' ·';
      const next = row ? row + ' ' + piece : piece;
      if (row && linePt(next) > maxPt) { rows.push(row); row = piece; } else row = next;
    });
    rows.push(row);
  }
  return rows;
}

/**
 * The bottom margins that hold a record line of these rows, in points: the body pages' and the cover's. 9.75pt a row
 * (measured, 19 Nov 2026). Never smaller than the page's own margin (0.75in body, 0.6in cover), so a one-row record
 * line prints as before.
 */
export function recordLineFeet(lines: string[]): { body: number; cover: number } {
  return {
    body: Math.max(54, recordRows(lines, ROW_PT.body).length * 9.75 + 26),
    cover: Math.max(43.2, recordRows(lines, ROW_PT.cover).length * 9.75 + 26),
  };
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
