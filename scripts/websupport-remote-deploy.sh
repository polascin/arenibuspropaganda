#!/bin/bash
# Runs on WebSupport. Expects DIR and a gzip tar on stdin, or --restore-latest.
set -euo pipefail

case "${1-}" in
  "") RESTORE_LATEST=0 ;;
  --restore-latest) RESTORE_LATEST=1 ;;
  *) echo "Usage: $0 [--restore-latest]" >&2; exit 2 ;;
esac

# Resolve the target before creating anything. Backups must stay outside the web root.
[[ ${DIR:-} == /* && ${HOME:-} == /* ]] || exit 2
cd -P -- "$DIR" || exit 1
DIR=$PWD
home_real=$(cd -P -- "$HOME" && pwd)
if [[ "$DIR" == / || "$home_real/" == "$DIR/"* || "$DIR/" == "$home_real/arenibus-backups/"* ]]; then
  echo "Unsafe deployment destination." >&2
  exit 2
fi

BACKUP_DIR="$HOME/arenibus-backups"
BACKUP_KEEP=5
umask 077
mkdir -p "$BACKUP_DIR"
# Serialize backup, publication and rollback on the hosting account.
exec 9>"$BACKUP_DIR/deploy.lock"
flock -w 120 9
shopt -s dotglob nullglob
PREVIOUS_SWAPS=("$DIR"/.previous.*)
if (( ${#PREVIOUS_SWAPS[@]} )); then
  echo "Previous deployment staging remains. Check the live site before retrying." >&2
  exit 1
fi

if (( RESTORE_LATEST )); then
  BACKUPS=("$BACKUP_DIR"/backup_*.tar.gz)
  if (( ${#BACKUPS[@]} == 0 )); then
    echo "No backup found to restore." >&2
    exit 1
  fi
  latest=${BACKUPS[0]}
  for backup in "${BACKUPS[@]}"; do
    if [[ "$backup" -nt "$latest" ]]; then
      latest=$backup
    fi
  done
  echo "Restoring $latest"
  exec 0<"$latest"
fi

INCOMING=$(mktemp -d "$DIR/.incoming.XXXXXX")
PREVIOUS=
PENDING_BACKUP=
INSTALLED=()
SWAP_COMPLETE=0
cleanup() {
  local status=$? item rollback_failed=0
  trap - EXIT
  if [[ -n "$PENDING_BACKUP" ]]; then
    rm -f -- "$PENDING_BACKUP" || true
  fi
  if [[ -n "$PREVIOUS" && "$SWAP_COMPLETE" == 0 ]]; then
    for item in "${INSTALLED[@]}"; do
      # If the move failed, its source is still staged.
      if [[ ! -e "$INCOMING/${item##*/}" && ! -L "$INCOMING/${item##*/}" ]]; then
        mv -T -- "$item" "$INCOMING/${item##*/}" || rollback_failed=1
      fi
    done
    for item in "$PREVIOUS"/*; do
      if [[ -e "./${item##*/}" || -L "./${item##*/}" ]]; then
        rollback_failed=1
      else
        mv -T -- "$item" "./${item##*/}" || rollback_failed=1
      fi
    done
  fi
  if (( rollback_failed )); then
    echo "Rollback incomplete. Recovery files retained in $PREVIOUS and $INCOMING." >&2
    exit 1
  fi
  rm -rf -- "$INCOMING"
  if [[ -n "$PREVIOUS" ]]; then
    rm -rf -- "$PREVIOUS"
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

echo "Extracting incoming archive to $INCOMING ..."
tar --no-overwrite-dir -xzf - -C "$INCOMING"
if [ ! -f "$INCOMING/index.html" ] || [ ! -f "$INCOMING/.htaccess" ]; then
  echo "Incoming archive is missing index.html or .htaccess. Aborting swap."
  exit 1
fi

unexpected=$(find "$INCOMING" -mindepth 1 ! -type d ! -type f -print -quit)
if [[ -n "$unexpected" ]]; then
  echo "Only regular files and directories are allowed in the export." >&2
  exit 1
fi
find "$INCOMING" -mindepth 1 -type d -exec chmod 755 {} +
find "$INCOMING" -type f -exec chmod 644 {} +

for item in "$INCOMING"/*; do
  case "${item##*/}" in
    .incoming.*|.previous.*) echo "Reserved deployment path: ${item##*/}" >&2; exit 1 ;;
  esac
done

LIVE_ITEMS=()
for item in ./*; do
  case "$item" in
    ./.incoming.*|./.previous.*) continue ;;
  esac
  LIVE_ITEMS+=("$item")
done
if (( ${#LIVE_ITEMS[@]} )); then
  PENDING_BACKUP=$(mktemp "$BACKUP_DIR/.pending_backup_$(date +%Y%m%d_%H%M%S)_XXXXXX.tar.gz")
  backup_name=${PENDING_BACKUP##*/}
  BACKUP_FILE="$BACKUP_DIR/${backup_name#.pending_}"
  SOURCE_COUNT=$(find . -mindepth 1 \( -path './.incoming.*' -o -path './.previous.*' \) -prune -o -printf '.' | wc -c)
  echo "Creating backup at $BACKUP_FILE ($SOURCE_COUNT entries to archive)..."
  tar -czf "$PENDING_BACKUP" --exclude='./.incoming.*' --exclude='./.previous.*' -C "$DIR" .
  BACKUP_BYTES=$(wc -c < "$PENDING_BACKUP")
  BACKUP_ENTRIES=$(tar -tzf "$PENDING_BACKUP" | wc -l)
  echo "Backup: $BACKUP_BYTES bytes, $BACKUP_ENTRIES entries"
  if (( BACKUP_ENTRIES != SOURCE_COUNT + 1 )); then
    echo "Backup verification failed: expected $((SOURCE_COUNT + 1)) archive entries including the root. Aborting before swap."
    exit 1
  fi
else
  echo "Directory is empty, no backup needed."
fi

PREVIOUS=$(mktemp -d "$DIR/.previous.XXXXXX")
for item in "${LIVE_ITEMS[@]}"; do
  mv -T -- "$item" "$PREVIOUS/${item##*/}"
done
for item in "$INCOMING"/*; do
  INSTALLED+=("./${item##*/}")
  mv -T -- "$item" "./${item##*/}"
done
if [[ -n "$PENDING_BACKUP" ]]; then
  # Publish the verified archive without overwriting an existing backup.
  ln -T -- "$PENDING_BACKUP" "$BACKUP_FILE"
fi
SWAP_COMPLETE=1
if [[ -n "$PENDING_BACKUP" ]]; then
  if ! find "$BACKUP_DIR" -maxdepth 1 -type f -name 'backup_*.tar.gz' -printf '%T@ %p\0' \
    | sort -zrn | tail -zn +$((BACKUP_KEEP + 1)) | cut -zd ' ' -f 2- \
    | while IFS= read -r -d '' old; do
        echo "Pruning $old"
        rm -f -- "$old" || exit 1
      done; then
    echo "Deployment completed, but backup retention needs attention." >&2
  fi
fi
echo "Deployment completed successfully!"
