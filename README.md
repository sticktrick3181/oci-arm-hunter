<p align="center">
  <img src="assets/medium-hero.png" alt="Free 4-core / 24GB ARM server from Oracle Cloud" width="100%">
</p>

# oci-arm-hunter

> How I landed a **free 4-OCPU / 24 GB ARM server** from Oracle Cloud's Always Free tier — and the automation, rate-limit handling, and post-setup that made it stick.

This repo documents my end-to-end run at beating Oracle Cloud's infamous **`Out of host capacity`** wall to claim a `VM.Standard.A1.Flex` (Ampere Altra) instance — 4 cores, 24 GB RAM, 120 GB disk, **$0/month**.

It's built on the excellent open-source hunter by **[hitrov/oci-arm-host-capacity](https://github.com/hitrov/oci-arm-host-capacity)** (MIT). I've kept the core engine, added a few enhancements, and written up the full process.

📖 **Full write-up:** [`MEDIUM-ARTICLE.md`](MEDIUM-ARTICLE.md)

---

## TL;DR — what I actually did

1. **Configured** the hunter (`.env`) with my OCI API key, region, subnet/image OCIDs, and SSH key.
2. **Deployed** it onto a tiny Always-Free AMD micro instance so it could hunt **24/7**, independent of my laptop.
3. **Ran it on a smart schedule** via cron — being more aggressive during the global low-traffic window and polite the rest of the day.
4. **Won:** Oracle freed up ARM capacity and my instance was created automatically.
5. **Hardened the result:** assigned a public IP, set up a lightweight anti-idle keep-alive so Oracle doesn't reclaim it, and documented everything.

---

## My enhancements over the original

| Enhancement | What & why |
|---|---|
| **Time-of-day strategy** | Retry **aggressively during 06:00–10:00 UTC** (the global enterprise-traffic trough, when contention for free capacity tends to be lowest) and **conservatively** otherwise. Implemented in `index.php` + driven by `.env`. |
| **Smarter rate-limit handling** | Replaced the raw `Uncaught Exception` stack-trace spam on HTTP 429 with clean, single-line logs that distinguish *"hit the rate limit"* from *"locally cooling off (no API call made)"*. |
| **Mode-tagged logging** | Every log line is prefixed with a UTC timestamp and `[AGG]`/`[CON]` so you can see the strategy switching in real time and `grep` by mode. |
| **Slack notifier** | Added `src/Notification/Slack.php` (Incoming Webhook) alongside the existing Telegram notifier, to ping on success. |
| **120 GB boot volume** | Configured via `OCI_BOOT_VOLUME_SIZE_IN_GBS`. |
| **Anti-idle keep-alive** | `keepalive/` — a systemd timer that keeps the won instance from being reclaimed for idleness (see below). |

---

## How the hunter works

Before creating an instance, the script:
1. Lists availability domains (`ListAvailabilityDomains`).
2. Lists existing instances (`ListInstances`) and checks you're under `OCI_MAX_INSTANCES` for the shape.
3. Calls `LaunchInstance` — and on `Out of host capacity`, simply tries again later.

The moment Oracle has free ARM capacity in your home region, the request succeeds and the instance is yours.

---

## Setup (quick version)

> Requires **PHP 7.x/8.x** + **Composer**. Full details are in the Medium write-up.

```bash
git clone https://github.com/sticktrick3181/oci-arm-hunter.git
cd oci-arm-hunter
composer install
cp .env.example .env      # then fill in YOUR values
php ./index.php           # expect "Out of host capacity" — that means it works!
```

Then run it on a server that never sleeps, on a schedule. The UTC time-window cron I used:

```bash
CRON_TZ=UTC
* 6-9 * * *          /usr/bin/php /path/to/oci-arm-hunter/index.php >> /path/to/oci.log 2>&1
*/5 0-5,10-23 * * *  /usr/bin/php /path/to/oci-arm-hunter/index.php >> /path/to/oci.log 2>&1
```

⚠️ **Never commit your `.env` or `.pem`.** They're in `.gitignore` for a reason.

---

## After you win

- **Assign a public IP** — the hunter creates the instance with none (to avoid the 2-ephemeral-IP limit during the hunt). Add one in the Console: *Instance → Attached VNICs → IPv4 Addresses → Edit → Ephemeral*.
- **SSH in** — username depends on the image (`ubuntu` for Ubuntu, `opc` for Oracle Linux):
  ```bash
  ssh -i /path/to/your-ssh-key ubuntu@<public-ip>
  ```
- **Keep it from being reclaimed** — Always-Free instances can be reclaimed if idle. The [`keepalive/`](keepalive/) folder has a tiny systemd timer that runs a short, low-priority CPU burst every 10 minutes to stay above Oracle's idle threshold. See [`keepalive/KEEPALIVE.md`](keepalive/KEEPALIVE.md).

---

## What you get (the spec, in real terms)

| | |
|---|---|
| CPU | 4× Ampere Altra (Neoverse-N1) cores — AWS Graviton2 class |
| RAM | 24 GB |
| Disk | 120 GB (network block storage) |
| Network | 4 Gbps |
| Cost | **$0/month** within Always Free limits |

A genuine always-on server in the ~$60–100/month cloud-VM class — great as a self-hosted Docker hub, database, CI runner, or even a CPU-based LLM host.

---

## Repo layout

```
index.php            # entry point (config via .env; time-window strategy here)
src/                 # the hunter engine (OCI API, signing, cache, notifiers)
keepalive/           # systemd anti-idle keep-alive + its docs
assets/              # hero image
.env.example         # template — copy to .env
MEDIUM-ARTICLE.md    # the full write-up
```

---

## Credits & license

- Core hunter engine by **[Alexander Hitrov](https://github.com/hitrov/oci-arm-host-capacity)** — MIT licensed (see [`LICENSE`](LICENSE)).
- Enhancements, deployment, keep-alive, benchmarks, and write-up by me.

This repository is a personal documentation/portfolio piece. It is not affiliated with or endorsed by Oracle. Use responsibly and within Oracle Cloud's Terms of Service.
