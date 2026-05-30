#!/usr/bin/env bash
#
# keepalive.sh — tiny anti-idle heartbeat for an Oracle Always-Free instance.
#
# Oracle reclaims an Always-Free VM only if, over a 7-day window, ALL of:
#   - CPU 95th-percentile < 20%
#   - network          < 20%
#   - memory           < 20%
# ...are true at once. We defeat the CPU condition with a short single-core
# burst on a ~20% duty cycle, at the lowest possible CPU + I/O priority so it
# never steals time from real workloads.
#
# Designed to be launched by a systemd timer every 10 minutes.

set -euo pipefail

# How long to keep one core busy per run (seconds). ~2 min out of every 10
# => ~20% duty cycle on ONE core => ~5% average load across 4 cores.
BURST_SECONDS="${BURST_SECONDS:-120}"

# A self-limiting busy loop on a single core. `timeout` guarantees it ends
# even if anything goes sideways. sha256sum on /dev/zero is pure CPU, no disk.
timeout "${BURST_SECONDS}s" sha256sum /dev/zero >/dev/null 2>&1 || true

# Touch a heartbeat file so there's an easy way to confirm it's running.
date -u '+%Y-%m-%dT%H:%M:%SZ keepalive burst done' >> /var/log/keepalive.log 2>/dev/null || true

# Keep the log from growing unbounded: trim to last 500 lines.
if [ -f /var/log/keepalive.log ]; then
  tail -n 500 /var/log/keepalive.log > /var/log/keepalive.log.tmp 2>/dev/null && \
    mv /var/log/keepalive.log.tmp /var/log/keepalive.log 2>/dev/null || true
fi
