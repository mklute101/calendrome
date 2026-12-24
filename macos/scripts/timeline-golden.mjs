#!/usr/bin/env node
// Regenerates Tests/CalendromeKitTests/Timeline/TimelineGolden.swift: the
// outputs of the SPA's own timeline lib (src/gui/app/lib/*.ts), run under
// several timezones, so the Swift port is checked against the TypeScript
// instead of against a hand-copied expectation.
//
//   node macos/scripts/timeline-golden.mjs
//
// Needs the repo's node_modules (esbuild). Reads the recorded week fixture;
// touches no server and no database.
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, '../..');
const lib = join(repo, 'src/gui/app/lib');
const fixture = join(here, '../CalendromeKit/Tests/CalendromeKitTests/Fixtures/get/week.json');
const out = join(here, '../CalendromeKit/Tests/CalendromeKitTests/Timeline/TimelineGolden.swift');
const ZONES = ['America/Chicago', 'Asia/Kolkata', 'UTC', 'Pacific/Auckland'];

if (process.env.TIMELINE_GOLDEN_CHILD) {
  const m = await import(process.env.TIMELINE_GOLDEN_CHILD);
  process.stdout.write(JSON.stringify(m.run(JSON.parse(readFileSync(fixture, 'utf8')))));
  process.exit(0);
}

// esbuild lives in the main checkout when this runs from a worktree.
const esbuild = [repo, process.env.CALENDROME_REPO ?? '', resolve(repo, '../../..')]
  .map((r) => join(r, 'node_modules/.bin/esbuild'))
  .find((p) => existsSync(p));
if (!esbuild) throw new Error('esbuild not found: run npm install, or set CALENDROME_REPO');

const dir = mkdtempSync(join(tmpdir(), 'timeline-golden-'));
const entry = join(dir, 'entry.ts');
writeFileSync(
  entry,
  `
import * as g from '${lib}/geometry';
import * as d from '${lib}/dates';
import * as w from '${lib}/weekdays';
import { blockContent } from '${lib}/block-content';
import { layoutLane, laneLabel, fedStates } from '${lib}/agent-lane';
import { msUntilNextTick } from '${lib}/clock';

const STAMPS = [
  '2026-10-16T17:00:00Z', '2026-10-13T23:30:00Z', '2026-10-14T00:00:00Z', '2026-07-14T01:30:00Z',
  '2026-03-08T07:30:00Z', '2026-03-08T08:30:00Z', '2026-11-01T06:30:00Z', '2026-11-01T07:30:00Z',
  '2026-10-12T04:59:59Z', '2026-10-12T05:00:00Z', '2026-10-18T12:15:00.500Z', '2026-10-16T09:00:00-05:00',
  '2026-10-16T09:00:00', '2026-10-16T23:45', '2026-10-16', '2026-12-31T23:59:59Z', '2027-01-01T00:00:00+13:00',
];
const DATES = ['2026-10-12', '2026-03-08', '2026-11-01', '2026-12-31', '2026-02-28', '2024-02-29', '2026-04-05', '2026-09-27'];

export function run(week) {
  const ys = [];
  for (let y = -60; y <= 960; y += 3.5) ys.push(y);
  const days = w.buildDays(week, '2026-10-12');
  const overlaps = [];
  days.forEach((day, i) => {
    for (let s = 420; s < 1320; s += 45) {
      overlaps.push([i, s, s + 30, w.findOverlap(day, s, s + 30)]);
    }
  });
  const lanes = days.map((day) =>
    layoutLane(day.agent).map((b) => ({ key: b.item.key, top: b.top, height: b.height, chip: b.chip })),
  );
  return {
    offsetToMinutes: ys.map((y) => [y, g.offsetToMinutes(y)]),
    resize: ys.flatMap((y) => [420, 555, 1230].map((start) => {
      const raw = g.pxToMinutes(y) - (start - g.HOUR_START * 60);
      return [y, start, Math.max(g.SNAP_MINUTES, Math.round(raw / g.SNAP_MINUTES) * g.SNAP_MINUTES)];
    })),
    fmtHours: Array.from({ length: 400 }, (_, m) => d.fmtHours(m)),
    fmtDuration: Array.from({ length: 200 }, (_, m) => d.fmtDuration(m)),
    stamps: STAMPS.map((s) => {
      const dt = new Date(s);
      const dow = dt.getDay();
      return {
        s,
        epochMs: dt.getTime(),
        iso: dt.toISOString(),
        localDay: d.localISODate(dt),
        minutesOfDay: w.minutesOfDay(s),
        offset: g.timeToOffset(s),
        dayIndex: dow === 0 ? 6 : dow - 1,
        monday: d.getMonday(dt),
        fmtTime: d.fmtTime(s).replace(/\\u202f/g, ' '),
        resizeEnd: g.resizeEndIso(s, 75),
      };
    }),
    localDateTimeIso: DATES.flatMap((date) =>
      [0, 60, 90, 119, 120, 150, 180, 420, 555, 1305, 1320, 1439, 1440, 1500, 1800].map((min) => [
        date, min, g.localDateTimeIso(date, min),
      ]),
    ),
    dates: DATES.map((date) => ({
      date,
      fmtDate: d.fmtDate(date),
      plus: [-8, -7, -1, 0, 1, 6, 7, 31, 366].map((n) => d.addDays(date, n)),
    })),
    blockContent: Array.from({ length: 130 }, (_, h) => [
      blockContent(h, 'Standup'),
      blockContent(h, 'Braze integration debugging session'),
    ]),
    days: days.map((day) => ({
      date: day.date,
      placed: day.placed.map((p) => p.time_entry_id),
      deadlines: day.deadlines.map((t) => t.id),
      habits: day.habits.map((h) => h.id),
      logs: day.logs.map((l) => l.id),
      meetings: day.meetings.map((m) => m.id),
      agent: day.agent.map((a) => a.key),
      totalMin: day.totalMin,
      agentMin: day.agentMin,
    })),
    overlaps,
    lanes,
    laneLabels: (week.agent_lane ?? []).map((it) => laneLabel(it, (iso) => d.fmtTime(iso).replace(/\\u202f/g, ' '))),
    fed: [...fedStates(week.agent_lane ?? []).entries()],
    goalChips: (week.goals ?? []).map((goal) => w.goalChip(goal.progress)),
    msUntilNextTick: [0, 59000, 60000, 61500, 1792513230500].map((n) => msUntilNextTick(n, 60000)),
  };
}
`,
);
const bundle = join(dir, 'bundle.mjs');
execFileSync(esbuild, [entry, '--bundle', '--format=esm', '--platform=node', `--outfile=${bundle}`, '--log-level=warning']);

const golden = {};
for (const tz of ZONES) {
  const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url)], {
    env: { ...process.env, TZ: tz, TIMELINE_GOLDEN_CHILD: bundle },
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
  });
  if (r.status !== 0) throw new Error(r.stderr);
  golden[tz] = JSON.parse(r.stdout);
}

const json = JSON.stringify(golden);
if (json.includes('"###')) throw new Error('golden JSON collides with the raw-string delimiter');
writeFileSync(
  out,
  `// GENERATED by macos/scripts/timeline-golden.mjs from src/gui/app/lib/*.ts
// (geometry, dates, weekdays, block-content, agent-lane, clock) run under
// ${ZONES.join(', ')}. Do not edit: rerun the script.

enum TimelineGolden {
    static let zones = [${ZONES.map((z) => `"${z}"`).join(', ')}]
    static let json = ###"${json}"###
}
`,
);
console.log(`wrote ${out} (${json.length} bytes)`);
