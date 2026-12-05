import type { Goal, HabitInstance, Placement, ProjectMeta } from '../types';
import type { DayBucket } from '../lib/weekdays';
import {
  goalChip,
  isOverdueEvent,
  isOverdueHabit,
  isOverduePlacement,
  placementLabel,
} from '../lib/weekdays';
import { colorOf, UNASSIGNED_COLOR } from '../lib/colors';
import { blockContent } from '../lib/block-content';
import { blockState, type EnvState, type StateLookup } from '../lib/envelope-state';
import { DAYS, fmtDate, fmtHours, fmtTime, localISODate } from '../lib/dates';
import {
  HOUR_COUNT,
  HOUR_END,
  HOUR_PX,
  HOUR_START,
  TIMELINE_HEIGHT,
  durationToPx,
  offsetToMinutes,
  timeToOffset,
} from '../lib/geometry';
import type { DragGhost, DragSource } from '../hooks/useTimelineDrag';
import { fedStates, fedTag, laneLabel, layoutLane, LANE_STATE } from '../lib/agent-lane';
import type { AgentLaneState } from '../types';
import { useNow } from '../hooks/useNow';

/** Block geometry + the two color channels: project dot (`--c`) and state stripe (`--s`). */
const cssBlock = (c: string, state: EnvState, top: number, height: number) =>
  ({
    '--c': c,
    '--s': `var(--st-${state})`,
    top: `${top}px`,
    height: `${height}px`,
  }) as React.CSSProperties;

function hourLabel(h: number): string {
  return h === 0 ? '12a' : h < 12 ? `${h}a` : h === 12 ? '12p' : `${h - 12}p`;
}

/**
 * Height-budgeted block body (#159): title on one or two lines, a
 * non-wrapping meta line when it fits, adornments only with room.
 * The project dot sits in the meta line — identity is a dot, state is
 * the stripe (visual direction C).
 */
function BlockBody({
  height,
  title,
  meta,
  projectColor,
  chip,
  prefix,
}: {
  height: number;
  title: string;
  meta: string;
  projectColor?: string;
  chip?: string | null;
  prefix?: string;
}) {
  const c = blockContent(Math.max(height, 20), title);
  return (
    <>
      <div className={`title${c.titleLines === 2 ? ' clamp2' : ''}`}>
        {prefix}
        {title}
      </div>
      {c.meta && (
        <div className="meta">
          {projectColor && (
            <span className="pdot" style={{ '--c': projectColor } as React.CSSProperties} />
          )}
          <span className="meta-text">{meta}</span>
        </div>
      )}
      {c.chip && chip && (
        <span className="goal-chip" title="Bucket progress: confirmed / target">
          {chip}
        </span>
      )}
    </>
  );
}

/**
 * Timeline view: absolute-positioned blocks on a 7-day × hourly grid.
 * Placement blocks are interactive (#24): drag the body to move, the
 * bottom edge to resize, hover for confirm/skip. PLANNED habit
 * instances are interactive too (#118): drag to slide anywhere in the
 * week (#129), hover for done/skip — but no resize handle, a habit's
 * chunk size is its instance duration. Logs and gcal events render
 * without handles — the server guards are the backstop, the missing
 * affordance is the UX.
 */
export function WeekTimeline({
  days,
  meta,
  goalsById,
  states,
  ghost,
  gridRef,
  dragging,
  onStartDrag,
  onConfirm,
  onSkip,
  onCompleteHabit,
  onSkipHabit,
  onEmptyClick,
  slotHighlight,
}: {
  days: DayBucket[];
  meta: ProjectMeta;
  goalsById: Record<number, Goal>;
  /** Envelope state lookup for the stripe color channel. */
  states: StateLookup;
  ghost: DragGhost | null;
  gridRef: React.MutableRefObject<HTMLDivElement | null>;
  dragging: boolean;
  onStartDrag: (e: React.PointerEvent, source: DragSource) => void;
  onConfirm: (p: Placement) => void;
  onSkip: (p: Placement) => void;
  onCompleteHabit: (hi: HabitInstance) => void;
  onSkipHabit: (hi: HabitInstance) => void;
  /** Click on empty timeline space → open the placement picker (#138). */
  onEmptyClick?: (
    dayIndex: number,
    startMinutes: number,
    at: { x: number; y: number },
  ) => void;
  /** The picker's target slot (#177), previewed at the highlighted row's duration. */
  slotHighlight?: { dayIndex: number; startMinutes: number; durationMinutes: number } | null;
}) {
  // Clock state, not a render-time `new Date()` (#199): the now-line
  // and the today column move on their own minute tick and on window
  // wake, independent of the version-gated data poll.
  const now = useNow();
  const todayStr = localISODate(now);
  const deadlines = days.flatMap((d) => d.deadlines);
  const nowHours = now.getHours() + now.getMinutes() / 60;
  const inRange = (top: number) => top >= 0 && top < TIMELINE_HEIGHT;
  // Agent lane (docs/ai-track.md): shown only when the week has agent
  // work, so a human-only week keeps its full column width.
  const agentItems = days.flatMap((d) => d.agent);
  const showLane = agentItems.length > 0;
  const fed = fedStates(agentItems);
  const fedClass = (state: AgentLaneState | undefined) =>
    state === undefined ? '' : ` fed fed-${fedTag(state).tone}`;

  return (
    <>
      <div className="floating-tasks">
        {deadlines.map((t) => (
          <div
            key={`fd-${t.id}`}
            className="block deadline"
            style={{ '--c': colorOf(meta, t.project_id), '--s': `var(--st-${states.state('project', t.project_id)})` } as React.CSSProperties}
          >
            <div className="title">{t.title}</div>
            <div className="meta">
              <span className="pdot" />
              <span className="meta-text">due {fmtDate(t.due!.slice(0, 10))} · {t.project_id}</span>
            </div>
          </div>
        ))}
      </div>
      <div className={`timeline-container${showLane ? ' has-agent-lane' : ''}`} ref={gridRef}>
        <div className="timeline-hours">
          {Array.from({ length: HOUR_COUNT }, (_, i) => (
            <div className="timeline-hour-label" key={i}>
              {hourLabel(HOUR_START + i)}
            </div>
          ))}
        </div>
        {days.map((d, i) => {
          const isToday = d.date === todayStr;
          const showGhost = ghost && ghost.valid && ghost.dayIndex === i;
          return (
            <div className={`timeline-day${isToday ? ' today' : ''}`} key={d.date}>
              <div className="timeline-day-header">
                <span>
                  {DAYS[i]} {fmtDate(d.date)}
                </span>
                <span className="hours" title={showLane ? 'Your hours' : undefined}>
                  {fmtHours(d.totalMin)}
                </span>
                {showLane && (
                  <span
                    className="agent-hours"
                    title={`Agent time ${fmtHours(d.agentMin)}: never counted as your hours`}
                  >
                    {d.agentMin > 0 ? fmtHours(d.agentMin) : ''}
                  </span>
                )}
              </div>
              <div
                className="timeline-body"
                style={{ height: TIMELINE_HEIGHT }}
                onClick={
                  onEmptyClick
                    ? (e) => {
                        // Blocks handle their own clicks/drags; only
                        // genuinely empty space opens the picker.
                        if ((e.target as HTMLElement).closest('.timeline-block, .agent-lane')) return;
                        const y =
                          e.clientY - e.currentTarget.getBoundingClientRect().top;
                        onEmptyClick(i, offsetToMinutes(y), {
                          x: e.clientX,
                          y: e.clientY,
                        });
                      }
                    : undefined
                }
              >
                {Array.from({ length: HOUR_COUNT }, (_, h) => (
                  <div
                    className="timeline-hour-line"
                    key={h}
                    style={{ top: h * HOUR_PX }}
                  />
                ))}
                {d.habits.map((hi) => {
                  // Position from start_at (the linked entry — display
                  // truth), not the immutable scheduled_start (#118).
                  const top = timeToOffset(hi.start_at);
                  if (!inRange(top)) return null;
                  const height = durationToPx(hi.habit_duration || 30);
                  const color = colorOf(meta, hi.project_id);
                  const planned = hi.status === 'PLANNED';
                  const complete = hi.status === 'COMPLETE';
                  const state = blockState(states, { kind: 'habit', habit_id: hi.habit_id, complete });
                  const beingDragged =
                    dragging &&
                    ghost &&
                    ghost.kind === 'move-habit' &&
                    ghost.label === hi.habit_title;
                  return (
                    <div
                      key={`h-${hi.id}`}
                      className={`timeline-block habit${complete ? ' complete' : ''}${isOverdueHabit(hi) ? ' overdue-review' : ''}${beingDragged ? ' drag-origin' : ''}`}
                      style={cssBlock(color, state, top, height)}
                      onPointerDown={
                        planned
                          ? (e) =>
                              onStartDrag(e, { kind: 'move-habit', habit: hi, color })
                          : undefined
                      }
                    >
                      <BlockBody
                        height={height}
                        title={hi.habit_title}
                        meta={`${fmtHours(hi.habit_duration)} · habit`}
                        projectColor={color}
                        prefix={complete ? '✓ ' : undefined}
                      />
                      {/* Done/skip for PLANNED only; no resize handle — a
                          habit's chunk size is its instance duration. */}
                      {planned && (
                        <div
                          className="block-actions"
                          onPointerDown={(e) => e.stopPropagation()}
                        >
                          <button
                            className="block-action"
                            title="Done — this habit happened"
                            onClick={() => onCompleteHabit(hi)}
                          >
                            ✓
                          </button>
                          <button
                            className="block-action"
                            title="Skip — this one didn't happen"
                            onClick={() => onSkipHabit(hi)}
                          >
                            ✕
                          </button>
                        </div>
                      )}
                    </div>
                  );
                })}
                {d.meetings.map((ce) => {
                  const top = timeToOffset(ce.start);
                  if (!inRange(top)) return null;
                  const height = durationToPx(ce.duration_minutes);
                  const c = ce.project_id ? colorOf(meta, ce.project_id) : UNASSIGNED_COLOR;
                  const fedBy = ce.time_entry_id != null ? fed.get(ce.time_entry_id) : undefined;
                  return (
                    <div
                      key={`m-${ce.id}`}
                      className={`timeline-block meeting${isOverdueEvent(ce) ? ' overdue-review' : ''}${fedClass(fedBy)}`}
                      style={cssBlock(c, 'neutral', top, height)}
                      data-time-entry-id={ce.time_entry_id}
                    >
                      <BlockBody
                        height={height}
                        title={ce.summary}
                        meta={fedBy ? fedTag(fedBy).text : `${fmtTime(ce.start)} – ${fmtTime(ce.end)}`}
                        projectColor={ce.project_id ? c : undefined}
                      />
                    </div>
                  );
                })}
                {d.placed.map((p) => {
                  const top = timeToOffset(p.start_at);
                  if (!inRange(top)) return null;
                  const height = durationToPx(p.duration_minutes);
                  const color = colorOf(meta, p.project_id);
                  const goal = p.goal_id != null ? goalsById[p.goal_id] : undefined;
                  const state = blockState(states, {
                    kind: 'placement',
                    project_id: p.project_id,
                    goal_id: p.goal_id,
                  });
                  const beingDragged =
                    dragging &&
                    ghost &&
                    (ghost.kind === 'move' || ghost.kind === 'resize') &&
                    isDraggedPlacement(ghost, p);
                  const fedBy = fed.get(p.time_entry_id);
                  return (
                    <div
                      key={`p-${p.time_entry_id}`}
                      className={`timeline-block placement${p.goal_id != null ? ' goal' : ''}${isOverduePlacement(p) ? ' overdue-review' : ''}${beingDragged ? ' drag-origin' : ''}${fedClass(fedBy)}`}
                      style={cssBlock(color, state, top, height)}
                      data-time-entry-id={p.time_entry_id}
                      onPointerDown={(e) =>
                        onStartDrag(e, { kind: 'move', placement: p, color })
                      }
                    >
                      <BlockBody
                        height={height}
                        title={placementLabel(p)}
                        meta={fedBy ? fedTag(fedBy).text : `${fmtHours(p.duration_minutes)} · ${p.project_id ?? ''}`}
                        projectColor={color}
                        chip={goal ? goalChip(goal.progress) : null}
                      />
                      <div
                        className="block-actions"
                        onPointerDown={(e) => e.stopPropagation()}
                      >
                        <button
                          className="block-action"
                          title="Confirm — this happened"
                          onClick={() => onConfirm(p)}
                        >
                          ✓
                        </button>
                        <button
                          className="block-action"
                          title="Skip — this didn't happen"
                          onClick={() => onSkip(p)}
                        >
                          ✕
                        </button>
                      </div>
                      <div
                        className="resize-handle"
                        title="Drag to resize"
                        onPointerDown={(e) => {
                          e.stopPropagation();
                          onStartDrag(e, { kind: 'resize', placement: p, color });
                        }}
                      />
                    </div>
                  );
                })}
                {d.logs.map((log) => {
                  const top = timeToOffset(log.started_at);
                  if (!inRange(top)) return null;
                  const height = durationToPx(log.duration_minutes);
                  const color = colorOf(meta, log.project_id);
                  return (
                    <div
                      key={`l-${log.id}`}
                      className="timeline-block logged"
                      style={cssBlock(color, 'done', top, height)}
                    >
                      <BlockBody
                        height={height}
                        title={log.task_title ?? log.goal_title ?? log.notes ?? '(untitled)'}
                        meta={`${fmtHours(log.duration_minutes)} logged`}
                        projectColor={color}
                      />
                    </div>
                  );
                })}
                {slotHighlight && slotHighlight.dayIndex === i && (
                  <div
                    className="slot-highlight"
                    aria-hidden="true"
                    style={{
                      top: (slotHighlight.startMinutes - HOUR_START * 60) * (HOUR_PX / 60),
                      height: durationToPx(slotHighlight.durationMinutes),
                    }}
                  />
                )}
                {showGhost && (
                  <div
                    className="timeline-block drag-ghost"
                    style={cssBlock(
                      ghost.color,
                      'on_track',
                      (ghost.startMinutes - HOUR_START * 60) * (HOUR_PX / 60),
                      durationToPx(ghost.durationMinutes),
                    )}
                  >
                    <div className="title">{ghost.label}</div>
                    <div className="meta">
                      <span className="meta-text">
                        {fmtGhostTime(ghost.startMinutes)} · {ghost.durationMinutes}m
                      </span>
                    </div>
                  </div>
                )}
                {showLane && (
                  <div className="agent-lane" aria-label={`Agent lane, ${DAYS[i]}`}>
                    {layoutLane(d.agent).map(({ item, top, height, chip }) => {
                      const label = laneLabel(item, fmtTime);
                      return (
                        <div
                          key={item.key}
                          className={`agent-run ${item.state}${chip ? ' chip' : ''}`}
                          style={{ top, height } as React.CSSProperties}
                          title={label}
                          aria-label={label}
                          role="img"
                          data-state={item.state}
                          data-feeds={item.feeds_time_entry_id ?? undefined}
                        >
                          <span className="g">{LANE_STATE[item.state].glyph}</span>
                          {item.feeds_time_entry_id !== null && !chip && height >= 40 && (
                            <span className="feeds" aria-hidden="true">
                              →
                            </span>
                          )}
                        </div>
                      );
                    })}
                  </div>
                )}
                {isToday && nowHours >= HOUR_START && nowHours < HOUR_END && (
                  <div className="now-line" style={{ top: (nowHours - HOUR_START) * HOUR_PX }} />
                )}
              </div>
            </div>
          );
        })}
      </div>
    </>
  );
}

function isDraggedPlacement(ghost: DragGhost, p: Placement): boolean {
  // The ghost doesn't carry the placement id; label match is enough
  // for the dim-the-origin affordance (worst case two same-titled
  // blocks both dim during the drag).
  return ghost.label === placementLabel(p);
}

function fmtGhostTime(minutes: number): string {
  const h24 = Math.floor(minutes / 60);
  const m = minutes % 60;
  const h12 = h24 % 12 === 0 ? 12 : h24 % 12;
  const ampm = h24 < 12 ? 'a' : 'p';
  return `${h12}:${String(m).padStart(2, '0')}${ampm}`;
}
