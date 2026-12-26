#!/bin/bash
# Push out/ to WebSupport in one SSH session (tar on stdin).
# Usage: scripts/websupport-push.sh HOST PORT DIR (empty PORT uses SSH config)
set -euo pipefail

HOST=${1:?host}
PORT=${2?port}
DIR=${3:?dir}

ROOT=$(cd "$(dirname "$0")/.." && pwd)
if [ ! -f "$ROOT/out/.htaccess" ] || [ ! -f "$ROOT/out/index.html" ]; then
  echo "Build output is missing out/index.html or out/.htaccess. Aborting."
  exit 1
fi

archive=$(mktemp "$ROOT/.deploy-archive.XXXXXX")
trap 'rm -f -- "$archive"' EXIT
trap 'exit 1' HUP INT TERM
if ! tar -C "$ROOT/out" -czf "$archive" .; then
  echo "Unable to create deployment archive. No files have been sent." >&2
  exit 1
fi

REMOTE_SCRIPT=$(cat "$ROOT/scripts/websupport-remote-deploy.sh")
REMOTE_COMMAND="export DIR=$(printf %q "$DIR"); bash -c $(printf %q "$REMOTE_SCRIPT")"
SSH_OPTS=(-o ConnectTimeout=30 -o ServerAliveInterval=5 -o BatchMode=yes)
if [[ -n "$PORT" ]]; then
  SSH_OPTS+=(-p "$PORT")
fi

delay=15
for attempt in 1 2 3 4 5; do
  echo "Deploying archive (attempt ${attempt}/5)..."
  sleep "$delay"
  # The complete command is quoted on the client for the remote shell.
  # shellcheck disable=SC2029
  if ssh "${SSH_OPTS[@]}" "$HOST" "$REMOTE_COMMAND" < "$archive"; then
    echo "Deploy succeeded on attempt ${attempt}."
    exit 0
  else
    ssh_status=$?
  fi
  echo "Deploy attempt ${attempt} failed (SSH: ${ssh_status})." >&2
  if (( ssh_status != 255 )); then
    echo "Deployment did not complete successfully. Check the deployment log and live site." >&2
    exit 1
  fi
  delay=$((delay * 2))
done

echo "Deploy failed after 5 attempts. Check the remote deployment logs and live site." >&2
exit 1
