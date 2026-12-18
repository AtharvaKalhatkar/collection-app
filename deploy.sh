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

git add -A
if ! git diff --cached --quiet; then
  git commit -m "Deploy Flutter Web to GitHub Pages $(date +'%Y-%m-%d %H:%M:%S')"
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
