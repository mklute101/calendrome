/**
 * Every sentence on a Wrapped card lives here. Templates are
 * deterministic: the same payload always produces the same deck, so
 * a card can be screenshotted twice and match. Numbers are formatted
 * on the way in; nothing here reads the clock or the window.
 *
 * The server builder (`src/wrapped.ts`) ships letters and minutes
 * only; archetype names and the roast's tone are GUI concerns.
 */
import type { WrappedCardId, WrappedPayload } from '../types';

export interface CardCopy {
  /** Small label above the headline ("Top project"). */
  kicker: string;
  /** The big line. */
  headline: string;
  /** One or two sentences under it. */
  body: string;
  /** Fine print, optional. */
  footnote?: string;
}

export const AXIS_LABELS = {
  planning: { P: 'Planner', I: 'Improviser' },
  chronotype: { L: 'Lark', O: 'Owl' },
  estimate: { D: 'Dreamer', R: 'Realist' },
  focus: { M: 'Monogamist', J: 'Juggler' },
} as const;

/** All sixteen four-letter types, planning-chronotype-estimate-focus. */
export const ARCHETYPE_NAMES: Record<string, string> = {
  PLDM: 'The Dawn Architect',
  PLDJ: 'The Morning Maximalist',
  PLRM: 'The Sunrise Accountant',
  PLRJ: 'The Breakfast Dispatcher',
  PODM: 'The Midnight Blueprint',
  PODJ: 'The Night-Shift Juggler',
  PORM: 'The Evening Ledger',
  PORJ: 'The Twilight Controller',
  ILDM: 'The Early Freestyler',
  ILDJ: 'The Dawn Octopus',
  ILRM: 'The Morning Realist',
  ILRJ: 'The Sunrise Scrambler',
  IODM: 'The Owl Who Dreams',
  IODJ: 'The Chaos Owl',
  IORM: 'The Late-Night Pragmatist',
  IORJ: 'The Midnight Plate-Spinner',
};

export function archetypeName(letters: string): string {
  const known = ARCHETYPE_NAMES[letters];
  if (known) return known;
  // Compose one from the axes so a surprising key never crashes a card.
  const chrono = letters[1] === 'O' ? 'Nocturnal' : 'Early';
  const plan = letters[0] === 'P' ? 'Planner' : 'Improviser';
  return `The ${chrono} ${plan}`;
}

const AXIS_BLURB = {
  P: 'You put it on the calendar before you did it.',
  I: 'You did it, then told the calendar.',
  L: 'Your best hours came before lunch.',
  O: 'Your best hours came after lunch.',
  D: 'Things took longer than you said they would.',
  R: 'Your estimates mostly held.',
  M: 'One project at a time, most days.',
  J: 'Several projects a day, most days.',
} as const;

export function axisBlurb(letter: string): string {
  return AXIS_BLURB[letter as keyof typeof AXIS_BLURB] ?? '';
}

/** "412 hours", "3.5 hours", "1 hour". */
export function hoursWord(minutes: number): string {
  const h = minutes / 60;
  const n = h >= 10 ? Math.round(h) : Number(h.toFixed(1));
  return `${n} ${n === 1 ? 'hour' : 'hours'}`;
}

export function pct(share: number): string {
  return `${Math.round(share * 100)}%`;
}

/** 14.5 -> "2:30 pm"; 9 -> "9 am". */
export function clockWord(hourDecimal: number): string {
  const h24 = Math.floor(hourDecimal) % 24;
  const m = Math.round((hourDecimal - Math.floor(hourDecimal)) * 60);
  const suffix = h24 < 12 ? 'am' : 'pm';
  const h12 = h24 % 12 === 0 ? 12 : h24 % 12;
  return m ? `${h12}:${String(m).padStart(2, '0')} ${suffix}` : `${h12} ${suffix}`;
}

export function hourRange(hour: number): string {
  return `${clockWord(hour)} to ${clockWord((hour + 1) % 24)}`;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "2026-03-02" -> "Mar 2". */
export function dayWord(iso: string): string {
  const [, m, d] = iso.split('-').map(Number);
  return `${MONTHS[m - 1]} ${d}`;
}

/** Working-day equivalents, the unit that makes an hour count land. */
export function asWorkdays(minutes: number): string {
  const days = minutes / 480;
  if (days < 1) return '';
  const n = days >= 10 ? Math.round(days) : Number(days.toFixed(1));
  return `That is ${n} eight-hour ${n === 1 ? 'day' : 'days'}.`;
}

export function copyFor(id: WrappedCardId, p: WrappedPayload): CardCopy {
  switch (id) {
    case 'intro': {
      const t = p.totals;
      if (t.tracked_minutes === 0) {
        return {
          kicker: `${p.year} Wrapped`,
          headline: 'A blank year.',
          body: 'Nothing confirmed in this year yet. Confirm a block and come back.',
        };
      }
      return {
        kicker: `${p.year} Wrapped`,
        headline: `${hoursWord(t.tracked_minutes)} on the record.`,
        body:
          `${t.worked_days} ${t.worked_days === 1 ? 'day' : 'days'} with confirmed time, ` +
          `${t.entries} blocks${t.first_day ? `, starting ${dayWord(t.first_day)}` : ''}. ` +
          asWorkdays(t.tracked_minutes),
        footnote: t.meeting_minutes ? `Plus ${hoursWord(t.meeting_minutes)} of meetings, which we are not counting against you.` : undefined,
      };
    }
    case 'top_projects': {
      const s = p.top_projects!;
      const top = s.projects[0];
      const second = s.projects[1];
      return {
        kicker: 'Top project',
        headline: top.name,
        body:
          `${hoursWord(top.minutes)}, ${pct(top.share)} of your project work. ` +
          (second ? `${second.name} came second with ${hoursWord(second.minutes)}.` : 'Nothing else came close, because nothing else existed.'),
        footnote: top.meeting_minutes ? `${hoursWord(top.meeting_minutes)} of its meetings not included.` : undefined,
      };
    }
    case 'archetype': {
      const a = p.archetype!;
      return {
        kicker: 'Your planning personality',
        headline: archetypeName(a.letters),
        body: a.letters.split('').map(axisBlurb).join(' '),
        footnote:
          `${pct(a.axes.planning.placement_share)} placed ahead, median start ${clockWord(a.axes.chronotype.median_start_hour)}, ` +
          `${a.axes.estimate.ratio}x your estimates, ${a.axes.focus.mean_projects_per_day} projects a day.`,
      };
    }
    case 'shape': {
      const s = p.shape!;
      const quiet = s.quietest && s.quietest.minutes === 0
        ? `The week of ${dayWord(s.quietest.week_start)} has nothing in it. We assume you were somewhere nice.`
        : s.quietest
          ? `Quietest full week: ${dayWord(s.quietest.week_start)}, ${hoursWord(s.quietest.minutes)}.`
          : '';
      return {
        kicker: 'The shape of your year',
        headline: `Week of ${dayWord(s.peak.week_start)}`,
        body: `Your biggest week: ${hoursWord(s.peak.minutes)}. ${quiet}`,
        footnote: s.longest_run_weeks > 1 ? `Longest unbroken run: ${s.longest_run_weeks} weeks in a row with confirmed work.` : undefined,
      };
    }
    case 'deep_hour': {
      const d = p.deep_hour!;
      const lean = d.morning_share >= 0.5 ? 'a morning person' : 'an afternoon person';
      return {
        kicker: 'Your deep-work hour',
        headline: hourRange(d.peak_hour),
        body: `${pct(d.peak_share)} of your work landed in this one hour. On balance you are ${lean}: ${pct(d.morning_share)} of your minutes came before noon.`,
      };
    }
    case 'got_away': {
      const g = p.got_away!;
      const span = g.span_days >= 1 ? ` across ${g.span_days} ${g.span_days === 1 ? 'day' : 'days'}` : '';
      const est = g.estimate_minutes > 0 && g.ratio >= 1.5
        ? ` You estimated ${hoursWord(g.estimate_minutes)}. It took ${g.ratio.toFixed(1)}x that.`
        : '';
      return {
        kicker: 'The one that would not end',
        headline: g.title,
        body: `${g.sessions} separate sessions${span}, ${hoursWord(g.minutes)} in all, before you finally closed it.${est}`,
        footnote: g.runner_up ? `Runner-up: ${g.runner_up.title}, ${g.runner_up.sessions} sessions.` : undefined,
      };
    }
    case 'habits': {
      const h = p.habits!;
      const best = h.habits.find((x) => x.habit_id === h.best.habit_id)!;
      const streak = h.best.longest_streak_weeks >= 2
        ? `Your longest streak: ${best.title}, ${h.best.longest_streak_weeks} weeks straight.`
        : `No habit held for two weeks in a row. Next year, then.`;
      return {
        kicker: 'Habits',
        headline: `${h.total_completed} ${h.total_completed === 1 ? 'check-in' : 'check-ins'}`,
        body: `${h.habits.filter((x) => x.completed > 0).length} ${h.habits.filter((x) => x.completed > 0).length === 1 ? 'habit' : 'habits'} with at least one completion. ${streak}`,
      };
    }
    case 'goals': {
      const g = p.goals!;
      const top = g.goals[0];
      return {
        kicker: 'Goals',
        headline: hoursWord(g.total_minutes),
        body:
          `Toward ${g.goals.length === 1 ? 'one goal' : `${g.goals.length} goals`}. ` +
          `Most of it went to ${top.title}: ${hoursWord(top.confirmed_minutes)}` +
          (top.flavor === 'by_date' && top.target_minutes > 0 ? ` of the ${hoursWord(top.target_minutes)} it asked for.` : '.'),
      };
    }
    case 'weeks_kept': {
      const w = p.weeks_kept!;
      const rate = w.counted ? w.kept / w.counted : 0;
      const tone = rate >= 0.75 ? 'Disciplined.' : rate >= 0.5 ? 'More hits than misses.' : 'Ambitious targets. We respect it.';
      return {
        kicker: 'Weeks kept',
        headline: `${w.kept} of ${w.counted}`,
        body: `${pct(rate)} of the weeks with a target ended inside it. ${tone}`,
        footnote: w.longest_run >= 2 ? `Best run: ${w.longest_run} kept weeks in a row.` : undefined,
      };
    }
    case 'agents': {
      const a = p.agents!;
      return {
        kicker: 'Agent hours',
        headline: hoursWord(a.minutes),
        body:
          `${a.runs} ${a.runs === 1 ? 'run' : 'runs'} finished while you did something else: ${a.succeeded} succeeded, ${a.failed} failed.` +
          (a.top_agent ? ` Busiest agent: ${a.top_agent}.` : ''),
        footnote: a.review_open ? `${a.review_open} still waiting for your review. Just saying.` : undefined,
      };
    }
    case 'roast': {
      const r = p.roast!;
      switch (r.kind) {
        case 'skipped_habit':
          return {
            kicker: 'A gentle word',
            headline: `${r.title}, skipped ${r.count} times`,
            body: 'The habit is still active. It believes in you more than you believe in it.',
          };
        case 'snoozed_envelope':
          return {
            kicker: 'A gentle word',
            headline: `${r.title}, snoozed ${r.count} weeks`,
            body: 'Snoozing is a decision. It is just not the one you told yourself you were making.',
          };
        case 'review_backlog':
          return {
            kicker: 'A gentle word',
            headline: `${r.count} blocks never confirmed`,
            body: `${hoursWord(r.minutes ?? 0)} of planned time ended without a verdict. They are still waiting, patiently, in the review list.`,
          };
        case 'estimate_miss':
          return {
            kicker: 'A gentle word',
            headline: `${r.title}: ${r.count}x the estimate`,
            body: `You said it would take a bit. It took ${hoursWord(r.minutes ?? 0)}. Everyone does this. You did it the most.`,
          };
      }
      break;
    }
    case 'outro': {
      const t = p.totals;
      const letters = p.archetype?.letters;
      return {
        kicker: `That was ${p.year}`,
        headline: letters ? `${hoursWord(t.tracked_minutes)}, ${archetypeName(letters)}` : hoursWord(t.tracked_minutes),
        body: t.tracked_minutes
          ? 'Every number came from a block you confirmed. If it is not on the calendar, it is not real; this was real.'
          : 'Nothing to wrap yet. Confirm a block or two and this deck fills itself in.',
        footnote: letters ? `Type ${letters}` : undefined,
      };
    }
  }
  return { kicker: '', headline: '', body: '' };
}
