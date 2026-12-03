import { test, expect } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * Wrapped smoke test: `#/wrapped` renders the deck `/api/wrapped`
 * returns for a seeded year, keyboard navigation moves between cards,
 * cards without data never appear, Escape leaves, Download hands the
 * browser a PNG, and the tab is reachable from the week view.
 */

const PORT = 3927;
const BASE = `http://127.0.0.1:${PORT}`;
const TZ = Intl.DateTimeFormat().resolvedOptions().timeZone;
const YEAR = 2025;

let dir: string;
let server: ChildProcess;

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-wrapped-'));
  const dbPath = join(dir, 'calendrome.db');

  const { openDatabase } = await import('../dist/src/db/connection.js');
  const { migrate } = await import('../dist/src/db/migrate.js');
  const { createProject } = await import('../dist/src/projects.js');
  const { createHabit, generateHabitInstances, completeHabitInstance } = await import('../dist/src/habits.js');
  const { insertTimeEntry } = await import('../dist/src/time-entry.js');

  const db = openDatabase(dbPath);
  migrate(db);
  db.prepare(`UPDATE categories SET timezone = ?`).run(TZ);
  createProject(db, { id: 'acme', name: 'Acme Wrapped', prefix: 'ACME', color: '#58a6ff' });
  const confirmed = (start: string, end: string, source: string) =>
    insertTimeEntry(db, { project_id: 'acme', start_at: start, end_at: end, status: 'CONFIRMED', confirmed_at: end, source });
  confirmed(`${YEAR}-03-03T15:00:00Z`, `${YEAR}-03-03T17:00:00Z`, 'placement');
  confirmed(`${YEAR}-03-04T15:00:00Z`, `${YEAR}-03-04T16:00:00Z`, 'placement');
  confirmed(`${YEAR}-03-05T20:00:00Z`, `${YEAR}-03-05T21:00:00Z`, 'manual');
  const habit = createHabit(db, {
    project_id: 'acme', title: 'Wrapped habit', duration_minutes: 30,
    days_of_week: '1', start_time: '07:00', timezone: TZ,
  });
  const [inst] = generateHabitInstances(db, habit.id, `${YEAR}-03-03`, `${YEAR}-03-03`);
  completeHabitInstance(db, inst.id);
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

test('the deck renders the seeded year, navigates by keyboard and skips empty cards', async ({ page }) => {
  await page.goto(`${BASE}/#/wrapped?year=${YEAR}`);
  const deck = page.locator('.wrapped');
  await expect(deck).toBeVisible();
  await expect(deck.locator('[data-card="intro"]')).toBeVisible();
  await expect(deck.locator('[data-card="intro"] .wr-kicker')).toHaveText(`${YEAR} Wrapped`);
  await expect(deck.locator('[data-card="intro"] .wr-headline')).toContainText('4.5 hours');

  await page.keyboard.press('ArrowRight');
  await expect(deck.locator('[data-card="top_projects"]')).toBeVisible();
  await expect(deck.locator('[data-card="top_projects"] .wr-headline')).toHaveText('Acme Wrapped');

  // Walk to the end: habits shows up, agents never does.
  const seen = new Set<string>();
  for (let i = 0; i < 12; i++) {
    const id = await deck.locator('[data-card]').getAttribute('data-card');
    if (id) seen.add(id);
    await page.keyboard.press('ArrowRight');
  }
  expect(seen.has('habits')).toBe(true);
  expect(seen.has('agents')).toBe(false);
  expect(seen.has('outro')).toBe(true);
  await expect(deck.locator('[data-card="outro"]')).toBeVisible();

  await page.keyboard.press('Home');
  await expect(deck.locator('[data-card="intro"]')).toBeVisible();
});

test('Download hands the browser a PNG and Escape leaves the deck', async ({ page }) => {
  await page.goto(`${BASE}/#/wrapped?year=${YEAR}`);
  await expect(page.locator('[data-card="intro"]')).toBeVisible();
  const downloadPromise = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Download PNG' }).click();
  const download = await downloadPromise;
  expect(download.suggestedFilename()).toBe(`calendrome-wrapped-${YEAR}-intro.png`);

  await page.keyboard.press('Escape');
  await expect(page).toHaveURL(/#\/$/);
  await expect(page.locator('.wrapped')).toHaveCount(0);
});

test('the Wrapped tab is reachable from the week view and a blank year says so', async ({ page }) => {
  await page.goto(`${BASE}/#/`);
  await page.getByRole('link', { name: 'Wrapped' }).click();
  await expect(page).toHaveURL(/#\/wrapped/);
  await expect(page.locator('.wrapped')).toBeVisible();
  await page.goto(`${BASE}/#/wrapped?year=2001`);
  await expect(page.locator('[data-card="intro"] .wr-headline')).toHaveText('A blank year.');
  await expect(page.locator('.wr-seg')).toHaveCount(2);
});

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
