import { test, expect } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * Insights smoke test: the `#/insights` route renders every section
 * from `/api/insights` against a seeded week — a capped project with a
 * placed task ahead of now, a refill goal with an uncovered ask, and a
 * habit — and the Insights tab is reachable from the week view.
 * Read-only: nothing here writes.
 */

const PORT = 3926;
const BASE = `http://127.0.0.1:${PORT}`;
const TZ = Intl.DateTimeFormat().resolvedOptions().timeZone;

let dir: string;
let server: ChildProcess;

/** Local 10:00 tomorrow, as a canonical UTC string (always ahead of now). */
function tomorrowAtTen(): string {
  const d = new Date();
  d.setDate(d.getDate() + 1);
  d.setHours(10, 0, 0, 0);
  return d.toISOString().replace(/\.\d{3}Z$/, 'Z');
}

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-insights-'));
  const dbPath = join(dir, 'calendrome.db');

  const { openDatabase } = await import('../dist/src/db/connection.js');
  const { migrate } = await import('../dist/src/db/migrate.js');
  const { createProject } = await import('../dist/src/projects.js');
  const { createTask } = await import('../dist/src/tasks.js');
  const { createGoal } = await import('../dist/src/goals.js');
  const { createHabit } = await import('../dist/src/habits.js');
  const { insertTimeEntry } = await import('../dist/src/time-entry.js');

  const db = openDatabase(dbPath);
  migrate(db);
  // Categories follow the browser's zone so "today" agrees across the
  // server, the payload and the page.
  db.prepare(`UPDATE categories SET timezone = ?`).run(TZ);
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME', color: '#58a6ff', weekly_budget_minutes: 600 });
  const task = createTask(db, { project_id: 'acme', title: 'Insights placed task', duration_minutes: 90 });
  const start = tomorrowAtTen();
  insertTimeEntry(db, {
    task_id: task.id,
    project_id: 'acme',
    start_at: start,
    end_at: new Date(Date.parse(start) + 90 * 60_000).toISOString().replace(/\.\d{3}Z$/, 'Z'),
    status: 'UNCONFIRMED',
    source: 'placement',
  });
  createGoal(db, { project_id: 'acme', title: 'Insights goal', target_minutes: 180, refill_period: 'week' });
  createHabit(db, {
    project_id: 'acme', title: 'Insights habit', duration_minutes: 30,
    times_per_week: 2, start_time: '07:00', timezone: TZ,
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

test('the insights view renders projects, goals, habits, trend and the look-ahead', async ({ page }) => {
  // The task is placed tomorrow; if that is next week, look at that week.
  const tomorrow = new Date();
  tomorrow.setDate(tomorrow.getDate() + 1);
  const monday = mondayOf(tomorrow);
  await page.goto(`${BASE}/#/insights?week=${monday}`);
  const main = page.locator('main.insights');
  await expect(main).toBeVisible();
  await expect(page.locator('.ins-tile', { hasText: 'Supply' }).first()).toBeVisible();

  const projects = main.locator('[data-section="projects"]');
  await expect(projects.locator('.ins-row-title', { hasText: 'Acme' })).toBeVisible();
  await expect(projects.getByText('10h assigned')).toBeVisible();

  const goals = main.locator('[data-section="goals"]');
  await expect(goals.locator('.ins-row-title', { hasText: 'Insights goal' })).toBeVisible();
  await expect(goals.locator('.ins-spark-col')).toHaveCount(6);
  await expect(goals.locator('[data-pace]')).toHaveAttribute('data-pace', /on_pace|behind/);

  const habits = main.locator('[data-section="habits"]');
  await expect(habits.locator('.ins-row-title', { hasText: 'Insights habit' })).toBeVisible();
  await expect(habits.locator('.ins-week-cell')).toHaveCount(6);
  await expect(habits.locator('[data-streak]')).toHaveText('no streak');

  const trend = main.locator('[data-section="trend"]');
  await expect(trend.locator('.ins-trend-card', { hasText: 'Acme' })).toBeVisible();

  const look = main.locator('[data-section="lookahead"]');
  await expect(look.locator('.ins-risk')).toBeVisible();
  await expect(look.locator('.ins-risk-item', { hasText: 'Still to place' })).toContainText('Insights goal 3h');
  await expect(look.locator('.ins-entry', { hasText: 'Insights placed task' })).toBeVisible();
  await expect(look.locator('.ins-day').first()).toBeVisible();
});

test('the Insights tab is reachable from the week view and keeps the week', async ({ page }) => {
  await page.goto(`${BASE}/#/?week=2026-03-02`);
  await page.getByRole('link', { name: 'Insights' }).click();
  await expect(page).toHaveURL(/#\/insights\?week=2026-03-02/);
  await expect(page.locator('main.insights')).toBeVisible();
  await expect(page.locator('.week-label')).toContainText('Mar 2');
  // A past week: nothing left to look ahead to.
  await expect(page.locator('[data-section="lookahead"] .empty')).toContainText('This week is over');
});

function mondayOf(d: Date): string {
  const dt = new Date(d);
  const day = dt.getDay();
  dt.setDate(dt.getDate() - day + (day === 0 ? -6 : 1));
  return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, '0')}-${String(dt.getDate()).padStart(2, '0')}`;
}

async function waitForServer(): Promise<void> {
  for (let i = 0; i < 50; i++) {
    try {
      const res = await fetch(`${BASE}/api/version`);
      if (res.ok) return;
    } catch {
      // not up yet
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('GUI server did not start');
}
