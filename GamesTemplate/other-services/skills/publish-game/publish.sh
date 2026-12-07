#!/usr/bin/env bash
# Publish a game: bugcheck → register (games.json + API) → bump → build client → build site → deploy → verify.
#   bash publish.sh <GameId> [--dry-run] [--skip-bugcheck "<reason>"] [--events-done]
# --dry-run: everything local (no API registration, no deploy, no version bump, games.json written to a .preview file).
# Runs in Git Bash on Windows (Node 22+). Paths per docs/CONTRACTS.md.
set -euo pipefail

GAME_ID="${1:-}"; shift || true
[ -n "$GAME_ID" ] || { echo "usage: publish.sh <GameId> [--dry-run] [--skip-bugcheck \"reason\"]" >&2; exit 2; }
DRY=0; SKIP_BUG=0; SKIP_REASON=""; EVENTS_DONE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --events-done) EVENTS_DONE=1 ;;   # the user answered the events question and events-feed.json is up to date (decision 60)
    --skip-bugcheck) SKIP_BUG=1; SKIP_REASON="${2:-}"; shift || true
      [ -n "$SKIP_REASON" ] || { echo "--skip-bugcheck needs a reason typed by the user" >&2; exit 2; } ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac; shift
done

HERE="$(cd "$(dirname "$0")" && pwd)"
TPL="$(cd "$HERE/../../.." && pwd)"             # GamesTemplate
ROOT="$(cd "$TPL/.." && pwd)"                   # repo root
GAME_DIR="$ROOT/Games/$GAME_ID"
GAME_JSON="$GAME_DIR/game.json"
REGISTRY="$TPL/games.json"
STUDIO="$TPL/studio.json"
DEVVARS="$TPL/server-and-data/worker/.dev.vars"
BUGCHECK="$TPL/other-services/bugcheck/run.mjs"
WRANGLER="$TPL/server-and-data/worker/node_modules/.bin/wrangler"   # the pinned wrangler (Node 20); a bare npx would fetch one that needs Node 22

step() { printf '\n[publish] %s\n' "$*"; }
warn() { printf '[publish] WARNING: %s\n' "$*"; }
fail() { printf '\n[publish] FAILED: %s\n' "$*" >&2; exit 1; }
jq_() { node -e "const j=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8'));const v=process.argv[2].split('.').reduce((o,k)=>o==null?undefined:o[k],j);console.log(v==null?'':(typeof v==='object'?JSON.stringify(v):v))" "$1" "$2"; }

[ -f "$GAME_JSON" ] || fail "no $GAME_JSON"
SLUG="$(jq_ "$GAME_JSON" slug)"; TITLE="$(jq_ "$GAME_JSON" title)"
MAX="$(jq_ "$GAME_JSON" score.max)"; MIN_D="$(jq_ "$GAME_JSON" score.minDurationS)"; MIN_D="${MIN_D:-0}"
PER_S="$(jq_ "$GAME_JSON" score.maxPerS)"   # optional: score per second of play the API accepts at most
[ -n "$SLUG" ] && [ -n "$TITLE" ] && [ -n "$MAX" ] || fail "game.json needs slug, title, score.max"
PUBLIC_BASE="$(jq_ "$STUDIO" publicBase 2>/dev/null || true)"; API_BASE="$(jq_ "$STUDIO" apiBase 2>/dev/null || true)"
echo "[publish] $GAME_ID → /$SLUG/  (\"$TITLE\")  dry-run=$DRY"
[ -f "$GAME_DIR/research.md" ] || warn "research.md missing - allowed (RULES 4), but it is due within 3 days of the release; the daily reminder will nag"

# 0. share/cover images (RULES 21א): generated from the title screen when missing; hand-made files are kept
step "assets"
node "$TPL/other-services/assets/make-assets.mjs" "$GAME_ID" || fail "could not make og/cover images (other-services/assets/make-assets.mjs)"
for A in cover ogImage; do P="$(jq_ "$GAME_JSON" $A)"; [ -z "$P" ] || [ -f "$GAME_DIR/$P" ] || fail "game.json.$A points to $P which does not exist"; done

# 0ב. events feed (decision 60): a real release needs the user's answer about big events since the previous game
step "events feed"
if [ "$EVENTS_DONE" = 1 ]; then echo "  events-feed.json confirmed up to date"
elif [ "$DRY" = 1 ]; then warn "events feed not confirmed (dry-run continues)"
else fail "ask the user which big global events happened since the previous game (none is an answer), update $TPL/events-feed.json (max 3 between two games), then rerun with --events-done"; fi

# 1. bugcheck
step "bugcheck"
if [ "$SKIP_BUG" = 1 ]; then
  warn "bugcheck SKIPPED - reason: $SKIP_REASON"
elif [ -f "$BUGCHECK" ]; then
  # server checks: the local wrangler dev if it is up, otherwise the deployed API from studio.json
  if ! curl -s -m 2 -o /dev/null http://127.0.0.1:8787/v1/version && [ -n "$API_BASE" ]; then export API_BASE; echo "  (local API down, bugcheck uses $API_BASE)"; fi
  node "$BUGCHECK" "$GAME_ID" --server || fail "bugcheck red - see $TPL/other-services/bugcheck/out/report.md"
else
  [ "$DRY" = 1 ] && warn "bugcheck tool not found at $BUGCHECK (dry-run continues)" || fail "bugcheck tool not found at $BUGCHECK"
fi

# 3. register in games.json
step "register in games.json"
REG_OUT="$REGISTRY"; [ "$DRY" = 1 ] && REG_OUT="$REGISTRY.preview"
node - "$GAME_JSON" "$REGISTRY" "$REG_OUT" "$GAME_ID" <<'EOF'
const fs=require('fs');const [gj,reg,out,id]=process.argv.slice(2);
const g=JSON.parse(fs.readFileSync(gj,'utf8'));
let r={games:[]};try{r=JSON.parse(fs.readFileSync(reg,'utf8'));}catch{}
const {score,share,screens,...pub}=g;pub.id=pub.id||id;
const i=r.games.findIndex(x=>x.slug===pub.slug||x.id===pub.id);
// a republish keeps the first release date: it is the game's release record (the 2026-11-24 republish of all four
// games wrote that day over their 2026-11-18 dates)
pub.publishedAt=pub.publishedAt||(i>=0&&r.games[i].publishedAt)||new Date().toISOString().slice(0,10);pub.status=pub.status||'live';
if(i>=0)r.games[i]={...r.games[i],...pub};else r.games.unshift(pub);
fs.writeFileSync(out,JSON.stringify(r,null,2)+'\n');console.log('  '+(i>=0?'updated':'added')+' '+pub.slug+' → '+out);
EOF

# 4. register in the API
step "register in the API"
if [ "$DRY" = 1 ]; then
  echo "  (dry-run) PUT $API_BASE/v1/games/... skipped"
elif [ -z "$API_BASE" ]; then
  fail "studio.json apiBase is empty - deploy the server first (/deploy-server) and set apiBase"
else
  [ -f "$DEVVARS" ] || fail "$DEVVARS missing (needed for x-admin-key)"
  KEY="$(grep -E '^ADMIN_KEY=' "$DEVVARS" | head -1 | cut -d= -f2- | tr -d '\r')"
  BODY="$(node -e "const [n,m,d,r]=process.argv.slice(1);console.log(JSON.stringify({name:n,maxScore:Number(m),minDurationS:Number(d),maxScorePerS:r?Number(r):null}))" "$TITLE" "$MAX" "$MIN_D" "$PER_S")"
  CODE="$(curl -s -o /tmp/publish-api.json -w '%{http_code}' -X PUT "$API_BASE/v1/admin/games/$SLUG" -H "x-admin-key: $KEY" -H 'content-type: application/json' -d "$BODY" || true)"
  [ "$CODE" = "200" ] || fail "API registration returned $CODE: $(cat /tmp/publish-api.json 2>/dev/null)"
  echo "  registered $SLUG (max $MAX, min ${MIN_D}s)"
fi

# 5. bump version
step "version"
CUR="$(jq_ "$GAME_JSON" version)"; CUR="${CUR:-0.0.0}"
IFS=. read -r MA MI PA <<<"$CUR"; NEW="$MA.$MI.$((PA+1))"
if [ "$DRY" = 1 ]; then echo "  (dry-run) $CUR → $NEW"; else
  node -e "const fs=require('fs');const p=process.argv[1];const j=JSON.parse(fs.readFileSync(p,'utf8'));j.version=process.argv[2];fs.writeFileSync(p,JSON.stringify(j,null,2)+'\n')" "$GAME_JSON" "$NEW"
  # the registry entry was written in step 3 with the version before the bump: the site showed the previous version
  # and its media URLs (?v=<version>, frontend games.ts mediaUrl) were keyed to it
  node -e "const fs=require('fs');const [p,slug,v]=process.argv.slice(1);const j=JSON.parse(fs.readFileSync(p,'utf8'));const g=(j.games||[]).find(x=>x.slug===slug);if(!g)throw new Error('games.json has no entry for '+slug);g.version=v;fs.writeFileSync(p,JSON.stringify(j,null,2)+'\n')" "$REGISTRY" "$SLUG" "$NEW" || fail "could not write the new version into $REGISTRY"
  echo "  $CUR → $NEW"; fi

# 6. build client
step "build client"
( cd "$TPL/common-game-code" && [ -d node_modules ] || npm install --no-audit --no-fund >/dev/null; npm run -s build -- "$GAME_ID" ) || fail "client build failed"
[ -f "$TPL/dist/$SLUG/index.html" ] || fail "expected $TPL/dist/$SLUG/index.html after the client build"

# 6ב. live-demo clip for the home page (decision 64): recorded from the built game when missing, then registered.
# The file is game.json's "clip" (default assets/clip.webm). A hand-made clip gets its own name (e.g. Nice City's
# assets/clip-hook.webm, from the launch hook video): a new name is a new URL, so it reaches returning visitors without
# waiting for the next release (the media files are cached for a year under ?v=<version>, RULES 22ב).
step "clip"
CLIP="$(node -e "const j=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8'));console.log(j.clip||'assets/clip.webm')" "$GAME_JSON")"
if [ -f "$GAME_DIR/$CLIP" ]; then echo "  Games/$GAME_ID/$CLIP exists (delete it to record a new one)"
else
  [ "$CLIP" = "assets/clip.webm" ] || fail "game.json clip is $CLIP but Games/$GAME_ID/$CLIP is missing (make-clip.mjs only records assets/clip.webm)"
  node "$TPL/other-services/assets/make-clip.mjs" "$GAME_ID" || warn "clip not recorded - the home page falls back to the cover image"
fi
if [ -f "$GAME_DIR/$CLIP" ]; then
  [ -f "$TPL/dist/$SLUG/$CLIP" ] || cp "$GAME_DIR/$CLIP" "$TPL/dist/$SLUG/$CLIP"
  node - "$GAME_JSON" "$REG_OUT" "$SLUG" "$CLIP" <<'EOF2'
const fs=require('fs');const [gj,reg,slug,clip]=process.argv.slice(2);
for(const f of [gj,reg]){const j=JSON.parse(fs.readFileSync(f,'utf8'));
  if(f===gj)j.clip=clip;else{const g=(j.games||[]).find(x=>x.slug===slug);if(g)g.clip=clip;}
  fs.writeFileSync(f,JSON.stringify(j,null,2)+'\n');}
EOF2
fi

# 7. build site
step "build site"
( cd "$TPL/frontend" && [ -d node_modules ] || npm install --no-audit --no-fund >/dev/null; npm run -s build ) || fail "site build failed"
[ -f "$TPL/dist/index.html" ] || fail "expected $TPL/dist/index.html after the site build"

# 8. deploy
step "deploy"
if [ "$DRY" = 1 ]; then
  echo "  (dry-run) npx wrangler pages deploy dist --project-name toosoon-games"
  echo; echo "[publish] dry run complete - built to $TPL/dist, nothing deployed, registry preview at $REG_OUT"
  exit 0
fi
[ -x "$WRANGLER" ] || fail "pinned wrangler missing - run npm install in server-and-data/worker"
( cd "$TPL" && "$WRANGLER" whoami >/dev/null 2>&1 ) || fail "not logged in to Cloudflare. Run:  npx wrangler login   (in server-and-data/worker) then rerun."
( cd "$TPL" && "$WRANGLER" pages deploy dist --project-name toosoon-games --commit-dirty=true ) || fail "deploy failed (previous deployment stays live). First time? $WRANGLER pages project create toosoon-games --production-branch main"

# 9. verify
step "verify"
if [ -z "$PUBLIC_BASE" ]; then warn "studio.json publicBase empty - verify manually"; else
  URL="$PUBLIC_BASE/$SLUG/"
  C1="$(curl -s -o /dev/null -w '%{http_code}' "$URL" || true)"; echo "  $URL → $C1"
  [ "$C1" = "200" ] || warn "game page is not 200"
  OG="$(curl -s "$URL?c=42&n=Test" | grep -o 'og:title" content="[^"]*' | head -1 || true)"; echo "  og:title with challenge → ${OG:-<none>}"
  printf '%s' "$OG" | grep -q 'Test scored 42' || warn "challenge OG rewrite not detected (is _worker.js in dist?)"
  # security (2026-12-06 audit): a nick with "$'" must stay plain text in og:title, not splice the page in (rewrite.ts)
  OG2="$(curl -s "$URL?c=5&n=%24%27" | grep -o 'og:title" content="[^"]*' | head -1 || true)"; echo "  og:title with nick \$' → ${OG2:-<none>}"
  printf '%s' "$OG2" | grep -q '\$&#39; scored 5' || warn "nick \$' not kept literal in og:title (functions/rewrite.ts setMeta)"
  # security headers from dist/_headers (frontend/build.ts): CSP with frame-ancestors, X-Frame-Options, HSTS
  HDRS="$(curl -sI "$URL" | tr -d '\r' || true)"
  for H in "content-security-policy:.*frame-ancestors 'self'" "x-frame-options: SAMEORIGIN" "strict-transport-security: max-age="; do
    printf '%s' "$HDRS" | grep -qi "^$H" && echo "  header ok: ${H%%:*}" || warn "security header missing on the game page: ${H%%:*} (frontend/build.ts _headers)"
  done
fi
if [ -n "$API_BASE" ]; then
  C2="$(curl -s -o /dev/null -w '%{http_code}' "$API_BASE/v1/games/$SLUG/board" || true)"; echo "  board → $C2"
  [ "$C2" = "200" ] || warn "board is not 200 - is the game registered in the API?"
fi

# 10. release record
step "release record"
node -e "const fs=require('fs');fs.writeFileSync(process.argv[1],JSON.stringify({publishedAt:new Date().toISOString(),version:process.argv[2],url:process.argv[3]},null,2)+'\n')" "$GAME_DIR/.release.json" "$NEW" "${PUBLIC_BASE:-}/$SLUG/"
echo "  $GAME_DIR/.release.json"
echo; echo "[publish] done: $TITLE v$NEW → ${PUBLIC_BASE:-<publicBase>}/$SLUG/"
echo "[publish] next: the phone checklist (SKILL.md §2) and the retention reminder (§3)."
