import { useState } from 'react';
import type { ModeCeiling, WeekMode, WeekPlanPayload } from '../types';
import {
  ceilingLine,
  lockLabel,
  MODE_LABEL,
  MODE_ORDER,
  modeTitle,
  summaryRows,
} from '../lib/week-plan';

/**
 * The week plan bar (docs/unified-envelope.md): the quick change for a
 * whole week, above the grid.
 *
 *  - Mode switch: light / perfect / normal / ambitious, one click,
 *    same path as `set_week_mode`. Flexible envelopes scale at once;
 *    a committed ceiling is never scaled silently. When the mode would
 *    touch one, `pending` holds the list and the bar shows an explicit
 *    confirm step: tick the ceilings to scale, or leave them standing.
 *  - Lock: snapshots the week's intent (`lock_week_intent`).
 *  - Kept-week line: "set out to do X, did Y", plain text, with the
 *    per-envelope lines one click away. No badges, no points.
 *
 * A finished week is a record: the lock button is gone, and a click on
 * the switch is refused by the server, whose reason shows in a toast
 * (the bar never decides on its own clock whether a week is over).
 */
export function WeekPlanBar({
  plan,
  pending,
  busy,
  onMode,
  onConfirmCeilings,
  onDismissPending,
  onLock,
}: {
  plan: WeekPlanPayload;
  /** Ceilings the last mode change asks about, or null. */
  pending: { mode: WeekMode; ceilings: ModeCeiling[] } | null;
  busy: boolean;
  onMode: (mode: WeekMode) => void;
  onConfirmCeilings: (mode: WeekMode, ids: string[]) => void;
  onDismissPending: () => void;
  onLock: () => void;
}) {
  const [open, setOpen] = useState(false);
  const [picked, setPicked] = useState<Record<string, boolean>>({});
  const rows = summaryRows(plan.summary.envelopes);
  const pickedIds = pending
    ? pending.ceilings.filter((c) => picked[c.envelope_id]).map((c) => c.envelope_id)
    : [];

  return (
    <section className={`plan-bar${plan.finished ? ' plan-finished' : ''}`} aria-label="Week plan">
      <div className="plan-row">
        <span className="plan-label">Week mode</span>
        <div className="seg" role="group" aria-label="Week mode">
          {MODE_ORDER.map((m) => (
            <button
              key={m}
              className={`nav-btn${plan.mode === m ? ' active' : ''}`}
              aria-pressed={plan.mode === m}
              disabled={busy}
              title={plan.finished ? 'This week is over; its plan is a record' : modeTitle(m, plan.factors)}
              onClick={() => onMode(m)}
            >
              {MODE_LABEL[m]}
            </button>
          ))}
        </div>
        <span className="plan-lock" data-locked={plan.locked_at ? 'yes' : 'no'}>
          {lockLabel(plan)}
        </span>
        {!plan.locked_at && !plan.finished && (
          <button
            className="nav-btn"
            disabled={busy}
            onClick={onLock}
            title="Record this plan as what you set out to do this week"
          >
            Lock the week
          </button>
        )}
        <span className="plan-kept" role="status">
          {plan.summary.line}
        </span>
        {rows.length > 0 && (
          <button
            className="nav-btn plan-toggle"
            aria-expanded={open}
            onClick={() => setOpen(!open)}
          >
            {open ? 'Hide detail' : 'Detail'}
          </button>
        )}
      </div>

      {pending && (
        <div className="plan-confirm" role="group" aria-label="Confirm committed envelopes">
          <p className="plan-confirm-head">
            {MODE_LABEL[pending.mode]} would also change these committed hours. They are still at
            their standing target. Tick the ones to scale.
          </p>
          {pending.ceilings.map((c) => (
            <label className="plan-confirm-row" key={c.envelope_id}>
              <input
                type="checkbox"
                checked={Boolean(picked[c.envelope_id])}
                onChange={(e) => setPicked({ ...picked, [c.envelope_id]: e.target.checked })}
              />
              <span>{ceilingLine(c)}</span>
            </label>
          ))}
          <div className="plan-confirm-actions">
            <button
              className="nav-btn active"
              disabled={busy || pickedIds.length === 0}
              onClick={() => {
                onConfirmCeilings(pending.mode, pickedIds);
                setPicked({});
              }}
            >
              Scale selected
            </button>
            <button
              className="nav-btn"
              disabled={busy}
              onClick={() => {
                onDismissPending();
                setPicked({});
              }}
            >
              Leave them standing
            </button>
          </div>
        </div>
      )}

      {open && rows.length > 0 && (
        // Mid-week, "short" is where things stand, not a verdict: the
        // lines only take the warning color once the week is over.
        <ul className={`plan-detail${plan.finished ? ' plan-final' : ''}`}>
          {rows.map((e) => (
            <li key={`${e.envelope_type}:${e.envelope_id}`} className={`plan-line plan-st-${e.status}`}>
              <span className="plan-line-title">{e.title}</span> {e.line}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
