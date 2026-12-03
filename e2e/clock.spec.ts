import { test, expect } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * The now-line moves on its own (#199): with no DB writes at all, the
 * timeline's now-line advances on the minute tick, catches up on
 * window wake, and the "today" column rolls over at local midnight.
 * Playwright's fake clock drives the browser's Date and timers; the
 * server is never touched after the page loads.
 */

const PORT = 3924;
const BASE = `http://127.0.0.1:${PORT}`;
const HOUR_PX = 60;
const HOUR_START = 7;

let dir: string;
let server: ChildProcess;

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-clock-'));
  const dbPath = join(dir, 'calendrome.db');
  const { openDatabase } = await import('../dist/src/db/connection.js');
  const { migrate } = await import('../dist/src/db/migrate.js');
  const db = openDatabase(dbPath);
  migrate(db);
  db.prepare(`INSERT INTO projects (id, name, prefix, color) VALUES ('acme', 'Acme', 'ACME', '#58a6ff')`).run();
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

test('the now-line advances every minute with no data changes', async ({ page }) => {
  // Tuesday 2026-10-20 14:20 local.
  await page.clock.install({ time: new Date(2026, 9, 20, 14, 20, 0) });
  await page.goto(BASE);
  const line = page.locator('.timeline-day.today .now-line');
  await expect(line).toBeVisible();
  const top0 = await topOf(line);
  expect(top0).toBeCloseTo((14 + 20 / 60 - HOUR_START) * HOUR_PX, 0);

  await page.clock.runFor('01:00');
  await expect.poll(() => topOf(line)).toBeCloseTo(top0 + HOUR_PX / 60, 0);

  await page.clock.runFor('29:00');
  await expect.poll(() => topOf(line)).toBeCloseTo(top0 + HOUR_PX / 2, 0);
});

test('the line catches up on focus after the page slept', async ({ page }) => {
  await page.clock.install({ time: new Date(2026, 9, 20, 10, 0, 0) });
  await page.goto(BASE);
  const line = page.locator('.timeline-day.today .now-line');
  const top0 = await topOf(line);
  // Jump the clock two hours without running the intervening timers,
  // as a backgrounded webview would; then dispatch the wake signal.
  await page.clock.setSystemTime(new Date(2026, 9, 20, 12, 0, 0));
  await page.evaluate(() => window.dispatchEvent(new Event('focus')));
  await expect.poll(() => topOf(line)).toBeCloseTo(top0 + 2 * HOUR_PX, 0);
});

test('the today column rolls over at local midnight', async ({ page }) => {
  await page.clock.install({ time: new Date(2026, 9, 20, 23, 59, 30) });
  await page.goto(BASE);
  await expect(page.locator('.timeline-day.today .timeline-day-header')).toContainText('Tue');
  await page.clock.runFor('01:00');
  await expect(page.locator('.timeline-day.today .timeline-day-header')).toContainText('Wed');
});

async function topOf(locator: import("@playwright/test").Locator): Promise<number> {
  return Number(await locator.evaluate((el: HTMLElement) => parseFloat(el.style.top)));
}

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
