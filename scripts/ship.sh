#!/usr/bin/env bash
# Deploy agenticengineering.guide — run ONLY when Alexey says "deploy" (AK 2026-12-12/13: production waits for his word).
# Prebuilt since 2026-12-13: Git-triggered Vercel deploys are off (web/vercel.json git.deploymentEnabled=false + project
# setting), so a push to main deploys nothing. The repo root is linked to the Vercel project (rootDirectory = web), so
# `vercel build` runs here and writes ./.vercel/output. Steps: push main (the .githooks/pre-push gate runs) →
# `vercel pull` → `vercel build --prod` locally (node web/build.mjs: contrast gate, home parts, link check) →
# `vercel deploy --prebuilt --prod` → wait until agenticengineering.guide serves that deployment → browser smoke
# (~/src/aidy/cron/bin/site-smoke.mjs) + the /tier-7 → /tier-5 301 → queue the home page for Google indexing if
# guide.md or web/ changed. Never creates a Vercel preview: review locally
# (cd web && node build.mjs && npx serve dist -l tcp://0.0.0.0:3000 → http://192.168.178.56:3000/).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
SITE=https://agenticengineering.guide
PROJECT=professional-agentic-product-engineering
[ "$(git branch --show-current)" = main ] || { echo "✘ not on main"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "✘ uncommitted changes — commit or revert first (the build must equal HEAD)"; exit 1; }
[ -f .vercel/project.json ] || vercel link --yes --project "$PROJECT" >/dev/null
T0=$(date +%s)
git push origin main   # runs the .githooks/pre-push gate; never bypass
SHA=$(git rev-parse HEAD)
[ "$SHA" = "$(git rev-parse origin/main)" ] || { echo "✘ HEAD is not on origin/main"; exit 1; }
BASE=$(vercel api "/v13/deployments/${SITE#https://}" --raw 2>/dev/null \
  | python3 -c "import json,sys; print(json.load(sys.stdin)['meta'].get('githubCommitSha',''))" || true)
git cat-file -e "${BASE:-x}^{commit}" 2>/dev/null || BASE=$(git rev-parse "$SHA~1")

vercel pull --yes --environment=production >/dev/null || { echo "✘ vercel pull failed"; exit 1; }
vercel build --prod --yes >/dev/null || { echo "✘ vercel build failed — nothing deployed"; exit 1; }
B=$(date +%s)
OUT=$(vercel deploy --prebuilt --prod --yes 2>&1) || { echo "$OUT" | tail -15; echo "✘ deploy failed"; exit 1; }
URL=$(echo "$OUT" | grep -oE "https://$PROJECT-[a-z0-9-]+\.vercel\.app" | head -1 || true)
[ -n "$URL" ] || { echo "$OUT" | tail -15; echo "✘ no deployment URL in the deploy output"; exit 1; }
ID=$(vercel api "/v13/deployments/${URL#https://}" --raw 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin).get('id',''))")
[ -n "$ID" ] || { echo "✘ could not read the deployment id of $URL — check it by hand (vercel inspect $URL)"; exit 1; }
echo "deployed: $URL (push+gate+build $((B - T0))s, upload $(( $(date +%s) - B ))s)"
i=0
until [ "$(vercel api "/v13/deployments/${SITE#https://}" --raw 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin).get('id'))")" = "$ID" ]; do
  i=$((i + 1)); [ $i -gt 40 ] && { echo "✘ $SITE does not serve $ID after 2 min"; exit 1; }; sleep 3
done
echo "live: $SITE serves $ID — push → live $(( $(date +%s) - T0 ))s"
node "$HOME/src/aidy/cron/bin/site-smoke.mjs" "$SITE" "/=PAPE" "/tier-3=Tier 3" "/all-tips=All Tips" \
  || { echo "✘ browser smoke failed on production — check now"; exit 1; }
r=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' "$SITE/tier-7")
[ "$r" = "301 $SITE/tier-5" ] || { echo "✘ /tier-7 → $r (expected 301 to /tier-5)"; exit 1; }
echo "  ✓ /tier-7 → 301 /tier-5"
if git diff --name-only "$BASE" "$SHA" | grep -qE '^(guide\.md|web/)'; then
  python3 "$HOME/src/aidy/cron/bin/gsc-queue.py" add "$SITE/" --first --note pape && echo "queued for indexing: $SITE/"
fi
