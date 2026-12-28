import { test, expect, type Page } from '@playwright/test';
import { spawn, type ChildProcess } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * End-to-end tests for the unified-envelope controls
 * (docs/unified-envelope.md) on a copy of the committed, fictional
 * demo database with the server clock fixed inside the demo's week:
 *
 *  1. week mode switch, with the explicit confirm step for ceilings
 *     and the server's refusal on a finished week;
 *  2. one-week snooze / unsnooze from the envelope rail;
 *  3. a task-less project block from the picker and from a rail drag;
 *  4. the lock and the kept-week line.
 *
 * Each flow is checked in the light theme, and the plan bar and the
 * snoozed rail row are checked again in the dark theme. Set
 * ENVELOPE_SHOTS to a directory to save screenshots (demo data only).
 */

const PORT = 3931;
const BASE = `http://127.0.0.1:${PORT}`;
// The demo plays out over fifteen weeks ending Sunday 2026-10-18.
const NOW = '2026-10-16T12:45:00Z';
const THIS_WEEK = '2026-10-12';
const NEXT_WEEK = '2026-10-19';
const LAST_WEEK = '2026-10-05';
const SHOTS = process.env.ENVELOPE_SHOTS;

let dir: string;
let server: ChildProcess;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async () => {
  dir = mkdtempSync(join(tmpdir(), 'calendrome-e2e-envelope-'));
  const dbPath = join(dir, 'calendrome.db');
  copyFileSync('demo/calendrome-demo.db', dbPath);
  if (SHOTS && !existsSync(SHOTS)) mkdirSync(SHOTS, { recursive: true });
  server = spawn(process.execPath, ['dist/src/gui/server.js'], {
    env: { ...process.env, CALENDROME_DB: dbPath, PORT: String(PORT), CALENDROME_NOW: NOW },
    stdio: 'ignore',
  });
  await waitForServer();
});

test.afterAll(async () => {
  server.kill();
  rmSync(dir, { recursive: true, force: true });
});

test('week mode: floors scale at once, ceilings wait for an explicit confirm', async ({ page }) => {
  await openWeek(page, NEXT_WEEK);
  const bar = page.locator('.plan-bar');
  await expect(bar.getByRole('button', { name: 'Normal' })).toHaveAttribute('aria-pressed', 'true');
  const pieBefore = (await envelope(NEXT_WEEK, 'goal', 'Learn the Hollow Inn pie')).assigned;
  expect(pieBefore).toBe(90);

  await bar.getByRole('button', { name: 'Light' }).click();
  await expect(bar.getByRole('button', { name: 'Light' })).toHaveAttribute('aria-pressed', 'true');

  // The flexible goal is scaled; the three capped projects are not.
  await expect
    .poll(async () => (await envelope(NEXT_WEEK, 'goal', 'Learn the Hollow Inn pie')).assigned)
    .toBe(45);
  expect((await envelope(NEXT_WEEK, 'project', 'Aurelia Luxe rebrand')).assigned).toBe(1200);

  const confirm = page.locator('.plan-confirm');
  await expect(confirm).toBeVisible();
  await expect(confirm.locator('.plan-confirm-row')).toHaveCount(3);
  await expect(confirm).toContainText('Aurelia Luxe rebrand: 20h to 10h');
  await expect(confirm.getByRole('button', { name: 'Scale selected' })).toBeDisabled();
  await shot(page, 'mode-confirm-light');

  // Confirm one ceiling: only that one is scaled; the others still ask.
  await confirm.getByLabel(/Aurelia Luxe rebrand/).check();
  await confirm.getByRole('button', { name: 'Scale selected' }).click();
  await expect
    .poll(async () => (await envelope(NEXT_WEEK, 'project', 'Aurelia Luxe rebrand')).assigned)
    .toBe(600);
  expect((await envelope(NEXT_WEEK, 'project', 'Holiday campaign pitch')).assigned).toBe(480);
  await expect(confirm.locator('.plan-confirm-row')).toHaveCount(2);

  // Declining leaves the rest at their standing targets.
  await confirm.getByRole('button', { name: 'Leave them standing' }).click();
  await expect(confirm).toBeHidden();
  expect((await envelope(NEXT_WEEK, 'project', 'Holiday campaign pitch')).assigned).toBe(480);

  // Back to normal restores everything, the confirmed ceiling included.
  await bar.getByRole('button', { name: 'Normal' }).click();
  await expect
    .poll(async () => (await envelope(NEXT_WEEK, 'project', 'Aurelia Luxe rebrand')).assigned)
    .toBe(1200);
  expect((await envelope(NEXT_WEEK, 'goal', 'Learn the Hollow Inn pie')).assigned).toBe(90);
});

test('week mode: a finished week refuses with the server reason', async ({ page }) => {
  await openWeek(page, LAST_WEEK);
  const bar = page.locator('.plan-bar');
  await expect(bar).toHaveClass(/plan-finished/);
  await expect(bar.getByRole('button', { name: 'Lock the week' })).toHaveCount(0);
  // No snooze controls on a finished week.
  await expect(page.locator('.rail-action')).toHaveCount(0);

  await bar.getByRole('button', { name: 'Light' }).click();
  await expect(page.locator('.toast', { hasText: `the week of ${LAST_WEEK} is over` })).toBeVisible();
  await expect(bar.getByRole('button', { name: 'Normal' })).toHaveAttribute('aria-pressed', 'true');
  const plan = await weekPlan(LAST_WEEK);
  expect(plan.mode).toBe('normal');
});

test('snooze from the rail: asks 0 this week, visibly distinct, and comes back', async ({ page }) => {
  await openWeek(page, THIS_WEEK);
  const row = page.locator('.rail-row', { hasText: 'Learn the Hollow Inn pie' });
  await expect(row).toBeVisible();
  await expect(row).not.toHaveClass(/rail-snoozed/);

  await row.hover();
  await row.getByRole('button', { name: /^Snooze/ }).click();
  await expect(row).toHaveClass(/rail-snoozed/);
  await expect(row.locator('.rail-note')).toHaveText('asks 0 this week');
  await expect(row.getByRole('button', { name: /^Unsnooze/ })).toBeVisible();
  const snoozed = await envelope(THIS_WEEK, 'goal', 'Learn the Hollow Inn pie');
  expect(snoozed.funding).toBe('snoozed');
  expect(snoozed.needed_minutes).toBe(0);
  await shot(page, 'snoozed-light');

  // Same state in the dark theme: still marked, still readable.
  await setTheme(page, 'dark');
  await expect(row).toHaveClass(/rail-snoozed/);
  await expect(row.locator('.rail-note')).toBeVisible();
  expect(await backgroundOf(page, '.rail')).not.toBe('rgb(255, 255, 255)');
  await shot(page, 'snoozed-dark');
  await setTheme(page, 'light');

  await row.getByRole('button', { name: /^Unsnooze/ }).click();
  await expect(row).not.toHaveClass(/rail-snoozed/);
  expect((await envelope(THIS_WEEK, 'goal', 'Learn the Hollow Inn pie')).funding).not.toBe('snoozed');

  // The project that was already snoozed in the demo reads the same way.
  const ops = page.locator('.rail-row', { hasText: 'Agency ops' });
  await expect(ops).toHaveClass(/rail-snoozed/);
  await expect(ops.locator('.rail-note')).toHaveText('asks 0 this week');
});

test('task-less block: from the picker, labelled with the project', async ({ page }) => {
  await openWeek(page, NEXT_WEEK);
  const body = page.locator('.timeline-day .timeline-body').nth(3);
  const box = (await body.boundingBox())!;
  await page.mouse.click(box.x + box.width / 2, box.y + 330);
  const picker = page.locator('.place-picker');
  await expect(picker).toBeVisible();
  await expect(picker.locator('.place-picker-group', { hasText: 'Project blocks' })).toBeVisible();

  await picker.getByLabel('Filter').fill('pitch');
  await picker.locator('.place-picker-row', { hasText: 'Holiday campaign pitch' }).click();

  await expect
    .poll(() => findBlock(NEXT_WEEK, (p) => p.project_id === 'pitch' && p.task_id === null), {
      timeout: 10_000,
    })
    .not.toBeNull();
  const block = (await findBlock(NEXT_WEEK, (p) => p.project_id === 'pitch' && p.task_id === null))!;
  expect(block.goal_id).toBeNull();
  expect(block.notes).toBe('Holiday campaign pitch');
  expect(block.duration_minutes).toBe(60);
  expect(new Date(block.start_at).getMinutes() % 15).toBe(0);
  await expect(
    page.locator('.timeline-block', { hasText: 'Holiday campaign pitch' }).first(),
  ).toBeVisible();
  await expect(page.locator('.toast', { hasText: 'Placed a Holiday campaign pitch block' })).toBeVisible();
});

test('task-less block: dragging a project row off the rail', async ({ page }) => {
  await openWeek(page, NEXT_WEEK);
  const row = page.locator('.rail-row', { hasText: 'Aurelia Luxe rebrand' });
  await expect(row).toHaveClass(/rail-draggable/);
  const before = await countBlocks(NEXT_WEEK, 'luxe');

  const from = (await row.locator('.rail-name').boundingBox())!;
  const target = page.locator('.timeline-day .timeline-body').nth(1);
  const to = (await target.boundingBox())!;
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(to.x + to.width / 2, to.y + 380, { steps: 8 });
  await page.mouse.move(to.x + to.width / 2, to.y + 420, { steps: 4 });
  await page.mouse.up();

  await expect.poll(() => countBlocks(NEXT_WEEK, 'luxe'), { timeout: 10_000 }).toBe(before + 1);
  await expect(page.locator('.toast', { hasText: 'Placed a Aurelia Luxe rebrand block' })).toBeVisible();
  // The drop must not also open the empty-slot picker.
  await expect(page.locator('.place-picker')).toBeHidden();
});

test('kept week: lock state and the plain "set out to do, did" lines', async ({ page }) => {
  await openWeek(page, THIS_WEEK);
  const bar = page.locator('.plan-bar');
  await expect(bar.locator('.plan-lock')).toHaveText('Not locked');
  await expect(bar.locator('.plan-kept')).toContainText('kept so far');

  await bar.getByRole('button', { name: 'Lock the week' }).click();
  await expect(bar.locator('.plan-lock')).toHaveText('Locked');
  await expect(bar.getByRole('button', { name: 'Lock the week' })).toHaveCount(0);
  expect((await weekPlan(THIS_WEEK)).locked_at).toBeTruthy();

  await bar.getByRole('button', { name: 'Detail' }).click();
  const lines = bar.locator('.plan-line');
  await expect(lines.first()).toBeVisible();
  const text = (await lines.allTextContents()).join('\n');
  expect(text).toMatch(/Aurelia Luxe rebrand Set a limit of 16h, did [\d.]+h\./);
  expect(text).toMatch(/Learn the Hollow Inn pie Set out to do 1\.5h, did [\d.]+h\./);
  // The envelope snoozed in the demo is listed as snoozed, not missed.
  expect(text).toMatch(/Agency ops Snoozed this week\./);
  // Plain text only: no badge or score elements in the bar.
  await expect(bar.locator('.badge, .count-badge, svg, img')).toHaveCount(0);
  await shot(page, 'kept-week-light');

  await setTheme(page, 'dark');
  await expect(bar.locator('.plan-kept')).toBeVisible();
  expect(await backgroundOf(page, '.plan-bar')).not.toBe('rgb(255, 255, 255)');
  await shot(page, 'kept-week-dark');
  await setTheme(page, 'light');
  expect(await backgroundOf(page, '.plan-bar')).toBe('rgb(255, 255, 255)');

  // A finished week reads as a closed record.
  await openWeek(page, LAST_WEEK);
  await expect(bar.locator('.plan-lock')).toHaveText('Never locked');
  await expect(bar.locator('.plan-kept')).toContainText(/Week (kept|not kept)|Nothing had a target/);
  await shot(page, 'finished-week-light');
});

// ---- helpers ----

async function openWeek(page: Page, week: string) {
  await page.addInitScript(() => {
    try {
      if (!localStorage.getItem('calendrome-theme')) localStorage.setItem('calendrome-theme', 'light');
    } catch {
      // storage blocked: the default theme applies
    }
  });
  await page.goto(`${BASE}/#/?week=${week}`);
  await page.reload();
  await page.getByRole('button', { name: 'All', exact: true }).click();
  await expect(page.locator('.plan-bar')).toBeVisible();
  await expect(page.locator('.timeline-container')).toBeVisible();
}

async function setTheme(page: Page, theme: 'light' | 'dark') {
  await page.evaluate((t) => {
    document.documentElement.dataset.theme = t;
  }, theme);
}

function backgroundOf(page: Page, selector: string): Promise<string> {
  return page.locator(selector).first().evaluate((el) => getComputedStyle(el).backgroundColor);
}

async function shot(page: Page, name: string) {
  if (!SHOTS) return;
  await page.screenshot({ path: join(SHOTS, `${name}.png`) });
}

interface EnvelopeRow {
  envelope_type: string;
  title: string;
  assigned: number | null;
  funding: string;
  needed_minutes: number;
}

async function envelope(week: string, type: string, title: string): Promise<EnvelopeRow> {
  const res = await fetch(`${BASE}/api/envelopes?week=${week}`);
  const body = (await res.json()) as { envelopes: EnvelopeRow[] };
  const row = body.envelopes.find((e) => e.envelope_type === type && e.title === title);
  if (!row) throw new Error(`no ${type} envelope titled ${title}`);
  return row;
}

async function weekPlan(week: string): Promise<{ mode: string; locked_at: string | null }> {
  const res = await fetch(`${BASE}/api/week-plan?week=${week}`);
  return (await res.json()) as { mode: string; locked_at: string | null };
}

interface BlockRow {
  time_entry_id: number;
  task_id: number | null;
  goal_id: number | null;
  project_id: string | null;
  notes: string | null;
  start_at: string;
  duration_minutes: number;
}

async function blocks(week: string): Promise<BlockRow[]> {
  const res = await fetch(`${BASE}/api/week?start=${week}`);
  return ((await res.json()) as { placements: BlockRow[] }).placements;
}

async function findBlock(week: string, match: (p: BlockRow) => boolean): Promise<BlockRow | null> {
  return (await blocks(week)).find(match) ?? null;
}

async function countBlocks(week: string, projectId: string): Promise<number> {
  return (await blocks(week)).filter((p) => p.project_id === projectId && p.task_id === null && p.goal_id === null)
    .length;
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
