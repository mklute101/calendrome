#!/usr/bin/env node
// Play months of fictional weeks through the real MCP tool path (like
// play-demo.mjs) and record what the week-ambition check (#234) would
// have said at each Monday planning session. The clock is simulated with
// CALENDROME_NOW and only moves forward, so every message is computed
// from what was in the database at that moment and nothing later.
//
// Three baselines judge the same weeks with the same wording:
//   median   the shipped rule: median of the last 6 normal weeks
//   recency  last 6 normal weeks, newest weighted most (halves every 2)
//   plain4   average of the last 4 calendar weeks, time off included
//
// `expect` is written per week before looking at any output: the levels
// that would feel right to the person in the story. A message outside it
// is marked WRONG in the table.
//
// Usage (needs a build: the script drives dist/):
//   node demo/play-ambition.mjs <new-or-empty-output-dir>
// Writes one scratch .db per story, results.json and results.md there.

import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const load = (rel) => import(pathToFileURL(join(ROOT, 'dist', 'src', rel)).href);

if (!process.argv[2]) {
  console.error('usage: node demo/play-ambition.mjs <new-or-empty-output-dir>');
  process.exit(1);
}
const OUT = resolve(process.argv[2]);
if (existsSync(OUT) && readdirSync(OUT).length > 0) {
  console.error(`${OUT} is not empty; pass a new or empty directory.`);
  process.exit(1);
}
mkdirSync(OUT, { recursive: true });

const { openDatabase } = await load('db/connection.js');
const { migrate } = await load('db/migrate.js');
const { callTool } = await load('mcp/call-tool.js');
const { LocalCalendarClient } = await load('calendar/index.js');
const { addDays, zonedTimeToUtcMs } = await load('day-range.js');
const { weekAmbition, judgePlan, weekMessage, hours } = await load('ambition.js');

const TZ = 'America/New_York';
const at = (day, hhmm, plusMinutes = 0) =>
  new Date(zonedTimeToUtcMs(day, hhmm, TZ) + plusMinutes * 60_000)
    .toISOString()
    .replace(/\.\d{3}Z$/, 'Z');

// ---------------------------------------------------------------------
// Stories. Hours per week: work + goal + habit sessions, planned/actual.
// ---------------------------------------------------------------------

const OK = ['usual'];
const w = (stretch, plan, actual, expect, extra = {}) => ({ stretch, plan, actual, expect, ...extra });

const STORIES = {
  // Avery Quinn: one long run with every ordinary stretch in it.
  avery: {
    start: '2026-06-01',
    weeks: [
      w('steady', 32, 30, ['learning']),
      w('steady', 32, 31, ['learning']),
      w('steady', 33, 30, ['learning']),
      w('steady', 32, 32, OK),
      w('steady', 33, 31, OK),
      w('slow ramp', 35, 34, ['usual', 'step_up']),
      w('slow ramp', 37, 36, ['usual', 'step_up']),
      w('slow ramp', 40, 39, ['usual', 'step_up']),
      w('slow ramp', 43, 42, ['usual', 'step_up']),
      w('slow ramp', 46, 45, ['usual', 'step_up']),
      w('huge week', 66, 60, ['record']),
      w('after huge', 44, 43, OK),
      w('vacation', 3, 2, ['time_off', 'lighter'], { off: [0, 1, 2, 3, 4] }),
      w('week back', 44, 42, OK),
      w('steady', 43, 42, OK),
      w('sick (unmarked)', 43, 9, OK),
      w('week back', 42, 41, OK),
      w('new habit', 44, 42, OK, { newHabit: true }),
      w('steady', 43, 42, OK),
      w('holiday, 2 days off', 27, 26, ['time_off', 'lighter'], { off: [3, 4] }),
      w('week back', 44, 43, OK),
      w('2 weeks away (unmarked)', 0, 0, ['empty']),
      w('2 weeks away (unmarked)', 0, 0, ['empty']),
      w('week back', 43, 41, OK),
      w('easy week on purpose', 28, 28, ['lighter']),
      w('ambitious', 56, 47, ['above']),
    ],
  },
  // Sam Ortiz: plans about 48h, finishes about 29h, every week.
  sam: {
    start: '2026-06-01',
    leaveUnconfirmed: true,
    weeks: [
      [46, 28], [48, 30], [47, 27], [50, 31], [48, 29], [46, 28], [49, 30], [48, 27],
      [50, 32], [47, 29], [48, 28], [46, 30], [49, 29], [48, 31], [32, 29], [48, 28],
    ].map(([p, a], i) =>
      w('chronic over-planner', p, a, i < 3 ? ['learning'] : p < 40 ? OK : ['above', 'record']),
    ),
  },
  // Noor Haddad: installs on a Wednesday, week one is a partial week.
  noor: {
    start: '2026-06-01',
    firstDay: 2,
    weeks: [
      w('new user, partial week', 12, 11, ['learning']),
      w('new user', 22, 20, ['learning']),
      w('new user', 26, 23, ['learning']),
      w('new user', 25, 24, ['learning']),
      w('new user', 25, 23, OK),
      w('new user', 26, 25, OK),
      w('new user', 38, 30, ['above', 'record']),
      w('new user', 26, 24, OK),
    ],
  },
  // Lee Tran: 11 weeks of leave with a couple of check-in hours. Added
  // after a reviewer broke the first version of the rule with it.
  lee: {
    start: '2026-06-01',
    weeks: [
      ...[38, 39, 40, 39, 38, 40, 39, 40].map((a, i) => w('steady', 40, a, i < 3 ? ['learning'] : OK)),
      ...Array.from({ length: 11 }, () => w('long leave', 3, 2, ['time_off', 'lighter'], { off: [0, 1, 2, 3, 4] })),
      w('week back', 38, 36, OK),
      w('week back', 40, 39, OK),
    ],
  },
  // Kai Moreau: long and short weeks in turn, same reviewer.
  kai: {
    start: '2026-06-01',
    weeks: Array.from({ length: 10 }, (_, i) =>
      i % 2
        ? w('alternating, short', 24, 24, i < 3 ? ['learning'] : ['usual', 'lighter'])
        : w('alternating, long', 40, 39, i < 3 ? ['learning'] : OK),
    ),
  },
};

// ---------------------------------------------------------------------
// The other baselines, judged on the history the function itself saw.
// ---------------------------------------------------------------------

const mean = (xs, weight = () => 1) => {
  let sum = 0;
  let of = 0;
  xs.forEach((x, i) => {
    sum += x * weight(i);
    of += weight(i);
  });
  return Math.round(sum / of);
};
const BASELINES = {
  recency: (history) => {
    const normal = history.filter((h) => !h.time_off).slice(-6);
    const m = normal.map((h) => h.minutes);
    return { weeks: normal, usual: m.length < 3 ? null : mean(m, (i) => 2 ** ((i - m.length + 1) / 2)) };
  },
  plain4: (history) => {
    const last = history.slice(-4);
    return { weeks: last, usual: last.length < 3 ? null : mean(last.map((h) => h.minutes)) };
  },
};
function judgeWith(name, a) {
  const { weeks, usual } = BASELINES[name](a.history);
  const c = { ...a, usual_minutes: usual, baseline: weeks };
  c.level = judgePlan(a.planned_minutes, weeks.map((x) => x.minutes), a.best_minutes ?? 0, usual);
  if (a.level === 'time_off') c.level = 'time_off'; // the marking is known to every baseline
  return { usual: c.usual_minutes, level: c.level, message: weekMessage(c) };
}

// ---------------------------------------------------------------------
// Playing a story.
// ---------------------------------------------------------------------

async function play(name, story) {
  const dbPath = join(OUT, `ambition-${name}.db`);
  const db0 = openDatabase(dbPath);
  migrate(db0);
  db0.close();
  const calendar = new LocalCalendarClient();
  const clock = (day, hhmm) => (process.env.CALENDROME_NOW = at(day, hhmm));
  const call = async (tool, args = {}) => {
    const res = await callTool(dbPath, calendar, tool, args);
    const text = res.content?.[0]?.text ?? '';
    if (res.isError) throw new Error(`${tool} at ${process.env.CALENDROME_NOW}: ${text}`);
    return JSON.parse(text);
  };
  const ask = (week) => {
    const db = openDatabase(dbPath);
    try {
      return weekAmbition(db, week);
    } finally {
      db.close();
    }
  };

  const firstDay = story.firstDay ?? 0;
  clock(addDays(story.start, firstDay), '08:00');
  await call('update_category', { id: 'work', timezone: TZ, default_window: { days: [1, 2, 3, 4, 5], start: '09:00', end: '18:00' } });
  await call('update_category', { id: 'personal', timezone: TZ });
  await call('create_project', { id: 'luxe', name: 'Aurelia rebrand', prefix: 'LUXE', category_id: 'work' });
  await call('create_project', { id: 'hollow', name: 'Maple Hollow', prefix: 'HOLLOW', category_id: 'personal' });
  const pie = (await call('create_goal', { project_id: 'hollow', title: 'Learn the inn pie', target_minutes: 120, refill_period: 'week' })).goal.id;
  const newRun = (title, n) =>
    call('create_habit', { project_id: 'hollow', title, duration_minutes: 30, times_per_week: n, start_time: '06:30', timezone: TZ });
  const habits = [{ id: (await newRun('Morning run', 3)).habit.id }];

  const rows = [];
  for (let i = 0; i < story.weeks.length; i++) {
    const spec = story.weeks[i];
    const monday = addDays(story.start, 7 * i);
    const from = i === 0 ? firstDay : 0;
    clock(addDays(monday, from), '08:30'); // the planning session
    if (spec.newHabit) habits.push({ id: (await newRun('Evening stretch', 5)).habit.id });
    if (spec.off) {
      const [a, b] = [spec.off[0], spec.off.at(-1)];
      await call('block_time', { start: at(addDays(monday, a), '00:00'), end: at(addDays(monday, b), '23:59'), reason: 'Time off' });
    }

    // Plan: habits and the goal first, the rest is work in 2h blocks.
    const blocks = []; // { day, minutes, kind, id }
    const full = spec.plan >= 10;
    let left = spec.plan * 60;
    if (full) {
      for (const h of habits) {
        const { instances } = await call('generate_habit_instances', { habit_id: h.id, from: monday, to: addDays(monday, 6) });
        for (const inst of instances) {
          const day = Math.max(0, Math.round((Date.parse(inst.scheduled_start) - Date.parse(at(monday, '06:30'))) / 86_400_000));
          blocks.push({ kind: 'habit', id: inst.id, day, minutes: 30 });
          left -= 30;
        }
      }
    }
    const work = [];
    if (full) work.push({ envelope_type: 'goal', envelope_id: String(pie), minutes: 120 });
    left -= full ? 120 : 0;
    for (; left > 0; left -= 120) work.push({ envelope_type: 'project', envelope_id: 'luxe', minutes: Math.min(120, left) });
    const days = [0, 1, 2, 3, 4, ...(spec.plan > 50 ? [5] : [])].filter((d) => d >= from && !(spec.off ?? []).includes(d));
    if (days.length === 0) days.push(6);
    const cursor = {};
    for (const [n, b] of work.entries()) {
      const day = days[n % days.length];
      const { entry } = await call('place_block', {
        envelope_type: b.envelope_type,
        envelope_id: b.envelope_id,
        start: at(addDays(monday, day), '09:00', cursor[day] ?? 0),
        duration_minutes: b.minutes,
      });
      cursor[day] = (cursor[day] ?? 0) + b.minutes;
      blocks.push({ kind: 'block', id: entry.id, day, minutes: b.minutes });
    }

    const a = ask(monday);
    const messages = { median: { usual: a.usual_minutes, level: a.level, message: a.message } };
    for (const b of Object.keys(BASELINES)) messages[b] = judgeWith(b, a);
    const row = {
      story: name, week: monday, stretch: spec.stretch, expect: spec.expect,
      planned: a.planned_minutes, best: a.best_minutes, messages,
      envelopes: a.envelopes.filter((e) => e.message).map((e) => e.message),
      new_envelopes: a.envelopes.filter((e) => e.level === 'learning').map((e) => e.title),
    };

    // Live the week: one wrap per day, earliest blocks get done first.
    let doable = spec.actual * 60;
    blocks.sort((x, y) => x.day - y.day);
    for (let d = from; d < 7; d++) {
      clock(addDays(monday, d), '22:30');
      for (const b of blocks.filter((x) => x.day === d)) {
        const did = Math.min(doable, b.minutes);
        doable -= did;
        if (b.kind === 'habit') {
          await call(did === b.minutes ? 'complete_habit_instance' : 'skip_habit_instance', { id: b.id });
          if (did !== b.minutes) doable += did;
        } else if (did > 0) await call('confirm_placement', { time_entry_id: b.id, actual_minutes: did });
        else if (!story.leaveUnconfirmed) await call('skip_placement', { time_entry_id: b.id });
      }
      if (d === 2) row.midweek = ask(monday).message;
    }
    clock(addDays(monday, 7), '00:00');
    row.actual = ask(addDays(monday, 7)).history.find((h) => h.week_start === monday)?.minutes ?? null;
    if (row.actual === null) {
      const db = openDatabase(dbPath);
      row.actual = db.prepare("SELECT COALESCE(SUM(actual_minutes), 0) AS n FROM time_entry WHERE status = 'CONFIRMED' AND start_at >= ?").get(at(monday, '00:00')).n;
      db.close();
    }
    for (const m of Object.values(messages)) m.wrong = !spec.expect.includes(m.level);
    rows.push(row);
  }
  return rows;
}

const results = {};
for (const [name, story] of Object.entries(STORIES)) results[name] = await play(name, story);
delete process.env.CALENDROME_NOW;

// ---------------------------------------------------------------------
// Tables.
// ---------------------------------------------------------------------

const all = Object.values(results).flat();
const h = (m) => (m === null ? '-' : hours(m));
const md = [];
const TITLES = {
  median: 'Median of the last 6 normal weeks',
  recency: 'Recency-weighted average of the last 6 normal weeks',
  plain4: 'Plain average of the last 4 calendar weeks',
};
for (const algo of Object.keys(TITLES)) {
  const wrong = all.filter((r) => r.messages[algo].wrong).length;
  md.push(`### ${TITLES[algo]}`, '', `${wrong} of ${all.length} messages felt wrong.`, '');
  md.push('| Story | Week | Stretch | Planned | Baseline | Actual | Message shown | |', '|---|---|---|---|---|---|---|---|');
  for (const r of all) {
    const m = r.messages[algo];
    md.push(`| ${r.story} | ${r.week} | ${r.stretch} | ${h(r.planned)} | ${h(m.usual)} | ${h(r.actual)} | ${[m.message, ...(algo === 'median' ? r.envelopes : [])].join('<br>')} | ${m.wrong ? '**WRONG**' : ''} |`);
  }
  md.push('');
}
writeFileSync(join(OUT, 'results.json'), JSON.stringify(all, null, 2));
writeFileSync(join(OUT, 'results.md'), md.join('\n'));
for (const algo of Object.keys(TITLES)) {
  console.log(`${algo.padEnd(8)} ${all.filter((r) => r.messages[algo].wrong).length} of ${all.length} felt wrong`);
}
console.log(`Wrote ${join(OUT, 'results.md')}`);
