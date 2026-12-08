import { TOP_ASKS, type AsksRead } from '../lib/asks';

/** §40 item 10 (wording approved by Brad, 8 Dec 2026): "Next asks:" then a short list, each ask on its own line with its
 * own full stop, then "and N more". Nothing when none are open, or not yet read. */
export function TopAsks({ asks, className = 'mt-1 block text-[11.5px] text-ink-70' }: { asks: AsksRead; className?: string }) {
  if (!asks || asks.status !== 'ok' || asks.asks.length === 0) return null;
  const more = asks.asks.length - TOP_ASKS;
  const stop = (t: string) => (/[.!?]$/.test(t.trim()) ? t.trim() : `${t.trim()}.`);
  return (
    <span className={className} data-testid="top-asks">
      <span className="block text-ink-45">Next {asks.asks.length === 1 ? 'ask' : 'asks'}:</span>
      {asks.asks.slice(0, TOP_ASKS).map((a, i) => <span key={i} className="block" data-testid="top-ask">{stop(a)}</span>)}
      {more > 0 && <span className="block" data-testid="top-asks-more">and {more} more</span>}
    </span>
  );
}
