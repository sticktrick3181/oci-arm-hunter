# 🫀 Anti-Idle Keep-Alive — Documentation

> **Lives on:** the ARM instance you created (`instance-<id>`, `<public-ip>`, user `ubuntu`)
> **File location:** `/home/ubuntu/KEEPALIVE.md`
> **Installed:** 2026-05-30 · **Status at install:** timer `enabled` + `active`

---

## 1. Why this exists

Oracle reclaims **Always-Free** compute instances that look idle. An instance is flagged for reclamation only if, over a **7-day window, ALL THREE** of these are true at the same time:

| Metric | Reclaim threshold |
|---|---|
| CPU utilization (95th percentile) | < 20% |
| Network utilization | < 20% |
| Memory utilization | < 20% |

You only need to **beat one** of them to be safe. This keep-alive beats the **CPU** condition with the smallest possible footprint, so the box is never reclaimed for being idle.

> ℹ️ This matters because the account is on the **Free Tier with no payment method** (not PAYG). PAYG instances are never reclaimed for idleness; Always-Free ones can be. Once real workloads run here (Docker stack, web app, LLM, etc.), they'll keep the box busy on their own and this can be disabled — see §7.

---

## 2. How it works

A **systemd timer** fires every 10 minutes and runs a **oneshot service** that keeps a single CPU core busy for ~2 minutes, then stops. That ~20% duty cycle on one core keeps the CPU 95th-percentile above the 20% line.

```
keepalive.timer  ──(every 10 min)──►  keepalive.service  ──►  /usr/local/bin/keepalive.sh
                                          (oneshot)              (≈120s CPU burst, then exits)
```

- The burst is `timeout 120s sha256sum /dev/zero` — pure CPU math, **no disk, ~no memory**.
- It runs at the **lowest possible priority** and is **hard-capped at 25% of one core**, so real workloads always win and the box can never be spiked by it.
- On a 4-core machine, peak impact ≈ **6% of total CPU**, average ≈ **1–2%**.

---

## 3. Installed files

| Path | Purpose | Perms |
|---|---|---|
| `/usr/local/bin/keepalive.sh` | The burst script (also trims its own log) | `755` |
| `/etc/systemd/system/keepalive.service` | Oneshot unit that runs the script | `644` |
| `/etc/systemd/system/keepalive.timer` | Timer that triggers the service every 10 min | `644` |
| `/var/log/keepalive.log` | Heartbeat log (auto-trimmed to last 500 lines) | created at runtime |

### Key settings (service)
```ini
Type=oneshot
ExecStart=/usr/local/bin/keepalive.sh
Nice=19                      # lowest CPU priority
CPUSchedulingPolicy=idle     # only runs when nothing else wants the CPU
IOSchedulingClass=idle       # lowest disk priority
CPUQuota=25%                 # hard ceiling: never more than 1/4 of one core
```

### Key settings (timer)
```ini
OnBootSec=2min               # first run 2 min after every boot
OnUnitActiveSec=10min        # then every 10 minutes
Persistent=true              # if VM was off when due, run once on next boot
AccuracySec=1min
```

### Tunable (script)
```bash
BURST_SECONDS=120            # seconds of CPU per run; default 120 (~20% duty over 10 min)
```

---

## 4. Quick health check

```bash
# Is the timer scheduled and running?
systemctl is-enabled keepalive.timer      # -> enabled
systemctl is-active  keepalive.timer      # -> active

# When does it next fire / when did it last fire?
systemctl list-timers keepalive.timer --no-pager

# Did recent bursts complete? (one line per run)
sudo tail -n 5 /var/log/keepalive.log
# example: 2026-05-30T03:25:20Z keepalive burst done

# Watch a burst happen live (sha256sum capped ~25% CPU during the 2-min window)
ps -eo pcpu,ni,comm --sort=-pcpu | head -4
```

---

## 5. Managing it later

### Trigger a burst right now (test)
```bash
sudo systemctl start keepalive.service
```

### Check the result of the last run
```bash
systemctl status keepalive.service --no-pager
systemctl show  keepalive.service -p Result --value   # -> success
```

### Change how hard it works
Edit the burst length (e.g. lighter = 60s, heavier = 180s):
```bash
sudo nano /usr/local/bin/keepalive.sh   # change BURST_SECONDS default
# no daemon-reload needed for the script itself
```
Change the **interval** (e.g. every 15 min) or the **CPU cap**:
```bash
sudo systemctl edit --full keepalive.timer     # change OnUnitActiveSec
sudo systemctl edit --full keepalive.service   # change CPUQuota / Nice
sudo systemctl daemon-reload
sudo systemctl restart keepalive.timer
```

### Pause temporarily (stops future runs, keeps files)
```bash
sudo systemctl stop keepalive.timer
```

### Resume
```bash
sudo systemctl start keepalive.timer
```

---

## 6. View logs

```bash
# Heartbeat file (simple, self-trimming to 500 lines)
sudo tail -f /var/log/keepalive.log

# Full systemd journal for the service
journalctl -u keepalive.service --no-pager | tail -n 30

# Journal for the timer
journalctl -u keepalive.timer --no-pager | tail -n 20
```

---

## 7. Turning it OFF (when you no longer need it)

Once this server runs real, always-on workloads (a web app, database, Docker
stack, an Ollama LLM, etc.), those will generate enough CPU/network activity on
their own and you can safely retire the keep-alive.

### Disable but keep the files (easy to re-enable)
```bash
sudo systemctl disable --now keepalive.timer
```

### Re-enable later
```bash
sudo systemctl enable --now keepalive.timer
```

### Remove completely (uninstall)
```bash
sudo systemctl disable --now keepalive.timer
sudo rm -f /etc/systemd/system/keepalive.timer \
           /etc/systemd/system/keepalive.service \
           /usr/local/bin/keepalive.sh \
           /var/log/keepalive.log
sudo systemctl daemon-reload
```

---

## 8. FAQ / troubleshooting

**Q: Does this slow down my server?**
No. It runs at idle priority with a 25% one-core cap. Any real process preempts it instantly.

**Q: Will it run up my bill?**
No. CPU usage on an Always-Free A1 instance is part of the free allowance. There's no payment method on the account anyway — see the vault README on the old server.

**Q: The timer shows `inactive` / bursts stopped.**
Re-enable it: `sudo systemctl enable --now keepalive.timer`, then check `journalctl -u keepalive.service`.

**Q: How do I know Oracle still sees it as "active"?**
There's no public reclaim dashboard, but as long as `systemctl list-timers keepalive.timer` shows regular runs and `/var/log/keepalive.log` keeps getting new lines, the CPU metric is being kept above threshold. You can also see CPU history in the OCI Console → instance → **Metrics**.

---

## 9. Related docs

- Full server/account/key reference lives on the **hunter host** (`opc@<hunter-host-ip>`) at:
  `~/server-vault/README.md`
- This keep-alive is also summarized there for cross-reference.
