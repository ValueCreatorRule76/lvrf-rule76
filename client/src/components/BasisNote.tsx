import { useState } from 'react';
import { GovernedForm, FOCUS_RING } from './GovernedForm';
import { useActor } from '../actor/ActorContext';
import { shortId } from '../lib/shortId';
import type { BasisNoteShown } from '../lib/workspaceStatus';

const INPUT = 'w-full border border-rule bg-white px-2.5 py-1.5 text-[13px] text-ink ' + FOCUS_RING;
const LABEL = 'mb-1 block text-[10px] font-semibold uppercase tracking-[.16em] text-ink-45';
const BUTTON = 'border border-silver px-3 py-1.5 text-[9.5px] font-semibold uppercase tracking-[.1em] text-ink-45 hover:border-ink hover:text-ink ';

/**
 * §46 item 2: a metric's pack-basis note. The note as it stands is the last correction, or the note recorded when the
 * basis was set; a corrected note shows the recorded one beside it with its date. "Correct the basis note…" is the
 * steward's act: a new correction row, the recorded row never touched. A metric whose basis was set before the note
 * was linked to it (before 0052) names the note's row on its first correction (D5).
 */
export function BasisNote({ note, metricId, metricName, onDone }: {
  note: BasisNoteShown | undefined; metricId: string; metricName: string; onDone: () => void;
}) {
  const { actor } = useActor();
  const [open, setOpen] = useState(false);
  const [text, setText] = useState('');
  const [reason, setReason] = useState('');
  const [row, setRow] = useState('');
  if (!note) return null;
  const linked = note.evidence_id !== null;
  const current = note.current?.note ?? note.recorded_note;
  const chosen = linked ? note.evidence_id : row;
  const notSteward = actor?.is_steward ? undefined : `Correcting a basis note is the steward's act — ${actor?.steward_name ?? 'the steward'}'s alone.`;
  const unmet = [
    ...(!chosen ? ['choose the evidence row that holds the note'] : []),
    ...(text.trim() === '' ? ['write the corrected note'] : []),
    ...(reason.trim().length < 12 ? ['say why, in at least 12 characters'] : []),
  ];
  return (
    <div className="mt-1 text-[12px]" data-testid="basis-note" data-metric={metricId}>
      {current !== null && (
        <p className="m-0 text-ink" data-testid="basis-note-current">
          <span className="text-ink-45">Basis note: </span>&ldquo;{current}&rdquo;
          {note.current && <span className="text-ink-45"> · corrected by {note.current.corrected_by} on {note.current.corrected_on}: {note.current.reason}</span>}
        </p>
      )}
      {note.current && note.recorded_note !== null && (
        <p className="m-0 text-[11.5px] text-ink-45" data-testid="basis-note-recorded">
          Recorded note ({note.recorded_on}{note.recorded_by ? `, ${note.recorded_by}` : ''}): &ldquo;{note.recorded_note}&rdquo; <span className="font-mono">{shortId(note.evidence_id)}</span>
        </p>
      )}
      {!open && (
        <button type="button" className={'mt-1 ' + BUTTON + FOCUS_RING} onClick={() => setOpen(true)} data-testid="basis-note-correct-open">
          Correct the basis note…
        </button>
      )}
      {open && (
        <div className="mt-2 border-l-2 border-rule pl-3" data-testid="basis-note-correct">
          <GovernedForm<{ correction_id: string }>
            path={`/api/business-metrics/${metricId}/basis-note-corrections`}
            provenanceLabel="What this records"
            provenance={<p className="m-0 text-[12.5px] text-ink">A correction of {metricName}&apos;s basis note: the note as it stands is replaced by yours, with your reason. The note as recorded stays on its evidence row, unchanged, and is shown beside the correction.</p>}
            fields={<div className="grid grid-cols-1 gap-3">
              {!linked && (
                <label className="block">
                  <span className={LABEL}>The evidence row holding the note</span>
                  <select className={INPUT} value={row} onChange={(e) => setRow(e.target.value)} data-testid="basis-note-row">
                    <option value="">— choose —</option>
                    {note.candidates.map((c) => <option key={c.id} value={c.id}>{shortId(c.id)} · {c.recorded_on} · &ldquo;{c.summary}&rdquo;</option>)}
                  </select>
                </label>
              )}
              <label className="block">
                <span className={LABEL}>The corrected note</span>
                <textarea rows={3} className={INPUT} value={text} onChange={(e) => setText(e.target.value)} data-testid="basis-note-text" />
              </label>
              <label className="block">
                <span className={LABEL}>Why it is corrected</span>
                <textarea rows={2} className={INPUT} value={reason} onChange={(e) => setReason(e.target.value)} data-testid="basis-note-reason" />
              </label>
            </div>}
            canSubmit={unmet.length === 0}
            unmet={unmet}
            disabledReason={notSteward}
            buildBody={() => ({ note: text, reason, ...(linked ? {} : { note_evidence_id: row }) })}
            confirm={<span data-testid="confirm-text">Correct {metricName}&apos;s basis note{chosen ? ` (evidence ${shortId(chosen)})` : ''} to &ldquo;{text.trim()}&rdquo;, because: &ldquo;{reason.trim()}&rdquo;. The recorded note stays as it is.</span>}
            submitLabel="Record the correction"
            onSuccess={() => { setOpen(false); setText(''); setReason(''); onDone(); }}
            renderSuccess={() => <>Corrected.</>}
          />
          <button type="button" onClick={() => setOpen(false)} className={'mt-2 text-[11px] text-ink-45 hover:text-ink ' + FOCUS_RING}>Cancel</button>
        </div>
      )}
    </div>
  );
}
