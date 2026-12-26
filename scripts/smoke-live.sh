#!/usr/bin/env bash
set -euo pipefail

# Live smoke after WebSupport deploy.
# Parent OpenResty WAF 466s short User-Agents and 429s a burst of GETs
# from GitHub Actions (and this VM after a burst). Retry 429/408/5xx with
# curl's backoff; space distinct paths so the second request is not already
# in the same rate-limit window.

ORIGIN="${SMOKE_ORIGIN:-https://arenibus.polascin.net}"
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DEMO_VERSION=$(sed -nE 's/^export const DEMO_VERSION = "(v[0-9]+\.[0-9]+\.[0-9]+)";$/\1/p' "$ROOT/lib/site.ts")
UA="${SMOKE_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
INITIAL_SLEEP="${SMOKE_INITIAL_SLEEP:-15}"
PATH_SLEEP="${SMOKE_PATH_SLEEP:-8}"
RETRY="${SMOKE_RETRY:-8}"
RETRY_DELAY="${SMOKE_RETRY_DELAY:-10}"
RETRY_MAX_TIME="${SMOKE_RETRY_MAX_TIME:-180}"
CHECK_EXPORT="${SMOKE_CHECK_EXPORT:-1}"
ROUTES=(/ /privacy/ /terms/ /security/)
CURL_ARGS=(-sS --fail -A "$UA" --max-time 30 --retry "$RETRY" --retry-delay "$RETRY_DELAY" --retry-max-time "$RETRY_MAX_TIME")

if [[ ! "$DEMO_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Smoke test failed: unable to read the expected demo version"
  exit 1
fi
if [[ "$CHECK_EXPORT" == 1 && ! -f "$ROOT/out/index.html" ]]; then
  echo "Smoke test failed: build the static export before checking deployment"
  exit 1
fi

homepage_csp_allows_inline_scripts() {
  awk '
    /^HTTP\// { count = allowed = 0 }
    tolower($0) ~ /^content-security-policy:/ {
      sub(/^[^:]*:[[:space:]]*/, "")
      policies_count = split($0, policies, ",")
      for (p = 1; p <= policies_count; p++) {
        count++
        size = split(policies[p], directives, ";")
        script = ""
        element = ""
        for (i = 1; i <= size; i++) {
          if (!script && directives[i] ~ /^[[:space:]]*script-src([[:space:]]|$)/) script = directives[i]
          if (!element && directives[i] ~ /^[[:space:]]*script-src-elem([[:space:]]|$)/) element = directives[i]
        }
        source = element ? element : script
        if (source ~ /[[:space:]]\047unsafe-inline\047([[:space:]]|$)/ &&
            source !~ /[[:space:]]\047(nonce-|sha256-|sha384-|sha512-)/) allowed++
      }
    }
    END { exit !(count && count == allowed) }
  ' "$1"
}

scratch=$(mktemp -d "$ROOT/.audit-smoke.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

sleep "$INITIAL_SLEEP"

fail=0
for path in "${ROUTES[@]}" /__next._tree.txt /privacy/index.txt /robots.txt /sitemap.xml; do
  if ! STATUS=$(curl "${CURL_ARGS[@]}" --dump-header "$scratch/headers" \
    --output "$scratch/body" --write-out "%{http_code}" "${ORIGIN}${path}"); then
    echo "Smoke test failed: ${path} returned HTTP ${STATUS:-000} or the request was interrupted"
    fail=1
    sleep "$PATH_SLEEP"
    continue
  fi
  echo "${ORIGIN}${path} HTTP ${STATUS}"
  if [ "$STATUS" != "200" ]; then
    echo "Smoke test failed: ${path} did not return HTTP 200"
    fail=1
  else
    if [[ "$CHECK_EXPORT" == 1 ]]; then
      EXPORT_FILE="$ROOT/out$path"
      if [[ "$path" == */ ]]; then
        EXPORT_FILE+="index.html"
      fi
      if ! cmp -s "$EXPORT_FILE" "$scratch/body"; then
        echo "Smoke test failed: ${path} differs from the static export"
        fail=1
      fi
    fi
    BODY=$(<"$scratch/body")
    case "$path" in
      /)
        if ! homepage_csp_allows_inline_scripts "$scratch/headers"; then
          echo "Smoke test failed: CSP must include script-src 'unsafe-inline' for Next.js hydration"
          fail=1
        fi
        BODY=${BODY//<!-- -->/}
        if [[ "$BODY" != *"Verzia ${DEMO_VERSION} (MVP)"* || "$BODY" != *"\"softwareVersion\":\"${DEMO_VERSION#v}\""* || "$BODY" != *'href="https://demo.arenibus.com/"'* ]]; then
          echo "Smoke test failed: homepage demo version, structured data or demo link is missing"
          fail=1
        fi
        ;;
      /robots.txt)
        if ! grep -Fxq 'Sitemap: https://arenibus.polascin.net/sitemap.xml' <<< "${BODY//$'\r'/}"; then
          echo "Smoke test failed: robots.txt does not reference the canonical sitemap"
          fail=1
        fi
        ;;
      /sitemap.xml)
        for route in "${ROUTES[@]}"; do
          if [[ "$BODY" != *"<loc>https://arenibus.polascin.net${route}</loc>"* ]]; then
            echo "Smoke test failed: sitemap does not list ${route}"
            fail=1
          fi
        done
        ;;
    esac
  fi
  if [[ "$path" != /sitemap.xml ]]; then
    sleep "$PATH_SLEEP"
  fi
done

if [ "$fail" != "0" ]; then
  exit 1
fi

echo "Live routes, demo version, sitemap and homepage CSP passed"
