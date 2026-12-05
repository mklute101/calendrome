import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { placeTask } from '../src/placement.js';
import { confirmTimeEntry, skipTimeEntry } from '../src/time-entry.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';
import { getProjectBudget } from '../src/budgets.js';
import { recordAgentRun, handBackAgentRun, listAgentRuns, buildAgentRunsPayload } from '../src/agent-runs.js';
import { buildTools } from '../src/mcp/tools/index.js';

/**
 * Feeds link (docs/ai-track.md): an agent task's placement can name the
 * human block it prepares for. The hand-back attaches results to that
 * block, and the block is the review.
 */

const NOW = '2026-07-15T08:00:00Z';

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

async function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME', weekly_budget_minutes: 600 });
  const calendar = new FakeCalendarClient();
  const human = createTask(db, { project_id: 'acme', title: 'Client call prep', duration_minutes: 60 });
  const agent = createTask(db, {
    project_id: 'acme',
    title: 'Summarize open tickets',
    duration_minutes: 60,
    actor: 'agent',
  });
  const block = await placeTask(db, calendar, { task_id: human.id, start: '2026-07-16T14:00:00Z' });
  return { db, calendar, human, agent, block };
}

const entry = (db: any, id: number) =>
  db.prepare('SELECT * FROM time_entry WHERE id = ?').get(id) as {
    notes: string | null;
    feeds_time_entry_id: number | null;
    source: string;
  };

describe('place_task feeds_time_entry_id', () => {
  it('stores the link on the agent placement and validates the target', async () => {
    const { db, calendar, human, agent, block } = await setup();
    const placed = await placeTask(db, calendar, {
      task_id: agent.id,
      start: '2026-07-16T02:00:00Z',
      feeds_time_entry_id: block.time_entry_id,
    });
    expect(entry(db, placed.time_entry_id)).toMatchObject({
      source: 'agent_placement',
      feeds_time_entry_id: block.time_entry_id,
    });

    // Only agent tasks feed; only into an existing, pending, human block.
    await expect(
      placeTask(db, calendar, { task_id: human.id, start: '2026-07-17T14:00:00Z', feeds_time_entry_id: block.time_entry_id }),
    ).rejects.toThrow(/for agent tasks/);
    await expect(
      placeTask(db, calendar, { task_id: agent.id, start: '2026-07-17T02:00:00Z', feeds_time_entry_id: 9999 }),
    ).rejects.toThrow(/not found/);
    await expect(
      placeTask(db, calendar, { task_id: agent.id, start: '2026-07-17T02:00:00Z', feeds_time_entry_id: placed.time_entry_id }),
    ).rejects.toThrow(/agent placement/);
    confirmTimeEntry(db, block.time_entry_id, {});
    await expect(
      placeTask(db, calendar, { task_id: agent.id, start: '2026-07-17T02:00:00Z', feeds_time_entry_id: block.time_entry_id }),
    ).rejects.toThrow(/already CONFIRMED/);
  });

  it('is exposed on the place_task MCP tool', async () => {
    const { db, calendar, agent, block } = await setup();
    const tool = buildTools(db, { calendar }).find((t) => t.name === 'place_task')!;
    expect(Object.keys((tool.inputSchema as any).properties)).toContain('feeds_time_entry_id');
    const out = (await tool.handler({
      task_id: agent.id,
      start: '2026-07-16T02:00:00Z',
      feeds_time_entry_id: block.time_entry_id,
    })) as { time_entry_id: number };
    expect(entry(db, out.time_entry_id).feeds_time_entry_id).toBe(block.time_entry_id);
  });
});

describe('hand-back with a fed block', () => {
  it('attaches results to the fed block, creates no review task, and confirming the block closes the loop', async () => {
    const { db, calendar, agent, block } = await setup();
    const placed = await placeTask(db, calendar, {
      task_id: agent.id,
      start: '2026-07-15T02:00:00Z',
      feeds_time_entry_id: block.time_entry_id,
    });
    const run = recordAgentRun(db, {
      task_id: agent.id,
      time_entry_id: placed.time_entry_id,
      started_at: '2026-07-15T02:00:00Z',
      finished_at: '2026-07-15T02:40:00Z',
      summary: 'Seven tickets open; two need a decision.',
    });
    expect(run.feeds_time_entry_id).toBe(block.time_entry_id);
    const budgetBefore = getProjectBudget(db, 'acme', '2026-07-13');

    const result = await handBackAgentRun(db, calendar, { run_id: run.id });
    expect(result.review_task).toBeNull();
    expect(result.review_placement).toBeNull();
    expect(result.fed_block).toEqual({
      time_entry_id: block.time_entry_id,
      start_at: '2026-07-16T14:00:00Z',
      end_at: '2026-07-16T15:00:00Z',
    });
    expect(result.note).toMatch(/attached to the block it feeds/);
    expect(result.run.handed_back_at).not.toBeNull();
    expect(result.agent_task.status).toBe('COMPLETE');

    const fed = entry(db, block.time_entry_id);
    expect(fed.notes).toContain('Prepared by agent task: Summarize open tickets');
    expect(fed.notes).toContain('Seven tickets open; two need a decision.');
    // No new human time: the fed block was already in the budget.
    expect(getProjectBudget(db, 'acme', '2026-07-13')).toEqual(budgetBefore);

    await expect(handBackAgentRun(db, calendar, { run_id: run.id })).rejects.toThrow(/already handed back/);

    let [row] = listAgentRuns(db, { task_id: agent.id });
    expect(row).toMatchObject({
      review_open: true,
      feeds_start_at: '2026-07-16T14:00:00Z',
      feeds_status: 'UNCONFIRMED',
      feeds_title: 'Client call prep',
      placement_start_at: '2026-07-15T02:00:00Z',
    });
    expect(buildAgentRunsPayload(db).counts.review_open).toBe(1);
    confirmTimeEntry(db, block.time_entry_id, { actual_minutes: 60 });
    [row] = listAgentRuns(db, { task_id: agent.id });
    expect(row.review_open).toBe(false);
    expect(buildAgentRunsPayload(db).counts.review_open).toBe(0);
  });

  it('with review_at, still places a separate review and also attaches to the fed block', async () => {
    const { db, calendar, agent, block } = await setup();
    await placeTask(db, calendar, {
      task_id: agent.id,
      start: '2026-07-15T02:00:00Z',
      feeds_time_entry_id: block.time_entry_id,
    });
    const run = recordAgentRun(db, { task_id: agent.id, started_at: '2026-07-15T02:00:00Z', finished_at: '2026-07-15T02:30:00Z' });
    const result = await handBackAgentRun(db, calendar, { run_id: run.id, review_at: '2026-07-15T13:00:00Z' });
    expect(result.review_task).not.toBeNull();
    expect(result.review_placement?.start_at).toBe('2026-07-15T13:00:00Z');
    expect(result.fed_block?.time_entry_id).toBe(block.time_entry_id);
    expect(result.note).toBeNull();
    expect(entry(db, block.time_entry_id).notes).toContain(`Agent run #${run.id}`);
  });

  it('falls back to an unplaced review task with a note when the fed block is gone', async () => {
    const { db, calendar, agent, block } = await setup();
    await placeTask(db, calendar, {
      task_id: agent.id,
      start: '2026-07-15T02:00:00Z',
      feeds_time_entry_id: block.time_entry_id,
    });
    const run = recordAgentRun(db, { task_id: agent.id, started_at: '2026-07-15T02:00:00Z', finished_at: '2026-07-15T02:30:00Z' });
    skipTimeEntry(db, block.time_entry_id); // ON DELETE SET NULL clears the link
    const result = await handBackAgentRun(db, calendar, { run_id: run.id });
    expect(result.fed_block).toBeNull();
    expect(result.review_task?.status).toBe('NEW');
    expect(result.note).toMatch(/is unplaced; place it with place_task/);
  });
});

describe('hand-back without a fed block', () => {
  it('keeps the review task unplaced and says so', async () => {
    const { db, calendar, agent } = await setup();
    const run = recordAgentRun(db, { task_id: agent.id, started_at: '2026-07-15T02:00:00Z', finished_at: '2026-07-15T02:30:00Z' });
    expect(run.feeds_time_entry_id).toBeNull();
    const result = await handBackAgentRun(db, calendar, { run_id: run.id });
    expect(result.fed_block).toBeNull();
    expect(result.review_placement).toBeNull();
    expect(result.review_task?.title).toBe('Review: Summarize open tickets');
    expect(result.note).toBe(
      `Review task #${result.review_task!.id} is unplaced; place it with place_task or it waits in the task panel.`,
    );
  });
});
