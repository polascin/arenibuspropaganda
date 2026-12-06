#!/usr/bin/env bash
set -euo pipefail

# Live smoke after WebSupport deploy.
# Parent OpenResty WAF 466s short User-Agents and 429s a burst of GETs
# from GitHub Actions (and this VM after a burst). Retry 429/408/5xx with
# curl's backoff; space distinct paths so the second request is not already
# in the same rate-limit window.

ORIGIN="${SMOKE_ORIGIN:-https://arenibus.polascin.net}"
UA="${SMOKE_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
INITIAL_SLEEP="${SMOKE_INITIAL_SLEEP:-15}"
PATH_SLEEP="${SMOKE_PATH_SLEEP:-8}"
RETRY="${SMOKE_RETRY:-8}"
RETRY_DELAY="${SMOKE_RETRY_DELAY:-10}"
RETRY_MAX_TIME="${SMOKE_RETRY_MAX_TIME:-180}"

sleep "$INITIAL_SLEEP"

fail=0
for path in / /privacy/ /terms/ /security/ /robots.txt /sitemap.xml; do
  STATUS=$(curl -sS -o /tmp/arenibus-smoke-body -w "%{http_code}" \
    -A "$UA" --max-time 30 \
    --retry "$RETRY" --retry-delay "$RETRY_DELAY" --retry-max-time "$RETRY_MAX_TIME" \
    "${ORIGIN}${path}" || true)
  echo "${ORIGIN}${path} HTTP ${STATUS}"
  if [ "$STATUS" != "200" ]; then
    echo "Smoke test failed: ${path} did not return HTTP 200"
    fail=1
  fi
  sleep "$PATH_SLEEP"
done

CSP=$(curl -sSI -A "$UA" --max-time 30 \
  --retry "$RETRY" --retry-delay "$RETRY_DELAY" --retry-max-time "$RETRY_MAX_TIME" \
  "${ORIGIN}/" | tr -d '\r' | awk -F': ' 'tolower($1)=="content-security-policy"{print $2}')
echo "CSP: $CSP"
case "$CSP" in
  *"script-src"*"'unsafe-inline'"*)
    echo "CSP allows Next.js inline hydration scripts"
    ;;
  *)
    echo "Smoke test failed: CSP must include script-src 'unsafe-inline' for Next.js hydration"
    fail=1
    ;;
esac

if [ "$fail" != "0" ]; then
  exit 1
fi

echo "Live routes responded with HTTP 200"
