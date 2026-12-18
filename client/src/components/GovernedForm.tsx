import { useRef, useState, type FormEvent, type ReactNode } from 'react';
import { postGoverned, type PostResult } from '../api/post';
import { useActor } from '../actor/ActorContext';

// Same value as the constant of this name in client/src/actor/ActorBar.tsx —
// matched, not imported from there, since that file owns the actor picker,
// not form chrome. Exported so every field this form renders (and every
// future GovernedForm caller) shares one focus treatment rather than each
// inventing its own.
// §44 item 5: the ring is gold-ink, not gold. Gold on white is 2.40:1, under the 3:1 WCAG 1.4.11 asks of a focus
// indicator; gold-ink is 5.04:1 on white and about 3.9:1 on ink, so one ring serves both surfaces.
export const FOCUS_RING =
  'outline-none focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-gold-ink';

/**
 * The primitive every governed write in this client is built on. It owns
 * three things a field-level component should not have to reimplement:
 * that provenance renders first, that a write is impossible with no actor
 * selected, and that the four PostResult states never share a treatment.
 *
 * A GOVERNANCE REFUSAL IS NOT AN ERROR. A 422 (`refused`) carries a message
 * naming an amendment and the reason a write was refused — the system
 * working, not failing. A 409 (`conflict`) is state saying no, not
 * governance, but it is still the system working, so it gets the identical
 * ink treatment. A network failure or 500 (`error`) is the system failing,
 * and is rendered deliberately quieter than a refusal, never louder — a
 * dropped connection must never look as significant as a constitutional
 * refusal. `ok` renders whatever the caller supplies, because a governed
 * write's consequence (a snapshot that will not change, a gate that still
 * won't clear) is often more important than the bare fact it succeeded.
 */
export interface GovernedFormProps<T> {
  path: string;
  /** Rendered first, in its own labeled block, above `fields`. */
  provenance: ReactNode;
  /** Label for the provenance block. Defaults to AddEvidenceCard's original wording. */
  provenanceLabel?: string;
  fields: ReactNode;
  /** Called only once the actor is known and the caller has already confirmed canSubmit. */
  buildBody: () => unknown;
  /** The caller's own field-level readiness (required fields filled, nothing left unset). */
  canSubmit: boolean;
  renderSuccess: (data: T) => ReactNode;
  submitLabel?: string;
  /** As GovernedAction's: a precondition the caller already knows has failed (e.g. a steward-only act, Q4c1). Set, every field and the button are disabled and this is shown; no request is attempted. The server stays the authority. */
  disabledReason?: string;
  /** Called once with the response data after a write is recorded — for a caller that must refetch. */
  onSuccess?: (data: T) => void;
  /**
   * Q4l (Brad, 13 Oct 2026): A SILENT FAILURE IS A BUG. While canSubmit is
   * false, what the form still waits for, in plain sentences, shown beside
   * the disabled button. A form that passes none still says something
   * ("Fill in every required field to submit."); no button is ever dead
   * without a reason.
   */
  unmet?: string[];
  /**
   * UX-1 standard 1 (DESIGN_SPEC §9): the ONE filled button on a screen is the
   * open step's next action. Set by the step that owns this form; everything
   * else stays outlined. Disabled, it is grey like any other, with its reason.
   */
  primary?: boolean;
  /**
   * C2c (Brad, 26 Oct 2026): when set, the first submit shows this statement of what will be
   * recorded, and the request is sent only on "Confirm"; "Back" returns to the fields.
   */
  confirm?: ReactNode;
}

export function GovernedForm<T>({
  path,
  provenance,
  provenanceLabel = 'Provenance — where this evidence came from',
  fields,
  buildBody,
  canSubmit,
  renderSuccess,
  submitLabel = 'Submit',
  disabledReason,
  onSuccess,
  unmet,
  primary = false,
  confirm,
}: GovernedFormProps<T>) {
  const { actor } = useActor();
  const [result, setResult] = useState<PostResult<T> | null>(null);
  const [confirming, setConfirming] = useState(false);
  // C2c (Brad, 26 Oct 2026): one request per submit. State updates only on the next render, so two clicks in
  // one tick would both see `submitting` false; the ref is set synchronously, on the first click.
  const inFlight = useRef(false);
  const [submitting, setSubmitting] = useState(false);

  const blockedLocally = Boolean(disabledReason);
  const disabled = blockedLocally || !actor || !canSubmit || submitting || result?.status === 'ok';

  async function send() {
    if (inFlight.current || blockedLocally || !actor || !canSubmit) return;
    inFlight.current = true;
    setSubmitting(true);
    const r = await postGoverned<T>(path, buildBody());
    setSubmitting(false);
    setConfirming(false);
    setResult(r);
    if (r.status === 'ok') onSuccess?.(r.data);
    else inFlight.current = false;
  }

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (inFlight.current || blockedLocally || !actor || !canSubmit || submitting) return;
    if (confirm && !confirming) { setConfirming(true); return; }
    await send();
  }

  return (
    <form onSubmit={handleSubmit}>
      {/*
        The same rule as the line by the button below, stated first: a
        visitor who fills in every field before noticing they cannot submit
        has already been let down once. This occupies the position the
        provenance block otherwise would — the first thing read — and the
        fieldset below disables every field it wraps, not only the button,
        so the form cannot be filled out before the requirement is met.
      */}
      {!actor && (
        <div className="mb-4 border-l-[3px] border-gold bg-offwhite px-3.5 py-3">
          <span className="block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45">
            Sign-in required
          </span>
          <p className="m-0 mt-1 text-[12.5px] text-ink">Sign in before writing.</p>
        </div>
      )}

      {actor && disabledReason && (
        <div className="mb-4 border-l-[3px] border-gold bg-offwhite px-3.5 py-3">
          <span className="block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45">
            Not yours to record
          </span>
          <p className="m-0 mt-1 text-[12.5px] text-ink">{disabledReason}</p>
        </div>
      )}

      <fieldset disabled={!actor || blockedLocally} className="m-0 min-w-0 border-0 p-0">
        <div className="mb-4 border border-rule bg-white px-3 py-3">
          <span className="mb-2 block text-[10px] font-semibold uppercase tracking-[.16em] text-gold-ink">
            {provenanceLabel}
          </span>
          {provenance}
        </div>

        <div className="mb-4">{fields}</div>
      </fieldset>

      {/*
        Above the button, not below it: on a long form the result is the
        most important thing on the page when it exists and must not
        require scrolling past a button that has already been pressed.
      */}
      {result && <ResultBlock result={result} renderSuccess={renderSuccess} />}

      {!actor && (
        <p className="m-0 mb-2 mt-4 text-[11px] text-ink-45">
          Sign in before writing — every write names the signed-in person.
        </p>
      )}

      {confirming && (
        <div className="mb-3 border-l-[3px] border-ink bg-offwhite px-3.5 py-3" data-testid="form-confirm">
          <span className="block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45">Confirm before recording</span>
          <div className="mt-1 text-[12.5px] text-ink">{confirm}</div>
          <div className="mt-2 flex gap-2">
            <button type="button" disabled={submitting} onClick={() => { void send(); }} data-testid="form-confirm-yes"
              className={'border border-ink bg-ink px-3 py-1.5 text-[12px] font-semibold text-offwhite disabled:cursor-not-allowed disabled:opacity-50 ' + FOCUS_RING}>Confirm</button>
            <button type="button" disabled={submitting} onClick={() => setConfirming(false)} data-testid="form-confirm-back"
              className={'border border-silver px-3 py-1.5 text-[12px] text-ink-45 hover:border-ink hover:text-ink ' + FOCUS_RING}>Back</button>
          </div>
        </div>
      )}
      <button
        type="submit"
        disabled={disabled || confirming}
        title={blockedLocally ? disabledReason : undefined}
        data-primary={primary && !disabled ? 'true' : undefined}
        className={
          primary
            ? 'border px-4 py-2 text-[12px] font-semibold tracking-[.04em] ' +
              (disabled ? 'cursor-not-allowed border-rule bg-rule-soft text-ink-45' : "border-ink bg-ink text-offwhite hover:bg-ink-70 after:ml-2 after:text-gold after:content-['→']") +
              ' ' + FOCUS_RING
            : 'border border-silver px-3 py-1.5 text-[9.5px] font-semibold uppercase tracking-[.1em] ' +
              (disabled
                ? 'cursor-not-allowed text-ink-25'
                : 'text-ink-45 hover:border-ink hover:text-ink') +
              ' ' +
              FOCUS_RING
        }
      >
        {submitLabel}
      </button>
      {actor && !blockedLocally && !canSubmit && !submitting && result?.status !== 'ok' && (
        <div className="mt-1.5 text-[11.5px] text-ink-45" data-testid="form-unmet">
          {unmet && unmet.length > 0
            ? <>To submit: {unmet.map((u, i) => <span key={i}>{i > 0 ? '; ' : ''}{u}</span>)}.</>
            : <>Fill in every required field to submit.</>}
        </div>
      )}
    </form>
  );
}

/**
 * The four PostResult treatments, extracted so every governed write in this
 * client renders them identically rather than each reimplementing its own.
 * GovernedForm uses this unchanged; GovernedAction.tsx is the other caller.
 */
export function ResultBlock<T>({
  result,
  renderSuccess,
}: {
  result: PostResult<T>;
  renderSuccess: (data: T) => ReactNode;
}) {
  if (result.status === 'ok') {
    return (
      <div className="mt-4 border border-rule bg-white px-4 py-3">
        <span className="inline-block whitespace-nowrap border border-healthy px-1.5 py-0.5 text-[9.5px] font-semibold uppercase tracking-[.1em] text-healthy">
          Recorded
        </span>
        <div className="mt-2 text-[12.5px] text-ink-70">{renderSuccess(result.data)}</div>
      </div>
    );
  }

  // refused (422) and conflict (409) share this treatment on purpose — both
  // are the system working, not failing, and neither may look like the
  // muted 'error' case below. Only the label differs, never the message:
  // result.message is the server's sentence, unwrapped and unprefixed.
  if (result.status === 'refused' || result.status === 'conflict') {
    return (
      <div className="mt-4 border border-ink bg-ink px-4 py-3 text-offwhite">
        <span className="mb-1 block text-[10px] font-semibold uppercase tracking-[.16em] text-offwhite/70">
          {result.status === 'refused' ? 'Write refused' : 'Write conflict'}
        </span>
        <p className="m-0 text-[12.5px] text-offwhite/[.82]">{result.message}</p>
        {/* Every issue the server named, verbatim (Q4c1) — a parse is
            refused wholesale, and the list is what tells the person what
            to re-run. */}
        {result.status === 'refused' && result.issues && (
          <ul className="m-0 mt-2 list-disc pl-5 text-[12px] text-offwhite/[.82]">
            {result.issues.map((i, k) => <li key={k} className="py-0.5">{i}</li>)}
          </ul>
        )}
      </div>
    );
  }

  // error — quieter than a refusal, not louder. The system failed; that is
  // a smaller claim than a named governance rule refusing the write.
  return <p className="mt-4 text-[12.5px] text-ink-45">{result.message}</p>;
}
