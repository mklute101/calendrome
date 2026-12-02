import type { ReactNode } from 'react';
import { useTheme } from '../hooks/useTheme';
import { THEME_LABEL } from '../lib/theme';

/**
 * The shared header: brand, the view tabs, whatever the view puts in
 * the middle (week navigation), and the right-hand cluster — the
 * Work/All category view (screen-share-safe default), the theme
 * toggle, and any view-specific buttons. One component so the three
 * routes stop carrying three hand-rolled copies of the same header.
 */
export function TopBar({
  route,
  weekHrefFor,
  center,
  right,
  categoryView,
  setCategoryView,
}: {
  route: 'week' | 'budget' | 'tasks' | 'insights' | 'wrapped';
  /** Builds a cross-view href that carries the week along (#120). */
  weekHrefFor: (path: string) => string;
  center?: ReactNode;
  right?: ReactNode;
  categoryView: string;
  setCategoryView: (v: string) => void;
}) {
  const [theme, cycleTheme] = useTheme();
  const tab = (key: typeof route, path: string, label: string, title: string) => (
    <a
      className={`nav-btn tab${route === key ? ' active' : ''}`}
      href={weekHrefFor(path)}
      title={title}
    >
      {label}
    </a>
  );
  return (
    <header className="topbar">
      <div className="nav-group">
        <h1>Calendrome</h1>
        <nav className="tabs" aria-label="Views">
          {tab('week', '#/', 'Week', 'The week grid')}
          {tab('budget', '#/budget', 'Budget', 'Envelope budget view')}
          {tab('insights', '#/insights', 'Insights', 'How the week is going against projects, goals and habits')}
          {tab('wrapped', '#/wrapped', 'Wrapped', 'Your year in review')}
        </nav>
      </div>
      {center && <div className="nav-group nav-center">{center}</div>}
      <div className="nav-group nav-right">
        <div className="seg" role="group" aria-label="Category view">
          <button
            className={`nav-btn${categoryView === 'work' ? ' active' : ''}`}
            onClick={() => setCategoryView('work')}
            title="Show only work projects (screen-share safe)"
          >
            Work
          </button>
          <button
            className={`nav-btn${categoryView === 'all' ? ' active' : ''}`}
            onClick={() => setCategoryView('all')}
            title="Show every category"
          >
            All
          </button>
        </div>
        <button
          className="nav-btn theme-btn"
          onClick={cycleTheme}
          title={`Theme: ${THEME_LABEL[theme]} — click to change`}
          aria-label={`Theme: ${THEME_LABEL[theme]}`}
        >
          <span className="theme-dot" aria-hidden="true" />
          {THEME_LABEL[theme]}
        </button>
        {right}
      </div>
    </header>
  );
}
