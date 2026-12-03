import { useCallback, useEffect, useRef, useState } from 'react';
import * as api from '../api';
import type { WrappedPayload } from '../types';
import { parseYearFromHash } from '../lib/route';
import { buildDeck, wrappedHref, type WrappedCard } from '../lib/wrapped-deck';
import { AXIS_LABELS, clockWord, dayWord, hoursWord, pct } from '../lib/wrapped-copy';
import { shareSpec } from '../lib/wrapped-share-spec';
import { downloadBlob, renderSharePng, themeColors } from '../lib/wrapped-share';
import { fmtHours } from '../lib/dates';
import './wrapped.css';

/**
 * Wrapped (`#/wrapped`) — a full-screen, tap-through deck of review
 * cards for one calendar year. Every number is the `/api/wrapped`
 * payload the `get_wrapped` MCP tool shares; the server decides which
 * cards have data (`deck`), this view only renders them in order with
 * copy from `lib/wrapped-copy`. No polling: a story is a snapshot.
 *
 * Navigation: arrow keys, Space/Enter, Home/End, Escape to leave;
 * tap the left third to go back, anywhere else to advance; swipe on
 * touch. Nothing auto-advances. Download renders the current card to
 * a PNG on a canvas and hands it to the browser; nothing is uploaded.
 */
export function WrappedView({
  categoryView,
  setCategoryView,
}: {
  categoryView: string;
  setCategoryView: (v: string) => void;
}) {
  const year = parseYearFromHash(window.location.hash);
  const category = categoryView === 'all' ? null : categoryView;
  const [data, setData] = useState<WrappedPayload | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [index, setIndex] = useState(0);
  const [busy, setBusy] = useState(false);
  const touch = useRef<{ x: number; y: number } | null>(null);

  useEffect(() => {
    let live = true;
    api
      .fetchWrapped(year, category)
      .then((p) => {
        if (!live) return;
        setData(p);
        setIndex(0);
        setError(null);
      })
      .catch((err) => live && setError(err instanceof Error ? err.message : String(err)));
    return () => {
      live = false;
    };
  }, [year, category]);

  const cards = data ? buildDeck(data) : [];
  const count = cards.length;
  const go = useCallback(
    (delta: number) => setIndex((i) => Math.max(0, Math.min(count - 1, i + delta))),
    [count],
  );
  const exit = useCallback(() => {
    window.location.hash = '#/';
  }, []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLElement && ['INPUT', 'TEXTAREA', 'BUTTON', 'A'].includes(e.target.tagName) && e.key !== 'Escape') return;
      switch (e.key) {
        case 'ArrowRight':
        case ' ':
        case 'Enter':
          e.preventDefault();
          go(1);
          break;
        case 'ArrowLeft':
          e.preventDefault();
          go(-1);
          break;
        case 'Home':
          setIndex(0);
          break;
        case 'End':
          setIndex(Math.max(0, count - 1));
          break;
        case 'Escape':
          exit();
          break;
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [go, exit, count]);

  const onPointerDown = (e: React.PointerEvent) => {
    touch.current = { x: e.clientX, y: e.clientY };
  };
  const onPointerUp = (e: React.PointerEvent) => {
    const start = touch.current;
    touch.current = null;
    if (!start) return;
    const dx = e.clientX - start.x;
    const dy = e.clientY - start.y;
    if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(dy)) {
      go(dx < 0 ? 1 : -1);
      return;
    }
    if (Math.abs(dx) < 8 && Math.abs(dy) < 8) {
      const el = e.currentTarget as HTMLElement;
      const rect = el.getBoundingClientRect();
      go(e.clientX - rect.left < rect.width / 3 ? -1 : 1);
    }
  };

  const download = async () => {
    if (!data || !cards[index]) return;
    setBusy(true);
    try {
      const spec = shareSpec(cards[index], data);
      const blob = await renderSharePng(spec, themeColors());
      downloadBlob(blob, spec.filename);
    } finally {
      setBusy(false);
    }
  };

  const shownYear = data?.year ?? year ?? new Date().getFullYear();
  const card = cards[index];

  return (
    <div className="wrapped" role="region" aria-roledescription="carousel" aria-label={`Calendrome Wrapped ${shownYear}`}>
      <div className="wr-progress" aria-hidden="true">
        {cards.map((c, i) => (
          <span key={c.id} className={`wr-seg${i < index ? ' done' : ''}${i === index ? ' now' : ''}`} />
        ))}
      </div>
      <div className="wr-stage" onPointerDown={onPointerDown} onPointerUp={onPointerUp}>
        {error ? (
          <section className="wr-card wr-tone-0" data-card="error">
            <p className="wr-kicker">Wrapped</p>
            <h2 className="wr-headline">Could not load.</h2>
            <p className="wr-body">{error}</p>
          </section>
        ) : !data || !card ? (
          <section className="wr-card wr-tone-0" data-card="loading">
            <p className="wr-kicker">{shownYear} Wrapped</p>
            <h2 className="wr-headline">Counting…</h2>
          </section>
        ) : (
          <Card key={`${card.id}-${index}`} card={card} index={index} data={data} />
        )}
        <p className="sr-only" aria-live="polite">
          Card {index + 1} of {count}
        </p>
      </div>
      <div className="wr-bar">
        <a className="nav-btn" href="#/" title="Back to the week (Esc)">
          Exit
        </a>
        <div className="seg" role="group" aria-label="Category view">
          <button
            className={`nav-btn${categoryView === 'work' ? ' active' : ''}`}
            onClick={() => setCategoryView('work')}
            title="Only work projects (screen-share safe)"
          >
            Work
          </button>
          <button
            className={`nav-btn${categoryView === 'all' ? ' active' : ''}`}
            onClick={() => setCategoryView('all')}
            title="Every category"
          >
            All
          </button>
        </div>
        <div className="wr-year">
          <a className="nav-btn" href={wrappedHref(shownYear - 1)} title="Previous year" aria-label="Previous year">
            ‹
          </a>
          <span className="wr-year-label">{shownYear}</span>
          <a className="nav-btn" href={wrappedHref(shownYear + 1)} title="Next year" aria-label="Next year">
            ›
          </a>
        </div>
        <div className="wr-nav">
          <button className="nav-btn" onClick={() => go(-1)} disabled={index === 0} aria-label="Previous card">
            Back
          </button>
          <button className="nav-btn" onClick={() => go(1)} disabled={index >= count - 1} aria-label="Next card">
            Next
          </button>
          <button className="nav-btn wr-download" onClick={download} disabled={!card || busy} title="Save this card as a PNG with the numbers blurred, for sharing">
            {busy ? 'Saving…' : 'Download PNG'}
          </button>
        </div>
      </div>
    </div>
  );
}

function Card({ card, index, data }: { card: WrappedCard; index: number; data: WrappedPayload }) {
  const { copy } = card;
  return (
    <section className={`wr-card wr-tone-${index % 4}`} data-card={card.id}>
      <p className="wr-kicker">{copy.kicker}</p>
      <h2 className="wr-headline">{copy.headline}</h2>
      <Visual card={card} data={data} />
      <p className="wr-body">{copy.body}</p>
      {copy.footnote && <p className="wr-footnote">{copy.footnote}</p>}
    </section>
  );
}

function Bars({ values, labels, highlight }: { values: number[]; labels?: (i: number) => string; highlight?: number }) {
  const max = Math.max(...values, 1);
  return (
    <div className="wr-bars" role="img" aria-label="Bar chart">
      {values.map((v, i) => (
        <span
          key={i}
          className={`wr-bar-col${i === highlight ? ' hot' : ''}`}
          style={{ height: `${Math.max(v > 0 ? 3 : 0, (v / max) * 100)}%` }}
          title={labels ? `${labels(i)}: ${fmtHours(v)}` : fmtHours(v)}
        />
      ))}
    </div>
  );
}

function Visual({ card, data }: { card: WrappedCard; data: WrappedPayload }) {
  switch (card.id) {
    case 'top_projects': {
      const s = data.top_projects!;
      return (
        <ol className="wr-list">
          {s.projects.map((p, i) => (
            <li key={p.project_id} className="wr-row">
              <span className="wr-rank">{i + 1}</span>
              <span className="wr-dot" style={{ background: p.color ?? 'var(--st-neutral)' }} />
              <span className="wr-row-title">{p.name}</span>
              <span className="wr-row-val">{fmtHours(p.minutes)}</span>
              <span className="wr-row-bar" style={{ width: `${Math.round(p.share * 100)}%` }} />
            </li>
          ))}
        </ol>
      );
    }
    case 'archetype': {
      const a = data.archetype!;
      const axes = [
        ['planning', a.axes.planning.letter],
        ['chronotype', a.axes.chronotype.letter],
        ['estimate', a.axes.estimate.letter],
        ['focus', a.axes.focus.letter],
      ] as const;
      return (
        <div className="wr-letters">
          {axes.map(([axis, letter]) => (
            <div key={axis} className="wr-letter">
              <span className="wr-letter-big">{letter}</span>
              <span className="wr-letter-name">{(AXIS_LABELS[axis] as Record<string, string>)[letter]}</span>
            </div>
          ))}
        </div>
      );
    }
    case 'shape': {
      const s = data.shape!;
      const peak = s.weeks.findIndex((w) => w.week_start === s.peak.week_start);
      return <Bars values={s.weeks.map((w) => w.minutes)} labels={(i) => `Week of ${dayWord(s.weeks[i].week_start)}`} highlight={peak} />;
    }
    case 'deep_hour': {
      const d = data.deep_hour!;
      return <Bars values={d.by_hour} labels={(i) => clockWord(i)} highlight={d.peak_hour} />;
    }
    case 'got_away': {
      const g = data.got_away!;
      return (
        <div className="wr-stats">
          <Stat label="Sessions" value={String(g.sessions)} />
          <Stat label="Hours" value={fmtHours(g.minutes)} />
          <Stat label="First to last" value={`${dayWord(g.first_session)} to ${dayWord(g.last_session)}`} />
        </div>
      );
    }
    case 'habits': {
      const h = data.habits!;
      return (
        <ul className="wr-list">
          {h.habits.filter((x) => x.completed > 0).slice(0, 5).map((x) => (
            <li key={x.habit_id} className="wr-row">
              <span className="wr-row-title">{x.title}</span>
              <span className="wr-row-val">
                {x.completed} done{x.longest_streak_weeks >= 2 ? `, ${x.longest_streak_weeks}w streak` : ''}
              </span>
            </li>
          ))}
        </ul>
      );
    }
    case 'goals': {
      const g = data.goals!;
      return (
        <ul className="wr-list">
          {g.goals.slice(0, 4).map((x) => (
            <li key={x.goal_id} className="wr-row">
              <span className="wr-row-title">{x.title}</span>
              <span className="wr-row-val">{hoursWord(x.confirmed_minutes)}</span>
              {x.flavor === 'by_date' && x.target_minutes > 0 && (
                <span className="wr-row-bar" style={{ width: `${Math.min(100, Math.round((x.confirmed_minutes / x.target_minutes) * 100))}%` }} />
              )}
            </li>
          ))}
        </ul>
      );
    }
    case 'weeks_kept': {
      const w = data.weeks_kept!;
      return (
        <div className="wr-stats">
          <Stat label="Kept" value={String(w.kept)} />
          <Stat label="Counted" value={String(w.counted)} />
          <Stat label="Rate" value={pct(w.counted ? w.kept / w.counted : 0)} />
        </div>
      );
    }
    case 'agents': {
      const a = data.agents!;
      return (
        <div className="wr-stats">
          <Stat label="Runs" value={String(a.runs)} />
          <Stat label="Succeeded" value={String(a.succeeded)} />
          <Stat label="Failed" value={String(a.failed)} />
        </div>
      );
    }
    case 'intro': {
      const t = data.totals;
      if (!t.tracked_minutes) return null;
      const tiles = [
        ['Work', t.work_minutes],
        ['Goals', t.goal_minutes],
        ['Habits', t.habit_minutes],
      ].filter(([, m]) => (m as number) > 0) as [string, number][];
      if (tiles.length < 2) return null;
      return (
        <div className="wr-stats" style={{ gridTemplateColumns: `repeat(${tiles.length}, 1fr)` }}>
          {tiles.map(([label, m]) => (
            <Stat key={label} label={label} value={fmtHours(m)} />
          ))}
        </div>
      );
    }
    default:
      return null;
  }
}

function Stat({ label, value }: { label: string; value: string }) {
  return (
    <div className="wr-stat">
      <span className="wr-stat-val">{value}</span>
      <span className="wr-stat-label">{label}</span>
    </div>
  );
}
