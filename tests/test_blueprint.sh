#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "1. Checking bash syntax for all scripts..."
for s in "$ROOT"/scripts/*.sh; do
  bash -n "$s"
  echo "  syntax OK: $(basename "$s")"
done

echo "2. Running harden.sh --dry-run..."
out="$(bash "$ROOT/scripts/harden.sh" --dry-run --ssh-port 2222 --deploy-user opsuser)"
echo "$out" | grep -q "Port 2222"
echo "$out" | grep -q "opsuser"
echo "  harden.sh dry-run OK"

echo "3. Running monitor.sh disk check..."
bash "$ROOT/scripts/monitor.sh" --disk-max 100 | grep -q "^OK:"
echo "  monitor.sh OK"

echo "4. Checking compose.yml and Caddyfile..."
grep -q "postgres:16-alpine" "$ROOT/compose.yml"
grep -q "Strict-Transport-Security" "$ROOT/Caddyfile"
grep -q "EUR 199" "$ROOT/site/index.html"
echo "  config & site assertions OK"

echo "ALL BLUEPRINT TESTS PASSED"
