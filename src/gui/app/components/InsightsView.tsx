import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import * as api from '../api';
import type {
  BudgetEnvelope,
  Goal,
  HabitInsight,
  InsightsPayload,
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

const TREND_WEEKS = 6;

/**
 * Insights (`#/insights`) — read-only. Two questions, in order: how is
 * the week working against projects, goals and habits; and what does
 * the rest of the week look like. Every number is the `/api/insights`
 * payload, which the `get_week_insights` MCP tool shares, so a Claude
 * session and this page cannot disagree. Color is state color only
 * (direction C); every mark has a text label beside it, and every
 * chart has a table reading underneath.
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
  usePolling(refetch, 5000, false);

  const visible = (projectId: string | null | undefined) =>
    categoryView === 'all' || !projectId
      ? true
      : (meta[projectId]?.category_id ?? 'work') === categoryView;

  const envelopes = useMemo(
    () => (data ? filterEnvelopes(data.envelopes, categoryView, meta) : []),
    [data, categoryView, meta],
  );
  const projects = envelopes.filter((e) => e.envelope_type === 'project');
  const goals = (data?.goals ?? []).filter((g) => visible(g.project_id));
  const habits = (data?.habits ?? []).filter((h) => visible(h.project_id));
  const trendProjects = (data?.trend.projects ?? []).filter((p) => visible(p.project_id));
  const remaining = (data?.lookahead.remaining ?? []).filter((r) => visible(r.project_id));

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
          <section className="ins-section">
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
          <section className="ins-section">
            <h2 className="ins-h">Goals</h2>
            <p className="ins-sub">Minutes banked toward each target; the week's ask is what the planner should still place.</p>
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
          <section className="ins-section">
            <h2 className="ins-h">Habits</h2>
            <p className="ins-sub">This week's meter, the current streak, and the last {TREND_WEEKS} weeks.</p>
            {habits.length === 0 ? (
              <div className="empty">No active habits in this view.</div>
            ) : (
              <div className="ins-rows">
                {habits.map((h) => (
                  <HabitRow key={h.habit_id} habit={h} color={colorOf(meta, h.project_id)} weeks={data.trend.weeks} />
                ))}
              </div>
            )}
          </section>
          <section className="ins-section">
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
          <section className="ins-section">
            <h2 className="ins-h">Rest of the week</h2>
            <LookaheadPanel data={data} remaining={remaining} meta={meta} categoryView={categoryView} />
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
  const tba = data.supply.to_be_assigned_minutes;
  const over = tba < 0;
  const overspent = envelopes.filter((e) => e.funding === 'overspent').length;
  const underfunded = envelopes.filter((e) => e.funding === 'underfunded').length;
  return (
    <div className="ins-tiles">
      <Tile label={categoryView === 'all' ? 'Supply' : 'Supply (all categories)'} value={fmtHours(data.supply.total_supply_minutes)} note="windows − meetings − blocks + opens" />
      <Tile label="Assigned" value={fmtHours(assigned)} note={categoryView === 'all' ? 'sum of envelopes' : 'envelopes in this view'} />
      <Tile label="Confirmed" value={fmtHours(confirmed)} note="happened" state="done" />
      <Tile label="Scheduled" value={fmtHours(scheduled)} note="still planned" state="on_track" />
      <Tile
        label={over ? 'Overcommitted' : 'To assign'}
        value={fmtHours(Math.abs(tba))}
        note={over ? 'promised more than the week holds' : 'unassigned supply (all categories)'}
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

function GoalRow({ goal, color }: { goal: Goal; color: string }) {
  const p = goal.progress;
  const byDate = p.flavor === 'by_date';
  const state =
    p.status === 'behind' ? 'overspent' : p.status === 'complete' ? 'done' : p.needed_this_week > 0 ? 'underfunded' : 'on_track';
  const stateText =
    p.status === 'behind'
      ? 'behind — the date passed'
      : p.status === 'complete'
        ? 'complete'
        : p.needed_this_week > 0
          ? `${fmtHours(p.needed_this_week)} more needed this week`
          : 'funded this week';
  return (
    <div className={`ins-row st-${state}`} style={{ '--c': color } as React.CSSProperties}>
      <div className="ins-row-head">
        <span className="rail-kind rail-kind-goal" aria-hidden="true" />
        <span className="ins-row-title">{goal.title}</span>
        <span className="ins-kind">{byDate ? `by ${fmtDate(goal.due!.slice(0, 10))}` : 'weekly'}</span>
        <span className={`ins-state st-${state}`}>{stateText}</span>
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
    </div>
  );
}

function HabitRow({ habit, color, weeks }: { habit: HabitInsight; color: string; weeks: string[] }) {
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
        <span className="ins-state">
          {habit.streak_weeks > 0 ? `${habit.streak_weeks} wk streak` : 'no streak'}
        </span>
      </div>
      <div className="ins-weeks" role="img" aria-label={habit.recent.map((r) => `${fmtDate(r.week_start)}: ${r.done} of ${r.target}`).join('; ')}>
        {habit.recent.map((r, i) => (
          <span
            key={r.week_start}
            className={`ins-week-cell${r.met ? ' met' : r.done > 0 ? ' partial' : ''}${i === weeks.length - 1 ? ' current' : ''}`}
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
          <span key={w}>{fmtDate(w).replace(' ', ' ')}</span>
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

function LookaheadPanel({
  data,
  remaining,
  meta,
  categoryView,
}: {
  data: InsightsPayload;
  remaining: LookaheadEntry[];
  meta: ProjectMeta;
  categoryView: string;
}) {
  const la = data.lookahead;
  if (!la.in_week && la.remaining_supply_minutes === 0) {
    return <div className="empty">This week is over — nothing left to look ahead to.</div>;
  }
  const scheduled = remaining.reduce((a, r) => a + r.minutes, 0);
  const headroom = la.remaining_supply_minutes - la.remaining_scheduled_minutes;
  const byDay = new Map<string, LookaheadEntry[]>();
  for (const r of remaining) byDay.set(r.day, [...(byDay.get(r.day) ?? []), r]);
  const dayName = (d: string) => DAYS[(new Date(d + 'T12:00:00').getDay() + 6) % 7];
  return (
    <>
      <div className="ins-tiles ins-tiles-3">
        <Tile label="Open capacity" value={fmtHours(la.remaining_supply_minutes)} note={la.in_week ? `from ${fmtTime(la.now)} today to the week's end (all categories)` : 'the whole week is still ahead'} />
        <Tile label="Still planned" value={fmtHours(scheduled)} note={`${remaining.length} block${remaining.length === 1 ? '' : 's'}${categoryView === 'all' ? '' : ' in this view'} · ${fmtHours(la.remaining_meeting_minutes)} of meetings`} state="on_track" />
        <Tile
          label={headroom < 0 ? 'Overbooked' : 'Headroom'}
          value={fmtHours(Math.abs(headroom))}
          note={headroom < 0 ? 'planned more than the week still holds' : 'open capacity minus everything planned (all categories)'}
          state={headroom < 0 ? 'overspent' : 'neutral'}
        />
      </div>
      {remaining.length === 0 ? (
        <div className="empty">Nothing placed for the rest of the week.</div>
      ) : (
        <div className="ins-days">
          {[...byDay.entries()].map(([day, rows]) => (
            <div className="ins-day" key={day}>
              <div className="ins-day-head">
                <span>{dayName(day)} {fmtDate(day)}</span>
                <span className="num">{fmtHours(rows.reduce((a, r) => a + r.minutes, 0))}</span>
              </div>
              {rows.map((r) => (
                <div className={`ins-entry ins-entry-${r.kind}`} key={r.time_entry_id} style={{ '--c': colorOf(meta, r.project_id) } as React.CSSProperties}>
                  <span className="num ins-entry-time">{fmtTime(r.start_at)}</span>
                  <span className="pdot" />
                  <span className="ins-entry-title">{r.title}</span>
                  <span className="num ins-entry-min">{fmtHours(r.minutes)}</span>
                </div>
              ))}
            </div>
          ))}
        </div>
      )}
    </>
  );
}
