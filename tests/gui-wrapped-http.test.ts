import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { Server } from 'node:http';
import { openDatabase } from '../src/db/connection.js';
import { migrate } from '../src/db/migrate.js';
import { createProject } from '../src/projects.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { FakeCalendarClient } from '../src/calendar/index.js';
import { createApp } from '../src/gui/server.js';

/** `/api/wrapped`: year parsing, default year from the clock, category filter. */
describe('GET /api/wrapped', () => {
  let dir: string;
  let server: Server;
  let base: string;

  beforeAll(async () => {
    process.env.CALENDROME_NOW = '2026-12-02T15:00:00Z';
    dir = mkdtempSync(join(tmpdir(), 'calendrome-wrapped-http-'));
    const dbPath = join(dir, 'calendrome.db');
    const db = openDatabase(dbPath);
    migrate(db);
    createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
    createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', category_id: 'personal' });
    insertTimeEntry(db, { project_id: 'acme', start_at: '2026-05-04T09:00:00Z', end_at: '2026-05-04T11:00:00Z', status: 'CONFIRMED', confirmed_at: '2026-05-04T11:00:00Z', source: 'manual' });
    insertTimeEntry(db, { project_id: 'home', start_at: '2026-05-09T09:00:00Z', end_at: '2026-05-09T10:00:00Z', status: 'CONFIRMED', confirmed_at: '2026-05-09T10:00:00Z', source: 'manual' });
    db.close();
    const app = createApp(dbPath, new FakeCalendarClient());
    await new Promise<void>((resolve) => {
      server = app.listen(0, '127.0.0.1', () => resolve());
    });
    const addr = server.address();
    if (addr === null || typeof addr === 'string') throw new Error('no port');
    base = `http://127.0.0.1:${addr.port}`;
  });

  afterAll(async () => {
    delete process.env.CALENDROME_NOW;
    await new Promise((resolve) => server.close(resolve));
    rmSync(dir, { recursive: true, force: true });
  });

  const json = (r: Response): Promise<any> => r.json() as Promise<any>;

  it('defaults the year from the clock and accepts an explicit one', async () => {
    const def = await json(await fetch(`${base}/api/wrapped`));
    expect(def.year).toBe(2026);
    expect(def.totals.work_minutes).toBe(180);
    expect(def.deck).toContain('top_projects');
    const prior = await json(await fetch(`${base}/api/wrapped?year=2025`));
    expect(prior.year).toBe(2025);
    expect(prior.deck).toEqual(['intro', 'outro']);
  });

  it('filters by category and rejects a non-integer year', async () => {
    const work = await json(await fetch(`${base}/api/wrapped?category=work`));
    expect(work.category_id).toBe('work');
    expect(work.totals.work_minutes).toBe(120);
    const bad = await fetch(`${base}/api/wrapped?year=abc`);
    expect(bad.status).toBe(400);
    expect((await json(bad)).error).toMatch(/year/);
    const far = await fetch(`${base}/api/wrapped?year=1900`);
    expect(far.status).toBe(400);
  });
});
