/**
 * §44 item 7 (3.1, from §43's Gate A, Brad 9 Dec 2026): a capability or lever link stays on the offering row it was
 * made to; a reader follows it forward through superseded_by_id to the offering's current version, as the catalog's
 * panel does (CAP_CUR, server/routes/catalog.ts). A scalar subquery: the current version's id for the link's column.
 * The run seal walks forward too since §46 (block D2): a v6 run's chain, lvrf_case_chain_v6, reads each link through
 * lvrf_offering_head (hardening.sql section 42), the same walk in SQL; lvrf_case_chain (v4, v5) reads the linked row.
 */
export function CURRENT_OFFERING(col: string): string {
  return `(WITH RECURSIVE f(id) AS (SELECT ${col} UNION ALL SELECT o2.superseded_by_id FROM f JOIN offerings o2 ON o2.id = f.id WHERE o2.superseded_by_id IS NOT NULL) SELECT f.id FROM f JOIN offerings o3 ON o3.id = f.id WHERE o3.superseded_by_id IS NULL LIMIT 1)`;
}
