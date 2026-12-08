/**
 * §40 item 12 (D5; Brad, 8 Dec 2026): every RAISE EXCEPTION in db/hardening.sql, as a person reads it. Each raise's
 * text (its adjacent literals joined; the first % after "LVRF: <word> " filled with a row id, any other % with 7) is
 * passed through server/lib/screenMessage.ts; what reaches the screen must carry no table name (a snake_case word that
 * names a table in db/schema.ts) and no UUID. Read only: it reads two files and prints. Exits 1 on any failure.
 *
 *   npx tsx scripts/check_raise_screen.ts [hardening.sql]
 */
import { readFileSync } from 'node:fs';
import { screenMessage } from '../server/lib/screenMessage.js';

const file = process.argv[2] ?? 'db/hardening.sql';
const sql = readFileSync(file, 'utf8');
const schema = readFileSync('db/schema.ts', 'utf8');
// The tables, by their SQL names, from db/schema.ts's pgTable('...') calls.
const tables = new Set([...schema.matchAll(/pgTable\(\s*'([a-z_]+)'/g)].map((m) => m[1]));
const ID = '0b9a7c1e-1111-4222-8333-944455556666';
const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/;

// Strip line comments so a commented-out raise is not read.
const body = sql.split('\n').map((l) => l.replace(/--.*$/, '')).join('\n');
const raises: { line: number; text: string }[] = [];
const re = /RAISE\s+EXCEPTION\s+((?:'(?:[^']|'')*'\s*)+)/g;
let m: RegExpExecArray | null;
while ((m = re.exec(body))) {
  const lits = [...m[1].matchAll(/'((?:[^']|'')*)'/g)].map((x) => x[1].replace(/''/g, "'"));
  let text = lits.join('');
  let first = true;
  text = text.replace(/%/g, (_s, off: number) => {
    const before = text.slice(0, off);
    const isId = first && /^LVRF: [a-z_]+ $/.test(before);
    first = false;
    return isId ? ID : '7';
  });
  raises.push({ line: body.slice(0, m.index).split('\n').length, text });
}
const nonLiteral = (body.match(/RAISE\s+EXCEPTION\b/g) ?? []).length - raises.length;

let bad = 0;
for (const r of raises) {
  const shown = screenMessage(r.text);
  const named = [...shown.matchAll(/\b[a-z]+(?:_[a-z]+)+\b/g)].map((x) => x[0]).filter((w) => tables.has(w));
  const why = [UUID.test(shown) ? 'a UUID' : '', named.length ? `table ${named.join(', ')}` : ''].filter(Boolean);
  if (why.length) { bad++; console.log(`LEAKS ${file}:${r.line}: ${why.join(' and ')}: ${shown.slice(0, 160)}`); }
}
console.log(`${raises.length} literal RAISE EXCEPTIONs read; ${raises.length - bad} read clean on screen, ${bad} leak; ${nonLiteral} not a literal (not read)`);
process.exit(bad === 0 && raises.length > 0 ? 0 : 1);
