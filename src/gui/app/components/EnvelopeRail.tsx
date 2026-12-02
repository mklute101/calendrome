import type { BudgetEnvelope, ProjectMeta, SupplyPayload } from '../types';
import { colorOf } from '../lib/colors';
import { fmtHours } from '../lib/dates';
import { budgetCardModel } from '../lib/budget-card';
import { groupEnvelopes, rowState, STATE_LABEL } from '../lib/envelope-state';

/**
 * The envelope rail (visual direction C): the week's budget state as
 * the primary surface beside the grid. To-Be-Assigned on top, then
 * every envelope under the active category view grouped category ->
 * project, with goals and habits nested under their project. Bars and
 * fractions are colored by state (on track / underfunded / overspent /
 * snoozed), never by project — the project is the dot. Assign and pull
 * live in `#/budget`, one click away; the rail itself carries the
 * one-week snooze (an envelope or activity asks 0 this week and is not
 * counted as missed) and, in the timeline view, a project or goal row
 * drags onto the grid as a task-less block.
 *
 * Collapses to a narrow strip (localStorage pref) so a small window
 * keeps seven usable day columns.
 */
export function EnvelopeRail({
  envelopes,
  supply,
  meta,
  collapsed,
  onToggle,
  budgetHref,
  onSnooze,
  onUnsnooze,
  onBlockDragStart,
  readOnly = false,
}: {
  /** Already filtered to the active category view. */
  envelopes: BudgetEnvelope[];
  supply: SupplyPayload | null;
  meta: ProjectMeta;
  collapsed: boolean;
  onToggle: () => void;
  budgetHref: string;
  onSnooze?: (row: BudgetEnvelope) => void;
  onUnsnooze?: (row: BudgetEnvelope) => void;
  /** Timeline view only: drag a project or goal row to place a block. */
  onBlockDragStart?: (e: React.PointerEvent, row: BudgetEnvelope) => void;
  /** A finished week: no snooze controls. */
  readOnly?: boolean;
}) {
  const tba = supply?.to_be_assigned_minutes ?? null;
  const over = tba !== null && tba < 0;
  if (collapsed) {
    return (
      <aside className="rail rail-collapsed">
        <button className="rail-strip" onClick={onToggle} title="Expand the envelope rail">
          <span className={over ? 'st-overspent' : ''}>
            {tba === null
              ? 'Envelopes'
              : over
                ? `Overcommitted ${fmtHours(-tba)}`
                : `To assign ${fmtHours(tba)}`}
          </span>
        </button>
      </aside>
    );
  }
  const groups = groupEnvelopes(envelopes, meta);
  return (
    <aside className="rail">
      <div className="rail-head">
        <span className="rail-title">Envelopes</span>
        <a className="rail-link" href={budgetHref} title="Assign and pull hours">
          Budget
        </a>
        <button className="rail-toggle" onClick={onToggle} aria-label="Collapse the envelope rail" title="Collapse">
          ‹
        </button>
      </div>
      {supply && (
        <div
          className={`rail-supply${over ? ' overcommitted' : ''}`}
          title="Supply = category windows − meetings − blocks + opens. Negative To Be Assigned = you promised more hours than the week holds."
        >
          <div className="sup-row">
            <span>Supply</span>
            <span className="num">{fmtHours(supply.total_supply_minutes)}</span>
          </div>
          <div className="sup-row">
            <span>Assigned</span>
            <span className="num">{fmtHours(supply.assigned_minutes)}</span>
          </div>
          <div className="sup-row big">
            <span>{over ? 'Overcommitted' : 'To assign'}</span>
            <span className="num">{fmtHours(Math.abs(supply.to_be_assigned_minutes))}</span>
          </div>
        </div>
      )}
      <div className="rail-body">
        {groups.length === 0 && (
          <div className="empty">No envelopes in this view.</div>
        )}
        {groups.map((g) => (
          <section className="rail-group" key={g.category}>
            <h3 className="rail-group-head">{g.category}</h3>
            {g.rows.map((row) => (
              <RailRow
                key={`${row.envelope_type}:${row.envelope_id}`}
                row={row}
                color={colorOf(meta, row.project_id)}
                onSnooze={readOnly ? undefined : onSnooze}
                onUnsnooze={readOnly ? undefined : onUnsnooze}
                onBlockDragStart={row.envelope_type === 'habit' ? undefined : onBlockDragStart}
              />
            ))}
          </section>
        ))}
      </div>
    </aside>
  );
}

function RailRow({
  row,
  color,
  onSnooze,
  onUnsnooze,
  onBlockDragStart,
}: {
  row: BudgetEnvelope;
  color: string;
  onSnooze?: (row: BudgetEnvelope) => void;
  onUnsnooze?: (row: BudgetEnvelope) => void;
  onBlockDragStart?: (e: React.PointerEvent, row: BudgetEnvelope) => void;
}) {
  const state = rowState(row);
  const snoozed = row.funding === 'snoozed';
  // Whole-row drag, same contract as the panel rows (#138): buttons
  // and links inside the row keep their clicks.
  const startRowDrag = (e: React.PointerEvent) => {
    if (!onBlockDragStart) return;
    if ((e.target as HTMLElement).closest('button, a, input')) return;
    onBlockDragStart(e, row);
  };
  const activity = row.activity.confirmed_minutes + row.activity.scheduled_minutes;
  const sub = row.envelope_type !== 'project';
  // Caps overflow (red past the assignment line); floors never do — a
  // goal or habit past its week's ask is simply full (#119), so the
  // track stretches to the activity instead of painting an overage.
  const m = budgetCardModel({
    project_id: row.project_id,
    assigned_minutes:
      sub && row.assigned !== null ? Math.max(row.assigned, activity) : row.assigned,
    confirmed_minutes: row.activity.confirmed_minutes,
    scheduled_minutes: row.activity.scheduled_minutes,
    snoozed: row.funding === 'snoozed',
  });
  const fraction =
    row.funding === 'snoozed'
      ? 'snoozed'
      : row.assigned === null
        ? `${fmtHours(activity)} · no cap`
        : `${fmtHours(activity)}/${fmtHours(row.assigned)}`;
  // Floors (goal/habit) explain themselves only when something is
  // owed; caps only when blown. "On track" is silence.
  const note = snoozed
    ? 'asks 0 this week'
    : row.funding === 'overspent'
      ? `over by ${fmtHours(activity - (row.assigned ?? 0))}`
      : row.funding === 'underfunded'
        ? `${fmtHours(row.needed_minutes)} more needed`
        : null;
  return (
    <div
      className={`rail-row st-${state}${sub ? ' rail-sub' : ''} rail-${row.envelope_type}${snoozed ? ' rail-snoozed' : ''}${onBlockDragStart ? ' rail-draggable' : ''}`}
      style={{ '--c': color } as React.CSSProperties}
      title={`${row.title}: ${row.status_line} (${STATE_LABEL[state]})`}
      data-envelope={`${row.envelope_type}:${row.envelope_id}`}
      onPointerDown={startRowDrag}
    >
      <div className="rail-row-main">
        {sub ? (
          <span className={`rail-kind rail-kind-${row.envelope_type}`} aria-hidden="true" />
        ) : (
          <span className="pdot" aria-hidden="true" />
        )}
        <span className="rail-name">{row.title}</span>
        {row.week_score ? (
          <span className="habit-meter" title={`${row.week_score.done} of ${row.week_score.target} this week`}>
            <span className="habit-dots" aria-hidden="true">
              {'●'.repeat(Math.min(row.week_score.done, 10))}
              {'○'.repeat(Math.max(0, Math.min(row.week_score.target, 10) - Math.min(row.week_score.done, 10)))}
            </span>
            <span className="num">
              {row.week_score.done}/{row.week_score.target}
            </span>
          </span>
        ) : snoozed && onUnsnooze ? null : (
          // A snoozed row with its Unsnooze button drops the fraction:
          // the note below already says "asks 0 this week", and the
          // name needs the room.
          <span className="num rail-frac">{fraction}</span>
        )}
        {snoozed
          ? onUnsnooze && (
              <button
                className="rail-action"
                onClick={() => onUnsnooze(row)}
                title="Bring it back for this week"
                aria-label={`Unsnooze ${row.title}`}
              >
                Unsnooze
              </button>
            )
          : onSnooze && (
              <button
                className="rail-action"
                onClick={() => onSnooze(row)}
                title="Skip this one for this week only: it asks 0 and is not counted as missed"
                aria-label={`Snooze ${row.title} this week`}
              >
                Snooze
              </button>
            )}
      </div>
      {!row.week_score && (
        <div className="rail-bar">
          <span className="rail-seg spent" style={{ width: `${m.widths.confirmedIn}%` }} />
          <span className="rail-seg spent over" style={{ width: `${m.widths.confirmedOver}%` }} />
          <span className="rail-seg sched" style={{ width: `${m.widths.schedIn}%` }} />
          <span className="rail-seg sched over" style={{ width: `${m.widths.schedOver}%` }} />
          {m.markAt !== null && <span className="rail-mark" style={{ left: `${m.markAt}%` }} />}
        </div>
      )}
      {note && <div className="rail-note">{note}</div>}
    </div>
  );
}
