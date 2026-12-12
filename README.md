# EU Hetzner SaaS Ops Blueprint

Production baseline for running a Next.js, Node, or Python SaaS application with PostgreSQL on European-owned infrastructure (Hetzner EU, Germany or Finland) using Docker Compose, Caddy automatic TLS, `age`-encrypted off-site backups, and zero-SaaS-bill monitoring.

Built for EU SMB SaaS teams and digital agencies moving off USD 300 to 2,000+/month US PaaS/cloud stacks (Vercel, Render, AWS) or simplifying GDPR and US CLOUD Act compliance.

Full engineering migration guide (real cost math, zero downtime Caddy cutover, restore testing, and when to stay on Vercel): [docs/vercel-to-hetzner-eu-guide.md](docs/vercel-to-hetzner-eu-guide.md).

## Cost comparison (typical 5-person EU SaaS stack)

| Component | US Managed PaaS (Vercel Pro + Managed DB + Logs) | Hetzner EU Self-Hosted Stack |
|---|---|---|
| App compute + bandwidth (20 TB included) | $120 to $600 / mo (usage spikes) | EUR 10.49 / mo (CX33: 4 vCPU, 8 GB RAM) |
| PostgreSQL 16 + automated encrypted backups | $75 to $300 / mo | Included + EUR 3.81 / mo (1 TB Storage Box) |
| Reverse proxy, TLS, security headers | Included | EUR 0 (Caddy 2) |
| Monitoring (HTTP, disk, TLS, containers) | $30 to $100 / mo | EUR 0 (`scripts/monitor.sh` + webhook) |
| **Total infrastructure** | **$225 to $1,000+ / mo** | **~EUR 15 / mo fixed** |

## What is included

* `scripts/harden.sh` — Debian 12/13 hardening: SSH key-only, UFW firewall (80/443/SSH only), Fail2ban, unattended security updates, non-root `deploy` user. Supports `--dry-run`.
* `compose.yml` & `Caddyfile` — Docker Compose with healthchecks, PostgreSQL 16, and Caddy automatic TLS + strict security headers (`HSTS`, `nosniff`, `DENY`).
* `scripts/backup-pg.sh` — Daily `pg_dump`, optional `age` public-key encryption, `rclone` sync to EU off-site storage, retention pruning, and failure webhook alert.
* `scripts/monitor.sh` — Disk, HTTP status, TLS certificate expiry, and exited-container monitor with webhook alert.

## Quick test (safe, local)

```bash
bash tests/test_blueprint.sh
```

## Want this migrated and operated for you?

If you want to cut your cloud bill and move to EU-owned servers without hiring a full-time DevOps engineer:

* **Architecture & Cost Audit (EUR 149, credited to migration):** Written migration plan, EU GDPR/CLOUD Act checklist, and exact Hetzner sizing within 48 hours.
* **Production Migration (from EUR 490):** Full migration off Vercel, Render, or AWS to your own Hetzner EU account with CI/CD, encrypted backups, and handover docs. You own the servers and Git repo.
* **Async EU Ops Retainer (EUR 199/mo per stack):** Security patching, weekly verified backup restore checks, uptime/disk/TLS monitoring, and async next-evening engineering support.

Contact: Stephane T. (Luxembourg, senior Linux/DevOps engineer) at `hello@ackly.app` or [ackly.app/eu-ops](https://ackly.app/eu-ops/).
