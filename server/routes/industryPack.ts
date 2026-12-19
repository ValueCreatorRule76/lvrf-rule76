import { Router } from 'express';
import type { Pool } from 'pg';
import { isUuid } from './params.js';
import { actorTenantId } from '../lib/tenantScope.js';
import { respondServerError } from '../lib/serverError.js';
import { CURRENT_OFFERING } from '../lib/currentOffering.js';

/**
 * LVRF 2.0 item 5, industry packs — the read side. Two GET routes: every
 * industry for the actor's tenant with a measure count, and one industry's
 * full pack by slug.
 *
 * BOTH ARE READS — actorContext (server/middleware/actorContext.ts) only
 * opens a transaction and sets req.dbClient for MUTATING_METHODS; it
 * returns early on GET. So this queries the pool directly (same as
 * persons.ts, gapRegister.ts, runsIndex.ts).
 *
 * TENANT-SCOPED, NOT GLOBAL. This is a vendor's own view of its own packs,
 * not a cross-tenant listing: actorTenantId (lib/tenantScope.ts, sign-in
 * P3). The pack is looked up by slug WITH the tenant in the WHERE — a slug
 * is unique only within a tenant, so there is no single row "of another
 * tenant" to check and log; another tenant's slug is simply not found.
 */


export function industryPackRouter(pool: Pool): Router {
  const router = Router();

  // GET /api/industries — every industry for the actor's tenant, with a
  // measure count. LEFT JOIN + COUNT(...) FILTER means an industry with no
  // measures yields a row with measure_count = 0, not an omitted row — the
  // honest state (seven of ten empty today) has to be visible, not
  // filtered away as if it were absence of data rather than data.
  // COUNT(...)::int — Postgres COUNT is bigint, which node-pg returns as a
  // string; cast so the client gets a number, same convention as
  // gapRegister.ts's `count(*)::int AS n`.
  router.get('/', async (req, res) => {
    try {
      const tenantId = actorTenantId(req);

      const { rows } = await pool.query(
        `SELECT
           ind.id,
           ind.name,
           ind.slug,
           COUNT(im.id) FILTER (
             WHERE im.deleted_at IS NULL AND im.superseded_by_id IS NULL
           )::int AS measure_count
         FROM industries ind
         LEFT JOIN industry_measures im ON im.industry_id = ind.id
        WHERE ind.tenant_id = $1
        GROUP BY ind.id, ind.name, ind.slug
        ORDER BY ind.name`,
        [tenantId],
      );
      res.json(rows);
    } catch (err) {
      respondServerError(res, err);
    }
  });

  // GET /api/industries/:slug/pack — by SLUG, not id. This is a URL a
  // person will type or forward to a colleague; /packs/manufacturing is
  // legible where a uuid is not. 404 covers both "no such slug" and "slug
  // exists for a different tenant" identically, same reasoning as the
  // parse route's industry lookup in industryResearch.ts.
  //
  // deleted_at IS NULL AND superseded_by_id IS NULL on industry_measures —
  // a governed row resolved by something other than its primary key must
  // filter the supersession chain itself; nothing does it implicitly.
  // industries carries neither column (see db/schema.ts — it is not a
  // fully governed table), so the industry lookup itself has no such filter.
  //
  // An industry with zero measures still returns 200 with measures: [] —
  // an empty pack is a real state, not an error.
  router.get('/:slug/pack', async (req, res) => {
    try {
      const tenantId = actorTenantId(req);

      const slug = req.params.slug;

      const { rows: [industry] } = await pool.query<{ id: string; name: string; slug: string }>(
        `SELECT id, name, slug FROM industries WHERE slug = $1 AND tenant_id = $2`,
        [slug, tenantId],
      );
      if (!industry) {
        res.status(404).json({ message: `industry '${slug}' not found` });
        return;
      }

      // addressable DESC, then name — what can be claimed comes first.
      // THE REVIEW TRAVELS WITH THE MEASURE. A pack entry exists only
      // because a person accepted a research result (researchResultsReview,
      // industryResearch.ts), and their review_note is where a caveat raised
      // at review lives — a caveat the research itself may not have written
      // into the citation. Before this join the page showed the measure's
      // own columns only, so a reviewer's "confirm this threshold before
      // relying on it" was invisible to the account manager reading the
      // pack. LEFT JOIN, and `review` is null when no accepted result points
      // at the measure: every entry reachable today has one, but a null says
      // "no review on record" rather than inventing one.
      const { rows } = await pool.query<{
        id: string; name: string; unit: string; direction: string; definition: string;
        why_it_pays: string; addressable: boolean; addressable_reasoning: string;
        confounders: string; citation: string; status: string;
        review_note: string | null; reviewed_at: string | null; reviewed_by: string | null;
        research_tool: string | null; parsed_at: string | null;
        result_id: string | null;
        note_correction: { id: string; note: string; reason: string; corrected_by: string; corrected_on: string; count: number } | null;
      }>(
        // §46 item 3 (L54 (b)): the reviewer's note as it stands is the head of its corrections, if any; the note as
        // accepted stays the result's own review_note, final (research_results_review_final), shown beside it.
        `SELECT im.id, im.name, im.unit, im.direction, im.definition, im.why_it_pays, im.addressable,
                im.addressable_reasoning, im.confounders, im.citation, im.status,
                rr.review_note, rr.reviewed_at, reviewer.full_name AS reviewed_by,
                rr.research_tool, rr.parsed_at, rr.id AS result_id,
                (SELECT json_build_object('id', x.id, 'note', x.note, 'reason', x.reason, 'corrected_by', xp.full_name,
                                          'corrected_on', to_char(x.corrected_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
                                          'count', (SELECT count(*) FROM research_result_note_corrections z WHERE z.research_result_id = rr.id))
                   FROM research_result_note_corrections x JOIN persons xp ON xp.id = x.corrected_by_person_id
                  WHERE x.research_result_id = rr.id
                    AND NOT EXISTS (SELECT 1 FROM research_result_note_corrections y WHERE y.corrects_id = x.id)) AS note_correction
           FROM industry_measures im
           LEFT JOIN research_results rr
                  ON rr.industry_measures_id = im.id AND rr.review_state = 'accepted'
           LEFT JOIN persons reviewer ON reviewer.id = rr.reviewed_by_person_id
          WHERE im.industry_id = $1 AND im.deleted_at IS NULL AND im.superseded_by_id IS NULL
          ORDER BY im.addressable DESC, im.name`,
        [industry.id],
      );

      const measures = rows.map(({ review_note, reviewed_at, reviewed_by, research_tool, parsed_at, result_id, note_correction, ...m }) => ({
        ...m,
        // `note` is the note as it stands; `accepted_note` the note as accepted, set only when a correction replaced it.
        review: reviewed_at === null
          ? null
          : {
            note: note_correction ? note_correction.note : review_note, reviewed_by, reviewed_at, research_tool, parsed_at,
            result_id, accepted_note: note_correction ? review_note : null, correction: note_correction,
          },
      }));

      // Tested and excluded (industryExclusions.ts): measures a person
      // judged do not belong in this pack at all. Returned beside the pack
      // so the page can show what was considered and set aside — the same
      // reason the table exists: so the same wrong proposal is not made
      // twice. The research's proposal, when there was one, travels
      // separately from the person's reason, as it is stored.
      const { rows: exclusions } = await pool.query(
        `SELECT x.name, x.reason, x.citation, x.excluded_at,
                p.full_name AS excluded_by,
                x.proposed_by_research_tool, x.proposal_text
           FROM industry_measure_exclusions x
           JOIN persons p ON p.id = x.excluded_by_person_id
          WHERE x.industry_id = $1
          ORDER BY x.name`,
        [industry.id],
      );

      // Q4c1b: RETIRED ENTRIES ARE SHOWN, NOT HIDDEN. An entry a steward
      // took back out of the pack keeps its place on the page — who retired
      // it, when, why, and the review it was first accepted on — beside
      // "Tested and excluded". `excluded` says whether the name has since
      // been excluded (then it cannot return); otherwise a later accepted
      // result can bring it back as a new entry.
      const { rows: retired } = await pool.query(
        `SELECT im.name, im.unit, im.direction, im.citation, im.deleted_at AS retired_at,
                rb.full_name AS retired_by, im.retirement_reason,
                rr.review_note, reviewer.full_name AS reviewed_by, rr.reviewed_at,
                EXISTS (SELECT 1 FROM industry_measure_exclusions x
                         WHERE x.industry_id = im.industry_id AND x.name = im.name) AS excluded
           FROM industry_measures im
           LEFT JOIN persons rb ON rb.id = im.retired_by_person_id
           LEFT JOIN research_results rr
                  ON rr.industry_measures_id = im.id AND rr.review_state = 'accepted'
           LEFT JOIN persons reviewer ON reviewer.id = rr.reviewed_by_person_id
          WHERE im.industry_id = $1 AND im.status = 'retired'
          ORDER BY im.deleted_at DESC, im.name`,
        [industry.id],
      );

      // O1 (Outputs band, §5): each current entry's levers, and each lever's
      // solutions BESIDE what the offering can evidence (evidence_class,
      // verification_source) — "solutions per lever" says what each can
      // prove, not only that it exists. Levers carry no effect size.
      // WITHDRAWN ones stay, marked with who, when and why (after the
      // current ones); only a superseded lever gives way to its successor.
      const { rows: leverRows } = await pool.query<{
        id: string; industry_measure_id: string; name: string; mechanism: string; leading_indicator: string;
        citation: string; status: string; proposed_by: string; created_at: string;
        withdrawn_at: string | null; withdrawn_by: string | null; withdrawal_reason: string | null; solutions: unknown;
      }>(
        `SELECT l.id, l.industry_measure_id, l.name, l.mechanism, l.leading_indicator, l.citation, l.status,
                p.full_name AS proposed_by, l.created_at,
                l.deleted_at AS withdrawn_at, rb.full_name AS withdrawn_by, l.retirement_reason AS withdrawal_reason,
                coalesce((SELECT json_agg(json_build_object(
                    'id', lo.id, 'offering_key', o.offering_key, 'name', o.name, 'family', o.family,
                    'evidence_class', o.evidence_class, 'verification_source', o.verification_source,
                    'basis', lo.basis, 'linked_by', lp.full_name, 'linked_at', lo.linked_at,
                    'withdrawn_at', lo.retired_at, 'withdrawn_by', lr.full_name, 'withdrawal_reason', lo.retirement_reason)
                    ORDER BY lo.retired_at IS NOT NULL, o.name, lo.linked_at)
                    FROM lever_offerings lo JOIN offerings o ON o.id = ${CURRENT_OFFERING('lo.offering_id')} JOIN persons lp ON lp.id = lo.linked_by_person_id
                    LEFT JOIN persons lr ON lr.id = lo.retired_by_person_id
                   WHERE lo.value_lever_id = l.id), '[]') AS solutions
           FROM value_levers l JOIN persons p ON p.id = l.proposed_by_person_id
           LEFT JOIN persons rb ON rb.id = l.retired_by_person_id
          WHERE l.industry_measure_id IN (SELECT id FROM industry_measures WHERE industry_id = $1)
            AND l.superseded_by_id IS NULL
          ORDER BY l.deleted_at IS NOT NULL, l.name, l.id`,
        [industry.id],
      );
      const leversOf = new Map<string, Omit<(typeof leverRows)[number], 'industry_measure_id'>[]>();
      for (const { industry_measure_id, ...l } of leverRows) {
        const list = leversOf.get(industry_measure_id) ?? [];
        list.push(l);
        leversOf.set(industry_measure_id, list);
      }
      const measuresWithLevers = measures.map((m) => ({ ...m, levers: leversOf.get(m.id) ?? [] }));
      // The tenant's offering catalog, for the steward's "link a solution".
      const { rows: offerings } = await pool.query(
        `SELECT offering_key, name, family, evidence_class, verification_source FROM offerings
          WHERE tenant_id = $1 AND deleted_at IS NULL AND superseded_by_id IS NULL
            AND NOT (supersedes_id IS NOT NULL AND status IN ('draft', 'proposed')) ORDER BY name, offering_key`,
        [tenantId],
      );

      res.json({ industry, measures: measuresWithLevers, exclusions, retired, offerings });
    } catch (err) {
      respondServerError(res, err);
    }
  });

  return router;
}
