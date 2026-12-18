import { apiFetch } from './http';

/** §43 (LVRF_PLAN §43): the solution catalog, as the server answers it. */

export interface CatalogSource { class?: string; url?: string; retrieved_at?: string; document?: string; dated?: string; note?: string }

/** An offering as an account executive sees it: never a figure (D5). */
export interface ClaimedOffering {
  id: string; offering_key: string; name: string; family: string;
  ratified_by: string | null; ratified_at: string | null; sources: CatalogSource[];
  via_capabilities?: string[]; via_levers?: string[];
}
export interface ApprovedClaim {
  id: string; claim: string; citation: string | null; source_class: string | null; measure: string; capability: string;
  approved_by: string | null; approved_at: string | null;
}
export interface ClaimedPanel { claims: ApprovedClaim[]; offerings: ClaimedOffering[] }

export interface RunClaimed extends ClaimedPanel { tenant_name: string; capability: string | null }
export interface PackClaimed { tenant_name: string; measures: Record<string, ClaimedPanel> }
export interface AccountClaimed { tenant_name: string; outcomes: (ClaimedPanel & { outcome_id: string; metric: string; capability: string })[] }

export interface CatalogEntry {
  id: string; offering_key: string; name: string; family: string; description: string; evidence_class: string;
  verification_source: string; evidence_artifacts: string[]; source_refs: CatalogSource[]; status: string; version: number;
  supersedes_id: string | null; superseded_by_id: string | null; created_at: string; deleted_at: string | null;
  ratified_by: string | null; ratified_at: string | null; retired_by: string | null; retirement_reason: string | null;
  capabilities: string[];
}
export interface CatalogClaim {
  id: string; claim: string; citation: string | null; source_class: string | null; status: string; capability: string; measure: string;
  industry: string; claimed_by: string; claimed_at: string; approved_by: string | null; approved_at: string | null;
  retired_by: string | null; retired_at: string | null; retirement_reason: string | null;
  /** §43 D5 at approval: the claim carries a figure, so it is never approved (the server's FIGURE). */
  has_figure: boolean;
}
export interface CatalogResearch {
  id: string; field_name: string; raw_response: Record<string, unknown>; review_state: string; research_tool: string;
  parsed_at: string; reviewed_by: string | null; reviewed_at: string | null; review_note: string | null; offering_id: string | null;
}
export interface Catalog { tenant_name: string; entries: CatalogEntry[]; claims: CatalogClaim[]; research: CatalogResearch[] }

async function get<T>(path: string): Promise<T | null> {
  try {
    const r = await apiFetch(path);
    return r.ok ? ((await r.json()) as T) : null;
  } catch {
    return null;
  }
}
export const fetchRunClaimed = (runId: string) => get<RunClaimed>(`/api/value-runs/${runId}/claimed-offerings`);
export const fetchPackClaimed = (slug: string) => get<PackClaimed>(`/api/industries/${encodeURIComponent(slug)}/claimed-offerings`);
export const fetchAccountClaimed = (institutionId: string) => get<AccountClaimed>(`/api/institutions/${institutionId}/claimed-offerings`);
export const fetchCatalog = () => get<Catalog>('/api/catalog');

/** A source's class in plain words (Brad, 9 Dec 2026): never the raw value on screen. */
export function sourceWords(s: CatalogSource, company: string): string {
  if (s.class === 'published_catalog') return `${company}'s published catalog${s.retrieved_at ? `, read ${s.retrieved_at}` : ''}`;
  if (s.class === 'sow_material') return `Statement of work material${s.document ? `: ${s.document}` : ''}${s.dated ? `, dated ${s.dated}` : ''}`;
  return `Source recorded before source types (1 Aug 2026)${s.retrieved_at ? `, read ${s.retrieved_at}` : ''}`;
}
export function classWords(c: string | null, company: string): string {
  return c === 'published_catalog' ? `${company}'s published catalog` : c === 'sow_material' ? 'Statement of work material' : 'no source recorded';
}
