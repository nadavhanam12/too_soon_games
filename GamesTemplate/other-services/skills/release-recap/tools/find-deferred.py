"""Find what Nadav asked to keep for later, and where chats said they saved it.

Usage: python -I find-deferred.py [--since YYYY-MM-DD] [--project-dir ...] [--skip <current session id>]
Prints two lists: (1) user messages with a "later / write it down / add to the list" phrase,
(2) assistant lines that say they saved something to a list or file. Compare both with
GamesTemplate/docs/BACKLOG.md; anything missing there is an open item.
"""
import argparse, glob, json, os, re, sys
from datetime import datetime, timezone

sys.stdout.reconfigure(encoding="utf-8")
ap = argparse.ArgumentParser()
ap.add_argument("--since", default="1970-01-01")
ap.add_argument("--project-dir", default=os.path.expanduser("~/.claude/projects/C--Users-PC-Desktop-Projects-too-soon-games"))
ap.add_argument("--skip", default="")
a = ap.parse_args()
since = datetime.fromisoformat(a.since).replace(tzinfo=timezone.utc).timestamp()

ASK = re.compile(r"(אחר ?כך|בהמשך|תרשום|תוסיף ל|להוסיף ל|תשמור|לשמור ל|לטיפול|לרשימ|משימות|בקלוג|backlog|later|todo|נדחה|לא עכשיו|בפעם הבאה|לזכור|תזכיר|נחזור|לעתיד)", re.I)
SAVED = re.compile(r"(רשמתי|הוספתי|נרשם|שמרתי|saved|added|noted)[^\n]{0,80}(בקלוג|BACKLOG|רשימ|TODO|לטיפול|אחר כך|later|follow|פתוח|רעיונות|ideas|DECISIONS|CLAUDE\.md|README|זיכרון|memory)", re.I)

asks, saves, seen = [], [], set()
for p in sorted(glob.glob(os.path.join(a.project_dir, "*.jsonl")), key=os.path.getmtime):
    sid = os.path.basename(p)[:8]
    if os.path.getmtime(p) < since or (a.skip and sid.startswith(a.skip[:8])):
        continue
    for line in open(p, encoding="utf-8", errors="replace"):
        try:
            o = json.loads(line)
        except json.JSONDecodeError:
            continue  # a half-written last line while that chat is still running
        if o.get("isSidechain") or o.get("isMeta") or not isinstance(o.get("message"), dict):
            continue
        day = (o.get("timestamp") or "")[:10]
        c = o["message"].get("content")
        if o.get("type") == "user":
            t = c if isinstance(c, str) else " ".join(x.get("text", "") for x in c if isinstance(x, dict) and x.get("type") == "text")
            t = t.strip()
            if t and not t.startswith("<") and "being continued from a previous" not in t and ASK.search(t) and t[:200] not in seen:
                seen.add(t[:200]); asks.append(f"[{day} {sid}] " + t.replace("\n", " ")[:600])
        elif o.get("type") == "assistant" and isinstance(c, list):
            for x in c:
                if isinstance(x, dict) and x.get("type") == "text":
                    for para in x["text"].split("\n"):
                        if SAVED.search(para) and para[:120] not in seen:
                            seen.add(para[:120]); saves.append(f"[{day} {sid}] " + para[:350])

print("## Nadav asked to keep for later"); print("\n".join(asks) or "(none)")
print("\n## Chats said they saved something"); print("\n".join(saves) or "(none)")
print("\nAlso grep the repo for other open lists: sections named 'פתוח' / 'Open' / 'Ideas to build later' / 'Not checked yet' in README.md and CLAUDE.md files.")
