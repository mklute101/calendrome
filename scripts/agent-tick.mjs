#!/usr/bin/env node
/**
 * Agent tick, dry run only (docs/ai-track.md, section 6).
 *
 * Lists the agent tasks that are due (`list_due_agent_tasks`: a live
 * agent task with a pending agent placement starting at or before
 * `--until`, default now) and says what a tick would do with each:
 * launch it, or skip it because a run is already in progress (the
 * lease question, D14) or its placement already ran (failures are
 * handed back, never retried). It launches nothing and writes nothing: the
 * database is opened read-only and no migration runs.
 *
 * Flags:
 *   --dry-run       required; the only mode that exists
 *   --since <iso>   lower bound on the placement start
 *   --until <iso>   upper bound on the placement start (default now)
 *   --json          print the plan as JSON
 *
 * Exit codes: 0 with a plan (possibly empty), 2 when the run is
 * broken (missing build, missing database, missing --dry-run).
 *
 * Imports the built modules, so `npm run build` must have run.
 * Database path: `CALENDROME_DB`, defaulting to `calendrome.db` at the
 * repo root, the same resolution the servers use.
 */
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const json = args.includes('--json');
const flag = (name) => {
  const i = args.indexOf(name);
  return i === -1 ? undefined : args[i + 1];
};

function broken(message) {
  console.error(`agent-tick: ${message}`);
  process.exit(2);
}

if (!args.includes('--dry-run')) {
  broken('only --dry-run is implemented; this script never launches agents yet');
}

const distDir = join(root, 'dist', 'src');
if (!existsSync(join(distDir, 'agent-tasks.js'))) {
  broken('dist/ is missing; run `npm run build` first');
}
const dbPath = process.env.CALENDROME_DB ?? join(root, 'calendrome.db');
if (!existsSync(dbPath)) broken(`database not found: ${dbPath}`);

const { default: Database } = await import('better-sqlite3');
const { listDueAgentTasks } = await import(
  pathToFileURL(join(distDir, 'agent-tasks.js')).href
);

const db = new Database(dbPath, { readonly: true, fileMustExist: true });
let due;
try {
  due = listDueAgentTasks(db, { since: flag('--since'), until: flag('--until') });
} catch (err) {
  broken(err.message);
}

const hasFeeds = db
  .prepare("SELECT 1 FROM pragma_table_info('time_entry') WHERE name = 'feeds_time_entry_id'")
  .get();
const finishedRun = db.prepare(
  `SELECT id, status FROM agent_runs WHERE time_entry_id = ? AND status != 'running'
    ORDER BY id DESC LIMIT 1`,
);
const runningRun = db.prepare(
  `SELECT id, started_at FROM agent_runs WHERE task_id = ? AND status = 'running'
    ORDER BY id DESC LIMIT 1`,
);
const feedsOf = hasFeeds
  ? db.prepare(
      `SELECT f.id, f.start_at, COALESCE(t.title, f.notes) AS title
         FROM time_entry te
         JOIN time_entry f ON f.id = te.feeds_time_entry_id
         LEFT JOIN tasks t ON t.id = f.task_id
        WHERE te.id = ?`,
    )
  : null;

// One plan line per due task. A task can be due through several
// placements; the tick would run it once, from its oldest one.
const seen = new Set();
const plan = [];
for (const t of due) {
  if (seen.has(t.id)) continue;
  seen.add(t.id);
  // Skip a task with a run in progress (lease), and a placement that
  // already has a finished run: a failure is handed back, never retried.
  const running = runningRun.get(t.id);
  const finished = running ? null : finishedRun.get(t.time_entry_id);
  const reason = running
    ? `run #${running.id} running since ${running.started_at}`
    : finished
      ? `placement already ran: run #${finished.id} ${finished.status}, no automatic retry`
      : null;
  const feeds = feedsOf?.get(t.time_entry_id) ?? null;
  // The brief is the first paragraph of the notes, before any run block
  // (D5: where the executable brief lives is still open).
  const notes = (t.notes ?? '').split('--- Agent run #')[0];
  const brief = notes.split(/\n\s*\n/)[0].replace(/\s+/g, ' ').trim() || null;
  plan.push({
    action: reason ? 'skip' : 'launch',
    reason,
    task_id: t.id,
    title: t.title,
    project_id: t.project_id,
    time_entry_id: t.time_entry_id,
    start_at: t.start_at,
    end_at: t.end_at,
    feeds: feeds
      ? { time_entry_id: feeds.id, start_at: feeds.start_at, title: (feeds.title ?? '').split('\n')[0] }
      : null,
    brief,
  });
}
db.close();

if (json) {
  console.log(JSON.stringify({ dry_run: true, db: dbPath, plan }, null, 2));
} else if (plan.length === 0) {
  console.log('dry run: no agent tasks due');
} else {
  console.log(`dry run: ${plan.length} agent task(s) due; nothing launched`);
  for (const p of plan) {
    const verb = p.action === 'launch' ? 'would launch' : `would skip (${p.reason})`;
    console.log(`- ${verb}: task #${p.task_id} "${p.title}" [${p.project_id}] placed ${p.start_at}`);
    if (p.feeds) console.log(`    feeds time_entry ${p.feeds.time_entry_id} "${p.feeds.title}" at ${p.feeds.start_at}`);
    if (p.brief) console.log(`    brief: ${p.brief.length > 120 ? `${p.brief.slice(0, 117)}...` : p.brief}`);
  }
}
