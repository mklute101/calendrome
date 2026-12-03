import type { Goal, ProjectMeta } from '../types';
import type { DayBucket } from '../lib/weekdays';
import { goalChip, isOverdueEvent, isOverduePlacement, placementLabel } from '../lib/weekdays';
import { colorOf, UNASSIGNED_COLOR } from '../lib/colors';
import { blockState, type EnvState, type StateLookup } from '../lib/envelope-state';
import { DAYS, fmtDate, fmtHours, fmtTime, localISODate } from '../lib/dates';
import { useNow } from '../hooks/useNow';

const cssBlock = (c: string, state: EnvState) =>
  ({ '--c': c, '--s': `var(--st-${state})` }) as React.CSSProperties;

/** Compact view: 7 columns of stacked lists — meetings, habits, placements, deadlines, logs. */
export function CompactGrid({
  days,
  meta,
  goalsById,
  states,
}: {
  days: DayBucket[];
  meta: ProjectMeta;
  goalsById: Record<number, Goal>;
  states: StateLookup;
}) {
  // Rolls over at local midnight without a reload (#199).
  const todayStr = localISODate(useNow());
  const dot = (color: string) => (
    <span className="pdot" style={{ '--c': color } as React.CSSProperties} />
  );
  return (
    <div className="week-grid">
      {days.map((d, i) => {
        const empty =
          !d.meetings.length &&
          !d.habits.length &&
          !d.placed.length &&
          !d.deadlines.length &&
          !d.logs.length;
        return (
          <div className={`day-col${d.date === todayStr ? ' today' : ''}`} key={d.date}>
            <div className="day-header">
              <span className="name">
                {DAYS[i]} {fmtDate(d.date)}
              </span>
              <span className="hours">{fmtHours(d.totalMin)}</span>
            </div>
            <div className="day-body">
              {d.meetings.map((ce) => {
                const c = ce.project_id ? colorOf(meta, ce.project_id) : UNASSIGNED_COLOR;
                return (
                  <div
                    key={`m-${ce.id}`}
                    className={`block meeting${isOverdueEvent(ce) ? ' overdue-review' : ''}`}
                    style={cssBlock(c, 'neutral')}
                  >
                    <div className="title">{ce.summary}</div>
                    <div className="meta">
                      {ce.project_id && dot(c)}
                      <span className="meta-text">
                        {fmtTime(ce.start)} – {fmtTime(ce.end)}
                      </span>
                    </div>
                  </div>
                );
              })}
              {d.habits.map((hi) => {
                const c = colorOf(meta, hi.project_id);
                const complete = hi.status === 'COMPLETE';
                return (
                  <div
                    key={`h-${hi.id}`}
                    className={`block habit${complete ? ' complete' : ''}`}
                    style={cssBlock(c, blockState(states, { kind: 'habit', habit_id: hi.habit_id, complete }))}
                  >
                    <div className="title">
                      {complete ? '✓ ' : ''}
                      {hi.habit_title}
                    </div>
                    <div className="meta">
                      {dot(c)}
                      <span className="meta-text">{fmtHours(hi.habit_duration)} · habit</span>
                    </div>
                  </div>
                );
              })}
              {d.placed.map((p) => {
                const goal = p.goal_id != null ? goalsById[p.goal_id] : undefined;
                const c = colorOf(meta, p.project_id);
                const state = blockState(states, { kind: 'placement', project_id: p.project_id, goal_id: p.goal_id });
                return (
                  <div
                    key={`p-${p.time_entry_id}`}
                    className={`block${p.goal_id != null ? ' goal' : ''}${isOverduePlacement(p) ? ' overdue-review' : ''}`}
                    style={cssBlock(c, state)}
                  >
                    <div className="title">{placementLabel(p)}</div>
                    <div className="meta">
                      {dot(c)}
                      <span className="meta-text">
                        {fmtHours(p.duration_minutes)}
                        {p.priority ? ` · ${p.priority}` : ''} · {p.project_id}
                      </span>
                      {goal && (
                        <span className="goal-chip" title="Bucket progress: confirmed / target">
                          {goalChip(goal.progress)}
                        </span>
                      )}
                    </div>
                  </div>
                );
              })}
              {d.deadlines.map((t) => {
                const c = colorOf(meta, t.project_id);
                return (
                  <div
                    key={`d-${t.id}`}
                    className="block deadline"
                    style={cssBlock(c, states.state('project', t.project_id))}
                  >
                    <div className="title">{t.title}</div>
                    <div className="meta">
                      {dot(c)}
                      <span className="meta-text">due · {t.project_id}</span>
                    </div>
                  </div>
                );
              })}
              {d.logs.map((tl) => {
                const c = colorOf(meta, tl.project_id);
                return (
                  <div key={`l-${tl.id}`} className="block logged" style={cssBlock(c, 'done')}>
                    <div className="title">{tl.task_title ?? tl.goal_title ?? tl.notes ?? '(untitled)'}</div>
                    <div className="meta">
                      {dot(c)}
                      <span className="meta-text">
                        {fmtHours(tl.duration_minutes)} logged at {fmtTime(tl.started_at)}
                      </span>
                    </div>
                  </div>
                );
              })}
              {empty && <div className="empty">No items</div>}
            </div>
          </div>
        );
      })}
    </div>
  );
}
