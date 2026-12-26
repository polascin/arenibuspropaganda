#!/bin/bash
set -euo pipefail

# Deployment script for Arenibus marketing website to websupport
# Target: https://arenibus.polascin.net/
# Deployment directory: /data/8/6/868f981d-e598-4e71-b7f5-246f2e180cef/polascin.net/arenibus

DEPLOY_DIR="/data/8/6/868f981d-e598-4e71-b7f5-246f2e180cef/polascin.net/arenibus"
ROOT=$(cd "$(dirname "$0")" && pwd)

case "${1-}" in
    ""|--check) ;;
    *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac
cd "$ROOT"

npm run lint
npm run check:contrast
npm run build
npm run check:links
python3 scripts/test-deployment.py

if [[ "${1-}" == --check ]]; then
    exit 0
fi

echo "Build successful. Starting deployment to websupport..."
bash "$ROOT/scripts/websupport-push.sh" websupport "" "$DEPLOY_DIR"

echo "Verifying live site..."
SMOKE_INITIAL_SLEEP="${SMOKE_INITIAL_SLEEP:-5}" bash "$ROOT/scripts/smoke-live.sh"

echo "Deployment to https://arenibus.polascin.net/ completed!"
