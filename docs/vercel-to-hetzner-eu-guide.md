# Moving a Production EU SaaS off Vercel/Render to Hetzner EU: Real Numbers, Encrypted Postgres Backups, and Zero-Downtime Caddy

This is the guide I wish existed the first time I moved a Next.js app and its Postgres database off a US platform and onto a plain Linux box in Germany. It has the configs I actually use, the parts that bit me, and the parts where the managed platform is simply better.

## TL;DR

* If you pay Vercel 20 dollars a month for a Hobby or single seat Pro plan, **stay on Vercel**. Nothing in this guide will save you money or time. Close the tab.
* If your bill is in the 300 to 2,000+ dollars a month range because of bandwidth, seats, and a managed database, or a customer's security questionnaire just asked who can legally compel your hosting provider to hand over data, one Hetzner box in Falkenstein, Nuremberg, or Helsinki runs most SMB SaaS workloads for about EUR 15 a month in list prices.
* What it really costs is ownership. You patch the box, you test the restores, you own the incident at 7 in the morning. If nobody on the team wants that, the migration is a mistake.
* Everything below is in [github.com/stephanet88/eu-ops-blueprint](https://github.com/stephanet88/eu-ops-blueprint): `harden.sh`, `compose.yml`, `Caddyfile`, `backup-pg.sh`, `monitor.sh`.

## Who should stay on Vercel (or Render)

I mean this. Stay if any of these is true:

* **You're one or two developers on Hobby or Pro.** The platform is subsidising your ops. A VPS adds work and saves you nothing worth having.
* **Your users are global and latency matters.** A single box in Germany adds well over 100 ms of round trip time for users on the US West Coast compared with an edge network. You can add a CDN, but now you're rebuilding the thing you left.
* **Preview deployments per pull request are core to how you work.** You can rebuild them on a VPS. For a small team it's rarely worth it.
* **You need a contractual SLA, multi region failover, or automatic scaling for spiky traffic.** One server is one server. It will go down for kernel reboots, and one day for a hardware fault.
* **Nobody wants to own a Linux machine.** This is the most common reason the move fails. It's a people question, not a tooling one.

## Who this is for

* EU SaaS teams and agencies with real revenue whose infrastructure bill grew faster than their traffic: seats you pay for to let people deploy, bandwidth overage, a managed Postgres, a log drain, an uptime service.
* Teams that keep answering the same procurement question: "Is your hosting provider subject to the US CLOUD Act?" With a US parent company, the usual answer is yes, whichever region your data sits in.
* Teams that want production secrets in one file on one machine they control, instead of in a dashboard every team member can open.

## The real numbers

I'm not going to invent a case study. Here is the arithmetic, so you can run it on your own invoice.

**Vercel Pro, as listed on Vercel's pricing page when I wrote this:** 20 dollars per month per deploying seat, each seat bundling 20 dollars of usage credit, 1 TB of Fast Data Transfer included, then 0.15 dollars per GB. Pricing pages change, so check before you quote this to your CFO.

Worked example, hypothetical team of 5 deploying members serving 3 TB a month:

| Line | Calculation | Monthly |
|---|---|---|
| Seats | 5 x 20 dollars | 100 dollars |
| Transfer overage | 2 TB over x 150 dollars per TB | 300 dollars |
| Usage credit | 5 x 20 dollars | minus 100 dollars |
| **Platform subtotal** | before database, logs, monitoring, functions | **300 dollars** |

Add a managed Postgres with point in time recovery, a log service, and an uptime checker, and you're in the range the README table shows: roughly 225 to 1,000+ dollars a month.

**Hetzner EU, list prices excluding VAT used in this repo's README:**

| Line | What you get | Monthly |
|---|---|---|
| CX33 cloud server | 4 vCPU, 8 GB RAM, 80 GB NVMe, 20 TB traffic included in EU locations | EUR 10.49 |
| Storage Box BX11 | 1 TB off site backup target, reachable over SFTP | EUR 3.81 |
| Caddy, Postgres, monitoring scripts | open source | EUR 0 |
| **Total** | | **about EUR 15** |

Hetzner has changed its prices before. Check hetzner.com before you budget.

**The number nobody puts in the table:** hours. My honest estimate for a team that has never done this: two to four days for the first migration, then one to three hours a month for patching, image updates, and a restore test. If your engineers cost what engineers cost, the break even is not at 50 dollars a month of savings. It's somewhere in the hundreds.

## What you give up

Be clear about this before you start:

| You lose | What it means in practice |
|---|---|
| Edge network and global CDN | Static assets come from one city. Fine for an EU audience, worse for everyone else. |
| Preview deployments | Gone unless you build them. |
| Automatic scaling | You scale by resizing the server (a shutdown and restart, a few minutes) or adding another one. |
| Managed point in time recovery | Daily dumps mean you can lose up to 24 hours of writes. See the backup section for how to shrink that. |
| Somebody else's on call | Yours now. |
| Vercel specific services | Blob, KV, Cron, and Analytics need a replacement or a rewrite. `next/image` keeps working, but resizes images on your own CPU. |

And what you gain, besides the bill:

* **No cold starts.** Serverless functions can start cold after idle time. A long running Node process doesn't. The trade is that you pay for idle capacity all month.
* **Flat, boring costs.** A traffic spike, a scraper, or a bad cache header doesn't become a surprise invoice. 20 TB is a lot of HTML.
* **One jurisdiction.** Hetzner Online GmbH is a German company. Running in its German or Finnish data centers removes the US parent company question from your transfer impact assessment. It does **not** make you GDPR compliant by itself. You still need Hetzner's data processing agreement, your records of processing, and an honest list of your other subprocessors. Your email provider, error tracker, payment provider, and CI are probably still American. I'm an engineer, not a lawyer; have yours read this paragraph.

## Architecture

```
Internet → Hetzner Cloud Firewall (80, 443, SSH)
         → UFW on the host
         → Caddy (TLS, HSTS, security headers, health checked load balancing)
         → app_blue / app_green (your Next.js or Node container, port 3000, not published)
         → Postgres 16 (not published, Docker network only)
cron     → backup-pg.sh → age encrypted dump → rclone → Storage Box (EU)
cron     → monitor.sh → webhook
outside  → an external pinger that notices when the whole box is gone
```

## Step 1: Harden the box

Create a Debian 12 or 13 server in a German or Finnish location, with your SSH key added at creation time. Then:

```bash
scp scripts/harden.sh root@YOUR_IP:/root/
ssh root@YOUR_IP 'bash /root/harden.sh --dry-run --ssh-port 22 --deploy-user deploy'
ssh root@YOUR_IP 'bash /root/harden.sh --ssh-port 22 --deploy-user deploy'
```

Read the dry run first. The script installs UFW, Fail2ban, and unattended upgrades, creates a `deploy` user with your root key, switches SSH to key only, and allows only SSH, 80, and 443 in.

**Keep your current SSH session open and test a second one** (`ssh deploy@YOUR_IP`) before you log out. Then, once `deploy` works with sudo, tighten root login from `prohibit-password` to `no` in `/etc/ssh/sshd_config.d/99-hardening.conf` and reload SSH.

### Fail2ban on Debian 12 needs one more file

Debian 12 logs SSH to the systemd journal, not `/var/log/auth.log`, and the stock `sshd` jail can fail to start because the file it watches doesn't exist. Point it at the journal explicitly:

```ini
# /etc/fail2ban/jail.d/sshd.local
[sshd]
enabled  = true
backend  = systemd
port     = 22
maxretry = 5
findtime = 10m
bantime  = 1h
```

```bash
sudo apt-get install -y python3-systemd
sudo systemctl restart fail2ban
sudo fail2ban-client status sshd
```

If `status sshd` prints a jail with a filter and an action list, it works. If you moved SSH to another port, change `port` to match.

### The UFW and Docker trap

This is the one that catches experienced people. **Ports published by Docker bypass UFW.** Docker writes its own iptables rules for published ports, and that traffic is forwarded to the container without passing through UFW's input rules. You can see it on this very stack: UFW only allows `443/tcp`, yet HTTP/3 on `443/udp` works, because Caddy publishes it through Docker.

So:

* Publish nothing but Caddy. In `compose.yml`, Postgres and the app use the internal Docker network only, and that's deliberate.
* If you need to reach Postgres from your laptop, publish it as `127.0.0.1:5432:5432` (loopback only) and connect through an SSH tunnel (`ssh -L 5432:localhost:5432 deploy@YOUR_IP`). Never a bare `5432:5432`.
* Add a **Hetzner Cloud Firewall** in the console with the same three ports. It filters before traffic ever reaches the host, so a mistake in a compose file can't open your database to the internet. It costs nothing.

### Updates: what unattended upgrades does and doesn't do

It installs Debian security updates every day. It does **not** reboot for kernel updates unless you tell it to, and it does **not** touch your container images. Postgres, Caddy, and your base image need a `docker compose pull` and a restart on your schedule.

If you accept a short nightly outage window on a single node, let it reboot:

```
// /etc/apt/apt.conf.d/52unattended-reboot
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
```

Every container in `compose.yml` has `restart: unless-stopped`, so the stack comes back on its own after the reboot.

### Docker

Install Docker Engine from Docker's official apt repository (docs.docker.com/engine/install/debian), not Debian's older `docker.io` package. Then `sudo usermod -aG docker deploy`. Be aware that membership in the `docker` group is effectively root on that machine. Treat the `deploy` key accordingly.

## Step 2: Containerise the app properly

For Next.js, build in standalone mode so the runtime image carries only what it needs:

```js
// next.config.js
module.exports = { output: 'standalone' };
```

```dockerfile
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production PORT=3000 HOSTNAME=0.0.0.0
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static
COPY --from=build /app/public ./public
USER node
EXPOSE 3000
CMD ["node", "server.js"]
```

Three details that cost me time:

1. **`HOSTNAME=0.0.0.0` is not optional.** The standalone server binds to `$HOSTNAME`, and inside Docker that variable is the container ID. Without the override, the server listens only on the container's network address, and the health check against `127.0.0.1` fails forever.
2. **The compose health check uses `wget`.** Alpine images ship it through BusyBox. Debian slim images don't. Switch the check to `node -e` or install `wget` if you change base images.
3. **`NEXT_PUBLIC_*` variables are inlined at build time.** Changing them in `.env.production` does nothing until you rebuild the image.

Add the health route the stack expects:

```ts
// app/api/health/route.ts
export const dynamic = 'force-dynamic';
export function GET() {
  return Response.json({ ok: true });
}
```

Keep it a liveness check. If it queries the database, a slow Postgres makes Caddy pull both app containers out of rotation at once, and you've turned a slow page into a full outage.

## Step 3: Secrets live in one file

```bash
sudo install -d -m 750 -o deploy -g deploy /opt/app
cd /opt/app
install -m 600 /dev/null .env.production
install -m 600 /dev/null .env
```

* `.env.production` holds what the app reads at runtime (`DATABASE_URL`, API keys).
* `.env` holds what Compose interpolates (`PG_PASSWORD`, `APP_IMAGE`, `APP_DOMAIN`).
* Neither is ever copied into an image or committed. Your Dockerfile's `COPY . .` should be paired with a `.dockerignore` that lists both.
* `docker compose config` prints interpolated secrets to your terminal. Don't paste its output into a ticket.

This is the whole secret store. It's less convenient than a dashboard. It's also a much shorter list of people and systems that can read your production database password. If you want secrets in Git, `sops` with an `age` key works well and fits with the backup setup below.

## Step 4: Caddy, TLS, and headers

The repo's `Caddyfile`:

```caddyfile
{$APP_DOMAIN:app.example.eu} {
	encode zstd gzip

	header {
		Strict-Transport-Security "max-age=31536000; includeSubDomains; preload"
		X-Content-Type-Options "nosniff"
		X-Frame-Options "DENY"
		Referrer-Policy "strict-origin-when-cross-origin"
		-Server
	}

	reverse_proxy app:3000 {
		health_uri /api/health
		health_interval 15s
		health_timeout 5s
	}
}
```

Caddy gets and renews the Let's Encrypt certificate on its own, as long as the DNS record already points at the server and ports 80 and 443 are reachable when it starts.

Two honest warnings:

* **HSTS `preload` is a one way door.** Once your domain is on the browser preload list, every subdomain must serve HTTPS, and getting off the list takes months. Start with `max-age=300` and no `preload`, confirm every subdomain works over HTTPS, then raise it. Only submit to the preload list when you mean it.
* **Test against the Let's Encrypt staging CA first** if you're iterating on DNS, so you don't hit production rate limits. Put this global block at the top of the Caddyfile and remove it once it works:

```caddyfile
{
	acme_ca https://acme-staging-v02.api.letsencrypt.org/directory
}
```

There's no Content Security Policy in the file on purpose. A CSP that doesn't match your app breaks it silently. Write one for your app, ship it as `Content-Security-Policy-Report-Only` for a week, then enforce it.

## Step 5: Zero downtime deploys on one box

A plain `docker compose up -d app` stops the old container and starts the new one. That's a few seconds of 502s on every deploy. The fix is two copies of the app and letting Caddy route around whichever one is being replaced.

`compose.yml`, app section:

```yaml
x-app: &app
  image: ${APP_IMAGE:?set APP_IMAGE in .env}
  restart: unless-stopped
  env_file:
    - .env.production
  expose:
    - "3000"
  stop_grace_period: 30s
  healthcheck:
    test: ["CMD-SHELL", "wget -qO- http://127.0.0.1:3000/api/health || exit 1"]
    interval: 5s
    timeout: 3s
    retries: 3
  depends_on:
    postgres:
      condition: service_healthy

services:
  app_blue:
    <<: *app
  app_green:
    <<: *app
```

In the `caddy` service, change `depends_on` to wait for both `app_blue` and `app_green` with `condition: service_healthy`.

`Caddyfile`, replace the `reverse_proxy` block:

```caddyfile
	reverse_proxy app_blue:3000 app_green:3000 {
		lb_policy first
		lb_try_duration 10s
		lb_try_interval 250ms
		fail_duration 30s

		health_uri /api/health
		health_interval 5s
		health_timeout 3s
	}
```

`lb_policy first` sends all traffic to `app_blue` while it's healthy. When it disappears, Caddy can't dial it, and `lb_try_duration` makes it retry the request on `app_green` for up to 10 seconds instead of returning an error.

`deploy.sh`:

```bash
#!/usr/bin/env bash
# Usage: ./deploy.sh <image-tag>
set -euo pipefail
cd /opt/app

TAG="${1:?usage: deploy.sh <image-tag>}"
IMAGE="ghcr.io/your-org/your-app:${TAG}"

grep -q '^APP_IMAGE=' .env || { echo "APP_IMAGE line missing in .env" >&2; exit 1; }
sed -i "s|^APP_IMAGE=.*|APP_IMAGE=${IMAGE}|" .env

docker compose pull app_blue app_green

# Green first: it carries no traffic while blue is healthy.
docker compose up -d --no-deps --wait app_green
# Then blue: Caddy retries its requests on the new green while blue restarts.
docker compose up -d --no-deps --wait app_blue

docker image prune -f
echo "Deployed ${IMAGE}"
```

Writing the tag into `.env` matters. If someone runs a plain `docker compose up -d` next week, they get the version that's actually deployed, not whatever `latest` means that day.

**Measure it, don't trust it.** In a second terminal during a deploy:

```bash
while true; do
  curl -s -o /dev/null -w '%{http_code}\n' https://app.example.eu/api/health
  sleep 0.2
done | sort | uniq -c
```

Stop it with Ctrl+C after the deploy. You want a single line of `200`s.

What this does not cover, so you're not surprised:

* **In flight requests on the old container.** Docker sends SIGTERM and waits `stop_grace_period`. Your app has to finish open requests and exit in that window. Long uploads and streaming responses can still be cut.
* **Database migrations.** Both versions run against the same database for a few seconds. Migrations must be backward compatible (add the column, deploy, then remove the old one in a later release). That's true on Vercel too; it's just more visible here.
* **The Next.js file cache.** Each container keeps its own ISR cache, which is lost when the container is replaced. For ISR heavy sites, configure a shared cache handler or accept that the first request after a deploy is slower.
* **Host failure.** Zero downtime deploys are not high availability. If the server dies, you're down until it's back.
* **Memory.** Two copies use twice the RAM. On 8 GB this is rarely a problem; check `docker stats` anyway.

## Step 6: Encrypted, off site, verified Postgres backups

A backup you've never restored is a hope, not a backup. This section has three parts: make it, ship it, prove it.

### Keys: the private key never touches the server

On your laptop:

```bash
age-keygen -o ~/.config/age/backup.key
# prints: Public key: age1...
```

The server gets only the public key (`AGE_RECIPIENT`). If the server is compromised, the attacker can't decrypt a single old backup. Store the private key in your password manager and on one offline copy. Lose it and every backup is noise.

### Off site target: Hetzner Storage Box over SFTP

Install your SSH public key on the Storage Box following Hetzner's Storage Box documentation, then on the server:

```ini
# ~deploy/.config/rclone/rclone.conf
[hetzner]
type = sftp
host = uXXXXXX.your-storagebox.de
user = uXXXXXX
port = 23
key_file = /home/deploy/.ssh/storagebox_ed25519
```

```bash
rclone mkdir hetzner:backups/app
rclone lsd hetzner:backups
```

Enable **snapshots on the Storage Box** in the Hetzner console. The server holds credentials that can delete files on the box. Snapshots mean a compromised server can't erase your history along with your database.

### Run it nightly

`backup-pg.sh` runs `pg_dump` inside the Postgres container, gzips it, encrypts it with `age` when `AGE_RECIPIENT` is set, copies it off site with `rclone`, prunes local copies, and posts to a webhook if any step fails.

```bash
# /opt/app/backup.env  (chmod 600, owner deploy)
PG_CONTAINER=app-postgres-1
PG_USER=app
PG_DB=app
BACKUP_DIR=/home/deploy/backups
RETENTION_DAYS=14
AGE_RECIPIENT=age1yourpublickey
RCLONE_REMOTE=hetzner:backups/app
ALERT_WEBHOOK=https://your.alert.endpoint/failure
SUCCESS_PING_URL=https://your.external.pinger/backup
```

```bash
# /etc/cron.d/pg-backup
SHELL=/bin/bash
15 3 * * * deploy set -a; . /opt/app/backup.env; set +a; /opt/app/scripts/backup-pg.sh >> /home/deploy/pg-backup.log 2>&1 && curl -fsS -m 10 "$SUCCESS_PING_URL" > /dev/null
45 3 * * * deploy set -a; . /opt/app/backup.env; set +a; rclone delete --min-age 30d "$RCLONE_REMOTE" >> /home/deploy/pg-backup.log 2>&1
```

Gotchas I hit, so you don't:

* **`PG_CONTAINER` is not `postgres`.** Compose names containers `<project>-<service>-1`. If your project directory is `/opt/app`, it's `app-postgres-1`. Check with `docker compose ps`.
* **Always set `AGE_RECIPIENT`.** The script supports running without it, and then plain SQL dumps of your customers' data leave the server. Don't.
* **The failure webhook can't tell you the job never ran.** A broken crontab, a full disk before the script starts, or a dead server send nothing. That's why the cron line pings an external check on success: no ping by morning means something is wrong, whatever it was.
* **`rclone copy` never deletes remote files.** Without the second cron line, the Storage Box fills up forever.
* **Daily dumps mean an RPO of up to 24 hours.** If losing a day of writes is unacceptable, add continuous WAL archiving with pgBackRest or WAL-G to the same off site target. Most teams leaving a managed database with point in time recovery underestimate this line.
* **The Hetzner server backup feature is not a database backup.** It's a disk image taken while Postgres is running. Useful for the OS, not something to bet your data on.

### Prove it: the weekly restore test

Run this on your laptop or a throwaway box, wherever the private key lives. Never on the production server.

```bash
#!/usr/bin/env bash
# restore-test.sh: decrypt the newest off site dump and restore it into a throwaway Postgres
set -euo pipefail

REMOTE="hetzner:backups/app"
KEY="$HOME/.config/age/backup.key"

LATEST="$(rclone lsf --files-only "$REMOTE" | sort | tail -n 1)"
echo "Restoring ${LATEST}"

docker rm -f pg-restore-test >/dev/null 2>&1 || true
docker run -d --name pg-restore-test -e POSTGRES_PASSWORD=test postgres:16-alpine >/dev/null

# The entrypoint's first temporary server listens on the Unix socket only,
# so a TCP check passes only once the real server is up.
until docker exec pg-restore-test pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; do
  sleep 1
done

rclone cat "${REMOTE}/${LATEST}" \
  | age -d -i "$KEY" \
  | gunzip \
  | docker exec -i pg-restore-test psql -h 127.0.0.1 -U postgres -d postgres -v ON_ERROR_STOP=1 -q

# Replace with a table that must never be empty in your app.
docker exec pg-restore-test psql -h 127.0.0.1 -U postgres -d postgres -tAc \
  "select count(*) from users"

docker rm -f pg-restore-test >/dev/null
echo "Restore test passed for ${LATEST}"
```

The decrypted dump is streamed straight into the throwaway container and never written to disk. Compare the row count with production. Write the result and the date somewhere your team can see it. The day a customer asks "when did you last test a restore?", you'll have the answer.

## Step 7: Monitoring that costs nothing

```bash
# /etc/cron.d/monitor
*/5 * * * * deploy ALERT_WEBHOOK=https://your.alert.endpoint/ops /opt/app/scripts/monitor.sh --url https://app.example.eu/api/health --disk-max 85 --cert-days 14 > /dev/null 2>&1
```

`monitor.sh` checks disk usage, the HTTP status of your health route, the days left on the TLS certificate, and any exited or dead containers. It posts to the webhook and exits non zero when something is wrong.

Its limits, honestly:

* **It runs on the box it watches.** If the server is down, it's down too. Add one external HTTP check from somewhere that isn't Hetzner, pointed at the same health route.
* **It alerts every five minutes while the problem lasts.** That's noisy on purpose. Route it to a channel you read, not your phone at night, unless you're on call.
* **It flags any exited container,** including leftovers from `docker compose run`. Use `docker compose run --rm`.
* **It doesn't check memory.** The header comment says RAM pressure, the script doesn't do it yet. Add `free -m` parsing if you need it.

## The cutover

1. **48 hours before:** lower the DNS TTL on your app record to 300 seconds.
2. **Rehearse:** restore a fresh dump of the old database into the new Postgres, deploy, and click through the app on a temporary hostname. Fix what breaks. Something will.
3. **Cutover window:** put the old app in maintenance or read only mode, take a final `pg_dump` from the old database, restore it, switch DNS.
4. **Keep the old platform running read only for a week.** Rolling back is a DNS change, not a rebuild.

For databases up to a few GB, the write freeze is minutes. Beyond that, look at Postgres logical replication from the old provider so the final switch is seconds. Check first that your provider allows it.

## The next evening ops reality

Here is the part most migration guides skip. On Vercel, someone else is awake when the edge network has a bad night. On your own box, nobody is, unless you arrange it.

Most small teams end up with ops that answers the next evening, not in fifteen minutes. That's fine **if the system is built to survive a day alone**:

* Every container restarts on its own (`restart: unless-stopped`, health checks).
* Security updates install themselves.
* Disk alerts fire at 85 percent, not 100.
* Backups run, ship, and report success without anyone touching them.
* The restore is tested weekly, so a bad day is an inconvenience and not an extinction event.

And it's **not fine** for anything that needs a human within minutes: payment flows with no fallback, regulated uptime commitments, a single big customer with an SLA. Keep those on a managed platform, or pay for real on call. A cheap server with an expensive outage is not a saving.

## Checklist before you call it done

* [ ] Hetzner Cloud Firewall and UFW both allow only SSH, 80, 443
* [ ] Root SSH login disabled, `deploy` user tested in a second session
* [ ] `fail2ban-client status sshd` shows an active jail
* [ ] Nothing but Caddy publishes a port (`docker compose ps` shows no `0.0.0.0` except 80 and 443)
* [ ] HSTS starts short, `preload` only when every subdomain is HTTPS
* [ ] Deploy measured with the curl loop: only `200`s
* [ ] `AGE_RECIPIENT` set, private key off the server, Storage Box snapshots on
* [ ] Success ping arrives every morning
* [ ] Restore test passed this week, date written down
* [ ] External uptime check from outside Hetzner

***

The configs and scripts in this guide are open at [github.com/stephanet88/eu-ops-blueprint](https://github.com/stephanet88/eu-ops-blueprint). If you'd rather have someone else run the migration or the weekly restore checks, that's what [ackly.app/eu-ops](https://ackly.app/eu-ops/) is for.
