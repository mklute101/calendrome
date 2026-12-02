/**
 * The pure half of the share card: what to draw for a given card.
 * Window-free so the server tsconfig (which compiles tests) can
 * typecheck it; the Canvas rendering lives in `wrapped-share.ts`.
 */
import type { WrappedPayload } from '../types';
import type { WrappedCard } from './wrapped-deck';

export interface ShareSpec {
  title: string;
  kicker: string;
  headline: string;
  body: string;
  footnote: string | null;
  footer: string;
  /** Optional bar series drawn under the headline (shape, deep hour, top projects). */
  bars: number[] | null;
  filename: string;
}

export function shareSpec(card: WrappedCard, payload: WrappedPayload): ShareSpec {
  let bars: number[] | null = null;
  if (card.id === 'shape' && payload.shape) bars = payload.shape.weeks.map((w) => w.minutes);
  else if (card.id === 'deep_hour' && payload.deep_hour) bars = payload.deep_hour.by_hour;
  else if (card.id === 'top_projects' && payload.top_projects) bars = payload.top_projects.projects.map((p) => p.minutes);
  return {
    title: `Calendrome Wrapped ${payload.year}`,
    kicker: card.copy.kicker,
    headline: card.copy.headline,
    body: card.copy.body,
    footnote: card.copy.footnote ?? null,
    footer: 'calendrome',
    bars,
    filename: `calendrome-wrapped-${payload.year}-${card.id.replace(/_/g, '-')}.png`,
  };
}

