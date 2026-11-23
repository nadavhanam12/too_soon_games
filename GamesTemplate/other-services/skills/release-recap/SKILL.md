---
name: release-recap
description: Recap a Too Soon Games release after it ships - sweep the chats since the release for deferred and open items (grouped by topic), run a retro on recurring problems with Nadav's approval, write the game's retro.md with live numbers, record the decisions for the next game, and build a Hebrew summary deck (Slides artifact, RTL-safe) plus a PDF for WhatsApp, saved in the repo. Use for /release-recap <GameId>, "recap the release", "תעבור על הצ'אטים מהריליס", "רטרו לריליס", "מצגת סיכום ריליס".
---

# /release-recap <GameId>

Made from the Nice City recap of 2026-11-24, which Nadav called a good method for every release. The output of that
run is the reference: `Games/WastedForSix/retro.md`, `GamesTemplate/docs/BACKLOG.md` (sections from 2026-11-24),
`GamesTemplate/docs/DECISIONS.md` decision 92, and `Games/WastedForSix/release-deck/`.

Talk to Nadav in Hebrew and follow the global CLAUDE.md rules for Hebrew text (start lines in Hebrew, Hebrew names for
brands, no English lists inside a sentence, dates joined by Hebrew words). Every stage below ends by showing the result
and waiting; never build the next stage on an unapproved one. **Ask before every commit and every push.**

Tools: `GamesTemplate/other-services/skills/release-recap/tools/` (run Python with `-I`).

## 1. Sweep the chats since the release

1. Find the release: the last launch / publish commits (`git log`) and the `.release.json` dates. Rename the session.
2. List the chats (`mcp__ccd_session_mgmt__list_sessions`, include archived) and pick the ones in this project since
   the release. Never read whole transcripts: digest them cheaply first.
   ```
   python -I tools/digest-chats.py --since <YYYY-MM-DD> --skip <this session id> > <scratchpad>/digest.txt
   python -I tools/find-deferred.py --since <YYYY-MM-DD> --skip <this session id> > <scratchpad>/deferred.txt
   ```
   Read the digest in pages. Use a subagent only if it is very long.
3. Also read the other open lists in the repo, not only `BACKLOG.md`: sections named "פתוח" / "Open" / "Not checked yet" /
   "Ideas to build later" in `README.md` and `CLAUDE.md` files (in 2026-11 a 17-row list hid in
   `PublishGamesPipeline/README.md`), `launch/state.json` stages left pending, and `git status` for uncommitted work.
4. **Reply:** open items grouped by topic (code not committed or not live, analytics, launch, retro/research rule,
   accounts and access, promises in the UI not built yet, marketing and pipeline). Mark with 🆕 what is not in
   `BACKLOG.md` yet. Say which items belong to another chat that is still working, and leave them to it.

## 2. Retro on recurring problems

1. From the same digest: problems that came back more than once (uncommitted work, steps closed too early, data
   polluted by our own visits, accounts not ready, many review rounds on one asset, bugs found only after launch,
   promises in the UI, guessed fixes). For each: what happened, with evidence, and the proposed rule or change.
2. **Wait for Nadav's answer per item.** He approves, rejects or rewrites each one. Approved items go to `BACKLOG.md`
   (a dated section); working-style rules go to memory (and to the global CLAUDE.md only if he asks).
3. Before proposing a rule, check whether it already exists or another chat already did it (code, memory, skills),
   and say so instead of proposing it again.

## 3. The game's retro.md (rule 22א)

Write `Games/<GameId>/retro.md`: times vs the plan (from `git log` and the chats), the numbers, what worked, what did
not, and the changes for the template, rules and skills. Only for the game Nadav names; he can waive older games.

**Numbers must be current and clean:**
- Players, one-day share and winners: read the live D1 database read-only with `wrangler`, excluding
  `excluded_users` (and team scores like Nadav's and Gal's):
  `npx wrangler d1 execute toosoon --remote --json --command "SELECT ..."` from `GamesTemplate/server-and-data/worker`.
  Never use the admin key from `.dev.vars` against production.
- Visits, the start-to-first-stage share and per-stage completion come from Analytics Engine (the admin page or the
  admin chat). Say which date each number is from, and whether anything changed since.
- The last stage ends in `game_win`, not `stage_complete`: count it that way.

## 4. Decisions for the next game

Ask Nadav what changes for the next game; offer at most 3 more ideas on one axis (CLAUDE.md option rule) and add only
the ones he picks. Record them as one numbered decision in `GamesTemplate/docs/DECISIONS.md` (decision 92 is the
example), after he confirms.

## 5. The summary deck (Hebrew, for the team)

1. `Artifact` → `quickstart` with intent `slides`, then create from the Slides type (title "<Game>: סיכום הריליס").
2. Outline of 12 slides (the Nice City deck is the template; reuse its `project/deck.css`):
   cover with the title art · what shipped (cards) · the game in four beats with the montage · time vs plan (table) ·
   the numbers (six tiles) · where players drop (bars per stage) · server and site (with the leaderboard shot) ·
   marketing (with the result screen) · what worked · what did not work · what changes in the next game (yellow
   statement slide, Nadav's words) · next steps and questions to discuss. Speaker notes on each slide; English details
   (journalist names, clip names) go there, not on the slide.
3. Images: the game's own art and real screenshots (title painting, montage, result screen, the board on a phone at
   375 wide with `?internal=1`, real data only). Upload with `asset: true`.
4. **RTL that survives Slides** (global CLAUDE.md, "Hebrew (RTL) slide decks"): no `direction: rtl`; every row written
   right-to-left in the source; then
   ```
   python -I tools/rtl-marks.py <folder holding project/>
   ```
5. Check by rendering the way Slides does, look at every shot, fix, and send the shots to Nadav:
   ```
   node tools/render-deck.mjs <deckDir> --pdf <deckDir>/<Game>-release-recap.pdf
   ```
   `<deckDir>` needs `img/<files>` and `img/map.json` (blob id → file). Say it is a local render, not the Slides viewer.
6. Before every change, re-read the deck's files from the artifact: Nadav edits it in the page. Keep his wording; remove
   only position hacks he added to work around a layout bug you have fixed, and say so.

## 6. Save and share

- Copy the deck into `Games/<GameId>/release-deck/` (`project/`, `img/` with `map.json`, `preview.html`, the PDF and a
  short Hebrew `README.md` with the artifact link). Ask, then commit only these files; push only when asked.
- For WhatsApp: send the PDF. The artifact link opens only for people it was shared with (Share menu), and
  `preview.html` needs its `img/` folder.
