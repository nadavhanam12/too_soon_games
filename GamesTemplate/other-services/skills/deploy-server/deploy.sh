#!/usr/bin/env bash
# Deploy the Too Soon Games API (Cloudflare Worker + D1).
#   bash deploy.sh                # backup → typecheck → bump VERSION → migrations → deploy → verify
#   bash deploy.sh --first-time   # also: d1 create, write database_id, push secrets from .dev.vars
#   bash deploy.sh --dry-run      # print what would happen; changes nothing (no bump, no deploy)
# Runs in Git Bash on Windows (Node 22+, wrangler 4.x). Never prints secret values.
set -euo pipefail

FIRST=0; DRY=0
for a in "$@"; do
  case "$a" in
    --first-time) FIRST=1 ;;
    --dry-run) DRY=1 ;;
    *) echo "unknown flag: $a" >&2; exit 2 ;;
  esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
WORKER="$(cd "$HERE/../../../server-and-data/worker" && pwd)"
BACKUP="$WORKER/../backup/export.sh"
cd "$WORKER"

step() { printf '\n[deploy] %s\n' "$*"; }
warn() { printf '[deploy] WARNING: %s\n' "$*"; }
fail() { printf '\n[deploy] FAILED: %s\n' "$*" >&2; exit 1; }
run()  { if [ "$DRY" = 1 ]; then echo "  (dry-run) $*"; else "$@"; fi; }

# ---------- 0. preflight ----------
step "preflight"
[ -d node_modules ] || { step "npm install"; npm install --no-audit --no-fund --legacy-peer-deps >/dev/null; }
NODE_V="$(node -v)"; echo "node $NODE_V, wrangler $(npx wrangler --version 2>/dev/null | tail -1)"
if ! npx wrangler whoami >/dev/null 2>&1; then
  fail "not logged in to Cloudflare. Run:  npx wrangler login   (opens a browser), then run this again."
fi
[ -f .dev.vars ] || fail ".dev.vars missing - copy .dev.vars.example and fill ADMIN_KEY (and CF_ACCOUNT_ID / CF_API_TOKEN)"
devvar() { grep -E "^$1=" .dev.vars | head -1 | cut -d= -f2- | tr -d '\r' ; }
[ -n "$(devvar ADMIN_KEY)" ] || fail "ADMIN_KEY is empty in .dev.vars"

PLACEHOLDER='00000000-0000-0000-0000-000000000000'
if grep -q "database_id = \"$PLACEHOLDER\"" wrangler.toml && [ "$FIRST" = 0 ]; then
  fail "wrangler.toml still has the placeholder database_id - run with --first-time"
fi

# ---------- 1. first time ----------
if [ "$FIRST" = 1 ]; then
  step "first-time setup"
  if grep -q "database_id = \"$PLACEHOLDER\"" wrangler.toml; then
    if [ "$DRY" = 1 ]; then
      echo "  (dry-run) npx wrangler d1 create toosoon → write database_id into wrangler.toml"
    else
      OUT="$(npx wrangler d1 create toosoon 2>&1 || true)"
      ID="$(printf '%s' "$OUT" | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1)"
      if [ -z "$ID" ]; then
        # database may already exist: look it up
        ID="$(npx wrangler d1 list --json 2>/dev/null | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const l=JSON.parse(s);const d=l.find(x=>x.name==="toosoon");if(d)console.log(d.uuid||d.database_id||"")}catch{}})')"
      fi
      [ -n "$ID" ] || fail "could not create or find the D1 database 'toosoon'. Output was: $OUT"
      sed -i "s/database_id = \"$PLACEHOLDER\"/database_id = \"$ID\"/" wrangler.toml
      echo "  database_id written to wrangler.toml"
    fi
  else
    echo "  database_id already set, skipping d1 create"
  fi
  step "secrets (values read from .dev.vars, never printed)"
  for S in ADMIN_KEY CF_ACCOUNT_ID CF_API_TOKEN; do
    V="$(devvar "$S")"
    if [ -z "$V" ]; then warn "$S is empty in .dev.vars - skipped (admin analytics will show 'not configured')"; continue; fi
    if [ "$DRY" = 1 ]; then echo "  (dry-run) wrangler secret put $S"; else printf '%s' "$V" | npx wrangler secret put "$S" >/dev/null && echo "  $S set"; fi
  done
fi

# ---------- 2. every time ----------
step "backup (remote D1 → backup/backups/)"
if [ "$FIRST" = 1 ]; then
  warn "first deploy: nothing to back up yet, skipping"
elif [ "$DRY" = 1 ]; then
  echo "  (dry-run) bash $BACKUP"
else
  bash "$BACKUP" || fail "backup failed - not deploying. (If the DB does not exist yet, use --first-time.)"
fi

step "typecheck"
npm run -s typecheck || fail "typecheck failed"

# the same smoke test as after the deploy, first against the local API (wrangler dev on :8787) when it is running, so a
# broken change stops here instead of reaching production and needing a rollback
step "local smoke"
if curl -s -m 3 -o /dev/null http://127.0.0.1:8787/v1/version; then
  npm run -s migrate:local >/dev/null || fail "local migrations failed"
  node test/smoke.mjs http://127.0.0.1:8787 || fail "local smoke test failed - not deploying"
else
  warn "no local API on :8787 (npm run dev) - skipping the local smoke test"
fi

step "version"
CUR="$(grep -E '^VERSION = ' wrangler.toml | sed -E 's/.*"([^"]+)".*/\1/')"
IFS=. read -r MA MI PA <<<"$CUR"; NEW="$MA.$MI.$((PA+1))"
if [ "$DRY" = 1 ]; then echo "  (dry-run) $CUR → $NEW"; else sed -i "s/^VERSION = \"$CUR\"/VERSION = \"$NEW\"/" wrangler.toml; echo "  $CUR → $NEW"; fi

step "migrations (remote)"
run npm run -s migrate:remote

step "deploy"
run npm run -s deploy

# ---------- 3. verify ----------
step "verify"
if [ "$DRY" = 1 ]; then
  echo "  (dry-run) curl <url>/v1/version ; node test/smoke.mjs <url>"
  echo; echo "[deploy] dry run complete - nothing changed."
  exit 0
fi
URL="$(node -e "try{console.log(JSON.parse(require('fs').readFileSync('../../studio.json','utf8')).apiBase||'')}catch{}" 2>/dev/null || true)"   # studio.json apiBase first
[ -n "$URL" ] || URL="$(npx wrangler deployments list 2>/dev/null | grep -oE 'https://[a-z0-9.-]+\.workers\.dev' | head -1 || true)"
if [ -z "$URL" ]; then
  SUB="$(npx wrangler whoami 2>/dev/null | grep -oE '[a-z0-9-]+\.workers\.dev' | head -1 || true)"
  [ -n "$SUB" ] && URL="https://toosoon-api.$SUB"
fi
[ -n "$URL" ] || { warn "could not detect the deployed URL - run: node test/smoke.mjs https://toosoon-api.<account>.workers.dev"; exit 0; }
echo "  url: $URL"
# a new deployment takes a few seconds to reach every edge: the first answers can still be the old version
# (twice on 2026-11-24 the check ran too early and failed a good deploy), so ask again for up to 30 s
for i in 1 2 3 4 5 6; do
  GOT="$(curl -s "$URL/v1/version" || true)"
  printf '%s' "$GOT" | grep -q "\"$NEW\"" && break
  sleep 5
done
echo "  /v1/version → $GOT"
printf '%s' "$GOT" | grep -q "\"$NEW\"" || fail "deployed version is not $NEW after 30 s. Rollback: npx wrangler rollback"
ADMIN_KEY="$(devvar ADMIN_KEY)" node test/smoke.mjs "$URL" || fail "smoke test failed against $URL. Rollback: npx wrangler rollback"
# security (2026-12-06 audit): the admin page must not load in a frame and carries its own CSP (routes/admin.ts)
AH="$(curl -sI "$URL/admin" | tr -d '\r' || true)"
for H in "content-security-policy:.*frame-ancestors 'none'" "x-frame-options: DENY"; do
  printf '%s' "$AH" | grep -qi "^$H" && echo "  admin header ok: ${H%%:*}" || warn "admin page header missing: ${H%%:*} (src/routes/admin.ts)"
done
echo; echo "[deploy] done: $CUR → $NEW at $URL"
