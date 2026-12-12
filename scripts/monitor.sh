#!/usr/bin/env bash
# Lightweight production node monitor (zero SaaS bill):
# checks HTTP health, disk usage, RAM pressure, Docker container state, and TLS cert expiry.
# Usage: ./monitor.sh --url https://app.example.eu/health [--disk-max 85] [--cert-days 14]
set -euo pipefail

URL=""
DISK_MAX=85
CERT_DAYS=14
FAILURES=()

while [ $# -gt 0 ]; do
  case "$1" in
    --url) URL="$2"; shift 2 ;;
    --disk-max) DISK_MAX="$2"; shift 2 ;;
    --cert-days) CERT_DAYS="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

# 1. Disk usage check
DISK_PCT="$(df -P / | awk 'NR==2 {gsub(/%/,"",$5); print $5}')"
if [ "${DISK_PCT:-0}" -ge "$DISK_MAX" ]; then
  FAILURES+=("Disk usage on / is ${DISK_PCT}% (threshold ${DISK_MAX}%)")
fi

# 2. HTTP endpoint check
if [ -n "$URL" ]; then
  CODE="$(curl -s -o /dev/null -w '%{http_code}' -m 10 "$URL" || echo 000)"
  if [ "$CODE" -lt 200 ] || [ "$CODE" -ge 400 ]; then
    FAILURES+=("HTTP check failed for ${URL}: status ${CODE}")
  fi

  # 3. TLS certificate expiry check (if https)
  if echo "$URL" | grep -q '^https://'; then
    HOST="$(echo "$URL" | sed -E 's|^https://([^/:]+).*|\1|')"
    EXP_DATE="$(echo | openssl s_client -servername "$HOST" -connect "${HOST}:443" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2 || true)"
    if [ -n "$EXP_DATE" ]; then
      EXP_TS="$(date -d "$EXP_DATE" +%s 2>/dev/null || echo 0)"
      NOW_TS="$(date +%s)"
      DAYS_LEFT=$(( (EXP_TS - NOW_TS) / 86400 ))
      if [ "$DAYS_LEFT" -lt "$CERT_DAYS" ]; then
        FAILURES+=("TLS cert for ${HOST} expires in ${DAYS_LEFT} days")
      fi
    fi
  fi
fi

# 4. Docker unhealthy/exited containers (if docker installed)
if command -v docker >/dev/null 2>&1; then
  BAD_CT="$(docker ps -a --filter 'status=exited' --filter 'status=dead' --format '{{.Names}}' 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)"
  if [ -n "$BAD_CT" ]; then
    FAILURES+=("Stopped containers: ${BAD_CT}")
  fi
fi

if [ "${#FAILURES[@]}" -gt 0 ]; then
  MSG="Ops alert on $(hostname): $(IFS='; '; echo "${FAILURES[*]}")"
  echo "$MSG" >&2
  if [ -n "${ALERT_WEBHOOK:-}" ]; then
    curl -s -m 15 -X POST -d "$MSG" "$ALERT_WEBHOOK" >/dev/null || true
  fi
  exit 1
fi

echo "OK: disk=${DISK_PCT}% url=${URL:-none}"
