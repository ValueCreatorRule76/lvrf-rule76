// §30 D4 (Brad, 24 Nov 2026): a hardening message's "LVRF: <table>:" prefix leaves the screen, not the record. The
// prefix tells an operator in psql which table refused; the person reads the sentence. `refusals.message` keeps the
// raw text (handleGovernanceError records it before answering), so earlier refusals are never rewritten.
import type { NextFunction, Request, Response } from 'express';

// "LVRF: <table>: " (with the row's id where the message names one), or a bare "LVRF: " (lvrf_block_ai_actual's).
const PREFIX = /^LVRF: (?:[a-z_]+(?: [0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?: )?/;

const UUID = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';

// §40 item 12 (D5, Brad 8 Dec 2026): six raises name their row with no colon after the id ("LVRF: value_run <id> is
// locked"), so the prefix above leaves the table and the full id on screen. Each has its plain sentence here, on the
// server; the raise text, hardening.sql and refusals.message are unchanged.
export const PLAIN_RAISE: readonly { raise: RegExp; sentence: string }[] = [
  { raise: new RegExp(`^LVRF: value_run ${UUID} is locked\\b`),
    sentence: "This run is locked, so it can't be changed. To change it, start a new run that supersedes it." },
  { raise: new RegExp(`^LVRF: evidence ${UUID} is AI-sourced\\b`),
    sentence: 'This evidence came from AI and stays marked so. Opening its citation records that a person checked the source; it does not change where the text came from.' },
  { raise: new RegExp(`^LVRF: evidence ${UUID} citation resolution is final\\b`),
    sentence: "This evidence's citation has been opened, and that can't be undone or rewritten. Supersede the evidence instead." },
  { raise: new RegExp(`^LVRF: institution ${UUID} would have \\d+ current entities\\b`),
    sentence: 'This account already has its legal entity; an account has only one. Correct it by superseding it.' },
  { raise: new RegExp(`^LVRF: account ${UUID} would have \\d+ current reference-example markers\\b`),
    sentence: 'This account already has its reference-example marker; an account has only one. Supersede it instead.' },
  { raise: new RegExp(`^LVRF: erratum ${UUID} is final\\b`),
    sentence: 'This erratum is final: it records what a sealed run got wrong, who said so and when. A further finding is a further erratum.' },
  // Three more, found by the check over every raise (scripts/check_raise_screen.ts) while building §40: each names a
  // table on screen. Not among the six the plan named; reported to Brad.
  { raise: /^LVRF: value_outcome_evidence \(outcome /,
    sentence: "An outcome's evidence can change only through a recorded act by a person, and none was recorded." },
  { raise: /^LVRF: value_outcomes: a measurement is withdrawn only with its record of what is withdrawn \(outcome_withdrawals\)\./,
    sentence: 'A measurement is withdrawn only with its record of what is withdrawn.' },
  { raise: /^LVRF: value_outcomes: a commitment is withdrawn only with its record of what is withdrawn \(outcome_withdrawals\)\./,
    sentence: 'A commitment is withdrawn only with its record of what is withdrawn.' },
];

/** The sentence a person reads: the prefix dropped and its first letter capitalized; anything else unchanged. */
export function screenMessage(text: string): string {
  const plain = PLAIN_RAISE.find((p) => p.raise.test(text));
  if (plain) return plain.sentence;
  if (!PREFIX.test(text)) return text;
  const t = text.replace(PREFIX, '');
  // A sentence's first word is capitalized; a message that begins with an id or a name is left as it is.
  return /^[a-z]+\b/.test(t) && !/^[0-9a-f]{8}-[0-9a-f]{4}-/.test(t) ? t.charAt(0).toUpperCase() + t.slice(1) : t;
}

const onScreen = (v: unknown): unknown => (typeof v === 'string' ? screenMessage(v) : Array.isArray(v) ? v.map((x) => (typeof x === 'string' ? screenMessage(x) : x)) : v);

/** Every JSON response: its top-level `message`, and each line of `blockers` and `issues`, as the person reads them. */
export function screenMessages() {
  return (_req: Request, res: Response, next: NextFunction) => {
    const json = res.json.bind(res);
    res.json = (body?: unknown) => {
      if (body && typeof body === 'object' && !Array.isArray(body)) {
        const b = body as Record<string, unknown>;
        if ('message' in b || 'blockers' in b || 'issues' in b) {
          const out = { ...b };
          for (const k of ['message', 'blockers', 'issues']) if (k in out) out[k] = onScreen(out[k]);
          return json(out);
        }
      }
      return json(body);
    };
    next();
  };
}
