"""Cheap digest of Claude Code chats, so a recap never reads whole transcripts.

Usage: python -I digest-chats.py --since 2026-11-18 [--project-dir <~/.claude/projects/...>] > digest.txt
Prints, per chat changed since the date: its title, first/last time, every user message (700 chars),
and the last 4 assistant texts / wrap-ups (2500 chars). Skips sidechains (subagents).
"""
import argparse, glob, json, os, sys
from datetime import datetime, timezone

sys.stdout.reconfigure(encoding="utf-8")
ap = argparse.ArgumentParser()
ap.add_argument("--since", required=True, help="YYYY-MM-DD; chats modified on or after this day")
ap.add_argument("--project-dir", default=os.path.expanduser("~/.claude/projects/C--Users-PC-Desktop-Projects-too-soon-games"))
ap.add_argument("--skip", default="", help="session id prefix to skip (the current chat)")
a = ap.parse_args()
since = datetime.fromisoformat(a.since).replace(tzinfo=timezone.utc).timestamp()

for p in sorted(glob.glob(os.path.join(a.project_dir, "*.jsonl")), key=os.path.getmtime):
    sid = os.path.basename(p)[:-6]
    if os.path.getmtime(p) < since or (a.skip and sid.startswith(a.skip)):
        continue
    users, asst, title, first, last = [], [], None, None, None
    for line in open(p, encoding="utf-8", errors="replace"):
        try:
            o = json.loads(line)
        except json.JSONDecodeError:
            continue  # a half-written last line while that chat is still running
        ts = o.get("timestamp")
        if ts:
            first = first or ts
            last = ts
        if o.get("type") in ("custom-title", "summary"):
            title = o.get("customTitle") or o.get("summary") or title
        m = o.get("message")
        if not isinstance(m, dict) or o.get("isSidechain"):
            continue
        c = m.get("content")
        if o.get("type") == "user" and not o.get("isMeta"):
            t = c if isinstance(c, str) else " ".join(x.get("text", "") for x in c if isinstance(x, dict) and x.get("type") == "text")
            t = t.strip()
            if t and not t.startswith("<"):
                users.append(t[:700])
        if o.get("type") == "assistant" and isinstance(c, list):
            for x in c:
                if not isinstance(x, dict):
                    continue
                if x.get("type") == "text" and x["text"].strip():
                    asst.append(x["text"])
                if x.get("type") == "tool_use" and x.get("name", "").endswith("wrap_up"):
                    asst.append("WRAPUP: " + json.dumps(x.get("input"), ensure_ascii=False))
    print("=" * 20, sid, title, first, last)
    for u in users:
        print("U>", u.replace("\n", " "))
    print("--- last assistant texts")
    for t in asst[-4:]:
        print("A>", t[:2500])
