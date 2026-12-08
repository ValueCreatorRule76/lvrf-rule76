/** §40 item 3 (Brad, 8 Dec 2026; standard 5): a score is written "n / 100" everywhere, never bare ("25.0"). */
export const scoreWords = (score: string | number) => `${Number(score)} / 100`;
