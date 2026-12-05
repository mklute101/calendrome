import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { DB } from './connection.js';
import { now } from '../clock.js';
import { currentLocalWeekMonday } from '../categories.js';
import { BASELINE_WEEK, STANDING_WEEK } from '../standing-assignments.js';

const __dirname = dirname(fileURLToPath(import.meta.url));

const DEFAULT_WORK_WINDOW = JSON.stringify({
  days: [1, 2, 3, 4, 5],
  start: '09:00',
  end: '17:00',
});
const DEFAULT_PERSONAL_WINDOW = JSON.stringify({
  days: [0, 1, 2, 3, 4, 5, 6],
  start: '18:00',
  end: '22:00',
});

export function hasColumn(db: DB, table: string, column: string): boolean {
  const cols = db.prepare(`PRAGMA table_info('${table}')`).all() as {
    name: string;
  }[];
  return cols.some((c) => c.name === column);
}

export function migrate(db: DB): void {
  const sql = readFileSync(join(__dirname, 'schema.sql'), 'utf8');
  db.exec(sql);

  if (!hasColumn(db, 'projects', 'category_id')) {
    db.exec(
      'ALTER TABLE projects ADD COLUMN category_id TEXT REFERENCES categories(id)',
    );
  }

  if (!hasColumn(db, 'habit_instances', 'time_entry_id')) {
    db.exec(
      'ALTER TABLE habit_instances ADD COLUMN time_entry_id INTEGER REFERENCES time_entry(id)',
    );
  }
  // CREDITED_ELSEWHERE_SQL (src/assignments.ts) runs a correlated
  // EXISTS on habit_instances.time_entry_id for every project entry
  // (#173). Created here, after the column add, rather than in
  // schema.sql, which runs first and would fail on a DB that predates
  // the column.
  db.exec(
    'CREATE INDEX IF NOT EXISTS idx_habit_instances_time_entry ON habit_instances(time_entry_id)',
  );

  // Commitments (#106): goal-linked time entries and the
  // N-per-week habit form.
  if (!hasColumn(db, 'time_entry', 'goal_id')) {
    db.exec(
      'ALTER TABLE time_entry ADD COLUMN goal_id INTEGER REFERENCES goals(id)',
    );
  }
  // Agent placements (D1, docs/ai-track.md): a distinct time_entry
  // source plus the feeds link. Needs a table rebuild for the CHECK.
  rebuildTimeEntryForAgentPlacements(db, sql);
  if (!hasColumn(db, 'agent_runs', 'feeds_time_entry_id')) {
    db.exec(
      'ALTER TABLE agent_runs ADD COLUMN feeds_time_entry_id INTEGER REFERENCES time_entry(id) ON DELETE SET NULL',
    );
  }
  if (!hasColumn(db, 'agent_runs', 'handed_back_at')) {
    db.exec('ALTER TABLE agent_runs ADD COLUMN handed_back_at TEXT');
    db.exec('UPDATE agent_runs SET handed_back_at = updated_at WHERE review_task_id IS NOT NULL');
  }

  if (!hasColumn(db, 'habits', 'times_per_week')) {
    db.exec('ALTER TABLE habits ADD COLUMN times_per_week INTEGER');
  }
  // Hand-placed habit instances (#138) keep their time through
  // schedule edits; everything that predates placement was generated.
  if (!hasColumn(db, 'habit_instances', 'origin')) {
    db.exec("ALTER TABLE habit_instances ADD COLUMN origin TEXT NOT NULL DEFAULT 'generated'");
  }

  // Agent-runnable tasks (#36 prototype): who executes the task.
  if (!hasColumn(db, 'tasks', 'actor')) {
    db.exec("ALTER TABLE tasks ADD COLUMN actor TEXT NOT NULL DEFAULT 'human'");
  }

  // Pending placements of agent tasks are agent time, whichever build
  // wrote them (an older build writes 'placement'). Confirmed history
  // keeps its source: it may already be in a timesheet or Harvest.
  db.prepare(
    `UPDATE time_entry SET source = 'agent_placement'
      WHERE source = 'placement' AND status = 'UNCONFIRMED'
        AND task_id IN (SELECT id FROM tasks WHERE actor = 'agent')`,
  ).run();

  // M5 cutover (#173): project caps move from
  // projects.weekly_budget_minutes into standing assignment rows.
  foldWeeklyBudgetColumn(db);

  migrateUnifiedEnvelope(db);

  const count = (
    db.prepare('SELECT COUNT(*) AS n FROM categories').get() as { n: number }
  ).n;
  if (count === 0) {
    const insert = db.prepare(
      `INSERT INTO categories (id, name, display_order, default_window, timezone)
       VALUES (?, ?, ?, ?, ?)`,
    );
    insert.run('work', 'Work', 0, DEFAULT_WORK_WINDOW, 'UTC');
    insert.run('personal', 'Personal', 1, DEFAULT_PERSONAL_WINDOW, 'UTC');
  }

  // Backfill: projects with no category land in 'work' (where everything
  // has lived up to now). Keeps existing installs functional.
  db.prepare(
    "UPDATE projects SET category_id = 'work' WHERE category_id IS NULL",
  ).run();

  normalizeTimeEntryTimestamps(db);
  normalizeAvailabilityTimestamps(db);
  normalizeBookkeepingTimestamps(db);
}

/**
 * One-shot normalization of time_entry timestamps to the canonical
 * UTC form (`YYYY-MM-DDTHH:MM:SSZ`) — see `src/day-range.ts` (#95).
 * Historical rows persisted whatever form the caller supplied: local
 * offsets (`…T11:15:00-05:00`), millisecond precision (`…T19:15:00.000Z`),
 * or `datetime('now')` output (`YYYY-MM-DD HH:MM:SS`).
 *
 * Normalization happens in SQL via strftime, not in JS: SQLite treats
 * bare datetime strings as UTC (matching how `DATE(start_at)` already
 * buckets them), whereas JS `Date.parse` would read them as local time
 * and shift the instant. strftime converts offset-stamped values to
 * UTC and returns NULL for unparseable ones, which COALESCE leaves
 * untouched.
 *
 * Idempotent: canonical values map to themselves, so steady-state cost
 * is one SELECT that matches nothing. Rows are updated one at a time
 * because a row whose `end_at >= start_at` CHECK only held under
 * lexicographic comparison of mixed forms could fail it once both
 * sides are true UTC instants — such rows are skipped with a warning
 * rather than aborting startup.
 */
function normalizeTimeEntryTimestamps(db: DB): void {
  const canon = (col: string) => `strftime('%Y-%m-%dT%H:%M:%SZ', ${col})`;
  const dirty = db
    .prepare(`
      SELECT id FROM time_entry
      WHERE start_at != ${canon('start_at')}
         OR end_at   != ${canon('end_at')}
         OR (confirmed_at IS NOT NULL AND confirmed_at != ${canon('confirmed_at')})
         OR (synced_at    IS NOT NULL AND synced_at    != ${canon('synced_at')})
    `)
    .all() as { id: number }[];
  if (dirty.length === 0) return;

  const normalize = db.prepare(`
    UPDATE time_entry SET
      start_at     = COALESCE(${canon('start_at')}, start_at),
      end_at       = COALESCE(${canon('end_at')}, end_at),
      confirmed_at = COALESCE(${canon('confirmed_at')}, confirmed_at),
      synced_at    = COALESCE(${canon('synced_at')}, synced_at)
    WHERE id = ?
  `);
  for (const { id } of dirty) {
    try {
      normalize.run(id);
    } catch (err) {
      console.error(
        `time_entry ${id}: skipped timestamp normalization (${(err as Error).message})`,
      );
    }
  }
}

/**
 * Same one-shot normalization for availability_overrides (#145).
 * `createAvailabilityOverride` used to insert caller-supplied strings
 * verbatim, so historical rows can carry local offsets
 * (`…T20:00:00-05:00`) that break the lexicographic range compares in
 * `listAvailabilityOverrides` / `clearAvailabilityOverrides`. Same
 * strftime idiom as time_entry above; the table has no CHECK between
 * start and end, so a single bulk UPDATE suffices. Idempotent:
 * canonical values map to themselves.
 */
function normalizeAvailabilityTimestamps(db: DB): void {
  const canon = (col: string) => `strftime('%Y-%m-%dT%H:%M:%SZ', ${col})`;
  db.prepare(`
    UPDATE availability_overrides SET
      start = COALESCE(${canon('start')}, start),
      end   = COALESCE(${canon('end')}, end)
    WHERE start != ${canon('start')}
       OR end   != ${canon('end')}
  `).run();
}

/**
 * Same one-shot normalization for bookkeeping stamps (#149).
 * Historical rows carry `datetime('now')` output (`YYYY-MM-DD
 * HH:MM:SS`) from schema defaults and SQL-side stamping; new writes go
 * through `src/clock.ts` and land in the canonical `…T…Z` form. Mixed
 * forms are exactly the format-sniffing hazard #95 removed for domain
 * timestamps, so collapse the legacy rows here once. Same strftime
 * idiom as above; none of these tables have cross-column CHECKs, so
 * bulk UPDATEs suffice. Idempotent: canonical values map to
 * themselves.
 */
function normalizeBookkeepingTimestamps(db: DB): void {
  const canon = (col: string) => `strftime('%Y-%m-%dT%H:%M:%SZ', ${col})`;
  const tables: Record<string, string[]> = {
    projects: ['created_at', 'updated_at'],
    tasks: ['created_at', 'updated_at'],
    habits: ['created_at'],
    habit_instances: ['completed_at'],
    categories: ['created_at'],
    availability_overrides: ['created_at'],
    goals: ['created_at'],
    assignments: ['updated_at'],
    envelope_moves: ['created_at'],
    meeting_project_mappings: ['created_at'],
    inbox: ['created_at'],
    sync_log: ['synced_at'],
    agent_runs: ['started_at', 'finished_at', 'created_at', 'updated_at'],
    time_entry: ['created_at', 'updated_at'],
  };
  for (const [table, cols] of Object.entries(tables)) {
    const sets = cols
      .map((c) => `${c} = COALESCE(${canon(c)}, ${c})`)
      .join(', ');
    const where = cols
      .map((c) => `(${c} IS NOT NULL AND ${c} != ${canon(c)})`)
      .join(' OR ');
    db.prepare(`UPDATE ${table} SET ${sets} WHERE ${where}`).run();
  }
}

/**
 * Path of the one-shot pre-migration backup for a file-backed DB, or
 * null for an in-memory / anonymous one.
 */
export function preFoldBackupPath(db: DB): string | null {
  if (db.memory || !db.name) return null;
  return `${db.name}.pre-173.bak`;
}

/**
 * Copy the DB next to itself before the irreversible column drop
 * (`VACUUM INTO`, a consistent snapshot even under WAL). Never
 * overwrites an existing backup: a second boot, or a concurrent one
 * that lost the race, keeps the first copy. Logged on stderr (stdout
 * is the MCP protocol channel).
 */
function backupBeforeFold(db: DB): void {
  const path = preFoldBackupPath(db);
  if (path === null || existsSync(path)) return;
  try {
    db.prepare('VACUUM INTO ?').run(path);
  } catch (err) {
    // A concurrent boot wrote it between the check and the VACUUM.
    if (existsSync(path)) return;
    throw err;
  }
  console.error(
    `calendrome: backed up ${db.name} to ${path} before folding weekly_budget_minutes into assignments (#173)`,
  );
}

/**
 * The M5 migration (#173): fold `projects.weekly_budget_minutes` into
 * standing assignment rows, then drop the column.
 *
 * - A file-backed DB that still has the column is first copied to
 *   `<db>.pre-173.bak` (see `backupBeforeFold`).
 * - The fold runs in one IMMEDIATE transaction, so a failure leaves the
 *   column (and every cap) intact, and two processes booting at once
 *   serialize on the write lock (the connection's busy timeout makes
 *   the second wait). The column check is repeated under the lock: if
 *   the other process already folded, this is a no-op.
 * - Idempotent: a DB without the column is a no-op. An existing
 *   standing row (not possible before this migration, but cheap to
 *   respect) wins.
 */
export function foldWeeklyBudgetColumn(db: DB): void {
  if (!hasColumn(db, 'projects', 'weekly_budget_minutes')) return;
  backupBeforeFold(db);
  db.transaction(() => {
    if (!hasColumn(db, 'projects', 'weekly_budget_minutes')) return;
    db.prepare(
      `INSERT OR IGNORE INTO assignments
         (envelope_type, envelope_id, week_start, minutes, updated_at)
       SELECT 'project', id, ?, weekly_budget_minutes, ?
         FROM projects
        WHERE weekly_budget_minutes IS NOT NULL`,
    ).run(STANDING_WEEK, now());
    db.exec('ALTER TABLE projects DROP COLUMN weekly_budget_minutes');
  }).immediate();
}

export { BASELINE_WEEK };

/**
 * Unified envelope migration (docs/unified-envelope.md). Additive and
 * idempotent: new columns with defaults, plus one baseline
 * `target_history` row per standing target. No minutes are rewritten
 * or deleted, so every time total is unchanged. The only existing
 * value it touches is the new `origin` label on week rows that were
 * already snoozes (NULL minutes): they are marked 'snooze' so a week
 * mode leaves them alone.
 *
 * `billable` is seeded from the invoicing link exactly once, when the
 * column is first added, so a later manual `billable = 0` survives
 * restarts.
 */
export function migrateUnifiedEnvelope(db: DB): void {
  db.transaction(() => {
    if (!hasColumn(db, 'projects', 'target_direction')) {
      db.exec(
        "ALTER TABLE projects ADD COLUMN target_direction TEXT NOT NULL DEFAULT 'ceiling'",
      );
    }
    if (!hasColumn(db, 'projects', 'billable')) {
      db.exec('ALTER TABLE projects ADD COLUMN billable INTEGER NOT NULL DEFAULT 0');
      db.exec('UPDATE projects SET billable = 1 WHERE harvest_project_id IS NOT NULL');
    }
    if (!hasColumn(db, 'assignments', 'origin')) {
      db.exec("ALTER TABLE assignments ADD COLUMN origin TEXT NOT NULL DEFAULT 'manual'");
    }
    // What a snooze replaced, so unsnooze can put it back.
    for (const [column, type] of [
      ['prior_minutes', 'INTEGER'],
      ['prior_origin', 'TEXT'],
      ['prior_note', 'TEXT'],
    ]) {
      if (!hasColumn(db, 'assignments', column)) {
        db.exec(`ALTER TABLE assignments ADD COLUMN ${column} ${type}`);
      }
    }
    // A week row with NULL minutes is a snooze whoever wrote it; rows
    // that predate `origin` took the 'manual' default.
    db.prepare(
      `UPDATE assignments SET origin = 'snooze'
        WHERE minutes IS NULL AND week_start <> ? AND origin <> 'snooze'`,
    ).run(STANDING_WEEK);
    // Baseline history for standing rows that predate the table.
    db.prepare(
      `INSERT INTO target_history
         (envelope_type, envelope_id, minutes, effective_week, note, created_at)
       SELECT a.envelope_type, a.envelope_id, a.minutes, ?, 'baseline', ?
         FROM assignments a
        WHERE a.week_start = ?
          AND NOT EXISTS (SELECT 1 FROM target_history h
                           WHERE h.envelope_type = a.envelope_type
                             AND h.envelope_id = a.envelope_id)`,
    ).run(BASELINE_WEEK, now(), STANDING_WEEK);
    reconcileTargetHistory(db);
  }).immediate();
}

/**
 * Keep `target_history` in step with the live standing rows. A build
 * that predates the history table can still write a standing row
 * (branch switching); its change would otherwise never be recorded and
 * past weeks would be judged against a number that is no longer true.
 * The correction is dated to the current week: the real date of the
 * change is unknown, and earlier weeks keep the last recorded value.
 */
function reconcileTargetHistory(db: DB): void {
  const latest = db.prepare(
    `SELECT minutes FROM target_history
      WHERE envelope_type = ? AND envelope_id = ?
      ORDER BY effective_week DESC, id DESC LIMIT 1`,
  );
  const envelopes = db
    .prepare(
      `SELECT DISTINCT envelope_type, envelope_id FROM target_history
        WHERE envelope_type IN ('project', 'habit')`,
    )
    .all() as { envelope_type: string; envelope_id: string }[];
  if (envelopes.length === 0) return;
  const standing = db.prepare(
    `SELECT minutes FROM assignments
      WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
  );
  const insert = db.prepare(
    `INSERT INTO target_history
       (envelope_type, envelope_id, minutes, effective_week, note, created_at)
     VALUES (?, ?, ?, ?, 'reconciled', ?)`,
  );
  let week: string | null = null;
  for (const e of envelopes) {
    const live =
      (standing.get(e.envelope_type, e.envelope_id, STANDING_WEEK) as
        | { minutes: number | null }
        | undefined)?.minutes ?? null;
    const recorded = (latest.get(e.envelope_type, e.envelope_id) as { minutes: number | null })
      .minutes;
    if (live === recorded) continue;
    week ??= currentLocalWeekMonday(db);
    insert.run(e.envelope_type, e.envelope_id, live, week, now());
  }
}

/** Path of the one-shot backup taken before the time_entry rebuild. */
export function preAgentPlacementBackupPath(db: DB): string | null {
  if (db.memory || !db.name) return null;
  return `${db.name}.pre-agent-placement.bak`;
}

/**
 * Rebuild `time_entry` so its `source` CHECK admits `agent_placement`
 * and it carries `feeds_time_entry_id` (D1, docs/ai-track.md). SQLite
 * cannot alter a CHECK in place, so this is the standard rebuild:
 * create the new table from the `schema.sql` definition, copy every
 * row by column name, drop the old table, rename. Ids are preserved, so
 * every foreign key into time_entry (habit_instances, agent_runs) still
 * points at the same row.
 *
 * - Idempotent: a table whose definition already has both is a no-op.
 * - A file-backed DB is copied to `<db>.pre-agent-placement.bak` first
 *   (never overwritten), same shape as the #173 fold.
 * - Foreign keys are switched off for the rebuild (they cannot be
 *   toggled inside a transaction) and checked before commit (no new
 *   violations); the view
 *   over time_entry is dropped and recreated by re-running schema.sql.
 */
export function rebuildTimeEntryForAgentPlacements(db: DB, schemaSql: string): void {
  const current = () =>
    (db
      .prepare("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'time_entry'")
      .get() as { sql: string }).sql;
  const upToDate = () => {
    const def = current();
    return def.includes("'agent_placement'") && def.includes('feeds_time_entry_id');
  };
  if (upToDate()) return;

  const match = /CREATE TABLE IF NOT EXISTS time_entry \(([\s\S]*?)\n\);/.exec(schemaSql);
  if (!match) throw new Error('schema.sql: time_entry definition not found');
  const createNew = `CREATE TABLE time_entry_rebuild (${match[1]}\n)`;

  const path = preAgentPlacementBackupPath(db);
  if (path !== null && !existsSync(path)) {
    try {
      db.prepare('VACUUM INTO ?').run(path);
      console.error(
        `calendrome: backed up ${db.name} to ${path} before rebuilding time_entry (agent placements)`,
      );
    } catch (err) {
      if (!existsSync(path)) throw err;
    }
  }

  const fkWasOn = db.pragma('foreign_keys', { simple: true }) === 1;
  db.pragma('foreign_keys = OFF');
  try {
    db.transaction(() => {
      if (upToDate()) return; // another process got there first
      // Count, don't require zero: a DB may already carry unrelated
      // violations, and those must not block startup. Only new ones fail.
      const fkBefore = db.prepare('PRAGMA foreign_key_check').all().length;
      const oldCols = new Set(
        (db.prepare("PRAGMA table_info('time_entry')").all() as { name: string }[]).map(
          (c) => c.name,
        ),
      );
      db.exec('DROP VIEW IF EXISTS v_task_time_spent');
      db.exec(createNew);
      const cols = (
        db.prepare("PRAGMA table_info('time_entry_rebuild')").all() as { name: string }[]
      )
        .map((c) => c.name)
        .filter((c) => oldCols.has(c))
        .join(', ');
      db.exec(`INSERT INTO time_entry_rebuild (${cols}) SELECT ${cols} FROM time_entry`);
      db.exec('DROP TABLE time_entry');
      db.exec('ALTER TABLE time_entry_rebuild RENAME TO time_entry');
      // Indexes went with the old table; the view was dropped above.
      db.exec(schemaSql);
      const fkAfter = db.prepare('PRAGMA foreign_key_check').all().length;
      if (fkAfter > fkBefore) {
        throw new Error(
          `time_entry rebuild would break ${fkAfter - fkBefore} foreign key(s); rolled back`,
        );
      }
    }).immediate();
  } finally {
    if (fkWasOn) db.pragma('foreign_keys = ON');
  }
}
