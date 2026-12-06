#!/usr/bin/env python3
"""
Focus Harness MCP Server (stdio JSON-RPC 2.0, pure Python 3 stdlib).

Turns Focus.app into a live, model-agnostic harness for Gemini 4 Neon (Antigravity),
Claude Code, and Codex. Reads Focus's exported snapshot and local JSON/JSONL stores,
and writes structured debriefs, fundamentals, life-context updates, and Strategist
plans back through Focus/agent/inbox.jsonl (never touching SwiftData directly).
"""

from __future__ import annotations

import datetime as dt
import json
import os
import sys
import uuid
from pathlib import Path
from typing import Any

FOCUS_DIR = Path(
    os.environ.get(
        "FOCUS_DATA_DIR",
        str(Path.home() / "Library" / "Application Support" / "Focus"),
    )
)
AGENT_DIR = FOCUS_DIR / "agent"
SNAPSHOT_PATH = AGENT_DIR / "snapshot.json"
INBOX_PATH = AGENT_DIR / "inbox.jsonl"
STRATEGIST_DIR = FOCUS_DIR / "strategist"
PREP_DIR = FOCUS_DIR / "prep"
DAYS_DIR = FOCUS_DIR / "days"
EPISODES_DIR = FOCUS_DIR / "episodes"
COURSES_DIR = FOCUS_DIR / "courses"
RECRUITING_DIR = FOCUS_DIR / "recruiting"
COACH_DIR = FOCUS_DIR / "coach"
WORK_CONTEXT_PATH = FOCUS_DIR / "working-context.json"
INSIGHTS_REPORTS_DIR = FOCUS_DIR / "insights" / "reports"


def now_iso() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def local_today_str() -> str:
    return dt.datetime.now().strftime("%Y-%m-%d")


def read_json(path: Path) -> Any:
    try:
        if path.exists():
            return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None
    return None


def read_jsonl(path: Path, limit: int | None = None) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not path.exists():
        return rows
    try:
        with path.open("r", encoding="utf-8") as fh:
            for line in fh:
                s = line.strip()
                if not s:
                    continue
                try:
                    obj = json.loads(s)
                    if isinstance(obj, dict):
                        rows.append(obj)
                except Exception:
                    continue
    except Exception:
        return rows
    if limit is not None and len(rows) > limit:
        return rows[-limit:]
    return rows


def append_inbox(command: dict[str, Any]) -> dict[str, Any]:
    AGENT_DIR.mkdir(parents=True, exist_ok=True)
    line = json.dumps(command, ensure_ascii=False, separators=(",", ":")) + "\n"
    with INBOX_PATH.open("a", encoding="utf-8") as fh:
        fh.write(line)
        fh.flush()
    return command


def resolve_date(raw: str | None) -> str:
    if not raw or raw.strip().lower() == "today":
        return local_today_str()
    if raw.strip().lower() == "yesterday":
        return (dt.datetime.now() - dt.timedelta(days=1)).strftime("%Y-%m-%d")
    return raw.strip()


def latest_insight_report() -> dict[str, Any] | None:
    if not INSIGHTS_REPORTS_DIR.exists():
        return None
    files = sorted(INSIGHTS_REPORTS_DIR.glob("*.json"))
    if not files:
        return None
    return read_json(files[-1])


def calibration_summary() -> dict[str, Any]:
    rows = read_jsonl(COACH_DIR / "quant-calibration.jsonl")
    total = len(rows)
    hits = sum(1 for r in rows if r.get("hit") is True)
    cov = round(hits / total, 3) if total else None
    return {"totalIntervals": total, "hits": hits, "coverage90Target": cov}


# MARK: - Tool Implementations


def tool_focus_briefing(args: dict[str, Any]) -> dict[str, Any]:
    days = max(1, min(14, int(args.get("days", 7))))
    snap = read_json(SNAPSHOT_PATH)
    north_star = read_json(STRATEGIST_DIR / "north-star.json")
    life_context = read_json(STRATEGIST_DIR / "life-context.json")
    plan = read_json(STRATEGIST_DIR / "plan.json")
    targets = read_json(PREP_DIR / "targets.json") or []

    recent_days: list[dict[str, Any]] = []
    today = dt.date.today()
    for offset in range(days):
        d_str = (today - dt.timedelta(days=offset)).strftime("%Y-%m-%d")
        rec = read_json(DAYS_DIR / f"{d_str}.json")
        if rec and isinstance(rec, dict):
            content = rec.get("content") or {}
            recent_days.append(
                {
                    "day": d_str,
                    "headline": content.get("headline"),
                    "studyCourses": [
                        {
                            "course": s.get("course"),
                            "topics": (s.get("topics") or [])[:5],
                            "shaky": (s.get("shaky") or [])[:3],
                        }
                        for s in (content.get("study") or [])
                    ],
                    "observations": (content.get("observations") or [])[:3],
                }
            )

    active_target = next((t for t in targets if t.get("active")), targets[0] if targets else None)
    active_target_brief = None
    if active_target:
        items = active_target.get("items") or []
        t1 = [i for i in items if i.get("tier") == 1 and not i.get("alreadyAsked")]
        fu_total = sum(len(i.get("followUps") or []) for i in items)
        fu_coded = sum(
            sum(1 for f in (i.get("followUps") or []) if f.get("status") == "Coded")
            for i in items
        )
        active_target_brief = {
            "company": active_target.get("company"),
            "role": active_target.get("role"),
            "interviewDate": active_target.get("interviewDate"),
            "tier1Remaining": [
                {
                    "rank": i.get("rank"),
                    "itemID": i.get("itemID"),
                    "title": i.get("title"),
                    "seedStatus": i.get("seedStatus"),
                    "notes": i.get("notes"),
                }
                for i in t1[:8]
            ],
            "followUpsCoded": fu_coded,
            "followUpsTotal": fu_total,
            "weaknessChecklist": active_target.get("weaknessChecklist") or [],
        }

    report = latest_insight_report()
    weekly_report_brief = None
    if isinstance(report, dict):
        weekly_report_brief = {
            "writtenAt": report.get("writtenAt"),
            "headline": report.get("headline"),
            "tips": (report.get("tips") or [])[:4],
        }

    work_ctx_raw = read_json(WORK_CONTEXT_PATH)
    work_ctx = None
    if isinstance(snap, dict) and snap.get("workingContext"):
        work_ctx = snap.get("workingContext")
    elif isinstance(work_ctx_raw, dict):
        work_ctx = work_ctx_raw.get("threads", [])[:8]

    return {
        "asOfLocal": dt.datetime.now().isoformat(timespec="seconds"),
        "snapshotFresh": snap is not None,
        "snapshot": snap,
        "workingContext": work_ctx,
        "northStar": north_star or (snap.get("northStar") if isinstance(snap, dict) else None),
        "lifeContext": life_context or (snap.get("lifeContext") if isinstance(snap, dict) else None),
        "strategistPlan": plan or (snap.get("strategistPlan") if isinstance(snap, dict) else None),
        "activeCompanyTarget": active_target_brief,
        "quantCalibration": calibration_summary(),
        "recentDayRecords": recent_days,
        "latestWeeklyReport": weekly_report_brief,
    }


def tool_focus_day_story(args: dict[str, Any]) -> dict[str, Any]:
    d_str = resolve_date(args.get("date"))
    rec = read_json(DAYS_DIR / f"{d_str}.json")
    eps = read_jsonl(EPISODES_DIR / f"{d_str}.jsonl", limit=80)
    compact_eps = [
        {
            "at": (e.get("source") or {}).get("at"),
            "end": (e.get("source") or {}).get("end"),
            "category": (e.get("source") or {}).get("category") or (e.get("source") or {}).get("trackedCategory"),
            "app": (e.get("source") or {}).get("app"),
            "title": (e.get("source") or {}).get("title"),
            "course": (e.get("understanding") or {}).get("course"),
            "topic": (e.get("understanding") or {}).get("topic"),
            "activity": (e.get("understanding") or {}).get("activity"),
            "summary": (e.get("understanding") or {}).get("summary"),
            "struggle": (e.get("understanding") or {}).get("struggle"),
        }
        for e in eps
    ]
    snap = read_json(SNAPSHOT_PATH)
    today_live = snap.get("today") if (isinstance(snap, dict) and d_str == local_today_str()) else None
    return {
        "date": d_str,
        "liveTodaySummary": today_live,
        "dayRecord": rec,
        "episodeCount": len(compact_eps),
        "episodes": compact_eps[-40:],
    }


def tool_focus_prep_queue(args: dict[str, Any]) -> dict[str, Any]:
    track_filter = (args.get("track") or "all").strip().lower()
    snap = read_json(SNAPSHOT_PATH) or {}
    prep_snap = snap.get("prep") or {}
    targets = read_json(PREP_DIR / "targets.json") or []
    state = read_json(PREP_DIR / "state.json") or {}

    if track_filter != "all":
        due = [
            d for d in (prep_snap.get("topDueRedos") or [])
            if track_filter in (d.get("track") or "").lower()
        ]
        recent = [
            r for r in (prep_snap.get("recentReps") or [])
            if track_filter in (r.get("track") or "").lower()
        ]
    else:
        due = prep_snap.get("topDueRedos") or []
        recent = prep_snap.get("recentReps") or []

    return {
        "trackFilter": track_filter,
        "summary": {
            "todayMinutes": prep_snap.get("todayMinutes"),
            "dailyTargetMinutes": prep_snap.get("dailyTargetMinutes"),
            "weekTrackMinutes": prep_snap.get("weekTrackMinutes"),
            "coldUnassistedRate28d": prep_snap.get("coldUnassistedRate28d"),
            "coldUnassistedCount28d": prep_snap.get("coldUnassistedCount28d"),
            "aiAssistedCount28d": prep_snap.get("aiAssistedCount28d"),
            "assertsFirstRate28d": prep_snap.get("assertsFirstRate28d"),
            "zeroHintRate28d": prep_snap.get("zeroHintRate28d"),
            "activeTargetCompany": prep_snap.get("activeTargetCompany"),
            "activeTargetSummary": prep_snap.get("activeTargetSummary"),
            "weakestTopics": prep_snap.get("weakestTopics") or [],
            "topFailureModes": prep_snap.get("topFailureModes") or [],
        },
        "dueRedos": due,
        "todayLoggedReps": prep_snap.get("todayLoggedReps") or [],
        "todayDetectedUnlogged": prep_snap.get("todayDetectedUnlogged") or [],
        "recentReps": recent,
        "targetLists": targets,
        "customItemsCount": len(state.get("customItems") or []),
        "quantCalibration": calibration_summary(),
    }


def tool_focus_courses_recruiting(_args: dict[str, Any]) -> dict[str, Any]:
    snap = read_json(SNAPSHOT_PATH) or {}
    course_progress = read_json(COURSES_DIR / "progress.json")
    pipeline = read_json(RECRUITING_DIR / "pipeline.json")
    recent_apps = read_jsonl(RECRUITING_DIR / "applications.jsonl", limit=25)
    return {
        "courses": snap.get("courses") or [],
        "courseProgress": course_progress,
        "recruitingSummary": snap.get("recruiting") or {},
        "recruitingPipeline": pipeline,
        "recentApplications": recent_apps,
    }


def tool_focus_log_prep_rep(args: dict[str, Any]) -> dict[str, Any]:
    title = str(args.get("title") or "").strip()
    track = str(args.get("track") or "Quant").strip()
    rating = str(args.get("rating") or "Shaky").strip()
    if not title:
        raise ValueError("title is required")

    seconds = args.get("seconds")
    if seconds is None and args.get("minutes") is not None:
        seconds = float(args["minutes"]) * 60.0

    payload: dict[str, Any] = {
        "itemID": args.get("item_id"),
        "title": title,
        "track": track,
        "format": args.get("format"),
        "topic": args.get("topic"),
        "difficulty": args.get("difficulty") or "Medium",
        "rating": rating,
        "seconds": seconds,
        "hintLevel": args.get("hint_level", 0),
        "failureMode": args.get("failure_mode"),
        "aiAssisted": bool(args.get("ai_assisted", False)),
        "assertsFirst": args.get("asserts_first"),
        "selfCaughtBugs": args.get("self_caught_bugs"),
        "externalBugs": args.get("external_bugs"),
        "statedComplexity": args.get("stated_complexity"),
        "fromBlank": args.get("from_blank", True),
        "notes": args.get("notes") or "",
        "followUpID": args.get("follow_up_id"),
        "followUpStatus": args.get("follow_up_status"),
        "newDrills": args.get("new_drills"),
        "redo": args.get("redo"),
        "redoFocus": args.get("redo_focus"),
    }
    cmd = {
        "id": str(uuid.uuid4()),
        "at": now_iso(),
        "sourceAgent": str(args.get("source_agent") or "Gemini 4 Neon"),
        "kind": "log_prep_rep",
        "logPrep": payload,
    }
    append_inbox(cmd)
    return {
        "queued": True,
        "commandID": cmd["id"],
        "message": f"Queued rep '{title}' ({track}, {rating}) for Focus ingestion into spaced repetition.",
    }


def tool_focus_add_fundamental(args: dict[str, Any]) -> dict[str, Any]:
    title = str(args.get("title") or "").strip()
    prompt = str(args.get("prompt") or "").strip()
    answer = str(args.get("answer") or "").strip()
    if not title or not prompt or not answer:
        raise ValueError("title, prompt, and answer are required")

    payload = {
        "title": title,
        "track": str(args.get("track") or "Quant"),
        "format": str(args.get("format") or "Math Derivation"),
        "topic": str(args.get("topic") or "Probability"),
        "difficulty": str(args.get("difficulty") or "Medium"),
        "targetMinutes": args.get("target_minutes"),
        "prompt": prompt,
        "hints": args.get("hints") or [],
        "answer": answer,
        "sourceLabel": str(args.get("source_label") or "Neon Drill"),
    }
    cmd = {
        "id": str(uuid.uuid4()),
        "at": now_iso(),
        "sourceAgent": str(args.get("source_agent") or "Gemini 4 Neon"),
        "kind": "add_fundamental",
        "addFundamental": payload,
    }
    append_inbox(cmd)
    return {
        "queued": True,
        "commandID": cmd["id"],
        "message": f"Queued new fundamental drill '{title}' into Focus Prep Bank.",
    }


def tool_focus_update_life_context(args: dict[str, Any]) -> dict[str, Any]:
    note = str(args.get("note") or "").strip()
    payload: dict[str, Any] = {
        "note": note,
        "mode": args.get("mode"),
        "energy": args.get("energy"),
        "untilDate": args.get("until_date"),
        "availableMinutesOverride": args.get("available_minutes_override"),
    }
    cmd = {
        "id": str(uuid.uuid4()),
        "at": now_iso(),
        "sourceAgent": str(args.get("source_agent") or "Gemini 4 Neon"),
        "kind": "set_life_context",
        "lifeContext": payload,
    }
    append_inbox(cmd)
    return {
        "queued": True,
        "commandID": cmd["id"],
        "message": f"Updated Focus life context: '{note}'.",
    }


def tool_focus_publish_strategist_plan(args: dict[str, Any]) -> dict[str, Any]:
    headline = str(args.get("headline") or "").strip()
    coaching_note = str(args.get("coaching_note") or "").strip()
    blind_spot = str(args.get("blind_spot") or "").strip()
    buckets = args.get("buckets")
    if not headline or not isinstance(buckets, list) or not buckets:
        raise ValueError("headline and non-empty buckets array are required")

    normalized_buckets: list[dict[str, Any]] = []
    for b in buckets:
        mins = int(b.get("budgetMinutes") or b.get("budget_minutes") or 60)
        theme = str(b.get("theme") or f"{mins}m block")
        steps: list[dict[str, Any]] = []
        for idx, s in enumerate(b.get("steps") or []):
            steps.append(
                {
                    "id": str(s.get("id") or f"neon-{mins}-{idx}"),
                    "kind": str(s.get("kind") or "cold_prep"),
                    "category": str(s.get("category") or "LeetCode"),
                    "title": str(s.get("title") or "Focused block"),
                    "detail": str(s.get("detail") or ""),
                    "minutes": max(5, int(s.get("minutes") or 25)),
                    "itemID": s.get("itemID") or s.get("item_id"),
                    "skillName": s.get("skillName") or s.get("skill_name"),
                }
            )
        if steps:
            normalized_buckets.append(
                {"budgetMinutes": mins, "theme": theme, "steps": steps}
            )

    if not normalized_buckets:
        raise ValueError("At least one bucket must have steps")

    plan = {
        "generatedAt": now_iso(),
        "model": str(args.get("model") or "Gemini 4 Neon"),
        "headline": headline,
        "coachingNote": coaching_note,
        "blindSpot": blind_spot,
        "buckets": sorted(normalized_buckets, key=lambda x: x["budgetMinutes"]),
    }
    cmd = {
        "id": str(uuid.uuid4()),
        "at": now_iso(),
        "sourceAgent": plan["model"],
        "kind": "publish_plan",
        "plan": plan,
    }
    append_inbox(cmd)
    return {
        "queued": True,
        "commandID": cmd["id"],
        "buckets": [b["budgetMinutes"] for b in plan["buckets"]],
        "message": f"Published {len(plan['buckets'])}-window Strategist plan to Focus Wake-Up Card & Today.",
    }


def tool_focus_update_target_list(args: dict[str, Any]) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "listID": args.get("list_id"),
        "interviewDate": args.get("interview_date"),
        "active": args.get("active"),
        "items": args.get("items"),
    }
    if all(v is None for v in payload.values()):
        raise ValueError("Provide at least one of interview_date, active, or items")

    cmd = {
        "id": str(uuid.uuid4()),
        "at": now_iso(),
        "sourceAgent": str(args.get("source_agent") or "Gemini 4 Neon"),
        "kind": "update_target_list",
        "updateTargetList": payload,
    }
    append_inbox(cmd)
    return {
        "queued": True,
        "commandID": cmd["id"],
        "message": "Queued target list update for Focus ingestion.",
    }


TOOLS: list[dict[str, Any]] = [
    {
        "name": "focus_briefing",
        "description": "Pull a complete, live executive briefing from Focus.app: active timer/streak, today's focus vs Admin/Focus-tinkering ratio, free window until next Calendar event, life context (travel/break/energy), 2-year $800k north star, Strategist plan, Cold-Unassisted %, Anduril/active targets, courses/exams, and recent day records.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "days": {
                    "type": "integer",
                    "description": "How many recent days of day records to include (1-14, default 7).",
                }
            },
        },
    },
    {
        "name": "focus_day_story",
        "description": "Inspect a specific day's Focus record and screen episodes in depth (timeline, topics studied, shaky concepts, struggles, distractions).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "date": {
                    "type": "string",
                    "description": "'today', 'yesterday', or YYYY-MM-DD.",
                }
            },
        },
    },
    {
        "name": "focus_prep_queue",
        "description": "Inspect the Interview Prep Hub: Cold-Unassisted % and habits scorecard, due spaced-repetition redos, active company target list (tier-1/2 + follow-ups + recurring weaknesses), weakest topics, failure modes, and recent reps.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "track": {
                    "type": "string",
                    "description": "'all', 'swe', 'quant', or 'ml'.",
                }
            },
        },
    },
    {
        "name": "focus_courses_recruiting",
        "description": "Inspect Yale courses (exam countdowns, recent study hours, shaky misconceptions) and Recruiting pipeline (applications, interviews, stale follow-ups).",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "focus_log_prep_rep",
        "description": "Log a completed live interview grill or cold prep rep straight back into Focus.app's spaced-repetition scheduler, habits tracker, and company follow-ups.",
        "inputSchema": {
            "type": "object",
            "required": ["title", "track", "rating"],
            "properties": {
                "item_id": {"type": "string", "description": "Optional canonical Focus PrepItem ID (e.g. 'lc:number-of-islands', 'quant:ev-hth-vs-htt')."},
                "title": {"type": "string"},
                "track": {"type": "string", "description": "'SWE', 'Quant', or 'ML'."},
                "format": {"type": "string", "description": "'Algorithm', 'Practical & Systems', 'CS Fundamentals', 'Quant Problem', 'Math Derivation', 'Quant & Stats', 'ML Coding', or 'ML Theory & Systems'."},
                "topic": {"type": "string"},
                "difficulty": {"type": "string", "description": "'Easy', 'Medium', or 'Hard'."},
                "rating": {"type": "string", "description": "'Got it', 'Shaky', or 'Struggled'."},
                "minutes": {"type": "number", "description": "Duration in minutes."},
                "hint_level": {"type": "integer", "description": "0=none, 1=small nudge, 2=approach hint, 3=saw solution."},
                "failure_mode": {"type": "string", "description": "'Spotting approach', 'Bugs / edge cases', 'Too slow', 'Math / derivation', or 'Concept gap'."},
                "ai_assisted": {"type": "boolean", "description": "False for zero-AI live grills (default false); true if user relied on AI answers."},
                "asserts_first": {"type": "boolean"},
                "self_caught_bugs": {"type": "integer"},
                "external_bugs": {"type": "integer"},
                "stated_complexity": {"type": "boolean"},
                "notes": {"type": "string", "description": "Crisp takeaway, bug, or proof gap to remember."},
                "follow_up_id": {"type": "string"},
                "follow_up_status": {"type": "string", "description": "'Unreviewed', 'Can explain', or 'Coded'."},
                "redo": {"type": "string", "enum": ["in_an_hour", "later_today", "tomorrow", "in_2_days"], "description": "Set when the user wants this same problem back from a blank file soon (e.g. after sinking a long time into one approach). Only when they ask for it."},
                "redo_focus": {"type": "string", "description": "What to focus on in that redo, e.g. 'from blank: Kahn's BFS' or 'try the heap approach instead'."},
                "source_agent": {"type": "string", "description": "e.g. 'Gemini 4 Neon', 'Claude Code', 'Codex'."},
                "new_drills": {
                    "type": "array",
                    "description": "Optional weak-spot fundamental drills discovered during the grill to add to Focus's spaced-repetition bank.",
                    "items": {
                        "type": "object",
                        "required": ["title", "track", "format", "topic", "prompt", "answer"],
                        "properties": {
                            "title": {"type": "string"},
                            "track": {"type": "string"},
                            "format": {"type": "string"},
                            "topic": {"type": "string"},
                            "difficulty": {"type": "string"},
                            "prompt": {"type": "string"},
                            "hints": {"type": "array", "items": {"type": "string"}},
                            "answer": {"type": "string"},
                        },
                    },
                },
            },
        },
    },
    {
        "name": "focus_add_fundamental",
        "description": "Add a permanent CS, Quant, Math, or ML fundamental derivation/diagnostic drill into Focus's Interview Prep Bank.",
        "inputSchema": {
            "type": "object",
            "required": ["title", "track", "format", "topic", "prompt", "answer"],
            "properties": {
                "title": {"type": "string"},
                "track": {"type": "string"},
                "format": {"type": "string"},
                "topic": {"type": "string"},
                "difficulty": {"type": "string"},
                "target_minutes": {"type": "integer"},
                "prompt": {"type": "string"},
                "hints": {"type": "array", "items": {"type": "string"}},
                "answer": {"type": "string"},
                "source_label": {"type": "string"},
            },
        },
    },
    {
        "name": "focus_update_life_context",
        "description": "Update Focus's real-life context (travel, break, recovery, energy, available time override) so the Strategist and Wake-Up Card adapt immediately.",
        "inputSchema": {
            "type": "object",
            "required": ["note"],
            "properties": {
                "note": {"type": "string", "description": "Concise 1-line real-life context."},
                "mode": {"type": "string", "description": "'Normal', 'Travel / Break', 'Finals Crunch', 'Interview Final', or 'Recovery'."},
                "energy": {"type": "string", "description": "'High', 'Normal', or 'Low'."},
                "until_date": {"type": "string", "description": "Optional ISO-8601 expiry timestamp (e.g. '2026-12-01T00:00:00Z')."},
                "available_minutes_override": {"type": "integer", "description": "Optional explicit window in minutes (30, 60, 90, 120, 240)."},
            },
        },
    },
    {
        "name": "focus_publish_strategist_plan",
        "description": "Publish a freshly reasoned 5-bucket Contingency Ladder (30, 60, 90, 120, 240 min) directly to Focus.app's Wake-Up Card and Today dashboard.",
        "inputSchema": {
            "type": "object",
            "required": ["headline", "coaching_note", "blind_spot", "buckets"],
            "properties": {
                "headline": {"type": "string"},
                "coaching_note": {"type": "string"},
                "blind_spot": {"type": "string"},
                "model": {"type": "string", "description": "e.g. 'Gemini 4 Neon'."},
                "buckets": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "required": ["budgetMinutes", "theme", "steps"],
                        "properties": {
                            "budgetMinutes": {"type": "integer"},
                            "theme": {"type": "string"},
                            "steps": {
                                "type": "array",
                                "items": {
                                    "type": "object",
                                    "required": ["kind", "category", "title", "detail", "minutes"],
                                    "properties": {
                                        "kind": {"type": "string", "description": "'cold_prep', 'agent_grill', 'coursework', 'recruiting', 'spike', 'calibration', or 'break'."},
                                        "category": {"type": "string"},
                                        "title": {"type": "string"},
                                        "detail": {"type": "string"},
                                        "minutes": {"type": "integer"},
                                        "itemID": {"type": "string"},
                                        "skillName": {"type": "string"},
                                    },
                                },
                            },
                        },
                    },
                },
            },
        },
    },
    {
        "name": "focus_update_target_list",
        "description": "Update an Interview Prep company target list in Focus.app (set interview date, toggle active, promote/demote tiers/ranks, update notes or follow-up statuses) without clobbering existing progress.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "list_id": {"type": "string", "description": "Optional target list ID (defaults to active target list)."},
                "interview_date": {"type": "string", "description": "Optional ISO-8601 interview date (e.g. '2026-12-01T19:00:00Z')."},
                "active": {"type": "boolean"},
                "source_agent": {"type": "string"},
                "items": {
                    "type": "array",
                    "description": "Per-item patches matched by itemID (e.g. 'lc:pacific-atlantic-water-flow').",
                    "items": {
                        "type": "object",
                        "required": ["itemID"],
                        "properties": {
                            "itemID": {"type": "string"},
                            "title": {"type": "string"},
                            "tier": {"type": "integer"},
                            "rank": {"type": "integer"},
                            "seedStatus": {"type": "string"},
                            "notes": {"type": "string"},
                            "alreadyAsked": {"type": "boolean"},
                            "followUps": {
                                "type": "array",
                                "items": {
                                    "type": "object",
                                    "required": ["id"],
                                    "properties": {
                                        "id": {"type": "string"},
                                        "prompt": {"type": "string"},
                                        "status": {"type": "string", "description": "'Unreviewed', 'Can explain', or 'Coded'."},
                                        "notes": {"type": "string"},
                                    },
                                },
                            },
                        },
                    },
                },
            },
        },
    },
]

HANDLERS = {
    "focus_briefing": tool_focus_briefing,
    "focus_day_story": tool_focus_day_story,
    "focus_prep_queue": tool_focus_prep_queue,
    "focus_courses_recruiting": tool_focus_courses_recruiting,
    "focus_log_prep_rep": tool_focus_log_prep_rep,
    "focus_add_fundamental": tool_focus_add_fundamental,
    "focus_update_life_context": tool_focus_update_life_context,
    "focus_publish_strategist_plan": tool_focus_publish_strategist_plan,
    "focus_update_target_list": tool_focus_update_target_list,
}


def send(msg: dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(msg, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle_request(req: dict[str, Any]) -> dict[str, Any] | None:
    method = req.get("method")
    req_id = req.get("id")
    params = req.get("params") or {}

    if method == "notifications/initialized" or req_id is None:
        return None

    if method == "initialize":
        proto = params.get("protocolVersion") or "2024-11-05"
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": proto,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "focus-harness", "version": "1.0.0"},
            },
        }

    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}

    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}}

    if method == "tools/call":
        name = params.get("name")
        args = params.get("arguments") or {}
        handler = HANDLERS.get(name)
        if not handler:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [{"type": "text", "text": f"Unknown tool: {name}"}],
                    "isError": True,
                },
            }
        try:
            data = handler(args)
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [{"type": "text", "text": json.dumps(data, indent=2, ensure_ascii=False)}],
                    "isError": False,
                },
            }
        except Exception as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [{"type": "text", "text": f"Error in {name}: {exc}"}],
                    "isError": True,
                },
            }

    return {
        "jsonrpc": "2.0",
        "id": req_id,
        "error": {"code": -32601, "message": f"Method not found: {method}"},
    }


def main() -> None:
    for line in sys.stdin:
        s = line.strip()
        if not s:
            continue
        try:
            req = json.loads(s)
        except Exception as exc:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": f"Parse error: {exc}"}})
            continue
        if isinstance(req, dict):
            resp = handle_request(req)
            if resp is not None:
                send(resp)


if __name__ == "__main__":
    main()
