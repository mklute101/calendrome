/**
 * Client-side types mirroring the server payload contracts
 * (`src/gui/week-data.ts`, `src/gui/tasks-data.ts`, `src/tasks.ts`).
 * Hand-written on purpose: the API is the boundary, and these name
 * exactly the fields the app consumes.
 */

export type TaskStatus = 'NEW' | 'SCHEDULED' | 'IN_PROGRESS' | 'COMPLETE' | 'ARCHIVED';
export type Priority = 'CRITICAL' | 'HIGH' | 'MEDIUM' | 'LOW';

export interface Task {
  id: number;
  project_id: string;
  title: string;
  notes: string | null;
  priority: Priority;
  status: TaskStatus;
  duration_minutes: number;
  due: string | null;
  snooze_until: string | null;
}

export interface Project {
  id: string;
  name: string;
  prefix: string;
  color: string | null;
  category_id: string | null;
  calendar_id?: string | null;
}

export interface Placement {
  time_entry_id: number;
  task_id: number | null;
  goal_id: number | null;
  start_at: string;
  end_at: string;
  status: 'UNCONFIRMED';
  duration_minutes: number;
  task_title: string | null;
  goal_title: string | null;
  /** Names a task-less project block (place_block). */
  notes?: string | null;
  priority: Priority | null;
  project_id: string | null;
}

export interface HabitInstance {
  id: number;
  habit_id: number;
  /** 'placed' instances were put on the grid by hand (#138). */
  origin: 'generated' | 'placed';
  /** Immutable slot identity (regeneration dedupe) — never moves. */
  scheduled_start: string;
  scheduled_end: string;
  /** SKIPPED instances stay in the payload for the weekly meter but
   *  are filtered out of the timeline in buildDays. */
  status: 'PLANNED' | 'COMPLETE' | 'SKIPPED';
  time_entry_id: number | null;
  /** Display truth: linked entry's span, falling back to the slot. */
  start_at: string;
  end_at: string;
  habit_title: string;
  project_id: string;
  habit_duration: number;
}

export interface TimeLog {
  id: number;
  task_id: number | null;
  goal_id: number | null;
  started_at: string;
  stopped_at: string;
  duration_minutes: number;
  notes: string | null;
  task_title: string | null;
  goal_title: string | null;
  project_id: string | null;
}

export interface Budget {
  project_id: string;
  /** NULL = uncapped, or snoozed when `snoozed` is true; 0 = a real 0h cap. */
  assigned_minutes: number | null;
  confirmed_minutes: number;
  scheduled_minutes: number;
  /** The week was snoozed via assign_hours (minutes null) — #173. */
  snoozed: boolean;
}

export interface CalendarEvent {
  id: string;
  /** The mirroring time_entry row (an agent placement may feed it). */
  time_entry_id?: number;
  calendar_id: string;
  project_id: string | null;
  summary: string;
  start: string;
  end: string;
  duration_minutes: number;
  is_meeting: number;
  status: 'UNCONFIRMED' | 'CONFIRMED';
}

export interface AvailabilityOverride {
  id: number;
  start: string;
  end: string;
  available: 0 | 1;
  category_id: string | null;
  reason: string | null;
}

/** `goalProgress` output embedded per goal in the week payload (#106). */
export interface GoalProgress {
  goal_id: number;
  week_start: string;
  flavor: 'by_date' | 'refill';
  target_minutes: number;
  confirmed_minutes: number;
  scheduled_minutes: number;
  week_confirmed: number;
  week_scheduled: number;
  remaining_minutes: number | null;
  weeks_left: number | null;
  weekly_ask: number;
  needed_this_week: number;
  status: 'on_track' | 'behind' | 'funded' | 'complete';
}

export interface Goal {
  id: number;
  project_id: string;
  title: string;
  notes: string | null;
  target_minutes: number;
  due: string | null;
  refill_period: string | null;
  min_chunk_minutes: number | null;
  progress: GoalProgress;
}

/** Weekly frequency meter for a habit: "3/4 this week". */
export interface HabitScore {
  habit_id: number;
  title: string;
  project_id: string;
  duration_minutes: number;
  done: number;
  target: number;
  /** Instances still placeable this week: target - (PLANNED + COMPLETE). */
  remaining: number;
}

/** Week-level envelope totals — the first ambient budget signal. */
export interface EnvelopeSummary {
  assigned_minutes: number;
  confirmed_minutes: number;
  scheduled_minutes: number;
}

/** Latest sync_log row, judged against the requested week (#133). */
export interface LastSync {
  synced_at: string;
  window_from: string | null;
  window_to: string | null;
  received: number;
  inserted: number;
  updated: number;
  deleted: number;
  warnings: string[];
  covers_range: boolean;
}

export interface WeekPayload {
  start: string;
  end: string;
  tasks: Task[];
  placements: Placement[];
  habit_instances: HabitInstance[];
  time_logs: TimeLog[];
  budgets: Budget[];
  calendar_events: CalendarEvent[];
  availability: AvailabilityOverride[];
  goals: Goal[];
  habit_scores: HabitScore[];
  envelope_summary: EnvelopeSummary;
  /** The week's envelope rows (same as /api/envelopes) — rail + block state. */
  envelopes: BudgetEnvelope[];
  /** The week's supply (same as /api/supply) — the rail's To-Be-Assigned. */
  supply: SupplyPayload;
  /** Agent placements and runs for the agent lane; never human hours. */
  agent_lane?: AgentLaneItem[];
  last_sync: LastSync | null;
}

/* ---- Agent lane (docs/ai-track.md) — mirrors src/gui/agent-lane.ts ---- */

export type AgentLaneState = 'queued' | 'running' | 'review' | 'reviewed' | 'failed';

export interface AgentLaneItem {
  key: string;
  time_entry_id: number | null;
  run_id: number | null;
  task_id: number;
  title: string;
  project_id: string;
  start_at: string;
  end_at: string;
  minutes: number;
  state: AgentLaneState;
  agent: string | null;
  summary: string | null;
  feeds_time_entry_id: number | null;
  feeds_start_at: string | null;
  feeds_title: string | null;
}

export interface TasksPayload {
  tasks: Task[];
}

/* ---- Budget view (#106 M2) — mirrors src/gui/budget-data.ts ---- */

export type EnvelopeType = 'project' | 'goal' | 'habit';
export type EnvelopeFunding = 'overspent' | 'underfunded' | 'on_track' | 'snoozed';

export interface BudgetEnvelope {
  envelope_type: EnvelopeType;
  envelope_id: string;
  title: string;
  /**
   * NULL = snoozed (unfunded) for the week, or an uncapped project
   * (no standing budget, #150) — funding tells them apart.
   */
  assigned: number | null;
  activity: { confirmed_minutes: number; scheduled_minutes: number };
  /** assigned − (confirmed + scheduled). */
  available: number;
  funding: EnvelopeFunding;
  status_line: string;
  /** Minutes of this week's ask not yet covered; 0 for projects. */
  needed_minutes: number;
  week_score?: { done: number; target: number };
  /** Owning project — the grouping key. */
  project_id: string;
  /** A ceiling nags down, a floor nags up (docs/unified-envelope.md). */
  direction?: 'ceiling' | 'floor';
  billable?: boolean;
  /** The floor project this goal/habit is an activity of, else null. */
  umbrella_id?: string | null;
  /** Who wrote this week's row; null when the standing target applies. */
  assignment_origin?: 'manual' | 'mode' | 'snooze' | null;
  standing_minutes?: number | null;
}

/* ---- Week plan (docs/unified-envelope.md) — mirrors src/week-plan.ts ---- */

export type WeekMode = 'light' | 'perfect' | 'normal' | 'ambitious';

export type KeptStatus =
  | 'kept'
  | 'missed'
  | 'over'
  | 'snoozed'
  | 'no_target'
  | 'inactive'
  | 'no_record';

export interface KeptEnvelopeSummary {
  envelope_type: EnvelopeType;
  envelope_id: string;
  title: string;
  direction: 'ceiling' | 'floor';
  intended_minutes: number | null;
  original_minutes: number | null;
  did_minutes: number | null;
  status: KeptStatus;
  line: string;
}

export interface WeekSummary {
  week_start: string;
  mode: WeekMode;
  locked: boolean;
  revisions: number;
  in_progress: boolean;
  kept: boolean | null;
  counted: number;
  kept_count: number;
  envelopes: KeptEnvelopeSummary[];
  line: string;
}

/** GET /api/week-plan. */
export interface WeekPlanPayload {
  week: string;
  mode: WeekMode;
  factor: number;
  factors: Record<WeekMode, number>;
  locked_at: string | null;
  revisions: number;
  finished: boolean;
  summary: WeekSummary;
}

export interface ModeCeiling {
  envelope_type: EnvelopeType;
  envelope_id: string;
  title: string;
  standing_minutes: number;
  minutes: number;
  billable: boolean;
}

/** POST /api/week-mode — mirrors ApplyWeekModeResult. */
export interface WeekModeResult {
  week_start: string;
  mode: WeekMode;
  factor: number;
  changed: { envelope_type: EnvelopeType; envelope_id: string; title: string; minutes: number }[];
  restored: { title: string }[];
  needs_confirmation: ModeCeiling[];
  kept_manual: { title: string; minutes: number | null }[];
  kept_snoozed: { title: string }[];
  relocked: boolean;
}

export interface EnvelopeMove {
  id: number;
  week_start: string;
  from_type: EnvelopeType | null;
  from_id: string | null;
  to_type: EnvelopeType | null;
  to_id: string | null;
  minutes: number;
  note: string | null;
  created_at: string;
}

export interface EnvelopesPayload {
  week: string;
  envelopes: BudgetEnvelope[];
}

export interface MovesPayload {
  week: string;
  moves: EnvelopeMove[];
}

/** GET /api/supply — mirrors WeekSupply in src/supply.ts. */
export interface SupplyPayload {
  week_start: string;
  total_supply_minutes: number;
  assigned_minutes: number;
  to_be_assigned_minutes: number;
  /** Per-category split (same rows as `get_supply`); the insights view slices by it. */
  by_category?: { category_id: string; supply_minutes: number }[];
}

/** projectId → display metadata, built from /api/projects. */
export type ProjectMeta = Record<
  string,
  { name: string; color: string; category_id: string }
>;

/* ---- Insights view — mirrors src/insights.ts (read-only) ---- */

export interface HabitWeekPoint {
  week_start: string;
  done: number;
  target: number;
  met: boolean;
}

export interface HabitInsight {
  habit_id: number;
  title: string;
  project_id: string;
  duration_minutes: number;
  done: number;
  target: number;
  streak_weeks: number;
  recent: HabitWeekPoint[];
}

export interface TrendPoint {
  week_start: string;
  assigned: number | null;
  confirmed: number;
  scheduled: number;
  funding: EnvelopeFunding;
}

export interface WeekTotals {
  week_start: string;
  supply: number;
  assigned: number;
  confirmed: number;
  scheduled: number;
}

export interface LookaheadEntry {
  time_entry_id: number;
  start_at: string;
  end_at: string;
  /** Minutes still ahead (a running block counts only its remainder). */
  minutes: number;
  title: string;
  project_id: string | null;
  kind: 'task' | 'goal' | 'habit' | 'block';
  day: string;
  in_progress: boolean;
}

export interface LookaheadDay {
  date: string;
  open_minutes: number;
  open_by_category: Record<string, number>;
  scheduled_minutes: number;
  meeting_minutes: number;
  headroom_minutes: number;
  overbooked_minutes: number;
  entries: LookaheadEntry[];
}

export interface DueUnplaced {
  task_id: number;
  title: string;
  project_id: string;
  due: string;
  duration_minutes: number;
  priority: Priority;
  overdue: boolean;
}

export interface AskAtRisk {
  type: 'goal' | 'habit';
  id: string;
  title: string;
  project_id: string;
  needed_minutes: number;
}

export interface Lookahead {
  now: string;
  in_week: boolean;
  remaining: LookaheadEntry[];
  remaining_scheduled_minutes: number;
  remaining_meeting_minutes: number;
  remaining_supply_minutes: number;
  remaining_supply_by_category: Record<string, number>;
  headroom_minutes: number;
  days: LookaheadDay[];
  awaiting_review: { count: number; minutes: number };
  due_unplaced: DueUnplaced[];
  asks: AskAtRisk[];
  at_risk: {
    overbooked_days: string[];
    unmet_ask_minutes: number;
    placeable_headroom_minutes: number;
    ask_shortfall_minutes: number;
  };
}

export type GoalPace = 'complete' | 'funded' | 'on_pace' | 'behind';

export interface GoalWeekPoint {
  week_start: string;
  weekly_ask: number;
  week_confirmed: number;
  week_scheduled: number;
  status: GoalProgress['status'];
  met: boolean;
}

/** A goal row of the insights payload: the week-view Goal plus pace and history. */
export interface GoalInsight extends Goal {
  pace: GoalPace;
  elapsed: number;
  expected_minutes: number;
  recent: GoalWeekPoint[];
}

export interface InsightsPayload {
  week_start: string;
  supply: SupplyPayload;
  envelopes: BudgetEnvelope[];
  goals: GoalInsight[];
  habits: HabitInsight[];
  trend: {
    weeks: string[];
    projects: { project_id: string; title: string; points: TrendPoint[] }[];
    totals: WeekTotals[];
  };
  lookahead: Lookahead;
}

// ---- Wrapped (`/api/wrapped`, mirrors src/wrapped.ts) ----

export type WrappedCardId =
  | 'intro'
  | 'top_projects'
  | 'archetype'
  | 'shape'
  | 'deep_hour'
  | 'got_away'
  | 'habits'
  | 'goals'
  | 'weeks_kept'
  | 'agents'
  | 'roast'
  | 'outro';

export interface WrappedTotals {
  work_minutes: number;
  meeting_minutes: number;
  goal_minutes: number;
  habit_minutes: number;
  tracked_minutes: number;
  worked_days: number;
  entries: number;
  first_day: string | null;
  last_day: string | null;
}

export interface WrappedProject {
  project_id: string;
  name: string;
  color: string | null;
  minutes: number;
  meeting_minutes: number;
  share: number;
}

export interface WrappedArchetype {
  letters: string;
  axes: {
    planning: { letter: 'P' | 'I'; placement_share: number; placement_minutes: number; manual_minutes: number };
    chronotype: { letter: 'L' | 'O'; median_start_hour: number };
    estimate: { letter: 'D' | 'R'; ratio: number; tasks: number; estimated_minutes: number; actual_minutes: number };
    focus: { letter: 'M' | 'J'; mean_projects_per_day: number; worked_days: number };
  };
}

export interface WrappedHabit {
  habit_id: number;
  title: string;
  project_id: string;
  completed: number;
  skipped: number;
  longest_streak_weeks: number;
  current_streak_weeks: number;
  met_weeks: number;
  counted_weeks: number;
}

export interface WrappedGoal {
  goal_id: number;
  title: string;
  project_id: string;
  flavor: 'by_date' | 'refill';
  target_minutes: number;
  confirmed_minutes: number;
  active: boolean;
}

export interface WrappedPayload {
  year: number;
  generated_at: string;
  category_id: string | null;
  deck: WrappedCardId[];
  totals: WrappedTotals;
  top_projects: null | { total_minutes: number; projects: WrappedProject[] };
  archetype: null | WrappedArchetype;
  shape: null | {
    weeks: { week_start: string; minutes: number }[];
    peak: { week_start: string; minutes: number };
    quietest: { week_start: string; minutes: number } | null;
    zero_weeks: number;
    longest_run_weeks: number;
  };
  deep_hour: null | { by_hour: number[]; peak_hour: number; peak_minutes: number; peak_share: number; morning_share: number };
  got_away: null | {
    task_id: number;
    title: string;
    project_id: string;
    sessions: number;
    minutes: number;
    estimate_minutes: number;
    ratio: number;
    first_session: string;
    last_session: string;
    span_days: number;
    runner_up: { title: string; sessions: number } | null;
  };
  habits: null | { habits: WrappedHabit[]; best: { habit_id: number; longest_streak_weeks: number }; total_completed: number };
  goals: null | { goals: WrappedGoal[]; total_minutes: number };
  weeks_kept: null | {
    counted: number;
    kept: number;
    by_mode: Record<WeekMode, { total: number; kept: number }>;
    longest_run: number;
  };
  agents: null | { runs: number; succeeded: number; failed: number; minutes: number; agents: number; top_agent: string | null; review_open: number };
  roast: null | {
    kind: 'skipped_habit' | 'snoozed_envelope' | 'review_backlog' | 'estimate_miss';
    title: string;
    count: number;
    minutes: number | null;
    project_id: string | null;
  };
}
