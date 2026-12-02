# Envelope skills review

Branch `overnight/envelope-skills`, on top of `overnight/unified-envelope`.
Plugin skills and docs only; nothing under `src/` was changed. Plugin
version 0.2.1 -> 0.3.0 (`plugin/.claude-plugin/plugin.json`,
`.claude-plugin/marketplace.json`).

Every `mcp__calendrome__*` name in `plugin/` and `docs/unified-envelope.md`
was checked against the tool list in `src/mcp/tools/index.ts` on this
branch: no unknown names. Argument and result field names were read from
the tool definitions and from the result types in `src/week-plan.ts`,
`src/layout.ts`, `src/assignments.ts` and `src/time-entry.ts`.

## What changed, per skill

### `/calendrome:week`

- States the fixed order up front: hours, then calendar, then tickets;
  and what an envelope, a ceiling, a floor, standing and this-week mean.
- Step 0 (last week's review): habit rows need `complete_habit_instance`
  after `confirm_placement`; `actual_minutes` only lands on the first
  confirm. Then closes last week with `get_week_summary`.
- Step 1 / 1.5: reads every calendar in `calendar_ids` and syncs the
  union in one `sync_calendar_events` call; window bounds carry their
  UTC offset.
- Step 2.5 is rebuilt as five parts:
  - 2.5a hours per envelope (`get_envelopes`, `assign_hours`,
    `pull_hours`, `get_supply` header). The table shows direction,
    standing, this week, and indents activities under their umbrella.
    States that an explicit assignment is the week's ask.
  - 2.5b week mode (`set_week_mode`), with the result fields to read
    back, and ceilings confirmed with one grouped question and
    `confirm_ceilings`.
  - 2.5c one-week snoozes (`snooze_envelope` / `unsnooze_envelope`).
    The old `assign_hours { minutes: null }` snooze example is gone.
  - 2.5d standing changes (`set_standing_target`,
    `list_target_history`).
  - 2.5e an explicit yes on the hours before any calendar work.
- Step 4: `propose_week_layout` as a proposal, applied only after
  approval (`apply: true`, or `only`, or block by block);
  `place_block` for envelopes whose tasks are not chosen; every floor
  settled (placed or snoozed) before the session ends.
- New Step 4.5: `lock_week_intent` as the last act of planning.
- Step 5: leads with `get_week_summary` and `get_kept_weeks`, then the
  timesheet export as before.
- Project auto-creation mentions `target_direction` and `billable`.

### `/calendrome:today`

- Step 0: the yesterday review queries one extra day and filters by
  local date (UTC day buckets); the wrap does the same for this
  evening's entries.
- New subsection on habit rows (confirm, then
  `complete_habit_instance`; skip via `skip_placement`, falling back to
  `skip_habit_instance`) and on already-confirmed rows.
- Step 1 / 1.5: several calendars, one sync call, offset-qualified
  window.
- New Step 2.7: the week's mode and snoozes, named once in the view.
- Quick block accepts an envelope with no task (`place_block`).
- New "Changing the week in one sentence": `set_week_mode` with the
  ceiling follow-up, `snooze_envelope`, `set_standing_target`.
- Wrap Step 4: progress against the locked intent mid-week; the
  kept-week line on the last day of the week.
- Removed a reference to a private note name in the wrap step.

### `/calendrome:block`

- Three intents instead of two: availability, task placement, and a
  task-less envelope block with its own workflow.
- Example prefixes in the prefix table are now fictional throughout.

### `/calendrome:status`

- Reads `get_envelopes`, `get_week_summary` and `get_kept_weeks` instead
  of `get_all_budgets`. Shows mode, lock state, snoozes, the kept-week
  line, and one envelope table. Explicitly read-only.

### `/calendrome:onboard`, `/calendrome:harvest-push`

- Onboard: one sentence on `target_direction` and `billable` at project
  creation.
- Harvest push: one example note replaced with a fictional one. No
  behaviour change.

### Docs

- `plugin/README.md`: skill table updated; new section listing each
  part of the model as implemented or planned.
- `docs/unified-envelope.md`: the planner-skills section and "where the
  prototype stops" now point at this branch.

## Things I was unsure about

1. **Habit skip wording.** On this branch `skip_placement` already
   skips a habit entry as its instance, and pending-review rows carry
   `habit_instance_id`. The skills say to use `skip_placement` and fall
   back to `skip_habit_instance` if the server refuses, so they also
   work against a server without that fix. If the fix is certain to
   ship with these skills, the fallback sentence can go.
2. **Confirm does not complete a habit instance.** The skills work
   around it with a second call. It would be simpler for
   `confirm_placement` to complete the linked instance; that is a
   server change and out of scope here.
3. **Correcting a confirmed entry.** The project notes describe an
   `update_time_entry` tool as decided, but it is not in the tool list
   on this branch. The skills use `delete_time_entry` plus `log_time`.
4. **When to ask about the week mode.** The skill asks only when the
   user has signalled an unusual week and otherwise assumes normal. The
   alternative is to ask every Monday.
5. **When the week locks.** The skill locks at the end of `/week`. The
   spec's open decision (an automatic lock when a week was never
   planned) is not reflected because nothing implements it.
6. **Last day of the week.** `/today` shows the kept-week line on "the
   last day of the week" and `/week` on Friday or the last working day.
   The skills leave the exact day to judgement; there is no setting for
   it.
7. **Layout sanity check.** `propose_week_layout` has no time-of-day
   preferences, so the skill tells the planner to review the proposal
   against the user's known rhythm before showing it. If the layout
   gains preferences, that paragraph should shrink.
8. **`calendar_ids` setting.** Both planner skills now read it. Onboard
   does not write it yet; it falls back to `calendar_id`.
9. **Status dropped `get_all_budgets`.** That tool keeps its older
   semantics for floor projects, so the dashboard reads
   `get_envelopes` only. Projects with no target show "no target".
10. **Website.** `website/` was not touched. Slash command names and
    install steps did not change, but the skill descriptions there may
    now be out of date.

## Tools the skills would benefit from that do not exist

- A way to edit a confirmed entry in place (`update_time_entry`).
- A single read for "this week's plan": mode, lock, and the list of
  snoozed envelopes. Today it takes `get_week_summary` plus
  `get_envelopes`.
- Time-of-day preferences for `propose_week_layout`.

Nothing in the skills calls a tool that is missing.

## Verification

- `npx vitest run` in this worktree: 59 files passed, 2 skipped; 702
  tests passed, 6 skipped. No test reads the skill text beyond the GUI
  autostart hook test, which passes.
- Tool-name check described above: clean.
