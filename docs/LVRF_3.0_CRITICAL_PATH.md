# LVRF 3.0 — the critical path to the first engagement-ready release

**Ratified by Brad Piver, 1 November 2026.** Target: 3.0 complete by **15 November 2026**
(14 days), for the proposed SOW.

**Revised by Brad Piver, 4 November 2026:** B1 closed on 5 Nov. B2 is split, §14 becomes B4, and the cut line is
applied. **3.0 is ratified about 17 November; M21 stays 22 November.** The table below is the revised order.

**Revised again (Brad, 4 Nov 2026): pack ratify and demote move to 3.1.** Ratification means an entry sourced from
two institutions' systems of record (N = 2, recorded and not lowered), and no entry can reach that before the 2027
engagements. **Entries stay proposed until then, and the value case shows them so.** The freed day goes into §14 (B4).

This document governs the order of work until 3.0 ships. Where it and `LVRF_PLAN.md`
disagree on order, this document wins until 3.0 is released; `CLAUDE.md` wins over both.
Every slice still runs Gate A, B and C, and rules 1–10 of `CLAUDE.md` hold throughout
(rule 9: verification never writes on prod; rule 10: steward acts are performed by the
steward).

---

## What "ready" means

LVRF 3.0 is ready to **run an engagement**: capture the customer's baseline, a committed
target, attested monetization rates, measured actuals and verification, and render a
value case that **honestly refuses** until each is in. It does not produce a customer
value case with numbers before the customer supplies them. An outside-in account (Scotts)
renders the CFO refusal page with its asks; that is the product working.

3.0 is also the release in which the oldest open test can finally pass — 1.2's "a real
cohort measured end to end by someone other than the author; a document a CFO would
carry" — through the SOW engagement itself.

**Version:** LVRF 3.0 = the 3.0 draft (`LVRF_3.0_DRAFT.md`, adopted 11 Oct, never
ratified), ratified against exactly the scope below once it ships. Everything deferred is
recorded as **3.1**.

---

## Scope and order

| # | Work | Estimate (build + Gate A) | Gate B batch |
|---|---|---|---|
| 1 | **Close L52 and L50** (supersession batch; "No" opening requires a reason; the about control offers tenant, accounts and a typed party; no-change marker correction refused). Lift the hold on customer-side role grants | done | **B1**, closed 5 Nov (Gate C clean at `bd5cb7c`) |
| 2 | **Short ids** in every evidence picker and list, and **"Withdraw this link…" on card 01c** (the same route as the run page's) | ½ day | **B2**, closed 5 Nov (Gate C clean at `bdf9971`) |
| 3 | ~~Pack ratify and demote~~ **moved to 3.1** (4 Nov): N = 2 institutions' systems of record, not reachable before the 2027 engagements | — | **3.1** |
| 4 | **The case snapshot** (§16, payload v4, sealing each pack entry with a hash of its fields) | 2 days | **B2**, closed 5 Nov (Gate C clean at `bdf9971`) |
| 5 | **P6: the value case** — `lens_policies` (the CFO lens, ≥ 55), `/runs/:id/case` with the CFO refusal page; outcomes by lever with basis and attribution; **cost of delay** under ruling (b) (committed target × client-stated, customer-side-attested monetization rate × 6/12; refuses with every reason); **roadmap milestones**; **recommended solutioning** (only offerings linked to the lever, not excluded); "what it takes to raise confidence"; the confidence curve (sealed scores, breaks, erratum marks); **print** with banners and the full hash on every page; the steward act **"Shared for review as an outside-in hypothesis"** (D-M21); proposed entries labeled, with a line that no pack is certified; `monetization_rates` and `policy_values` in its migration, D = 6 months set by the steward (P6 rulings, 4 Nov; LVRF_PLAN §19) | 5 days (plan approved 5 Nov; LVRF_PLAN §19) | **B3**, **closed 5 Nov** (Gate C clean at `9c93671`; planned for 11 Nov) |
| 6 | **§14: commit, measure and verify in the interface**, with the **attribution method and the measure class fixed at commit** (cost of delay refuses a `compliance_assurance` class; P6 ruling 2, 4 Nov) (design §3.2, core only: the method enum and its rules; comparison populations are 3.1). M21 needs none of it: an outside-in account has no commitment, actual or verifier, and the refusal page lists them as asks. **It takes ratify's freed day** | about 3¾ days (plan approved 5 Nov; LVRF_PLAN §14), steward safety with it | **B4**, built Fri 6 – Tue 10 Nov; Gate B **Thu 12 Nov**, buffer Wed 11 |
| 7 | ~~Consolidated Gate C, Brad's acts, **3.0 ratified** about **15 Nov**~~ **DONE: 3.0 ratified by Brad, 15 Nov 2026** (revision 4 of `LVRF_3.0_DRAFT.md`, against `cd38210`; B4 lens Gate C clean 15 Nov) (B2 and B3 each closed early, 5 Nov) (`LVRF_3.0_DRAFT.md` updated to what shipped; the 3.1 list recorded) | with B4 | — |

**The cut line, applied (4 Nov):** P6 cannot be through Gate A by day 9, so the **War Room** and the **CHRO lens** move
to 3.1. The **CFO lens, its refusal page and cost of delay stay.** **Link corrections in the supersession batch** also
move to 3.1: card 01c already corrects a link, so they would only save steward time.

**Revised again (Brad, 5 Nov 2026):** B2 closed on 5 Nov, three days early. The three days are B3's buffer, and B4 is
pulled forward: B3 Gate B Wed 11 Nov (buffer to Fri 13), B4 Gate B Sat 14 Nov (latest Tue 17), **3.0 ratified about
15 Nov**, M21 unchanged at 22 Nov. B3 refuses cost of delay until B4 states the measure class at commit; its rate kind
is a separate fact, and neither is inferred from the other.

**Every Gate B carries a "your acts" section:** every field's exact text, and the short id of each row, so the acts are
done in one sitting.

**In parallel (Brad, content, not build) — pack readiness in general** (revised 1 Nov:
the SOW's 3–5 accounts are not known until after day 14). The two packs PROP-001
ratified, **Utilities first and Manufacturing second**, made fit for use: **measures
accepted; entries proposed until N = 2 institutions' systems of record** (revised 4 Nov);
one lever per measure, ratified by the steward's proposal (O-D2a), its citation an opened
evidence row (§17);
solutions linked; attestation roles named. Utilities is researched and accepted through
the existing generated-prompt flow; Manufacturing mostly exists (Scotts' precedent).

**The new-account checklist** (Brad, with Claude Code's help, during the 14 days): the
repeatable path from a named account to a printed outside-in POV and value case —
research the entity and facts; classify to a pack (research the pack first if none
exists); the walk; the hypothesis; the summary; run and lock; the POV and the value
case; print. Timed once on a fixture, so the time per account can be promised.

---

## Milestone M21 — the printed outside-in review (22 November 2026)

**Ratified by Brad, 1 Nov 2026.** For the SOW (Skillsoft, "Matt", 3–5 accounts or
opportunities for 2027): by **22 November**, each named account has a **printed
outside-in POV and value case**, ready to review with the account executive and the
customer or prospect.

- **What it is:** built only from published material. The OUTSIDE-IN HYPOTHESIS and
  UNVERIFIED banners print on every page. The CFO lens shows its **refusal page with the
  asks** — what the customer would supply (a system-of-record baseline, a committed target
  by a named person, an attested monetization rate, a verifier). That page is the
  conversation opener, not a gap to hide.
- **Depends on:** 3.0 through B3 (the value case and print) by 15 Nov; the accounts named
  **by 15 Nov at the latest** (earlier is better); one to two days of research and walk per
  account, done by Brad (rule 10). With 7 days after 15 Nov, **3 accounts are safe, 5 is
  tight**: if all 5 are named late, the first 3 print by 22 Nov and the rest follow.
- **Disclosure — a decision for 3.0 (D-M21):** today "Share with customer" is refused
  until a named person verifies the outcome, and runs are disclosed `internal`. Printing an
  outside-in POV for a prospect is a disclosure act that does not fit either state. Proposed:
  a steward act **"Shared for review as an outside-in hypothesis"**, recorded in
  `record_documents` (who, with whom, when, the run and its hash), allowed only while both
  banners print, never changing the run's verification state. Added to B3's scope.
  **Approved by Brad, 1 Nov 2026, as proposed.**

---

## The rules that make the date

1. **Scope freeze after L52.** Any new data finding becomes a 3.1 loose end, **unless it
   puts a false claim on a page a customer will see**.
2. **Batched gates.** Three Gate Bs (B1, B2, B3), not one per slice. No check is
   weakened; the full regression runs before each.
3. **Act sessions planned.** Brad blocks a short session at each Gate B for the acts
   that slice needs (role grants, ratifications, fixture-free acts on prod only).
4. **The cut line (day 9, 10 November).** If P6 is not through Gate A by day 9, the
   **War Room** and the **CHRO lens** move to 3.1. The **CFO lens, its refusal page and
   cost of delay are never cut.**

**What would sink it:** a new structural defect found mid-P6, or the customer's industry
needing a pack that does not exist yet. Either is raised the day it is found, with the
cut line applied first.

---

## 3.1 (deferred, recorded so nothing is lost)

- **§41, next, before anything else on 3.1 (Brad, 8 Dec 2026, from §40's Gate A):** "the value case discloses its run's
  current errata, each with its sentence, as the story does (a sealed score never appears without its current
  errata)". Planned straight after §40 closes. The value case (`ValueCasePage`) has never shown errata: Curia run 13's
  printed case carries three current errata and says nothing of them, and the value cases of Curia run 1 printed this
  week show the same gap. **Until §41 is deployed, no value case is given to anyone outside Brad.**
  **Done:** §41 closed 8 Dec 2026, deployed at `dfcb586`. Brad lifted the condition at its close: value cases may go to
  Skillsoft's people (Matt included); nothing to a customer until a real engagement; Curia's and Scotts' cases are
  reference examples, for Skillsoft only.
- **§42, approved 8 Dec 2026 (LVRF_PLAN §42), takes the five findings below:** Accounts home's and W7's erratum
  sentences with "No live customer accounts yet", the record line's "printed" with its date, the one-page ledger's
  numbering, and run 13's errata on its printed page one. Target: closed by 12 Dec.
  **Done:** §42 closed 9 Dec 2026 (UTC), deployed at `9354d36`, Gate C clean.
- **Three findings from §42's Gate B (Brad, 9 Dec 2026):**
  - **(a) The "·" separators dangle at line breaks in Curia's band:** where the band's line wraps, a "·" ends one line
    or starts the next. Keep each separator with the item it follows.
  - **(b) Run 13's sentences on Accounts home don't follow the order of its errata listed above them.** The line orders
    its errata by when each was recorded (`lvrf_run_erratum_line`, `hardening.sql:1502`); the sentences follow
    `ERRATUM_MEANING`'s key order, one per kind (`erratumMeanings`, `erratumMeaning.ts:13`). Give the sentences the
    line's order.
  - **(c) The word joiners inside printed footer dates break searching and copying the date** (U+2060 between a date's
    parts, `joinDates`, `printText.ts`; pdftotext reads "2026-⁠1 2-⁠0 8"). Keep the date together with styling (for
    example a `white-space: nowrap` span) instead of characters in the text.
- **Two findings seen at §40's Gate A (Brad, 8 Dec 2026):**
  - **The one-page story's ledger numbers jump** from 7 to 11: that form leaves out "What outside-in research found",
    which holds 8–10, but keeps their numbers. The issued story's words and hash are unchanged; any change is to how the
    one-page form numbers its ledger, and must leave every issued story's hash as it is.
  - **The run page's errata run over:** run 13's three errata, in full on the printed page one, run onto page 2 before
    the run itself begins. To decide how a run with several errata prints them without pushing the record down.
- **Three findings from §40's Gate B (Brad, 8 Dec 2026):**
  - **Accounts home shows erratum lines without their plain sentences.** §40 put the sentence on Runs, the run page,
    the account frame and the workspace; Accounts home still shows the line alone.
    - **With it, the workspace's W7 (Brad, §41's Gate C, 8 Dec 2026):** W7 shows each erratum line beneath the sealed
      basis without its plain sentence (`OutsideInWalk.tsx:468`, `w7-erratum`). Both take the sentence from
      `erratumMeaning.ts`, as the story, Runs and the value case do.
  - **One word for the empty book:** Accounts home's band says "No live customer engagements yet"; the War Room says "No
    live customer accounts yet". Pick one and use it in both.
  - **The record line breaks between "printed" and its date.** §40 holds the date itself on one line; the line still
    wraps before it, leaving "printed" at the end of one line and the date on the next.

- **From the 3.0 ratification (Brad, 15 Nov 2026):** Q1, the Rule76 doctrine source; roster items 7 (total vs
  addressable) and 8 (sources as entities) (Q11); 11 (research reliability) (Q12); 14 (staleness and
  contradiction) (Q13); 15's reference sections generated from the system; the rest of 3 (Q7: parents and
  affiliates, L4, L9, the entity mismatch rate) and of 4 (Q8). Item 12 and the draft's test go with the first
  2027 engagement; D9 stays open for a `claimed` run on a real engagement.
- **Brad's rulings for 3.1 (15 Nov 2026):**
  - **One Rule76 family with CVAF.** LVRF's design, colours and UX are Rule76-compliant and read as the same family as
    CVAF. The reference is CVAF's `docs/RULE76_DESIGN_SYSTEM.md` (read from `cvaf-rule76`, nothing copied into CVAF).
    Tokens stay cited from `CLAUDE.md`, never restated; any value where CVAF's system and `CLAUDE.md` disagree is named
    for Brad, not resolved silently. The read-only UI conformance audit (CVAF pattern 3, above) is the first step.
  - **A hypothesis is sealed with every run.** **Confirmed as read (Brad, 15 Nov 2026):** producing a run is refused
    while its outcome has no current hypothesis, in the route and in the database; runs already sealed keep what they
    sealed, are never changed, and no re-run is forced; the next run on any outcome needs one. The tenant's own account
    gets a hypothesis path first (L33: it has no workspace today).
- **Raised 14–15 Nov 2026 (Brad's review of the Skillsoft case and the navigation). Ruled by Brad, 15 Nov 2026: all
  approved as recommended, with the conditions below; the order is under "3.1 build order".**
  - **Links to the value case and both lenses** on every run page, in the Runs list, and on the tenant's own account.
    Today the only links sit in a customer account's workspace. **Approved.**
  - **The War Room and account focus:** enter the War Room, choose an account, and keep that focus through the
    workflow, as CVAF does. **Reverses** the design's navigation decision (`LVRF_DESIGN_PACKS_ADMIN_VALUE_CASE.md` §4:
    accounts as the front door, flat object-keyed routes, no stage sequence). **Approved in this shape:** the flat,
    shareable routes stay underneath; an account frame on top carries the chosen account through every page (header,
    runs, case, POV, research) until it is left. The War Room never sums or averages money across accounts (CVAF's
    lesson, design §4.3). Mock-ups before code, as UX-1.
  - **In-app AI research with Rule76's API key,** on CVAF's design (`cvaf-rule76/ops/ai-drafting.md`, rulings P1–P4:
    the key is Rule76 Consulting LLC's, on the box only; the model named with its retention disclosed; each account
    cleared with a reason before its data is sent; spend capped, with an audit row before and after each call). The
    server would run the generated research prompt that a person pastes today; parse, the entity check and the
    per-field accept are unchanged. **Reverses** `CLAUDE.md`'s research seam (D1: no code calls a research tool) and
    Brad's 5 Nov ruling (offline only). **Approved for research only** (the drafting assistant stays deferred, Q9/P10).
    **Key and model (Brad):** Rule76 Consulting LLC's key, on the box only; the strongest model generally available,
    with its retention (at least 30 days) disclosed on the page and in each account's clearance; Anthropic's retention
    pages re-read when the slice is built. **Guardrails:** every result arrives `ai_sourced`, basis assumed until a
    person opens its citation and accepts it field by field (D2 rule 2, rules 4 and 5); the call carries published,
    outside-in material only and is refused if the generated prompt would carry a customer-side row. **Spend (Brad,
    15 Nov 2026, option 1):** Rule76 Consulting LLC's Console organisation, its own LVRF workspace with a workspace
    spend limit equal to Brad's Claude Pro fee a month, prepaid credits, auto-reload off, so calls stop at the limit.
    Claude Pro itself carries no API usage. `CLAUDE.md`'s research seam is amended when the slice passes Gate C (the OWN-1-D3 precedent).
    **S2 rulings (Brad, 18 Nov 2026; LVRF_PLAN §21, approved with D1–D10 as recommended):**
    - **The model is Claude Opus 5.5 (`claude-opus-5-5`). This ruling replaces "the strongest model generally available"
      above (15 Nov).** Brad's reason: Opus 5.5's results already pass review (35 of the 43 on record), it costs half as
      much, and its retention is lighter (Fable 5.2 is a Covered Model with no zero-retention option). Switching later
      stays a setting plus a new clearance for each account.
    - **The key is held by a separate system user** running the research process, and is not readable by `brad`: no
      `brad` process and no Claude session may ever be able to read it.
    - **The disclosure states 30 days,** the longer of Anthropic's two readings.
    - **Spend:** the LVRF workspace's limit stays equal to Brad's Claude Pro fee, **$20 a month**. After Brad's first test
      calls, the actual cost per call is reported against §21.3's estimates, so the cap can be revisited before 4 Jan
      2027.
    - **D5 holds for Skillsoft:** before any Skillsoft call, Brad sources or retires its two unsourced "system" facts
      (S2's act session).
    - **The SDK is pinned to an exact version;** `npm audit` is run and reported, never `npm audit fix --force`.
    - **On Gate A's findings (Brad, 18 Nov 2026):** a row that fails D5 is left out of the prompt and never sent, and the
      research page lists each one left out, with its short id and why. A call is refused only if such a row would still
      be in the prompt (only the pinned entity can be). No supersession of Scotts' rows and no act on `f1e2385e` is
      needed for S2.
    An API key is billed apart from a Claude subscription.
  - **Admin:** a page for the Skillsoft solution catalog (offerings are loaded by a script today), with `/people`
    (P8, above). **Approved:** adding, changing or retiring an offering is a steward act with its own act row.
  - **Copy:** an ask on a percentage measure says "one point", not "one unit" (the Skillsoft CFO print, 15 Nov 2026). **Approved.**
  - **Classify as… on an unclassified customer account** (the shared component S1 built), with the account frame.
    Raised at S1's Gate A (Brad, 15 Nov 2026); not in S1. Until then a customer account is classified when it is created.
    **DONE:** shipped in S5 (D6, the account frame's "Classify as…", `client/src/lib/accountFrame.ts:32`).
- **3.1 build order (Brad, 15 Nov 2026).** Before the pilot starts on 4 Jan 2027: the case links and the copy fix; the
  hypothesis rule with the tenant's hypothesis path; in-app AI research; the printed case and POV brought into the CVAF
  family. *(Its "during the pilot" and "after" grouping is replaced by the revised order below, Brad, 19 Nov 2026.)*
- **3.1 build order, revised (Brad, 19 Nov 2026).** After S3's Gate B and Gate C:
  1. **S4:** the steward-form full-text confirmation and the repeated-value refusal (from the 3.1 list), as a small
     slice, before the pilot.
  2. **S5:** the account frame, mock-ups first (as UX-1). **Approved (Brad, 19 Nov 2026), LVRF_PLAN §24.** It must
     pass Gate C by **Fri 18 Dec 2026**; otherwise it waits until after 15 Jan 2027. **Closed 20 Nov 2026:** deployed at
     `5b0edb9`, Gate C clean (`BUILD_STATUS.md`, "S5 closed").
  3. **S6:** the War Room, mock-ups first. **Approved (Brad, 20 Nov 2026), LVRF_PLAN §25, with D1–D8 and D5
     changed.** **The same cut-off** (Brad, 19 Nov 2026): if it has not passed Gate C by
     **Fri 18 Dec 2026**, it waits until after the pilot's account-selection weeks (4–15 Jan 2027). No large navigation
     change deploys in that window.
     **Closed 23 Nov 2026:** deployed at `bf875e9` (20 Nov 2026), Gate C clean (`BUILD_STATUS.md`, "S6 closed").
  4. **Then:**
     - the solution catalog page;
     - `/people`;
     - the small items:
       - **first, right after S6 (Brad, 20 Nov 2026), with its own plan: the commit form records a promised
         measurement date.** `value_outcomes.promised_measured_at` exists, and no route writes it. A commitment made
         without it can never be given one afterwards (append-only), so it **ships before the pilot's first
         commitment**. Until then the War Room says "no promised date on record", never "on time" (§25 D5). **Approved (Brad, 23 Nov 2026), LVRF_PLAN §26, with D1–D6; closed 24 Nov 2026,** deployed at `f3e8fe7`, Gate C clean;
       - **first now, before the pilot (Brad, 24 Nov 2026): §26's two findings** (LVRF_PLAN §28, planned 24 Nov 2026,
         for Brad's approval; one slice, one deploy).
         - **Plan codes on screen:** card 01d's "(committed before §26)" and "(committed before B4)" become "committed
           before promised dates were recorded (24 Nov 2026)" and "committed before attribution was recorded (6 Nov
           2026)". A Gate A check: no "§" and no slice code (B1–B4, S1–S7, L-numbers) in any client string.
         - **"Committed on" defaults to the person's local date,** not the UTC date (at 22:28 New York time on 23 Nov it
           showed 11/24/2026). Gate A proves that the route's "after the commit date" rule holds for a measure-by date
           entered the same evening.
         **Closed 24 Nov 2026,** deployed at `2dc3f71`, Gate C clean (`BUILD_STATUS.md`, "§28 closed");
       - **next, after §28 and before the pilot (Brad, 24 Nov 2026, from §28's look): only a customer-side person
         commits** (LVRF_PLAN §29, approved by Brad 24 Nov 2026 with D1–D7, the verifier included, and four additions; the roles card adds a person). **Closed 24 Nov 2026,** deployed at `25e1be0`, Gate C clean (`BUILD_STATUS.md`, "§29 closed"). The commit form offers only customer-side
         people at the account, and the route and the database refuse anyone else with a plain sentence. Curia's
         `e3fb0061` stays frozen as recorded. The verifier is under the same rule (§29 D6);
       - **before any Skillsoft commitment (Brad, 24 Nov 2026, §29 addition 4): who commits on the tenant's own
         account.** A named tenant executive with a role named from a source (e.g. the CFO, named in a filing) may commit
         and verify; never the steward, an analyst of record, or anyone without a sourced role. Today the role guard
         treats all tenant staff as vendor-side, so no one can. Not needed before the pilot (the hypothesis is due June 2027);
       - **next, after §29 (Brad, 24 Nov 2026): plain words in server and database strings that can reach the screen.**
         The plain-words rule, "tenant" included, extended from client strings to the server's response strings
         (refusals, asks, credit lines, findings) and hardening's messages and computed lines. Not in §29. It changes
         hardening messages, so it has its own plan, Gate A (each changed function's hash), regression and deploy. **Closed 24 Nov 2026** (LVRF_PLAN §30), deployed at `843ce6d`, Gate C clean;
       - **a later ruling (Brad, 24 Nov 2026, from §30), not in §30: words a person should not have to read.**
         - validation messages that name request fields ("industry_slug unknown", "body.person_id …", "offering_key not
           found"), and one route message naming a function ("…refused by lvrf_block_ai_actual…");
         - database column names in brackets, "(proposed_by % is not the steward)", "(linked_by …)", "(marked_by …)",
           "(retired_by …)": dropped, the sentence already says it;
         - "as themself" → "in their own name";
         - "the account or industry is not a current one of your company" → "is not a current account or industry of your
           company";
         - "(checklist stage 10)" in the share-for-review form ("Check the printed PDF against the record first (checklist
           stage 10)."; `client/src/components/valueCase/CaseInputs.tsx`), the one "stage <number>" on screen today; and a
           `check_plain_words` check that refuses "stage" followed by a digit in any string a page can show (Brad,
           24 Nov 2026, added to this ruling's list at §30's close);
         - **a classification note in the record (Brad, 25 Nov 2026, from S7b's regression):** Skillsoft's classification
           note of 15 Nov reads "…rests on this pack (S1, D1)", a plan code visible on its runs page. Record text is never
           rewritten; the ruling says whether a classification note may be superseded in plain words. Not in S7b;
       - **a later ruling (Brad, 24 Nov 2026, from §31), not in §31: the other dates that must not be in the future,** in
         this order:
         1. **evidence dates first** (`attested_at`, `captured_at`): evidence cannot be dated after it was recorded;
         2. then the baseline's `baseline_measured_at` (W4);
         3. then a role's `granted_at`.
         The promised measurement date stays future by design (§26);
       - **before any member of staff other than the steward is given sign-in (Brad, 25 Nov 2026, from §34): a ruling on
         the ~40 writes open to any signed-in staff member.** Creating an account, recording and opening evidence, commit,
         measure and verify, producing and locking a run, hypotheses, research prompts and imports, facts, rates and
         milestones are not steward-only today (LVRF_PLAN §34, section 1). §34's `account_team` role closes them for
         account teams only;
       - **under the same condition (Brad, 25 Nov 2026, from S7b's tenant cases): the other company's non-steward, for
         every other steward-only write route in `verify_tenant_scope`.** Each answers the same for a real id and a made-up
         id, and writes nothing. S7b adds the case for the two story write routes only;
       - **the account-team page (Brad, 25 Nov 2026), after S7b:** LVRF_PLAN §34, approved with D1 (b). Mock-ups before
         18 Dec 2026, after S7a's Gate B; Gate B and Gate D by Fri 22 Jan 2027; the first working session Thu 28 Jan
         2027; the 4–15 Jan window untouched;
       - **then, before the pilot (Brad, 24 Nov 2026): no walk date in the future** (LVRF_PLAN §31, approved by Brad 24 Nov 2026 with D1–D5). **Closed 24 Nov 2026,** deployed at `7be9031`, Gate C clean (`BUILD_STATUS.md`, "§31 closed"). A Committed on,
         Measured on or Verified on date later than one day after today's UTC date is refused, by the route and by the
         database (hardening §34's guard, which every walk step passes through), with a Gate A break. One day's margin admits
         every local date on Earth (§28 D4), and nothing later;
       - **Measure by's earliest day (Brad, 24 Nov 2026, from §31's look).** The picker offers the commit day itself
         (`min={v.on}`). Its earliest selectable day becomes Committed on + 1, and follows Committed on when it changes.
         The same day is already refused in words by the form, the route and the database, so this is the picker only.
         **It rides in the email item's deploy** (Brad, 24 Nov 2026);
       - **two small items (Brad, 25 Nov 2026, from §32's look):**
         - the same-name warning's existing title, run into the sentence ("…published material. is already recorded…"):
           in brackets without its trailing full stop, or on its own line;
         - account inputs' assessment path removed (an assessment there can never be admitted: §32's finding);
           assessments come back through their own form when needed;
       - **closed 25 Nov 2026 (LVRF_PLAN §32, deployed at `f33d6f1`):** before the pilot (Brad, 24 Nov 2026, from §29's look): a person's email is optional when they are added,**
         required only when they are given sign-in. People named in public sources have none, so today the form blocks
         them or invites a made-up address. What depends on it is read in `BUILD_STATUS.md` ("§29 closed"): the
         column's NOT NULL, the only duplicate-person guard, sign-in and the access scripts, account inputs' assessment
         mapping. **Design notes (Brad, 24 Nov 2026), for its plan:**
         - a person's email is optional;
         - a credential is refused for a person with no email (a database rule);
         - the account-inputs route keeps email required for a person an assessment names;
         - **the duplicate guard:** the same name on the same account is warned, not refused. The form shows the
           existing person and asks "choose them" or "this is a different person", in the full-text confirmation.
         Then S7a;
       - **`verify_deploy_steps`' positive control made deterministic (Brad, 24 Nov 2026).** Section F reruns the deploy
         script from before the fix (`7f889b4`) and expects it to stop silently (exit 7), because the stub API is not up
         on its first try. That depends on a race: in §28's full regression it found the stub already up and failed
         (24/3), then passed alone (27/0). **The stub API starts on a signal the test controls** (it answers only
         after the test says so), never on timing. A red result is then never ignorable;
       - **The leaked Vite servers (approved by Brad, 24 Nov 2026, from §28's Gate A; done 26 Nov 2026 as "every script
         stops its servers by port", `ff31a8b`).** 27 scripts stop Vite by the
         subshell's pid, which leaves Vite's own node process running; 20 were found in §28's regression. Every script
         stops Vite by its port, as `verify_s5`, `s6` and six others already do, and the regression checks that no
         Vite, Chrome or API is left running after each script;
       - **then S7, the success story of record (Brad, 24 Nov 2026), after the two findings above:** LVRF_PLAN §27,
         approved by Brad (24 Nov 2026) with four conditions, mock-ups before code, S7b's Gate C targeted by Fri 18 Dec
         2026 (January the fallback only); two deploys (S7a the published-figure class, then Brad's
         acts recording Curia's published figures; S7b the story);
       - **next, after S7b (Brad, 25 Nov 2026), now after S7b.1, "every script stops its servers by port" and S7b.2 (both
         done 26 Nov 2026), before 4 Jan 2027: S4's full-text confirmation on W6's "Add evidence".** W6's form has no
         confirmation step (S7a's accepted departure, LVRF_PLAN §33), so the figure's class shows in the form only. The
         class is fixed once recorded, so W6 confirms every field in full, as card 01c's forms do (S4, LVRF_PLAN §23),
         before the pilot's account teams use it.
       - **next, after S6 and the promised measurement date (Brad, 20 Nov 2026): ONE contrast item.**
         - **Small gold text on paper uses `--gold-ink`** (AMENDMENT-004; CLAUDE.md: gold on white is 2.40:1 and fails
           AA at every size). Two places are known:
           - **`Card`'s number** (`workbench/Card.tsx`, `text-gold` on white, about 2.4:1), in every card in the
             app. Found at S6's Gate A.
           - **S1's form's provenance band** (`GovernedForm`, on `bg-rule-soft`): the gold-ink label at 4.39:1, and the
             ink-45 label and help text at 4.42:1, under AA. Found at S5's Gate A. Likely the band's background.
         - **A Gate A check that every page's text meets AA, app-wide,** so it cannot recur: every visible text element
           on every route, at 1280 and 390, computed against its background.
       - **the verify scripts audited for sections that pass with zero checks (Brad, 19 Nov 2026).** All 55
         `verify_*` scripts, and their walks, read for any section or mode that can end with no PASS or FAIL line and
         still pass. Then one shared helper, used by every script, under which **a section that prints no lines
         fails**. Found at S5's Gate A: the walk's deep account checks and the post-classification check never ran in
         the main pass, and the script still reported 180/0 (`BUILD_STATUS.md`, "S5 … Gate A");
       - DONE (8 Dec 2026, §40 item 3, deployed at `cca7409`, Gate C clean): **one confidence format everywhere (Brad, 20 Nov 2026).** The tenant's own account page shows its headline as a
         red badge, "25.0 · LOW" (`InstitutionPage`'s plain record view: `view.runs.latest_confidence_score`, unrounded,
         `CONFIDENCE_TONE` low = critical), while the frame above it shows "25 / 100 · LOW" (`ConfidenceBadge`, UX-1
         standard 5: "n / 100 · Band", Low never critical red). Found at S5's Gate B walk. One format, `ConfidenceBadge`'s,
         on every page; the runs table's score and band columns read against it too;
       - DONE (8 Dec 2026, §40 item 3, deployed at `cca7409`, Gate C clean): **the War Room's "Late outcomes" tile (Brad, 23 Nov 2026):** its empty dash is longer than the other tiles'
         dashes. One dash for every empty tile. Found at S6's Gate B look;
       - the pack-basis note correction, retiring a fact, the "Moves first" label, tenant card 05, and the confidence
         legend's markers as SVG (Brad, 19 Nov 2026).
     - *The dependency change moved ahead (Brad, 19 Nov 2026):* it ships before S5's mock-ups, with the deploy-script
       fix, as one ops change (`BUILD_STATUS.md`, "Ops: the deploy script's silent stop fixed"). **Closed
       (19 Nov 2026):** deployed at `4e5c13b`, Gate C clean.

  S2's Gate B step 8 and its act session stay deferred until Brad funds the API.

- The full Pack Contract (design §5.2): import, deltas, validation, certification,
  activation, inheritance, the projection drift check, the pack driving every stage
  (P4a–P4b); the Utilities pack certified (P4c). **Scheduled after 3.0 and before the
  first 2027 engagement data** (engagements start next year).
- P3 fetch verification; P5 beyond the attribution method (comparison populations,
  k-suppression view, cohort exports); P8 admin pages (`/people`, `/policies`).
- The Board lens; CVAF-style standalone briefs (cost of delay, roadmap appendix) cut
  from the sealed case; the drafting assistant (Q9).
- UX-1 slice 5 (copy pass, index pages, L44, L45), L40 code-splitting, L43 the walk
  showing every engagement.
- **The War Room `/book`** and **the CHRO lens** (the cut line, 4 Nov); **link corrections in the supersession
  batch** (card 01c already corrects a link).
- **Pack ratify and demote** (4 Nov): ratification at N = 2 institutions' systems of record, the threshold a
  recorded value, never lowered; demotion with a reason.
- **L54 and "Correct the reviewer's note"** (Brad, 5 Nov 2026; frozen out by rule 1): one migration making a reviewed
  result's note final (insert-only), and the steward act that corrects a note beside it. Until then CAIDI (`dda6e919`)
  and Net heat rate (`51c360c9`) are not used for M21.
- **CVAF patterns, in this order (Brad, 5 Nov 2026; patterns only, no CVAF client data):**
  1. **The drafting assistant, on CVAF's Executive Outputs Assistant pattern** (replaces the design's P10 shape; Q9's
     ruling still applies). From a sealed run: export an evidence pack (every item with a stable evidence id, the pack
     hashed) and a generated prompt; a person drafts outside LVRF; import with deterministic checks (same pack, every
     sentence cites, every figure matches a cited item, no other account, attributions only to a client-stated source,
     outside-in honesty, no placeholders); review the proposal against the current text, sentence by sentence; accept as
     authored by the person (`executive_summaries`, `drafted_with_ai` and the tool); seal with the run. **Ruled (Brad,
     5 Nov 2026): the offline flow only.** LVRF generates no prose, and no code calls a research or drafting tool (D1).
     CVAF's server-call phase is not adopted.
  2. **Solutioning verdicts:** ADMIT · CONDITIONAL · DEFER · EXCLUDE, each with a qualifier; enablers; and a refusal to
     render when the money doesn't reconcile. With the authored `solution_recommendations` and offering exclusions
     already deferred here. **Ruled (Brad, 5 Nov 2026): in LVRF the verdicts reconcile to the case's levers and
     outcomes, not to money.** Every line names a current lever on a hypothesis in the sealed case, and the output
     refuses to render if one does not. Money reconciliation waits until monetization rates exist on real accounts.
     **A design ruling still to write for 3.1.**
  3. **A read-only UI conformance audit (P13-style)**, before the steward-safety slice.
- **Steward safety** (LVRF_PLAN §19; about 1 day), **if it did not ship in B4's Gate B**: first in 3.1, after the
  P13-style audit. Card 01c current rows first with history collapsed; simulated and system-exercise rows muted, their
  actions behind a toggle; short labels with context above; destructive acts in a marked zone; every confirmation names
  the item and its short id; no dead ends.
- **From Brad's UX message (5 Nov 2026):**
  - a source file attached to each evidence row, with the quote checked against the file's text;
  - a planned-acts queue: reviewed act text pre-filled, and the steward reads and submits each one (rule 10 holds:
    the steward performs every act);
  - accessibility: the contrast of secondary text, focus, labels;
  - code-splitting (the bundle is over 600 kB; L40).
- Loose ends L46–L53 not closed by item 1, and any finding frozen out by rule 1.
- **From the B4 findings lens Gate A (14 Nov 2026), recorded, not changed:**
  - **32 of the 49 verify scripts clone local dev `lvrf`, not the prod copy** (`make_clone`'s default template). Only
    17 run on prod's data. Point them at the copy, or say in each why dev data is the right fixture. For example,
    `verify_tenant_scope`'s misstated-finding leak check reads tenant A with no misstated run on dev `lvrf`, so it has
    nothing to leak.
  - **The verify scripts leave their vite and API servers running:** cleanup kills the `( … ) &` subshell's pid, not
    its child (about 22 vite processes after one full regression). Stop them by port, as `scripts/equivalence_gets.sh`
    does.

- **From S1's Gate C (Brad, 15 Nov 2026):** **a correction path for a pack-basis note.** A metric's basis note is
  final once set (the route refuses a second basis: "supersede the metric instead"), and on Skillsoft act 4's note
  (`eed11e02`) holds the claim's text by mistake. The correction is an **appended correction row that points to the
  original, never an edit**: the original row, its text and its link stay as recorded. Card 01c's "Supersede…" is not
  this shape: it sets `superseded_by_id` on the original and moves its links. Until it exists, a further observation on
  01c carries the corrected note (Brad's act, 15 Nov 2026).

- **From S1's act session (Brad, 15 Nov 2026): steward forms that write to prod confirm every field in full, and a
  field may not repeat another.**
  - "Record a source…", "Supersede…" and the pack basis each show a confirmation before recording, with each field's
    full text: no slice, no ellipsis.
  - The route refuses a value identical to another field's in the same request, such as a supersede reason that
    matches "How it was read".
  - **The cause: three paste departures on prod, 15 Nov 2026.**
    - `eed11e02`: the pack-basis note holds the claim's text.
    - `c56a3d33`: "What it states" holds only the last 340 of its 557 characters.
    - The `supersede` act that made `673861eb`: its reason holds the how-read text.

- **A route to retire a fact (Brad, 18 Nov 2026, from S2's Gate A).** Today an account fact can only be superseded, by a
  new fact of the same kind with its own evidence. Nothing retires one that should not stand, such as Skillsoft's
  unsourced "system" fact `f1e2385e` ("LVRF (value realization records)", evidence `f41102bc`, recorded before evidence
  forms). Retiring means `deleted_at` and a reason, with a `withdraw` act, never a delete (rule 2), and it is the
  steward's act through the page (rule 10).

- **One small dependency change, after S3** (Brad, 18 and 19 Nov 2026), with its own full regression:
  - the plain `npm audit fix` for `body-parser` (high) and `qs` (moderate), never `--force`;
  - `"argon2@0.45.1": false` in `allowScripts`, which silences npm's warning on every `npm ci` (argon2 loads from its
    shipped prebuilds; sign-in P1, 11 Oct 2026).

  The four moderate findings in the dev tooling (`esbuild` through `drizzle-kit`) are fixable only with `--force`, so
  they stay.

- **Revisit S2's two residual risks when LVRF first holds confidential customer-side data** (Brad, 18 Nov 2026).
  The two: a `brad` process changing the API's code, and one using the API's database login to insert a prompt and a
  `sent` row for a cleared account. The fix then: the research process builds its own prompt from a root-owned copy of
  the composer, so "the prompt is current" and the published-rows rule (D5) are its checks too, not the API's alone.

- **A verified case's status line on every printed page** (Brad, 19 Nov 2026, from S3's Gate A; not in S3).
  - **Today:** a verified case on customer-side evidence prints no banner, because the case prints one only when there
    is something to disclose. Its verification shows only in the closing disclaimer, while the run page shows a
    VERIFIED banner (`Workbench.tsx`).
  - **The item:** every page of a verified case carries a status line, matching the run page's VERIFIED banner. For
    example: "VERIFIED: measured result verified by {name, role} on {date} against {system}".
  - **Condition (Brad):** it ships before any verified case is printed for a customer.
  - S3's fixture, a verified case the CFO lens shows (`scripts/lib/s3_cfo_fixture.sh`), is the test bed.

- **A full-text confirmation on the other free-text steward forms** (Brad, 19 Nov 2026, S4's D1; a follow-up, not in
  S4). The forms with no confirmation that record free text:
  - the claim;
  - the walk's "Record the opened citation";
  - outcome evidence (`AddEvidenceCard`);
  - "State the hypothesis";
  - "Record the summary";
  - "Record the erratum";
  - "Record fact".

  Each gets S4's `ConfirmFields`: every field in full, with its count. S4's route and database refusals already cover
  their evidence fields.

- **The confidence legend's markers as SVG** (Brad, 19 Nov 2026, from S3's Gate C; a small item, not in the fix).
  - **The problem:** the legend of the "Confidence over time" chart sets four glyphs that no face the app carries
    has, so the print falls back to system fonts, embedded as Type 3:

    | Glyph | Code point | Fell back to |
    |---|---|---|
    | ● | U+25CF | `.SFNS` |
    | ○ | U+25CB | `.SFNS` |
    | ◆ | U+25C6 | Lucida Grande |
    | ┆ | U+2506 | PingFang SC |

    Read from Brad's run 3 default print, 19 Nov 2026.
  - **The item:** draw them as SVG shapes in the tokens, so a print embeds only Bebas Neue, Barlow, Barlow Condensed
    and the mono face.

- **The measurement date, sealed in new runs** (Brad, 25 Nov 2026, from S7b's Compounding ruling, option (b)).
  - **The gap:** a run's seal records no date for its actual; only the live outcome does (`actual_measured_at`).
  - **The item:** seal the actual's measurement date in every new run. Compounding then also requires different dates,
    once both runs carry one. Runs sealed before it keep their bytes and are read as today, by their evidence rows.
- **A print record for issued stories** (Brad, 25 Nov 2026, from S7b). **Required before any story is printed for a
  customer.**
  - **The gap:** a value case's Print writes a print-request row (`record_documents`), which needs a run and an
    outcome. An issued story has neither, so its Print writes nothing today. The issued story's own row is the record
    of what it says, not of who printed it, or when.
  - **The item:** a print request recorded for each print of an issued story (which story, which form, who, when),
    before the browser prints, as the value case's.

- **State-dependent scripts build their own fixtures or read the copy's state** (Brad, 25 Nov 2026, from S7b's
  regression; L39 for the whole regression). A newer snapshot of prod must not break a script: four failed on the dump
  taken after Brad's six Curia rows only because prod had moved since 14 Nov (`verify_commit_measure_verify`'s batch
  already recorded; `verify_figure_class`'s rows with a class; `verify_plain_words`'s classification note;
  `verify_s1_hypothesis_rule`'s account already classified). Until then the regression runs on the pinned
  `lvrf_snapshot_20261114.dump`, and a newer dump only for the story of the real record and the equivalence.
- **DONE (26 Nov 2026, `ff31a8b`, Gate A in BUILD_STATUS): every script stops its servers by the port they listen
  on** (Brad, 25 Nov 2026, from S7b's cross-check). `scripts/lib/finish.sh` stops each port a script names on any exit,
  only when the listener is its own (`owns_listener`, `scripts/lib/ports.sh`), and `scripts/run_regression.sh` fails a
  script that leaves one. Was: **next after S7b.1, ahead of the rest of 3.1 (Brad, 25 Nov 2026):** S7b.1's regression again left a Vite on a script's port
  (5198 and 5197 refused `verify_corrections` and `verify_pov_print`; nineteen in all were stopped by hand). Twenty Vite
  servers from earlier runs were still listening (npx's node child outlives the wrapper a script stops). The other half
  is done in S7b: every script refuses to start when one of its ports is taken (`scripts/lib/ports.sh`).
- **Next after story-print closes, a test-only commit: `ports.sh` takes the work dir by its real path** (Brad, 7 Dec 2026,
  from §39's targeted runs). Run on its own, `verify_s3_print_family` left `main`'s client Vite listening on 5342
  (pid 33626, `node /private/var/folders/…/T/lvrf_s3.BSkoXn/main/client/node_modules/.bin/vite --port 5342`). The
  system's `TMPDIR` ends in "/", so `$W` was `…/T//lvrf_s3.BSkoXn`. That Vite was started by `cd` into `$W/main/client`,
  and node prints the resolved path, with one slash, so `owned_pid` never found `$W/` in its command line. `finish.sh`
  refused, as designed, to stop a listener it could not prove its own, and failed the script naming it. Latent since
  `ff31a8b` (26 Nov), when s3's cleanup began checking ownership; under `run_regression.sh` each script's `TMPDIR` has
  no trailing slash, so it never showed there; `verify_port_stops`' own-dir cases (`tsx "$W/listen.cjs"`, Chrome's
  `--user-data-dir="$W/chrome"`) carry `$W` literally, so a doubled slash still matched. s3's worktree Vite is the
  only server any verify script starts by `cd` into `$W`. Fixed in s3 alone at `211a050` (`pwd -P`); at `35f25af`,
  s3 run on its own with the system's `TMPDIR` passed 133/0 with 5342 free afterwards. To do:
  - `ports.sh` normalises `$W` to its real path (`pwd -P`) before matching, covering every script; s3 keeps its own
    `pwd -P`;
  - `verify_port_stops` gains a case: `TMPDIR` set with a trailing slash, a listener started by `cd` into `$W`, stopped
    by `stop_port` as the script's own, the port free afterwards;
  - a break that removes the normalisation, which must fail that case.
- **Next, beside the `ports.sh` item: `run_regression.sh` checks the tree** (Brad, 7 Dec 2026, from §39's Gate A). No
  script checks the whole tree: each "restored byte-identical" check covers only the files that script breaks, so a file
  changed mid-run by anything else is not caught. During §39's Gate A a 3.1 entry was written into `docs/` at 21:12:32
  and restored at 21:13:13 EST, inside the s3-alone run, and nothing in the run would have seen it. To do:
  - at start, record the tree: `git status --porcelain` and HEAD;
  - refuse a dirty tree unless its changes are declared;
  - at the end, fail the run if the tree or HEAD differs from the start, naming each file;
  - a break: a file changed mid-run must fail the run.

  Until it exists, every Gate A record says the tree check was done by hand, not by the regression.
- **Next, a priority beside the tree check: the testid inventory** (Brad, 8 Dec 2026, from §40's Gate A). The first
  regression at `3928f2d` found three walks the build's search had missed: `verify_cohort` read `book-confidence` and
  `book-scope`, which D6 hid behind `account_count > 0`, and two pack walks read a fixture's measure name whole, which
  item 7(b) splits across the heading and the line below. To do:
  - record, from the walks' own runs, the testids each walk reads and the testids each page state renders;
  - before the regression starts, name every testid a walk reads that its page state no longer renders, and refuse to
    start;
  - a break: a testid removed from a page a walk reads must stop the run before it starts;
  - **whole-text containers** (Brad, 8 Dec 2026, from §42's Gate A, where `verify_accounts_home` read the whole text of
    a row's `span.block` and §42 added the erratum's sentence inside it): record, for each walk, the containers whose
    whole text it reads (`innerText`, `textContent`, a clone's text, with the children it strips first), and before the
    regression starts flag any page change that adds an element inside one of them;
  - a break: an element added inside a container a walk reads whole must be flagged before the run starts.
  - **page roots** (Brad, 19 Dec 2026, from §46's trial regression, where `verify_d1` compared its DOM dump of `main`
    with main's and the build's search had not counted it as a reader of the facts card): record which walks read a
    page's root whole (`main`, `body`, or a full DOM dump), and count each as a reader of every container on that page,
    so any change to that page flags it before the regression starts;
  - a break: an element added anywhere on a page a walk reads from its root must be flagged before the run starts.
- **Next, beside the `ports.sh` item: a break is walked only once it is served** (Brad, 7 Dec 2026, from §39's Gate A).
  In the regression at `35f25af`, `verify_steward_safety`'s break S2 (a muted row's acts shown without "Show actions")
  was not caught: its walk found nothing wrong and exited 0, as if the break had not been applied. It was caught in three reruns on fresh
  14 Nov restores, so 1 miss in 4 runs, cause unknown. It failed in the safe direction: a break not applied, reported
  as not caught, never a pass. The S2 walk's own output is lost, because `broke` writes every break's walk to one
  `brk.log`, which S3 and S4 overwrote. To do:
  - a shared helper in `scripts/lib/` that, after a break's edit (and after its restore), confirms the served module
    contains the edit (for a client file, the module as Vite serves it) before the walk runs, and fails the break as
    "not applied" if it does not;
  - adopted by every script that now waits a fixed time after a break (37 scripts edit files and sleep a fixed time; the
    exact list, and how a server-file break shows it is served, settled when the slice is planned);
  - each break's walk log kept under its own name, never overwritten by the next break's;
  - a break of the helper itself: an edit it is told to expect but that is not served must fail as "not applied".
- **DONE (26 Nov 2026, deployed at `c8a143e`, Gate C clean; LVRF_PLAN §36): S7b.2, one current story per account and
  audience** (Brad, 26 Nov 2026, from S7b.1's Gate C, widened at approval from one per hash). Brad issued the same
  version-2 story twice, 44 s apart (`fb473904`, `78c1a025`), and withdrew the second as a duplicate. As planned before
  the approval:
  - **Refused:** a duplicate issue, meaning the same account, audience and hash while a story with them is current (not
    withdrawn). Refused in the route and in the database guard (`lvrf_story_record_guard`), with its plain sentence
    and a break.
  - **On the page:** when nothing has changed since the current story, "Issued as <id> on <date>" in place of the
    issue button.
  - **As built (§36):** `story_records_one_current` (0056); the same hash and a changed record each refused in Brad's
    words; "The record has changed since <id> was issued. Withdraw it to issue the new story." when it has.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **The "Issued stories" list: each entry's short id, the current one marked, dates with "(UTC)"** (Brad, 26 Nov 2026,
  from S7b.2's Gate C). On `/accounts/:id/story` the list reads "Story of record, for your company · issued 2026-11-26 by
  …" with no id, no mark of which story is current, and dates without "(UTC)". Each entry gives its short id, the current
  one is marked, and every date says "(UTC)". Close to the withdrawal line's "(UTC)" below: the two may be one item.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **A draft that matches the current story says so** (Brad, 26 Nov 2026, from S7b.2's Gate C). When the draft's hash is
  the current story's, the draft's banner ("DRAFT — on screen only …") and its stage line (" · a draft, not issued") say
  that this is the story already issued, instead of "a draft, not issued". Nothing changes when the record has changed.

- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **The withdrawal line shows "(UTC)", as the issue line does** (Brad, 26 Nov 2026, from S7b.1's Gate C). An issued
  story's dates are UTC; the withdrawal line ("Withdrawn 2026-11-26 by …") does not say so.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **Run hashes in the ledger do not break across lines** (Brad, 26 Nov 2026, from S7b.1's Gate C). A 64-character run
  hash wraps inside its cell in print ("…fe1a" / "de03"); it prints on one line, whole.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **Published-figure rows stay on one page** (Brad, 26 Nov 2026, from S7b.1's Gate A; the next print item). In the
  printed story a row of "What each published figure can and cannot support" can split across pages (the "8,487 Total
  badges" row, page 3 to 4 of the full form). The fix, a check from the PDFs and its break, as S7b.1's ledger rows.
- **The plain-words sweep's window crosses a summary/provenance join** (Brad, 25 Nov 2026, from S7b's Gate A).
  - **The case:** on `/runs` (`client/src/components/C3Batches.tsx` line 132), the system-exercise batch quotes each
    candidate's note, which `server/routes/creditAndMarks.ts` line 424 builds as `summary || ' (' || provenance || ')'`.
    A code in the stored summary, near its end, gets a ±25-character window running across the app's ` (` into the
    stored provenance. That string is in no row, so the sweep counts the record's own words as app text: Brad's
    classification note on `e4a47f31`, "(S1, D1)".
  - **The fix:** clip the window at the edge of the stored text (the summary's end), never change its length.
  - **A break:** a code the app writes into its own text next to the join is still caught.
  - Not changed in S7b's gate.
- **`verify_s1_hypothesis_rule`'s 27 failures on prod's later state** (under L39: state-dependent scripts read the copy's
  state). On any copy taken after 15 Nov, Skillsoft's outcome `f23ee6a8` carries the hypothesis Brad stated, and the
  account is classified. The script's fixture assumes neither, so 27 checks fail from "hypothesis counts" on. They fail
  the same way, word for word, under S7a (`2a189e1`) and S7b. The script must build its own fixture account, or read the
  copy's state.
- **The plain-words sweep timed out on a pack page** (S7a's run on the fresh copy, 25 Nov 2026).
  - `/packs/pharmaceutical-biotechnology` did not finish within 60 s, so the sweep read 53 of 54 pages, and its coverage
    checks failed as they should (an unread page proves nothing).
  - S7b's run on the same copy read all 54.
  - **To find out:** whether the pack page is slow, or the 60 s budget is too tight under load. It must be measured,
    not retried.

- **From Brad's UX review (7 Dec 2026).**
  - **Before the pilot, small:**
    - (a) The header overflows at about 1250 px, hiding "Sign out".
    - (b) Runs' "Walked" shows raw ISO timestamps; show the plain local date (§28).
    - (c) Confirmed on screen: mixed dashes on the War Room's tiles; Runs' confidence reads "25.0" where the rest of
      the app reads "25 / 100".
    - (d) Trace Scotts run 1's provenance, "SCOTT'S: SCOTTS_OUTIDE_IN", and give it a plain label if it is sealed.
  - **Wording:**
    - (e) Say what Health's percentage measures.
    - (f) The War Room's "spread not below 12" in plain words, and its empty state said once.
    - (g) Packs: "claimable as a hypothesis, not as a result".
    - (h) Short measure names with the definition below; a contents list on each pack page; citations in the body
      font.
  - **After the freeze, with §34:**
    - (i) Runs grouped by account: the latest per line, earlier runs folded.
    - (j) The packs index shows each pack's status and sets empty packs apart.
  - **Noted:** every pack measure shows "Value levers (0)", which raises the solution catalog's priority (Roadmap
    additions, item 3).
- **From the refusal register's REC family (Brad, 7 Dec 2026):**
  - **(a) G-REC-1, the one CASCADE foreign key.** `offering_capabilities.offering_id` → `offerings` is
    `ON DELETE CASCADE` (`db/schema.ts:2083`, since migration `0005`, `1a9ab59`, 2 Aug 2026), against `CLAUDE.md` rule
    2's "every FK is ON DELETE RESTRICT"; the other 246 are `RESTRICT`. It cannot fire today (`offerings` has its
    no-delete trigger, and `lvrf_app` holds no DELETE). A migration to `RESTRICT`.
  - **(b) Retirement without its status change is stated only on 15 governed tables** (rule 2: "Retirement is
    `deleted_at` plus a status change"). Of the 20 governed tables with both `deleted_at` and `status`, five refuse it
    (four `…_retirement_is_complete` CHECKs, and `lvrf_evidence_final` on `evidence`). The 15: assessments,
    business_metrics, capabilities, engagements, heartbeats, institution_entities, institution_facts, institutions,
    offerings, persons, reflections, stewardship_returns, tenants, value_outcomes, value_runs.
  - **(c) One generic record-invariants check,** each part with a break:
    - for every governed table, a delete as the owner is refused (today 19 of the 54 no-delete triggers have a check
      that attempts one);
    - every foreign key in the catalog is `RESTRICT`;
    - every table with `deleted_at` enforces its status change;
    - a write to `hardening_manifest` as `lvrf_app` is refused (the register's Finding 1; Brad, 7 Dec 2026). Whether
      the ownership check's 44 relations include it stays stated as unconfirmed.
- **From the refusal register, version 1 (`docs/LVRF_REFUSAL_REGISTER.md`, 7 Dec 2026; its "Gaps, ranked by risk"
  holds the full list):**
  - **(a) Version 2, the page layer.** Add the refusals made by a page. The rules refused **only** by a page (D4) are
    flagged as the weakest kind, since any write that does not use the page skips them. Also: the War Room's refusal
    to sum money, and the disclosure banner (rule 6).
  - **(b) G-ACC-1: five steward-only routes have no check that a non-steward is refused:**
    - `POST /api/research-ai/industries/:industryId/clearances`;
    - `POST /api/customer-roles/:id/revoke`;
    - `POST /api/value-outcomes/:outcomeId/commitment/withdraw`;
    - `POST /api/evidence/about-batch` (its check exists, but did not run: (d));
    - `POST /api/evidence/:id/supersede`.

    The first and third are untested at the database too. One 403 check each, in `verify_steward_acts.sh`.
  - **(c) G-ACC-2: eight database steward refusals have no check:** LRF-DOC-26, DOC-29, DOC-34.3, DOC-34.5,
    OUT-42.2, OUT-47, PCK-45.1, REC-26.1. One break each, by SQL as a non-steward.
  - **(d) `verify_evidence_final.sh`'s before-the-batch branches never run on today's snapshot** (steps 9 and 10,
    `if [ -z "$POST" ]`; 19 checks, among them the about batch's 403, 409 and 422). Run them on a clone made before
    the batch, so both branches run in every regression.
  - **(e) U-20: `scripts/grant_access.ts` shows the steward raw text.** It does not check that the grantee is current,
    non-simulated vendor staff. The database refuses, and the command line prints its text with the table name and
    the full ids (`scripts/lib/cli.ts:179`). Check the grantee in the script first, and say it plainly.
  - **(f) The prefix hole in `screenMessages`.** It strips only `LVRF: table: ` or `LVRF: table uuid: `. A message
    with no colon after them keeps the raw table name and the full id on screen. None reaches a screen today. Make the
    strip, or a test over every raise, catch it.
  - **(g) Rule 4 at the database (G-OUT-1).** These are untested at the database:
    - a verified outcome names a human verifier (LRF-OUT-38);
    - a simulated person may not verify (LRF-OUT-67);
    - a simulated person may not be the assessor of record (LRF-EVD-55);
    - a reflection is reviewed by a named person (LRF-EVD-31);
    - AI-assisted assessment evidence may not support an actual (LRF-EVD-52).

    After these, the spine's order at the route (G-OUT-2) and what is fixed at commit (G-OUT-3).
  - **(h) `hardening_manifest`:** the attempted write as `lvrf_app` is part of the generic record-invariants check
    above.
  - **(i) DONE (7 Dec 2026): `fsevents@2.3.3`'s install script declined** (Brad, 7 Dec 2026, as with argon2's). It is
    in `package-lock.json` (through `tsx`) and `client/package-lock.json`, `hasInstallScript: true`, a dev and optional
    dependency for macOS only, so the box never installs it. npm 11 had reported it as pending in both. It is declined
    in both: `"fsevents@2.3.3": false` in `package.json`'s `allowScripts`, and in a new `allowScripts` in
    `client/package.json`. The client's copy is the one vite's watcher loads, and fsevents is the only package there
    with an install script. `npm install --dry-run` reported it once in each directory before and reports nothing
    after. The lockfiles are unchanged. The package ships its built `fsevents.node`, so declining its script removes
    nothing.
    - **Proof that the dev server still reloads on an edit:** one run of `verify_s4_form_confirmation` on a fresh
      restore of `lvrf_snapshot_20261114.dump` (`restore_prod_copy.sh`, exit 0). 176 passed, 0 failed, in 221 s, the
      same 176 as at `a9d8639`.
    - Its four W6 breaks, which edit source and need the dev server to reload, are each caught, and each control
      passes after the restore (`s4.log` lines 154–166). The breaks left no source changed.
    - Logs, mode 600 with `SHA256SUMS`: `~/lvrf-backups/regression-logs/fsevents-s4-20261207T142853/` (`restore.log`,
      `s4.log`).
- **`s4_walk.mjs` can stall without saying where** (test only; found 7 Dec 2026, the refusal register's regression at
  `a9d8639`). `verify_s4_form_confirmation` took 23 minutes against 3½ (217 s and 215 s in two other runs that day),
  every check passing. The working folder's file times put about 7 minutes in the main W6 walk (between `w6warn`'s and
  `w6locator`'s screenshots) and about 12¾ in the W6-B2 control (after its confirmation screenshot), with no vite
  reload in between. No time limit ran out: every capped wait succeeded. The walk:
  - opens a new Chrome tab on each of its 24 runs per script (`/json/new`) and never closes it, so one Chrome holds 24
    copies of the app on vite's live updates (`s5_walk.mjs` and `plain_words_sweep.mjs` close theirs);
  - waits on Chrome DevTools calls with no limit (`send`);
  - prints no times, so a stall cannot be placed more exactly than between two screenshots.

  **The fix:** close the tab at the end; give `send` a limit that fails a check naming the call; print each act's
  elapsed time. Then confirm in a full regression that the script runs in about 3½ minutes.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **A print through the browser's own print leaves no record** (Brad, 7 Dec 2026, from deps-dec's Gate C). Brad made
  three prints of Curia's value case that morning, and the record holds one print request (`e58403b5`): only the page's
  Print button writes one (`POST /api/value-runs/:runId/print-request`, O4). Cmd+P and File › Print write nothing.
  Either record a print on the browser's `beforeprint` event too, or say on the page and in the record that only the
  Print button is recorded.
- **The story print record: a story's Print records nothing** (Brad, 7 Dec 2026, at §39's approval). The value case's
  Print writes a `print_request` (O4); an issued story's Print writes nothing, so no print of a story is on the record.
  Until this exists, the story's record line says "not a recorded print: only LVRF's Print button records one" (§39,
  the addition to D1). Then: a story print request, its record line carrying the request's id, as the value case's.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **The Print button notes "Print with Margins: Default"** (Brad, 7 Dec 2026, from deps-dec's Gate B). Printed with
  Margins: None, the value case had neither its banners nor its record line on any page: the browser drops the
  `@page` margin boxes that carry them. With Margins: Default, all 4 pages carried both. The CSS was byte-identical.
- DONE (8 Dec 2026 UTC, deployed at `859a871`, Gate C clean; LVRF_PLAN §39): **A closed W6 is badged "Next" while the run is locked** (Brad, 7 Dec 2026, from W6's Gate B). With a locked run,
  W6 says "evidence added now would not be in it" and shows no form, yet its badge reads "Next". A closed step should
  not present as the next one.
- **Run source labels as a governed display label, if more code-like ones appear** (Brad, 8 Dec 2026, at §40's
  approval, D1). §40 gives the five code-like sealed labels on prod (`curia_validated`, `curia_outside_in`,
  `curia_lot_acceptance`, `customer_zero`, "Scott's: scotts_outide_in") a display-only plain label from a small client
  map. If more appear, plain labels become a governed display label: a steward act, audited, never more entries in the
  client map. The sealed label itself never changes.
- **The record line's printed date stays on one line** (Brad, 8 Dec 2026 UTC, from §39's Gate B). On the value case
  printed by its Print button the record line wraps inside the date, at "2026-", so "printed 2026-" ends one line and
  "12-08 (UTC)" begins the next. The date (and "(UTC)") should never break; the line may wrap only between its
  " · "-separated parts. With a check on the printed PDF and a break.
- **A test for LRF-DOC-48: a value case is not printed when its print request was not recorded** (Brad, 7 Dec 2026,
  from §39's Gate A). The page refuses it (`ValueCasePage.tsx:237`: "The print request was not recorded, so the page
  was not printed.", and no call to the browser's print), but no script makes the request fail, so the register counts
  it untested. Make the print request fail (the route answering an error, or the request never answered), then check
  that the browser's print is not called, the sentence is shown, no `print_request` row is written, and the record
  line does not name a request. A break that prints anyway must be caught. Then the row moves to tested.
- **LRF-EVD-90 decided: the route does not refuse a baseline-evidence link after a lock** (Brad, 9 Dec 2026; the
  question was recorded from §39's Gate A, 7 Dec 2026). A baseline link lands on the outcome
  (`value_outcome_evidence`), not on the run, and `lvrf_case_chain` seals the outcome's current baseline links when a
  run is locked, so the next run on that outcome seals it: the intended path. Two items follow:
  - **(a) Correct the register's note on LRF-EVD-90.** It says such evidence "would not be in the locked run"; it
    should say a link added after the lock is not in the locked run, but is sealed by every later run on the same
    outcome, by design.
  - **(b) The page keeps evidence addable after a lock,** labelled "Counts from the next run; the locked run's seal is
    unchanged", so the page and the route agree. W6 closes its form today; this reopens it with the label, with a check
    and a break that shows the form without the label.
- **Older readers follow a capability link forward to an offering's current version** (§43 Gate A, Brad, 9 Dec 2026).
  After a version, `offeringAttachment.ts`, `outsideInWalk.ts`, `valueLevers.ts` and `industryPack.ts`'s lever path
  still show the link's original (superseded) row. The §43 panels and the catalog follow `superseded_by_id` forward
  (`CAP_CUR` in `server/routes/catalog.ts`); the same walk in each reader, with a check that a version shows once and
  current, and a break that shows the superseded row.
- **Pipes whose exit status decides PASS or FAIL** (§43 Gate A, Brad, 17 Dec 2026; the list is
  `~/lvrf-backups/regression-logs/65abbb7/pattern_search/FINDINGS.md`). Under `pipefail`, `grep -q` at the end of a pipe
  exits at its first match, and a producer still writing makes the pipe read "no match" (measured: 0 of 20 misread at
  10 KB, 20 of 20 at 100 KB). In a negated check that is a **false PASS**: 30 lines, among them two breaks that would
  read as caught (`verify_c2.sh:342`, `verify_c3.sh:267`), the refused/went helpers (`verify_record_invariants.sh:42`,
  `:43`; `verify_catalog.sh:92`, `:98`, `:105`) and the box-side `step0_act_presence.sh:60`, `:76`. In a positive check
  it is a false FAIL: 303 lines in 47 files. And a bare `N="$(grep -c …)"` under `set -e` stops the script on a count
  of 0 (`verify_plain_server.sh:170`, `verify_plain_words.sh:195`). Fix the negated lines first, then the positive
  ones, with the repo's own `has() { grep "$@" > /dev/null; }` (`verify_pov_print.sh:43`); add `|| true` to the bare
  counts; and have `run_regression.sh`'s 3.1 tree check also refuse `| grep -q` in a script that sets `pipefail`. A
  break for each kind: a producer of 100 KB with the match on line 1, read right.
- **A source recorded before source types says so** (Brad, 17 Dec 2026, from §43's Gate B; D1). The catalog's "A source
  with no class recorded" (`client/src/api/catalog.ts:60`) reads "Source recorded before source types (1 Aug 2026)".
- **Unreachable code on the account page** (found at W6's Gate A, 7 Dec 2026). `InstitutionPage.tsx` returns every
  customer account to the workspace (line 533), so the `!view.institution.is_tenant_self` blocks in the own-company
  view below it never render: the outside-in walk (line 600, from `6d02c40`, 12 Oct 2026, when the walk was a card on
  the classic page) and `PovAuthoring` (line 633), among others. Remove them, with a check that the own-company view is
  unchanged. Not changed in W6.

## 3.1 close-out (Brad, 16 Dec 2026)

Recording a ruling (Brad, 16 Dec 2026): the 3.1 close-out sequence.

1. **The split.** 3.1 is ratified on 31 Dec 2026 against what has shipped, as 3.0 was on 15 Nov. Every 3.1 item not
   shipped by then moves to a new "3.2" section, each with its trigger or reason. No gate is shortened to meet 31 Dec; a
   block that slips moves to early January.

2. **The order** (each block gets its own plan for Brad's approval, with Tests in full; a block's dates are targets):
   - **17–18 Dec:** §43 Gate B and Gate C.
   - **18–22 Dec, D1, pages and wording (deploy):** §42's three cosmetic items; LRF-EVD-90 (b); one confidence format
     and the War Room tile dash; gold-ink contrast with an app-wide AA check; the legend markers as SVG; older readers
     following a capability link forward; the unreachable account-page code; "words a person should not have to read";
     full-text confirmation on the remaining free-text forms. Gate B about 22 Dec.
     **Done:** §44 closed 18 Dec 2026 (UTC), deployed at `dbca3bd`, Gate C clean.
   - **21–24 Dec, H1, harness (test-only, no deploy):** the tree check; `ports.sh` `pwd -P`; the served-module helper
     for every script that edits then waits; the zero-check section helper; the pipe-pattern findings from `65abbb7`
     (all of `FINDINGS.md`); the s4 stall; `verify_deploy_steps` made deterministic; **evidence folders keep logs,
     PDFs, checksums and diffs, not build trees** (Brad, 18 Dec 2026, from §44's Gate A: `f74497f`'s folder is 841 MB
     and 71,570 files, of which 71,038 files and 798 MB are the regression scripts' `tmp/` work folders, mostly
     headless Chrome profiles); `verify_catalog`'s pre-0057 commit derived from `0057_s43_catalog.sql`'s file history,
     not pinned (Brad, 18 Dec 2026; pinned to `9354d36` in §44).
   - **26–29 Dec, D2, record and steward acts (deploy):** retire a fact; the pack-basis note correction; L54; the
     measurement date sealed in new runs; evidence dates not in the future; REC (b), retirement with its status change
     on the 15 tables; the story print record; the verified case's status line. Gate B about 29 Dec. The sealed
     measurement date is the riskiest item; if it can't pass Gate A in time, it alone moves to January.
   - **27–30 Dec, H2, access and register tests (test-only, moved up from 4–15 Jan):** G-ACC-1, G-ACC-2, G-OUT-1 to 3;
     `verify_evidence_final`'s unrun branches; the LRF-DOC-48 test; `screenMessages`' prefix; U-20; the testid and
     whole-text inventory, with the walks that read a page root (Brad, 19 Dec 2026); L39 state-dependent scripts with `verify_s1`'s 27 failures; the plain-words window; the
     pack-page timeout; the 32 scripts cloning dev `lvrf`; the refusal register version 2 (page layer).
   - **30–31 Dec:** Matt's brief and the demo refresh; 3.1 ratified; 3.2 recorded.

   Brad's rulings in parallel: the customer-confidential text ruling (roadmap item 2); the ~40 writes open to any staff
   member; §34's mock-ups; c6ba3453's supersession.

3. **§34 keeps its dates (D8):** Gate B and Gate D by 22 Jan 2027, the 4–15 Jan window untouched. Its build may start
   once both rulings and the mock-ups are approved.

4. **The RFP Analyzer moves to 3.2.** In 3.1, before 31 Dec: the confidential-text ruling, and a design for LVRF's
   analyzer taken from CVAF's as patterns only (no CVAF data). Then: built in 2027 on synthetic documents only; used on
   a real RFP only after Skillsoft agrees in writing to LVRF holding a customer's documents. That agreement is an ask
   for Matt in January.

5. **3.2, with triggers:**
   - **Waiting on data:** pack ratify and demote, and the Pack Contract's certification (N = 2 institutions' systems of
     record, the 2027 engagements).
   - **Waiting on an agreement with Skillsoft on customer data:** §34's (a) figures; revisiting S2's residual risks; the
     RFP Analyzer's real use.
   - **Before any Skillsoft commitment:** who commits on the tenant's own account.
   - **Who states a claim** (Brad, 17 Dec 2026, from §43's Gate B: claim `89c07855`'s text is LVRF's research reasoning,
     "the confounders the research names", not Skillsoft's statement, so it is not approved as "Skillsoft's claim" and
     stays a draft): a claim drawn from LVRF's research needs its own label and source class, or a Skillsoft catalog
     owner who adopts it in Skillsoft's name, before it is approved. Ask Skillsoft to name a catalog owner (the second
     steward).
   - **Size:** the CHRO and Board lenses; the drafting assistant; solutioning verdicts and their design ruling; P3, P5,
     P8; sources as their own records; a source file per evidence row; the planned-acts queue; code-splitting; the UI
     conformance audit.

### Placement rulings (Brad, 17 Dec 2026)

Every open 3.1 item was checked against the blocks above; these place the ones not yet placed.

- **D1:** "one confidence format and the War Room tile dash" is dropped (shipped in §40, item 3, deployed at `cca7409`;
  marked DONE above). Added: §32's two small items (the same-name warning's title run into its sentence; account
  inputs' assessment path removed); and §43 Gate B's "Source recorded before source types (1 Aug 2026)". Focus and
  labels join D1's app-wide check: the small fixes in D1, the rest listed for 3.2.
- **"Classify as…" on an unclassified customer account:** shipped in S5 (D6, the account frame's "Classify as…",
  `client/src/lib/accountFrame.ts:32`), not in S1, which built it for the tenant's own account only. Marked DONE above.
- **D2:** adds the rest of the future-dates ruling: `baseline_measured_at` (W4), then a role's `granted_at`.
- **D2 also takes the run seal's forward walk** (Brad, 17 Dec 2026, at §44's approval): `lvrf_case_chain` follows an
  offering link to the offering's current version, beside the sealed measurement date, since both change what new runs
  seal. **Until D2 ships, no offering gets a second version** (a procedural rule; `BUILD_STATUS.md`).
- **H2:** adds the other company's non-steward on every steward-only write route in `verify_tenant_scope`; REC (c), the
  record-invariants check, on every governed table (§43 built it for its four tables); LRF-EVD-90 (a), the register's
  note, with register version 2. H2 may run into early January; it is test-only.
- **L46–L53,** checked against `BUILD_STATUS.md`, `LVRF_PLAN.md`'s loose-ends table and the code: L46, L47, L50, L52
  and L53 are DONE (the table). L48 (Curia's LAR lever and hypothesis, Brad's acts once a source for the mechanism is
  found and opened; §17), L49 (a lever's citation as a reference to an evidence row: a schema change on `value_levers`)
  and L51 (whether the POV lists evidence with no hypothesis, decided with UX-1 slice 5) go to 3.2. None is small.
- **§34:** Brad's UX review (i), runs grouped by account, and (j), the packs index's status, are named under it.
- **3.2 adds:**
  - **The 3.0 ratification's remainder:** Q1, the Rule76 doctrine source; roster items 7, 11, 14 and 15's generated
    reference sections; the rest of items 3 (Q7) and 4 (Q8); item 12 and the draft's test; D9.
  - **S2's Gate B step 8 and its act session.** Trigger: the API is funded.
  - **The rest of the Pack Contract,** with its certification (import, deltas, validation, activation, inheritance, the
    projection drift check, the pack driving every stage).
  - **CVAF-style standalone briefs** (cost of delay, roadmap appendix).
  - **UX-1 slice 5** (copy pass, index pages, L44, L45) **and L43.**
  - **Link corrections in the supersession batch.**
  - **Run source labels as a governed display label.** Trigger: more code-like labels appear.
  - **Focus and labels** beyond D1's small fixes.
  - **L48, L49, L51.**
  - **From §44's Gate A** (Brad, 18 Dec 2026): the gap after the drawn arrow (`Arrow.tsx`, §44's ruling of 17 Dec) is a
    little tight; the point of view's outcome block repeats once per hypothesis (`PovPage`, the same on main before
    §44).
  - **From §44's Gate B** (Brad, 18 Dec 2026):
    - W6's badge still reads "CLOSED" on a locked run while its evidence form is open below it;
    - W6's guidance names source classes by their keys (`public_filing`, `vendor_publication`, `impact_basis`), not
      their words;
    - the drawn arrow's hidden "to" sits at the end of each page in stream order, so a screen reader hears it apart
      from its line (the printed text layer is in page order);
    - two catalog drafts, `codecademy_enterprise` and `skillsoft_leadership_development_program`, cite
      compliance-leaders as a second source: check it before either is approved.
  - **From §46's Gate A** (Brad, 19 Dec 2026): `AccountEvidence.tsx:28`'s comment "Links are not moved" is wrong; the
    route moves a superseded row's outcome links and its exercise mark to the new row (`accountEvidence.ts:137-141`),
    as the page's own confirmation says.
- **Shipped, never marked DONE:** S1's hypothesis rule with the tenant's path, the case links and "one point"; §43's
  catalog page and G-REC-1 (deployed 17 Dec 2026); B4's steward safety; S4's and §37's full-text confirmations and the
  repeated-value refusal; §32's Measure by's earliest day; deps-dec's dependency change; S3's printed case and POV in
  the CVAF family; §40's UX review items (a)–(h) and the record line's date; §42's five findings from §40's Gates A and
  B. Each is marked DONE at the 31 Dec ratification.

## Roadmap additions (Brad, 7 Dec 2026)

Learned from CVAF **as patterns only**: no CVAF data, row or document is copied into LVRF, and nothing here reaches
CVAF. In this order:

1. **The refusal register** (docs only; **straight after W6**). One list of every rule LVRF refuses by. Each entry has:
   - an id;
   - where it is enforced: database (CHECK, trigger, guard), route, page;
   - the test that proves it (script and check);
   - a status: *enforced and tested*, *enforced, untested*, *stated only*, or *superseded*.

   It completes the zero-check audit (3.1, Brad 19 Nov 2026) and shows which steward writes still lack a test that a
   non-steward is refused.
2. **A ruling on customer-confidential text** (drafted in December; **before §34's build**). What of a customer's own
   words may enter the append-only record (§34's free-text notes; later, RFPs), and what is kept only as a hash and a
   length, with its retention. The record is append-only (rules 2 and 3), so this is ruled before any such text can
   be written.
3. **The solution catalog** (planned in December; **built after §34**). Skillsoft's offerings as governed entries: a
   draft, approved by the steward, with every change logged. It builds on value levers, offering attachment and
   capability claims.
   - Raised in priority by Brad's UX review (7 Dec 2026): every pack measure shows "Value levers (0)".
   - **Designed and approved as §43 (Brad, 8 Dec 2026),** to be recorded in LVRF_PLAN after §42 closes; target
     deployed by 23 Dec, ahead of Brad's meeting with Skillsoft's CRO in early January. No gate is shortened to meet it.
   - **A second steward (Brad, 8 Dec 2026, with §43's approval):** when Skillsoft names a catalog owner, approvals of
     catalog entries and claims move to them as a second steward. Until then Brad drafts and approves, and the record
     names him in both roles.
4. **The RFP Analyzer** (**after item 2 and §34**). It proposes needs and facts from a customer's RFP:
   - each one traced to its place in the document;
   - each one verified by the steward before it counts.

   AI proposes and a person accepts (rule 4, the governing AI principle).
5. **Sources as their own records, with a population note** (3.0 draft candidate 8, `LVRF_3.0_DRAFT.md` item 8; ruled
   for 3.1, Q11). The only home for benchmarks: a benchmark is cited evidence, never an account's baseline.

**Considered and not added (Brad, 7 Dec 2026):**
- **Financial modelling** stays out (`LVRF_3.0_DRAFT.md`, "Not in 3.0").
- **Needs analysis** stays at the level of outcomes: group results only, nothing learner-facing.
- **Deep research and industry packs** are already built. Pack certification waits on two institutions' systems of
  record (N = 2, recorded and not lowered).

## 4.0 (recorded so nothing is lost)

- **The Realization Flywheel** (a CVAF pattern; Brad, 5 Nov 2026): for each measured outcome, variance against the
  sealed projection split into timing and adoption, base, rate, and an unexplained remainder that is shown, never
  absorbed; negative variance reported as plainly as positive; never smoothed or netted before it is shown per item;
  null is not zero. It needs measured actuals against committed targets, which the 2027 engagements will be the first to
  supply.
