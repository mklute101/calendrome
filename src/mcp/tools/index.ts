/**
 * MCP tool registry.
 *
 * `buildTools(db, options?)` returns the full array of `ToolDescriptor`
 * objects exposed by the MCP server. Each entry has `{ name, description,
 * inputSchema, handler }`; the `name` is the public API. Tools are grouped
 * by domain (projects, tasks, inbox, habits, budgets, layout, timesheet,
 * calendar, categories, availability) — the boundaries follow the modules
 * under `src/`.
 *
 * Adding a tool: append an object literal to the returned array, then
 * update the expected-surface check in `tests/mcp-tools.test.ts`. To make
 * the new tool show up on the GUI /docs page, write a JSDoc block
 * above the object literal — see `create_task` for the canonical
 * shape (summary, `@example`, `@see`).
 */
import type { DB } from '../../db/connection.js';
import { toDayRange } from '../../day-range.js';
import { guiStart, guiStop, guiStatus } from '../../gui/launcher.js';
import {
  createProject,
  listProjects,
  updateProject,
  getProject,
} from '../../projects.js';
import {
  createTaskGuarded,
  updateTask,
  listTasks,
  searchTasks,
  setTaskStatus,
  getTask,
  type CreateTaskGuardedInput,
} from '../../tasks.js';
import { completeTask, logTime } from '../../time-log.js';
import { listDueAgentTasks } from '../../agent-tasks.js';
import {
  recordAgentRun,
  finishAgentRun,
  handBackAgentRun,
  listAgentRuns,
  type AgentRunStatus,
} from '../../agent-runs.js';
import {
  confirmTimeEntry,
  skipTimeEntry,
  habitInstanceIdOf,
  listPendingReview,
  insertTimeEntry,
  deleteTimeEntry,
} from '../../time-entry.js';
import {
  inboxAdd,
  inboxList,
  inboxNext,
  inboxProcess,
} from '../../inbox.js';
import {
  createHabit,
  listHabits,
  generateHabitInstances,
  placeHabitInstance,
  unplaceHabitInstance,
  editHabit,
  retireHabit,
  deleteHabit,
  moveEntryRespectingHabit,
  completeHabitInstance,
  skipHabitInstance,
} from '../../habits.js';
import { getProjectBudget, getAllBudgets } from '../../budgets.js';
import {
  createGoal,
  listGoals,
  updateGoal,
  deactivateGoal,
  getGoal,
  goalProgress,
} from '../../goals.js';
import {
  assignHours,
  pullHours,
  listMoves,
  getEnvelopes,
  type EnvelopeType,
} from '../../assignments.js';
import {
  currentLocalWeekMonday,
  createCategory,
  listCategories,
  updateCategory,
  type CategoryWindow,
} from '../../categories.js';
import { computeWeekSupply, notePlacedEntry } from '../../supply.js';
import { checkWeekPlan } from '../../week-check.js';
import { planLimitedWeek } from '../../week-limit.js';
import { saveWeekLimit } from '../../week-limit-store.js';
import { buildWeekInsights } from '../../insights.js';
import { buildWrapped, defaultWrappedYear } from '../../wrapped.js';
import {
  createAvailabilityOverride,
  listAvailabilityOverrides,
  deleteAvailabilityOverride,
  clearAvailabilityOverrides,
} from '../../availability.js';
import { HarvestClient } from '../../harvest/client.js';
import {
  addMeetingProjectMapping,
  listMeetingProjectMappings,
  deleteMeetingProjectMapping,
} from '../../meeting-mappings.js';
import {
  placeTask,
  unplaceTask,
  placeGoalBlock,
  placeEnvelopeBlock,
} from '../../placement.js';
import { proposeWeekLayout } from '../../layout.js';
import {
  getDayShape,
  getLayoutConfig,
  getLayoutPreferences,
  listDayShapes,
  listLayoutPreferences,
  setDayShape,
  setLayoutConfig,
  setLayoutPreferences,
} from '../../layout-prefs.js';
import {
  applyWeekMode,
  currentEnvelopeWeekMonday,
  getKeptWeeks,
  getModeFactors,
  getWeekPlan,
  getWeekSummary,
  lockWeekIntent,
  setModeFactors,
  setStandingTarget,
  snoozeEnvelope,
  unsnoozeEnvelope,
  type WeekMode,
} from '../../week-plan.js';
import { listTargetHistory } from '../../standing-assignments.js';
import { harvestPushTimesheet } from '../../harvest/push.js';
import {
  exportTimesheet,
  getTimesheetSummary,
} from '../../timesheet.js';
import { stubCalendar, type CalendarClient } from '../../calendar/index.js';
import {
  syncCalendarEvents,
  listCalendarEvents,
  type CalendarEventInput,
} from '../../calendar-sync.js';
import { runHealthChecks } from '../../health/checks.js';
import { TASK_PLACEMENT_SOURCES_SQL } from '../../time-entry-sources.js';

export interface ToolDescriptor {
  name: string;
  description: string;
  inputSchema: Record<string, unknown>;
  handler: (args: any) => Promise<any>;
}

export interface BuildToolsOptions {
  calendar?: CalendarClient;
}

function requireString(args: any, key: string): string {
  const v = args?.[key];
  if (typeof v !== 'string' || v.length === 0) {
    throw new Error(`missing required string field: ${key}`);
  }
  return v;
}

function requireNumber(args: any, key: string): number {
  const v = args?.[key];
  if (typeof v !== 'number' || Number.isNaN(v)) {
    throw new Error(`missing required number field: ${key}`);
  }
  return v;
}

export function buildTools(
  db: DB,
  options: BuildToolsOptions = {},
): ToolDescriptor[] {
  const calendar = options.calendar ?? stubCalendar;

  return [
    // -------- projects --------
    {
      name: 'create_project',
      description:
        'Create a project with calendar mapping and a standing weekly assignment (weekly_budget_minutes, ' +
        "stored as the project's standing assignments row; null/omitted = uncapped). " +
        "category_id defaults to 'work'.",
      inputSchema: {
        type: 'object',
        required: ['id', 'name', 'prefix'],
        properties: {
          id: { type: 'string' },
          name: { type: 'string' },
          prefix: { type: 'string' },
          calendar_id: { type: ['string', 'null'] },
          color: { type: ['string', 'null'] },
          weekly_budget_minutes: { type: ['integer', 'null'] },
          harvest_project_id: { type: ['integer', 'null'] },
          harvest_task_id: { type: ['integer', 'null'] },
          category_id: { type: ['string', 'null'] },
          target_direction: {
            type: 'string',
            enum: ['ceiling', 'floor'],
            description:
              "'ceiling' (default) is a cap; 'floor' is an umbrella target that " +
              "rolls up its goals' and habits' time.",
          },
          billable: { type: 'boolean' },
        },
      },
      async handler(args) {
        const project = createProject(db, {
          target_direction: args.target_direction ?? undefined,
          billable: args.billable ?? undefined,
          id: requireString(args, 'id'),
          name: requireString(args, 'name'),
          prefix: requireString(args, 'prefix'),
          calendar_id: args.calendar_id ?? null,
          color: args.color ?? null,
          weekly_budget_minutes: args.weekly_budget_minutes ?? null,
          harvest_project_id: args.harvest_project_id ?? null,
          harvest_task_id: args.harvest_task_id ?? null,
          category_id: args.category_id ?? null,
        });
        return { project };
      },
    },
    {
      name: 'list_projects',
      description:
        'List projects. Pass category_id (string or array of strings) to ' +
        'filter — e.g. category_id="work" for the screen-share view.',
      inputSchema: {
        type: 'object',
        properties: {
          active: { type: 'boolean' },
          category_id: {
            oneOf: [
              { type: 'string' },
              { type: 'array', items: { type: 'string' } },
            ],
          },
        },
      },
      async handler(args) {
        return {
          projects: listProjects(db, {
            active: args?.active,
            category_id: args?.category_id,
          }),
        };
      },
    },
    {
      name: 'update_project',
      description:
        'Update project settings. weekly_budget_minutes sets the standing weekly assignment ' +
        '(every week without an assign_hours row); null removes the cap.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: {
          id: { type: 'string' },
          name: { type: 'string' },
          prefix: { type: 'string' },
          weekly_budget_minutes: { type: ['integer', 'null'] },
          calendar_id: { type: ['string', 'null'] },
          color: { type: ['string', 'null'] },
          harvest_project_id: { type: ['integer', 'null'] },
          harvest_task_id: { type: ['integer', 'null'] },
          category_id: { type: ['string', 'null'] },
          active: { type: 'integer' },
          target_direction: { type: 'string', enum: ['ceiling', 'floor'] },
          billable: { type: 'boolean' },
        },
      },
      async handler(args) {
        const { id, ...patch } = args;
        return { project: updateProject(db, requireString(args, 'id'), patch) };
      },
    },

    // -------- tasks --------
    /**
     * Create a task in a project.
     *
     * Tasks are the primary unit of work. A new task starts as an
     * unscheduled item; use `place_task` to put it on the calendar
     * with an actual time. `duration_minutes` is the planned size,
     * not the time spent — actual time is tracked via `log_time`
     * (retroactive) or `place_task` (forward-scheduled), both of which
     * write rows to `time_entry`.
     *
     * Resolve before create (#218): the result carries
     * `similar_open_tasks` — open tasks in the same project that share
     * a Jira key (`ACME-42`, in title or notes) or meaningful title
     * words — and the call is refused when an open task in the project
     * already carries the same Jira key, unless `allow_duplicate: true`.
     * The error names that task; place it instead. Continuing work,
     * reviews, sub-steps and follow-ups on the same ticket are more
     * placements of the existing task, not a new one.
     *
     * @example
     * create_task({
     *   project_id: 'acme',
     *   title: 'ACME-42: Review feed PR',
     *   duration_minutes: 60,
     *   priority: 'HIGH'
     * })
     *
     * @see place_task, update_task, log_time, search_tasks, list_tasks
     */
    {
      name: 'create_task',
      description:
        'Create a task in a project. Resolve before create: look for an ' +
        "existing open task first (today's placements, same Jira key via " +
        'search_tasks, open tasks in the project via list_tasks, then habits ' +
        'and goals) and place that instead. Returns `similar_open_tasks` ' +
        '(open tasks in the project sharing a Jira key or title words). ' +
        'Refused when an open task in the project already carries the same ' +
        'Jira key, unless allow_duplicate is true; the error names the task ' +
        'to place. A new task is justified only for a different Jira key, a ' +
        'genuinely new errand, or a one-off client ask.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'title'],
        properties: {
          project_id: { type: 'string' },
          title: {
            type: 'string',
            description:
              'Include the Jira key when there is one ("ACME-42: Fix login") ' +
              'so the duplicate guard can see it.',
          },
          notes: { type: ['string', 'null'] },
          priority: { type: 'string' },
          duration_minutes: { type: 'integer' },
          due: { type: ['string', 'null'] },
          snooze_until: { type: ['string', 'null'] },
          actor: {
            type: 'string',
            enum: ['human', 'agent'],
            description: "Who executes it (#36 prototype): 'human' (default) or 'agent'.",
          },
          allow_duplicate: {
            type: 'boolean',
            description:
              'Create even though an open task in this project already carries ' +
              'the same Jira key. Only for genuinely separate work; default false.',
          },
        },
      },
      async handler(args) {
        const input: CreateTaskGuardedInput = {
          project_id: requireString(args, 'project_id'),
          title: requireString(args, 'title'),
          notes: args.notes ?? null,
          priority: args.priority,
          duration_minutes: args.duration_minutes,
          due: args.due ?? null,
          snooze_until: args.snooze_until ?? null,
          actor: args.actor,
          allow_duplicate: args.allow_duplicate === true,
        };
        return createTaskGuarded(db, input);
      },
    },
    /**
     * Update task fields by id.
     *
     * Patch-style: only the fields you pass are changed. Pass `null`
     * to explicitly clear a nullable field (notes, due, snooze_until).
     * Use this for backfilling notes after-the-fact, adjusting a
     * planned duration, or moving a `due` date.
     *
     * @example
     * update_task({ id: 17, duration_minutes: 390, notes: 'Trimmed Mon block' })
     *
     * @see create_task, place_task, complete_task
     */
    {
      name: 'update_task',
      description: 'Update task fields',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: {
          id: { type: 'integer' },
          title: { type: 'string' },
          notes: { type: ['string', 'null'] },
          priority: { type: 'string' },
          duration_minutes: { type: 'integer' },
          due: { type: ['string', 'null'] },
          snooze_until: { type: ['string', 'null'] },
          actor: { type: 'string', enum: ['human', 'agent'] },
        },
      },
      async handler(args) {
        const { id, ...patch } = args;
        return { task: updateTask(db, requireNumber(args, 'id'), patch) };
      },
    },
    {
      name: 'list_tasks',
      description: 'List tasks with filters',
      inputSchema: {
        type: 'object',
        properties: {
          project_id: { type: 'string' },
          status: { type: 'string' },
          due_before: { type: 'string' },
          actor: { type: 'string', enum: ['human', 'agent'] },
        },
      },
      async handler(args) {
        return { tasks: listTasks(db, args ?? {}) };
      },
    },
    /**
     * Agent tasks that are due: `actor = 'agent'`, still live, with an
     * UNCONFIRMED placement starting in the window (#36, #43
     * prototype). The read a runtime polls — a `/loop` tick, a
     * SessionStart backfill, or a scheduler — to learn what to run.
     * Calendrome never executes anything itself; confirming or
     * skipping the placement is what takes a task off the next poll.
     *
     * @example
     * list_due_agent_tasks({})                         // due up to now
     * list_due_agent_tasks({ since: '2026-07-13T00:00:00Z' })
     *
     * @see create_task, place_task, confirm_placement, skip_placement
     */
    {
      name: 'list_due_agent_tasks',
      description:
        "Agent tasks (actor = 'agent', status NEW/SCHEDULED/IN_PROGRESS) whose " +
        'UNCONFIRMED placement starts at or before `until` (default now) and, ' +
        'when given, at or after `since`. Oldest first, each with its ' +
        'placement time_entry_id/start_at/end_at. Read-only; the caller ' +
        'runs the work and confirms the placement.',
      inputSchema: {
        type: 'object',
        properties: {
          since: { type: 'string', description: 'ISO timestamp, inclusive lower bound on placement start.' },
          until: { type: 'string', description: 'ISO timestamp, inclusive upper bound on placement start. Default: now.' },
        },
      },
      async handler(args) {
        return { tasks: listDueAgentTasks(db, { since: args?.since, until: args?.until }) };
      },
    },
    // -------- agent runs (prototype, docs/ai-track.md) --------
    /**
     * Record an agent run against an agent-runnable task (#36, #43
     * prototype). Either a live run (`status: 'running'`; close it with
     * `finish_agent_run`) or a finished one recorded after the fact
     * (`finished_at` given, status defaults to `succeeded`). Agent
     * wall-clock stays on the run row — it never becomes a time_entry,
     * so it cannot consume the human's hours. A terminal run appends
     * its block (summary, outputs, notes) to the task's notes and to
     * the UNCONFIRMED placement that triggered it, so results read
     * from the task and the placed block themselves.
     *
     * @example
     * record_agent_run({
     *   task_id: 42, agent: 'overnight/bugs',
     *   started_at: '2026-07-14T02:00:00Z', finished_at: '2026-07-14T03:10:00Z',
     *   summary: 'Fixed 3 of 4 reported bugs; the 4th needs a product call.',
     *   outputs: [{ kind: 'branch', ref: 'overnight/bugs' }, { kind: 'file', ref: 'REVIEW.md' }]
     * })
     *
     * @see finish_agent_run, hand_back_agent_run, list_agent_runs, list_due_agent_tasks
     */
    {
      name: 'record_agent_run',
      description:
        "Record an agent run on an agent-runnable task (actor = 'agent'): " +
        'status running|succeeded|failed|cancelled (default succeeded when ' +
        'finished_at is given, else running), wall-clock, summary, outputs ' +
        '[{kind, ref, label?}] and notes. A terminal run appends its block to ' +
        'the task notes and the triggering placement. Agent time is recorded ' +
        'on the run only, never as a time_entry.',
      inputSchema: {
        type: 'object',
        required: ['task_id'],
        properties: {
          task_id: { type: 'integer' },
          agent: { type: ['string', 'null'], description: "Which runtime ran it, e.g. 'claude-code', 'overnight/bugs'." },
          status: { type: 'string', enum: ['running', 'succeeded', 'failed', 'cancelled'] },
          started_at: { type: 'string', description: 'ISO timestamp; default now.' },
          finished_at: { type: ['string', 'null'], description: 'ISO timestamp; default now for a terminal status.' },
          time_entry_id: {
            type: ['integer', 'null'],
            description: "The placement that triggered the run; default: the task's latest placement.",
          },
          summary: { type: ['string', 'null'] },
          outputs: {
            type: 'array',
            items: {
              type: 'object',
              required: ['kind', 'ref'],
              properties: {
                kind: { type: 'string', description: 'branch | file | url | pr | ...' },
                ref: { type: 'string' },
                label: { type: 'string' },
              },
            },
          },
          notes: { type: ['string', 'null'] },
          review_needed: { type: 'boolean', description: 'Default true.' },
          feeds_time_entry_id: {
            type: ['integer', 'null'],
            description: "The human block the run prepares for; default: the triggering placement's feeds link.",
          },
        },
      },
      async handler(args) {
        return {
          run: recordAgentRun(db, {
            task_id: requireNumber(args, 'task_id'),
            agent: args.agent ?? null,
            status: args.status as AgentRunStatus | undefined,
            started_at: args.started_at,
            finished_at: args.finished_at ?? undefined,
            time_entry_id: args.time_entry_id,
            summary: args.summary ?? null,
            outputs: args.outputs,
            notes: args.notes ?? null,
            review_needed: args.review_needed,
            feeds_time_entry_id: args.feeds_time_entry_id,
          }),
        };
      },
    },
    /**
     * Close a running agent run with its result. Outputs replace the
     * recorded list; notes are appended. Appends the run block to the
     * task notes and the triggering placement.
     *
     * @example
     * finish_agent_run({ id: 7, status: 'succeeded', summary: 'Tests green, PR drafted.',
     *                    outputs: [{ kind: 'pr', ref: 'https://example.invalid/pr/1' }] })
     *
     * @see record_agent_run, hand_back_agent_run
     */
    {
      name: 'finish_agent_run',
      description:
        'Finish a running agent run: status succeeded|failed|cancelled, ' +
        'finished_at (default now), summary, outputs (replace), notes (append).',
      inputSchema: {
        type: 'object',
        required: ['id', 'status'],
        properties: {
          id: { type: 'integer' },
          status: { type: 'string', enum: ['succeeded', 'failed', 'cancelled'] },
          finished_at: { type: 'string' },
          summary: { type: ['string', 'null'] },
          outputs: {
            type: 'array',
            items: {
              type: 'object',
              required: ['kind', 'ref'],
              properties: { kind: { type: 'string' }, ref: { type: 'string' }, label: { type: 'string' } },
            },
          },
          notes: { type: ['string', 'null'] },
          review_needed: { type: 'boolean' },
        },
      },
      async handler(args) {
        return {
          run: finishAgentRun(db, requireNumber(args, 'id'), {
            status: requireString(args, 'status') as Exclude<AgentRunStatus, 'running'>,
            finished_at: args.finished_at,
            summary: args.summary,
            outputs: args.outputs,
            notes: args.notes,
            review_needed: args.review_needed,
          }),
        };
      },
    },
    /**
     * Hand a finished run back to the human. When the run feeds a
     * human block (`place_task { feeds_time_entry_id }` on the agent
     * task), the results are appended to that block's notes and the
     * block is the review: no review task unless `review_at` is given,
     * and confirming the block closes `review_open`. Otherwise creates
     * a review task (actor human, same project, depends_on the agent
     * task, notes = the run block) and places it at `review_at` when
     * given — through `place_task`, so it lands in the human's budget
     * like any other block; without `review_at` it stays unplaced and
     * the result's `note` says so. By default completes the agent task.
     * One hand-back per run; completing the review task closes the
     * loop (`review_open` goes false in list_agent_runs).
     *
     * @example
     * hand_back_agent_run({ run_id: 7, review_at: '2026-07-14T09:00:00Z', review_minutes: 45 })
     *
     * @see record_agent_run, finish_agent_run, list_agent_runs, complete_task
     */
    {
      name: 'hand_back_agent_run',
      description:
        'Hand a finished agent run back to the human. If the run feeds a human ' +
        'block, attach the results to that block (it is the review; no review ' +
        'task unless review_at is given). Otherwise create the review task (same ' +
        'project, actor human, depends_on the agent task, notes carry the ' +
        'results), place it at review_at when given (review_minutes, default ' +
        '30) or leave it unplaced with a note. Completes the agent task ' +
        '(complete_agent_task, default true).',
      inputSchema: {
        type: 'object',
        required: ['run_id'],
        properties: {
          run_id: { type: 'integer' },
          review_title: { type: 'string' },
          review_minutes: { type: 'integer' },
          review_at: { type: 'string', description: 'ISO start for the review placement.' },
          review_priority: { type: 'string' },
          complete_agent_task: { type: 'boolean' },
        },
      },
      async handler(args) {
        return handBackAgentRun(db, calendar, {
          run_id: requireNumber(args, 'run_id'),
          review_title: args.review_title,
          review_minutes: args.review_minutes,
          review_at: args.review_at,
          review_priority: args.review_priority,
          complete_agent_task: args.complete_agent_task,
        });
      },
    },
    /**
     * Agent runs with their task, project and review state, newest
     * first. `review_open: true` is the morning-brief read: finished
     * runs the human still owes a look (handed back or not, review
     * task not yet COMPLETE). Same read as `GET /api/agent-runs`.
     *
     * @example
     * list_agent_runs({ review_open: true })
     *
     * @see record_agent_run, hand_back_agent_run, list_due_agent_tasks
     */
    {
      name: 'list_agent_runs',
      description:
        'List agent runs newest first with task title, project, review task ' +
        'status and review placement. Filters: task_id, status, review_open ' +
        '(true = finished runs the human still has to look at), limit (50).',
      inputSchema: {
        type: 'object',
        properties: {
          task_id: { type: 'integer' },
          status: { type: 'string', enum: ['running', 'succeeded', 'failed', 'cancelled'] },
          review_open: { type: 'boolean' },
          limit: { type: 'integer' },
        },
      },
      async handler(args) {
        return {
          runs: listAgentRuns(db, {
            task_id: args?.task_id,
            status: args?.status,
            review_open: args?.review_open,
            limit: args?.limit,
          }),
        };
      },
    },
    {
      name: 'search_tasks',
      description: 'Full-text search task titles and notes',
      inputSchema: {
        type: 'object',
        required: ['query'],
        properties: { query: { type: 'string' } },
      },
      async handler(args) {
        return { tasks: searchTasks(db, requireString(args, 'query')) };
      },
    },
    {
      name: 'complete_task',
      description:
        'Complete a task. Clears any still-upcoming UNCONFIRMED ' +
        'placements (and their calendar events) so finished work never ' +
        'lingers as a pending future block; already-started placements ' +
        'stay for the EOD review.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        return { task: await completeTask(db, calendar, requireNumber(args, 'id')) };
      },
    },
    /**
     * Retroactively log a CONFIRMED time_entry for work that already happened.
     *
     * The primary entry point for time tracking alongside `place_task`
     * (forward-scheduled placement). `log_time` covers meetings, ad-hoc
     * work, end-of-week timesheet reconciliation — anything off the
     * calendar.
     *
     * Validates ISO 8601 timestamps, `stopped_at > started_at`, and
     * neither more than 24h in the future. Leaves `tasks.status` alone —
     * call `complete_task` separately if appropriate.
     *
     * @example
     * log_time({ task_id: 17, started_at: '2026-05-04T09:00:00-05:00',
     *            stopped_at: '2026-05-04T12:00:00-05:00', notes: 'sprint planning' })
     *
     * @see place_task, complete_task, get_timesheet_summary
     */
    {
      name: 'log_time',
      description: 'Retroactively log a CONFIRMED time_entry for completed work',
      inputSchema: {
        type: 'object',
        required: ['started_at', 'stopped_at'],
        properties: {
          task_id: { type: 'integer' },
          project_id: { type: 'string' },
          goal_id: {
            type: 'integer',
            description: "Count this time toward a goal's bucket (#106).",
          },
          started_at: { type: 'string' },
          stopped_at: { type: 'string' },
          notes: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        const taskId = args.task_id === undefined || args.task_id === null
          ? undefined
          : Number(args.task_id);
        const projectId = args.project_id === undefined || args.project_id === null
          ? undefined
          : String(args.project_id);
        const goalId = args.goal_id === undefined || args.goal_id === null
          ? undefined
          : Number(args.goal_id);
        const entry = logTime(db, {
          task_id: taskId,
          project_id: projectId,
          goal_id: goalId,
          started_at: requireString(args, 'started_at'),
          stopped_at: requireString(args, 'stopped_at'),
          notes: (args.notes as string | null | undefined) ?? null,
        });
        return {
          entry,
          task: entry.task_id !== null ? getTask(db, entry.task_id) : null,
        };
      },
    },

    // -------- inbox --------
    {
      name: 'inbox_add',
      description: 'Quick-capture an item to the inbox',
      inputSchema: {
        type: 'object',
        required: ['title'],
        properties: {
          title: { type: 'string' },
          notes: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          item: inboxAdd(db, {
            title: requireString(args, 'title'),
            notes: args.notes ?? null,
          }),
        };
      },
    },
    {
      name: 'inbox_list',
      description: 'List unprocessed inbox items',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return { items: inboxList(db) };
      },
    },
    {
      name: 'inbox_next',
      description: 'Get the next unprocessed inbox item',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return { item: inboxNext(db) };
      },
    },
    {
      name: 'inbox_process',
      description: 'Convert an inbox item into a task in a project',
      inputSchema: {
        type: 'object',
        required: ['id', 'project_id'],
        properties: {
          id: { type: 'integer' },
          project_id: { type: 'string' },
        },
      },
      async handler(args) {
        return {
          task: inboxProcess(
            db,
            requireNumber(args, 'id'),
            requireString(args, 'project_id'),
          ),
        };
      },
    },

    // -------- habits --------
    {
      name: 'create_habit',
      description:
        'Create a recurring habit time block. Frequency is exactly one of ' +
        'days_of_week (fixed days, e.g. "1,3,5") or times_per_week ' +
        '(N-per-week target, any days). timezone is the IANA zone the ' +
        "habit's instances and weekly score follow; it defaults to the " +
        "project's category timezone (#146) and must be a valid IANA name.",
      inputSchema: {
        type: 'object',
        required: ['project_id', 'title', 'duration_minutes', 'start_time'],
        properties: {
          project_id: { type: 'string' },
          title: { type: 'string' },
          duration_minutes: { type: 'integer' },
          days_of_week: { type: 'string' },
          times_per_week: { type: 'integer' },
          start_time: { type: 'string' },
          timezone: { type: 'string' },
          notes: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          habit: createHabit(db, {
            project_id: requireString(args, 'project_id'),
            title: requireString(args, 'title'),
            duration_minutes: requireNumber(args, 'duration_minutes'),
            days_of_week: args.days_of_week,
            times_per_week: args.times_per_week,
            start_time: requireString(args, 'start_time'),
            timezone: args.timezone,
            notes: args.notes ?? null,
          }),
        };
      },
    },
    {
      name: 'list_habits',
      description: 'List habit templates',
      inputSchema: {
        type: 'object',
        properties: { active: { type: 'boolean' } },
      },
      async handler(args) {
        return { habits: listHabits(db, { active: args?.active }) };
      },
    },
    {
      name: 'generate_habit_instances',
      description: 'Materialize habit_instances rows for a date range',
      inputSchema: {
        type: 'object',
        required: ['habit_id', 'from', 'to'],
        properties: {
          habit_id: { type: 'integer' },
          from: { type: 'string' },
          to: { type: 'string' },
        },
      },
      async handler(args) {
        return {
          instances: generateHabitInstances(
            db,
            requireNumber(args, 'habit_id'),
            requireString(args, 'from'),
            requireString(args, 'to'),
          ),
        };
      },
    },
    {
      name: 'complete_habit_instance',
      description: 'Mark a habit instance complete',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        return {
          instance: completeHabitInstance(db, requireNumber(args, 'id')),
        };
      },
    },
    {
      name: 'skip_habit_instance',
      description: 'Mark a habit instance skipped',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        return { instance: skipHabitInstance(db, requireNumber(args, 'id')) };
      },
    },

    /**
     * Put one habit instance on the calendar at a specific time (#138).
     *
     * For the off-schedule case: a skipped Monday made up on Tuesday,
     * or a 3x/week session dropped onto Saturday of a week not yet
     * filled. Placement is allowed only while the habit's local week
     * is under target (PLANNED + COMPLETE instances below
     * the weekly target; a skip frees a slot). Duration is the habit's
     * instance duration. Any time is valid — out-of-window placements
     * return an informational note, never a refusal.
     *
     * @example
     * place_habit_instance({ habit_id: 4, start: '2026-07-21T18:00:00-05:00' })
     *
     * @see skip_habit_instance, move_placement, list_habits
     */
    {
      name: 'place_habit_instance',
      description:
        'Place one habit instance at a specific time, off its generated ' +
        "schedule. Allowed only while the habit's local week is under " +
        'target (PLANNED + COMPLETE < target; skipping frees a slot). ' +
        'An N-per-week habit can be placed into a week not yet filled; ' +
        'a fixed-days week counts its listed days. Out-of-window ' +
        'placements just work and return a note.',
      inputSchema: {
        type: 'object',
        required: ['habit_id', 'start'],
        properties: {
          habit_id: { type: 'integer' },
          start: { type: 'string' },
        },
      },
      async handler(args) {
        const result = placeHabitInstance(
          db,
          requireNumber(args, 'habit_id'),
          requireString(args, 'start'),
        );
        const note = notePlacedEntry(db, result.entry.id);
        return note ? { ...result, note } : result;
      },
    },
    /**
     * Undo a habit placement (#138): delete a PLANNED instance that
     * was placed by hand (place_habit_instance), with its unconfirmed
     * entry. Generated instances are skipped (skip_habit_instance),
     * not unplaced.
     *
     * @example
     * unplace_habit_instance({ id: 57 })
     *
     * @see place_habit_instance, skip_habit_instance
     */
    {
      name: 'unplace_habit_instance',
      description:
        'Delete a hand-placed PLANNED habit instance and its entry (undo of ' +
        'place_habit_instance). Generated instances must be skipped instead.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        return unplaceHabitInstance(db, requireNumber(args, 'id'));
      },
    },
    /**
     * Edit a habit and carry the change into its future (#131).
     *
     * Future PLANNED instances with an unconfirmed entry follow the
     * edit: new title/project/duration apply to them; a new start_time
     * or timezone moves the ones still on their generated slot (ones
     * the user moved, resized or placed keep their time; none is moved
     * into the past); a frequency change (days_of_week /
     * times_per_week; setting one clears the other) removes the
     * following ones and re-materializes future slots only.
     * Past, confirmed, completed and skipped rows are never touched.
     *
     * @example
     * update_habit({ habit_id: 4, start_time: '18:00' })
     *
     * @see create_habit, retire_habit, delete_habit
     */
    {
      name: 'update_habit',
      description:
        'Edit a habit (title, notes, duration_minutes, start_time, ' +
        'days_of_week | times_per_week, timezone, project_id). Future ' +
        'unconfirmed generated instances follow the new schedule (never ' +
        'into the past); placed or moved ones keep their time. Past, ' +
        'confirmed and completed rows are untouched. Retired habits ' +
        'cannot be edited.',
      inputSchema: {
        type: 'object',
        required: ['habit_id'],
        properties: {
          habit_id: { type: 'integer' },
          title: { type: 'string' },
          notes: { type: ['string', 'null'] },
          duration_minutes: { type: 'integer' },
          start_time: { type: 'string' },
          days_of_week: { type: 'string' },
          times_per_week: { type: 'integer' },
          timezone: { type: 'string' },
          project_id: { type: 'string' },
        },
      },
      async handler(args) {
        return {
          habit: editHabit(db, requireNumber(args, 'habit_id'), {
            title: args.title,
            notes: args.notes,
            duration_minutes: args.duration_minutes,
            start_time: args.start_time,
            days_of_week: args.days_of_week,
            times_per_week: args.times_per_week,
            timezone: args.timezone,
            project_id: args.project_id,
          }),
        };
      },
    },
    /**
     * Retire a habit (#131): it stops generating, and its future
     * PLANNED instances with unconfirmed entries are removed. Completed
     * and skipped instances, past ones awaiting review, and every
     * confirmed entry stay as history; its assignment rows stay
     * readable and can still be released (pull_hours out of it,
     * assign_hours null), but new minutes into it error.
     *
     * @example
     * retire_habit({ habit_id: 4 })
     *
     * @see delete_habit, update_habit, list_habits
     */
    {
      name: 'retire_habit',
      description:
        'Retire a habit: active=0, future planned instances (and their ' +
        'unconfirmed entries) removed; completed/skipped/confirmed history kept.',
      inputSchema: {
        type: 'object',
        required: ['habit_id'],
        properties: { habit_id: { type: 'integer' } },
      },
      async handler(args) {
        return retireHabit(db, requireNumber(args, 'habit_id'));
      },
    },
    /**
     * Hard-delete a habit that has no history (#131) — the duplicate
     * case. Removes the template, all instances, their unconfirmed
     * entries and assignment rows. Refuses, writing nothing, when the
     * habit has any completed instance, confirmed entry or envelope
     * pull; retire those instead.
     *
     * @example
     * delete_habit({ habit_id: 9 })
     *
     * @see retire_habit
     */
    {
      name: 'delete_habit',
      description:
        'Delete a habit with no history (no completed instance, confirmed ' +
        'entry or envelope pull). Otherwise errors and points at retire_habit.',
      inputSchema: {
        type: 'object',
        required: ['habit_id'],
        properties: { habit_id: { type: 'integer' } },
      },
      async handler(args) {
        return deleteHabit(db, requireNumber(args, 'habit_id'));
      },
    },

    // -------- budgets --------
    {
      name: 'get_project_budget',
      description:
        'For a project + week, return assigned/confirmed/scheduled/available/overspent/snoozed. ' +
        "assigned is the week's assign_hours/pull_hours row if any, else the project's standing " +
        'weekly_budget_minutes (same resolution as get_envelopes); null = uncapped, or snoozed when snoozed is true. ' +
        "Goal blocks and habit time do NOT count toward the project's budget: they count toward their own goal/habit " +
        '(see get_envelopes), unless that goal or habit has been deactivated. week_start must be a Monday. ' +
        "week_start is the Monday in the project's category local time (#146).",
      inputSchema: {
        type: 'object',
        required: ['project_id', 'week_start'],
        properties: {
          project_id: { type: 'string' },
          week_start: { type: 'string' },
        },
      },
      async handler(args) {
        return {
          budget: getProjectBudget(
            db,
            requireString(args, 'project_id'),
            requireString(args, 'week_start'),
          ),
        };
      },
    },
    {
      name: 'get_all_budgets',
      description:
        'Get the assigned/confirmed/scheduled/available rollup for every active project for a given week ' +
        '(each row as get_project_budget: goal blocks and habit time count toward their goal/habit, not the project). ' +
        "week_start must be the Monday in each project's category local time (#146).",
      inputSchema: {
        type: 'object',
        required: ['week_start'],
        properties: { week_start: { type: 'string' } },
      },
      async handler(args) {
        return {
          budgets: getAllBudgets(db, requireString(args, 'week_start')),
        };
      },
    },

    // -------- layout & placement --------
    /**
     * Return everything that lives on the calendar in a date range —
     * scheduled tasks (those with a paired placement `time_entry`),
     * habit instances, and synced calendar events — grouped for display.
     *
     * Used by the planner skill to reason about what's already on
     * the calendar before suggesting new placements. `from`/`to`
     * are bucketed to inclusive UTC days — plain dates preferred,
     * ISO timestamps tolerated. The response includes the
     * placement rows themselves (`placements`: time_entry id,
     * start/end, status) so callers can confirm/move/skip without a
     * second lookup.
     *
     * @example
     * get_week_layout({ from: '2026-05-04', to: '2026-05-10' })
     *
     * @see place_task, get_all_budgets
     */
    {
      name: 'get_week_layout',
      description:
        'Tasks + habit instances + calendar events for a date range, grouped by day. ' +
        'A habit instance sits at start_at/end_at; scheduled_start is its original slot.',
      inputSchema: {
        type: 'object',
        required: ['from', 'to'],
        properties: {
          from: {
            type: 'string',
            description:
              'Range start: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          to: {
            type: 'string',
            description:
              'Range end: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          project_id: { type: 'string' },
        },
      },
      async handler(args) {
        const { fromDay: from, toDay: to } = toDayRange(
          requireString(args, 'from'),
          requireString(args, 'to'),
        );
        // A task is "on the calendar" iff it has a paired placement
        // time_entry (UNCONFIRMED = still scheduled, CONFIRMED = done).
        // The time_entry's start_at — not task.due, which is a pure
        // deadline field — says when the task sits in the week (#79).
        const placements = db
          .prepare(
            `SELECT id AS time_entry_id, task_id, start_at, end_at, status
               FROM time_entry
              WHERE source IN ${TASK_PLACEMENT_SOURCES_SQL} AND task_id IS NOT NULL
                AND DATE(start_at) >= ? AND DATE(start_at) <= ?
              ORDER BY start_at`,
          )
          .all(from, to) as {
          time_entry_id: number;
          task_id: number;
          start_at: string;
          end_at: string;
          status: string;
        }[];
        const placedTaskIds = new Set(placements.map((r) => r.task_id));
        const tasks = listTasks(db, {
          project_id: args.project_id,
        }).filter((t) => placedTaskIds.has(t.id));
        const taskIds = new Set(tasks.map((t) => t.id));
        // A moved instance keeps `scheduled_start` as its slot identity;
        // where it sits now is the linked time_entry's span (#235), the
        // same rule the GUI and list_pending_review follow. A skipped
        // instance has no entry and falls back to its slot.
        const habits = db
          .prepare(
            `SELECT hi.*,
                    COALESCE(te.start_at, hi.scheduled_start) AS start_at,
                    COALESCE(te.end_at, hi.scheduled_end)     AS end_at
               FROM habit_instances hi
               JOIN habits ON habits.id = hi.habit_id
               LEFT JOIN time_entry te ON te.id = hi.time_entry_id
              WHERE DATE(COALESCE(te.start_at, hi.scheduled_start)) >= ?
                AND DATE(COALESCE(te.start_at, hi.scheduled_start)) <= ?
                ${args.project_id ? 'AND habits.project_id = ?' : ''}
              ORDER BY start_at`,
          )
          .all(...(args.project_id ? [from, to, args.project_id] : [from, to]));
        // Synced calendar events were always in this tool's contract
        // ("tasks + habit instances + calendar events") but never in
        // its response — which made import gaps invisible from the
        // MCP side (#133). A skill can now reconcile per-day source
        // counts against what actually imported.
        // project_id filter: unassigned events (null project — the
        // normal case for meetings) always pass, mirroring the GUI's
        // filterWeekData convention. A skill filtering to one project
        // must still see the meetings it could collide with.
        const calendarEvents = listCalendarEvents(
          db,
          `${from}T00:00:00Z`,
          `${to}T23:59:59Z`,
        ).filter(
          (e) =>
            !args.project_id ||
            e.project_id === null ||
            e.project_id === args.project_id,
        );
        return {
          tasks,
          habit_instances: habits,
          // Honor the project_id filter: only placements whose task
          // survived the filter above.
          placements: placements.filter((p) => taskIds.has(p.task_id)),
          calendar_events: calendarEvents,
        };
      },
    },
    /**
     * Place a task on the calendar at a specific start time.
     *
     * Creates a calendar event via the configured `CalendarClient`
     * (real Google Calendar in production, the stub in tests) and
     * inserts a paired UNCONFIRMED `time_entry` row that becomes
     * the canonical link between task and event. The event's end
     * is computed from the task's `duration_minutes` and status
     * flips to `SCHEDULED`. The task's `due` is never touched —
     * it is a pure deadline field; the time_entry alone says where
     * the task sits on the calendar (#79).
     *
     * The UNCONFIRMED time_entry is what the day-end review flow
     * operates on — call `confirm_placement` once the work happened
     * (optionally adjusting `actual_minutes`), or `skip_placement`
     * if it didn't.
     *
     * Any time is a valid time: category windows are guidelines, not
     * rules, so placing work on a Tuesday evening needs no
     * `open_time` first — the out-of-window hours count as extra
     * supply automatically. When that happens the response carries a
     * one-line informational `note`; mention it in passing, never
     * ask permission first.
     *
     * @example
     * place_task({ task_id: 17, start: '2026-05-04T07:00:00-05:00' })
     *
     * @see create_task, unplace_task, confirm_placement, skip_placement, move_placement, get_week_layout
     */
    {
      name: 'place_task',
      description:
        'Create a calendar event for a task at a specific time. Any ' +
        'time is valid — category windows are guidelines, not rules; ' +
        'out-of-window placements just work (no open_time needed) and ' +
        'return an informational note. An agent task (actor agent) is ' +
        'placed as agent time, never counted as the human\'s hours; ' +
        'feeds_time_entry_id links it to the human block it prepares for.',
      inputSchema: {
        type: 'object',
        required: ['task_id', 'start'],
        properties: {
          task_id: { type: 'integer' },
          start: { type: 'string' },
          feeds_time_entry_id: {
            type: ['integer', 'null'],
            description:
              "Agent tasks only: the human block (time_entry id) this run prepares for. " +
              'The hand-back attaches results to that block instead of placing a separate review.',
          },
        },
      },
      async handler(args) {
        const result = await placeTask(db, calendar, {
          task_id: requireNumber(args, 'task_id'),
          start: requireString(args, 'start'),
          feeds_time_entry_id: args.feeds_time_entry_id ?? null,
        });
        const note = notePlacedEntry(db, result.time_entry_id);
        return note ? { ...result, note } : result;
      },
    },
    /**
     * Remove a task's calendar event and its paired UNCONFIRMED
     * time_entry, then reset the task to `NEW`.
     *
     * The paired placement `time_entry` is the source of truth for
     * "is this task placed?" — `unplace_task` deletes both the
     * Google Calendar event and that row. Refuses to run if the
     * paired entry is already CONFIRMED (you logged real work
     * against it — use `update_task` instead). Only flips status
     * when the task was actually `SCHEDULED`; IN_PROGRESS and
     * COMPLETE are left alone.
     *
     * @example
     * unplace_task({ task_id: 17 })
     *
     * @see place_task, confirm_placement, skip_placement, move_placement
     */
    {
      name: 'unplace_task',
      description: "Remove a task's calendar event and reset its status",
      inputSchema: {
        type: 'object',
        required: ['task_id'],
        properties: { task_id: { type: 'integer' } },
      },
      async handler(args) {
        const { task } = await unplaceTask(
          db,
          calendar,
          requireNumber(args, 'task_id'),
        );
        return { task };
      },
    },
    /**
     * Confirm that an UNCONFIRMED placement actually happened.
     *
     * Flips a placement `time_entry` from `UNCONFIRMED` to
     * `CONFIRMED` — the gate that lets the row count toward
     * timesheets and Harvest pushes. Idempotent on already-
     * CONFIRMED entries (no-op). Optional overrides:
     *
     * - `actual_minutes`: adjust duration when the work took
     *   longer or shorter than the placed slot. The row's `end_at`
     *   is rewritten to `start_at + actual_minutes`.
     * - `project_id`: reassign to a different project (e.g. the
     *   meeting was for ACME, not GLBX).
     * - `notes`: append context for the timesheet line.
     *
     * @example
     * confirm_placement({ time_entry_id: 91, actual_minutes: 45 })
     *
     * @see place_task, skip_placement, list_pending_review, move_placement
     */
    {
      name: 'confirm_placement',
      description:
        'Flip an UNCONFIRMED time_entry to CONFIRMED. Optional ' +
        'actual_minutes override (when work took longer/shorter than ' +
        'placed), optional project_id reassignment, optional notes.',
      inputSchema: {
        type: 'object',
        required: ['time_entry_id'],
        properties: {
          time_entry_id: { type: 'integer' },
          actual_minutes: { type: 'integer' },
          project_id: { type: 'string' },
          notes: { type: 'string' },
        },
      },
      async handler(args) {
        const timeEntryId = requireNumber(args, 'time_entry_id');
        confirmTimeEntry(db, timeEntryId, {
          actual_minutes: args?.actual_minutes,
          project_id: args?.project_id,
          notes: args?.notes,
        });
        return { confirmed: true, time_entry_id: timeEntryId };
      },
    },
    /**
     * Delete an UNCONFIRMED placement that did not actually happen.
     *
     * The opposite of `confirm_placement`. Removes the
     * `time_entry` row entirely so it never lands in a timesheet.
     * Refuses to delete CONFIRMED entries (use the GUI or a manual
     * SQL fix — losing confirmed hours should be deliberate) and
     * refuses to delete entries from the `gcal-sync` source (those
     * are mirrored from Google Calendar — delete the event there).
     *
     * A habit-sourced entry (one `list_pending_review` reports with
     * `source: "habit"`) is skipped as its habit instance (#178): the
     * instance flips to SKIPPED, the miss stays counted in the weekly
     * meter, and the response names the instance id. One verb
     * reconciles everything the review sweep surfaces.
     *
     * @example
     * skip_placement({ time_entry_id: 91 })
     *
     * @see confirm_placement, list_pending_review, unplace_task, skip_habit_instance
     */
    {
      name: 'skip_placement',
      description:
        'Delete an UNCONFIRMED time_entry (it did not happen). Rejects ' +
        'CONFIRMED entries and gcal-sync sourced entries. A habit entry ' +
        'is skipped as its instance (status SKIPPED).',
      inputSchema: {
        type: 'object',
        required: ['time_entry_id'],
        properties: {
          time_entry_id: { type: 'integer' },
        },
      },
      async handler(args) {
        const timeEntryId = requireNumber(args, 'time_entry_id');
        const habitInstanceId = habitInstanceIdOf(db, timeEntryId);
        skipTimeEntry(db, timeEntryId);
        return {
          skipped: true,
          time_entry_id: timeEntryId,
          ...(habitInstanceId !== null ? { habit_instance_id: habitInstanceId } : {}),
        };
      },
    },
    /**
     * Hard-delete a `time_entry` row to correct bad/duplicate entries.
     *
     * The corrective primitive that pairs with `log_time` — covers
     * mis-attributed entries, bad durations, double-logs, and reclassified
     * work that `confirm_placement` / `skip_placement` cannot fix because
     * they only operate on UNCONFIRMED rows.
     *
     * Refuses entries with `harvest_entry_id` set (already pushed to
     * Harvest) unless `force: true` — pass that flag to delete anyway
     * and accept Harvest desync. `gcal-sync` rows are deletable, but
     * note they reappear on the next `sync_calendar_events` unless
     * the underlying Google Calendar event is also removed.
     *
     * @example
     * delete_time_entry({ id: 142 })
     * delete_time_entry({ id: 142, force: true })
     *
     * @see log_time, skip_placement, confirm_placement, move_placement
     */
    {
      name: 'delete_time_entry',
      description:
        'Hard-delete a time_entry row (corrects mis-logged or duplicate ' +
        'entries). Refuses rows already pushed to Harvest unless force is true.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: {
          id: { type: 'integer' },
          force: { type: 'boolean' },
        },
      },
      async handler(args) {
        const id = requireNumber(args, 'id');
        const force = Boolean(args?.force);
        return deleteTimeEntry(db, id, { force });
      },
    },
    /**
     * List UNCONFIRMED time_entries that need review.
     *
     * The feed the day/week wrap-up flow walks through to confirm
     * or skip each placement. `from`/`to` are day-granular and
     * inclusive: a plain date or an ISO timestamp is bucketed to
     * its UTC day, and every entry on that day is returned — the
     * same range semantics as `get_timesheet_summary`, so the two
     * tools always agree on which rows a range contains. The
     * default range ends today, which includes today's
     * still-upcoming placements. Filters to work-category projects
     * by default so personal placements don't clutter timesheet
     * reconciliation; pass `category: 'personal'` for that category
     * or `category: 'all'` to span every category — the review pass
     * that keeps personal/goal blocks from rotting unconfirmed
     * (#148).
     *
     * @example
     * list_pending_review({ from: '2026-05-04', to: '2026-05-10' })
     *
     * @see confirm_placement, skip_placement, move_placement, get_timesheet_summary
     */
    {
      name: 'list_pending_review',
      description:
        'List UNCONFIRMED time_entries that need confirmation or ' +
        'skip. Defaults to work-category entries only; `category: "all"` ' +
        'spans every category. `from`/`to` are ' +
        'inclusive UTC days (plain date or ISO timestamp). Rows include ' +
        '`task_title`/`goal_title` (null when unlinked) for rendering.',
      inputSchema: {
        type: 'object',
        properties: {
          from: {
            type: 'string',
            description:
              'Range start: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          to: {
            type: 'string',
            description:
              'Range end: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          category: {
            type: 'string',
            description:
              "Category filter: a category id (default 'work'), or 'all' to span every category.",
          },
        },
      },
      async handler(args) {
        return {
          rows: listPendingReview(db, {
            from: args?.from,
            to: args?.to,
            category: args?.category,
          }),
        };
      },
    },
    /**
     * Reschedule an UNCONFIRMED placement to a new time.
     *
     * For when the calendar shifts and a planned slot needs to
     * move before it's confirmed. Preserves the entry's duration
     * by default — pass `new_end_at` to also change the length.
     * Updates the paired Google Calendar event when one exists.
     *
     * Refuses to move:
     * - CONFIRMED entries (real work has been logged — editing
     *   the timestamp would rewrite history)
     * - `gcal-sync` sourced entries (mirrored from Google
     *   Calendar — move the event there)
     * - manual `log_time` entries (no calendar event to update)
     *
     * It never refuses a *time*: windows are guidelines, so moving a
     * work block into the evening just works — the response carries
     * an informational `note` when the new slot is out-of-window.
     *
     * @example
     * move_placement({ time_entry_id: 91, new_start_at: '2026-05-05T14:00:00-05:00' })
     *
     * @see place_task, confirm_placement, skip_placement, list_pending_review
     */
    {
      name: 'move_placement',
      description:
        'Reschedule an UNCONFIRMED placement or habit entry. Preserves ' +
        'duration by default. Any time is valid — out-of-window moves ' +
        'just work and return an informational note. A habit entry ' +
        "moves anywhere within its local Mon-Sun week; leaving the week " +
        'is a skip, not a move (skip it, then place_habit_instance in ' +
        'the other week).',
      inputSchema: {
        type: 'object',
        required: ['time_entry_id', 'new_start_at'],
        properties: {
          time_entry_id: { type: 'integer' },
          new_start_at: { type: 'string' },
          new_end_at: { type: 'string' },
        },
      },
      async handler(args) {
        const id = requireNumber(args, 'time_entry_id');
        moveEntryRespectingHabit(db, id, requireString(args, 'new_start_at'), {
          newEnd: args?.new_end_at,
        });
        const note = notePlacedEntry(db, id);
        return note
          ? { moved: true, time_entry_id: id, note }
          : { moved: true, time_entry_id: id };
      },
    },

    // -------- timesheet --------
    /**
     * Render a timesheet for a date range from CONFIRMED time_entry rows.
     *
     * Reads CONFIRMED placements, manual `log_time` entries, and
     * confirmed gcal-sync rows — UNCONFIRMED entries are never
     * included (use `list_pending_review` to clear them first).
     * `format` is `csv` (default) or `markdown`. `include_totals`
     * appends per-project subtotals and a grand total; markdown
     * always includes totals.
     *
     * `categories` defaults to `["work"]` so personal hours stay
     * out of client timesheets; pass `["personal"]` or both to
     * widen.
     *
     * @example
     * export_timesheet({ from: '2026-05-04', to: '2026-05-10', format: 'markdown' })
     *
     * @see get_timesheet_summary, harvest_push_timesheet, log_time
     */
    {
      name: 'export_timesheet',
      description:
        'Render a timesheet for a date range from CONFIRMED time_entry ' +
        'rows. `format` is "csv" (default) or "markdown". `include_totals` ' +
        'appends per-project subtotals and a grand total row (markdown ' +
        'always includes totals). `categories` filters by project category ' +
        '— defaults to `["work"]` so personal hours stay out of client ' +
        'timesheets; pass `["personal"]` or `["work", "personal"]` to ' +
        'include them.',
      inputSchema: {
        type: 'object',
        required: ['from', 'to'],
        properties: {
          from: {
            type: 'string',
            description:
              'Range start: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          to: {
            type: 'string',
            description:
              'Range end: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          format: { type: 'string', enum: ['csv', 'markdown'] },
          include_totals: { type: 'boolean' },
          categories: {
            type: 'array',
            items: { type: 'string' },
            description: 'Project categories to include. Default ["work"].',
          },
        },
      },
      async handler(args) {
        const format =
          args?.format === 'markdown' ? 'markdown' : 'csv';
        const categories = Array.isArray(args?.categories)
          ? (args!.categories as string[])
          : undefined;
        const rendered = exportTimesheet(
          db,
          requireString(args, 'from'),
          requireString(args, 'to'),
          {
            format,
            includeTotals: args?.include_totals === true,
            categories,
          },
        );
        // Keep the legacy `csv` key on the response for backwards
        // compatibility with any caller that already reads it.
        return { format, [format === 'markdown' ? 'markdown' : 'csv']: rendered };
      },
    },
    /**
     * Structured timesheet data for planner-skill reasoning.
     *
     * Prefer this over `export_timesheet` when a skill needs to
     * reason about the numbers (drift checks, budget rollups,
     * pre-flight Harvest checks) instead of just rendering them.
     * Returns rows plus per-project totals plus a grand total in
     * decimal hours.
     *
     * `categories` defaults to `["work"]`. Pass
     * `include_unconfirmed: true` to surface a separate
     * `unconfirmed` section listing UNCONFIRMED entries in the
     * same range — useful for catching drift before a Harvest
     * push.
     *
     * @example
     * get_timesheet_summary({ from: '2026-05-04', to: '2026-05-10', include_unconfirmed: true })
     *
     * @see export_timesheet, list_pending_review, harvest_push_timesheet
     */
    {
      name: 'get_timesheet_summary',
      description:
        'Structured timesheet data for a date range from CONFIRMED ' +
        'time_entry rows: rows plus per-project totals plus grand total ' +
        '(in hours). Prefer this over export_timesheet when a planner ' +
        'skill needs to reason about the numbers instead of just display ' +
        'them. `categories` filters by project category — defaults to ' +
        '`["work"]`. Pass `include_unconfirmed: true` to surface a ' +
        'separate `unconfirmed` section listing UNCONFIRMED entries in ' +
        'the same range — useful for catching drift before a Harvest push.',
      inputSchema: {
        type: 'object',
        required: ['from', 'to'],
        properties: {
          from: {
            type: 'string',
            description:
              'Range start: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          to: {
            type: 'string',
            description:
              'Range end: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          categories: {
            type: 'array',
            items: { type: 'string' },
            description: 'Project categories to include. Default ["work"].',
          },
          include_unconfirmed: {
            type: 'boolean',
            description:
              'Include UNCONFIRMED entries as a separate section. Default false.',
          },
        },
      },
      async handler(args) {
        const categories = Array.isArray(args?.categories)
          ? (args!.categories as string[])
          : undefined;
        return {
          summary: getTimesheetSummary(
            db,
            requireString(args, 'from'),
            requireString(args, 'to'),
            {
              categories,
              include_unconfirmed: args?.include_unconfirmed === true,
            },
          ),
        };
      },
    },

    // -------- harvest --------
    /**
     * Push CONFIRMED time_entry rows to Harvest for a date range.
     *
     * Requires `HARVEST_TOKEN` and `HARVEST_ACCOUNT_ID` env vars,
     * and per-project `harvest_project_id` + `harvest_task_id`
     * mappings. Skips entries already pushed (`harvest_entry_id`
     * set) so the call is safe to retry.
     *
     * Pre-flight: refuses to push if any UNCONFIRMED entry exists
     * in the range — the planner should run `list_pending_review`
     * and confirm or skip each row first. Pass `force: true` to
     * override (rare; use when an UNCONFIRMED row is intentionally
     * being deferred).
     *
     * `categories` defaults to `["work"]` so personal hours never
     * leak unless explicitly opted in.
     *
     * @example
     * harvest_push_timesheet({ from: '2026-05-04', to: '2026-05-10' })
     *
     * @see get_timesheet_summary, list_pending_review, harvest_list_projects
     */
    {
      name: 'harvest_push_timesheet',
      description:
        'Push CONFIRMED time_entry rows to Harvest for a date range. ' +
        'Requires HARVEST_TOKEN and HARVEST_ACCOUNT_ID env vars. Skips ' +
        'entries already pushed (harvest_entry_id set). Projects must ' +
        'have harvest_project_id and harvest_task_id mapped. ' +
        '`categories` defaults to `["work"]` — personal hours never ' +
        'leak unless explicitly opted in. Refuses to push if any ' +
        'UNCONFIRMED entries exist in the range (the planner should ' +
        'confirm or skip them first); pass `force: true` to override.',
      inputSchema: {
        type: 'object',
        required: ['from', 'to'],
        properties: {
          from: {
            type: 'string',
            description:
              'Range start: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          to: {
            type: 'string',
            description:
              'Range end: YYYY-MM-DD or ISO timestamp, bucketed to its UTC day (inclusive).',
          },
          categories: {
            type: 'array',
            items: { type: 'string' },
            description: 'Project categories to push. Default ["work"].',
          },
          force: {
            type: 'boolean',
            description:
              'Skip the UNCONFIRMED-entry pre-flight check. Default false.',
          },
        },
      },
      async handler(args) {
        const token = process.env.HARVEST_TOKEN;
        const accountId = process.env.HARVEST_ACCOUNT_ID;
        if (!token || !accountId) {
          throw new Error(
            'HARVEST_TOKEN and HARVEST_ACCOUNT_ID env vars must be set',
          );
        }
        const client = new HarvestClient({ token, accountId });
        const categories = Array.isArray(args?.categories)
          ? (args!.categories as string[])
          : undefined;
        return harvestPushTimesheet(
          db,
          client,
          requireString(args, 'from'),
          requireString(args, 'to'),
          {
            categories,
            force: args?.force === true,
          },
        );
      },
    },
    {
      name: 'harvest_list_projects',
      description:
        'List active projects from Harvest. Use this to find ' +
        'harvest_project_id values for mapping to calendrome projects. ' +
        'Requires HARVEST_TOKEN and HARVEST_ACCOUNT_ID env vars.',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        const token = process.env.HARVEST_TOKEN;
        const accountId = process.env.HARVEST_ACCOUNT_ID;
        if (!token || !accountId) {
          throw new Error(
            'HARVEST_TOKEN and HARVEST_ACCOUNT_ID env vars must be set',
          );
        }
        const client = new HarvestClient({ token, accountId });
        const projects = await client.listProjects();
        return { projects };
      },
    },

    // -------- calendar sync --------
    /**
     * Import external calendar events into Calendrome.
     *
     * Upserts each event into the unified `time_entry` table with
     * source `gcal-sync`. Re-sync is idempotent and **preserves
     * confirmation state** — if you already confirmed an event
     * for the timesheet, re-syncing won't kick it back to
     * UNCONFIRMED. Project assignment is matched by uppercase
     * prefix on the event summary (e.g. `[ACME] Sprint planning`).
     *
     * If `window` is provided (#93), the sync is a true mirror for
     * that range: after upserting, UNCONFIRMED gcal-sync rows inside
     * the window that are **not** in the payload are pruned — they
     * were cancelled or rescheduled in Google Calendar. CONFIRMED
     * rows, placements, habits, and manual entries are never touched.
     *
     * Pass the **verbatim `timeMin`/`timeMax` of the calendar fetch**
     * as the window and the whole fetched payload (every page): bounds
     * with a time component prune exactly that range, so prune scope
     * equals fetch scope by construction (#133). Plain-date bounds
     * keep the legacy inclusive-UTC-day buckets. Never sync a slice
     * of the fetch with a window — that deletes everything else in it.
     *
     * Guards (#133): a window with an empty payload is refused unless
     * `allow_empty_prune: true`; a prune deleting more events than
     * max(5, payload size) is refused with the named candidates in
     * `prune_refused` unless `confirm_prune: true`. The result names
     * every pruned event — surface deletions, never swallow them.
     *
     * @example
     * sync_calendar_events({ events: [...], window: { from: '2026-05-04T00:00:00-05:00', to: '2026-05-17T23:59:59-05:00' } })
     *
     * @see list_pending_review, confirm_placement, get_week_layout
     */
    {
      name: 'sync_calendar_events',
      description:
        'Import external calendar events into Calendrome. ' +
        'If window is provided, unconfirmed synced events in that range ' +
        'missing from the payload are pruned (mirror semantics; safe for ' +
        'placements). Pass the verbatim fetch timeMin/timeMax as the ' +
        'window and the full fetched payload. Empty-payload and ' +
        'mass-prune cases are refused without allow_empty_prune / ' +
        'confirm_prune. Result names every pruned event.',
      inputSchema: {
        type: 'object',
        required: ['events'],
        properties: {
          events: {
            type: 'array',
            items: {
              type: 'object',
              required: ['id', 'calendar_id', 'summary', 'start', 'end'],
              properties: {
                id: { type: 'string' },
                calendar_id: { type: 'string' },
                project_id: { type: ['string', 'null'] },
                summary: { type: 'string' },
                start: { type: 'string' },
                end: { type: 'string' },
                is_meeting: { type: 'boolean' },
              },
            },
          },
          window: {
            type: 'object',
            properties: {
              from: { type: 'string' },
              to: { type: 'string' },
            },
            required: ['from', 'to'],
          },
          allow_empty_prune: { type: 'boolean' },
          confirm_prune: { type: 'boolean' },
        },
      },
      async handler(args) {
        const events: CalendarEventInput[] = args.events ?? [];
        return syncCalendarEvents(db, events, args.window, {
          allow_empty_prune: args.allow_empty_prune,
          confirm_prune: args.confirm_prune,
        });
      },
    },

    // -------- meeting → project mappings --------
    /**
     * Add a title-pattern rule that auto-assigns synced calendar
     * events to a project (#35).
     *
     * Recurring Google events have a unique id per instance, so
     * tagging events individually never sticks — the durable
     * identity of a meeting series is its title. Rules apply during
     * `sync_calendar_events` to events without an explicit
     * `project_id`; first rule (by creation order) that matches
     * wins. Matching is case-insensitive; `match` is `contains`
     * (default), `exact`, or `regex` (validated here).
     *
     * @example
     * add_meeting_project_mapping({ pattern: 'Daily Standup', project_id: 'acme' })
     *
     * @see sync_calendar_events, list_meeting_project_mappings, delete_meeting_project_mapping
     */
    {
      name: 'add_meeting_project_mapping',
      description:
        'Add a title-pattern rule that auto-assigns synced calendar events ' +
        'to a project. match: contains (default) | exact | regex, ' +
        'case-insensitive. First matching rule wins during sync.',
      inputSchema: {
        type: 'object',
        required: ['pattern', 'project_id'],
        properties: {
          pattern: { type: 'string' },
          project_id: { type: 'string' },
          match: { type: 'string', enum: ['exact', 'contains', 'regex'] },
        },
      },
      async handler(args) {
        const mapping = addMeetingProjectMapping(db, {
          pattern: requireString(args, 'pattern'),
          project_id: requireString(args, 'project_id'),
          match: args.match,
        });
        return { mapping };
      },
    },
    /**
     * List meeting → project mapping rules in application order.
     *
     * @example
     * list_meeting_project_mappings()
     *
     * @see add_meeting_project_mapping, delete_meeting_project_mapping
     */
    {
      name: 'list_meeting_project_mappings',
      description:
        'List meeting title → project mapping rules in the order they apply.',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return { mappings: listMeetingProjectMappings(db) };
      },
    },
    /**
     * Delete a meeting → project mapping rule by id.
     *
     * Already-synced events keep their assignment; the rule just
     * stops applying to future syncs.
     *
     * @example
     * delete_meeting_project_mapping({ id: 3 })
     *
     * @see add_meeting_project_mapping, list_meeting_project_mappings
     */
    {
      name: 'delete_meeting_project_mapping',
      description: 'Delete a meeting title → project mapping rule by id.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        deleteMeetingProjectMapping(db, requireNumber(args, 'id'));
        return { deleted: true };
      },
    },

    // -------- categories --------
    // Categories drive *when* work happens. Every project belongs to one;
    // each category owns a default scheduling window. Filtering by category
    // is also the screen-share filter — same data, two uses.
    /**
     * List categories ordered by display_order.
     *
     * The seeded set is `work` and `personal`; each row carries a
     * `default_window` describing when projects in that category are
     * normally schedulable (Mon-Fri 9-5 for work, evenings/weekends
     * for personal). The GUI uses this list to render the Work/All
     * toggle.
     *
     * @example
     * list_categories()
     *
     * @see create_category, update_category, list_projects
     */
    {
      name: 'list_categories',
      description: 'List categories ordered by display_order',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return { categories: listCategories(db) };
      },
    },
    /**
     * Create a new category with an optional default scheduling window.
     *
     * Useful for splitting "deep work" (mornings only) out of `work`,
     * or adding a third bucket like `learning`. Projects can then be
     * tagged with the new category, and its window shapes where the
     * planner *suggests* those tasks land. Windows are guidelines,
     * not rules — they never make a time invalid; scheduling outside
     * one just works and self-supplies (see `get_supply`).
     *
     * @example
     * create_category({
     *   id: 'deepwork',
     *   name: 'Deep Work',
     *   display_order: 5,
     *   default_window: { days: [1,2,3,4,5], start: '06:00', end: '09:00' },
     *   timezone: 'America/Chicago'
     * })
     *
     * @see list_categories, update_category
     */
    {
      name: 'create_category',
      description:
        'Create a new category with an optional default scheduling window ' +
        '(a guideline shaping where the planner suggests hours — never a ' +
        'rule gating placement). default_window shape: ' +
        '{ days: int[] (0=Sun..6=Sat), start: "HH:MM", end: "HH:MM" }.',
      inputSchema: {
        type: 'object',
        required: ['id', 'name'],
        properties: {
          id: { type: 'string' },
          name: { type: 'string' },
          display_order: { type: 'integer' },
          timezone: { type: 'string' },
          default_window: {
            type: ['object', 'null'],
            properties: {
              days: { type: 'array', items: { type: 'integer' } },
              start: { type: 'string' },
              end: { type: 'string' },
            },
          },
        },
      },
      async handler(args) {
        return {
          category: createCategory(db, {
            id: requireString(args, 'id'),
            name: requireString(args, 'name'),
            display_order: args.display_order,
            default_window: args.default_window ?? null,
            timezone: args.timezone,
          }),
        };
      },
    },
    /**
     * Update a category's window or metadata.
     *
     * Patch-style: only the fields you pass are changed. Most common
     * use is reshaping `default_window` after the planner has been
     * placing tasks at the wrong hour (e.g. switching `work` from
     * 9-5 to 8-6, or adding Saturday to the workdays).
     *
     * @example
     * update_category({
     *   id: 'work',
     *   default_window: { days: [1,2,3,4,5,6], start: '08:00', end: '18:00' }
     * })
     *
     * @see list_categories, create_category
     */
    {
      name: 'update_category',
      description:
        "Update a category's name, display order, timezone, or default " +
        'scheduling window.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: {
          id: { type: 'string' },
          name: { type: 'string' },
          display_order: { type: 'integer' },
          timezone: { type: 'string' },
          default_window: {
            type: ['object', 'null'],
            properties: {
              days: { type: 'array', items: { type: 'integer' } },
              start: { type: 'string' },
              end: { type: 'string' },
            },
          },
        },
      },
      async handler(args) {
        const id = requireString(args, 'id');
        const patch: {
          name?: string;
          display_order?: number;
          timezone?: string;
          default_window?: CategoryWindow | null;
        } = {};
        if (args.name !== undefined) patch.name = args.name;
        if (args.display_order !== undefined)
          patch.display_order = args.display_order;
        if (args.timezone !== undefined) patch.timezone = args.timezone;
        if (args.default_window !== undefined)
          patch.default_window = args.default_window;
        return { category: updateCategory(db, id, patch) };
      },
    },

    // -------- availability overrides --------
    // The frictionless answer to "Tuesday night I'm doing nothing — don't
    // schedule anything." One conversational sentence → one MCP call →
    // the block exists. No settings UI, no placeholder calendar event.
    /**
     * Reserve a window so the planner won't schedule into it.
     *
     * The whole point: "Tuesday night I'm doing nothing — don't
     * schedule anything" should be one MCP call from one sentence
     * to Claude. No settings UI, no placeholder calendar event.
     *
     * `category_id` scopes the block: `null` blocks across every
     * category (you're literally unavailable), `"personal"` blocks
     * only personal-category projects (you're at work, so personal
     * tasks shouldn't get placed during this window), etc.
     *
     * @example
     * block_time({
     *   start: '2026-05-12T18:00:00-05:00',
     *   end:   '2026-05-12T22:00:00-05:00',
     *   reason: 'family dinner'
     * })
     *
     * @see open_time, list_availability, clear_availability
     */
    {
      name: 'block_time',
      description:
        "Reserve a window so the planner won't schedule into it. " +
        'category_id is optional — leave it null to block across every ' +
        'category, or set it to scope (e.g. "personal") to block only ' +
        'that category.',
      inputSchema: {
        type: 'object',
        required: ['start', 'end'],
        properties: {
          start: { type: 'string' },
          end: { type: 'string' },
          category_id: { type: ['string', 'null'] },
          reason: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          override: createAvailabilityOverride(db, {
            start: requireString(args, 'start'),
            end: requireString(args, 'end'),
            available: 0,
            category_id: args.category_id ?? null,
            reason: args.reason ?? null,
          }),
        };
      },
    },
    /**
     * Announce extra availability ahead of time, e.g. "Saturday
     * morning is fair game for personal work this week".
     *
     * The inverse of `block_time`. This is an announcement, not a
     * permission step: it tells the planner about hours *before*
     * anything is scheduled, so suggestions and the supply number
     * can use them. It is never required — placing something outside
     * a category window works directly and claims its own hours
     * (see `place_task` / `get_supply`).
     *
     * @example
     * open_time({
     *   start: '2026-05-09T10:00:00-05:00',
     *   end:   '2026-05-09T12:00:00-05:00',
     *   category_id: 'personal',
     *   reason: 'free Saturday morning'
     * })
     *
     * @see block_time, list_availability
     */
    {
      name: 'open_time',
      description:
        'Announce extra availability outside the normal category window, ' +
        'so suggestions and supply can use it ahead of time. e.g. ' +
        '"Saturday morning is fair game for personal work". Never a ' +
        'prerequisite — out-of-window placements work without it.',
      inputSchema: {
        type: 'object',
        required: ['start', 'end'],
        properties: {
          start: { type: 'string' },
          end: { type: 'string' },
          category_id: { type: ['string', 'null'] },
          reason: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          override: createAvailabilityOverride(db, {
            start: requireString(args, 'start'),
            end: requireString(args, 'end'),
            available: 1,
            category_id: args.category_id ?? null,
            reason: args.reason ?? null,
          }),
        };
      },
    },
    /**
     * List availability overrides intersecting [from, to].
     *
     * Returns both blocks (`available: 0`) and openings (`available: 1`).
     * The planner consults this before suggesting placements; the GUI
     * renders blocks as greyed-out time on the timeline (follow-up).
     *
     * Pass `category_id: null` to get only global overrides (those that
     * apply regardless of category); omit it to get every override.
     *
     * @example
     * list_availability({ from: '2026-05-04', to: '2026-05-10' })
     *
     * @see block_time, open_time, clear_availability
     */
    {
      name: 'list_availability',
      description:
        'List availability overrides intersecting [from, to]. Optional ' +
        'category_id filter (pass null to get global-only overrides).',
      inputSchema: {
        type: 'object',
        properties: {
          from: { type: 'string' },
          to: { type: 'string' },
          category_id: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          overrides: listAvailabilityOverrides(db, {
            from: args.from,
            to: args.to,
            category_id: args.category_id,
          }),
        };
      },
    },
    {
      name: 'delete_availability',
      description: 'Delete a single availability override by id',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        deleteAvailabilityOverride(db, requireNumber(args, 'id'));
        return { ok: true };
      },
    },
    /**
     * Wipe every override fully contained in [start, end].
     *
     * The other half of the friction-floor goal: changing your mind
     * should be just as easy as setting the block in the first place.
     * "Actually, I'm free Tuesday night" → one MCP call → the block is
     * gone. The user never has to look up an override id.
     *
     * Optional `category_id` scopes the clear (e.g. drop only the
     * personal blocks in the range, leave the work ones).
     *
     * @example
     * clear_availability({
     *   start: '2026-05-12T00:00:00Z',
     *   end:   '2026-05-13T00:00:00Z'
     * })
     *
     * @see block_time, delete_availability
     */
    {
      name: 'clear_availability',
      description:
        'Clear every override fully contained in [start, end]. Useful when ' +
        'plans change: "actually, I am free Tuesday night" wipes the block ' +
        'without making the user remember IDs.',
      inputSchema: {
        type: 'object',
        required: ['start', 'end'],
        properties: {
          start: { type: 'string' },
          end: { type: 'string' },
          category_id: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        const removed = clearAvailabilityOverrides(db, {
          start: requireString(args, 'start'),
          end: requireString(args, 'end'),
          category_id: args.category_id,
        });
        return { removed };
      },
    },

    // -------- commitments --------
    // #106: goals (bucket-of-hours commitments) + YNAB-style envelope
    // assignments and pulls. These run against whatever DB
    // CALENDROME_DB points at, like every other tool. Since the M5
    // cutover (#173) a project's weekly cap is its standing
    // `assignments` row, so budgets and envelopes share one source of
    // truth. plugin/skills/sandbox/scripts/seed-commitments.mjs seeds
    // the design doc's worked examples into a throwaway DB.
    /**
     * Create a goal — a bucket of hours poured into a project (#106).
     *
     * Two flavors, exactly one of `due` / `refill_period`:
     * by-date ("600 min of prospecting before Sept 12" — the weekly
     * ask re-paces as remaining ÷ weeks left) or recurring refill
     * ("180 min of Spanish per week, forever"). `min_chunk_minutes`
     * tells the planner not to schedule slivers smaller than the
     * minimum. Hours flow in via time_entry rows carrying `goal_id`
     * (`place_goal_block` forward, `log_time` retroactively).
     *
     * @example
     * create_goal({
     *   project_id: 'personal',
     *   title: 'Spanish practice',
     *   target_minutes: 180,
     *   refill_period: 'week'
     * })
     *
     * @see list_goals, update_goal, deactivate_goal, place_goal_block, get_envelopes
     */
    {
      name: 'create_goal',
      description:
        'Create a goal (bucket of hours toward a project). Exactly one of ' +
        'due (by-date flavor) or refill_period ("week", recurring refill).',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'title', 'target_minutes'],
        properties: {
          project_id: { type: 'string' },
          title: { type: 'string' },
          notes: { type: ['string', 'null'] },
          target_minutes: { type: 'integer' },
          due: {
            type: ['string', 'null'],
            description: 'By-date flavor: fill the bucket before this ISO date.',
          },
          refill_period: {
            type: ['string', 'null'],
            enum: ['week', null],
            description: 'Refill flavor: the bucket refills each week.',
          },
          min_chunk_minutes: { type: ['integer', 'null'] },
        },
      },
      async handler(args) {
        return {
          goal: createGoal(db, {
            project_id: requireString(args, 'project_id'),
            title: requireString(args, 'title'),
            notes: args.notes ?? null,
            target_minutes: requireNumber(args, 'target_minutes'),
            due: args.due ?? null,
            refill_period: args.refill_period ?? null,
            min_chunk_minutes: args.min_chunk_minutes ?? null,
          }),
        };
      },
    },
    /**
     * List goals with their weekly progress.
     *
     * Each goal is returned with a `progress` object relative to
     * `week_start` (defaults to the current week's Monday):
     * confirmed/scheduled minutes, the weekly ask (refill target, or
     * remaining ÷ weeks left for by-date), `needed_this_week`, and a
     * status of on_track | behind | funded | complete.
     *
     * @example
     * list_goals({ week_start: '2026-07-13' })
     *
     * @see create_goal, get_envelopes
     */
    {
      name: 'list_goals',
      description:
        'List goals, each with weekly-ask progress for week_start. ' +
        "week_start is the Monday in the goal's project category local time " +
        '(#146). When omitted it defaults to the local Monday of the week now ' +
        'falls in; when categories span timezones that is the earliest ' +
        "category's Monday (same default as get_envelopes and get_supply) — " +
        'pass week_start to pin it. Pass active to filter.',
      inputSchema: {
        type: 'object',
        properties: {
          active: { type: 'boolean' },
          week_start: {
            type: 'string',
            description:
              "Monday ISO date in the goal's category local time. Default: " +
              'the local Monday of the week now falls in (earliest across ' +
              'categories when they span timezones).',
          },
        },
      },
      async handler(args) {
        const weekStart = args?.week_start ?? currentLocalWeekMonday(db);
        const goals = listGoals(db, { active: args?.active });
        return {
          week_start: weekStart,
          goals: goals.map((g) => ({
            ...g,
            progress: goalProgress(db, g.id, weekStart),
          })),
        };
      },
    },
    /**
     * Update goal fields by id.
     *
     * Patch-style: only fields you pass change. Flipping flavor
     * (by-date ↔ refill) requires setting one side and explicitly
     * nulling the other — a goal always has exactly one of
     * due / refill_period.
     *
     * @example
     * update_goal({ id: 2, target_minutes: 240 })
     *
     * @see create_goal, deactivate_goal
     */
    {
      name: 'update_goal',
      description:
        'Update goal fields (patch-style). A goal keeps exactly one of ' +
        'due / refill_period — null the other side to flip flavor.',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: {
          id: { type: 'integer' },
          title: { type: 'string' },
          notes: { type: ['string', 'null'] },
          target_minutes: { type: 'integer' },
          due: { type: ['string', 'null'] },
          refill_period: { type: ['string', 'null'] },
          min_chunk_minutes: { type: ['integer', 'null'] },
          active: { type: 'integer' },
        },
      },
      async handler(args) {
        const { id, ...patch } = args;
        return { goal: updateGoal(db, requireNumber(args, 'id'), patch) };
      },
    },
    /**
     * Deactivate a goal — it stops appearing in list_goals({active:true})
     * and the envelope view. Existing time entries keep their goal_id.
     *
     * @example
     * deactivate_goal({ id: 2 })
     *
     * @see create_goal, update_goal
     */
    {
      name: 'deactivate_goal',
      description: 'Deactivate a goal (soft delete; entries keep goal_id).',
      inputSchema: {
        type: 'object',
        required: ['id'],
        properties: { id: { type: 'integer' } },
      },
      async handler(args) {
        const id = requireNumber(args, 'id');
        deactivateGoal(db, id);
        return { deactivated: true, goal_id: id };
      },
    },
    /**
     * Schedule a block of goal work on the calendar (#106).
     *
     * Inserts an UNCONFIRMED `time_entry` (source 'placement')
     * carrying the goal's id — the forward-scheduled way to drain a
     * goal bucket. Confirm it with `confirm_placement` when the work
     * happened and the minutes pour into the bucket; `skip_placement`
     * if it didn't. Goals are combinable: any chunk size works
     * (respect `min_chunk_minutes` when set; a block under it is
     * still placed, with a `note` saying so).
     *
     * @example
     * place_goal_block({ goal_id: 2, start: '2026-07-14T18:00:00Z', duration_minutes: 60 })
     *
     * @see create_goal, confirm_placement, skip_placement, log_time
     */
    {
      name: 'place_goal_block',
      description:
        "Schedule an UNCONFIRMED time_entry against a goal's bucket. " +
        'Pass end or duration_minutes. Confirm via confirm_placement.',
      inputSchema: {
        type: 'object',
        required: ['goal_id', 'start'],
        properties: {
          goal_id: { type: 'integer' },
          start: { type: 'string' },
          end: { type: 'string' },
          duration_minutes: { type: 'integer' },
          notes: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        const goalId = requireNumber(args, 'goal_id');
        const start = requireString(args, 'start');
        const result = placeGoalBlock(db, {
          goal_id: goalId,
          start,
          end: typeof args.end === 'string' ? args.end : undefined,
          duration_minutes:
            typeof args.end === 'string'
              ? undefined
              : requireNumber(args, 'duration_minutes'),
          notes: (args.notes as string | null | undefined) ?? undefined,
        });
        const note = notePlacedEntry(db, result.entry.id);
        return note ? { ...result, note } : result;
      },
    },
    /**
     * Set this week's word on an envelope's minutes (#106).
     *
     * Upserts the `assignments` row for (envelope, week). Without a
     * row, the standing default applies (project standing assignment, goal
     * weekly ask, habit frequency ask); an explicit row overrides it
     * for that week only. `minutes: null` snoozes the envelope —
     * unfunded, hours consciously perish. week_start must be a Monday.
     *
     * @example
     * assign_hours({ envelope_type: 'project', envelope_id: 'acme',
     *                week_start: '2026-07-13', minutes: 900,
     *                note: 'client paused two days' })
     *
     * @see pull_hours, get_envelopes, list_envelope_moves
     */
    {
      name: 'assign_hours',
      description:
        "Upsert this week's assigned minutes for an envelope (project | " +
        'goal | habit). minutes null = snoozed (unfunded) for the week.',
      inputSchema: {
        type: 'object',
        required: ['envelope_type', 'envelope_id', 'week_start'],
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal', 'habit'] },
          envelope_id: { type: 'string' },
          week_start: { type: 'string', description: 'Monday ISO date.' },
          minutes: { type: ['integer', 'null'] },
          note: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          assignment: assignHours(db, {
            envelope_type: requireString(args, 'envelope_type') as EnvelopeType,
            envelope_id: requireString(args, 'envelope_id'),
            week_start: requireString(args, 'week_start'),
            minutes: args.minutes ?? null,
            note: args.note ?? null,
          }),
        };
      },
    },
    /**
     * The YNAB pull: move minutes between two envelopes, zero-sum (#106).
     *
     * "Take 2h from hobby, give it to ACME" — one call. Omit `from`
     * to fund from unassigned supply; omit `to` to release minutes
     * back to supply. Envelopes without an explicit assignment are
     * seeded from their standing default first, so pulling from a
     * project still riding its cap just works. Never goes negative:
     * a shortfall throws with the numbers. Every pull is logged to
     * Recent Moves (`list_envelope_moves`).
     *
     * @example
     * pull_hours({ week_start: '2026-07-13',
     *              from: { type: 'project', id: 'hobby' },
     *              to:   { type: 'project', id: 'acme' },
     *              minutes: 120, note: 'launch crunch' })
     *
     * @see assign_hours, list_envelope_moves, get_envelopes
     */
    {
      name: 'pull_hours',
      description:
        'Move minutes between envelopes for a week (zero-sum, logged). ' +
        'Omit from = fund from supply; omit to = release to supply. ' +
        'Throws on shortfall.',
      inputSchema: {
        type: 'object',
        required: ['week_start', 'minutes'],
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date.' },
          from: {
            type: ['object', 'null'],
            properties: {
              type: { type: 'string', enum: ['project', 'goal', 'habit'] },
              id: { type: 'string' },
            },
            required: ['type', 'id'],
          },
          to: {
            type: ['object', 'null'],
            properties: {
              type: { type: 'string', enum: ['project', 'goal', 'habit'] },
              id: { type: 'string' },
            },
            required: ['type', 'id'],
          },
          minutes: { type: 'integer' },
          note: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        return {
          move: pullHours(db, {
            week_start: requireString(args, 'week_start'),
            from: args.from ?? null,
            to: args.to ?? null,
            minutes: requireNumber(args, 'minutes'),
            note: args.note ?? null,
          }),
        };
      },
    },
    /**
     * Recent Moves: the pull audit trail for a week, newest first (#106).
     *
     * Every `pull_hours` call logs one row — from/to envelope (NULL =
     * unassigned supply), minutes, note. The budget view's "where did
     * my week go" history.
     *
     * @example
     * list_envelope_moves({ week_start: '2026-07-13' })
     *
     * @see pull_hours, get_envelopes
     */
    {
      name: 'list_envelope_moves',
      description: 'List envelope pulls (Recent Moves) for a week, newest first.',
      inputSchema: {
        type: 'object',
        required: ['week_start'],
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date.' },
        },
      },
      async handler(args) {
        return { moves: listMoves(db, requireString(args, 'week_start')) };
      },
    },
    /**
     * The budget view read (#106): one envelope row per active
     * project, goal, and habit for a week.
     *
     * Each row carries assigned (explicit row or standing default;
     * null = snoozed), activity (confirmed + scheduled minutes
     * attributed to that envelope — see src/assignments.ts for the
     * attribution rule), available (assigned − activity), a funding
     * status (overspent | underfunded | on_track | snoozed), and a
     * human status_line ("Overspent: 11.5h of 10h", "2h more needed
     * this week", "On track"). Habit rows add the weekly frequency
     * meter (`week_score`: 3/4).
     *
     * @example
     * get_envelopes({ week_start: '2026-07-13' })
     *
     * @see assign_hours, pull_hours, list_goals, get_all_budgets
     */
    {
      name: 'get_envelopes',
      description:
        'YNAB-style budget view for a week: one row per active project, ' +
        'goal, and habit with assigned/activity/available, funding status ' +
        "and a human status_line. week_start is the Monday in each envelope's " +
        'category local time (#146). When omitted it defaults to the local ' +
        'Monday of the week now falls in; when categories span timezones that ' +
        "is the earliest category's Monday (same default as list_goals and " +
        'get_supply) — pass week_start to pin it.',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: {
            type: 'string',
            description:
              'Monday ISO date in category local time. Default: the local ' +
              'Monday of the week now falls in (earliest across categories ' +
              'when they span timezones).',
          },
        },
      },
      async handler(args) {
        const weekStart = args?.week_start ?? currentLocalWeekMonday(db);
        return { week_start: weekStart, envelopes: getEnvelopes(db, weekStart) };
      },
    },

    // -------- unified envelope (prototype, docs/unified-envelope.md) --------
    /**
     * Place a task-less block against an envelope.
     *
     * Reserves time for a project before the work is chosen ("Friday
     * 9 to 12, client work"), or for a goal (same as
     * `place_goal_block`). Inserts an UNCONFIRMED `time_entry`; confirm
     * it with `confirm_placement`, or `skip_placement` if it did not
     * happen. No calendar event is created. A habit block goes through
     * `place_habit_instance`.
     *
     * @example
     * place_block({ envelope_type: 'project', envelope_id: 'acme',
     *               start: '2026-07-17T14:00:00Z', duration_minutes: 180 })
     *
     * @see propose_week_layout, place_goal_block, confirm_placement
     */
    {
      name: 'place_block',
      description:
        'Place a task-less UNCONFIRMED block against a project or goal envelope. ' +
        'Pass end or duration_minutes. Confirm via confirm_placement.',
      inputSchema: {
        type: 'object',
        required: ['envelope_type', 'envelope_id', 'start'],
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal'] },
          envelope_id: { type: 'string' },
          start: { type: 'string' },
          end: { type: 'string' },
          duration_minutes: { type: 'integer' },
          notes: { type: ['string', 'null'] },
        },
      },
      async handler(args) {
        const result = placeEnvelopeBlock(db, {
          envelope_type: requireString(args, 'envelope_type') as 'project' | 'goal',
          envelope_id: String(args.envelope_id ?? ''),
          start: requireString(args, 'start'),
          end: typeof args.end === 'string' ? args.end : undefined,
          duration_minutes:
            typeof args.end === 'string' ? undefined : requireNumber(args, 'duration_minutes'),
          notes: (args.notes as string | null | undefined) ?? undefined,
        });
        const note = notePlacedEntry(db, result.entry.id);
        return note ? { ...result, note } : result;
      },
    },
    /**
     * Propose blocks for a week from assignments alone.
     *
     * For every targeted project and goal with hours still unplaced,
     * proposes task-less blocks in free time inside its category
     * window (existing entries and `block_time` are respected; an
     * in-progress week starts from now). Deterministic and scored:
     * each block goes to the free slot that best fits the envelope's
     * layout preferences and the category day shape, spread across
     * days; hard constraints are never broken. Each block carries a
     * `reason`; need with no acceptable slot comes back under
     * `unplaced` with why. With no preferences stored it is the
     * lightest day, earliest slot. Returns a proposal; nothing is
     * written unless `apply` is true.
     *
     * @example
     * propose_week_layout({ week_start: '2026-07-13' })
     *
     * @see place_block, get_envelopes, set_week_mode, set_layout_preferences
     */
    {
      name: 'propose_week_layout',
      description:
        'Propose task-less blocks for a week from envelope assignments (projects and goals; ' +
        'habits excluded). Proposal only unless apply is true.',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date. Default: this week.' },
          apply: { type: 'boolean' },
          min_block_minutes: { type: 'integer' },
          max_block_minutes: { type: 'integer' },
          from: { type: 'string', description: 'Only propose at or after this instant.' },
          only: {
            type: 'array',
            items: { type: 'string' },
            description: 'Limit to these envelopes, as "type:id".',
          },
          ignore_preferences: {
            type: 'boolean',
            description: 'Lay out as if no layout preferences or day shapes were stored.',
          },
        },
      },
      async handler(args) {
        const weekStart = args?.week_start ?? currentLocalWeekMonday(db);
        return proposeWeekLayout(db, weekStart, {
          apply: args?.apply === true,
          min_block_minutes: args?.min_block_minutes,
          max_block_minutes: args?.max_block_minutes,
          from: args?.from,
          only: args?.only,
          ignore_preferences: args?.ignore_preferences === true,
        });
      },
    },
    /**
     * Read layout preferences: where blocks should land in the day.
     *
     * With `envelope_type` and `envelope_id`, returns that envelope's
     * preferences (null when none) and its category's day shape.
     * Without, returns everything stored: the layout config (day part
     * bounds, the monthly daylight table, scoring weights), every
     * category day shape and every envelope's preferences.
     *
     * @example
     * get_layout_preferences({ envelope_type: 'goal', envelope_id: '3' })
     *
     * @see set_layout_preferences, set_day_shape, set_layout_config, propose_week_layout
     */
    {
      name: 'get_layout_preferences',
      description:
        'Read layout preferences for one envelope (project or goal), or everything stored: ' +
        'config, category day shapes and all envelope preferences.',
      inputSchema: {
        type: 'object',
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal'] },
          envelope_id: { type: 'string' },
        },
      },
      async handler(args) {
        if (args?.envelope_type !== undefined || args?.envelope_id !== undefined) {
          const type = requireString(args, 'envelope_type') as 'project' | 'goal';
          const id = String(args.envelope_id ?? '');
          return { envelope_type: type, envelope_id: id, preferences: getLayoutPreferences(db, type, id) };
        }
        return {
          config: getLayoutConfig(db),
          day_shapes: listDayShapes(db),
          envelopes: listLayoutPreferences(db),
        };
      },
    },
    /**
     * Say when an envelope's blocks should land: one sentence, one call.
     *
     * `preferences` merges over what is stored; a key set to null is
     * removed, and `preferences: null` clears the envelope. Soft keys:
     * `day_parts` (weight -1..1 per day part; negative = avoid),
     * `preferred_days`, `energy` (deep / light / passive, matched
     * against the category day shape). Hard keys: `never` windows,
     * `only_days`, `daylight_only`, `max_blocks_per_day`,
     * `min_gap_minutes` (space between its blocks). Block size:
     * `min_block_minutes`, `max_block_minutes`. `window: 'any'` lets
     * the envelope use free time outside its category window.
     *
     * @example
     * set_layout_preferences({ envelope_type: 'goal', envelope_id: '3',
     *   preferences: { day_parts: { early_morning: 1, morning: 0.5 },
     *                  daylight_only: true, window: 'any' } })
     *
     * @see get_layout_preferences, set_day_shape, propose_week_layout
     */
    {
      name: 'set_layout_preferences',
      description:
        'Set where a project or goal should land in the day and week (day-part weights, never ' +
        'windows, block length, preferred days, energy tag, daylight only). Merges; null clears.',
      inputSchema: {
        type: 'object',
        required: ['envelope_type', 'envelope_id', 'preferences'],
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal'] },
          envelope_id: { type: 'string' },
          preferences: {
            type: ['object', 'null'],
            description:
              'day_parts {part: -1..1}, never [{days?, start, end}], min_block_minutes, ' +
              'max_block_minutes, max_blocks_per_day, min_gap_minutes, preferred_days, only_days (0=Sun..6=Sat), ' +
              "energy (deep|light|passive), daylight_only, window ('category'|'any'). " +
              'A key set to null is removed; null clears all.',
          },
        },
      },
      async handler(args) {
        if (args?.preferences === undefined) throw new Error('preferences is required (null clears)');
        const type = requireString(args, 'envelope_type') as 'project' | 'goal';
        const id = String(args.envelope_id ?? '');
        return {
          envelope_type: type,
          envelope_id: id,
          preferences: setLayoutPreferences(db, type, id, args.preferences),
        };
      },
    },
    /**
     * Give a category's day a shape: which kind of work each part of
     * the day suits.
     *
     * `shape` maps a day part to weights per energy tag, -1..1. An
     * envelope tagged with that energy is pulled toward the positive
     * parts and kept out of the negative ones. Replaces the stored
     * shape; null clears it.
     *
     * @example
     * set_day_shape({ category_id: 'work', shape: {
     *   morning: { deep: 1 }, afternoon: { light: 1 }, evening: { passive: 1, deep: -1 } } })
     *
     * @see set_layout_preferences, get_layout_preferences
     */
    {
      name: 'set_day_shape',
      description:
        'Set which kind of work (deep / light / passive) each part of the day suits for a category. ' +
        'Replaces the stored shape; null clears.',
      inputSchema: {
        type: 'object',
        required: ['category_id', 'shape'],
        properties: {
          category_id: { type: 'string' },
          shape: { type: ['object', 'null'], description: '{ day_part: { deep|light|passive: -1..1 } }' },
        },
      },
      async handler(args) {
        if (args?.shape === undefined) throw new Error('shape is required (null clears)');
        const categoryId = requireString(args, 'category_id');
        setDayShape(db, categoryId, args.shape);
        return { category_id: categoryId, shape: getDayShape(db, categoryId) };
      },
    },
    /**
     * Change the layout config: day part bounds, the daylight table,
     * scoring weights.
     *
     * `day_parts` replaces the whole set of named parts (wall-clock
     * 'HH:MM' bounds, no overlaps). `daylight` merges per month
     * ('1'..'12') with wall-clock sunrise and sunset, used by
     * `daylight_only` envelopes. `spread_scale_minutes` is how many
     * minutes already on a day cost one point of score.
     *
     * @example
     * set_layout_config({ daylight: { '12': { sunrise: '07:20', sunset: '16:50' } } })
     *
     * @see get_layout_preferences, set_layout_preferences
     */
    {
      name: 'set_layout_config',
      description:
        'Change layout scoring config: named day parts, monthly sunrise/sunset table, ' +
        'spread_scale_minutes, preferred_day_bonus. Validated before saving.',
      inputSchema: {
        type: 'object',
        properties: {
          day_parts: { type: 'object', description: '{ name: { start: "HH:MM", end: "HH:MM" } }; replaces all parts.' },
          daylight: { type: 'object', description: '{ "1".."12": { sunrise: "HH:MM", sunset: "HH:MM" } }; merges.' },
          spread_scale_minutes: { type: 'number' },
          preferred_day_bonus: { type: 'number' },
        },
      },
      async handler(args) {
        return { config: setLayoutConfig(db, args ?? {}) };
      },
    },
    /**
     * Cap the hours of one whole week: "10 hours max that week".
     *
     * Saves the limit and answers at once with what it takes: deadline
     * work to do in the weeks before, what stays, and what can wait.
     * Deadlines are hard and never suggested to move. Nothing is moved,
     * snoozed or blocked; going over is named, never refused. Pass
     * `minutes: null` to remove the limit.
     *
     * @example
     * set_week_limit({ week_start: '2026-11-02', minutes: 600 })
     *
     * @see check_week_plan, snooze_envelope
     */
    {
      name: 'set_week_limit',
      description:
        'Set a maximum number of hours for one whole week ("I only want to work 10 hours that ' +
        'week"). Returns `lines` to show as they are: what to do first, what can wait, and at ' +
        'most one question. Changes nothing on the calendar. minutes: null removes the limit.',
      inputSchema: {
        type: 'object',
        required: ['week_start', 'minutes'],
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date of the limited week.' },
          minutes: { type: ['integer', 'null'], description: '10 hours = 600. null removes the limit.' },
          category: { type: 'string', description: "Whose hours the limit covers. Default 'work'." },
        },
      },
      async handler(args) {
        const week_start = requireString(args, 'week_start');
        if (args.minutes !== null && typeof args.minutes !== 'number') {
          throw new Error('minutes is required: a number of minutes, or null to remove the limit');
        }
        const category = typeof args.category === 'string' ? args.category : 'work';
        saveWeekLimit(db, week_start, args.minutes, category);
        if (args.minutes === null) return { week_start, limit_minutes: null };
        return planLimitedWeek(db, week_start, args.minutes, { category });
      },
    },
    /**
     * How a week's plan looks: against the user's own recent weeks, or
     * against its limit when it has one, plus light weeks coming up
     * (limited or blocked off) and what is worth doing before them.
     *
     * Informs, never blocks. Time off is left out of the comparison.
     *
     * @example
     * check_week_plan({ week_start: '2026-10-19' })
     *
     * @see set_week_limit, get_envelopes
     */
    {
      name: 'check_week_plan',
      description:
        "Compare a week's plan with the user's own recent weeks (`ambition.message`), or with its " +
        'limit (`limit.lines`) when one is set. `light_weeks` lists limited or blocked-off weeks in ' +
        'the next four, each with one `line` to show as it is. Read-only.',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date. Default: this week.' },
        },
      },
      async handler(args) {
        return checkWeekPlan(db, args.week_start ?? currentLocalWeekMonday(db));
      },
    },
    /**
     * Set the whole week in one sentence: light, perfect, normal or
     * ambitious.
     *
     * Scales every floor envelope (goals, habits, floor projects) by
     * the mode's factor for that week only. Ceilings are never scaled
     * silently: they come back under `needs_confirmation` with the
     * minutes the mode would propose; pass their ids in
     * `confirm_ceilings` to apply. Rows set by hand and snoozes are
     * left alone. `normal` restores the standing targets. Pass
     * `factors` to change the configured factors.
     *
     * @example
     * set_week_mode({ week_start: '2026-07-13', mode: 'light' })
     *
     * @see snooze_envelope, get_envelopes, get_week_summary
     */
    {
      name: 'set_week_mode',
      description:
        'Apply a week mode (light | perfect | normal | ambitious) to every flexible envelope ' +
        'in one call. Ceilings are reported under needs_confirmation, not scaled, unless ' +
        'listed in confirm_ceilings.',
      inputSchema: {
        type: 'object',
        required: ['mode'],
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date. Default: this week.' },
          mode: { type: 'string', enum: ['light', 'perfect', 'normal', 'ambitious'] },
          factor: { type: 'number', description: 'Override the factor for this call.' },
          confirm_ceilings: { type: 'array', items: { type: 'string' } },
          override_manual: { type: 'boolean' },
          skip_surplus: {
            type: 'boolean',
            description: 'Skip not-yet-started habit instances beyond the new target.',
          },
          note: { type: ['string', 'null'] },
          factors: {
            type: 'object',
            description: 'Persistently change mode factors, e.g. { "light": 0.4 }.',
          },
        },
      },
      async handler(args) {
        // One transaction: a call that fails validation (unknown mode,
        // bad week, finished week) must not leave new factors behind.
        const result = db.transaction(() => {
          if (args.factors) setModeFactors(db, args.factors);
          return applyWeekMode(db, {
            week_start: args.week_start ?? currentLocalWeekMonday(db),
            mode: requireString(args, 'mode') as WeekMode,
            factor: typeof args.factor === 'number' ? args.factor : undefined,
            confirm_ceilings: args.confirm_ceilings,
            override_manual: args.override_manual === true,
            skip_surplus: args.skip_surplus === true,
            note: args.note ?? null,
          });
        })();
        return { ...result, factors: getModeFactors(db) };
      },
    },
    /**
     * Skip one envelope for one week.
     *
     * The envelope asks zero that week and is not counted as missed.
     * The snooze ends at the week boundary on its own. Snoozing an
     * activity leaves its umbrella's total alone; snoozing a floor
     * project snoozes its goals and habits for the week.
     *
     * @example
     * snooze_envelope({ envelope_type: 'habit', envelope_id: '3', week_start: '2026-07-13' })
     *
     * @see unsnooze_envelope, set_week_mode
     */
    {
      name: 'snooze_envelope',
      description:
        'Snooze one envelope (project | goal | habit) for one week: asks zero, not counted as ' +
        'missed, expires at the week boundary.',
      inputSchema: {
        type: 'object',
        required: ['envelope_type', 'envelope_id'],
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal', 'habit'] },
          envelope_id: { type: 'string' },
          week_start: { type: 'string', description: 'Monday ISO date. Default: this week.' },
          note: { type: ['string', 'null'] },
          skip_surplus: { type: 'boolean' },
        },
      },
      async handler(args) {
        const key = {
          envelope_type: requireString(args, 'envelope_type') as EnvelopeType,
          envelope_id: String(args.envelope_id ?? ''),
        };
        return snoozeEnvelope(db, {
          ...key,
          // "This week" on the envelope's own clock.
          week_start: args.week_start ?? currentEnvelopeWeekMonday(db, key),
          note: args.note ?? null,
          skip_surplus: args.skip_surplus === true,
        });
      },
    },
    /**
     * Undo a snooze: the standing target applies again.
     *
     * @example
     * unsnooze_envelope({ envelope_type: 'habit', envelope_id: '3', week_start: '2026-07-13' })
     *
     * @see snooze_envelope
     */
    {
      name: 'unsnooze_envelope',
      description: 'Remove a snooze for a week. Refuses a row that has minutes assigned.',
      inputSchema: {
        type: 'object',
        required: ['envelope_type', 'envelope_id'],
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal', 'habit'] },
          envelope_id: { type: 'string' },
          week_start: { type: 'string' },
        },
      },
      async handler(args) {
        const key = {
          envelope_type: requireString(args, 'envelope_type') as EnvelopeType,
          envelope_id: String(args.envelope_id ?? ''),
        };
        return unsnoozeEnvelope(db, {
          ...key,
          week_start: args.week_start ?? currentEnvelopeWeekMonday(db, key),
        });
      },
    },
    /**
     * Change an envelope's standing target, with history.
     *
     * One sentence in, one call: "drop it to zero for now", and later
     * the same call to put it back. Each change is recorded with the
     * week it applies from, so earlier weeks are still judged against
     * the old number. Project: null removes the target. Habit: null
     * restores the frequency ask. A by-date goal is refused (use
     * `update_goal`).
     *
     * @example
     * set_standing_target({ envelope_type: 'project', envelope_id: 'hobby', minutes: 180 })
     *
     * @see list_target_history, assign_hours
     */
    {
      name: 'set_standing_target',
      description:
        "Set an envelope's standing weekly target in minutes and record the change " +
        '(effective from the current week unless effective_week is given).',
      inputSchema: {
        type: 'object',
        required: ['envelope_type', 'envelope_id', 'minutes'],
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal', 'habit'] },
          envelope_id: { type: 'string' },
          minutes: {
            type: ['integer', 'null'],
            description: 'Required. An explicit null removes the target.',
          },
          clear: { type: 'boolean', description: 'Remove the target (same as minutes: null).' },
          note: { type: ['string', 'null'] },
          effective_week: {
            type: 'string',
            description: 'Monday ISO date, this week or earlier. Default: this week.',
          },
        },
      },
      async handler(args) {
        // A call that leaves `minutes` out must not remove the target.
        if (args.minutes === undefined && args.clear !== true) {
          throw new Error(
            'minutes is required; to remove the target pass minutes: null or clear: true',
          );
        }
        if (args.clear === true && args.minutes != null) {
          throw new Error('pass either minutes or clear: true, not both');
        }
        return setStandingTarget(db, {
          envelope_type: requireString(args, 'envelope_type') as EnvelopeType,
          envelope_id: String(args.envelope_id ?? ''),
          minutes: args.clear === true ? null : args.minutes,
          note: args.note ?? null,
          effective_week: args.effective_week,
        });
      },
    },
    /**
     * Dated history of standing target changes.
     *
     * @example
     * list_target_history({ envelope_type: 'project', envelope_id: 'hobby' })
     *
     * @see set_standing_target
     */
    {
      name: 'list_target_history',
      description: 'List standing target changes, oldest first; filter by envelope.',
      inputSchema: {
        type: 'object',
        properties: {
          envelope_type: { type: 'string', enum: ['project', 'goal', 'habit'] },
          envelope_id: { type: 'string' },
        },
      },
      async handler(args) {
        return {
          history: listTargetHistory(db, {
            envelope_type: args?.envelope_type,
            envelope_id: args?.envelope_id === undefined ? undefined : String(args.envelope_id),
          }),
        };
      },
    },
    /**
     * Lock the week's intent.
     *
     * Snapshots every envelope's target for the week after any mode or
     * snooze: the promise `get_week_summary` is judged against. Calling
     * again is a no-op unless `relock` is true; a re-lock keeps the
     * original intent and counts as a revision.
     *
     * @example
     * lock_week_intent({ week_start: '2026-07-13' })
     *
     * @see get_week_summary, set_week_mode
     */
    {
      name: 'lock_week_intent',
      description:
        "Snapshot the week's per-envelope intent. No-op when already locked unless relock is true " +
        '(an explicit re-lock re-snapshots every envelope). A finished week is refused.',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date. Default: this week.' },
          relock: { type: 'boolean' },
        },
      },
      async handler(args) {
        return lockWeekIntent(db, args?.week_start ?? currentLocalWeekMonday(db), {
          relock: args?.relock === true,
        });
      },
    },
    /**
     * "You set out to do X and did Y."
     *
     * Per envelope and for the week: the intent, the confirmed time,
     * and whether it was kept. A floor is kept when confirmed time
     * reaches the intent; a ceiling when it is not exceeded. Snoozed
     * and untargeted envelopes are left out of the verdict. A week
     * that was never locked is judged against the targets in force
     * then and says `locked: false`.
     *
     * @example
     * get_week_summary({ week_start: '2026-07-13' })
     *
     * @see lock_week_intent, get_kept_weeks
     */
    {
      name: 'get_week_summary',
      description:
        "Kept-week summary: each envelope's intent versus confirmed minutes, and whether the " +
        'week was kept. Also returns the week plan (mode, lock).',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: { type: 'string', description: 'Monday ISO date. Default: this week.' },
        },
      },
      async handler(args) {
        const weekStart = args?.week_start ?? currentLocalWeekMonday(db);
        return { summary: getWeekSummary(db, weekStart), plan: getWeekPlan(db, weekStart) };
      },
    },
    /**
     * Kept-week history: "kept 9 of the last 12; 3 light by choice".
     *
     * @example
     * get_kept_weeks({ weeks: 12 })
     *
     * @see get_week_summary
     */
    {
      name: 'get_kept_weeks',
      description:
        'Kept-week history over the last N completed weeks (default 12), with counts by mode.',
      inputSchema: {
        type: 'object',
        properties: {
          weeks: { type: 'integer' },
          until: { type: 'string', description: 'Monday ISO date of the last week to include.' },
        },
      },
      async handler(args) {
        return getKeptWeeks(db, { weeks: args?.weeks, until: args?.until });
      },
    },

    // -------- supply --------
    /**
     * Compute the week's hour supply (#106, M4) — the "income" side of
     * envelope budgeting for time.
     *
     * Supply = category scheduling windows (work Mon–Fri 9–5, personal
     * evenings/weekends — `categories.default_window`) − synced
     * calendar events − `block_time` reservations + `open_time`
     * carve-outs + out-of-window scheduled time. That last term is
     * the guidelines-not-rules rule: windows never gate placement,
     * so an evening work block simply claims its own hours
     * (`scheduled_outside_minutes`) — no `open_time` ceremony, and
     * the week doesn't read falsely overcommitted. Returned per
     * category (fungible pools, not walls) plus the header numbers:
     * total supply, assigned (sum of effective envelope assignments
     * from `get_envelopes`), and To-Be-Assigned = supply − assigned —
     * negative means the week is overcommitted, YNAB's "you assigned
     * more than you have". Overlapping events are merged before
     * subtracting, and a block over an event never double-subtracts
     * (see src/supply.ts for every edge decision). All values are
     * minutes.
     *
     * @example
     * get_supply({ week_start: '2026-07-13' })
     *
     * @see get_envelopes, assign_hours, block_time, open_time
     */
    {
      name: 'get_supply',
      description:
        "Compute the week's hour supply: category windows − synced events " +
        '− block_time + open_time + out-of-window scheduled time (windows ' +
        'are guidelines — placing outside one claims its own hours, no ' +
        'open_time needed), per category, with total supply, assigned, ' +
        'and To-Be-Assigned (supply − assigned; negative = overcommitted). ' +
        "week_start is the Monday in each category's local time (#146). " +
        'When omitted it defaults to the local Monday of the week now falls ' +
        "in; when categories span timezones that is the earliest category's " +
        'Monday (same default as list_goals and get_envelopes) — pass ' +
        'week_start to pin it.',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: {
            type: 'string',
            description:
              'Monday ISO date in category local time. Default: the local ' +
              'Monday of the week now falls in (earliest across categories ' +
              'when they span timezones).',
          },
        },
      },
      async handler(args) {
        const weekStart = args?.week_start ?? currentLocalWeekMonday(db);
        return { supply: computeWeekSupply(db, weekStart) };
      },
    },

    /**
     * One read for "how is my week going": this week's envelope rows
     * and supply, every active goal's progress toward its target, each
     * habit's meter and streak, a per-project trend over recent weeks
     * (assigned vs confirmed vs scheduled) and a look-ahead — the
     * UNCONFIRMED blocks still ahead this week against the supply the
     * week still holds (`headroom_minutes`, negative = overbooked).
     * Composed from `get_envelopes`, `get_supply`, goal progress and
     * habit scores; the GUI's Insights view renders the same payload.
     *
     * @example
     * get_week_insights({ week_start: '2026-07-13', weeks: 6 })
     *
     * @see get_envelopes, get_supply, list_goals, list_habits
     */
    {
      name: 'get_week_insights',
      description:
        "Read-only week review: envelopes + supply for the week, goal progress " +
        'toward targets with pace (complete|funded|on_pace|behind) and recent ' +
        'weeks, habit meters, streaks and recent weeks, a per-project trend ' +
        'over recent weeks, and a rest-of-week look-ahead: per remaining day ' +
        'the open capacity from now vs the blocks still planned on it ' +
        '(overbooked_minutes), the review backlog (awaiting_review), tasks ' +
        'due with nothing placed (due_unplaced), uncovered goal/habit asks ' +
        '(asks) and at_risk (overbooked_days, ask_shortfall_minutes). ' +
        'week_start defaults to the current local Monday; weeks = history ' +
        'length (default 6, max 26).',
      inputSchema: {
        type: 'object',
        properties: {
          week_start: {
            type: 'string',
            description: 'Monday ISO date in category local time. Default: the current local Monday.',
          },
          weeks: { type: 'integer', description: 'Weeks of history including week_start (default 6, max 26).' },
        },
      },
      async handler(args) {
        const weekStart = args?.week_start ?? currentLocalWeekMonday(db);
        return buildWeekInsights(db, weekStart, { weeks: args?.weeks });
      },
    },

    /**
     * Calendrome Wrapped: one calendar year of confirmed time as a
     * fixed-order deck of review cards — totals, top projects, a
     * four-letter planning archetype (planning P/I, chronotype L/O,
     * estimate D/R, focus M/J), the shape of the year by week, the
     * deep-work hour, the task with the most sessions, habit streaks,
     * goal hours, kept weeks, agent runs and one roast. A card whose
     * data is empty is `null` and absent from `deck`. Numbers and
     * letters only; the GUI's `#/wrapped` view adds the copy.
     *
     * @example
     * get_wrapped({ year: 2026 })
     *
     * @see get_week_insights, get_kept_weeks, get_timesheet_summary
     */
    {
      name: 'get_wrapped',
      description:
        'Read-only year in review (Spotify Wrapped style): totals, top 5 ' +
        'projects by confirmed work, a four-letter planning archetype with ' +
        'the ratios behind each letter, minutes per week (shape), minutes ' +
        'per local hour (deep_hour), the completed task with the most ' +
        'sessions (got_away), habit completions and streaks, goal hours, ' +
        'kept weeks, agent runs and one roast fact. `deck` lists the cards ' +
        'that have data, in order. year defaults to the current local year; ' +
        'category_id limits projects to one category.',
      inputSchema: {
        type: 'object',
        properties: {
          year: { type: 'integer', description: 'Calendar year (default: the current local year).' },
          category_id: {
            type: 'string',
            description: 'Only projects in this category (e.g. work). Default: all.',
          },
        },
      },
      async handler(args) {
        const year = args?.year ?? defaultWrappedYear(db);
        return buildWrapped(db, year, { category_id: args?.category_id ?? null });
      },
    },

    // -------- health --------
    /**
     * Run the invariant health checks (#164) over the current
     * database: canonical UTC `time_entry` timestamps, active habits
     * left on the default UTC timezone, task dues written by the old
     * `place_task` bug, placements with no backing task or goal, and
     * duplicate calendar event ids. Returns `{ok, failing, db,
     * checks: [{name, ok, detail}]}` — `ok: false` with a non-zero
     * `failing` count means stop and investigate before acting on the
     * data. `db` is this process's resolved database path; compare it
     * with the GUI's `GET /api/health` (identical structure) to catch
     * the two processes serving different files. Cheap enough to call
     * at the start of every planning session.
     *
     * @example
     * check_health()
     *
     * @see list_pending_review, sync_calendar_events
     */
    {
      name: 'check_health',
      description:
        'Run invariant health checks over the database (canonical UTC ' +
        'timestamps, habit timezones, stale placement-written task dues, ' +
        'orphaned placements, duplicate calendar event ids). Returns ' +
        '{ok, failing, db, checks}; a non-zero failing count means ' +
        'investigate before acting on the data.',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return runHealthChecks(db);
      },
    },

    // -------- gui --------
    /**
     * Start the read-only week-view GUI dashboard (a separate Node
     * process, normally on port 3737) and return its URL. Idempotent:
     * if the GUI is already running — tracked PID alive, or the port is
     * already in use — it returns the existing URL instead of spawning a
     * duplicate. The child is detached so it survives MCP restarts; stop
     * it with `gui_stop`.
     *
     * @example
     * gui_start()
     *
     * @see gui_stop, gui_status
     */
    {
      name: 'gui_start',
      description:
        'Start the week-view GUI dashboard (separate process, default ' +
        'port 3737) and return its URL. No-op if already running.',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return guiStart();
      },
    },
    /**
     * Stop the GUI server previously started by `gui_start`. Only kills a
     * process recorded in the sidecar PID file — a GUI started by hand
     * (`npm run gui`) is left alone.
     *
     * @example
     * gui_stop()
     *
     * @see gui_start, gui_status
     */
    {
      name: 'gui_stop',
      description: 'Stop the GUI server started by gui_start.',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return guiStop();
      },
    },
    /**
     * Report GUI server status: { running, pid, url, source }. `source`
     * is 'pid' (our spawn), 'port' (someone else's process on the port),
     * or null. Use before `gui_start` to decide whether to start.
     *
     * @example
     * gui_status()
     *
     * @see gui_start, gui_stop
     */
    {
      name: 'gui_status',
      description: 'Report GUI server status { running, pid, url, source }.',
      inputSchema: { type: 'object', properties: {} },
      async handler() {
        return guiStatus();
      },
    },
  ];
}
