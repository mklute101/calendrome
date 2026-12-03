/**
 * Pure helpers for the week plan bar (docs/unified-envelope.md): the
 * mode switch's labels, the ceiling confirmation copy and which
 * kept-week lines are worth showing. Kept out of the component so the
 * wording rules are unit-tested.
 */
import type { KeptEnvelopeSummary, ModeCeiling, WeekMode, WeekPlanPayload } from '../types';

export const MODE_ORDER: WeekMode[] = ['light', 'perfect', 'normal', 'ambitious'];

export const MODE_LABEL: Record<WeekMode, string> = {
  light: 'Light',
  perfect: 'Perfect',
  normal: 'Normal',
  ambitious: 'Ambitious',
};

const MODE_HINT: Record<WeekMode, string> = {
  light: 'A light week: flexible envelopes ask less.',
  perfect: 'A perfect week: smaller targets, all of them hit.',
  normal: 'The standing targets.',
  ambitious: 'An ambitious week: flexible envelopes ask more.',
};

function hours(minutes: number): string {
  const h = minutes / 60;
  return `${Number.isInteger(h) ? h : Number(h.toFixed(2))}h`;
}

/** Tooltip for a mode button: what it means and the configured factor. */
export function modeTitle(mode: WeekMode, factors: Record<WeekMode, number>): string {
  const pct = Math.round((factors[mode] ?? 1) * 100);
  return `${MODE_HINT[mode]} Flexible targets at ${pct}%. Committed ceilings ask first.`;
}

/** One confirm-step row: "Client work: 10h to 5h (billable)". */
export function ceilingLine(c: ModeCeiling): string {
  return `${c.title}: ${hours(c.standing_minutes)} to ${hours(c.minutes)}${c.billable ? ' (billable)' : ''}`;
}

/** Lock state in plain words. */
export function lockLabel(plan: Pick<WeekPlanPayload, 'locked_at' | 'revisions' | 'finished'>): string {
  if (!plan.locked_at) return plan.finished ? 'Never locked' : 'Not locked';
  if (plan.revisions > 0) {
    return `Locked, revised ${plan.revisions} time${plan.revisions === 1 ? '' : 's'}`;
  }
  return 'Locked';
}

/**
 * The per-envelope lines the bar lists: everything with a verdict or a
 * deliberate snooze. Untargeted, inactive and unrecorded envelopes say
 * nothing useful and are dropped.
 */
export function summaryRows(envelopes: KeptEnvelopeSummary[]): KeptEnvelopeSummary[] {
  return envelopes.filter(
    (e) => e.status === 'kept' || e.status === 'missed' || e.status === 'over' || e.status === 'snoozed',
  );
}
