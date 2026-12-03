import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import * as api from '../api';
import type {
  AskAtRisk,
  BudgetEnvelope,
  DueUnplaced,
  GoalInsight,
  GoalPace,
  HabitInsight,
  InsightsPayload,
  LookaheadDay,
  LookaheadEntry,
  ProjectMeta,
  TrendPoint,
  WeekTotals,
} from '../types';
import { buildProjectMeta, colorOf } from '../lib/colors';
import { addDays, DAYS, fmtDate, fmtHours, fmtTime, getMonday } from '../lib/dates';
import { routeWeek, setRouteWeek, weekHref } from '../lib/route';
import { filterEnvelopes, rowState, STATE_LABEL } from '../lib/envelope-state';
import { usePolling } from '../hooks/usePolling';
import { TopBar } from './TopBar';
import './insights.css';

/** Weeks of history in the trend (the API allows up to 26). */
const TREND_WEEKS = 6;

/**
 * Insights (`#/insights`) — read-only. Two questions, in order: how is
 * the week working against projects, goals and habits; and what does
 * the rest of the week look like. Every number is the `/api/insights`
 * payload, which the `get_week_insights` MCP tool shares, so a Claude
 * session and this page cannot disagree. Color is state color only
 * (direction C); every mark has a text label beside it, and every
 * chart has a table reading underneath.
 *
 * The Work/All toggle filters client-side like the other views: rows
 * by their project's category, and the look-ahead's open capacity by
 * the category's own supply slice, so the work view never counts
 * evening hours as room for work.
 */
export function InsightsView({
  categoryView,
  setCategoryView,
}: {
  categoryView: string;
  setCategoryView: (v: string) => void;
}) {
  const [weekStart, setWeekStart] = useState(() => routeWeek() ?? getMonday(new Date()));
  const gotoWeek = useCallback((week: string) => {
    setWeekStart(week);
    setRouteWeek(week);
  }, []);
  const gotoToday = useCallback(() => {
    setWeekStart(getMonday(new Date()));
    setRouteWeek(null);
  }, []);
  const [data, setData] = useState<InsightsPayload | null>(null);
  const [meta, setMeta] = useState<ProjectMeta>({});
  const [error, setError] = useState<string | null>(null);
  const seq = useRef(0);

  const refetch = useCallback(async () => {
    const mySeq = ++seq.current;
    try {
      const [projects, payload] = await Promise.all([
        api.fetchProjects(),
        api.fetchInsights(weekStart, TREND_WEEKS),
      ]);
      if (mySeq !== seq.current) return;
      setMeta(buildProjectMeta(projects));
      setData(payload);
      setError(null);
    } catch (err) {
      if (mySeq !== seq.current) return;
      setError(err instanceof Error ? err.message : String(err));
    }
  }, [weekStart]);

  useEffect(() => {
    setData(null);
    void refetch();
  }, [refetch]);
  // Same version-gated cadence as the week and budget views; nothing
  // here is ever mid-edit, so the poll is never paused.
  usePolling(refetch, 2000, false);

  const visible = useCallback(
    (projectId: string | null | undefined) =>
      categoryView === 'all' || !projectId
        ? true
        : (meta[projectId]?.category_id ?? 'work') === categoryView,
    [categoryView, meta],
  );

  const envelopes = useMemo(
    () => (data ? filterEnvelopes(data.envelopes, categoryView, meta) : []),
    [data, categoryView, meta],
  );
  const projects = envelopes.filter((e) => e.envelope_type === 'project');
  const goals = (data?.goals ?? []).filter((g) => visible(g.project_id));
  const habits = (data?.habits ?? []).filter((h) => visible(h.project_id));
  const trendProjects = (data?.trend.projects ?? []).filter((p) => visible(p.project_id));

  return (
    <>
      <TopBar
        route="insights"
        weekHrefFor={(path) => weekHref(path, weekStart)}
        categoryView={categoryView}
        setCategoryView={setCategoryView}
        center={
          <>
            <button className="nav-btn icon" onClick={() => gotoWeek(addDays(weekStart, -7))} aria-label="Previous week">
              ‹
            </button>
            <span className="week-label">
              {fmtDate(weekStart)} – {fmtDate(addDays(weekStart, 6))}
            </span>
            <button className="nav-btn icon" onClick={() => gotoWeek(addDays(weekStart, 7))} aria-label="Next week">
              ›
            </button>
            <button className="nav-btn" onClick={gotoToday}>
              Today
            </button>
          </>
        }
      />
      {error && <div className="empty">Error: {error}</div>}
      {data && !error && (
        <main className="insights">
          <WeekTiles data={data} envelopes={envelopes} categoryView={categoryView} />
          <section className="ins-section" data-section="projects">
            <h2 className="ins-h">Projects</h2>
            <p className="ins-sub">This week's caps: confirmed (solid) and scheduled (hatched) against the assignment.</p>
            {projects.length === 0 ? (
              <div className="empty">No project envelopes in this view.</div>
            ) : (
              <div className="ins-rows">
                {projects.map((p) => (
                  <ProjectRow key={p.envelope_id} row={p} color={colorOf(meta, p.project_id)} />
                ))}
              </div>
            )}
          </section>
          <section className="ins-section" data-section="goals">
            <h2 className="ins-h">Goals</h2>
            <p className="ins-sub">
              Minutes banked toward each target, pace against the share of the week gone, and the last {TREND_WEEKS} weeks' asks.
            </p>
            {goals.length === 0 ? (
              <div className="empty">No active goals in this view.</div>
            ) : (
              <div className="ins-rows">
                {goals.map((g) => (
                  <GoalRow key={g.id} goal={g} color={colorOf(meta, g.project_id)} />
                ))}
              </div>
            )}
          </section>
          <section className="ins-section" data-section="habits">
            <h2 className="ins-h">Habits</h2>
            <p className="ins-sub">This week's meter, the current streak, and the last {TREND_WEEKS} weeks.</p>
            {habits.length === 0 ? (
              <div className="empty">No active habits in this view.</div>
            ) : (
              <div className="ins-rows">
                {habits.map((h) => (
                  <HabitRow key={h.habit_id} habit={h} color={colorOf(meta, h.project_id)} />
                ))}
              </div>
            )}
          </section>
          <section className="ins-section" data-section="trend">
            <h2 className="ins-h">Trend</h2>
            <p className="ins-sub">
              Last {data.trend.weeks.length} weeks per project: confirmed (solid), scheduled (hatched), the assignment as a tick.
            </p>
            <div className="ins-legend" aria-hidden="true">
              <span><i className="lg-solid" /> confirmed</span>
              <span><i className="lg-hatch" /> scheduled</span>
              <span><i className="lg-tick" /> assigned</span>
            </div>
            {trendProjects.length === 0 ? (
              <div className="empty">No projects in this view.</div>
            ) : (
              <div className="ins-trend">
                {trendProjects.map((p) => (
                  <TrendCard key={p.project_id} title={p.title} color={colorOf(meta, p.project_id)} points={p.points} weeks={data.trend.weeks} />
                ))}
              </div>
            )}
            {categoryView === 'all' && <TotalsTable totals={data.trend.totals} />}
          </section>
          <section className="ins-section" data-section="lookahead">
            <h2 className="ins-h">Rest of the week</h2>
            <LookaheadPanel data={data} meta={meta} categoryView={categoryView} visible={visible} />
          </section>
        </main>
      )}
    </>
  );
}

/* ---------- tiles ---------- */

function WeekTiles({
  data,
  envelopes,
  categoryView,
}: {
  data: InsightsPayload;
  envelopes: BudgetEnvelope[];
  categoryView: string;
}) {
  const confirmed = envelopes.reduce((a, e) => a + e.activity.confirmed_minutes, 0);
  const scheduled = envelopes.reduce((a, e) => a + e.activity.scheduled_minutes, 0);
  const assigned = envelopes.reduce((a, e) => a + (e.assigned ?? 0), 0);
  // The work view reads work supply against work envelopes; "all" is
  // the whole week's supply against every envelope (= get_supply).
  const supply =
    categoryView === 'all'
      ? data.supply.total_supply_minutes
      : (data.supply.by_category ?? []).find((c) => c.category_id === categoryView)?.supply_minutes ?? 0;
  const tba = supply - assigned;
  const over = tba < 0;
  const overspent = envelopes.filter((e) => e.funding === 'overspent').length;
  const underfunded = envelopes.filter((e) => e.funding === 'underfunded').length;
  const scope = categoryView === 'all' ? '' : ` (${categoryView})`;
  return (
    <div className="ins-tiles">
      <Tile label="Supply" value={fmtHours(supply)} note={`windows − meetings − blocks + opens${scope}`} />
      <Tile label="Assigned" value={fmtHours(assigned)} note={categoryView === 'all' ? 'sum of envelopes' : 'envelopes in this view'} />
      <Tile label="Confirmed" value={fmtHours(confirmed)} note="happened" state="done" />
      <Tile label="Scheduled" value={fmtHours(scheduled)} note="still planned" state="on_track" />
      <Tile
        label={over ? 'Overcommitted' : 'To assign'}
        value={fmtHours(Math.abs(tba))}
        note={over ? 'promised more than the week holds' : `unassigned supply${scope}`}
        state={over ? 'overspent' : 'neutral'}
      />
      <Tile
        label="Off the rails"
        value={String(overspent + underfunded)}
        note={`${overspent} overspent · ${underfunded} underfunded`}
        state={overspent ? 'overspent' : underfunded ? 'underfunded' : 'neutral'}
      />
    </div>
  );
}

function Tile({ label, value, note, state = 'neutral' }: { label: string; value: string; note: string; state?: string }) {
  return (
    <div className={`ins-tile st-${state}`}>
      <div className="ins-tile-label">{label}</div>
      <div className="ins-tile-value num">{value}</div>
      <div className="ins-tile-note">{note}</div>
    </div>
  );
}

/* ---------- rows ---------- */

function Bar({ confirmed, scheduled, cap }: { confirmed: number; scheduled: number; cap: number | null }) {
  const activity = confirmed + scheduled;
  const track = cap !== null ? Math.max(cap, activity, 1) : Math.max(activity, 1);
  const w = (m: number) => `${(m / track) * 100}%`;
  return (
    <div className="ins-bar" role="img" aria-label={`${fmtHours(confirmed)} confirmed, ${fmtHours(scheduled)} scheduled${cap !== null ? `, ${fmtHours(cap)} assigned` : ''}`}>
      <span className="ins-seg spent" style={{ width: w(confirmed) }} />
      <span className="ins-seg sched" style={{ width: w(scheduled) }} />
      {cap !== null && <span className="ins-mark" style={{ left: w(cap) }} />}
    </div>
  );
}

function ProjectRow({ row, color }: { row: BudgetEnvelope; color: string }) {
  const state = rowState(row);
  const activity = row.activity.confirmed_minutes + row.activity.scheduled_minutes;
  return (
    <div className={`ins-row st-${state}`} style={{ '--c': color } as React.CSSProperties}>
      <div className="ins-row-head">
        <span className="pdot" />
        <span className="ins-row-title">{row.title}</span>
        <span className={`ins-state st-${state}`}>{STATE_LABEL[state]}</span>
      </div>
      <Bar confirmed={row.activity.confirmed_minutes} scheduled={row.activity.scheduled_minutes} cap={row.assigned} />
      <div className="ins-row-figs num">
        <span>{fmtHours(row.activity.confirmed_minutes)} confirmed</span>
        <span>{fmtHours(row.activity.scheduled_minutes)} scheduled</span>
        <span>{row.assigned === null ? (row.funding === 'snoozed' ? 'snoozed' : 'no cap') : `${fmtHours(row.assigned)} assigned`}</span>
        {row.funding === 'overspent' && <span className="st-overspent ins-strong">over by {fmtHours(activity - (row.assigned ?? 0))}</span>}
      </div>
    </div>
  );
}

const PACE_STATE: Record<GoalPace, string> = {
  complete: 'done',
  funded: 'on_track',
  on_pace: 'on_track',
  behind: 'underfunded',
};

function paceText(goal: GoalInsight): string {
  const p = goal.progress;
  switch (goal.pace) {
    case 'complete':
      return 'complete';
    case 'funded':
      return p.week_scheduled > 0 ? 'funded — placed blocks cover the ask' : 'funded';
    case 'on_pace':
      return `on pace · ${fmtHours(p.needed_this_week)} still to place`;
    case 'behind':
      return p.status === 'behind'
        ? 'behind — the date passed'
        : `behind pace · ${fmtHours(p.needed_this_week)} still to place`;
  }
}

function GoalRow({ goal, color }: { goal: GoalInsight; color: string }) {
  const p = goal.progress;
  const byDate = p.flavor === 'by_date';
  const state = goal.pace === 'behind' && p.status === 'behind' ? 'overspent' : PACE_STATE[goal.pace];
  return (
    <div className={`ins-row st-${state}`} style={{ '--c': color } as React.CSSProperties}>
      <div className="ins-row-head">
        <span className="rail-kind rail-kind-goal" aria-hidden="true" />
        <span className="ins-row-title">{goal.title}</span>
        <span className="ins-kind">{byDate ? `by ${fmtDate(goal.due!.slice(0, 10))}` : 'weekly'}</span>
        <span className={`ins-state st-${state}`} data-pace={goal.pace}>{paceText(goal)}</span>
      </div>
      {byDate ? (
        <>
          <Bar confirmed={p.confirmed_minutes} scheduled={p.scheduled_minutes} cap={p.target_minutes} />
          <div className="ins-row-figs num">
            <span>{fmtHours(p.confirmed_minutes)} of {fmtHours(p.target_minutes)} banked</span>
            <span>{fmtHours(p.scheduled_minutes)} scheduled</span>
            <span>{p.remaining_minutes !== null ? `${fmtHours(p.remaining_minutes)} to go` : ''}</span>
            <span>{p.weeks_left !== null ? `${p.weeks_left} wk left · ask ${fmtHours(p.weekly_ask)}/wk` : ''}</span>
          </div>
        </>
      ) : (
        <>
          <Bar confirmed={p.week_confirmed} scheduled={p.week_scheduled} cap={p.weekly_ask} />
          <div className="ins-row-figs num">
            <span>{fmtHours(p.week_confirmed)} of {fmtHours(p.weekly_ask)} this week</span>
            <span>{fmtHours(p.week_scheduled)} scheduled</span>
            <span>{fmtHours(p.confirmed_minutes)} all time</span>
          </div>
        </>
      )}
      <div className="ins-row-figs num ins-pace">
        <span>
          {Math.round(goal.elapsed * 100)}% of the week gone · pace point {fmtHours(goal.expected_minutes)} · confirmed this week {fmtHours(p.week_confirmed)}
        </span>
      </div>
      <GoalSpark points={goal.recent} />
    </div>
  );
}

/**
 * Six small bars, one per recent week: confirmed (solid) stacked with
 * scheduled (hatched) against that week's ask (tick). Met weeks read
 * `done`; the current week is outlined.
 */
function GoalSpark({ points }: { points: GoalInsight['recent'] }) {
  const max = Math.max(1, ...points.map((p) => Math.max(p.weekly_ask, p.week_confirmed + p.week_scheduled)));
  const pct = (m: number) => `${(m / max) * 100}%`;
  return (
    <div
      className="ins-spark"
      role="img"
      aria-label={points.map((p) => `${fmtDate(p.week_start)}: ${fmtHours(p.week_confirmed)} of ${fmtHours(p.weekly_ask)}`).join('; ')}
    >
      {points.map((p, i) => (
        <span
          key={p.week_start}
          className={`ins-spark-col${p.met ? ' met' : ''}${i === points.length - 1 ? ' current' : ''}`}
          title={`${fmtDate(p.week_start)}: ${fmtHours(p.week_confirmed)} confirmed, ${fmtHours(p.week_scheduled)} scheduled, ask ${fmtHours(p.weekly_ask)}`}
        >
          <span className="ins-spark-track">
            <span className="ins-spark-sched" style={{ height: pct(p.week_confirmed + p.week_scheduled) }} />
            <span className="ins-spark-fill" style={{ height: pct(p.week_confirmed) }} />
            {p.weekly_ask > 0 && <span className="ins-spark-ask" style={{ bottom: pct(p.weekly_ask) }} />}
          </span>
          <span className="ins-spark-label num">{fmtDate(p.week_start).replace(/^(\w{3}) /, '$1 ')}</span>
        </span>
      ))}
    </div>
  );
}

function HabitRow({ habit, color }: { habit: HabitInsight; color: string }) {
  const met = habit.target > 0 && habit.done >= habit.target;
  const state = met ? 'done' : 'on_track';
  const dots = Math.min(habit.target, 10);
  const filled = Math.min(habit.done, dots);
  return (
    <div className={`ins-row st-${state}`} style={{ '--c': color } as React.CSSProperties}>
      <div className="ins-row-head">
        <span className="rail-kind rail-kind-habit" aria-hidden="true" />
        <span className="ins-row-title">{habit.title}</span>
        <span className="habit-meter" title={`${habit.done} of ${habit.target} this week`}>
          <span className="habit-dots" aria-hidden="true">
            {'●'.repeat(filled)}
            {'○'.repeat(Math.max(0, dots - filled))}
          </span>
          <span className="num">{habit.done}/{habit.target}</span>
        </span>
        <span className="ins-state" data-streak={habit.streak_weeks}>
          {habit.streak_weeks > 0 ? `${habit.streak_weeks} wk streak` : 'no streak'}
        </span>
      </div>
      <div className="ins-weeks" role="img" aria-label={habit.recent.map((r) => `${fmtDate(r.week_start)}: ${r.done} of ${r.target}`).join('; ')}>
        {habit.recent.map((r, i) => (
          <span
            key={r.week_start}
            className={`ins-week-cell${r.met ? ' met' : r.done > 0 ? ' partial' : ''}${i === habit.recent.length - 1 ? ' current' : ''}`}
            title={`${fmtDate(r.week_start)}: ${r.done}/${r.target}`}
          >
            <span className="num">{r.done}</span>
          </span>
        ))}
      </div>
    </div>
  );
}

/* ---------- trend ---------- */

function TrendCard({
  title,
  color,
  points,
  weeks,
}: {
  title: string;
  color: string;
  points: TrendPoint[];
  weeks: string[];
}) {
  const W = 220;
  const H = 72;
  const PAD = 4;
  const n = points.length;
  const slot = (W - PAD * 2) / n;
  const barW = Math.max(6, slot - 8);
  const max = Math.max(1, ...points.map((p) => Math.max(p.confirmed + p.scheduled, p.assigned ?? 0)));
  const y = (m: number) => H - PAD - (m / max) * (H - PAD * 2);
  return (
    <div className="ins-trend-card" style={{ '--c': color } as React.CSSProperties}>
      <div className="ins-row-head">
        <span className="pdot" />
        <span className="ins-row-title">{title}</span>
      </div>
      <svg className="ins-trend-svg" viewBox={`0 0 ${W} ${H}`} width="100%" height={H} role="img" aria-label={`${title}, last ${n} weeks`}>
        <defs>
          <pattern id="ins-hatch" width="4" height="4" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
            <rect width="2" height="4" className="ins-hatch-fill" />
          </pattern>
        </defs>
        <line x1={PAD} x2={W - PAD} y1={H - PAD} y2={H - PAD} className="ins-axis" />
        {points.map((p, i) => {
          const x = PAD + i * slot + (slot - barW) / 2;
          const over = p.assigned !== null && p.confirmed + p.scheduled > p.assigned;
          const cls = `ins-trend-bar st-${over ? 'overspent' : p.funding === 'snoozed' ? 'snoozed' : 'on_track'}`;
          const hC = (H - PAD) - y(p.confirmed);
          const hS = y(p.confirmed) - y(p.confirmed + p.scheduled);
          return (
            <g key={p.week_start} className={cls}>
              <title>{`${fmtDate(p.week_start)}: ${fmtHours(p.confirmed)} confirmed, ${fmtHours(p.scheduled)} scheduled${p.assigned !== null ? `, ${fmtHours(p.assigned)} assigned` : ', no cap'}`}</title>
              <rect x={x} y={y(p.confirmed)} width={barW} height={hC} className="ins-rect-solid" rx="1.5" />
              <rect x={x} y={y(p.confirmed + p.scheduled)} width={barW} height={Math.max(0, hS - (hC > 0 ? 1 : 0))} className="ins-rect-hatch" rx="1.5" />
              {p.assigned !== null && (
                <line x1={x - 2} x2={x + barW + 2} y1={y(p.assigned)} y2={y(p.assigned)} className="ins-tick" />
              )}
            </g>
          );
        })}
      </svg>
      <div className="ins-trend-labels num">
        {weeks.map((w) => (
          <span key={w}>{fmtDate(w)}</span>
        ))}
      </div>
    </div>
  );
}

function TotalsTable({ totals }: { totals: WeekTotals[] }) {
  return (
    <table className="ins-table">
      <thead>
        <tr>
          <th>Week</th>
          <th>Supply</th>
          <th>Assigned</th>
          <th>Confirmed</th>
          <th>Scheduled</th>
          <th>To assign</th>
        </tr>
      </thead>
      <tbody>
        {totals.map((t) => (
          <tr key={t.week_start}>
            <td>{fmtDate(t.week_start)}</td>
            <td className="num">{fmtHours(t.supply)}</td>
            <td className="num">{fmtHours(t.assigned)}</td>
            <td className="num">{fmtHours(t.confirmed)}</td>
            <td className="num">{fmtHours(t.scheduled)}</td>
            <td className={`num${t.supply - t.assigned < 0 ? ' st-overspent ins-strong' : ''}`}>{fmtHours(t.supply - t.assigned)}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

/* ---------- look-ahead ---------- */

const dayName = (d: string) => DAYS[(new Date(d + 'T12:00:00').getDay() + 6) % 7];

/** A day as the active view sees it: its own capacity slice, its own entries. */
interface DayView {
  day: LookaheadDay;
  open: number;
  entries: LookaheadEntry[];
  scheduled: number;
  headroom: number;
}

function LookaheadPanel({
  data,
  meta,
  categoryView,
  visible,
}: {
  data: InsightsPayload;
  meta: ProjectMeta;
  categoryView: string;
  visible: (projectId: string | null | undefined) => boolean;
}) {
  const la = data.lookahead;
  if (!la.in_week && la.days.length === 0) {
    return <div className="empty">This week is over — nothing left to look ahead to.</div>;
  }
  const sliceOf = (all: number, byCat: Record<string, number>) =>
    categoryView === 'all' ? all : (byCat[categoryView] ?? 0);
  const days: DayView[] = la.days.map((day) => {
    const entries = day.entries.filter((r) => visible(r.project_id));
    const scheduled = entries.reduce((a, r) => a + r.minutes, 0);
    const open = sliceOf(day.open_minutes, day.open_by_category);
    return { day, open, entries, scheduled, headroom: open - scheduled };
  });
  const openTotal = sliceOf(la.remaining_supply_minutes, la.remaining_supply_by_category);
  const scheduled = days.reduce((a, d) => a + d.scheduled, 0);
  const blocks = days.reduce((a, d) => a + d.entries.length, 0);
  const headroom = openTotal - scheduled;
  const placeable = days.reduce((a, d) => a + Math.max(0, d.headroom), 0);
  const overbooked = days.filter((d) => d.headroom < 0);
  const asks = la.asks.filter((a) => visible(a.project_id));
  const unmet = asks.reduce((a, r) => a + r.needed_minutes, 0);
  const shortfall = Math.max(0, unmet - placeable);
  const due = la.due_unplaced.filter((t) => visible(t.project_id));
  const scope = categoryView === 'all' ? '' : ` (${categoryView})`;
  return (
    <>
      <div className="ins-tiles ins-tiles-4">
        <Tile
          label="Open capacity"
          value={fmtHours(openTotal)}
          note={la.in_week ? `from ${fmtTime(la.now)} today to the week's end${scope}` : `the whole week is still ahead${scope}`}
        />
        <Tile
          label="Still planned"
          value={fmtHours(scheduled)}
          note={`${blocks} block${blocks === 1 ? '' : 's'} · ${fmtHours(la.remaining_meeting_minutes)} of meetings`}
          state="on_track"
        />
        <Tile
          label={headroom < 0 ? 'Overbooked' : 'Headroom'}
          value={fmtHours(Math.abs(headroom))}
          note={headroom < 0 ? 'planned more than the week still holds' : 'open capacity minus everything planned'}
          state={headroom < 0 ? 'overspent' : 'neutral'}
        />
        <Tile
          label="Asks to place"
          value={fmtHours(unmet)}
          note={
            unmet === 0
              ? 'every goal and habit ask is covered'
              : shortfall > 0
                ? `${fmtHours(shortfall)} will not fit in the free time left`
                : `fits in ${fmtHours(placeable)} of free time`
          }
          state={unmet === 0 ? 'done' : shortfall > 0 ? 'overspent' : 'underfunded'}
        />
      </div>

      <AtRisk
        overbooked={overbooked}
        asks={asks}
        shortfall={shortfall}
        placeable={placeable}
        due={due}
        awaiting={la.awaiting_review}
        meta={meta}
      />

      {days.length === 0 ? (
        <div className="empty">Nothing left of the week.</div>
      ) : (
        <div className="ins-days">
          {days.map((d) => (
            <DayCard key={d.day.date} view={d} meta={meta} today={la.in_week && d.day === la.days[0]} />
          ))}
        </div>
      )}
    </>
  );
}

/**
 * What is at risk of not fitting, in one list: days booked past what
 * they hold, goal/habit asks the remaining free time cannot absorb,
 * tasks due this week with no block ahead of them, and the review
 * backlog (planned blocks that already ended, still unconfirmed).
 * Nothing here is a gate — it is the list the planner should act on.
 */
function AtRisk({
  overbooked,
  asks,
  shortfall,
  placeable,
  due,
  awaiting,
  meta,
}: {
  overbooked: DayView[];
  asks: AskAtRisk[];
  shortfall: number;
  placeable: number;
  due: DueUnplaced[];
  awaiting: { count: number; minutes: number };
  meta: ProjectMeta;
}) {
  const items: { key: string; state: string; text: React.ReactNode }[] = [];
  for (const d of overbooked) {
    items.push({
      key: `day:${d.day.date}`,
      state: 'overspent',
      text: (
        <>
          <strong>{dayName(d.day.date)} {fmtDate(d.day.date)}</strong> is overbooked by {fmtHours(-d.headroom)}:{' '}
          {fmtHours(d.scheduled)} planned in {fmtHours(d.open)} of open time.
        </>
      ),
    });
  }
  if (asks.length > 0) {
    const names = asks.map((a) => `${a.title} ${fmtHours(a.needed_minutes)}`).join(', ');
    items.push({
      key: 'asks',
      state: shortfall > 0 ? 'overspent' : 'underfunded',
      text:
        shortfall > 0 ? (
          <>
            <strong>{fmtHours(shortfall)} of asks will not fit</strong> — {names} need placing, but only {fmtHours(placeable)} of free time is left.
          </>
        ) : (
          <>
            <strong>Still to place:</strong> {names} — {fmtHours(placeable)} of free time is left for them.
          </>
        ),
    });
  }
  for (const t of due) {
    items.push({
      key: `due:${t.task_id}`,
      state: t.overdue ? 'overspent' : 'underfunded',
      text: (
        <>
          <span className="pdot" style={{ '--c': colorOf(meta, t.project_id) } as React.CSSProperties} />{' '}
          <strong>{t.title}</strong> ({fmtHours(t.duration_minutes)}) is due {fmtDate(t.due.slice(0, 10))}
          {t.overdue ? ' — overdue' : ''} and has no block placed.
        </>
      ),
    });
  }
  if (awaiting.count > 0) {
    items.push({
      key: 'review',
      state: 'neutral',
      text: (
        <>
          <strong>{awaiting.count} block{awaiting.count === 1 ? '' : 's'} awaiting review</strong> ({fmtHours(awaiting.minutes)}) already ended without a confirm or skip — they still count as scheduled.
        </>
      ),
    });
  }
  return (
    <div className="ins-risk" data-count={items.length}>
      <div className="ins-risk-head">At risk</div>
      {items.length === 0 ? (
        <div className="ins-risk-item st-done">Nothing at risk: every planned block fits, every ask is covered, nothing due is unplaced.</div>
      ) : (
        items.map((it) => (
          <div className={`ins-risk-item st-${it.state}`} key={it.key}>
            {it.text}
          </div>
        ))
      )}
    </div>
  );
}

function DayCard({ view, meta, today }: { view: DayView; meta: ProjectMeta; today: boolean }) {
  const { day, open, entries, scheduled, headroom } = view;
  const track = Math.max(open, scheduled, 1);
  const pct = (m: number) => `${(Math.min(m, track) / track) * 100}%`;
  const over = headroom < 0;
  return (
    <div className={`ins-day${over ? ' overbooked' : ''}${today ? ' today' : ''}`}>
      <div className="ins-day-head">
        <span>
          {dayName(day.date)} {fmtDate(day.date)}
          {today ? ' · today' : ''}
        </span>
        <span className="num">{fmtHours(scheduled)} / {fmtHours(open)}</span>
      </div>
      <div
        className="ins-cap"
        role="img"
        aria-label={`${fmtHours(scheduled)} planned of ${fmtHours(open)} open${over ? `, overbooked by ${fmtHours(-headroom)}` : ''}`}
        title={`${fmtHours(scheduled)} planned · ${fmtHours(open)} open · ${fmtHours(day.meeting_minutes)} of meetings`}
      >
        <span className={`ins-cap-fill${over ? ' over' : ''}`} style={{ width: pct(scheduled) }} />
        {over && <span className="ins-cap-mark" style={{ left: pct(open) }} />}
      </div>
      <div className={`ins-day-room num${over ? ' st-overspent' : ''}`}>
        {over ? `overbooked by ${fmtHours(-headroom)}` : `${fmtHours(headroom)} free`}
        {day.meeting_minutes > 0 ? ` · ${fmtHours(day.meeting_minutes)} meetings` : ''}
      </div>
      {entries.length === 0 ? (
        <div className="ins-entry ins-entry-none">Nothing placed.</div>
      ) : (
        entries.map((r) => (
          <div className={`ins-entry ins-entry-${r.kind}`} key={r.time_entry_id} style={{ '--c': colorOf(meta, r.project_id) } as React.CSSProperties}>
            <span className="num ins-entry-time">{r.in_progress ? 'now' : fmtTime(r.start_at)}</span>
            <span className="pdot" />
            <span className="ins-entry-title">{r.title}</span>
            {r.kind !== 'task' && <span className="ins-kind">{r.kind}</span>}
            <span className="num ins-entry-min">{fmtHours(r.minutes)}</span>
          </div>
        ))
      )}
    </div>
  );
}
