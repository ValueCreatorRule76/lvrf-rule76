import { NavLink } from 'react-router-dom';
import { Badge } from './workbench/Card';
import { FOCUS_RING } from './GovernedForm';

// THREE links. Packs sits second, not last: it is reference data an
// account reaches into, and runs are the log — Accounts, Packs, Runs
// follows that order, not alphabetical or build order. Packs now has a
// real index page (PacksIndexPage) to point at; before that page existed
// this bar deliberately omitted the link rather than aim it at one
// seeded slug.
//
// NO user menu, no sign-out, no settings. There is no user model — the
// perimeter is basic auth and the actor is a spoofable header
// (actorContext.ts) — so a menu here would assert a permission system
// that does not exist.
//
// Renders links only; DOES NOT touch ActorBar, which has its own job.
// App.tsx composes the two into one row.
//
// Active treatment reuses Badge's own tone vocabulary — solid (bg-ink,
// text-offwhite) for the active link, neutral for the rest — rather than
// inventing a colour or token for "active" that AMENDMENT-004 never
// defined. NavLink's render-prop form supplies isActive; the router
// decides, this component only renders what it's told.
const LINKS: { to: string; label: string; end?: boolean }[] = [
  { to: '/', label: 'Accounts', end: true },
  // S6 (LVRF_PLAN §25): the War Room, after the front door (Q7: the accounts stay the front door).
  { to: '/book', label: 'War Room' },
  { to: '/packs', label: 'Packs' },
  { to: '/runs', label: 'Runs' },
  { to: '/policies', label: 'Policies' },
  // §43 (LVRF_PLAN §43.4): the solution catalog, the steward's page.
  { to: '/catalog', label: 'Catalog' },
];

export function NavBar() {
  return (
    <nav className="flex flex-wrap items-center gap-2 border-b border-rule bg-white px-[30px] py-2.5">
      {LINKS.map((link) => (
        <NavLink key={link.to} to={link.to} end={link.end} className={FOCUS_RING}>
          {({ isActive }) => <Badge tone={isActive ? 'solid' : 'neutral'}>{link.label}</Badge>}
        </NavLink>
      ))}
    </nav>
  );
}
