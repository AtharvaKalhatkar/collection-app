#!/usr/bin/env bash
set -e

echo "=========================================="
echo "🚀 Building Flutter Web for Cloudflare..."
echo "=========================================="
flutter build web --release --base-href / --no-web-resources-cdn

DEPLOY_TS=$(date +%s)
python3 - "$DEPLOY_TS" << 'PYEOF'
import json, pathlib, re, sys

ts = sys.argv[1]

ver = pathlib.Path('build/web/version.json')
d = json.loads(ver.read_text())
d['deploy_id'] = ts
ver.write_text(json.dumps(d))

sw = pathlib.Path('build/web/sw.js')
s = sw.read_text()
s = re.sub(r"const CACHE_NAME = '[^']+';", f"const CACHE_NAME = 'daily-collection-pwa-{ts}';", s)
sw.write_text(s)

manifest = pathlib.Path('build/web/manifest.json')
m = json.loads(manifest.read_text())
m['id'] = '/'
m['start_url'] = '/'
m['scope'] = '/'
manifest.write_text(json.dumps(m, indent=4))
PYEOF

cp -f web/_headers build/web/_headers
rm -f build/web/flutter_service_worker.js
find build/web -name "*.symbols" -delete

echo ""
echo "=========================================="
echo "☁️ Deploying build/web to Cloudflare..."
echo "=========================================="

NODE_OPTIONS="--dns-result-order=ipv4first" WRANGLER_HIDE_BANNER=true wrangler deploy

echo ""
echo "=========================================="
echo "✅ CLOUDFLARE DEPLOYMENT FINISHED!"
echo "🌐 Your fast app URL:"
echo "👉 https://purva-enterprises.kalhatkaratharva01.workers.dev/"
echo "=========================================="
