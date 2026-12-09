import { BrowserRouter, Routes, Route } from 'react-router-dom';
import { RunPage } from './pages/RunPage';
import { RunsIndexPage } from './pages/RunsIndexPage';
import { AccountsIndexPage } from './pages/AccountsIndexPage';
import { PacksIndexPage } from './pages/PacksIndexPage';
import { IndustryPackPage } from './pages/IndustryPackPage';
import { InstitutionPage } from './pages/InstitutionPage';
import { PovPage } from './pages/PovPage';
import { LineagePage } from './pages/LineagePage';
import { ActorProvider, useActor } from './actor/ActorContext';
import { SignInOverlay, SignInPage } from './actor/SignIn';
import { ChangePasswordPage } from './actor/ChangePassword';
import { AppHeader } from './components/AppHeader';
import { SnapshotsPage } from './pages/SnapshotsPage';
import { ValueCasePage } from './pages/ValueCasePage';
import { IssuedStoryPage, StoryDraftPage } from './pages/StoryPage';
import { PoliciesPage } from './pages/PoliciesPage';
import { CatalogPage } from './pages/CatalogPage';
import { WarRoomPage } from './pages/WarRoomPage';
import { AccountFocusProvider } from './components/AccountFocus';
import { useAccountFocus } from './components/accountFocusContext';
import { AccountFrame } from './components/AccountFrame';

// Sign-in P2a. Nobody signed in: the sign-in page, in place of the routes —
// the URL is kept, so the page asked for opens once signed in. A session
// that ends mid-task: the routes stay mounted (a half-filled form keeps its
// fields) and the sign-in panel opens over them.
function SignedInRoutes() {
  const { status } = useActor();
  // S5: a write from the frame itself ("Classify as…") remounts the page, so it reads its record again.
  const { pagesKey } = useAccountFocus();
  if (status === 'loading') return null;
  if (status === 'signed_out') return <SignInPage />;
  // Band A: a starting password is replaced before anything else is shown.
  if (status === 'must_change') return <ChangePasswordPage forced />;
  return (
    <>
      {/* S5 (LVRF_PLAN §24): the account in focus, under the header, on screen only. */}
      <AccountFrame />
      <Routes key={pagesKey}>
        <Route path="/" element={<AccountsIndexPage />} />
        <Route path="/book" element={<WarRoomPage />} />
        <Route path="/runs" element={<RunsIndexPage />} />
        <Route path="/runs/:id" element={<RunPage />} />
        <Route path="/runs/:id/case" element={<ValueCasePage />} />
        <Route path="/policies" element={<PoliciesPage />} />
        {/* §43: the solution catalog, the steward's page. */}
        <Route path="/catalog" element={<CatalogPage />} />
        <Route path="/engagements/:id/snapshots" element={<SnapshotsPage />} />
        <Route path="/packs" element={<PacksIndexPage />} />
        <Route path="/packs/:slug" element={<IndustryPackPage />} />
        <Route path="/accounts/:id" element={<InstitutionPage />} />
        <Route path="/accounts/:id/pov" element={<PovPage />} />
        <Route path="/accounts/:id/story" element={<StoryDraftPage />} />
        <Route path="/stories/:id" element={<IssuedStoryPage />} />
        <Route path="/lineage/:table/:id" element={<LineagePage />} />
      </Routes>
      {status === 'expired' && <SignInOverlay />}
    </>
  );
}

export default function App() {
  return (
    <BrowserRouter>
      <ActorProvider>
        <AccountFocusProvider>
          {/* UX-1 slice 2: today's row from 640 px up; one "Menu" row below (AppHeader). */}
          <AppHeader />
          <SignedInRoutes />
        </AccountFocusProvider>
      </ActorProvider>
    </BrowserRouter>
  );
}
