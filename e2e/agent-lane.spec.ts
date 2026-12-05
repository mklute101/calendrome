import { test, expect } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * Agent lane (docs/ai-track.md): an agent placement that feeds a human
 * block renders in the day's agent lane, the fed block says it is
 * waiting on the agent, and the day header keeps human hours and agent
 * time apart. The lane is read-only.
 */

const PORT = 3933;
const BASE = `http://127.0.0.1:${PORT}`;

let dir: string;
let server: ChildProcess;

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-'));
  const dbPath = join(dir, 'calendrome.db');

  const { openDatabase } = await import('../dist/src/db/connection.js');
  const { migrate } = await import('../dist/src/db/migrate.js');
  const { createTask } = await import('../dist/src/tasks.js');
  const { placeTask } = await import('../dist/src/placement.js');
  const { recordAgentRun } = await import('../dist/src/agent-runs.js');
  const { LocalCalendarClient } = await import('../dist/src/calendar/index.js');

  const db = openDatabase(dbPath);
  migrate(db);
  db.prepare(`INSERT INTO projects (id, name, prefix, color) VALUES ('acme', 'Acme', 'ACME', '#58a6ff')`).run();
  const cal = new LocalCalendarClient();
  const monday = getMonday(new Date());
  const at = (day: number, hour: number) =>
    new Date(`${addDays(monday, day)}T${String(hour).padStart(2, '0')}:00:00`).toISOString();

  const human = createTask(db, { project_id: 'acme', title: 'Client call prep', duration_minutes: 60 });
  const block = await placeTask(db, cal, { task_id: human.id, start: at(2, 14) });
  const agent = createTask(db, { project_id: 'acme', title: 'Summarize tickets', duration_minutes: 90, actor: 'agent' });
  await placeTask(db, cal, { task_id: agent.id, start: at(2, 10), feeds_time_entry_id: block.time_entry_id });
  const other = createTask(db, { project_id: 'acme', title: 'Check links', duration_minutes: 30, actor: 'agent' });
  const p = await placeTask(db, cal, { task_id: other.id, start: at(3, 9) });
  recordAgentRun(db, {
    task_id: other.id,
    time_entry_id: p.time_entry_id,
    status: 'failed',
    started_at: at(3, 9),
    finished_at: new Date(Date.parse(at(3, 9)) + 5 * 60_000).toISOString(),
  });
  db.close();

  server = spawn(process.execPath, ['dist/src/gui/server.js'], {
    env: { ...process.env, CALENDROME_DB: dbPath, PORT: String(PORT) },
    stdio: 'ignore',
  });
  await waitForServer();
});

test.afterAll(async () => {
  server.kill();
  rmSync(dir, { recursive: true, force: true });
});

test('agent work renders in its own lane with the fed block marked', async ({ page }) => {
  await page.goto(BASE);
  await page.click('text=Timeline');

  const lane = page.locator('.agent-lane').nth(2); // Wednesday
  const queued = lane.locator('.agent-run[data-state="queued"]');
  await expect(queued).toBeVisible();
  await expect(queued).toHaveAttribute('title', /Queued: Summarize tickets/);
  await expect(queued).toHaveAttribute('title', /Feeds: Client call prep/);
  await expect(page.locator('.agent-lane').nth(3).locator('.agent-run[data-state="failed"]')).toBeVisible();

  // The agent placement is not a human block; the fed block says it waits on the agent.
  await expect(page.locator('.timeline-block.placement', { hasText: 'Summarize tickets' })).toHaveCount(0);
  const fed = page.locator('.timeline-block.placement.fed', { hasText: 'Client call prep' });
  await expect(fed).toContainText('waiting on agent');

  // Wednesday: 1h of human time, 1.5h of agent time, shown apart.
  const header = page.locator('.timeline-day-header').nth(2);
  await expect(header.locator('.hours')).toHaveText('1h');
  await expect(header.locator('.agent-hours')).toHaveText('1.5h');

  // Read-only: clicking the lane opens no placement picker.
  await queued.click();
  await expect(page.locator('.place-picker')).toHaveCount(0);
});

async function waitForServer(): Promise<void> {
  for (let i = 0; i < 50; i++) {
    try {
      const res = await fetch(`${BASE}/api/projects`);
      if (res.ok) return;
    } catch {
      // not up yet
    }
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error('GUI server did not start');
}

function localISODate(d: Date): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function getMonday(d: Date): string {
  const dt = new Date(d);
  const day = dt.getDay();
  dt.setDate(dt.getDate() - day + (day === 0 ? -6 : 1));
  return localISODate(dt);
}

function addDays(dateStr: string, n: number): string {
  const d = new Date(dateStr + 'T00:00:00');
  d.setDate(d.getDate() + n);
  return localISODate(d);
}
