#!/usr/bin/env node
// Say "10 hours max that week" (#234) through the MCP tools, on a scratch
// copy of the demo database. Avery is away the week of Nov 2; the
// question is asked on Friday Oct 16, the demo's "today".
//
//   npm run build && node demo/play-week-limit.mjs
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const load = (rel) => import(pathToFileURL(join(ROOT, 'dist', 'src', rel)).href);
const { callTool } = await load('mcp/call-tool.js');
const { LocalCalendarClient } = await load('calendar/index.js');

process.env.CALENDROME_NOW = '2026-10-16T12:45:00Z';
const AWAY = '2026-11-02';
const dir = mkdtempSync(join(tmpdir(), 'calendrome-limit-'));
const calendar = new LocalCalendarClient();

async function scene(title, { tasks = [], meetingHours = 0 }) {
  const path = join(dir, `${title.replace(/\W+/g, '-')}.db`);
  copyFileSync(join(ROOT, 'demo', 'calendrome-demo.db'), path);
  const call = async (name, args) => {
    const res = await callTool(path, calendar, name, args);
    if (res.isError) throw new Error(`${name}: ${res.content[0].text}`);
    return JSON.parse(res.content[0].text);
  };
  for (const [i, { placed, ...t }] of tasks.entries()) {
    const { task } = await call('create_task', { project_id: 'luxe', ...t });
    if (placed) await call('place_task', { task_id: task.id, start: `2026-11-0${3 + i}T15:00:00Z` });
  }
  if (meetingHours) {
    await call('sync_calendar_events', {
      events: [{ id: 'away-sync', calendar_id: 'work', summary: 'Aurelia Luxe sync', is_meeting: true,
        start: '2026-11-04T14:00:00Z', end: new Date(Date.parse('2026-11-04T14:00:00Z') + meetingHours * 3_600_000).toISOString() }],
    });
  }
  const plan = await call('set_week_limit', { week_start: AWAY, minutes: 600 });
  console.log(`\n${title}\n${plan.lines.map((l) => `  ${l}`).join('\n')}`);
  // Two weeks earlier, at the ordinary Monday planning session.
  const { coming_up } = await call('check_week_plan', { week_start: '2026-10-19' });
  const first = coming_up[0].do_this_week.map((d) => `${d.title} (${d.minutes / 60}h)`).join(', ');
  console.log(`  [planning the week of Oct 19] do this week: ${first || 'nothing'}`);
}

try {
  await scene('Nothing in the way', {});
  await scene('A deadline while away, one the week after, and loose ends', {
    meetingHours: 1,
    tasks: [
      { title: 'Guidelines v2', duration_minutes: 480, due: '2026-11-05' },
      { title: 'Launch budget', duration_minutes: 300, due: '2026-11-12' },
      { title: 'Client Q&A', duration_minutes: 120, priority: 'HIGH', placed: true },
      { title: 'Archive old files', duration_minutes: 180, placed: true },
    ],
  });
  await scene('Too much due', {
    tasks: [
      { title: 'Full brand book', duration_minutes: 2700, due: '2026-11-05' },
      { title: 'Packaging specs', duration_minutes: 900, due: '2026-11-06' },
    ],
  });
  await scene('Meetings alone break it', { meetingHours: 12 });
} finally {
  rmSync(dir, { recursive: true, force: true });
}
