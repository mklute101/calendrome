#!/usr/bin/env node
// Seeds fictional agent tasks, placements and runs into a SANDBOX copy of
// the demo DB so the agent lane, /api/agent-tasks and /api/agent-runs
// fixtures are not empty. Goes through the same core functions as the MCP
// tools (create_task, place_task, record_agent_run, hand_back_agent_run).
//
// usage: CALENDROME_NOW=2026-10-16T12:45:00Z \
//        node seed-agent-fixtures.mjs <sandbox.db> <server build root>
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [dbPath, buildRoot] = process.argv.slice(2);
if (!dbPath || !buildRoot) {
  console.error('usage: seed-agent-fixtures.mjs <sandbox.db> <server build root>');
  process.exit(2);
}
if (/(^|\/)calendrome\.db$/.test(resolve(dbPath))) {
  console.error('refusing to seed calendrome.db: pass a sandbox copy');
  process.exit(2);
}
const mod = (p) => import(pathToFileURL(join(resolve(buildRoot), 'dist', 'src', p)).href);
const { openDatabase } = await mod('db/connection.js');
const { migrate } = await mod('db/migrate.js');
const { createTask } = await mod('tasks.js');
const { placeTask } = await mod('placement.js');
const { LocalCalendarClient } = await mod('calendar/index.js');
const { recordAgentRun, handBackAgentRun } = await mod('agent-runs.js');

const db = openDatabase(resolve(dbPath));
migrate(db);
const cal = new LocalCalendarClient();
const agentTask = (project_id, title, duration_minutes = 30) =>
  createTask(db, { project_id, title, duration_minutes, actor: 'agent', priority: 'MEDIUM' });

// The human block the first run prepares for: Friday's LUXE handoff notes.
const fed = db
  .prepare(
    `SELECT te.id FROM time_entry te JOIN tasks t ON t.id = te.task_id
      WHERE t.title = 'LUXE: handoff notes' AND te.status = 'UNCONFIRMED' LIMIT 1`,
  )
  .get();

// 1. Finished run feeding a human block: lane state "review".
const a = agentTask('luxe', 'LUXE: summarize client feedback');
await placeTask(db, cal, {
  task_id: a.id,
  start: '2026-10-16T12:00:00Z',
  feeds_time_entry_id: fed?.id ?? null,
});
recordAgentRun(db, {
  task_id: a.id,
  agent: 'claude-code',
  status: 'succeeded',
  started_at: '2026-10-16T12:00:00Z',
  finished_at: '2026-10-16T12:20:00Z',
  summary: 'Grouped the client feedback into five themes.',
  outputs: [{ kind: 'file', ref: 'notes/feedback-summary.md', label: 'Summary' }],
});

// 2. Placed, no run yet: "queued", and due per /api/agent-tasks.
const b = agentTask('ops', 'OPS: reconcile timesheet gaps');
await placeTask(db, cal, { task_id: b.id, start: '2026-10-16T12:30:00Z' });

// 3. A run with no placement, still going: loose "running" item.
const c = agentTask('pitch', 'PITCH: competitor scan', 45);
recordAgentRun(db, { task_id: c.id, agent: 'overnight/research', started_at: '2026-10-16T12:40:00Z' });

// 4. Failed run on a placement.
const d = agentTask('luxe', 'LUXE: export asset inventory');
await placeTask(db, cal, { task_id: d.id, start: '2026-10-15T20:00:00Z' });
recordAgentRun(db, {
  task_id: d.id,
  agent: 'claude-code',
  status: 'failed',
  started_at: '2026-10-15T20:00:00Z',
  finished_at: '2026-10-15T20:04:00Z',
  summary: 'Asset share was unreachable.',
  review_needed: false,
});

// 5. Finished and handed back with a placed review task.
const e = agentTask('pitch', 'PITCH: proofread deck');
await placeTask(db, cal, { task_id: e.id, start: '2026-10-15T13:00:00Z' });
const run = recordAgentRun(db, {
  task_id: e.id,
  agent: 'claude-code',
  status: 'succeeded',
  started_at: '2026-10-15T13:00:00Z',
  finished_at: '2026-10-15T13:25:00Z',
  summary: 'Fixed 14 typos; two slides need a human call.',
  outputs: [
    { kind: 'branch', ref: 'agent/proofread-deck' },
    { kind: 'url', ref: 'https://example.com/deck/review', label: 'Diff' },
  ],
});
await handBackAgentRun(db, cal, { run_id: run.id, review_at: '2026-10-16T19:00:00Z', review_minutes: 30 });

db.close();
console.log(`seeded agent fixtures into ${resolve(dbPath)}`);
