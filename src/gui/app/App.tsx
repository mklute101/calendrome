import { useEffect, useState } from 'react';
import { WeekView } from './components/WeekView';
import { TasksPage } from './components/TasksPage';
import { BudgetView } from './components/BudgetView';
import { InsightsView } from './components/InsightsView';
import { ToastProvider } from './components/Toasts';
import { TopBar } from './components/TopBar';
import { routeWeek, weekHref } from './lib/route';
import { getMonday } from './lib/dates';

type Route = 'week' | 'tasks' | 'budget' | 'insights';
type ViewMode = 'compact' | 'timeline';

function useHashRoute(): Route {
  const read = (): Route =>
    window.location.hash.startsWith('#/tasks')
      ? 'tasks'
      : window.location.hash.startsWith('#/budget')
        ? 'budget'
        : window.location.hash.startsWith('#/insights')
          ? 'insights'
          : 'week';
  const [route, setRoute] = useState<Route>(read);
  useEffect(() => {
    const onHash = () => setRoute(read());
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);
  return route;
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
  const route = useHashRoute();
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
        <BudgetView categoryView={categoryView} setCategoryView={setCategoryView} />
      ) : route === 'insights' ? (
        <InsightsView categoryView={categoryView} setCategoryView={setCategoryView} />
      ) : (
        <WeekView
          viewMode={viewMode}
          setViewMode={setViewMode}
          categoryView={categoryView}
          setCategoryView={setCategoryView}
        />
      )}
    </ToastProvider>
  );
}
