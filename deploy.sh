#!/bin/bash
set -euo pipefail

# Deployment script for Arenibus marketing website to websupport
# Target: https://arenibus.polascin.net/
# Deployment directory: /data/8/6/868f981d-e598-4e71-b7f5-246f2e180cef/polascin.net/arenibus

DEPLOY_DIR="/data/8/6/868f981d-e598-4e71-b7f5-246f2e180cef/polascin.net/arenibus"
SSH_HOST="shell.r1.websupport.sk"
SSH_USER="uid58858"
SSH_PORT="26650"
ROOT=$(cd "$(dirname "$0")" && pwd)

echo "Building Next.js project..."
if ! npm run build; then
    echo "Build failed. Aborting deployment."
    exit 1
fi

if [ ! -f out/index.html ]; then
    echo "Build output is missing out/index.html. Aborting deployment."
    exit 1
fi

echo "Build successful. Starting deployment to websupport..."
bash "$ROOT/scripts/websupport-push.sh" "$SSH_USER@$SSH_HOST" "$SSH_PORT" "$DEPLOY_DIR"

echo "Verifying live site..."
SMOKE_INITIAL_SLEEP="${SMOKE_INITIAL_SLEEP:-5}" bash "$ROOT/scripts/smoke-live.sh"

echo "Deployment to https://arenibus.polascin.net/ completed!"
