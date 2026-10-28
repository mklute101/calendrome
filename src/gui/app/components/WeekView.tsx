import { useCallback, useMemo, useState } from 'react';
import * as api from '../api';
import type { Goal, HabitInstance, HabitScore, Placement, Task } from '../types';
import { useWeekData } from '../hooks/useWeekData';
import { useTasksData } from '../hooks/useTasksData';
import { usePolling } from '../hooks/usePolling';
import { useTaskActions } from '../hooks/useTaskActions';
import {
  useTimelineDrag,
  type DragSource,
  type DropTarget,
} from '../hooks/useTimelineDrag';
import { useToasts } from './Toasts';
import { buildDays, filterWeekData, findOverlap, placementLabel } from '../lib/weekdays';
import { addDays, fmtDate, fmtTime, getMonday } from '../lib/dates';
import { routeWeek, setRouteWeek, weekHref } from '../lib/route';
import { localDateTimeIso, resizeEndIso } from '../lib/geometry';
import { buildStateLookup, filterEnvelopes } from '../lib/envelope-state';
import { CompactGrid } from './CompactGrid';
import { EnvelopeRail } from './EnvelopeRail';
import { SyncBadge } from './SyncBadge';
import { TopBar } from './TopBar';
import { WeekTimeline } from './WeekTimeline';
import { TaskPanel } from './TaskPanel';
import { PlacePicker } from './PlacePicker';

type ViewMode = 'compact' | 'timeline';

const RAIL_KEY = 'calendrome-rail';

/**
 * The interactive week view (#24): data, version-gated polling, drag
 * move/resize/place with optimistic overlay + undo toasts, and the
 * confirm/skip block actions. Every mutation goes through the write
 * API and ends in a refetch — server truth always wins. The envelope
 * rail on the left is the budget state of the week (direction C);
 * the grid is where you act on it.
 */
export function WeekView({
  viewMode,
  setViewMode,
  categoryView,
  setCategoryView,
}: {
  viewMode: ViewMode;
  setViewMode: (v: ViewMode) => void;
  categoryView: string;
  setCategoryView: (v: string) => void;
}) {
  // Week comes from the hash route so it survives the trip to the
  // budget view and back (#120); navigation writes it back there.
  const [weekStart, setWeekStart] = useState(
    () => routeWeek() ?? getMonday(new Date()),
  );
  const gotoWeek = useCallback((week: string) => {
    setWeekStart(week);
    setRouteWeek(week);
  }, []);
  const gotoToday = useCallback(() => {
    setWeekStart(getMonday(new Date()));
    setRouteWeek(null); // no param = current week
  }, []);
  const [panelOpen, setPanelOpen] = useState(false);
  const [railCollapsed, setRailCollapsed] = useState(() => {
    try {
      return localStorage.getItem(RAIL_KEY) === 'collapsed';
    } catch {
      return false;
    }
  });
  const toggleRail = useCallback(() => {
    setRailCollapsed((c) => {
      try {
        localStorage.setItem(RAIL_KEY, c ? 'open' : 'collapsed');
      } catch {
        // storage blocked: the toggle still works for this session
      }
      return !c;
    });
  }, []);
  const [dragActive, setDragActive] = useState(false);
  const [mutating, setMutating] = useState(false);
  const { show } = useToasts();

  const { data, meta, error, refetch, applyLocal } = useWeekData(weekStart);
  const panelTasks = useTasksData();

  const refetchAll = useCallback(async () => {
    await Promise.all([refetch(), panelTasks.refetch()]);
  }, [refetch, panelTasks.refetch]);

  usePolling(refetchAll, 2000, dragActive || mutating);

  const taskActions = useTaskActions(refetchAll);

  const filtered = useMemo(
    () => (data ? filterWeekData(data, categoryView, meta) : null),
    [data, categoryView, meta],
  );
  const days = useMemo(
    () => (filtered ? buildDays(filtered, weekStart) : null),
    [filtered, weekStart],
  );
  // Goal lookup for the timeline's progress chips. Built from the
  // unfiltered payload — a goal block already filtered out of `days`
  // simply never asks for its chip.
  const goalsById = useMemo(() => {
    const m: Record<number, Goal> = {};
    for (const g of data?.goals ?? []) m[g.id] = g;
    return m;
  }, [data]);
  // Envelope state for block stripes and the rail — the same rows the
  // budget view renders, so the two never disagree.
  const states = useMemo(() => buildStateLookup(data?.envelopes), [data]);
  const railEnvelopes = useMemo(
    () => filterEnvelopes(data?.envelopes ?? [], categoryView, meta),
    [data, categoryView, meta],
  );

  const runMutation = useCallback(
    async (fn: () => Promise<void>) => {
      setMutating(true);
      try {
        await fn();
      } catch (err) {
        show({ kind: 'error', message: err instanceof Error ? err.message : String(err) });
      } finally {
        setMutating(false);
        await refetchAll();
      }
    },
    [show, refetchAll],
  );

  const warnOverlap = useCallback(
    (target: DropTarget, excludeEntryId?: number) => {
      if (!days) return;
      const day = days[target.dayIndex];
      const clash = findOverlap(
        day,
        target.startMinutes,
        target.startMinutes + target.durationMinutes,
        excludeEntryId,
      );
      if (clash) {
        show({ kind: 'warn', message: `Overlaps “${clash}” — placed anyway` });
      }
    },
    [days, show],
  );

  // Shared by drag-drop and the empty-slot picker (#138). The note
  // toast is the same informational out-of-window/over-block mention
  // the MCP tools return — placement already happened, never a gate.
  const placeTaskAt = useCallback(
    (task: Task, target: DropTarget) => {
      if (!days) return;
      const dayDate = days[target.dayIndex].date;
      const startIso = localDateTimeIso(dayDate, target.startMinutes);
      warnOverlap(target);
      void runMutation(async () => {
        const res = await api.placeTask({ task_id: task.id, start: startIso });
        show({
          kind: 'info',
          message: `Placed “${task.title}” on ${fmtDate(dayDate)} ${fmtTime(startIso)}`,
          undo: async () => {
            await api.unplaceTask(task.id);
            await refetchAll();
          },
        });
        if (res.note) show({ kind: 'info', message: res.note });
      });
    },
    [days, warnOverlap, runMutation, show, refetchAll],
  );

  const placeGoalAt = useCallback(
    (goal: Goal, target: DropTarget) => {
      if (!days) return;
      const dayDate = days[target.dayIndex].date;
      const startIso = localDateTimeIso(dayDate, target.startMinutes);
      warnOverlap(target);
      void runMutation(async () => {
        const res = await api.placeGoalBlock({
          goal_id: goal.id,
          start: startIso,
          duration_minutes: target.durationMinutes,
        });
        show({
          kind: 'info',
          message: `Placed “${goal.title}” on ${fmtDate(dayDate)} ${fmtTime(startIso)}`,
          undo: async () => {
            await api.skipPlacement(res.entry.id);
            await refetchAll();
          },
        });
        if (res.note) show({ kind: 'info', message: res.note });
      });
    },
    [days, warnOverlap, runMutation, show, refetchAll],
  );

  const placeHabitAt = useCallback(
    (habit: HabitScore, target: DropTarget) => {
      if (!days) return;
      const dayDate = days[target.dayIndex].date;
      const startIso = localDateTimeIso(dayDate, target.startMinutes);
      warnOverlap(target);
      void runMutation(async () => {
        const res = await api.placeHabitInstance({ habit_id: habit.habit_id, start: startIso });
        show({
          kind: 'info',
          message: `Placed “${habit.title}” on ${fmtDate(dayDate)} ${fmtTime(startIso)}`,
          undo: async () => {
            await api.unplaceHabitInstance(res.instance.id);
            await refetchAll();
          },
        });
        if (res.note) show({ kind: 'info', message: res.note });
      });
    },
    [days, warnOverlap, runMutation, show, refetchAll],
  );

  const onDrop = useCallback(
    (source: DragSource, target: DropTarget) => {
      if (!days) return;
      const dayDate = days[target.dayIndex].date;
      const startIso = localDateTimeIso(dayDate, target.startMinutes);

      if (source.kind === 'move') {
        const p = source.placement;
        const prior = { start: p.start_at, end: p.end_at };
        const endIso = localDateTimeIso(
          dayDate,
          target.startMinutes + target.durationMinutes,
        );
        // Optimistic: keep the block where it was dropped.
        applyLocal((d) => ({
          ...d,
          placements: d.placements.map((x) =>
            x.time_entry_id === p.time_entry_id
              ? { ...x, start_at: startIso, end_at: endIso }
              : x,
          ),
        }));
        warnOverlap(target, p.time_entry_id);
        void runMutation(async () => {
          await api.movePlacement(p.time_entry_id, { start: startIso });
          show({
            kind: 'info',
            message: `Moved “${placementLabel(p)}” to ${fmtDate(dayDate)} ${fmtTime(startIso)}`,
            undo: async () => {
              await api.movePlacement(p.time_entry_id, {
                start: prior.start,
                end: prior.end,
              });
              await refetchAll();
            },
          });
        });
      } else if (source.kind === 'resize') {
        const p = source.placement;
        const prior = { start: p.start_at, end: p.end_at };
        // Resize keeps the block's own start instant; only the end
        // moves, computed from that instant (#181) — not from the UTC
        // date of `start_at` read as a local day.
        const endIso = resizeEndIso(p.start_at, target.durationMinutes);
        applyLocal((d) => ({
          ...d,
          placements: d.placements.map((x) =>
            x.time_entry_id === p.time_entry_id
              ? { ...x, end_at: endIso, duration_minutes: target.durationMinutes }
              : x,
          ),
        }));
        void runMutation(async () => {
          await api.movePlacement(p.time_entry_id, { start: p.start_at, end: endIso });
          show({
            kind: 'info',
            message: `Resized “${placementLabel(p)}” to ${target.durationMinutes} min`,
            undo: async () => {
              await api.movePlacement(p.time_entry_id, {
                start: prior.start,
                end: prior.end,
              });
              await refetchAll();
            },
          });
        });
      } else if (source.kind === 'move-habit') {
        // Slide within the frequency range (#118). The ghost already
        // refused out-of-range days; the server re-enforces the rule.
        const hi = source.habit;
        const prior = { start: hi.start_at, end: hi.end_at };
        const endIso = localDateTimeIso(
          dayDate,
          target.startMinutes + target.durationMinutes,
        );
        applyLocal((d) => ({
          ...d,
          habit_instances: d.habit_instances.map((x) =>
            x.id === hi.id ? { ...x, start_at: startIso, end_at: endIso } : x,
          ),
        }));
        warnOverlap(target, hi.time_entry_id ?? undefined);
        void runMutation(async () => {
          await api.moveHabitInstance(hi.id, { start: startIso });
          show({
            kind: 'info',
            message: `Moved “${hi.habit_title}” to ${fmtDate(dayDate)} ${fmtTime(startIso)}`,
            undo: async () => {
              await api.moveHabitInstance(hi.id, { start: prior.start });
              await refetchAll();
            },
          });
        });
      } else if (source.kind === 'place-goal') {
        placeGoalAt(source.goal, target);
      } else if (source.kind === 'place-habit') {
        placeHabitAt(source.habit, target);
      } else {
        placeTaskAt(source.task, target);
      }
    },
    [days, applyLocal, runMutation, warnOverlap, show, refetchAll, placeTaskAt, placeGoalAt, placeHabitAt],
  );

  const { ghost, gridRef, startDrag, dragging } = useTimelineDrag({
    onDrop,
    onDragStateChange: setDragActive,
  });

  const confirmPlacement = useCallback(
    (p: Placement) =>
      runMutation(async () => {
        await api.confirmPlacement(p.time_entry_id);
        show({ kind: 'info', message: `Confirmed “${placementLabel(p)}”` });
      }),
    [runMutation, show],
  );

  const skipPlacement = useCallback(
    (p: Placement) =>
      runMutation(async () => {
        const { deleted } = await api.skipPlacement(p.time_entry_id);
        show({
          kind: 'info',
          message: `Skipped “${placementLabel(p)}”`,
          undo: deleted.task_id
            ? async () => {
                await api.placeTask({
                  task_id: deleted.task_id!,
                  start: deleted.start_at,
                  end: deleted.end_at,
                });
                await refetchAll();
              }
            : undefined,
        });
      }),
    [runMutation, show, refetchAll],
  );

  // Habit done/skip (#118) mirror confirm/skip; both undo via /reopen —
  // the GUI-only path back to PLANNED (skip deleted the entry, so undo
  // re-inserts it at the scheduled slot server-side).
  const completeHabit = useCallback(
    (hi: HabitInstance) =>
      runMutation(async () => {
        await api.completeHabitInstance(hi.id);
        show({
          kind: 'info',
          message: `Done “${hi.habit_title}”`,
          undo: async () => {
            await api.reopenHabitInstance(hi.id);
            await refetchAll();
          },
        });
      }),
    [runMutation, show, refetchAll],
  );

  const skipHabit = useCallback(
    (hi: HabitInstance) =>
      runMutation(async () => {
        await api.skipHabitInstance(hi.id);
        show({
          kind: 'info',
          message: `Skipped “${hi.habit_title}”`,
          undo: async () => {
            await api.reopenHabitInstance(hi.id);
            await refetchAll();
          },
        });
      }),
    [runMutation, show, refetchAll],
  );

  const startPlaceDrag = useCallback(
    (e: React.PointerEvent, task: Task) => {
      if (viewMode !== 'timeline') return;
      startDrag(e, {
        kind: 'place',
        task,
        color: meta[task.project_id]?.color ?? '#58a6ff',
      });
    },
    [viewMode, startDrag, meta],
  );

  const startPlaceGoalDrag = useCallback(
    (e: React.PointerEvent, goal: Goal) => {
      if (viewMode !== 'timeline') return;
      startDrag(e, {
        kind: 'place-goal',
        goal,
        color: meta[goal.project_id]?.color ?? '#58a6ff',
      });
    },
    [viewMode, startDrag, meta],
  );

  const startPlaceHabitDrag = useCallback(
    (e: React.PointerEvent, habit: HabitScore) => {
      if (viewMode !== 'timeline') return;
      startDrag(e, {
        kind: 'place-habit',
        habit,
        color: meta[habit.project_id]?.color ?? '#58a6ff',
      });
    },
    [viewMode, startDrag, meta],
  );

  // Click-an-empty-slot placement (#138) — the no-drag path. The
  // picker offers the same placeable set the panel does and places
  // at the clicked, snapped slot.
  const [picker, setPicker] = useState<{
    dayIndex: number;
    startMinutes: number;
    x: number;
    y: number;
  } | null>(null);

  const onEmptyClick = useCallback(
    (dayIndex: number, startMinutes: number, at: { x: number; y: number }) => {
      if (dragging) return;
      setPicker({ dayIndex, startMinutes, x: at.x, y: at.y });
    },
    [dragging],
  );
  // The slot preview (#177): the clicked slot, at the highlighted
  // row's default duration, drawn on the grid while the picker is open.
  const [pickerDuration, setPickerDuration] = useState<number | null>(null);
  const closePicker = useCallback(() => {
    setPicker(null);
    setPickerDuration(null);
  }, []);
  const slotHighlight = useMemo(
    () =>
      picker && pickerDuration !== null
        ? { dayIndex: picker.dayIndex, startMinutes: picker.startMinutes, durationMinutes: pickerDuration }
        : null,
    [picker, pickerDuration],
  );

  return (
    <>
      <TopBar
        route="week"
        weekHrefFor={(path) => weekHref(path, weekStart)}
        categoryView={categoryView}
        setCategoryView={setCategoryView}
        center={
          <>
            <button className="nav-btn icon" onClick={() => gotoWeek(addDays(weekStart, -7))} aria-label="Previous week">
              ‹
            </button>
            <span className="week-label">
              {data ? `${fmtDate(data.start)} – ${fmtDate(data.end)}` : '…'}
            </span>
            <button className="nav-btn icon" onClick={() => gotoWeek(addDays(weekStart, 7))} aria-label="Next week">
              ›
            </button>
            <button className="nav-btn" onClick={gotoToday}>
              Today
            </button>
            {data && <SyncBadge lastSync={data.last_sync} />}
          </>
        }
        right={
          <>
            <div className="seg" role="group" aria-label="Layout">
              <button
                className={`nav-btn${viewMode === 'timeline' ? ' active' : ''}`}
                onClick={() => setViewMode('timeline')}
              >
                Timeline
              </button>
              <button
                className={`nav-btn${viewMode === 'compact' ? ' active' : ''}`}
                onClick={() => setViewMode('compact')}
              >
                Compact
              </button>
            </div>
            <button
              className={`nav-btn${panelOpen ? ' active' : ''}`}
              onClick={() => setPanelOpen(!panelOpen)}
              title="Show pending tasks"
            >
              Tasks
            </button>
          </>
        }
      />

      {error && <div className="empty">Error: {error}</div>}
      {filtered && days && (
        <div className={`week-layout${railCollapsed ? ' rail-is-collapsed' : ''}`}>
          <EnvelopeRail
            envelopes={railEnvelopes}
            supply={data?.supply ?? null}
            meta={meta}
            collapsed={railCollapsed}
            onToggle={toggleRail}
            budgetHref={weekHref('#/budget', weekStart)}
          />
          <main className="week-main">
            {viewMode === 'compact' ? (
              <CompactGrid days={days} meta={meta} goalsById={goalsById} states={states} />
            ) : (
              <WeekTimeline
                days={days}
                meta={meta}
                goalsById={goalsById}
                states={states}
                ghost={ghost}
                gridRef={gridRef}
                dragging={dragging}
                onStartDrag={startDrag}
                onConfirm={confirmPlacement}
                onSkip={skipPlacement}
                onCompleteHabit={completeHabit}
                onSkipHabit={skipHabit}
                onEmptyClick={onEmptyClick}
                slotHighlight={slotHighlight}
              />
            )}
          </main>
        </div>
      )}
      {picker && days && (
        <PlacePicker
          tasks={panelTasks.tasks}
          goals={filtered?.goals ?? []}
          habits={filtered?.habit_scores ?? []}
          meta={panelTasks.meta}
          categoryView={categoryView}
          anchor={{
            x: picker.x,
            y: picker.y,
            dayLabel: fmtDate(days[picker.dayIndex].date),
            timeLabel: fmtTime(
              localDateTimeIso(days[picker.dayIndex].date, picker.startMinutes),
            ),
          }}
          onPickTask={(t) => {
            placeTaskAt(t, {
              dayIndex: picker.dayIndex,
              startMinutes: picker.startMinutes,
              durationMinutes: t.duration_minutes,
            });
            closePicker();
          }}
          onPickGoal={(g) => {
            placeGoalAt(g, {
              dayIndex: picker.dayIndex,
              startMinutes: picker.startMinutes,
              durationMinutes: g.min_chunk_minutes ?? 60,
            });
            closePicker();
          }}
          onPickHabit={(h) => {
            placeHabitAt(h, {
              dayIndex: picker.dayIndex,
              startMinutes: picker.startMinutes,
              durationMinutes: h.duration_minutes,
            });
            closePicker();
          }}
          onHighlight={setPickerDuration}
          onClose={closePicker}
        />
      )}
      {panelOpen && (
        <TaskPanel
          tasks={panelTasks.tasks}
          meta={panelTasks.meta}
          categoryView={categoryView}
          onClose={() => setPanelOpen(false)}
          actions={taskActions}
          onDragStart={viewMode === 'timeline' ? startPlaceDrag : undefined}
          onGoalDragStart={viewMode === 'timeline' ? startPlaceGoalDrag : undefined}
          onHabitDragStart={viewMode === 'timeline' ? startPlaceHabitDrag : undefined}
          goals={filtered?.goals ?? []}
          habitScores={filtered?.habit_scores ?? []}
        />
      )}
    </>
  );
}
