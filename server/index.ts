import { screenMessages } from './lib/screenMessage.js';
import './env.js';

import express from 'express';
import { pool } from './db/pool.js';
import { actorContext } from './middleware/actorContext.js';
import { requireActor } from './middleware/requireActor.js';
import { actorHeaderMode } from './lib/actorHeader.js';
import { originCheck, originGuard } from './lib/origin.js';
import { requestLog } from './lib/requestLog.js';
import { authRouter } from './routes/auth.js';
import { healthRouter } from './routes/health.js';
import { personsRouter } from './routes/persons.js';
import { engagementsRouter } from './routes/engagements.js';
import { runsRouter } from './routes/runs.js';
import { lineageRouter } from './routes/lineage.js';
import { jsonBodies } from './lib/jsonBodies.js';
import { runsIndexRouter } from './routes/runsIndex.js';
import { accountInputsRouter } from './routes/accountInputs.js';
import { institutionFactsRouter } from './routes/institutionFacts.js';
import { cohortRouter } from './routes/cohort.js';
import { bookRouter } from './routes/book.js';
import { engagementRetireRouter } from './routes/engagementRetire.js';
import { snapshotsRouter } from './routes/snapshots.js';
import { industryMeasureRetireRouter } from './routes/industryMeasureRetire.js';
import { accountResearchRouter, accountResearchReviewRouter } from './routes/accountResearch.js';
import { outsideInWalkRouter } from './routes/outsideInWalk.js';
import { aiResearchRouter } from './research/aiResearch.js';
import { valueLeverRouter, leverOfferingRouter, leverOfferingRetireRouter } from './routes/valueLevers.js';
import { hypothesisInstitutionRouter, valueHypothesisRouter, referenceExampleRouter } from './routes/valueHypotheses.js';
import { analystOfRecordRouter, accountPersonLinkRouter } from './routes/accountPersonLinks.js';
import { evidenceCitationRouter } from './routes/evidenceCitation.js';
import { accountEvidenceRouter, evidenceActsRouter } from './routes/accountEvidence.js';
import { industryExclusionsRouter } from './routes/industryExclusions.js';
import { industryAddRouter } from './routes/industryAdd.js';
import { policiesRouter, monetizationRatesRouter, milestonesRouter, milestoneChangeRouter, caseRecordsRouter } from './routes/valueCaseInputs.js';
import { valueCaseRouter } from './routes/valueCase.js';
import { outcomeWithdrawalsRouter, outcomeSpineRouter } from './routes/outcomeWithdrawals.js';
import { institutionsIndexRouter } from './routes/institutionsIndex.js';
import { offeringAttachmentRouter } from './routes/offeringAttachment.js';
import { institutionClassifyRouter } from './routes/institutionClassify.js';
import { institutionViewRouter } from './routes/institutionView.js';
import { institutionInputsRouter } from './routes/institutionInputs.js';
import { valueOutcomesRouter } from './routes/valueOutcomes.js';
import { outcomeWalkRouter } from './routes/outcomeWalk.js';
import { outcomeEvidenceRouter } from './routes/outcomeEvidence.js';
import { produceRunRouter } from './routes/produceRun.js';
import { validateMetricRouter } from './routes/validateMetric.js';
import { metricPackBasisRouter } from './routes/metricPackBasis.js';
import { lockRunRouter } from './routes/lockRun.js';
import { correctionsOutcomeRouter, erratumRouter } from './routes/corrections.js';
import { institutionStoriesRouter, storiesRouter } from './routes/stories.js';
import { creditErrataRouter, customerRoleGrantRouter, customerRoleRevokeRouter, figureFindingRouter, misstatedFindingsRouter, systemExerciseRouter } from './routes/creditAndMarks.js';
import { recordDocumentsWriteRouter, recordDocumentsReadRouter } from './routes/recordDocuments.js';
import { compareRunsRouter } from './routes/compareRuns.js';
import { gapRegisterRouter } from './routes/gapRegister.js';
import { researchPromptRouter } from './routes/researchPrompt.js';
import { industryResearchRouter, researchResultNoteCorrectionsRouter, researchResultsReviewRouter } from './routes/industryResearch.js';
import { industryPackRouter } from './routes/industryPack.js';
import { capabilityClaimsRouter, claimActsRouter } from './routes/capabilityClaims.js';
// §43 (LVRF_PLAN §43): the solution catalog.
import { catalogRouter, offeringActsRouter, claimedOfferingsRunRouter, claimedOfferingsPackRouter, claimedOfferingsInstitutionRouter } from './routes/catalog.js';
import { catalogResearchRouter, catalogResearchReviewRouter } from './routes/catalogResearch.js';

const app = express();
// Caddy is the only client of this process and connects from 127.0.0.1.
// Trusting the loopback proxy makes req.ip the browser's address (from
// X-Forwarded-For) and req.secure true behind HTTPS — the sign-in rate
// limit and the Secure cookie flag both depend on it (routes/auth.ts).
app.set('trust proxy', 'loopback');

// Throws on a malformed LVRF_PUBLIC_ORIGIN: a bad value refuses to start
// rather than guess (lib/origin.ts).
const origins = originCheck();
if (origins.mode === 'fallback') {
  console.error(
    'LVRF: LVRF_PUBLIC_ORIGIN is not set in production. Writes are checked against the ' +
    "request's own origin (fallback) — cross-site writes are still refused. Set it in .env.",
  );
}

// Sign-in P2b. Throws — refusing to start — on LVRF_ALLOW_ACTOR_HEADER=1 in
// production, or on a value that is not 0 or 1 (lib/actorHeader.ts).
const actorHeader = actorHeaderMode();
if (actorHeader === 'on') {
  console.warn(
    'LVRF: LVRF_ALLOW_ACTOR_HEADER=1 — the X-Actor-Person-Id header is accepted as the actor ' +
    'when there is no session. For verify scripts only; never in production.',
  );
}

// L31: one line per /api request (method, route pattern, status, ms,
// session y/n; never a value). First, so a refusal before routing — a 401,
// a bad body, a foreign origin — is logged too (lib/requestLog.ts).
app.use(requestLog(app));
// P2 (P2-D5): a research import's body may be larger (lib/jsonBodies.ts).
app.use(jsonBodies());
// §30 D4: a hardening message's "LVRF: <table>:" prefix leaves the screen (the record keeps it).
app.use(screenMessages());
// Every mutating /api request, sign-in included: JSON only, and no
// cross-site or foreign-origin write (lib/origin.ts).
app.use('/api', originGuard(origins));
// Before requireActor: signing in is how a person becomes an actor, and
// health must answer without one (routes/auth.ts, lvrf-deploy.sh).
app.use('/api/auth', authRouter(pool));
app.use('/api/health', healthRouter(pool, origins.mode, actorHeader));
// Every other /api route needs an actor, reads included (P2a). From P2b
// that is the session; the header only in actorHeader 'on'.
app.use('/api', requireActor(pool, actorHeader));
app.use(actorContext(pool));
app.use('/api/persons', personsRouter(pool));
app.use('/api/engagements', engagementsRouter(pool));
app.use('/api/runs', runsIndexRouter(pool));
app.use('/api/runs', runsRouter(pool));
// P2: where a figure came from (read-only).
app.use('/api/lineage', lineageRouter(pool));
app.use('/api/account-inputs', accountInputsRouter(pool));
app.use('/api/institutions', institutionsIndexRouter(pool));
app.use('/api/institutions', offeringAttachmentRouter(pool));
app.use('/api/institutions', institutionClassifyRouter(pool));
app.use('/api/institutions', institutionViewRouter(pool));
app.use('/api/institutions', institutionInputsRouter(pool));
app.use('/api/institutions', institutionFactsRouter(pool));
app.use('/api/institutions', valueOutcomesRouter(pool));
app.use('/api/value-outcomes', outcomeWalkRouter(pool));
app.use('/api/value-outcomes', outcomeEvidenceRouter(pool));
// C1: the steward's two correction acts (LVRF_PLAN §9).
app.use('/api/value-outcomes', correctionsOutcomeRouter(pool));
app.use('/api/engagements', produceRunRouter(pool));
app.use('/api/engagements', engagementRetireRouter(pool));
app.use('/api/engagements', snapshotsRouter(pool));
app.use('/api/industry-measures', industryMeasureRetireRouter(pool));
app.use('/api/institutions', accountResearchRouter(pool));
app.use('/api/account-research-results', accountResearchReviewRouter(pool));
app.use('/api/institutions', outsideInWalkRouter(pool));
app.use('/api/industry-measures', valueLeverRouter(pool));
app.use('/api/value-levers', leverOfferingRouter(pool));
app.use('/api/lever-offerings', leverOfferingRetireRouter(pool));
app.use('/api/institutions', hypothesisInstitutionRouter(pool));
app.use('/api/value-hypotheses', valueHypothesisRouter(pool));
app.use('/api/reference-examples', referenceExampleRouter(pool));
app.use('/api/institutions', analystOfRecordRouter(pool));
app.use('/api/account-person-links', accountPersonLinkRouter(pool));
app.use('/api/evidence', evidenceActsRouter(pool));
app.use('/api/evidence', evidenceCitationRouter(pool));
app.use('/api/institutions', accountEvidenceRouter(pool));
app.use('/api/business-metrics', validateMetricRouter(pool));
app.use('/api/business-metrics', metricPackBasisRouter(pool));
app.use('/api/business-metrics', researchPromptRouter(pool));
app.use('/api/value-runs', lockRunRouter(pool));
app.use('/api/value-runs', erratumRouter(pool));
app.use('/api/institutions', institutionStoriesRouter(pool));
app.use('/api/stories', storiesRouter(pool));
// C3 (26 Oct 2026): customer-side roles from a source; the errata the seals call for; system-exercise marks.
app.use('/api/institutions', customerRoleGrantRouter(pool));
app.use('/api/customer-roles', customerRoleRevokeRouter(pool));
app.use('/api/errata', creditErrataRouter(pool));
app.use('/api/errata', misstatedFindingsRouter(pool));
app.use('/api/system-exercise', systemExerciseRouter(pool));
app.use('/api/value-outcomes', figureFindingRouter(pool));
app.use('/api/value-runs', recordDocumentsWriteRouter(pool));
app.use('/api/value-runs', compareRunsRouter(pool));
app.use('/api/value-outcomes', recordDocumentsReadRouter(pool));
app.use('/api/value-outcomes', gapRegisterRouter(pool));
app.use('/api/industries', industryAddRouter(pool));
// B3 (P6; LVRF_PLAN §19): the value case's governed inputs, and the case itself.
app.use('/api/policies', policiesRouter(pool));
app.use('/api/value-outcomes', monetizationRatesRouter(pool));
app.use('/api/engagements', milestonesRouter(pool));
app.use('/api/roadmap-milestones', milestoneChangeRouter(pool));
app.use('/api/value-runs', caseRecordsRouter(pool));
app.use('/api/value-runs', valueCaseRouter(pool));
// B4 (§14, D3): withdrawing a measurement or a commitment.
app.use('/api/value-outcomes', outcomeWithdrawalsRouter(pool));
app.use('/api/institutions', outcomeSpineRouter(pool));
app.use('/api/industries', industryResearchRouter(pool));
// S2 (3.1; LVRF_PLAN §21): research with Claude. The key is held by the research process, never here (D2).
app.use('/api/research-ai', aiResearchRouter(pool));
app.use('/api/industries', industryPackRouter(pool));
app.use('/api/industries', industryExclusionsRouter(pool));
app.use('/api/research-results', researchResultsReviewRouter(pool));
app.use('/api/research-results', researchResultNoteCorrectionsRouter(pool));
app.use('/api/capabilities', capabilityClaimsRouter(pool));
// §43: the catalog page and its research, an entry's acts, a claim's acts, and the panels an account executive reads.
app.use('/api/catalog', catalogRouter(pool));
app.use('/api/catalog', catalogResearchRouter(pool));
app.use('/api/catalog-research-results', catalogResearchReviewRouter(pool));
app.use('/api/offerings', offeringActsRouter(pool));
app.use('/api/capability-claims', claimActsRouter(pool));
app.use('/api/value-runs', claimedOfferingsRunRouter(pool));
app.use('/api/industries', claimedOfferingsPackRouter(pool));
app.use('/api/institutions', claimedOfferingsInstitutionRouter(pool));
app.use('/api/cohort', cohortRouter(pool));
// S6 (LVRF_PLAN §25): the War Room's read. No money in it (D1).
app.use('/api/book', bookRouter(pool));

const port = Number(process.env.PORT ?? 3001);

// Loopback only (sign-in P2a). Caddy proxies to 127.0.0.1:3001 (ops/Caddyfile
// and the live /etc/caddy/Caddyfile), and the Vite dev proxy targets
// 127.0.0.1:3001 — never 'localhost', which can resolve to ::1 first.
const HOST = '127.0.0.1';
app.listen(port, HOST, () => {
  console.log(`LVRF API listening on ${HOST}:${port} (origin check: ${origins.mode}, actor header: ${actorHeader})`);
});
