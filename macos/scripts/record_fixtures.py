#!/usr/bin/env python3
"""Record CalendromeKit JSON fixtures from a SANDBOX GUI server.

Driven by record-fixtures.sh, which owns the sandbox lifecycle (DB copy,
agent seed, pinned clock, server start/stop). GET fixtures are the raw
response bodies of every /api GET route with the query params the SPA
sends; exchanges are request+response pairs for every POST route (one
success, plus representative errors).

usage: record_fixtures.py <base url> <fixtures dir> <sandbox dir> [--week YYYY-MM-DD] [--no-writes]
"""
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

argv = sys.argv[1:]
WEEK = "2026-10-12"
if "--week" in argv:
    i = argv.index("--week")
    WEEK = argv[i + 1]
    del argv[i : i + 2]
WRITES = "--no-writes" not in argv
args = [a for a in argv if not a.startswith("--")]
if len(args) != 3:
    sys.exit(__doc__)
BASE, OUT, SANDBOX = args[0].rstrip("/"), Path(args[1]), str(Path(args[2]).resolve())
PREV = "2026-10-05"  # the finished week before the demo's current one

if ":3737" in BASE:
    sys.exit("refusing to record from port 3737 (the real server); use a sandbox")

GET_DIR = OUT / "get"
EX_DIR = OUT / "exchanges"
GET_DIR.mkdir(parents=True, exist_ok=True)
EX_DIR.mkdir(parents=True, exist_ok=True)


def call(method, path, body=None, headers=None, raw_body=None):
    data = None
    hdrs = dict(headers or {})
    if method == "POST":
        hdrs.setdefault("content-type", "application/json")
        if raw_body is not None:
            data = raw_body.encode()
        elif body is not None:
            data = json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=hdrs)
    try:
        with urllib.request.urlopen(req) as res:
            status, text = res.status, res.read().decode()
    except urllib.error.HTTPError as err:
        status, text = err.code, err.read().decode()
    # The sandbox path is machine-specific; keep fixtures stable.
    text = text.replace(SANDBOX, "/sandbox")
    try:
        return status, json.loads(text)
    except json.JSONDecodeError:
        return status, text


def dump(path, obj):
    path.write_text(json.dumps(obj, indent=2, ensure_ascii=False) + "\n")


index = {}


def get(name, path, expect=200):
    status, body = call("GET", path)
    if status != expect:
        sys.exit(f"GET {path}: expected {expect}, got {status}: {body}")
    dump(GET_DIR / f"{name}.json", body)
    index[name] = path
    return body


def exchange(name, path, body=None, expect=200, headers=None, method="POST"):
    status, res = call(method, path, body, headers)
    if status != expect:
        sys.exit(f"{method} {path} ({name}): expected {expect}, got {status}: {res}")
    request = {"method": method, "path": path}
    if body is not None:
        request["body"] = body
    if headers:
        request["headers"] = headers
    dump(EX_DIR / f"{name}.json", {"name": name, "request": request, "response": {"status": status, "body": res}})
    return res


# ---------------------------------------------------------------- GET routes
get("version", "/api/version")
get("health", "/api/health")
get("projects", "/api/projects")
get("categories", "/api/categories")
week = get("week", f"/api/week?start={WEEK}")
get("week-prev", f"/api/week?start={PREV}")
get("tasks", "/api/tasks")
get("envelopes", f"/api/envelopes?week={WEEK}")
get("envelopes-prev", f"/api/envelopes?week={PREV}")
get("moves", f"/api/moves?week={WEEK}")
get("supply", f"/api/supply?week={WEEK}")
get("insights", f"/api/insights?week={WEEK}&weeks=6")
get("week-plan", f"/api/week-plan?week={WEEK}")
get("week-plan-prev", f"/api/week-plan?week={PREV}")
# Wrapped: the SPA sends year + category; work / personal / all, plus the bare default.
year = WEEK[:4]
get("wrapped-all", f"/api/wrapped?year={year}")
get("wrapped-work", f"/api/wrapped?year={year}&category=work")
get("wrapped-personal", f"/api/wrapped?year={year}&category=personal")
get("wrapped-default", "/api/wrapped")
get("wrapped-empty-year", "/api/wrapped?year=2019")
get("agent-tasks", "/api/agent-tasks")
get("agent-runs", "/api/agent-runs")
get("agent-runs-review-open", "/api/agent-runs?review_open=1")
dump(GET_DIR / "_index.json", index)

# GET errors, as exchanges.
exchange("error-week-missing-start", "/api/week", expect=400, method="GET")
exchange("error-envelopes-not-monday", "/api/envelopes?week=2026-10-13", expect=400, method="GET")
exchange("error-insights-bad-weeks", f"/api/insights?week={WEEK}&weeks=1.5", expect=400, method="GET")
exchange("error-wrapped-bad-year", "/api/wrapped?year=abc", expect=400, method="GET")

if not WRITES:
    print(f"recorded {len(index)} GET fixtures into {OUT} (writes skipped)")
    sys.exit(0)

# --------------------------------------------------------------- POST routes
# Everything below mutates the sandbox DB. Ids are looked up from the
# week payload so a rebuilt demo DB still records.
def placement_of(title):
    return next(p for p in week["placements"] if p["task_title"] == title)


ops = placement_of("OPS: timesheets")
luxe = placement_of("LUXE: handoff notes")
ops_task = ops["task_id"]
confirmed_log = next(l for l in week["time_logs"] if l["task_id"] is not None)

# tasks: unplace -> place -> move -> skip -> place -> confirm
exchange("unplace-task", f"/api/tasks/{ops_task}/unplace")
placed = exchange(
    "place-task",
    "/api/placements",
    {"task_id": ops_task, "start": ops["start_at"], "end": ops["end_at"]},
)
te = placed["time_entry_id"]
exchange("move-placement", f"/api/placements/{te}/move", {"start": "2026-10-16T19:30:00Z", "end": "2026-10-16T20:15:00Z"})
exchange("skip-placement", f"/api/placements/{te}/skip")
# Outside the work window (Friday 21:00 New York): the placement carries a note.
noted = exchange("place-task-outside-window", "/api/placements", {"task_id": ops_task, "start": "2026-10-17T01:00:00Z"})
exchange(
    "confirm-placement",
    f"/api/placements/{noted['time_entry_id']}/confirm",
    {"actual_minutes": 25, "notes": "Timesheets done early"},
)
exchange("error-place-task-bad-body", "/api/placements", {"task_id": "21"}, expect=400)
exchange("error-place-task-not-found", "/api/placements", {"task_id": 99999, "start": "2026-10-16T20:00:00Z"}, expect=404)
exchange("error-move-confirmed", f"/api/placements/{confirmed_log['id']}/move", {"start": "2026-10-16T20:00:00Z"}, expect=409)
exchange("error-move-missing-start", f"/api/placements/{luxe['time_entry_id']}/move", {}, expect=400)
exchange("error-skip-not-found", "/api/placements/99999/skip", expect=404)
exchange("error-cross-origin-write", "/api/placements/99999/skip", expect=403, headers={"Origin": "https://evil.example"})

# task status: complete -> reopen, snooze -> clear
tasks = call("GET", "/api/tasks")[1]["tasks"]
victim = next(t for t in tasks if t["title"] == "LUXE: brand guidelines draft")["id"]
exchange("complete-task", f"/api/tasks/{victim}/complete")
exchange("reopen-task", f"/api/tasks/{victim}/reopen", {"status": "SCHEDULED"})
exchange("error-reopen-bad-status", f"/api/tasks/{victim}/reopen", {"status": "COMPLETE"}, expect=400)
exchange("error-reopen-not-complete", f"/api/tasks/{victim}/reopen", {"status": "NEW"}, expect=409)
exchange("snooze-task", f"/api/tasks/{victim}/snooze", {"until": "2026-10-20"})
exchange("snooze-task-clear", f"/api/tasks/{victim}/snooze", {"until": None})
exchange("error-snooze-missing-until", f"/api/tasks/{victim}/snooze", {}, expect=400)
exchange("error-complete-not-found", "/api/tasks/99999/complete", expect=404)

# habit instances: complete -> reopen -> skip -> place -> move -> unplace -> reopen
planned = [h for h in week["habit_instances"] if h["status"] == "PLANNED"]
run_inst = next(h for h in planned if h["habit_title"] == "Morning run")
dot_inst = next(h for h in planned if h["habit_title"] == "Call Aunt Dot")
exchange("error-place-habit-target-met", "/api/habit-instances", {"habit_id": dot_inst["habit_id"], "start": "2026-10-18T22:00:00Z"}, expect=409)
exchange("complete-habit-instance", f"/api/habit-instances/{dot_inst['id']}/complete")
exchange("error-complete-habit-not-planned", f"/api/habit-instances/{dot_inst['id']}/complete", expect=409)
exchange("reopen-habit-instance", f"/api/habit-instances/{dot_inst['id']}/reopen")
exchange("skip-habit-instance", f"/api/habit-instances/{run_inst['id']}/skip")
placed_h = exchange("place-habit-instance", "/api/habit-instances", {"habit_id": run_inst["habit_id"], "start": "2026-10-17T11:00:00Z"})
hid = placed_h["instance"]["id"]
exchange("move-habit-instance", f"/api/habit-instances/{hid}/move", {"start": "2026-10-18T11:30:00Z"})
exchange("unplace-habit-instance", f"/api/habit-instances/{hid}/unplace")
exchange("reopen-habit-instance-skipped", f"/api/habit-instances/{run_inst['id']}/reopen")
exchange("error-place-habit-bad-body", "/api/habit-instances", {"habit_id": run_inst["habit_id"]}, expect=400)
exchange("error-habit-not-found", "/api/habit-instances/99999/complete", expect=404)

# goal blocks and task-less blocks
goal = next(g for g in week["goals"] if g["title"] == "Learn the Hollow Inn pie")
exchange("place-goal-block", "/api/goal-blocks", {"goal_id": goal["id"], "start": "2026-10-18T20:00:00Z", "duration_minutes": 45})
exchange("place-block-project", "/api/blocks", {"envelope_type": "project", "envelope_id": "luxe", "start": "2026-10-16T15:30:00Z", "duration_minutes": 60})
exchange(
    "place-block-goal",
    "/api/blocks",
    {"envelope_type": "goal", "envelope_id": str(goal["id"]), "start": "2026-10-17T23:00:00Z", "end": "2026-10-17T23:45:00Z"},
)
exchange("error-place-block-habit", "/api/blocks", {"envelope_type": "habit", "envelope_id": "1", "start": "2026-10-17T15:00:00Z", "duration_minutes": 30}, expect=409)
exchange("error-goal-block-bad-body", "/api/goal-blocks", {"goal_id": goal["id"], "start": "2026-10-18T20:00:00Z"}, expect=400)

# budget: assign, pull
exchange("assign-envelope", "/api/assign", {"envelope_type": "project", "envelope_id": "luxe", "week": WEEK, "minutes": 900, "note": "Trim the rebrand"})
exchange("assign-envelope-null", "/api/assign", {"envelope_type": "goal", "envelope_id": str(goal["id"]), "week": WEEK, "minutes": None})
exchange("assign-envelope-restore", "/api/assign", {"envelope_type": "goal", "envelope_id": str(goal["id"]), "week": WEEK, "minutes": 90})
exchange("error-assign-bad-body", "/api/assign", {"envelope_type": "team", "envelope_id": "luxe", "week": WEEK, "minutes": 60}, expect=400)
exchange("error-assign-not-monday", "/api/assign", {"envelope_type": "project", "envelope_id": "luxe", "week": "2026-10-13", "minutes": 60}, expect=409)
exchange(
    "pull-envelope",
    "/api/pull",
    {"week": WEEK, "from": {"type": "project", "id": "luxe"}, "to": {"type": "project", "id": "pitch"}, "minutes": 60, "note": "Pitch overran"},
)
exchange("pull-envelope-from-supply", "/api/pull", {"week": WEEK, "to": {"type": "project", "id": "pitch"}, "minutes": 30})
exchange("error-pull-bad-ref", "/api/pull", {"week": WEEK, "from": {"type": "team", "id": "x"}, "minutes": 30}, expect=400)
exchange("error-pull-too-much", "/api/pull", {"week": WEEK, "from": {"type": "project", "id": "luxe"}, "to": {"type": "project", "id": "pitch"}, "minutes": 100000}, expect=409)

# week plan: snooze, unsnooze, mode, lock
exchange("snooze-envelope", "/api/envelope-snooze", {"envelope_type": "habit", "envelope_id": "3", "week": WEEK})
exchange("unsnooze-envelope", "/api/envelope-unsnooze", {"envelope_type": "habit", "envelope_id": "3", "week": WEEK})
exchange("error-snooze-envelope-bad-body", "/api/envelope-snooze", {"envelope_type": "habit", "week": WEEK}, expect=400)
exchange("error-snooze-envelope-not-found", "/api/envelope-snooze", {"envelope_type": "goal", "envelope_id": "99999", "week": WEEK}, expect=404)
exchange("week-mode", "/api/week-mode", {"week": WEEK, "mode": "light"})
# Next week has no week rows yet, so its ceilings sit at standing and a
# mode asks before scaling them: needs_confirmation, then the confirm call.
NEXT = "2026-10-19"
mode = exchange("week-mode-needs-confirmation", "/api/week-mode", {"week": NEXT, "mode": "ambitious"})
ceilings = [c["envelope_id"] for c in mode["needs_confirmation"]]
if not ceilings:
    sys.exit("expected needs_confirmation ceilings for the next week")
exchange("week-mode-confirm-ceilings", "/api/week-mode", {"week": NEXT, "mode": "ambitious", "confirm_ceilings": ceilings[:1]})
exchange("week-mode-next-back-to-normal", "/api/week-mode", {"week": NEXT, "mode": "normal"})
exchange("week-mode-back-to-normal", "/api/week-mode", {"week": WEEK, "mode": "normal"})
exchange("error-week-mode-unknown", "/api/week-mode", {"week": WEEK, "mode": "heroic"}, expect=409)
exchange("error-week-mode-finished-week", "/api/week-mode", {"week": PREV, "mode": "light"}, expect=409)
exchange("error-week-mode-bad-body", "/api/week-mode", {"week": WEEK}, expect=400)
exchange("week-lock", "/api/week-lock", {"week": WEEK})
exchange("week-lock-again", "/api/week-lock", {"week": WEEK})
exchange("error-week-lock-bad-body", "/api/week-lock", {}, expect=400)

# The week after the writes above: task-less blocks, a locked plan, new moves.
get("week-after-writes", f"/api/week?start={WEEK}")
get("week-plan-after-writes", f"/api/week-plan?week={WEEK}")
get("moves-after-writes", f"/api/moves?week={WEEK}")
dump(GET_DIR / "_index.json", index)

print(f"recorded {len(index)} GET fixtures and {len(list(EX_DIR.glob('*.json')))} exchanges into {OUT}")
