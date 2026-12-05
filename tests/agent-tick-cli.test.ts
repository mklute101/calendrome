import { describe, it, expect } from 'vitest';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { openDatabase } from '../src/db/connection.js';
import { migrate } from '../src/db/migrate.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { placeTask } from '../src/placement.js';
import { recordAgentRun } from '../src/agent-runs.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';

/**
 * scripts/agent-tick.mjs, dry run only: lists due agent tasks and what
 * a tick would do, launches nothing, writes nothing. Spawns the script
 * against the BUILT modules, so this suite is skipped without dist/.
 */
const SCRIPT = join(process.cwd(), 'scripts', 'agent-tick.mjs');
const DIST = join(process.cwd(), 'dist', 'src', 'agent-tasks.js');
const NOW = '2026-07-15T12:00:00Z';

function run(dbPath: string, args: string[]) {
  const env = { ...process.env, CALENDROME_DB: dbPath, CALENDROME_NOW: NOW };
  return spawnSync(process.execPath, [SCRIPT, ...args], { env, encoding: 'utf8' });
}

describe.skipIf(!existsSync(DIST))('agent-tick CLI (dry run)', () => {
  it('refuses to run without --dry-run', () => {
    const result = run('/nonexistent.db', []);
    expect(result.status).toBe(2);
    expect(result.stderr).toMatch(/only --dry-run/);
  });

  it('lists due agent tasks, skips one with a running run, and writes nothing', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'calendrome-agent-tick-'));
    try {
      const dbPath = join(dir, 'tick.db');
      process.env.CALENDROME_NOW = NOW;
      const db = openDatabase(dbPath);
      migrate(db);
      createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
      const cal = new FakeCalendarClient();
      const human = createTask(db, { project_id: 'acme', title: 'Client call', duration_minutes: 30 });
      const block = await placeTask(db, cal, { task_id: human.id, start: '2026-07-15T15:00:00Z' });
      const a = createTask(db, {
        project_id: 'acme',
        title: 'Summarize tickets',
        notes: 'Read the open tickets and list the ones that need a reply.\n\nMore detail.',
        duration_minutes: 30,
        actor: 'agent',
      });
      await placeTask(db, cal, { task_id: a.id, start: '2026-07-15T11:00:00Z', feeds_time_entry_id: block.time_entry_id });
      const b = createTask(db, { project_id: 'acme', title: 'Check links', duration_minutes: 30, actor: 'agent' });
      await placeTask(db, cal, { task_id: b.id, start: '2026-07-15T10:00:00Z' });
      recordAgentRun(db, { task_id: b.id, started_at: '2026-07-15T10:01:00Z' });
      const c = createTask(db, { project_id: 'acme', title: 'Broke earlier', duration_minutes: 30, actor: 'agent' });
      const pc = await placeTask(db, cal, { task_id: c.id, start: '2026-07-15T09:00:00Z' });
      const failed = recordAgentRun(db, { task_id: c.id, time_entry_id: pc.time_entry_id, status: 'failed', started_at: '2026-07-15T09:00:00Z', finished_at: '2026-07-15T09:01:00Z' });
      const later = createTask(db, { project_id: 'acme', title: 'Not yet', duration_minutes: 30, actor: 'agent' });
      await placeTask(db, cal, { task_id: later.id, start: '2026-07-16T10:00:00Z' });
      db.close();
      delete process.env.CALENDROME_NOW;
      const mtime = statSync(dbPath).mtimeMs;

      const out = run(dbPath, ['--dry-run', '--json']);
      expect(out.status).toBe(0);
      const plan = JSON.parse(out.stdout).plan;
      expect(plan).toEqual([
        expect.objectContaining({ action: 'skip', task_id: c.id, reason: `placement already ran: run #${failed.id} failed, no automatic retry` }),
        expect.objectContaining({ action: 'skip', task_id: b.id, reason: expect.stringMatching(/running since 2026-07-15T10:01:00Z/) }),
        expect.objectContaining({
          action: 'launch',
          task_id: a.id,
          feeds: { time_entry_id: block.time_entry_id, start_at: '2026-07-15T15:00:00Z', title: 'Client call' },
          brief: 'Read the open tickets and list the ones that need a reply.',
        }),
      ]);

      const text = run(dbPath, ['--dry-run']);
      expect(text.stdout).toMatch(/^dry run: 3 agent task\(s\) due; nothing launched/);
      expect(text.stdout).toContain(`would launch: task #${a.id} "Summarize tickets"`);
      expect(statSync(dbPath).mtimeMs).toBe(mtime);
    } finally {
      delete process.env.CALENDROME_NOW;
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
