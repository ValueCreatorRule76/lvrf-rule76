/**
 * §40 item 7(b), D4 (Brad, 8 Dec 2026): a pack measure's heading is its name up to the first " (", and the parenthetical
 * opens the line below, before the definition. Display only: the name itself is the record's, and is shown whole
 * across the two (and in full in every confirmation).
 */
export function splitMeasureName(name: string): { short: string; rest: string | null } {
  const i = name.indexOf(' (');
  return i > 0 ? { short: name.slice(0, i), rest: name.slice(i + 1) } : { short: name, rest: null };
}
