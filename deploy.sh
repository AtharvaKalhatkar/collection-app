#!/usr/bin/env bash
set -e

echo "=========================================="
echo "🚀 Building Flutter Web for GitHub Pages..."
echo "=========================================="
flutter build web --release --base-href /collection-app/ --no-web-resources-cdn

DEPLOY_TS=$(date +%s)
python3 -c "import json, pathlib; p = pathlib.Path('build/web/version.json'); d = json.loads(p.read_text()); d['deploy_id'] = '${DEPLOY_TS}'; p.write_text(json.dumps(d))"
python3 -c "import pathlib, re; p = pathlib.Path('build/web/sw.js'); s = p.read_text(); s = re.sub(r\"const CACHE_NAME = '[^']+';\", f\"const CACHE_NAME = 'daily-collection-pwa-${DEPLOY_TS}';\", s); p.write_text(s)"
rm -f build/web/flutter_service_worker.js

echo ""
echo "=========================================="
echo "📦 Deploying build/web to gh-pages branch..."
echo "=========================================="

REPO_REMOTE=$(git config --get remote.origin.url)
DEPLOY_DIR=$(mktemp -d)

# Partial shallow clone avoids re-downloading 50+ MB of unchanged gh-pages blobs
git clone --filter=blob:none --no-checkout --depth 1 --branch gh-pages "$REPO_REMOTE" "$DEPLOY_DIR"
git -C "$DEPLOY_DIR" checkout HEAD -- outlets_and_routes.xlsx 2>/dev/null || true

# Copy newly built assets into the deployment directory (keep outlets_and_routes.xlsx)
rsync -av --exclude='.git' --exclude='outlets_and_routes.xlsx' build/web/ "$DEPLOY_DIR/"

cd "$DEPLOY_DIR"
git config user.name "Atharva Kalhatkar"
git config user.email "atharva@collectionapp.local"

# Clean up heavy symbols files if any
find . -name "*.symbols" -delete

# Stage 1: Push asset snapshot to get immutable commit SHA for jsDelivr Cloudflare CDN
git add -A
if ! git diff --cached --quiet; then
  git commit -m "Deploy Flutter Web assets $(date +'%Y-%m-%d %H:%M:%S')"
  git push origin gh-pages
fi
ASSET_SHA=$(git rev-parse HEAD)
CDN_BASE="https://cdn.jsdelivr.net/gh/AtharvaKalhatkar/collection-app@${ASSET_SHA}"

echo ""
echo "⚡ Wiring Cloudflare/jsDelivr fast bootstrap (@${ASSET_SHA})..."
python3 - "$ASSET_SHA" "$CDN_BASE" << 'PYEOF'
import pathlib, re, sys

sha, cdn_base = sys.argv[1], sys.argv[2]

sw_path = pathlib.Path('sw.js')
sw = sw_path.read_text()
sw = re.sub(r"const CDN_BASE = '[^']*';", f"const CDN_BASE = '{cdn_base}';", sw)
sw_path.write_text(sw)

bs_path = pathlib.Path('flutter_bootstrap.js')
bs = bs_path.read_text()
if '_flutter.loader.load();' in bs:
    smart_loader = f"""(async function() {{
  var cdn = '{cdn_base}';
  var useCdn = false;
  try {{
    var ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var timer = ctrl ? setTimeout(function() {{ ctrl.abort(); }}, 3500) : null;
    var probe = await fetch(cdn + '/version.json', {{
      mode: 'cors',
      cache: 'force-cache',
      signal: ctrl ? ctrl.signal : undefined
    }});
    if (timer) clearTimeout(timer);
    useCdn = !!(probe && probe.ok);
  }} catch (_) {{}}
  var cfg = useCdn ? {{ canvasKitBaseUrl: cdn + '/canvaskit/', entrypointBaseUrl: cdn + '/' }} : {{}};
  await _flutter.loader.load({{ config: cfg }});
}})();"""
    bs = bs.replace('_flutter.loader.load();', smart_loader)
    bs_path.write_text(bs)
PYEOF

# Warm jsDelivr edge cache BEFORE publishing updated flutter_bootstrap.js + sw.js
for attempt in 1 2 3 4 5; do
  STATUS=$(curl -s -o /dev/null -w "%{http_code}" "${CDN_BASE}/version.json" || echo "000")
  if [ "$STATUS" = "200" ]; then
    break
  fi
  sleep 2
done
curl -s --compressed --max-time 20 -o /dev/null "${CDN_BASE}/main.dart.js" || true
curl -s --compressed --max-time 20 -o /dev/null "${CDN_BASE}/canvaskit/chromium/canvaskit.wasm" || true
curl -s --compressed --max-time 10 -o /dev/null "${CDN_BASE}/canvaskit/chromium/canvaskit.js" || true

git add -A
if ! git diff --cached --quiet; then
  git commit -m "Deploy Flutter Web CDN bootstrap $(date +'%Y-%m-%d %H:%M:%S')"
  git push origin gh-pages
  echo "✅ Changes pushed successfully."
else
  echo "ℹ️ No changes detected to commit."
fi

rm -rf "$DEPLOY_DIR"

echo ""
echo "=========================================="
echo "✅ DEPLOYMENT FINISHED!"
echo "🌐 Your app is live at:"
echo "👉 https://atharvakalhatkar.github.io/collection-app/"
echo "=========================================="
