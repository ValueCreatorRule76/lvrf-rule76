# LVRF — Working Constitution

**Learning Value Realization Framework.** A Chapel of the Rule76 Living Cathedral,
sibling to CVAF. This file is normative for all agent-assisted work in this repo.
Read it before writing code.

---

## What this product is

A **vendor-facing value engineering instrument.** Its user is a value engineer or
account executive at a learning vendor. Its audience is **the customer's CFO**. Its
output is a defensible document — the Realization Record — that makes a renewal or
expansion survive procurement.

It is **not** an LMS, an LXP, or a learning experience. Learners and coaches are
*subjects of measurement*, not users of the system.

If a proposed feature serves a learner's experience rather than a value engineer's
argument, it is out of scope for 1.x. Say so rather than building it.

### The two spines

Two users, two spines. Enums are in `db/schema.ts`.

- **Value spine** (7 stages, the operator) — `baseline → attach → model → commit →
  measure → verify → return`. Primary workflow. Mirrors CVAF's ECC spine.
- **Learning spine** (13 stages, the subject) — nests *inside* `attach`/`measure` as the
  mechanism producing capability change. Its terminal stage `return_to_rule76` is a
  **write**, not a label; two prior documents truncated it at `teach`, which is a defect.

---

## Non-negotiable rules

These encode failures already paid for in CVAF 1.2. Violating them recreates known bugs.

1. **Zero is data.** Numeric fields are `NOT NULL` with CHECK ranges that include zero.
   Never coerce `0` to null/blank. An assessment score of 0 and a baseline of 0 are both
   legitimate.
2. **No hard deletes on governed objects.** Every FK is `ON DELETE RESTRICT`. Retirement
   is `deleted_at` plus a status change. `hardening.sql` installs a `BEFORE DELETE`
   trigger that raises — do not work around it.
3. **The audit log and heartbeat are append-only.** `UPDATE`, `DELETE` and `TRUNCATE`
   are revoked from `lvrf_app` at the database level. Do not add routes that attempt them.
   **Since OWN-1 (19 Oct 2026) this binds the role itself:** `lvrf_owner` (NOLOGIN) owns
   the database and every object; `lvrf_app` owns nothing and holds no `DELETE`,
   `TRUNCATE` or `CREATE` anywhere, so it cannot re-grant itself these privileges or drop
   or disable a trigger. `hardening.sql` section 24 and deploy step 5d refuse otherwise.
   A new table the app must `UPDATE` goes into `db/ownership.sql`'s list, and that file
   is re-run after the migration.
4. **A human authorizes.** AI may draft a reflection or recommend a lever. AI may never
   be the assessor of record, the reviewer of a reflection, or the verifier of a value
   outcome. Enforced in CHECK constraints; keep it enforced in the API.
5. **Provenance is required on evidence.** Evidence without a named source is an
   assertion. `provenance` is `NOT NULL` on `evidence`.
6. **The disclosure gate is visible.** A record that is not `verified` must *render* as
   unverified. Never suppress the banner to make a document look finished.
7. **Never `npm audit fix --force`.**
8. **Back up before migrating.** `pg_dump -Fc` before any schema change against a
   database with data in it.
9. **Verification never writes on prod.** Verify scripts, fixtures and exercises of the
   system run on throwaway clones. Prod holds case evidence and the acts of named people only;
   a row entered on prod to exercise the system is marked as such and never deleted (C3, Brad,
   26 Oct 2026).
10. **Steward acts are performed by the steward, never on their behalf.** No script, agent or
   automation performs a steward act on prod — not by API, not by driving the browser, not by
   SQL. Every act records the person who performed it, with its own governance act; an act
   carried out for that person would record them doing something they did not personally do,
   the same false attribution C3 corrected. Batch pages are the efficient path: a dry-run
   count, then one confirmation by the steward. This follows from rule 4 (a human authorizes;
   AI may draft but never records the decision), rule 9, and C2-D2 (Brad, 27 Oct 2026).

### The governing AI principle

> **AI assists the evidence. It never manufactures the value.**

The measured actual comes from the customer's system of record. If a number cannot be
sourced, the field stays empty and the record says so. Fabricating a plausible figure is
the single worst failure this system can commit — it destroys the only thing the product
sells, which is defensibility.

---

## Stack

**Installed and verified on the VPS `srv1862778`:** Postgres 16.16 (db `lvrf`, owned by
`lvrf_owner` (NOLOGIN); migrations as `lvrf_migrate`, which acts as `lvrf_owner`, with its
URL in `~/.lvrf_migrate.env` (600) on the box and `.env.migrate` locally, never in the
repo; the API as `lvrf_app`, granted only what the code writes (`db/ownership.sql`,
OWN-1); localhost only, **data page checksums on**, tuning drop-in at
`conf.d/10-lvrf-tuning.conf` for 8GB RAM) · pgvector 0.6.0 (unused for now) ·
Node 24.22.3 / npm 11.19.1, matched on the dev Mac · Caddy with valid certs for
`lvrf-rule76.com`, proxying `127.0.0.1:3001` · nightly `pg_dump -Fc` at 03:00,
14-day retention. (Versions read 26 Nov 2026, after the box's OS updates; Brad's ruling the
same day matched the Mac and this line to the box. Postgres read again 18 Dec 2026, `SHOW server_version`
16.16, in §44's Gate A Test 14; this line matched to it by Brad's ruling the same day.)

**Unattended upgrades are on** (Ubuntu archive and `-security`, nothing excluded, no
automatic reboot), so Postgres minors land automatically and take effect at the next
restart: 16.15 was installed by `unattended-upgrade` on 21 Aug 2026, unnoticed until
26 Nov; 16.16, another unattended minor, took effect at the box's restart on 17 Dec 2026 (13:15:32 UTC;
`BUILD_STATUS.md`, Ops, 17 Dec). The version that runs is `SHOW server_version`, not the package's.

> **Caddy is pinned to IPv4 deliberately.** `localhost` resolved to `::1` while
> Express binds IPv4, which 502s. Do not "simplify" it back to `localhost`.

**Installed:** Drizzle ORM 0.45.2 + Drizzle Kit 0.31.11, Express, `pg`. Migration
`0000_far_praxagora.sql` applied locally; 18 heartbeats seeded; 24 triggers active.

**Sign-in, P1–P2 done:** argon2id credentials for vendor staff (0027), server-side
sessions (`/api/auth/login|logout|me`), `scripts/set_password.ts`. **The session is
the only actor.** The `X-Actor-Person-Id` header is read only with
`LVRF_ALLOW_ACTOR_HEADER=1` outside production, for the verify scripts; production
with that flag refuses to start (`server/lib/actorHeader.ts`). Do not add another
way to name the actor. Every mutating request must be JSON and same-origin
(`server/lib/origin.ts`, `LVRF_PUBLIC_ORIGIN`); new routes inherit this and must not
bypass it. **P3 remains:** a tenant check on every mutating route. Caddy basic_auth
stays in front of everything until P4 decides otherwise.

**Not yet:** React/Vite + Tailwind.

**PDF:** a value case's PDF is the browser's print of its rendered page, by a print
stylesheet (decision O-D5, 12 Oct 2026): no WeasyPrint, no new dependency. Every
printed page carries the disclosure banner and the run's `payload_hash`. QA every
template by printing to PDF and looking at every page.

Separate repo, database and VPS from CVAF. CVAF carries live revenue; nothing here
may reach it.

---

## Rule76 design tokens

Canonical. Do not restate these values anywhere else in the repo — cite this file.

| Token | Value | Notes |
|---|---|---|
| `--ink` | `#09090A` | |
| `--gold` | `#C9A24A` | Rules, fills, text **on ink**; display numerals **on ink only** (on paper they print in ink: S3, C9, Brad 19 Nov 2026). |
| `--gold-ink` | `#8A6A22` | **Only** permitted gold for small text on light. Never a fill. |
| `--silver` | `#C0C0C0` | |
| `--offwhite` | `#FAFAFA` | |
| `--ink-45` | `#6E6E72` | Muted **informational** text. 5.08:1. |
| `--ink-25` | `#A0A0A4` | 2.61:1 — decorative/disabled **only**. May not carry information. |
| `--healthy` | `#2F6B4F` | HEALTHY · VERIFIED |
| `--warning` | `#A8631F` | WARNING · UNVERIFIED |
| `--critical` | `#8F2A2A` | CRITICAL · NOT_REALIZED |
| `--failure` | `#5C1212` | CONSTITUTIONAL FAILURE — filled/inverted only |
| display | Bebas Neue | |
| body | Barlow | |
| mono | `ui-monospace` stack | Hashes, IDs, register numbers |
| condensed | Barlow Condensed | Kickers, labels, table heads, the printed record line. **Self-hosted** with its OFL licence (`client/public/fonts/barlow-condensed/`), never loaded from an outside URL at print time (S3, Brad 19 Nov 2026; CVAF's canon sanctions it) |

`#C8A24A` is a typo that appeared in an early PDF. The SPA's HSL value is drift. Gold is
`#C9A24A`.

**Gold on white is 2.40:1 — it fails WCAG AA at every size.** Use `--gold-ink` for small
text on light surfaces. Gold on ink is 8.29:1 and fine. See `AMENDMENT-004`.

**Health state WATCH has no colour of its own** — it reuses gold, which already means
*notice this* in the printed records. One meaning, one value, across print and screen.

No decorative stripes. No component may restate a hex value — cite the token.

---

## Amendments to CDS-001

The written volumes are **drafts, none ratified**. Where this repo departs from them, the
code is authoritative and the departure is recorded here.

| # | Change | Reason |
|---|---|---|
| A1 | Learning spine of record = 13 stages ending `return_to_rule76` | Four documents gave four sequences; two dropped the return |
| A2 | Lifecycle reordered: `ratified` **before** `active` | Volume III put objects in production before governance approved them |
| A3 | `Versioned` removed as a state; `superseded_by_id` added | It is an event, not a state; adds the version loop |
| A4 | `provenance`/`confidence` scoped to evidence-bearing tables only | Universal fields meaningless on most objects — the zero-is-blank setup |
| A5 | Learner / Coach / Steward unified as `persons` + `person_roles` | One human is often all three |
| A6 | Agent renamed Learning **Copilot** | Collided with the Coach persona and object |
| A7 | Stack is Postgres on one VPS, not cloud-native microservices | Volume IX described infrastructure that does not exist |
| A8 | Product reoriented from learner-facing to **vendor-facing** | CDS-001 targets a CLO; the actual buyer is a CRO |
| A9 | `tenants` added above `institutions`; two spines formalized | A vendor operates across many customer institutions |
| A10 | `COMPASS-INHERITANCE-AUDIT` §14/§15 amended via `AMENDMENT-001` | §14 certified LVRF as learner-facing and assigned it Learning ROI; both superseded |
| A11 | UI semantic palette established via `AMENDMENT-004` | Design system was print-only; health and realization states had no colour |

---

## The Cathedral corpus

LVRF is a Chapel. The governing instruments live in the **`rule76-cathedral`**
repo, not here. Where they and this file conflict, the conflict must be **named**,
not resolved silently.

**Adopted without reservation — normative:**

- `HEARTBEAT-REGISTER.md` (R76-HB-001). Eighteen registered heartbeats (12 original +
  HB-0013..0018 via `AMENDMENT-002`), seven categories, five health states, six severity
  levels, the §11 event contract and §12 persistence rules.
  - `db/schema.ts` holds the register as the `heartbeats` table; `heartbeat_events` is
    foreign-keyed to it, so **an unregistered event is refused by Postgres.** Seed with
    `db/seed_heartbeat_register.sql`.
  - **Adding a heartbeat is a governance act.** If a feature needs one that isn't
    registered, stop and say so — do not insert a row.
- `COMPASS-INHERITANCE-AUDIT` Principles I–V, the root object set, and every finding other
  than §14/§15.

**Amended and in force:** `AMENDMENT-001` (Chapel reorientation, LVAF→LVRF, Learning ROI
struck), `AMENDMENT-002` (register extension), `AMENDMENT-003` (seventh health dimension),
`AMENDMENT-004` (UI semantic palette), `AMENDMENT-005` (Deep Research — governed evidence
acquisition; Cathedral status Canonical; its evidence columns implemented since migration
0002). All five in force and implemented in code.

**Unresolved — do not build against either side:** Compass is **above** the Canonical
Object Constitution in `HEARTBEAT-REGISTER` §3 and a **sibling** of the Chapels in
`COMPASS-INHERITANCE-AUDIT` §4 — parent in one diagram, peer in another. The **Repository
Constitution** is IN PROGRESS; `record_documents` is **provisional** until it ratifies.

**Research intake is a Compass OS seam (decision D1, 11 Oct 2026).** Research runs in
LVRF's own pipeline — prompt → a person runs it → parse → a person accepts or rejects per
field — behind one module boundary: today `server/research/contracts.ts` (one contract per
result kind, read by the generated prompt, the parser and the accept mapping),
`server/routes/industryResearch.ts`, `server/routes/accountResearch.ts` (account research,
3.0 item 6), `server/routes/catalogResearch.ts` (catalog research, LVRF_PLAN §43),
`server/lib/institutionFactWriter.ts` (the one writer of `institution_facts`),
`server/lib/offeringWriter.ts` (the one writer of `offerings`, §43),
`server/routes/researchPrompt.ts`, the immutable
`research_prompts` table (each prompt exactly as generated, with its SHA-256 and contract
version), the immutable `research_imports` table (each pasted response exactly as parsed, with
its SHA-256; P2, 0041) and the `research_results` staging table; consolidated as `server/research/` when
3.0 item 6 begins. **No code calls a research tool** — a person runs the prompt. **A prompt
is generated from live rows, never hand-written**; changing a contract field bumps its
version. **Only `industryResearch.ts`, `accountResearch.ts` and `catalogResearch.ts` write `research_prompts`,
`research_imports` and `research_results`**, **only `institutionFactWriter.ts` writes `institution_facts`**, and **only
`offeringWriter.ts` writes `offerings`** (verify scripts excepted, on throwaway clones); **a new result must name the prompt it answered**;
other code may read accepted results (e.g. the pack view).
When Compass OS exists as code, research moves there and this boundary becomes its client.
Do not build a second research path.

---

## The one document registry rule

**No file may restate a canonical value — cite this one.** Spine sequences, tokens, object
ownership, ratification authority: defined here, referenced everywhere. Two golds and four
spines happened because canonical values were restated with nothing declaring authority.

---

## Working conventions

- Before proposing a feature, name which value spine stage it serves. If none, it is out
  of scope.
- Before a migration, state what it changes and what it could orphan.
- Prefer a CHECK constraint over a validation comment; constraints survive refactors.
- When a spec and this file disagree, this file wins — and **flag the conflict** rather
  than silently resolving it.
- **A recorded plan copies the approved Tests list in full** and is checked line for line against the plan as approved
  before it is committed, never summarised. (Brad, 7 Dec 2026: §37 dropped `outside_in_walk.mjs` from its
  approved Tests, and only the full regression caught it.)
- **When a page or form changes, the build first finds every walk that reads what the page no longer shows in any
  state:** each testid and string, taken from the rendered page rather than the diff, including everything newly hidden
  behind a condition. It searches every file that can hold a walk (`scripts/*.sh` heredocs included), changes each match
  with the page, and lists the terms and walks in the Gate A record. (Brad, 8 Dec 2026: §40's D6 hid `BookConfidence`
  and `CohortCard`; only the regression found `verify_cohort`.) **It also finds every walk that reads a container's
  whole text** (`innerText`, `textContent`, a clone's text) **where the change adds an element inside that container**,
  even when the walk strips some of the container's children first, and lists those too. (Brad, 8 Dec 2026: §42 put
  the erratum's sentence inside the span whose whole text `verify_accounts_home` reads; the search passed it as a
  sibling, and only the regression found it.) **A walk that reads a page's root whole** (`main`, `body`, or a full DOM
  dump) **counts as a reader of every container on that page,** so it is flagged for any change to that page and listed
  in the Gate A record with the rest. (Brad, 19 Dec 2026: §46's search flagged `d1_walk.mjs` for the facts card but
  checked only its readers of the card and a fact row; its DOM mode dumps all of `main`, which `verify_d1` compares with
  main's, and only the trial regression found the new Retire button.)
- **Gate B steps that ask Brad to act in the browser name every row the act writes,** and Gate C counts them: pressing
  the value case's Print writes a print request; signing in writes a session (Brad, 7 Dec 2026: deps-dec's Gate C found
  a print request the steps had not named).
- **Every slice's Gate A adds or updates the refusal register's rows for the rules it touches, with their proof**
  (`docs/LVRF_REFUSAL_REGISTER.md`, the one list of refusals; LVRF_PLAN §38). A rule changed without its row is not done
  (Brad, 7 Dec 2026).
- **Before a Gate A, `verify_story` runs alone whenever the slice touches anything it reads** (`server/lib/story.ts`,
  the case chain, Compounding): the regression cannot run it (it reports it not run), so nothing else would. (Brad,
  19 Dec 2026: §46's D4 changed Compounding in commit 2, and only Gate A's Test 4 found the fixture it broke.)
- **No repo file changes while a gate's run is in progress, docs included.** Anything asked for mid-run waits in the
  scratchpad and is applied after the run, as its own commit. No script checks the whole tree yet, so until
  `run_regression.sh` does (3.1), each Gate A record says the tree check was done by hand (Brad, 7 Dec 2026: during §39's
  Gate A a 3.1 entry was written into `docs/` inside the s3-alone run, and nothing in the run would have seen it).
