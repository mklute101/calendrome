#!/usr/bin/env node
// Seeds the shapes the demo week never produces into a SANDBOX copy of the
// demo DB (after seed-agent-fixtures.mjs): a floor project with activities,
// an uncategorised project, a category with no window, overdue and blocked
// tasks, unmapped and odd-second calendar events, both availability kinds,
// a cancelled agent run, and enough history in 2023-2025 for every wrapped
// card (archetype, got_away, each roast kind). Everything is fictional and
// goes through the build's own core functions, never hand-written SQL.
//
// usage: node seed-rare-shapes.mjs <sandbox.db> <server build root>
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [dbPath, buildRoot] = process.argv.slice(2);
if (!dbPath || !buildRoot) {
  console.error('usage: seed-rare-shapes.mjs <sandbox.db> <server build root>');
  process.exit(2);
}
if (/(^|\/)calendrome\.db$/.test(resolve(dbPath))) {
  console.error('refusing to seed calendrome.db: pass a sandbox copy');
  process.exit(2);
}
const mod = (p) => import(pathToFileURL(join(resolve(buildRoot), 'dist', 'src', p)).href);
const { openDatabase } = await mod('db/connection.js');
const { migrate } = await mod('db/migrate.js');
const { createCategory } = await mod('categories.js');
const { createProject } = await mod('projects.js');
const { createTask, setTaskStatus } = await mod('tasks.js');
const { createGoal } = await mod('goals.js');
const { createHabit, generateHabitInstances, skipHabitInstance } = await mod('habits.js');
const { syncCalendarEvents } = await mod('calendar-sync.js');
const { createAvailabilityOverride } = await mod('availability.js');
const { insertTimeEntry } = await mod('time-entry.js');
const { logTime, completeTask } = await mod('time-log.js');
const { placeTask } = await mod('placement.js');
const { LocalCalendarClient } = await mod('calendar/index.js');
const { recordAgentRun } = await mod('agent-runs.js');
const { assignHours } = await mod('assignments.js');

const NOW = '2026-10-16T12:45:00Z';
const at = (iso) => (process.env.CALENDROME_NOW = iso);
at(NOW);

const db = openDatabase(resolve(dbPath));
migrate(db);
const cal = new LocalCalendarClient();

// ---- structure: a windowless category, a floor umbrella, a bare project ----
createCategory(db, { id: 'side', name: 'Side quests', display_order: 5, default_window: null, timezone: 'UTC' });
createProject(db, {
  id: 'garden',
  name: 'Garden',
  prefix: 'GRDN',
  category_id: 'personal',
  target_direction: 'floor',
  billable: true,
  weekly_budget_minutes: 120,
});
createProject(db, { id: 'loose', name: 'Loose ends', prefix: 'LOOSE' });
createProject(db, { id: 'quest', name: 'Side quest', prefix: 'QUEST', category_id: 'side', color: '#0f766e' });

const beds = createGoal(db, { project_id: 'garden', title: 'Raised beds', target_minutes: 600, due: '2026-10-14' });
createGoal(db, {
  project_id: 'garden',
  title: 'Compost',
  notes: 'Turn it weekly',
  target_minutes: 60,
  refill_period: 'week',
});
const water = createHabit(db, {
  project_id: 'garden',
  title: 'Water plants',
  duration_minutes: 10,
  days_of_week: '0,1,2,3,4,5,6',
  start_time: '07:00',
  timezone: 'America/New_York',
});
// Five skipped waterings this year: the skipped_habit roast.
const made = generateHabitInstances(db, water.id, '2026-10-05', '2026-10-11');
for (const inst of made.slice(0, 5)) skipHabitInstance(db, inst.id);

// ---- tasks: overdue and unplaced, blocked, snoozed, in progress ----
const taxes = createTask(db, {
  project_id: 'loose',
  title: 'LOOSE: file the co-op paperwork',
  notes: 'Line one\nLine two: "quoted", caf\u00e9, 50% \u2014 done',
  priority: 'CRITICAL',
  duration_minutes: 95,
  due: '2026-10-13',
});
createTask(db, {
  project_id: 'loose',
  title: 'LOOSE: mail the forms',
  priority: 'HIGH',
  due: '2026-10-17',
  depends_on: taxes.id,
  snooze_until: '2026-10-20',
});
const wip = createTask(db, { project_id: 'quest', title: 'QUEST: sketch the map', duration_minutes: 45 });
setTaskStatus(db, wip.id, 'IN_PROGRESS');

// ---- calendar: unmapped, non-meeting, odd seconds, all-day, a warning ----
syncCalendarEvents(
  db,
  [
    { id: 'rare-dentist', calendar_id: 'primary', summary: 'Dentist', start: '2026-10-15T14:00:00-04:00', end: '2026-10-15T14:50:30-04:00' },
    { id: 'rare-standup', calendar_id: 'primary', project_id: 'ops', summary: 'OPS standup', start: '2026-10-16T13:00:00Z', end: '2026-10-16T13:15:00Z', is_meeting: true },
    { id: 'rare-holiday', calendar_id: 'primary', summary: '', start: '2026-10-18T00:00:00Z', end: '2026-10-19T00:00:00Z', is_meeting: false },
  ],
);
// A later, windowed sync (next week only) that repeats an id: last_sync
// then carries a window that does not cover the demo week, and a warning.
at('2026-10-16T12:44:00Z');
syncCalendarEvents(
  db,
  [
    { id: 'rare-retro', calendar_id: 'primary', project_id: 'pitch', summary: 'Pitch retro', start: '2026-10-20T15:00:00Z', end: '2026-10-20T15:45:00Z', is_meeting: true },
    { id: 'rare-retro', calendar_id: 'primary', project_id: 'pitch', summary: 'Pitch retro', start: '2026-10-20T15:00:00Z', end: '2026-10-20T15:45:00Z', is_meeting: true },
  ],
  { from: '2026-10-19T00:00:00-04:00', to: '2026-10-26T00:00:00-04:00' },
);
at(NOW);

// ---- availability: a bare block and a categorised open ----
createAvailabilityOverride(db, { start: '2026-10-13T23:00:00Z', end: '2026-10-14T03:00:00Z', available: 0 });
createAvailabilityOverride(db, {
  start: '2026-10-17T13:00:00Z',
  end: '2026-10-17T16:00:00Z',
  available: 1,
  category_id: 'work',
  reason: 'Saturday morning is fair game',
});

// ---- entries: goal time, an overnight log, a zero-length log ----
logTime(db, { goal_id: beds.id, started_at: '2026-10-13T21:00:00Z', stopped_at: '2026-10-13T22:10:00Z', notes: 'Cut the boards' });
insertTimeEntry(db, {
  project_id: 'quest',
  start_at: '2026-10-15T03:30:00Z',
  end_at: '2026-10-15T05:05:00Z',
  status: 'CONFIRMED',
  confirmed_at: NOW,
  source: 'manual',
});
insertTimeEntry(db, {
  project_id: 'loose',
  start_at: '2026-10-14T15:00:00Z',
  end_at: '2026-10-14T15:00:00Z',
  status: 'CONFIRMED',
  confirmed_at: NOW,
  source: 'manual',
  notes: 'Zero-length marker',
});

// ---- agents: a cancelled run with no agent label, and a running one on a placement ----
const scan = createTask(db, { project_id: 'quest', title: 'QUEST: index the archive', actor: 'agent', priority: 'LOW' });
recordAgentRun(db, {
  task_id: scan.id,
  status: 'cancelled',
  started_at: '2026-10-14T09:00:00Z',
  finished_at: '2026-10-14T09:00:00Z',
  notes: 'Stopped by hand.\nNothing written.',
  outputs: [{ kind: 'log', ref: 'runs/archive.log' }],
});
const live = createTask(db, { project_id: 'quest', title: 'QUEST: transcribe interviews', actor: 'agent' });
await placeTask(db, cal, { task_id: live.id, start: '2026-10-16T12:15:00Z' });
recordAgentRun(db, { task_id: live.id, agent: 'claude-code', started_at: '2026-10-16T12:15:00Z' });
// One agent task placed twice, both due: /api/agent-tasks repeats the task id.
const twice = createTask(db, { project_id: 'quest', title: 'QUEST: nightly backup check', actor: 'agent', duration_minutes: 10 });
await placeTask(db, cal, { task_id: twice.id, start: '2026-10-15T06:00:00Z' });
await placeTask(db, cal, { task_id: twice.id, start: '2026-10-16T06:00:00Z' });

// ---- 2025: enough finished work for archetype, got_away, estimate_miss ----
let entries2025 = 0;
for (let i = 0; i < 6; i++) {
  const day = String(3 + i * 4).padStart(2, '0');
  at(`2025-03-${day}T12:00:00Z`);
  const task = createTask(db, {
    project_id: i % 2 ? 'pitch' : 'luxe',
    title: `LUXE: archive pass ${i + 1}`,
    duration_minutes: 20 + i * 10,
  });
  // Task 0 runs away: five sessions on a 20-minute estimate.
  const sessions = i === 0 ? 5 : 3;
  for (let s = 0; s < sessions; s++) {
    const hour = String(13 + s * 2).padStart(2, '0');
    logTime(db, {
      task_id: task.id,
      started_at: `2025-03-${day}T${hour}:00:00Z`,
      stopped_at: `2025-03-${day}T${hour}:50:00Z`,
    });
    entries2025++;
  }
  await completeTask(db, cal, task.id);
}
if (entries2025 < 20) throw new Error(`need 20 entries for the archetype card, seeded ${entries2025}`);

// ---- 2024: ten blocks that ended and were never confirmed (review_backlog) ----
at('2024-05-06T12:00:00Z');
for (let i = 0; i < 10; i++) {
  const day = String(6 + i).padStart(2, '0');
  insertTimeEntry(db, {
    project_id: 'ops',
    start_at: `2024-05-${day}T14:00:00Z`,
    end_at: `2024-05-${day}T14:30:00Z`,
    status: 'UNCONFIRMED',
    source: 'placement',
    notes: 'Agency ops',
  });
}

// ---- 2023: one envelope snoozed two weeks running (snoozed_envelope) ----
at('2023-03-06T12:00:00Z');
assignHours(db, { envelope_type: 'project', envelope_id: 'pitch', week_start: '2023-03-06', minutes: null });
at('2023-03-13T12:00:00Z');
assignHours(db, { envelope_type: 'project', envelope_id: 'pitch', week_start: '2023-03-13', minutes: null });
// One confirmed hour so 2023 is not an empty year.
insertTimeEntry(db, {
  project_id: 'pitch',
  start_at: '2023-03-07T15:00:00Z',
  end_at: '2023-03-07T16:00:00Z',
  status: 'CONFIRMED',
  confirmed_at: '2023-03-07T16:00:00Z',
  source: 'manual',
});

db.close();
console.log(`seeded rare shapes into ${resolve(dbPath)}`);
