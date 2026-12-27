# Week ambition: prototype results

Prototype for #234 (related: #243, #249). When you plan a week, say how
big the plan is next to the weeks you have actually had. It informs and
never blocks. Everything below is fictional data.

- Code: `src/ambition.ts` (`weekAmbition(db, weekStart)`), tests in
  `tests/ambition.test.ts`. Nothing calls it yet: no tool, no UI, no
  schema change.
- Simulation: `npm run build && node demo/play-ambition.mjs <empty-dir>`

## Recommendation

Use the **median of your last 6 normal weeks**.

1. Add up the hours in the plan: confirmed plus still scheduled.
2. Take the last 6 finished weeks that were not time off, and use the
   middle value of their confirmed hours. That is your usual week. Under
   3 such weeks, say "still learning".
3. A week is time off if it is empty, under half of your typical week,
   or has two or more workdays blocked and came out clearly smaller.
   Time off is left out. It never counts as a low week.
4. Within 15% of usual, or close to a size you managed twice in those 6
   weeks, is "in line". Above that, say how far above. If it beats every
   week on record, ask "Ready for that?". A slow climb gets "a small
   step up" until it reaches 1.5 times usual.

Projects, goals and habits follow the same rule with a 25% margin, and
only speak up when they are above it.

| Baseline | Messages that felt wrong, of 81 |
|---|---|
| Median of the last 6 normal weeks | 0 |
| Recency-weighted average of the last 6 normal weeks | 0 |
| Plain average of the last 4 calendar weeks | 4 |

**Read those zeros with care.** The first version scored 1, 1 and 11 of
50. The rule was then tuned on these same stories, and two stories (Lee,
Kai) were added because a reviewer broke it with them. They show the
known cases work, not that real weeks will.

Leaving out time off is what matters. The median and the weighted
average gave the same kind of message every week, so the simpler one
wins. The median also moves less: after one 60h week it says 40.5h is
usual, where the weighted average says 47.5h.

## Messages that felt wrong

- **Plain 4-week average, after time off.** "About 19 times your usual
  week" on coming back from leave, and "About 2.5 times your usual week"
  after two weeks away. This is the version proposed in #234, and the
  message that must never appear.
- **All three, for a chronic over-planner.** Sam gets "Ready for that?"
  in 12 of 13 weeks. Each one is true, so it is not marked wrong in the
  table, but by the third week it is nagging. The rule cannot fix this:
  it does not know what it said last week. The place that shows the
  message should say it once and then go quiet.

## "Most you've ever planned" is not possible yet

Past plans are not stored, and skipping a block deletes it. The message
says "more than you've logged in any week so far" instead. Saying
"planned" would need the planned total saved when the week is locked.

## What the reviewer broke

A separate agent attacked the first version. Fixed as a result:

- A long leave with 2h of check-in work a week became the "usual week"
  after 7 weeks, even when marked off.
- Alternating long and short weeks: every long week was called unusual.
- A climb of 14% a week was "a small step up" all the way to 96h.
- Planning on Sunday and on Monday could give different answers.
- Hours left unconfirmed make usual read low. The message now says so.
- Blocking two days for deep work was called "time off".

Known limits, left alone to keep the rule small:

- Unmarked light seasons (ten summer weeks at 10h, then 45h) still read
  as "About 4.5 times your usual week". Marking the weeks fixes it.
- Most of the last 6 weeks being unmarked, half-size weeks also lowers
  usual.
- After a permanent cut in hours, "lighter than your usual week" lasts
  about 5 weeks, and over 13 if the cut is more than 80%.
- Someone who never confirms time stays on "still learning".
- Blocked days in the coming week do not shrink what counts as usual.
- A plan slightly above two recent record weeks is "in line", not a
  record.

## Mockup

![Ambition bar: usual week, best week, this plan](ambition-bar-mockup.svg)

## Week by week

`Planned` and `Baseline` are as seen at the planning session. `Actual` is
what was confirmed by the end of that week. What counts as "wrong" was
written down per week in the script (`expect`) before its first run;
Lee and Kai were added later, after the review.

### Median of the last 6 normal weeks

0 of 81 messages felt wrong.

| Story | Week | Stretch | Planned | Baseline | Actual | Message shown | |
|---|---|---|---|---|---|---|---|
| avery | 2026-06-01 | steady | 32h | - | 30h | 32h planned. Still learning your usual week. |  |
| avery | 2026-06-08 | steady | 32h | - | 31h | 32h planned. Still learning your usual week; your biggest so far is 30h. |  |
| avery | 2026-06-15 | steady | 33h | - | 30h | 33h planned. Still learning your usual week; your biggest so far is 31h. |  |
| avery | 2026-06-22 | steady | 32h | 30h | 32h | In line with your recent weeks: 32h planned. |  |
| avery | 2026-06-29 | steady | 33h | 30.5h | 31h | In line with your recent weeks: 33h planned. |  |
| avery | 2026-07-06 | slow ramp | 35h | 31h | 34h | In line with your recent weeks: 35h planned. |  |
| avery | 2026-07-13 | slow ramp | 37h | 31h | 36h | A small step up: 37h planned, after 34h in your last normal week. |  |
| avery | 2026-07-20 | slow ramp | 40h | 31.5h | 39h | A small step up: 40h planned, after 36h in your last normal week. |  |
| avery | 2026-07-27 | slow ramp | 43h | 33h | 42h | A small step up: 43h planned, after 39h in your last normal week. |  |
| avery | 2026-08-03 | slow ramp | 46h | 35h | 45h | A small step up: 46h planned, after 42h in your last normal week. |  |
| avery | 2026-08-10 | huge week | 66h | 37.5h | 60h | This is more than you've logged in any week so far: 66h planned, your biggest is 45h. Ready for that?<br>Aurelia rebrand: 62.5h planned, usually about 34h. |  |
| avery | 2026-08-17 | after huge | 44h | 40.5h | 43h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-08-24 | vacation | 3h | 42.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| avery | 2026-08-31 | week back | 44h | 42.5h | 42h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-09-07 | steady | 43h | 42.5h | 42h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-09-14 | sick (unmarked) | 43h | 42.5h | 9h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-09-21 | week back | 42h | 42.5h | 41h | In line with your recent weeks: 42h planned. |  |
| avery | 2026-09-28 | new habit | 44h | 42.5h | 42h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-10-05 | steady | 43h | 42h | 42h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-10-12 | holiday, 2 days off | 27h | 42h | 26h | Part of this week is blocked off, with 27h planned. |  |
| avery | 2026-10-19 | week back | 44h | 42h | 43h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-10-26 | 2 weeks away (unmarked) | 0h | 42h | 0h | Nothing planned yet. |  |
| avery | 2026-11-02 | 2 weeks away (unmarked) | 0h | 42h | 0h | Nothing planned yet. |  |
| avery | 2026-11-09 | week back | 43h | 42h | 41h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-11-16 | easy week on purpose | 28h | 42h | 28h | Lighter than your usual week: 28h planned, usually about 42h. |  |
| avery | 2026-11-23 | ambitious | 56h | 41.5h | 47h | About 35% above your usual week: 56h planned, usually about 41.5h.<br>Aurelia rebrand: 50h planned, usually about 36h. |  |
| sam | 2026-06-01 | chronic over-planner | 46h | - | 28h | 46h planned. Still learning your usual week. |  |
| sam | 2026-06-08 | chronic over-planner | 48h | - | 30h | 48h planned. Still learning your usual week; your biggest so far is 28h. |  |
| sam | 2026-06-15 | chronic over-planner | 47h | - | 27h | 47h planned. Still learning your usual week; your biggest so far is 30h. |  |
| sam | 2026-06-22 | chronic over-planner | 50h | 28h | 31h | This is more than you've logged in any week so far: 50h planned, your biggest is 30h. Ready for that? (52.5h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 46.5h planned, usually about 24.5h. |  |
| sam | 2026-06-29 | chronic over-planner | 48h | 29h | 29h | This is more than you've logged in any week so far: 48h planned, your biggest is 31h. Ready for that? (71h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 44.5h planned, usually about 25.5h. |  |
| sam | 2026-07-06 | chronic over-planner | 46h | 29h | 28h | This is more than you've logged in any week so far: 46h planned, your biggest is 31h. Ready for that? (89.5h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 42.5h planned, usually about 25.5h. |  |
| sam | 2026-07-13 | chronic over-planner | 49h | 28.5h | 30h | This is more than you've logged in any week so far: 49h planned, your biggest is 31h. Ready for that? (106h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 45.5h planned, usually about 25h. |  |
| sam | 2026-07-20 | chronic over-planner | 48h | 29.5h | 27h | This is more than you've logged in any week so far: 48h planned, your biggest is 31h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 44.5h planned, usually about 26h. |  |
| sam | 2026-07-27 | chronic over-planner | 50h | 28.5h | 32h | This is more than you've logged in any week so far: 50h planned, your biggest is 31h. Ready for that? (111h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 46.5h planned, usually about 25h. |  |
| sam | 2026-08-03 | chronic over-planner | 47h | 29.5h | 29h | This is more than you've logged in any week so far: 47h planned, your biggest is 32h. Ready for that? (108h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 43.5h planned, usually about 26h. |  |
| sam | 2026-08-10 | chronic over-planner | 48h | 29h | 28h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 44.5h planned, usually about 25.5h. |  |
| sam | 2026-08-17 | chronic over-planner | 46h | 28.5h | 30h | This is more than you've logged in any week so far: 46h planned, your biggest is 32h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 42.5h planned, usually about 25h. |  |
| sam | 2026-08-24 | chronic over-planner | 49h | 29.5h | 29h | This is more than you've logged in any week so far: 49h planned, your biggest is 32h. Ready for that? (106.5h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 45.5h planned, usually about 26h. |  |
| sam | 2026-08-31 | chronic over-planner | 48h | 29h | 31h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (108.5h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 44.5h planned, usually about 25.5h. |  |
| sam | 2026-09-07 | chronic over-planner | 32h | 29.5h | 29h | In line with your recent weeks: 32h planned. |  |
| sam | 2026-09-14 | chronic over-planner | 48h | 29h | 28h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (90h in your recent weeks is still unconfirmed, so your usual may read low.)<br>Aurelia rebrand: 44.5h planned, usually about 25.5h. |  |
| noor | 2026-06-01 | new user, partial week | 12h | - | 10.5h | 12h planned. Still learning your usual week. |  |
| noor | 2026-06-08 | new user | 22h | - | 20h | 22h planned. Still learning your usual week; your biggest so far is 11h. |  |
| noor | 2026-06-15 | new user | 26h | - | 23h | 26h planned. Still learning your usual week; your biggest so far is 20h. |  |
| noor | 2026-06-22 | new user | 25h | - | 24h | 25h planned. Still learning your usual week; your biggest so far is 23h. |  |
| noor | 2026-06-29 | new user | 25h | 23h | 23h | In line with your recent weeks: 25h planned. |  |
| noor | 2026-07-06 | new user | 26h | 23h | 25h | In line with your recent weeks: 26h planned. |  |
| noor | 2026-07-13 | new user | 38h | 23h | 30h | This is more than you've logged in any week so far: 38h planned, your biggest is 25h. Ready for that?<br>Aurelia rebrand: 34.5h planned, usually about 19.5h. |  |
| noor | 2026-07-20 | new user | 26h | 23.5h | 24h | In line with your recent weeks: 26h planned. |  |
| lee | 2026-06-01 | steady | 40h | - | 38h | 40h planned. Still learning your usual week. |  |
| lee | 2026-06-08 | steady | 40h | - | 39h | 40h planned. Still learning your usual week; your biggest so far is 38h. |  |
| lee | 2026-06-15 | steady | 40h | - | 40h | 40h planned. Still learning your usual week; your biggest so far is 39h. |  |
| lee | 2026-06-22 | steady | 40h | 39h | 39h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-06-29 | steady | 40h | 39h | 38h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-06 | steady | 40h | 39h | 40h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-13 | steady | 40h | 39h | 39h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-20 | steady | 40h | 39h | 40h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-27 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-03 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-10 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-17 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-24 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-31 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-07 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-14 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-21 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-28 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-10-05 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-10-12 | week back | 38h | 39.5h | 36h | In line with your recent weeks: 38h planned. |  |
| lee | 2026-10-19 | week back | 40h | 39h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-06-01 | alternating, long | 40h | - | 39h | 40h planned. Still learning your usual week. |  |
| kai | 2026-06-08 | alternating, short | 24h | - | 24h | 24h planned. Still learning your usual week; your biggest so far is 39h. |  |
| kai | 2026-06-15 | alternating, long | 40h | - | 39h | 40h planned. Still learning your usual week; your biggest so far is 39h. |  |
| kai | 2026-06-22 | alternating, short | 24h | 39h | 24h | Lighter than your usual week: 24h planned, usually about 39h. |  |
| kai | 2026-06-29 | alternating, long | 40h | 31.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-07-06 | alternating, short | 24h | 39h | 24h | Lighter than your usual week: 24h planned, usually about 39h. |  |
| kai | 2026-07-13 | alternating, long | 40h | 31.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-07-20 | alternating, short | 24h | 31.5h | 24h | Lighter than your usual week: 24h planned, usually about 31.5h. |  |
| kai | 2026-07-27 | alternating, long | 40h | 31.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-08-03 | alternating, short | 24h | 31.5h | 24h | Lighter than your usual week: 24h planned, usually about 31.5h. |  |

### Recency-weighted average of the last 6 normal weeks

0 of 81 messages felt wrong.

| Story | Week | Stretch | Planned | Baseline | Actual | Message shown | |
|---|---|---|---|---|---|---|---|
| avery | 2026-06-01 | steady | 32h | - | 30h | 32h planned. Still learning your usual week. |  |
| avery | 2026-06-08 | steady | 32h | - | 31h | 32h planned. Still learning your usual week; your biggest so far is 30h. |  |
| avery | 2026-06-15 | steady | 33h | - | 30h | 33h planned. Still learning your usual week; your biggest so far is 31h. |  |
| avery | 2026-06-22 | steady | 32h | 30.5h | 32h | In line with your recent weeks: 32h planned. |  |
| avery | 2026-06-29 | steady | 33h | 31h | 31h | In line with your recent weeks: 33h planned. |  |
| avery | 2026-07-06 | slow ramp | 35h | 31h | 34h | In line with your recent weeks: 35h planned. |  |
| avery | 2026-07-13 | slow ramp | 37h | 32h | 36h | A small step up: 37h planned, after 34h in your last normal week. |  |
| avery | 2026-07-20 | slow ramp | 40h | 33.5h | 39h | A small step up: 40h planned, after 36h in your last normal week. |  |
| avery | 2026-07-27 | slow ramp | 43h | 35.5h | 42h | A small step up: 43h planned, after 39h in your last normal week. |  |
| avery | 2026-08-03 | slow ramp | 46h | 38h | 45h | A small step up: 46h planned, after 42h in your last normal week. |  |
| avery | 2026-08-10 | huge week | 66h | 40.5h | 60h | This is more than you've logged in any week so far: 66h planned, your biggest is 45h. Ready for that? |  |
| avery | 2026-08-17 | after huge | 44h | 47.5h | 43h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-08-24 | vacation | 3h | 46.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| avery | 2026-08-31 | week back | 44h | 46.5h | 42h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-09-07 | steady | 43h | 45.5h | 42h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-09-14 | sick (unmarked) | 43h | 44.5h | 9h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-09-21 | week back | 42h | 44.5h | 41h | In line with your recent weeks: 42h planned. |  |
| avery | 2026-09-28 | new habit | 44h | 43.5h | 42h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-10-05 | steady | 43h | 43h | 42h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-10-12 | holiday, 2 days off | 27h | 42h | 26h | Part of this week is blocked off, with 27h planned. |  |
| avery | 2026-10-19 | week back | 44h | 42h | 43h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-10-26 | 2 weeks away (unmarked) | 0h | 42h | 0h | Nothing planned yet. |  |
| avery | 2026-11-02 | 2 weeks away (unmarked) | 0h | 42h | 0h | Nothing planned yet. |  |
| avery | 2026-11-09 | week back | 43h | 42h | 41h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-11-16 | easy week on purpose | 28h | 42h | 28h | Lighter than your usual week: 28h planned, usually about 42h. |  |
| avery | 2026-11-23 | ambitious | 56h | 37h | 47h | About 50% above your usual week: 56h planned, usually about 37h. |  |
| sam | 2026-06-01 | chronic over-planner | 46h | - | 28h | 46h planned. Still learning your usual week. |  |
| sam | 2026-06-08 | chronic over-planner | 48h | - | 30h | 48h planned. Still learning your usual week; your biggest so far is 28h. |  |
| sam | 2026-06-15 | chronic over-planner | 47h | - | 27h | 47h planned. Still learning your usual week; your biggest so far is 30h. |  |
| sam | 2026-06-22 | chronic over-planner | 50h | 28h | 31h | This is more than you've logged in any week so far: 50h planned, your biggest is 30h. Ready for that? (52.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-06-29 | chronic over-planner | 48h | 29.5h | 29h | This is more than you've logged in any week so far: 48h planned, your biggest is 31h. Ready for that? (71h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-06 | chronic over-planner | 46h | 29h | 28h | This is more than you've logged in any week so far: 46h planned, your biggest is 31h. Ready for that? (89.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-13 | chronic over-planner | 49h | 29h | 30h | This is more than you've logged in any week so far: 49h planned, your biggest is 31h. Ready for that? (106h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-20 | chronic over-planner | 48h | 29h | 27h | This is more than you've logged in any week so far: 48h planned, your biggest is 31h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-27 | chronic over-planner | 50h | 28.5h | 32h | This is more than you've logged in any week so far: 50h planned, your biggest is 31h. Ready for that? (111h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-03 | chronic over-planner | 47h | 29.5h | 29h | This is more than you've logged in any week so far: 47h planned, your biggest is 32h. Ready for that? (108h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-10 | chronic over-planner | 48h | 29.5h | 28h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-17 | chronic over-planner | 46h | 29h | 30h | This is more than you've logged in any week so far: 46h planned, your biggest is 32h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-24 | chronic over-planner | 49h | 29.5h | 29h | This is more than you've logged in any week so far: 49h planned, your biggest is 32h. Ready for that? (106.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-31 | chronic over-planner | 48h | 29h | 31h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (108.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-09-07 | chronic over-planner | 32h | 30h | 29h | In line with your recent weeks: 32h planned. |  |
| sam | 2026-09-14 | chronic over-planner | 48h | 29.5h | 28h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (90h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| noor | 2026-06-01 | new user, partial week | 12h | - | 10.5h | 12h planned. Still learning your usual week. |  |
| noor | 2026-06-08 | new user | 22h | - | 20h | 22h planned. Still learning your usual week; your biggest so far is 11h. |  |
| noor | 2026-06-15 | new user | 26h | - | 23h | 26h planned. Still learning your usual week; your biggest so far is 20h. |  |
| noor | 2026-06-22 | new user | 25h | - | 24h | 25h planned. Still learning your usual week; your biggest so far is 23h. |  |
| noor | 2026-06-29 | new user | 25h | 23h | 23h | In line with your recent weeks: 25h planned. |  |
| noor | 2026-07-06 | new user | 26h | 23h | 25h | In line with your recent weeks: 26h planned. |  |
| noor | 2026-07-13 | new user | 38h | 23.5h | 30h | This is more than you've logged in any week so far: 38h planned, your biggest is 25h. Ready for that? |  |
| noor | 2026-07-20 | new user | 26h | 26h | 24h | In line with your recent weeks: 26h planned. |  |
| lee | 2026-06-01 | steady | 40h | - | 38h | 40h planned. Still learning your usual week. |  |
| lee | 2026-06-08 | steady | 40h | - | 39h | 40h planned. Still learning your usual week; your biggest so far is 38h. |  |
| lee | 2026-06-15 | steady | 40h | - | 40h | 40h planned. Still learning your usual week; your biggest so far is 39h. |  |
| lee | 2026-06-22 | steady | 40h | 39h | 39h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-06-29 | steady | 40h | 39h | 38h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-06 | steady | 40h | 38.5h | 40h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-13 | steady | 40h | 39h | 39h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-20 | steady | 40h | 39h | 40h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-27 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-03 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-10 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-17 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-24 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-31 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-07 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-14 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-21 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-28 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-10-05 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-10-12 | week back | 38h | 39.5h | 36h | In line with your recent weeks: 38h planned. |  |
| lee | 2026-10-19 | week back | 40h | 38.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-06-01 | alternating, long | 40h | - | 39h | 40h planned. Still learning your usual week. |  |
| kai | 2026-06-08 | alternating, short | 24h | - | 24h | 24h planned. Still learning your usual week; your biggest so far is 39h. |  |
| kai | 2026-06-15 | alternating, long | 40h | - | 39h | 40h planned. Still learning your usual week; your biggest so far is 39h. |  |
| kai | 2026-06-22 | alternating, short | 24h | 34h | 24h | Lighter than your usual week: 24h planned, usually about 34h. |  |
| kai | 2026-06-29 | alternating, long | 40h | 30h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-07-06 | alternating, short | 24h | 33.5h | 24h | Lighter than your usual week: 24h planned, usually about 33.5h. |  |
| kai | 2026-07-13 | alternating, long | 40h | 30h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-07-20 | alternating, short | 24h | 33h | 24h | Lighter than your usual week: 24h planned, usually about 33h. |  |
| kai | 2026-07-27 | alternating, long | 40h | 30h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-08-03 | alternating, short | 24h | 33h | 24h | Lighter than your usual week: 24h planned, usually about 33h. |  |

### Plain average of the last 4 calendar weeks

4 of 81 messages felt wrong.

| Story | Week | Stretch | Planned | Baseline | Actual | Message shown | |
|---|---|---|---|---|---|---|---|
| avery | 2026-06-01 | steady | 32h | - | 30h | 32h planned. Still learning your usual week. |  |
| avery | 2026-06-08 | steady | 32h | - | 31h | 32h planned. Still learning your usual week; your biggest so far is 30h. |  |
| avery | 2026-06-15 | steady | 33h | - | 30h | 33h planned. Still learning your usual week; your biggest so far is 31h. |  |
| avery | 2026-06-22 | steady | 32h | 30.5h | 32h | In line with your recent weeks: 32h planned. |  |
| avery | 2026-06-29 | steady | 33h | 31h | 31h | In line with your recent weeks: 33h planned. |  |
| avery | 2026-07-06 | slow ramp | 35h | 31h | 34h | In line with your recent weeks: 35h planned. |  |
| avery | 2026-07-13 | slow ramp | 37h | 32h | 36h | A small step up: 37h planned, after 34h in your last normal week. |  |
| avery | 2026-07-20 | slow ramp | 40h | 33.5h | 39h | A small step up: 40h planned, after 36h in your last normal week. |  |
| avery | 2026-07-27 | slow ramp | 43h | 35h | 42h | A small step up: 43h planned, after 39h in your last normal week. |  |
| avery | 2026-08-03 | slow ramp | 46h | 38h | 45h | A small step up: 46h planned, after 42h in your last normal week. |  |
| avery | 2026-08-10 | huge week | 66h | 40.5h | 60h | This is more than you've logged in any week so far: 66h planned, your biggest is 45h. Ready for that? |  |
| avery | 2026-08-17 | after huge | 44h | 46.5h | 43h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-08-24 | vacation | 3h | 47.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| avery | 2026-08-31 | week back | 44h | 37.5h | 42h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-09-07 | steady | 43h | 37h | 42h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-09-14 | sick (unmarked) | 43h | 32.5h | 9h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-09-21 | week back | 42h | 24h | 41h | In line with your recent weeks: 42h planned. |  |
| avery | 2026-09-28 | new habit | 44h | 33.5h | 42h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-10-05 | steady | 43h | 33.5h | 42h | In line with your recent weeks: 43h planned. |  |
| avery | 2026-10-12 | holiday, 2 days off | 27h | 33.5h | 26h | Part of this week is blocked off, with 27h planned. |  |
| avery | 2026-10-19 | week back | 44h | 38h | 43h | In line with your recent weeks: 44h planned. |  |
| avery | 2026-10-26 | 2 weeks away (unmarked) | 0h | 38.5h | 0h | Nothing planned yet. |  |
| avery | 2026-11-02 | 2 weeks away (unmarked) | 0h | 28h | 0h | Nothing planned yet. |  |
| avery | 2026-11-09 | week back | 43h | 17.5h | 41h | About 2.5 times your usual week: 43h planned, usually about 17.5h. | **WRONG** |
| avery | 2026-11-16 | easy week on purpose | 28h | 21h | 28h | In line with your recent weeks: 28h planned. | **WRONG** |
| avery | 2026-11-23 | ambitious | 56h | 17.5h | 47h | About 3 times your usual week: 56h planned, usually about 17.5h. |  |
| sam | 2026-06-01 | chronic over-planner | 46h | - | 28h | 46h planned. Still learning your usual week. |  |
| sam | 2026-06-08 | chronic over-planner | 48h | - | 30h | 48h planned. Still learning your usual week; your biggest so far is 28h. |  |
| sam | 2026-06-15 | chronic over-planner | 47h | - | 27h | 47h planned. Still learning your usual week; your biggest so far is 30h. |  |
| sam | 2026-06-22 | chronic over-planner | 50h | 28.5h | 31h | This is more than you've logged in any week so far: 50h planned, your biggest is 30h. Ready for that? (52.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-06-29 | chronic over-planner | 48h | 29h | 29h | This is more than you've logged in any week so far: 48h planned, your biggest is 31h. Ready for that? (71h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-06 | chronic over-planner | 46h | 29.5h | 28h | This is more than you've logged in any week so far: 46h planned, your biggest is 31h. Ready for that? (89.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-13 | chronic over-planner | 49h | 29h | 30h | This is more than you've logged in any week so far: 49h planned, your biggest is 31h. Ready for that? (106h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-20 | chronic over-planner | 48h | 29.5h | 27h | This is more than you've logged in any week so far: 48h planned, your biggest is 31h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-07-27 | chronic over-planner | 50h | 28.5h | 32h | This is more than you've logged in any week so far: 50h planned, your biggest is 31h. Ready for that? (111h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-03 | chronic over-planner | 47h | 29.5h | 29h | This is more than you've logged in any week so far: 47h planned, your biggest is 32h. Ready for that? (108h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-10 | chronic over-planner | 48h | 29.5h | 28h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-17 | chronic over-planner | 46h | 29h | 30h | This is more than you've logged in any week so far: 46h planned, your biggest is 32h. Ready for that? (107h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-24 | chronic over-planner | 49h | 30h | 29h | This is more than you've logged in any week so far: 49h planned, your biggest is 32h. Ready for that? (106.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-08-31 | chronic over-planner | 48h | 29h | 31h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (108.5h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| sam | 2026-09-07 | chronic over-planner | 32h | 29.5h | 29h | In line with your recent weeks: 32h planned. |  |
| sam | 2026-09-14 | chronic over-planner | 48h | 30h | 28h | This is more than you've logged in any week so far: 48h planned, your biggest is 32h. Ready for that? (90h in your recent weeks is still unconfirmed, so your usual may read low.) |  |
| noor | 2026-06-01 | new user, partial week | 12h | - | 10.5h | 12h planned. Still learning your usual week. |  |
| noor | 2026-06-08 | new user | 22h | - | 20h | 22h planned. Still learning your usual week; your biggest so far is 11h. |  |
| noor | 2026-06-15 | new user | 26h | - | 23h | 26h planned. Still learning your usual week; your biggest so far is 20h. |  |
| noor | 2026-06-22 | new user | 25h | - | 24h | 25h planned. Still learning your usual week; your biggest so far is 23h. |  |
| noor | 2026-06-29 | new user | 25h | 22.5h | 23h | In line with your recent weeks: 25h planned. |  |
| noor | 2026-07-06 | new user | 26h | 22.5h | 25h | In line with your recent weeks: 26h planned. |  |
| noor | 2026-07-13 | new user | 38h | 24h | 30h | This is more than you've logged in any week so far: 38h planned, your biggest is 25h. Ready for that? |  |
| noor | 2026-07-20 | new user | 26h | 25.5h | 24h | In line with your recent weeks: 26h planned. |  |
| lee | 2026-06-01 | steady | 40h | - | 38h | 40h planned. Still learning your usual week. |  |
| lee | 2026-06-08 | steady | 40h | - | 39h | 40h planned. Still learning your usual week; your biggest so far is 38h. |  |
| lee | 2026-06-15 | steady | 40h | - | 40h | 40h planned. Still learning your usual week; your biggest so far is 39h. |  |
| lee | 2026-06-22 | steady | 40h | 39h | 39h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-06-29 | steady | 40h | 39h | 38h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-06 | steady | 40h | 39h | 40h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-13 | steady | 40h | 39.5h | 39h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-20 | steady | 40h | 39h | 40h | In line with your recent weeks: 40h planned. |  |
| lee | 2026-07-27 | long leave | 3h | 39.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-03 | long leave | 3h | 30.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-10 | long leave | 3h | 21h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-17 | long leave | 3h | 11.5h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-24 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-08-31 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-07 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-14 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-21 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-09-28 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-10-05 | long leave | 3h | 2h | 2h | Part of this week is blocked off, with 3h planned. |  |
| lee | 2026-10-12 | week back | 38h | 2h | 36h | About 19 times your usual week: 38h planned, usually about 2h. | **WRONG** |
| lee | 2026-10-19 | week back | 40h | 10.5h | 39h | About 4 times your usual week: 40h planned, usually about 10.5h. | **WRONG** |
| kai | 2026-06-01 | alternating, long | 40h | - | 39h | 40h planned. Still learning your usual week. |  |
| kai | 2026-06-08 | alternating, short | 24h | - | 24h | 24h planned. Still learning your usual week; your biggest so far is 39h. |  |
| kai | 2026-06-15 | alternating, long | 40h | - | 39h | 40h planned. Still learning your usual week; your biggest so far is 39h. |  |
| kai | 2026-06-22 | alternating, short | 24h | 34h | 24h | Lighter than your usual week: 24h planned, usually about 34h. |  |
| kai | 2026-06-29 | alternating, long | 40h | 31.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-07-06 | alternating, short | 24h | 31.5h | 24h | Lighter than your usual week: 24h planned, usually about 31.5h. |  |
| kai | 2026-07-13 | alternating, long | 40h | 31.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-07-20 | alternating, short | 24h | 31.5h | 24h | Lighter than your usual week: 24h planned, usually about 31.5h. |  |
| kai | 2026-07-27 | alternating, long | 40h | 31.5h | 39h | In line with your recent weeks: 40h planned. |  |
| kai | 2026-08-03 | alternating, short | 24h | 31.5h | 24h | Lighter than your usual week: 24h planned, usually about 31.5h. |  |
