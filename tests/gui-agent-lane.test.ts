import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { placeTask } from '../src/placement.js';
import { confirmTimeEntry } from '../src/time-entry.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';
import { recordAgentRun, finishAgentRun, handBackAgentRun } from '../src/agent-runs.js';
import { buildWeekPayload } from '../src/gui/week-data.js';
import { buildAgentLane, runState } from '../src/gui/agent-lane.js';
import { buildDays, filterWeekData } from '../src/gui/app/lib/weekdays.js';
import { CHIP_PX, fedStates, fedTag, laneLabel, layoutLane } from '../src/gui/app/lib/agent-lane.js';
import { TIMELINE_HEIGHT } from '../src/gui/app/lib/geometry.js';
import type { AgentLaneItem, WeekPayload } from '../src/gui/app/types.js';

/**
 * The week view's agent lane (docs/ai-track.md): agent placements and
 * runs ride in their own payload field and lane, never in the human
 * placements or the day's human hours.
 */

const WEEK = '2026-07-13'; // Monday
const NOW = '2026-07-15T12:00:00Z';

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

async function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
  createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', category_id: 'personal' });
  const calendar = new FakeCalendarClient();
  const human = createTask(db, { project_id: 'acme', title: 'Write report', duration_minutes: 60 });
  const block = await placeTask(db, calendar, { task_id: human.id, start: '2026-07-16T14:00:00Z' });
  const mk = (title: string, project_id = 'acme') =>
    createTask(db, { project_id, title, duration_minutes: 60, actor: 'agent' });
  return { db, calendar, human, block, mk };
}

describe('buildAgentLane', () => {
  it('derives queued / running / review / reviewed / failed and carries the feeds link', async () => {
    const { db, calendar, block, mk } = await setup();
    const queued = mk('Queued work');
    await placeTask(db, calendar, { task_id: queued.id, start: '2026-07-16T10:00:00Z', feeds_time_entry_id: block.time_entry_id });

    const running = mk('Running work');
    const pr = await placeTask(db, calendar, { task_id: running.id, start: '2026-07-15T11:00:00Z' });
    recordAgentRun(db, { task_id: running.id, time_entry_id: pr.time_entry_id, started_at: '2026-07-15T11:05:00Z' });

    const review = mk('Needs a look');
    const pv = await placeTask(db, calendar, { task_id: review.id, start: '2026-07-14T02:00:00Z' });
    const rv = recordAgentRun(db, { task_id: review.id, time_entry_id: pv.time_entry_id, started_at: '2026-07-14T02:00:00Z', finished_at: '2026-07-14T02:30:00Z' });
    await handBackAgentRun(db, calendar, { run_id: rv.id });

    const reviewed = mk('Already reviewed');
    const pd = await placeTask(db, calendar, { task_id: reviewed.id, start: '2026-07-13T02:00:00Z' });
    const rd = recordAgentRun(db, { task_id: reviewed.id, time_entry_id: pd.time_entry_id, started_at: '2026-07-13T02:00:00Z', finished_at: '2026-07-13T02:30:00Z', review_needed: false });
    expect(rd.review_needed).toBe(false);

    const failed = mk('Broke');
    const run = recordAgentRun(db, { task_id: failed.id, time_entry_id: null, started_at: '2026-07-15T03:00:00Z' });
    finishAgentRun(db, run.id, { status: 'failed', finished_at: '2026-07-15T03:02:00Z', summary: 'Unblock: needs a token.' });

    const lane = buildAgentLane(db, '2026-07-12', '2026-07-20');
    const byTitle = Object.fromEntries(lane.map((i) => [i.title, i]));
    expect(byTitle['Queued work']).toMatchObject({
      state: 'queued',
      run_id: null,
      minutes: 60,
      feeds_time_entry_id: block.time_entry_id,
      feeds_title: 'Write report',
      feeds_start_at: '2026-07-16T14:00:00Z',
    });
    expect(byTitle['Running work'].state).toBe('running');
    expect(byTitle['Needs a look'].state).toBe('review');
    expect(byTitle['Already reviewed'].state).toBe('reviewed');
    // A run with no placement renders at its own wall-clock, at least 15 minutes tall.
    expect(byTitle['Broke']).toMatchObject({
      key: `r-${run.id}`,
      state: 'failed',
      start_at: '2026-07-15T03:00:00Z',
      end_at: '2026-07-15T03:15:00Z',
      minutes: 2,
      summary: 'Unblock: needs a token.',
    });
    expect(lane.map((i) => i.start_at)).toEqual([...lane.map((i) => i.start_at)].sort());
  });

  it('runState maps run status and review_open', () => {
    expect(runState({ status: 'running', review_open: false })).toBe('running');
    expect(runState({ status: 'cancelled', review_open: true })).toBe('failed');
    expect(runState({ status: 'succeeded', review_open: 1 })).toBe('review');
    expect(runState({ status: 'succeeded', review_open: 0 })).toBe('reviewed');
  });
});

describe('week payload and day buckets', () => {
  it('keeps agent placements out of placements and human hours, and in the lane', async () => {
    const { db, calendar, block, mk } = await setup();
    const agent = mk('Prep notes');
    await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-16T10:00:00Z', feeds_time_entry_id: block.time_entry_id });
    const personal = mk('Home chores', 'home');
    await placeTask(db, calendar, { task_id: personal.id, start: '2026-07-17T10:00:00Z' });

    const payload = buildWeekPayload(db, WEEK) as unknown as WeekPayload;
    expect(payload.placements.map((p) => p.task_title)).toEqual(['Write report']);
    expect(payload.agent_lane!.map((i) => i.title)).toEqual(['Prep notes', 'Home chores']);

    const days = buildDays(payload, WEEK);
    const thu = days.find((d) => d.date === '2026-07-16')!;
    expect(thu.totalMin).toBe(60); // the human block only
    expect(thu.agentMin).toBe(60);
    expect(thu.agent.map((i) => i.title)).toEqual(['Prep notes']);

    // The work view hides personal agent work like any personal block.
    const meta = { acme: { category_id: 'work' }, home: { category_id: 'personal' } } as never;
    const work = filterWeekData(payload, 'work', meta);
    expect(work.agent_lane!.map((i) => i.title)).toEqual(['Prep notes']);

    // Confirming the fed block does not touch the lane item.
    confirmTimeEntry(db, block.time_entry_id, {});
    const again = buildWeekPayload(db, WEEK) as unknown as WeekPayload;
    expect(again.agent_lane![0].feeds_time_entry_id).toBe(block.time_entry_id);
  });
});

describe('lane geometry and labels', () => {
  const item = (over: Partial<AgentLaneItem>): AgentLaneItem => ({
    key: 'p-1', time_entry_id: 1, run_id: null, task_id: 1, title: 'Work', project_id: 'acme',
    start_at: '2026-07-15T10:00:00', end_at: '2026-07-15T11:00:00', minutes: 60, state: 'queued',
    agent: null, summary: null, feeds_time_entry_id: null, feeds_start_at: null, feeds_title: null,
    ...over,
  });

  it('places in-hours work by time and stacks out-of-hours work as chips', () => {
    // Local-time timestamps: geometry reads the viewer's local clock.
    const boxes = layoutLane([
      item({ key: 'a', start_at: '2026-07-15T01:00:00', end_at: '2026-07-15T02:00:00' }),
      item({ key: 'b', start_at: '2026-07-15T03:00:00', end_at: '2026-07-15T03:30:00' }),
      item({ key: 'c', start_at: '2026-07-15T09:00:00', end_at: '2026-07-15T10:30:00' }),
      item({ key: 'd', start_at: '2026-07-15T23:00:00', end_at: '2026-07-15T23:30:00' }),
      item({ key: 'e', start_at: '2026-07-15T06:30:00', end_at: '2026-07-15T08:00:00' }),
    ]);
    const k = Object.fromEntries(boxes.map((b) => [b.item.key, b]));
    expect(k.a).toMatchObject({ chip: 'early', top: 2, height: CHIP_PX });
    expect(k.b).toMatchObject({ chip: 'early', top: 2 + CHIP_PX + 2 });
    expect(k.c).toMatchObject({ chip: null, top: 120, height: 90 });
    expect(k.d).toMatchObject({ chip: 'late', top: TIMELINE_HEIGHT - (CHIP_PX + 2) });
    expect(k.e).toMatchObject({ chip: null, top: 0, height: 60 }); // clipped at 7a
  });

  it('fed blocks show the most urgent state feeding them', () => {
    const fed = fedStates([
      item({ key: 'a', feeds_time_entry_id: 9, state: 'reviewed' }),
      item({ key: 'b', feeds_time_entry_id: 9, state: 'failed' }),
      item({ key: 'c', feeds_time_entry_id: 7, state: 'running' }),
      item({ key: 'd' }),
    ]);
    expect([...fed.entries()]).toEqual([[9, 'failed'], [7, 'running']]);
    expect(fedTag('failed')).toEqual({ text: '▲ agent failed', tone: 'failed' });
    expect(fedTag('queued').tone).toBe('waiting');
    expect(fedTag('review')).toEqual({ text: '◆ from agent', tone: 'done' });
  });

  it('labels say it is agent time and name the fed block', () => {
    const label = laneLabel(
      item({ state: 'review', feeds_time_entry_id: 3, feeds_title: 'Client call', feeds_start_at: '2026-07-16T14:00:00', agent: 'local-tick' }),
      (iso) => iso.slice(11, 16),
    );
    expect(label).toBe(
      'Done, needs review: Work\n10:00 to 11:00 (agent time, not your hours)\nFeeds: Client call at 14:00\nAgent: local-tick',
    );
  });
});
