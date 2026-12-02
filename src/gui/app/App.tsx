import { useEffect, useState } from 'react';
import { WeekView } from './components/WeekView';
import { TasksPage } from './components/TasksPage';
import { BudgetView } from './components/BudgetView';
import { InsightsView } from './components/InsightsView';
import { WrappedView } from './components/WrappedView';
import { ToastProvider } from './components/Toasts';
import { TopBar } from './components/TopBar';
import { routeWeek, weekHref } from './lib/route';
import { getMonday } from './lib/dates';

type Route = 'week' | 'tasks' | 'budget' | 'insights' | 'wrapped';
type ViewMode = 'compact' | 'timeline';

/**
 * The route plus the hash's `week` param. The week is read only on
 * `hashchange` (an edited URL, a bookmark, a nav link); the views'
 * own navigation writes the week through replaceState, which fires
 * no event, so their state is not clobbered mid-session. Keying the
 * mounted view on this week remounts it when the URL's week changes
 * on the same route — otherwise `#/budget?week=…` edited in place
 * kept showing the old week.
 */
function useHashRoute(): { route: Route; hashWeek: string | null } {
  const read = () => ({
    route: (window.location.hash.startsWith('#/tasks')
      ? 'tasks'
      : window.location.hash.startsWith('#/budget')
        ? 'budget'
        : window.location.hash.startsWith('#/insights')
          ? 'insights'
          : window.location.hash.startsWith('#/wrapped')
            ? 'wrapped'
            : 'week') as Route,
    hashWeek: routeWeek(),
  });
  const [state, setState] = useState(read);
  useEffect(() => {
    const onHash = () => setState(read());
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);
  return state;
}

/** localStorage-backed preference — keys preserved from the legacy dashboard. */
function usePref<T extends string>(key: string, fallback: T): [T, (v: T) => void] {
  const [value, setValue] = useState<T>(
    () => (localStorage.getItem(key) as T) || fallback,
  );
  return [
    value,
    (v: T) => {
      localStorage.setItem(key, v);
      setValue(v);
    },
  ];
}

export default function App() {
  const { route, hashWeek } = useHashRoute();
  const viewKey = hashWeek ?? 'current';
  // Timeline is the interactive default (#138) — compact is a
  // read-only overview with no way to place or drag anything, so
  // landing there hid the entire placement feature. A stored
  // 'compact' pref (the user's explicit choice) is respected.
  const [viewMode, setViewMode] = usePref<ViewMode>('calendrome-view', 'timeline');
  // Default to "work" so casual screen-shares never leak personal stuff.
  const [categoryView, setCategoryView] = usePref<string>(
    'calendrome-category-view',
    'work',
  );

  return (
    <ToastProvider>
      {route === 'tasks' ? (
        <>
          <TopBar
            route="tasks"
            weekHrefFor={(path) => weekHref(path, routeWeek() ?? getMonday(new Date()))}
            categoryView={categoryView}
            setCategoryView={setCategoryView}
            center={<span className="week-label">Pending tasks</span>}
          />
          <TasksPage categoryView={categoryView} />
        </>
      ) : route === 'budget' ? (
        <BudgetView key={viewKey} categoryView={categoryView} setCategoryView={setCategoryView} />
      ) : route === 'insights' ? (
        <InsightsView key={viewKey} categoryView={categoryView} setCategoryView={setCategoryView} />
      ) : route === 'wrapped' ? (
        <WrappedView key={window.location.hash} categoryView={categoryView} setCategoryView={setCategoryView} />
      ) : (
        <WeekView
          key={viewKey}
          viewMode={viewMode}
          setViewMode={setViewMode}
          categoryView={categoryView}
          setCategoryView={setCategoryView}
        />
      )}
    </ToastProvider>
  );
}
