import { TOP_ASKS, type AsksRead } from '../lib/asks';

/** §40 item 10: the first two asks under a score, then "and N more". Nothing when none are open, or not yet read. */
export function TopAsks({ asks, className = 'mt-1 block text-[11.5px] text-ink-70' }: { asks: AsksRead; className?: string }) {
  if (!asks || asks.status !== 'ok' || asks.asks.length === 0) return null;
  const more = asks.asks.length - TOP_ASKS;
  return (
    <span className={className} data-testid="top-asks">
      <span className="text-ink-45">Next {asks.asks.length === 1 ? 'ask' : 'asks'}: </span>
      {asks.asks.slice(0, TOP_ASKS).map((a, i) => <span key={i} data-testid="top-ask">{i > 0 ? '; ' : ''}{a}</span>)}
      {more > 0 && <span data-testid="top-asks-more">; and {more} more</span>}
    </span>
  );
}
