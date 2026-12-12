#!/usr/bin/env bash
# Encrypted daily PostgreSQL backup to EU off-site storage (Hetzner Storage Box / S3)
# with dead-man's-switch alert on failure.
# Required env: PG_CONTAINER, PG_USER, PG_DB, BACKUP_DIR, RETENTION_DAYS (default 14)
# Optional env: AGE_RECIPIENT (public key for encryption), RCLONE_REMOTE (e.g. hetzner:backups/app), ALERT_WEBHOOK
set -euo pipefail

PG_CONTAINER="${PG_CONTAINER:-postgres}"
PG_USER="${PG_USER:-app}"
PG_DB="${PG_DB:-app}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/postgres}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_SQL="${BACKUP_DIR}/${PG_DB}-${STAMP}.sql.gz"

alert() {
  local msg="$1"
  echo "ALERT: $msg" >&2
  if [ -n "${ALERT_WEBHOOK:-}" ]; then
    curl -s -m 15 -X POST -d "$msg" "$ALERT_WEBHOOK" >/dev/null || true
  fi
}

trap 'alert "Postgres backup FAILED for ${PG_DB} on $(hostname) at ${STAMP}"' ERR

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

echo "==> Dumping ${PG_DB} from container ${PG_CONTAINER}"
docker exec "$PG_CONTAINER" pg_dump -U "$PG_USER" -d "$PG_DB" --no-owner --no-acl | gzip -9 > "$OUT_SQL"

if [ ! -s "$OUT_SQL" ]; then
  echo "Empty backup file produced: $OUT_SQL" >&2
  exit 1
fi

FINAL_FILE="$OUT_SQL"
if [ -n "${AGE_RECIPIENT:-}" ]; then
  echo "==> Encrypting with age"
  age -r "$AGE_RECIPIENT" -o "${OUT_SQL}.age" "$OUT_SQL"
  rm -f "$OUT_SQL"
  FINAL_FILE="${OUT_SQL}.age"
fi

if [ -n "${RCLONE_REMOTE:-}" ]; then
  echo "==> Syncing to off-site EU remote ${RCLONE_REMOTE}"
  rclone copy "$FINAL_FILE" "$RCLONE_REMOTE" --transfers 1 --retries 3
fi

echo "==> Pruning local backups older than ${RETENTION_DAYS} days"
find "$BACKUP_DIR" -type f -name "${PG_DB}-*" -mtime +"$RETENTION_DAYS" -delete

echo "==> Backup complete: $FINAL_FILE ($(du -h "$FINAL_FILE" | cut -f1))"
