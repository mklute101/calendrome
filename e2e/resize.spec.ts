import { test, expect } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * Regression guard for #181 in a real browser pinned to a UTC-negative
 * zone: resizing an evening block (whose UTC date is already tomorrow)
 * must keep `end_at` on the same local evening, not push it a day out.
 * Exercises pointer events on the resize handle → useTimelineDrag →
 * WeekView's resize branch → POST /api/placements/:id/move → SQLite.
 */

test.use({ timezoneId: 'America/Chicago' });

const PORT = 3925;
const BASE = `http://127.0.0.1:${PORT}`;
// Mon 2026-07-13 20:30 CDT is 01:30Z on Tue 2026-07-14.
const WEEK = '2026-07-13';
const START = '2026-07-14T01:30:00Z';

let dir: string;
let server: ChildProcess;
let placementId: number;

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-resize-'));
  const dbPath = join(dir, 'calendrome.db');
  const { openDatabase } = await import('../dist/src/db/connection.js');
  const { migrate } = await import('../dist/src/db/migrate.js');
  const { createTask } = await import('../dist/src/tasks.js');
  const { placeTask } = await import('../dist/src/placement.js');
  const { LocalCalendarClient } = await import('../dist/src/calendar/index.js');

  const db = openDatabase(dbPath);
  migrate(db);
  db.prepare(`INSERT INTO projects (id, name, prefix, color) VALUES ('acme', 'Acme', 'ACME', '#58a6ff')`).run();
  const taskId = createTask(db, { project_id: 'acme', title: 'Evening block', duration_minutes: 45 }).id;
  placementId = (await placeTask(db, new LocalCalendarClient(), { task_id: taskId, start: START })).time_entry_id;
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

test('resizing a 20:30 local block keeps its end on the same local day', async ({ page }) => {
  await page.goto(`${BASE}/#/?week=${WEEK}`);
  const block = page.locator('.timeline-block.placement', { hasText: 'Evening block' });
  await expect(block).toBeVisible();
  const handle = block.locator('.resize-handle');
  // An evening block sits below the fold at 900px; bring it on-screen.
  await handle.scrollIntoViewIfNeeded();
  const box = (await handle.boundingBox())!;
  const x = box.x + box.width / 2;
  const y = box.y + box.height / 2;

  // Drag the bottom edge 15px (= 15 min at 60px/hour) further down.
  await page.mouse.move(x, y);
  await page.mouse.down();
  await page.mouse.move(x, y + 8);
  await page.mouse.move(x, y + 15);
  await page.mouse.up();

  await expect.poll(currentSpan, { timeout: 10_000 }).toMatchObject({ end_at: '2026-07-14T02:30:00Z' });
  const span = await currentSpan();
  expect(span.start_at).toBe(START);
  expect(Date.parse(span.end_at) - Date.parse(span.start_at)).toBe(60 * 60_000);
});

async function currentSpan(): Promise<{ start_at: string; end_at: string }> {
  const res = await fetch(`${BASE}/api/week?start=${WEEK}`);
  const payload = (await res.json()) as {
    placements: { time_entry_id: number; start_at: string; end_at: string }[];
  };
  const p = payload.placements.find((x) => x.time_entry_id === placementId)!;
  return { start_at: p.start_at, end_at: p.end_at };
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
