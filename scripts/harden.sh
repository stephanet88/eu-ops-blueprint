#!/usr/bin/env bash
# Hardens a fresh Debian 12/13 VPS (Hetzner EU) for single-node or multi-app Docker production.
# Usage: sudo ./harden.sh [--dry-run] [--ssh-port 22] [--deploy-user deploy]
set -euo pipefail

DRY_RUN=0
SSH_PORT=22
DEPLOY_USER="deploy"

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --ssh-port) SSH_PORT="$2"; shift 2 ;;
    --deploy-user) DEPLOY_USER="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
}

if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  echo "Run as root (or pass --dry-run to inspect commands)." >&2
  exit 1
fi

echo "==> 1. System packages: ufw, fail2ban, unattended-upgrades, curl, ca-certificates"
run apt-get update -qq
run env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ufw fail2ban unattended-upgrades apt-listchanges curl ca-certificates gnupg

echo "==> 2. Create non-root deploy user ($DEPLOY_USER)"
if ! id "$DEPLOY_USER" >/dev/null 2>&1; then
  run adduser --disabled-password --gecos "" "$DEPLOY_USER"
  run usermod -aG sudo "$DEPLOY_USER"
  if [ -f /root/.ssh/authorized_keys ]; then
    run install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "/home/$DEPLOY_USER/.ssh"
    run install -m 600 -o "$DEPLOY_USER" -g "$DEPLOY_USER" /root/.ssh/authorized_keys "/home/$DEPLOY_USER/.ssh/authorized_keys"
  fi
fi

echo "==> 3. SSH hardening (key-only, no root password login)"
SSHD_DROPIN="/etc/ssh/sshd_config.d/99-hardening.conf"
if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] write $SSHD_DROPIN (Port $SSH_PORT, PasswordAuthentication no, PermitRootLogin prohibit-password)"
else
  cat > "$SSHD_DROPIN" <<EOF
Port $SSH_PORT
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
X11Forwarding no
MaxAuthTries 4
EOF
  sshd -t
  systemctl reload ssh || systemctl reload sshd
fi

echo "==> 4. Firewall (UFW: allow SSH, HTTP, HTTPS only)"
run ufw default deny incoming
run ufw default allow outgoing
run ufw allow "${SSH_PORT}/tcp"
run ufw allow 80/tcp
run ufw allow 443/tcp
run ufw --force enable

echo "==> 5. Enable Fail2ban and automatic security updates"
run systemctl enable --now fail2ban
if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] enable unattended-upgrades"
else
  dpkg-reconfigure -f noninteractive unattended-upgrades || true
fi

echo "==> Done. Next: install Docker Engine, deploy compose.yml, and configure backup-pg.sh cron."
