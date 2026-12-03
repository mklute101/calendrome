import { test, expect } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * Placement picker (#177): on a board of 40+ open tasks, click an empty
 * slot, type a few characters, Enter — placed, three interactions.
 * Keyboard-only navigation works after the opening click, the target
 * slot is previewed at the highlighted row's duration, and an empty
 * filter says "No match" with Enter doing nothing.
 */

const PORT = 3927;
const BASE = `http://127.0.0.1:${PORT}`;
const WEEK = '2026-07-13';

let dir: string;
let server: ChildProcess;
let zetaId: number;
let secondId: number;

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-picker-'));
  const dbPath = join(dir, 'calendrome.db');
  const { openDatabase } = await import('../dist/src/db/connection.js');
  const { migrate } = await import('../dist/src/db/migrate.js');
  const { createTask } = await import('../dist/src/tasks.js');
  const db = openDatabase(dbPath);
  migrate(db);
  db.prepare(`INSERT INTO projects (id, name, prefix, color) VALUES ('acme', 'Acme', 'ACME', '#58a6ff')`).run();
  for (let i = 1; i <= 44; i++) {
    const t = createTask(db, { project_id: 'acme', title: `Filler task ${String(i).padStart(2, '0')}`, duration_minutes: 30 });
    if (i === 2) secondId = t.id;
  }
  zetaId = createTask(db, { project_id: 'acme', title: 'Zeta migration plan', duration_minutes: 90 }).id;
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

async function openPickerOn(page: import('@playwright/test').Page, dayIndex: number, yPx: number) {
  await page.goto(`${BASE}/#/?week=${WEEK}`);
  const body = page.locator('.timeline-day .timeline-body').nth(dayIndex);
  const box = (await body.boundingBox())!;
  await page.mouse.click(box.x + box.width / 2, box.y + yPx);
  await expect(page.locator('.place-picker')).toBeVisible();
  await expect(page.locator('.place-picker-search')).toBeFocused();
}

test('click, type 3-4 characters, Enter: placed from a 45-task board', async ({ page }) => {
  await openPickerOn(page, 1, 120); // Tue 9:00
  await page.keyboard.type('zeta');
  await expect(page.locator('.place-picker-row')).toHaveCount(1);
  await expect(page.locator('.place-picker-row.highlight')).toContainText('Zeta migration plan');
  // The target slot previews the highlighted row's duration (90 min = 90px).
  const preview = page.locator('.slot-highlight');
  await expect(preview).toBeVisible();
  expect(await preview.evaluate((el: HTMLElement) => parseFloat(el.style.height))).toBeCloseTo(90, 0);
  await page.keyboard.press('Enter');
  await expect(page.locator('.place-picker')).toBeHidden();
  await expect.poll(() => placementFor(zetaId), { timeout: 10_000 }).not.toBeNull();
  const p = (await placementFor(zetaId))!;
  expect(p.duration_minutes).toBe(90);
  expect(new Date(p.start_at).getHours()).toBe(9);
  await expect(page.locator('.slot-highlight')).toBeHidden();
});

test('keyboard-only: ArrowDown moves the highlight (wrapping), Enter places it', async ({ page }) => {
  await openPickerOn(page, 2, 180); // Wed 10:00
  await expect(page.locator('.place-picker-row.highlight')).toContainText('Filler task 01');
  await page.keyboard.press('ArrowUp'); // wraps to the last row
  // The list ends with the task-less project block rows (place_block),
  // so the wrap lands on the project's own row.
  await expect(page.locator('.place-picker-row.highlight')).toContainText('Acme');
  await expect(page.locator('.place-picker-row.highlight')).not.toContainText('Filler');
  await page.keyboard.press('ArrowUp');
  // Zeta was placed by the previous test, so the last task row is Filler 44.
  await expect(page.locator('.place-picker-row.highlight')).toContainText('Filler task 44');
  await page.keyboard.press('ArrowDown'); // back onto the block row
  await page.keyboard.press('ArrowDown'); // wraps back to the first
  await page.keyboard.press('ArrowDown');
  await expect(page.locator('.place-picker-row.highlight')).toContainText('Filler task 02');
  const preview = page.locator('.slot-highlight');
  expect(await preview.evaluate((el: HTMLElement) => parseFloat(el.style.height))).toBeCloseTo(30, 0);
  await page.keyboard.press('Enter');
  await expect.poll(() => placementFor(secondId), { timeout: 10_000 }).not.toBeNull();
});

test('no match: "No match" shows and Enter does nothing; Escape closes', async ({ page }) => {
  await openPickerOn(page, 3, 240);
  await page.keyboard.type('qqqq');
  await expect(page.locator('.place-picker .empty')).toHaveText('No match');
  await expect(page.locator('.slot-highlight')).toBeHidden();
  await page.keyboard.press('Enter');
  await expect(page.locator('.place-picker')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(page.locator('.place-picker')).toBeHidden();
});

async function placementFor(taskId: number): Promise<{ start_at: string; duration_minutes: number } | null> {
  const res = await fetch(`${BASE}/api/week?start=${WEEK}`);
  const payload = (await res.json()) as {
    placements: { task_id: number | null; start_at: string; duration_minutes: number }[];
  };
  return payload.placements.find((p) => p.task_id === taskId) ?? null;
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
