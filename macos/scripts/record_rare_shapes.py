#!/usr/bin/env python3
"""Record the rare-shape fixtures (Fixtures/rare) from a SANDBOX GUI server.

Driven by record-rare-shapes.sh, which owns the sandbox lifecycle. Run
against a demo DB copy seeded by seed-agent-fixtures.mjs and
seed-rare-shapes.mjs, clock pinned to 2026-10-16T12:45:00Z. Every file is
one request + response pair, GETs included; RareShapeTests decodes each by
its route. A name starting "lossy-" marks a response the models normalize
on purpose (fractional minutes), so it is not compared key for key.

usage: record_rare_shapes.py <base url> <out dir> <sandbox dir> [--empty]

--empty records the empty-database set instead (a server on a fresh DB).
"""
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

argv = sys.argv[1:]
EMPTY = "--empty" in argv
args = [a for a in argv if not a.startswith("--")]
if len(args) != 3:
    sys.exit(__doc__)
BASE, OUT, SANDBOX = args[0].rstrip("/"), Path(args[1]), str(Path(args[2]).resolve())
if ":3737" in BASE:
    sys.exit("refusing to record from port 3737 (the real server); use a sandbox")
OUT.mkdir(parents=True, exist_ok=True)

WEEK = "2026-10-12"
recorded = 0


def call(method, path, body=None):
    data = None
    headers = {}
    if method == "POST":
        headers["content-type"] = "application/json"
        if body is not None:
            data = json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req) as res:
            status, text = res.status, res.read().decode()
    except urllib.error.HTTPError as err:
        status, text = err.code, err.read().decode()
    text = text.replace(SANDBOX, "/sandbox")
    try:
        return status, json.loads(text)
    except json.JSONDecodeError:
        return status, text


def record(name, method, path, body=None, expect=200):
    global recorded
    status, res = call(method, path, body)
    if status != expect:
        sys.exit(f"{method} {path} ({name}): expected {expect}, got {status}: {res}")
    request = {"method": method, "path": path}
    if body is not None:
        request["body"] = body
    doc = {"name": name, "request": request, "response": {"status": status, "body": res}}
    (OUT / f"{name}.json").write_text(json.dumps(doc, indent=2, ensure_ascii=False) + "\n")
    recorded += 1
    return res


def get(name, path, expect=200):
    return record(name, "GET", path, expect=expect)


def post(name, path, body=None, expect=200):
    return record(name, "POST", path, body, expect)


if EMPTY:
    # A database with no projects, categories, tasks or history at all.
    get("empty-projects", "/api/projects")
    get("empty-categories", "/api/categories")
    get("empty-health", "/api/health")
    get("empty-week", f"/api/week?start={WEEK}")
    get("empty-tasks", "/api/tasks")
    get("empty-envelopes", f"/api/envelopes?week={WEEK}")
    get("empty-moves", f"/api/moves?week={WEEK}")
    get("empty-supply", f"/api/supply?week={WEEK}")
    get("empty-insights", f"/api/insights?week={WEEK}&weeks=6")
    get("empty-week-plan", f"/api/week-plan?week={WEEK}")
    get("empty-wrapped", "/api/wrapped")
    get("empty-agent-tasks", "/api/agent-tasks")
    get("empty-agent-runs", "/api/agent-runs")
    post("empty-week-lock", "/api/week-lock", {"week": WEEK})
    post("empty-week-mode", "/api/week-mode", {"week": WEEK, "mode": "light"})
    print(f"recorded {recorded} empty-database fixtures into {OUT}")
    sys.exit(0)

# ------------------------------------------------------------- seeded reads
get("rare-projects", "/api/projects")
get("rare-categories", "/api/categories")
get("rare-tasks", "/api/tasks")
week = get("rare-week", f"/api/week?start={WEEK}")
get("rare-week-midweek-start", "/api/week?start=2026-10-14")
get("rare-week-future", "/api/week?start=2026-11-09")
get("rare-envelopes", f"/api/envelopes?week={WEEK}")
get("rare-envelopes-future", "/api/envelopes?week=2026-11-09")
get("rare-supply", f"/api/supply?week={WEEK}")
get("rare-supply-future", "/api/supply?week=2026-11-09")
get("rare-insights", f"/api/insights?week={WEEK}&weeks=6")
get("rare-insights-one-week", f"/api/insights?week={WEEK}&weeks=1")
get("rare-insights-past", "/api/insights?week=2026-09-28&weeks=12")
get("rare-insights-future", "/api/insights?week=2026-11-09&weeks=6")
get("rare-week-plan", f"/api/week-plan?week={WEEK}")
get("rare-week-plan-past", "/api/week-plan?week=2026-09-28")
get("rare-week-plan-future", "/api/week-plan?week=2026-11-09")
get("rare-week-plan-before-history", "/api/week-plan?week=2019-01-07")
for year in (2023, 2024, 2025, 2026):
    get(f"rare-wrapped-{year}", f"/api/wrapped?year={year}")
get("rare-wrapped-2026-side", "/api/wrapped?year=2026&category=side")
# Reading a week materializes its habit instances as UNCONFIRMED blocks, so
# a past week read turns 2025's roast from estimate_miss into review_backlog.
get("rare-week-far-past", "/api/week?start=2025-03-03")
get("rare-week-before-history", "/api/week?start=2019-01-07")
get("rare-wrapped-2025-after-week-read", "/api/wrapped?year=2025")
get("rare-wrapped-unknown-category", "/api/wrapped?year=2026&category=nowhere")
get("rare-agent-tasks", "/api/agent-tasks")
get("rare-agent-tasks-window", "/api/agent-tasks?since=2026-10-15T00%3A00%3A00Z&until=2026-10-17T00%3A00%3A00Z")
get("rare-agent-runs", "/api/agent-runs")
get("rare-agent-runs-cancelled", "/api/agent-runs?status=cancelled")
get("rare-agent-runs-limit", "/api/agent-runs?limit=1")
runs = call("GET", "/api/agent-runs")[1]["runs"]
get("rare-agent-runs-task", f"/api/agent-runs?task_id={runs[0]['task_id']}")
get("rare-agent-runs-no-match", "/api/agent-runs?task_id=99999&review_open=0")

# ------------------------------------------------------------ rare writes
# Odd-second and offset-stamped spans; the server stores canonical UTC.
odd = post("rare-block-fractional-duration", "/api/blocks", {"envelope_type": "project", "envelope_id": "luxe", "start": "2026-10-16T22:00:00Z", "duration_minutes": 22.5})
post("rare-block-offset-timestamps", "/api/blocks", {"envelope_type": "project", "envelope_id": "quest", "start": "2026-10-16T19:00:00.500-04:00", "end": "2026-10-16T19:20:10-04:00"})
# An uncategorised project still takes a block.
bare = post("rare-block-uncategorised-project", "/api/blocks", {"envelope_type": "project", "envelope_id": "loose", "start": "2026-10-17T02:00:00Z", "duration_minutes": 30})
# Confirm with an empty body (api.ts sends {}), then again: idempotent.
luxe = next(p for p in week["placements"] if p["task_title"] == "LUXE: handoff notes")
post("rare-confirm-empty-body", f"/api/placements/{luxe['time_entry_id']}/confirm", {})
post("rare-confirm-again", f"/api/placements/{luxe['time_entry_id']}/confirm", {"actual_minutes": 5})

# Tasks: unplace one that has no placement (was: null), complete an unplaced one, reopen to each status.
tasks = call("GET", "/api/tasks")[1]["tasks"]
unplaced = next(t for t in tasks if t["title"] == "LOOSE: file the co-op paperwork")
post("rare-unplace-task-without-placement", f"/api/tasks/{unplaced['id']}/unplace")
post("rare-complete-unplaced-task", f"/api/tasks/{unplaced['id']}/complete")
post("rare-reopen-task-scheduled-downgrades", f"/api/tasks/{unplaced['id']}/reopen", {"status": "SCHEDULED"})
post("rare-complete-task-again", f"/api/tasks/{unplaced['id']}/complete")
post("rare-reopen-task-in-progress", f"/api/tasks/{unplaced['id']}/reopen", {"status": "IN_PROGRESS"})
post("rare-snooze-task-timestamp", f"/api/tasks/{unplaced['id']}/snooze", {"until": "2026-10-21T09:00:00-04:00"})

# A task placement skipped: deleted.task_id is set; a habit entry moved through /placements.
ops = next(p for p in week["placements"] if p["task_title"] == "OPS: timesheets")
post("rare-skip-task-placement", f"/api/placements/{ops['time_entry_id']}/skip")
planned = [h for h in week["habit_instances"] if h["status"] == "PLANNED" and h["time_entry_id"] is not None]
market = next(h for h in planned if h["habit_title"] == "Saturday farmers market")
post("rare-move-habit-entry-as-placement", f"/api/placements/{market['time_entry_id']}/move", {"start": "2026-10-17T15:00:00Z"})
post("rare-confirm-habit-entry", f"/api/placements/{market['time_entry_id']}/confirm", {"notes": "Bought apples"})
dot = next(h for h in planned if h["habit_title"] == "Call Aunt Dot")
post("rare-skip-habit-entry-as-placement", f"/api/placements/{dot['time_entry_id']}/skip")

# Habits: a resize through /move, a skipped instance left in the week.
# The payload carries a day of slack on each edge; keep this week's instances.
water = [
    h
    for h in week["habit_instances"]
    if h["habit_title"] == "Water plants" and h["status"] == "PLANNED" and h["scheduled_start"] >= "2026-10-13"
]
post("rare-move-habit-instance-resize", f"/api/habit-instances/{water[0]['id']}/move", {"start": "2026-10-16T21:00:00Z", "end": "2026-10-16T21:25:00Z"})
post("rare-skip-habit-instance", f"/api/habit-instances/{water[1]['id']}/skip")
post("rare-complete-habit-instance", f"/api/habit-instances/{water[2]['id']}/complete")

# Envelopes: a floor umbrella snoozed (cascades to its activities), a 0h assignment, a release to supply.
post("rare-snooze-floor-umbrella", "/api/envelope-snooze", {"envelope_type": "project", "envelope_id": "garden", "week": WEEK})
get("rare-envelopes-umbrella-snoozed", f"/api/envelopes?week={WEEK}")
get("rare-week-umbrella-snoozed", f"/api/week?start={WEEK}")
post("rare-snooze-again", "/api/envelope-snooze", {"envelope_type": "project", "envelope_id": "garden", "week": WEEK})
post("rare-unsnooze-floor-umbrella", "/api/envelope-unsnooze", {"envelope_type": "project", "envelope_id": "garden", "week": WEEK})
post("rare-unsnooze-not-snoozed", "/api/envelope-unsnooze", {"envelope_type": "project", "envelope_id": "garden", "week": WEEK})
post("rare-assign-zero", "/api/assign", {"envelope_type": "project", "envelope_id": "ops", "week": WEEK, "minutes": 0})
post("rare-assign-numeric-envelope-id", "/api/assign", {"envelope_type": "habit", "envelope_id": 1, "week": WEEK, "minutes": 45, "note": "numeric id on the wire"})
post("rare-assign-uncapped-project", "/api/assign", {"envelope_type": "project", "envelope_id": "loose", "week": WEEK, "minutes": 60})
post("rare-pull-release-to-supply", "/api/pull", {"week": WEEK, "from": {"type": "project", "id": "luxe"}, "minutes": 30})
get("rare-moves", f"/api/moves?week={WEEK}")

# Week plan: lock, revise after the lock, every mode, and a mode with manual rows in the way.
post("rare-week-lock", "/api/week-lock", {"week": WEEK})
post("rare-assign-after-lock", "/api/assign", {"envelope_type": "project", "envelope_id": "pitch", "week": WEEK, "minutes": 300})
get("rare-week-plan-revised", f"/api/week-plan?week={WEEK}")
for mode in ("light", "perfect", "ambitious", "normal"):
    post(f"rare-week-mode-{mode}", "/api/week-mode", {"week": WEEK, "mode": mode})
post("rare-week-mode-override-manual", "/api/week-mode", {"week": WEEK, "mode": "light", "override_manual": True, "confirm_ceilings": ["luxe", "pitch", "ops"]})
get("rare-week-plan-light", f"/api/week-plan?week={WEEK}")
get("rare-week-after-writes", f"/api/week?start={WEEK}")
get("rare-insights-after-writes", f"/api/insights?week={WEEK}&weeks=6")
get("rare-supply-after-writes", f"/api/supply?week={WEEK}")
post("rare-week-lock-future", "/api/week-lock", {"week": "2026-11-09"})
post("rare-week-mode-future", "/api/week-mode", {"week": "2026-11-09", "mode": "perfect"})
get("rare-week-plan-future-locked", "/api/week-plan?week=2026-11-09")

# Errors a store has to tell apart.
get("error-week-bad-start", "/api/week?start=12-10-2026", expect=400)
get("error-agent-runs-bad-status", "/api/agent-runs?status=sleeping", expect=400)
get("error-agent-tasks-bad-bound", "/api/agent-tasks?until=yesterday", expect=400)
post("error-move-bad-id", "/api/placements/abc/move", {"start": "2026-10-16T20:00:00Z"}, expect=409)
post("error-move-bad-timestamp", f"/api/placements/{bare['entry']['id']}/move", {"start": "tomorrow"}, expect=409)
post("error-lock-finished-week", "/api/week-lock", {"week": "2026-09-28"}, expect=409)
post("error-snooze-finished-week", "/api/envelope-snooze", {"envelope_type": "project", "envelope_id": "luxe", "week": "2026-09-28"}, expect=409)
post("error-unplace-habit-generated", f"/api/habit-instances/{water[3]['id']}/unplace", expect=409)
post("error-habit-move-out-of-week", f"/api/habit-instances/{water[3]['id']}/move", {"start": "2026-10-20T11:00:00Z"}, expect=409)
post("error-reopen-habit-planned", f"/api/habit-instances/{water[3]['id']}/reopen", expect=409)
post("error-assign-negative", "/api/assign", {"envelope_type": "project", "envelope_id": "ops", "week": WEEK, "minutes": -5}, expect=409)
post("error-assign-fractional", "/api/assign", {"envelope_type": "project", "envelope_id": "ops", "week": WEEK, "minutes": 90.5}, expect=409)
post("error-assign-unknown-envelope", "/api/assign", {"envelope_type": "goal", "envelope_id": "99999", "week": WEEK, "minutes": 30}, expect=404)
post("error-pull-nothing", "/api/pull", {"week": WEEK, "minutes": 30}, expect=409)
post("error-block-goal-not-found", "/api/blocks", {"envelope_type": "goal", "envelope_id": "99999", "start": "2026-10-17T15:00:00Z", "duration_minutes": 30}, expect=404)
post("error-place-task-bad-start", "/api/placements", {"task_id": unplaced["id"], "start": "tomorrow"}, expect=409)

# Last, because it bends every total after it: the server stores a fractional
# actual_minutes as given, and duration_minutes, goal progress and the wrapped
# totals go fractional with it. The models round these (LenientNumbers.swift).
post("lossy-confirm-fractional-minutes", f"/api/placements/{odd['entry']['id']}/confirm", {"actual_minutes": 37.5})
compost = next(g for g in week["goals"] if g["title"] == "Compost")
block = post("rare-goal-block-for-fractional", "/api/goal-blocks", {"goal_id": compost["id"], "start": "2026-10-16T10:00:00Z", "duration_minutes": 15})
post("lossy-confirm-goal-fractional-minutes", f"/api/placements/{block['entry']['id']}/confirm", {"actual_minutes": 12.25})
get("lossy-week-fractional-minutes", f"/api/week?start={WEEK}")
get("lossy-wrapped-fractional-minutes", "/api/wrapped?year=2026")
get("lossy-insights-fractional-minutes", f"/api/insights?week={WEEK}&weeks=6")
get("lossy-envelopes-fractional-minutes", f"/api/envelopes?week={WEEK}")
get("lossy-week-plan-fractional-minutes", f"/api/week-plan?week={WEEK}")
get("lossy-supply-fractional-minutes", f"/api/supply?week={WEEK}")

print(f"recorded {recorded} rare-shape fixtures into {OUT}")
