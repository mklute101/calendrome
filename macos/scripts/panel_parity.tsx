// Records what the React SPA itself computes and renders for the recorded
// GET fixtures, so the Swift view models in CalendromeKit/Panels can be
// diffed against the real thing (Tests/.../Panels/PanelParityTests.swift).
//
// Bundled and run by record-panel-parity.sh: the pure libs are called
// directly; the panel components are rendered to static markup and their
// text and classes extracted. Reads fixtures only; never talks to a server.
//
// usage (via the wrapper): node panel_parity.cjs <fixtures dir> <out file>

import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { createElement as h } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';

import * as dates from '../../src/gui/app/lib/dates';
import { budgetCardModel } from '../../src/gui/app/lib/budget-card';
import { buildProjectMeta, colorOf } from '../../src/gui/app/lib/colors';
import { buildStateLookup, filterEnvelopes, groupEnvelopes, rowState, STATE_LABEL } from '../../src/gui/app/lib/envelope-state';
import { blockProjects, pickerRows, stepHighlight } from '../../src/gui/app/lib/picker-rows';
import { hashWithWeek, normalizeWeek, parseWeekFromHash, parseYearFromHash } from '../../src/gui/app/lib/route';
import { ceilingLine, lockLabel, MODE_LABEL, MODE_ORDER, modeTitle, summaryRows } from '../../src/gui/app/lib/week-plan';
import { buildDays, filterWeekData, goalChip } from '../../src/gui/app/lib/weekdays';
import { archetypeName, asWorkdays, clockWord, dayWord, hourRange, hoursWord, pct } from '../../src/gui/app/lib/wrapped-copy';
import { buildDeck } from '../../src/gui/app/lib/wrapped-deck';
import { shareSpec, splitNumbers } from '../../src/gui/app/lib/wrapped-share-spec';
import { nextTheme, THEME_LABEL, THEME_ORDER } from '../../src/gui/app/lib/theme';
import { snoozePresets } from '../../src/gui/app/hooks/useTaskActions';
import { compareTasks } from '../../src/gui/app/components/TaskRow';
import { TaskPanel, visibleTasks } from '../../src/gui/app/components/TaskPanel';
import { CommitmentSections } from '../../src/gui/app/components/CommitmentSections';
import { EnvelopeRail } from '../../src/gui/app/components/EnvelopeRail';
import { WeekPlanBar } from '../../src/gui/app/components/WeekPlanBar';
import { SyncBadge } from '../../src/gui/app/components/SyncBadge';
import { CompactGrid } from '../../src/gui/app/components/CompactGrid';
import { PlacePicker } from '../../src/gui/app/components/PlacePicker';

const [fixtures, outFile, nowIso] = process.argv.slice(2);
const NOW = Date.parse(nowIso ?? '2026-10-16T12:45:00Z');
const WEEK = '2026-10-12';

// Pin the clock: the SPA reads `new Date()` and `Date.now()`.
const RealDate = Date;
class FixedDate extends RealDate {
  constructor(...args: unknown[]) {
    if (args.length === 0) super(NOW);
    else super(...(args as [number]));
  }
  static now() {
    return NOW;
  }
}
(globalThis as { Date: unknown }).Date = FixedDate;
(globalThis as { window?: unknown }).window = {
  innerHeight: 800,
  innerWidth: 1200,
  addEventListener() {},
  removeEventListener() {},
};

const get = (name: string) => JSON.parse(readFileSync(join(fixtures, 'get', `${name}.json`), 'utf8'));
const exchange = (name: string) => JSON.parse(readFileSync(join(fixtures, 'exchanges', `${name}.json`), 'utf8'));

// The browser separates the day period with U+202F; the Swift port uses a space.
const plain = (s: string) => s.replace(/\u202f/g, ' ');

/* ---------- a small HTML reader for the static markup ---------- */

interface El {
  tag: string;
  attrs: Record<string, string>;
  children: (El | string)[];
}
const decode = (s: string) =>
  s.replace(/&quot;/g, '"').replace(/&#x27;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
const VOID = new Set(['input', 'br', 'hr', 'img']);

function parse(html: string): El {
  const root: El = { tag: 'root', attrs: {}, children: [] };
  const stack = [root];
  const re = /<(\/)?([a-zA-Z0-9]+)((?:\s+[a-zA-Z:-]+(?:="[^"]*")?)*)\s*(\/)?>|([^<]+)/g;
  for (const m of html.matchAll(re)) {
    const top = stack[stack.length - 1];
    if (m[5] !== undefined) top.children.push(decode(m[5]));
    else if (m[1]) stack.pop();
    else {
      const attrs: Record<string, string> = {};
      for (const a of m[3].matchAll(/([a-zA-Z:-]+)(?:="([^"]*)")?/g)) attrs[a[1]] = decode(a[2] ?? '');
      const el: El = { tag: m[2], attrs, children: [] };
      top.children.push(el);
      if (!m[4] && !VOID.has(m[2])) stack.push(el);
    }
  }
  return root;
}
const text = (n: El | string | undefined): string =>
  n === undefined ? '' : typeof n === 'string' ? n : n.children.map(text).join('');
const classes = (el: El) => (el.attrs.class ?? '').split(/\s+/).filter(Boolean);
function all(el: El, cls: string, out: El[] = []): El[] {
  for (const c of el.children) {
    if (typeof c === 'string') continue;
    if (classes(c).includes(cls)) out.push(c);
    all(c, cls, out);
  }
  return out;
}
const one = (el: El, cls: string): El | undefined => all(el, cls)[0];
const textOf = (el: El, cls: string): string | null => {
  const f = one(el, cls);
  return f ? plain(text(f)) : null;
};
const render = (node: unknown) => parse(renderToStaticMarkup(node as never));
const width = (el: El) => Number((el.attrs.style ?? '').match(/(?:width|left):([\d.]+)%/)?.[1] ?? 0);

/* ---------- inputs ---------- */

const projects = get('projects');
const meta = buildProjectMeta(projects);
const week = get('week');
const tasks = get('tasks').tasks;
const envelopes = get('envelopes').envelopes;
const VIEWS = ['work', 'all', 'personal'];
const noop = () => {};
// Habits in the states the demo week does not reach (it has none under target).
const PICKER_HABITS = [
  { habit_id: 701, title: 'Under', project_id: 'wellness', duration_minutes: 30, done: 1, target: 4, remaining: 3 },
  { habit_id: 702, title: 'Over', project_id: 'wellness', duration_minutes: 30, done: 5, target: 3, remaining: 0 },
  { habit_id: 703, title: 'Many', project_id: 'ghost', duration_minutes: 30, done: 12, target: 14, remaining: 2 },
];

const out: Record<string, unknown> = { now: new RealDate(NOW).toISOString(), timezone: process.env.TZ ?? null, week: WEEK };

/* ---------- lib/dates.ts ---------- */

const minuteSamples = [0, 1, 3, 5, 9, 15, 20, 30, 45, 50, 59, 60, 61, 75, 87, 90, 93, 99, 100, 105, 120, 135, 150, 165, 195, 285, 315, 400, 599, 600, 615, 1020, 2455, 4545, -30, -420];
const instants = ['2026-10-12T13:00:00Z', '2026-10-13T03:30:00Z', '2026-10-16T16:05:00Z', '2026-10-18T04:00:00Z', '2026-10-16T12:45:00-04:00', '2026-03-08T07:30:00Z', '2026-10-16T00:00:00Z'];
const daySamples = ['2026-10-12', '2026-10-18', '2026-01-01', '2026-02-28', '2026-03-08', '2026-11-01', '2026-12-31', '2024-02-29'];
out.dates = {
  fmtHours: minuteSamples.map((m) => [m, dates.fmtHours(m)]),
  fmtDuration: minuteSamples.filter((m) => m >= 0).map((m) => [m, dates.fmtDuration(m)]),
  fmtDate: daySamples.map((d) => [d, dates.fmtDate(d)]),
  fmtTime: instants.map((i) => [i, plain(dates.fmtTime(i))]),
  localISODate: instants.map((i) => [i, dates.localISODate(new RealDate(i))]),
  getMonday: instants.map((i) => [i, dates.getMonday(new RealDate(i))]),
  addDays: daySamples.flatMap((d) => [-8, -1, 0, 1, 6, 7, 31].map((n) => [d, n, dates.addDays(d, n)])),
  today: dates.localISODate(new Date()),
  snoozePresets: snoozePresets(),
};

/* ---------- lib/route.ts, lib/theme.ts ---------- */

out.route = {
  normalizeWeek: [...daySamples, '2026-13-45', '2026-02-30', '2026-10-28'].map((d) => [d, normalizeWeek(d)]),
  hashWithWeek: [
    ['#/', WEEK], ['#/budget', WEEK], ['#/?week=2026-07-13', WEEK], ['#/budget?week=2026-07-13', null], ['', WEEK],
    ['#/?other=x', WEEK], ['#/?other=x&week=2026-07-13', null], ['#/?a=1&week=2026-07-13&b=two words', WEEK],
  ].map(([hash, w]) => [hash, w, hashWithWeek(hash as string, w)]),
  parseWeek: ['#/?week=2026-07-13', '#/budget?x=1&week=2026-07-20', '#/?week=nope', '#/'].map((s) => [s, parseWeekFromHash(s)]),
  parseYear: ['#/wrapped?year=2025', '#/wrapped?year=25', '#/wrapped'].map((s) => [s, parseYearFromHash(s)]),
};
out.theme = THEME_ORDER.map((t) => ({ pref: t, label: THEME_LABEL[t], next: nextTheme(t) }));

/* ---------- lib/colors.ts ---------- */

out.projectMeta = meta;
out.colorOf = [...projects.map((p: { id: string }) => p.id), null, 'missing'].map((id) => [id, colorOf(meta, id)]);
out.projectMetaNoColors = buildProjectMeta(
  Array.from({ length: 12 }, (_, i) => ({ id: `p${i}`, name: `P${i}`, prefix: `P${i}`, color: i === 3 ? '#123456' : null, category_id: i % 2 ? 'personal' : null, calendar_id: null })),
);

/* ---------- lib/envelope-state.ts, lib/budget-card.ts ---------- */

const key = (e: { envelope_type: string; envelope_id: string }) => `${e.envelope_type}:${e.envelope_id}`;
out.envelopes = {
  rowState: envelopes.map((e: never) => [key(e), rowState(e), STATE_LABEL[rowState(e)]]),
  groups: Object.fromEntries(
    VIEWS.map((v) => [v, groupEnvelopes(filterEnvelopes(envelopes, v, meta), meta).map((g) => ({ category: g.category, rows: g.rows.map(key) }))]),
  ),
};
const cardCases = [
  ...week.budgets,
  ...[[600, 60, 30, false], [60, 60, 30, false], [0, 60, 30, false], [null, 60, 30, false], [null, 60, 30, true], [null, 0, 0, false], [90, 100, 0, false], [100, 0, 133, false], [45, 15, 15, false], [720, 1020, 120, false]].map(
    ([a, c, s, z]) => ({ project_id: 'x', assigned_minutes: a, confirmed_minutes: c, scheduled_minutes: s, snoozed: z }),
  ),
];
out.budgetCards = cardCases.map((b) => ({ input: b, model: budgetCardModel(b) }));

/* ---------- lib/week-plan.ts ---------- */

const plans = { 'week-plan': get('week-plan'), 'week-plan-prev': get('week-plan-prev'), 'week-plan-after-writes': get('week-plan-after-writes') };
const needs = exchange('week-mode-needs-confirmation').response.body;
out.weekPlan = {
  modes: MODE_ORDER.map((m) => ({ mode: m, label: MODE_LABEL[m], title: modeTitle(m, plans['week-plan'].factors) })),
  plans: Object.fromEntries(
    Object.entries(plans).map(([name, p]) => [name, { lock: lockLabel(p), rows: summaryRows(p.summary.envelopes).map((e: never) => key(e)) }]),
  ),
  ceilings: needs.needs_confirmation.map((c: never) => ceilingLine(c)),
};

/* ---------- lib/picker-rows.ts, TaskPanel visibleTasks ---------- */

out.tasks = Object.fromEntries(VIEWS.map((v) => [v, visibleTasks(tasks, meta, v).map((t) => t.id)]));
const shuffled = tasks.slice().reverse().map((t: { id: number; due: string | null }, i: number) => ({ ...t, due: i % 3 === 0 ? `2026-10-${10 + (i % 9)}` : t.due }));
out.compareTasks = shuffled.slice().sort(compareTasks).map((t: { id: number }) => t.id);
out.compareTasksInput = shuffled;
const pickerFor = (v: string, query: string) =>
  pickerRows({
    tasks: visibleTasks(tasks, meta, v),
    goals: filterWeekData(week, v, meta).goals ?? [],
    habits: PICKER_HABITS as never,
    meta,
    query,
    projects: blockProjects(meta, v),
  }).map((r) => ({ key: r.key, title: r.title, project_id: r.project_id, durationMinutes: r.durationMinutes, kind: r.kind }));
out.picker = VIEWS.flatMap((v) => ['', 'luxe', 'PITCH', 'run', 'hollow', 'zzz', ' ops '].map((q) => ({ view: v, query: q, rows: pickerFor(v, q) })));
out.blockProjects = Object.fromEntries(VIEWS.map((v) => [v, blockProjects(meta, v)]));
out.stepHighlight = [[0, 1, 3], [2, 1, 3], [0, -1, 3], [-1, 1, 3], [-1, -1, 3], [0, 1, 0], [5, 1, 3], [1, -1, 1]].map(([c, d, n]) => [c, d, n, stepHighlight(c, d, n)]);

/* ---------- lib/weekdays.ts ---------- */

const dayIds = (v: string, payload = week, weekStart = WEEK) =>
  buildDays(filterWeekData(payload, v, meta), weekStart).map((d) => ({
    date: d.date,
    placed: d.placed.map((p) => p.time_entry_id),
    deadlines: d.deadlines.map((t) => t.id),
    habits: d.habits.map((x) => x.id),
    logs: d.logs.map((x) => x.id),
    meetings: d.meetings.map((x) => x.id),
    totalMin: d.totalMin,
  }));
out.days = Object.fromEntries(VIEWS.map((v) => [v, dayIds(v)]));
out.daysPrev = dayIds('all', get('week-prev'), '2026-10-05');
out.goalChips = (week.goals ?? []).map((g: { id: number; progress: never }) => [g.id, goalChip(g.progress)]);

/* ---------- wrapped ---------- */

const wrappedNames = ['wrapped-all', 'wrapped-work', 'wrapped-personal', 'wrapped-default', 'wrapped-empty-year'];
out.wrapped = Object.fromEntries(
  wrappedNames.map((name) => {
    const payload = get(name);
    const deck = buildDeck(payload);
    return [name, deck.map((card) => ({ id: card.id, copy: { ...card.copy, footnote: card.copy.footnote ?? null }, share: shareSpec(card, payload), tokens: splitNumbers(card.copy.body) }))];
  }),
);
out.wrappedWords = {
  hoursWord: minuteSamples.filter((m) => m >= 0).map((m) => [m, hoursWord(m)]),
  asWorkdays: [0, 400, 480, 500, 720, 4800, 5000, 26520].map((m) => [m, asWorkdays(m)]),
  clockWord: [0, 0.5, 9, 9.25, 11.75, 12, 14.5, 23, 23.99, 24].map((x) => [x, clockWord(x)]),
  hourRange: [0, 9, 11, 12, 23].map((x) => [x, hourRange(x)]),
  pct: [0, 0.004, 0.005, 0.125, 0.607, 1, 1.25].map((x) => [x, pct(x)]),
  dayWord: daySamples.map((d) => [d, dayWord(d)]),
  archetypeName: ['ILRJ', 'PODM', 'XOXX', 'PXXX', ''].map((s) => [s, archetypeName(s)]),
};

/* ---------- rendered components ---------- */

function railOf(v: string, opts: { collapsed?: boolean; readOnly?: boolean; drag?: boolean } = {}) {
  const root = render(
    h(EnvelopeRail, {
      envelopes: filterEnvelopes(envelopes, v, meta),
      supply: week.supply,
      meta,
      collapsed: opts.collapsed ?? false,
      onToggle: noop,
      budgetHref: hashWithWeek('#/budget', WEEK),
      onSnooze: noop,
      onUnsnooze: noop,
      onBlockDragStart: opts.drag === false ? undefined : noop,
      readOnly: opts.readOnly ?? false,
    }),
  );
  if (opts.collapsed) return { strip: text(one(root, 'rail-strip')), over: all(root, 'st-overspent').length > 0 };
  const supply = one(root, 'rail-supply');
  return {
    budgetHref: one(root, 'rail-link')?.attrs.href ?? null,
    supply: supply ? { over: classes(supply).includes('overcommitted'), title: supply.attrs.title, rows: all(supply, 'sup-row').map((r) => r.children.map(text)) } : null,
    empty: textOf(root, 'empty'),
    groups: all(root, 'rail-group').map((g) => ({
      head: text(one(g, 'rail-group-head')),
      rows: all(g, 'rail-row').map((r) => {
        const action = one(r, 'rail-action');
        const meter = one(r, 'habit-meter');
        return {
          key: r.attrs['data-envelope'],
          classes: classes(r),
          title: r.attrs.title,
          color: (r.attrs.style ?? '').match(/--c:([^;]+)/)?.[1] ?? null,
          name: text(one(r, 'rail-name')),
          frac: textOf(r, 'rail-frac'),
          note: textOf(r, 'rail-note'),
          action: action ? text(action) : null,
          actionLabel: action?.attrs['aria-label'] ?? null,
          actionTitle: action?.attrs.title ?? null,
          dots: meter ? text(one(meter, 'habit-dots')) : null,
          meterNum: meter ? text(one(meter, 'num')) : null,
          meterTitle: meter?.attrs.title ?? null,
          segs: all(r, 'rail-seg').map(width),
          mark: one(r, 'rail-mark') ? width(one(r, 'rail-mark') as El) : null,
          hasBar: all(r, 'rail-bar').length > 0,
        };
      }),
    })),
  };
}
out.rail = {
  ...Object.fromEntries(VIEWS.map((v) => [v, railOf(v)])),
  readOnly: railOf('all', { readOnly: true }),
  noDrag: railOf('all', { drag: false }),
  collapsed: railOf('work', { collapsed: true }),
};

function planBarOf(plan: never, pending: unknown = null, busy = false) {
  const root = render(
    h(WeekPlanBar, { plan, pending: pending as never, busy, onMode: noop, onConfirmCeilings: noop, onDismissPending: noop, onLock: noop }),
  );
  const bar = one(root, 'plan-bar') as El;
  const confirm = one(root, 'plan-confirm');
  const buttons = all(one(root, 'seg') as El, 'nav-btn');
  const lockButton = all(one(root, 'plan-row') as El, 'nav-btn').find((b) => text(b) === 'Lock the week');
  return {
    finished: classes(bar).includes('plan-finished'),
    modes: buttons.map((b) => ({ label: text(b), pressed: b.attrs['aria-pressed'] === 'true', title: b.attrs.title, disabled: 'disabled' in b.attrs })),
    lock: text(one(root, 'plan-lock')),
    locked: one(root, 'plan-lock')?.attrs['data-locked'],
    lockButton: lockButton ? { title: lockButton.attrs.title, disabled: 'disabled' in lockButton.attrs } : null,
    kept: text(one(root, 'plan-kept')),
    toggle: textOf(root, 'plan-toggle'),
    confirm: confirm
      ? {
          head: text(one(confirm, 'plan-confirm-head')),
          rows: all(confirm, 'plan-confirm-row').map(text),
          actions: all(one(confirm, 'plan-confirm-actions') as El, 'nav-btn').map((b) => ({ label: text(b), disabled: 'disabled' in b.attrs })),
        }
      : null,
  };
}
out.planBar = {
  ...Object.fromEntries(Object.entries(plans).map(([name, p]) => [name, planBarOf(p as never)])),
  pending: planBarOf(get('week-plan') as never, { mode: 'ambitious', ceilings: needs.needs_confirmation }),
  busy: planBarOf(get('week-plan') as never, { mode: 'ambitious', ceilings: needs.needs_confirmation }, true),
};

function taskRow(r: El) {
  return {
    classes: classes(r),
    color: (r.attrs.style ?? '').match(/--c:([^;]+)/)?.[1] ?? null,
    title: text(one(r, 'task-title')),
    dur: text(one(r, 'task-dur')),
    proj: text(one(r, 'task-proj')),
    status: text(one(r, 'task-status')),
    statusClasses: classes(one(r, 'task-status') as El),
    due: all(r, 'task-due').map(text),
    grip: one(r, 'task-grip')?.attrs.title ?? null,
    actions: all(r, 'task-action').map((b) => b.attrs.title),
  };
}
function panelOf(v: string, taskList = tasks, drag = true) {
  const filtered = filterWeekData(week, v, meta);
  const root = render(
    h(TaskPanel, {
      tasks: taskList,
      meta,
      categoryView: v,
      onClose: noop,
      actions: { complete: noop, snooze: noop, unplace: noop } as never,
      onDragStart: drag ? noop : undefined,
      onGoalDragStart: drag ? noop : undefined,
      onHabitDragStart: drag ? noop : undefined,
      goals: filtered.goals ?? [],
      habitScores: filtered.habit_scores ?? [],
    }),
  );
  const body = one(root, 'tasks-panel-body') as El;
  return {
    head: text(one(root, 'tasks-panel-head')?.children[0] as El),
    tabs: all(one(root, 'tasks-panel-tabs') as El, 'nav-btn').map((b) => ({ label: text(b), active: classes(b).includes('active') })),
    empty: body.children.filter((c) => typeof c !== 'string' && classes(c).includes('empty')).map(text),
    groups: all(body, 'task-group').map((g) => ({
      head: text(one(g, 'task-group-head')),
      count: text(one(g, 'count-badge')),
      tasks: all(g, 'task-row').map(taskRow),
      goals: all(g, 'goal-item').map((x) => ({
        classes: classes(x),
        color: (x.attrs.style ?? '').match(/--c:([^;]+)/)?.[1] ?? null,
        title: text(one(x, 'task-title')),
        dur: text(one(x, 'task-dur')),
        fill: width(one(x, 'goal-bar-fill') as El),
        status: text(one(x, 'goal-item-status')),
        grip: one(x, 'task-grip')?.attrs.title ?? null,
      })),
      habits: all(g, 'habit-item').map((x) => ({
        classes: classes(x),
        title: text(one(x, 'task-title')),
        left: textOf(x, 'task-dur'),
        dots: text(one(x, 'habit-dots')),
        frac: text(one(x, 'habit-frac')),
        meterTitle: one(x, 'habit-meter')?.attrs.title,
        grip: one(x, 'task-grip')?.attrs.title ?? null,
      })),
    })),
  };
}
// A varied board: every status, a due date, a snooze, an unknown project.
const varied = [
  ...tasks.slice(0, 6),
  { ...tasks[6], id: 901, status: 'NEW', due: '2026-10-15', priority: 'CRITICAL', duration_minutes: 95 },
  { ...tasks[7], id: 902, status: 'NEW', snooze_until: '2026-10-19', priority: 'LOW', duration_minutes: 45 },
  { ...tasks[8], id: 903, status: 'IN_PROGRESS', due: '2026-10-14T00:00:00Z', priority: 'CRITICAL', project_id: 'ghost', duration_minutes: 60 },
  { ...tasks[9], id: 904, status: 'NEW', due: '2026-10-13', priority: 'HIGH', project_id: 'hollow', duration_minutes: 0 },
];
out.variedTasks = varied;
out.panel = {
  ...Object.fromEntries(VIEWS.map((v) => [v, panelOf(v)])),
  varied: panelOf('all', varied),
  variedNoDrag: panelOf('all', varied, false),
  none: panelOf('work', []),
};

// Goals and habits in the states the demo week does not reach.
const g0 = week.goals[0];
const variedGoals = [
  { ...g0, id: 801, title: 'Behind goal', progress: { ...g0.progress, status: 'behind', needed_this_week: 120 } },
  { ...g0, id: 802, title: 'Complete goal', progress: { ...g0.progress, status: 'complete', needed_this_week: 0, confirmed_minutes: g0.progress.target_minutes } },
  { ...g0, id: 803, title: 'Refill goal', progress: { ...g0.progress, flavor: 'refill', week_confirmed: 50, weekly_ask: 135, needed_this_week: 85, status: 'on_track' } },
  { ...g0, id: 804, title: 'Zero target', progress: { ...g0.progress, target_minutes: 0, confirmed_minutes: 30, status: 'funded', needed_this_week: 0 } },
];
const variedHabits = PICKER_HABITS;
out.variedGoals = variedGoals;
out.variedHabits = variedHabits;
function commitmentsOf(goals: never[], habits: never[], drag: boolean) {
  const root = render(
    h(CommitmentSections, { goals, habitScores: habits, meta, onGoalDragStart: drag ? noop : undefined, onHabitDragStart: drag ? noop : undefined }),
  );
  return {
    heads: all(root, 'task-group-head').map(text),
    goals: all(root, 'goal-item').map((x) => ({
      classes: classes(x),
      title: text(one(x, 'task-title')),
      dur: text(one(x, 'task-dur')),
      fill: width(one(x, 'goal-bar-fill') as El),
      status: text(one(x, 'goal-item-status')),
    })),
    habits: all(root, 'habit-item').map((x) => ({
      classes: classes(x),
      title: text(one(x, 'task-title')),
      left: textOf(x, 'task-dur'),
      dots: text(one(x, 'habit-dots')),
      frac: text(one(x, 'habit-frac')),
    })),
  };
}
out.commitments = { drag: commitmentsOf(variedGoals as never, variedHabits as never, true), still: commitmentsOf(variedGoals as never, variedHabits as never, false) };

const syncCases: Record<string, unknown> = {
  never: null,
  recorded: week.last_sync,
  fresh: { ...week.last_sync, synced_at: '2026-10-16T12:10:00Z' },
  hours: { ...week.last_sync, synced_at: '2026-10-16T07:00:00Z' },
  uncovered: { ...week.last_sync, synced_at: '2026-10-16T12:10:00Z', covers_range: false, window_to: null },
  warned: { ...week.last_sync, synced_at: '2026-10-16T12:10:00Z', warnings: ['refused a prune', 'duplicate ids collapsed'] },
};
out.syncCases = syncCases;
out.sync = Object.fromEntries(
  Object.entries(syncCases).map(([name, lastSync]) => {
    const el = one(render(h(SyncBadge, { lastSync: lastSync as never })), 'sync-badge') as El;
    return [name, { classes: classes(el), title: el.attrs.title, text: text(el) }];
  }),
);

function compactOf(v: string, payload = week, weekStart = WEEK) {
  const filtered = filterWeekData(payload, v, meta);
  const goalsById: Record<number, never> = {};
  for (const g of payload.goals ?? []) goalsById[g.id] = g as never;
  const root = render(h(CompactGrid, { days: buildDays(filtered, weekStart), meta, goalsById, states: buildStateLookup(payload.envelopes) }));
  return all(root, 'day-col').map((d) => ({
    today: classes(d).includes('today'),
    name: text(one(d, 'name')),
    hours: text(one(d, 'hours')),
    empty: textOf(d, 'empty'),
    blocks: all(d, 'block').map((b) => ({
      classes: classes(b),
      state: (b.attrs.style ?? '').match(/--s:var\(--st-([a-z_]+)\)/)?.[1] ?? null,
      title: text(one(b, 'title')),
      meta: plain(text(one(b, 'meta-text'))),
      dot: (one(b, 'pdot')?.attrs.style ?? '').match(/--c:([^;]+)/)?.[1] ?? null,
      chip: textOf(b, 'goal-chip'),
    })),
  }));
}
out.compact = { ...Object.fromEntries(VIEWS.map((v) => [v, compactOf(v)])), prev: compactOf('all', get('week-prev'), '2026-10-05') };

function pickerOf(v: string) {
  const filtered = filterWeekData(week, v, meta);
  const root = render(
    h(PlacePicker, {
      tasks: varied as never,
      goals: filtered.goals ?? [],
      habits: variedHabits as never,
      meta,
      categoryView: v,
      anchor: { x: 1100, y: 700, dayLabel: dates.fmtDate('2026-10-14'), timeLabel: plain(dates.fmtTime('2026-10-14T13:00:00Z')) },
      onPickTask: noop,
      onPickGoal: noop,
      onPickHabit: noop,
      onPickProject: noop,
      onClose: noop,
    }),
  );
  const picker = one(root, 'place-picker') as El;
  const body = one(root, 'place-picker-body') as El;
  const items: { group: string | null; title: string; extra: string; highlight: boolean; color: string | null }[] = [];
  for (const wrap of body.children) {
    if (typeof wrap === 'string') continue;
    const row = one(wrap, 'place-picker-row');
    if (!row) continue;
    items.push({
      group: textOf(wrap, 'place-picker-group'),
      title: text(one(row, 'task-title')),
      extra: text(one(row, 'task-dur')),
      highlight: classes(row).includes('highlight'),
      color: (row.attrs.style ?? '').match(/--c:([^;]+)/)?.[1] ?? null,
    });
  }
  return { head: text(one(root, 'place-picker-head')), style: picker.attrs.style, empty: textOf(body, 'empty'), rows: items };
}
out.pickerRendered = Object.fromEntries(VIEWS.map((v) => [v, pickerOf(v)]));

mkdirSync(dirname(outFile), { recursive: true });
writeFileSync(outFile, JSON.stringify(out, null, 1) + '\n');
console.log(`wrote ${outFile}`);
