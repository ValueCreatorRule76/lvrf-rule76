import { cloneElement, isValidElement, type ReactElement, type ReactNode } from 'react';

/**
 * A printed date is never broken across lines (LVRF_PLAN §44, Gate A ruling, Brad 17 Dec 2026). Found at Gate A: the
 * story's closing paragraph printed "issued 2026-12-" on one line and "17 (UTC)" on the next. Main broke it the same
 * way with the same record hash; where the break fell depended on the hash before the date. The record line has its own
 * rows (printText.ts `recordRows`); this covers the body text.
 *
 * Each date (ISO, "2026-12-17", or a day, "26 Oct 2026") goes in a `white-space: nowrap` span marked `data-date`. No
 * character is added, so the text a reader searches or copies is the text as typed.
 */
const MONTH = 'Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?';
export const DATE_PATTERN = `\\b\\d{4}-\\d{2}-\\d{2}\\b|\\b\\d{1,2} (?:${MONTH}) \\d{4}\\b`;

/** A string with each date in its own nowrap span; the string itself when it has none. */
export function keepDates(s: string): ReactNode {
  const re = new RegExp(DATE_PATTERN, 'g');
  const out: ReactNode[] = [];
  let last = 0;
  for (const m of s.matchAll(re)) {
    const at = m.index ?? 0;
    if (at > last) out.push(s.slice(last, at));
    out.push(<span key={out.length} className="whitespace-nowrap" data-date="">{m[0]}</span>);
    last = at + m[0].length;
  }
  if (out.length === 0) return s;
  if (last < s.length) out.push(s.slice(last));
  return out;
}

// Elements whose children must stay plain text, or are not laid out as lines of text.
const LEAVE = new Set(['option', 'textarea', 'title', 'style', 'script', 'svg', 'select', 'input']);

function walk(n: ReactNode): ReactNode {
  if (typeof n === 'string') return keepDates(n);
  if (Array.isArray(n)) return n.map(walk);
  if (!isValidElement(n)) return n;
  const el = n as ReactElement<{ children?: ReactNode }>;
  // A host element, a fragment, or a component given children here (a Card, a Link): its children are this JSX's own.
  if ((typeof el.type === 'string' && LEAVE.has(el.type)) || el.props.children === undefined) return n;
  return cloneElement(el, { children: walk(el.props.children) });
}

/**
 * Keeps whole every date among its children's text: the strings in this component's own JSX, through elements,
 * fragments and the children it passes to components. What a child component renders from its own props is its own;
 * a component that prints a date wraps its own output.
 */
export function KeepDates({ children }: { children: ReactNode }) {
  return <>{walk(children)}</>;
}
