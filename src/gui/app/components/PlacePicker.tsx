import { useEffect, useMemo, useState } from 'react';
import type { Goal, HabitScore, ProjectMeta, Task } from '../types';
import { colorOf } from '../lib/colors';
import { fmtDuration } from '../lib/dates';
import { blockProjects, pickerRows, stepHighlight, type PickerRow } from '../lib/picker-rows';
import { visibleTasks } from './TaskPanel';

const GROUP_LABEL: Record<PickerRow['kind'], string> = {
  task: 'Tasks',
  goal: 'Goals',
  habit: 'Habits',
  project: 'Project blocks',
};

/**
 * Empty-slot placement picker (#138, #177) — the no-drag path onto the
 * grid. Clicking empty timeline space opens this popover at the
 * pointer; picking a task, goal or habit places it at the clicked,
 * snapped slot. Offers exactly the placeable set the panel drags offer.
 *
 * #177: type-to-filter (title or project name), ArrowUp/ArrowDown move
 * a highlighted row (wrapping), Enter places it, Escape closes; hover
 * also highlights. The highlighted row's default duration is reported
 * through `onHighlight` so the timeline can preview the slot.
 */
export function PlacePicker({
  tasks,
  goals,
  habits,
  meta,
  categoryView,
  anchor,
  onPickTask,
  onPickGoal,
  onPickHabit,
  onPickProject,
  onHighlight,
  onClose,
}: {
  tasks: Task[];
  goals: Goal[];
  habits: HabitScore[];
  meta: ProjectMeta;
  categoryView: string;
  anchor: { x: number; y: number; dayLabel: string; timeLabel: string };
  onPickTask: (t: Task) => void;
  onPickGoal: (g: Goal) => void;
  onPickHabit: (h: HabitScore) => void;
  /** Place a task-less block against a project; omit to hide the rows. */
  onPickProject?: (p: { project_id: string; name: string }) => void;
  /** The highlighted row's default duration, or null when nothing matches. */
  onHighlight?: (durationMinutes: number | null) => void;
  onClose: () => void;
}) {
  const [query, setQuery] = useState('');
  const [highlight, setHighlight] = useState(0);

  const rows = useMemo(
    () =>
      pickerRows({
        tasks: visibleTasks(tasks, meta, categoryView),
        goals,
        habits,
        meta,
        query,
        projects: onPickProject ? blockProjects(meta, categoryView) : [],
      }),
    [tasks, goals, habits, meta, categoryView, query, onPickProject],
  );
  const current = rows[highlight] ?? null;

  useEffect(() => {
    onHighlight?.(current ? current.durationMinutes : null);
  }, [current, onHighlight]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  const pick = (row: PickerRow) => {
    if (row.kind === 'task') onPickTask(row.item);
    else if (row.kind === 'goal') onPickGoal(row.item);
    else if (row.kind === 'habit') onPickHabit(row.item);
    else onPickProject?.(row.item);
  };

  const onKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      setHighlight((h) => stepHighlight(h, e.key === 'ArrowDown' ? 1 : -1, rows.length));
    } else if (e.key === 'Enter') {
      e.preventDefault();
      if (current) pick(current);
    }
  };

  // Clamp so the popover stays on-screen when the click is near an edge.
  const W = 280;
  const MAXH = Math.round(window.innerHeight * 0.5);
  const left = Math.max(8, Math.min(anchor.x, window.innerWidth - W - 8));
  const top = Math.max(8, Math.min(anchor.y, window.innerHeight - MAXH - 8));

  return (
    <>
      <div className="place-picker-backdrop" onClick={onClose} />
      <div
        className="place-picker"
        style={{ left, top, width: W, maxHeight: MAXH }}
        role="dialog"
        aria-label="Place at this slot"
      >
        <div className="place-picker-head">
          Place at {anchor.dayLabel} {anchor.timeLabel}
        </div>
        <input
          type="search"
          className="place-picker-search"
          placeholder="Type to filter, Enter to place"
          aria-label="Filter"
          autoFocus
          value={query}
          onChange={(e) => {
            setQuery(e.target.value);
            setHighlight(0); // first match on every keystroke
          }}
          onKeyDown={onKeyDown}
        />
        <div className="place-picker-body" role="listbox">
          {rows.length === 0 && (
            <div className="empty">{query.trim() ? 'No match' : 'Nothing to place.'}</div>
          )}
          {rows.map((row, i) => {
            const groupStart = i === 0 || rows[i - 1].kind !== row.kind;
            const extra =
              row.kind === 'habit'
                ? `${row.item.remaining} left`
                : fmtDuration(row.durationMinutes);
            return (
              <div key={row.key}>
                {groupStart && <div className="place-picker-group">{GROUP_LABEL[row.kind]}</div>}
                <button
                  className={`place-picker-row${i === highlight ? ' highlight' : ''}`}
                  style={{ '--c': colorOf(meta, row.project_id) } as React.CSSProperties}
                  role="option"
                  aria-selected={i === highlight}
                  onMouseEnter={() => setHighlight(i)}
                  onClick={() => pick(row)}
                >
                  <span className="dot" />
                  <span className="task-title">{row.title}</span>
                  <span className="task-dur">{extra}</span>
                </button>
              </div>
            );
          })}
        </div>
      </div>
    </>
  );
}
