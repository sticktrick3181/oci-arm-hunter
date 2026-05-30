# How I Scored a Free 4-Core / 24GB ARM Server from Oracle Cloud (and Beat the "Out of Capacity" Wall)

### A practical, no-fluff walkthrough of going from "Out of host capacity" to SSH-ing into a genuinely powerful free VPS — plus the small automation tricks that actually made the difference.

---

If you've ever tried to claim Oracle Cloud's famous Always Free ARM instance — **4 OCPUs and 24 GB of RAM, for $0/month, forever** — you've probably hit the same brick wall everyone else does:

```json
{
    "code": "InternalError",
    "message": "Out of host capacity."
}
```

It feels like a cruel joke. Oracle advertises this incredible free tier, you click "Create Instance," and… nothing. Just that error, over and over.

Here's the thing: **the capacity is real — you just have to be there at the exact moment it frees up.** This is the story of how I finally landed mine, the open-source tool that made it possible, and a few tweaks I added that I think genuinely improved my odds (and kept me on the right side of Oracle's rate limits).

By the end, I had this:

```
hostname: instance-xxxxxxxx
arch:     aarch64 (ARM)
OS:       Ubuntu 24.04 LTS
cores:    4
memory:   23 GB
disk:     116 GB free
```

A free server more powerful than VPS plans people happily pay $25–40/month for. Let's get into it.

---

## Why this is even possible

Oracle's Always Free tier includes a monthly allowance of **3,000 OCPU hours and 18,000 GB hours** for the Ampere A1 (ARM) shape. That's enough to run a single instance with 4 cores and 24 GB of RAM, 24/7, indefinitely.

The catch is purely **supply**. These free ARM hosts are wildly popular, so any spare capacity in a given region gets grabbed within seconds of becoming available. Oracle *does* add capacity regularly — instances get terminated, hardware gets added — but you have to fire your "create" request into that tiny window.

Manually retrying through the web console is hopeless. You need automation.

---

## The tool: `oci-arm-host-capacity`

There's a brilliant open-source PHP script by **hitrov** that does exactly one thing: it calls Oracle's `LaunchInstance` API on a loop until capacity appears, then snags the instance for you.

👉 [github.com/hitrov/oci-arm-host-capacity](https://github.com/hitrov/oci-arm-host-capacity)

The concept is simple:

1. It authenticates to the OCI API using your API signing key.
2. It checks whether you already have an instance (so it doesn't make duplicates).
3. It fires off a `LaunchInstance` request.
4. If it gets "Out of capacity," it shrugs and tries again later.
5. The moment capacity exists, **boom** — your instance is created.

You run it on a schedule (cron), walk away, and wait.

---

## Step 1: Generate your API key

Inside the OCI Console:

1. Click your profile icon → **User Settings**.
2. Go to **Resources → API Keys → Add API Key**.
3. Choose **Generate API Key Pair**, click **Download Private Key**, then **Add**.
4. Oracle shows you a config preview with your `user`, `tenancy`, `fingerprint`, and `region`. **Copy all of it** — you'll need these values.

Keep that downloaded `.pem` private key safe. It's what signs your API requests.

---

## Step 2: Install the script

```bash
git clone https://github.com/hitrov/oci-arm-host-capacity.git
cd oci-arm-host-capacity/
composer install
```

You'll need **PHP 7.x or 8.x** and **Composer** installed.

---

## Step 3: Configure your `.env`

Copy the example file:

```bash
cp .env.example .env
```

Then fill it in. The key values:

```bash
OCI_REGION="your-home-region"          # e.g. ap-mumbai-1
OCI_USER_ID="ocid1.user.oc1..xxxx"
OCI_TENANCY_ID="ocid1.tenancy.oc1..xxxx"
OCI_KEY_FINGERPRINT="xx:xx:xx:..."
OCI_PRIVATE_KEY_FILENAME="/absolute/path/to/your-api-key.pem"

OCI_SUBNET_ID="ocid1.subnet.oc1..xxxx"
OCI_IMAGE_ID="ocid1.image.oc1..xxxx"

OCI_OCPUS=4
OCI_MEMORY_IN_GBS=24
OCI_SHAPE=VM.Standard.A1.Flex
OCI_MAX_INSTANCES=1

OCI_SSH_PUBLIC_KEY="ssh-rsa AAAA... your public key on one line"
OCI_BOOT_VOLUME_SIZE_IN_GBS=120
```

> ⚠️ **The #1 mistake I made — and you might too:** Do **not** edit `index.php`. The values like `getenv('OCI_REGION')` are *variable names*, not placeholders. I "helpfully" replaced them with my actual values once, and the whole thing broke silently. Leave `index.php` alone; everything goes in `.env`.

### Getting `OCI_SUBNET_ID` and `OCI_IMAGE_ID`

This is the clever part. Start creating an instance in the **web console** as normal, open your browser's **DevTools → Network tab**, click "Create," and let it fail with "Out of capacity." Then find the red `/instances` API call, right-click → **Copy as cURL**, and paste it into a text editor. In the request body you'll find `subnetId` and `imageId` — copy those into your `.env`.

---

## Step 4: Test it

```bash
php ./index.php
```

If everything's wired up correctly, you'll get… the very error we're fighting:

```json
{
    "code": "InternalError",
    "message": "Out of host capacity."
}
```

**This is good news.** It means your credentials work and Oracle accepted your request — the only thing missing is free hardware. Now we automate.

---

## Step 5: Run it on a loop (the right way)

The naive approach is a cron job that runs every minute on your laptop. But I learned two things the hard way:

### Lesson 1: Run it on a server, not your laptop

Your laptop sleeps, closes, loses Wi-Fi. The hunt can take **hours or days**. I happened to already have a tiny Always-Free AMD micro instance (the `VM.Standard.E2.1.Micro`, which is *much* easier to get), so I deployed the hunter there. It runs 24/7, independent of my machine.

A simple cron line does it:

```bash
* * * * * /usr/bin/php /path/to/oci-arm-host-capacity/index.php >> /path/to/oci.log 2>&1
```

### Lesson 2: Respect the rate limit

After a while, my logs filled up with this:

```
TooManyRequestsWaiterException: Will retry after 181 seconds
```

That's a **429 — Too Many Requests**. Oracle throttles you if you hammer the API. The good news is the script has a built-in backoff: when it hits a 429, it writes a cool-off timestamp to a file and skips real API calls until the timer expires. So those scary-looking log lines were mostly the script *protecting* me, not actually spamming Oracle.

Still, I made it gentler — and added a twist I'm genuinely a little proud of.

---

## My favorite tweak: hunt harder during the global "quiet hours"

Here's a hypothesis: Oracle Cloud is heavily B2B. Enterprise API traffic — and contention for free capacity — should dip during the **global enterprise trough**, roughly **06:00–10:00 UTC** (middle of the night in the Americas, before European business hours fully spin up).

So I split my strategy by time of day:

- **06:00–10:00 UTC → aggressive:** retry every minute, short 5-minute cool-off after a 429.
- **All other hours → conservative:** retry every 5 minutes, long 30-minute cool-off.

In cron (pinned to UTC so it's timezone-proof):

```bash
CRON_TZ=UTC
* 6-9 * * *          /usr/bin/php /path/to/index.php >> /path/to/oci.log 2>&1
*/5 0-5,10-23 * * *  /usr/bin/php /path/to/index.php >> /path/to/oci.log 2>&1
```

Is it scientifically proven to help? No — free capacity frees up based on *terminations and hardware additions*, which don't perfectly track traffic. But it costs nothing to lean in during a low-contention window, and it kept my overall request rate polite the rest of the day. I also tagged every log line with `[AGG]` or `[CON]` so I could watch the strategy switch in real time.

> **Funny footnote:** my instance actually landed at 21:15 UTC — during a *conservative* window, not the aggressive one. Capacity is unpredictable. The real winning move is simply **being in the game 24/7.**

---

## The moment of success

After running for a bit, my log changed from the usual capacity error to this:

```
[CON] Already have an instance(s) [instance-xxxxxxxx] in state(s) [RUNNING].
```

That's the script telling me it succeeded — I now had my instance, so it politely stopped trying. 🎉

---

## Two gotchas after you "win"

### 1. "I can't find my instance in the console!"

Don't panic. The OCI Console filters by **region** *and* **compartment**. The script creates the instance in your **root compartment**, in your **home region**. If your console is showing a different region (it often defaults to Ashburn or Frankfurt) or a sub-compartment, the instance is invisible even though it's running. Switch both filters and it appears.

### 2. "There's no public IP."

By design. The script creates the instance with **no public IP** so it doesn't trip Oracle's "2 ephemeral IPs per compartment" limit during the hunt. You assign one manually in ~30 seconds:

**Instance → Resources → Attached VNICs → (your VNIC) → IPv4 Addresses → Edit → Public IP Type: Ephemeral → Update.**

Oracle auto-assigns the address. Then connect — and note the username depends on your image:

```bash
# Ubuntu images:
ssh -i /path/to/your-ssh-key ubuntu@<public-ip>

# Oracle Linux images:
ssh -i /path/to/your-ssh-key opc@<public-ip>
```

---

## So… what can you actually *do* with 4 cores and 24 GB?

A lot. This is a seriously capable machine — the only hard limits are **no GPU** and **ARM architecture** (most modern software has ARM builds, but check before relying on x86-only binaries).

**Where it shines:**
- A self-hosted Docker hub: Nextcloud, Jellyfin, Gitea, Vaultwarden, Home Assistant, Pi-hole, Grafana — easily 15–30 containers thanks to the 24 GB RAM.
- A real database server (PostgreSQL/MySQL/Redis with a big in-memory cache).
- A single-node Kubernetes (k3s) cluster.
- A self-hosted CI/CD runner.
- High-traffic web apps and APIs (4 cores + 4 Gbps networking go a long way).
- **A private LLM** — with 24 GB RAM you can run quantized 7B–13B models on CPU via Ollama / llama.cpp. Modest tokens/sec, but it's *your* private AI assistant on free hardware.

**What it can't do:** GPU work — training models, Stable Diffusion at speed, or large/fast LLMs. For those you'd need real GPU hardware. (And don't even think about crypto mining — it violates Oracle's terms and will get you banned.)

---

## A few hard-won tips

- **Consider Pay As You Go (PAYG).** This is Oracle's own recommendation, and the single biggest lever for success. PAYG accounts get **priority** for instance launches and rarely see "Out of capacity" — and you *still pay nothing* for the Always Free ARM resources. Just add a payment method and **set a budget alert** as a safety net.
- **Turn off the hunter once you succeed.** Its job is done; leaving it running just makes pointless API calls. (I disabled my cron but kept a backup of the schedule, in case I want a second instance later.)
- **Back up your keys.** I consolidated both my SSH keys and my OCI API key into a single locked-down `~/server-vault/` folder (`chmod 700`), with a README documenting every IP, OCID, and "which key does what." Future me will be grateful.
- **Don't make a cloud VM your only key backup.** Idle free instances *can* be reclaimed. Keep offline copies of anything critical.
- **Never commit your `.env` or `.pem`.** They're in `.gitignore` for a reason.

---

## Final thoughts

Getting Oracle's free ARM instance isn't about luck so much as **persistence + automation**. Set up the hunter, run it on a server that never sleeps, be polite about rate limits, and let it grind. It might take an hour; it might take a week. But when that log line flips to "Already have an instance… RUNNING," you'll have a genuinely powerful machine that costs you absolutely nothing.

Huge thanks to **hitrov** for the [open-source tool](https://github.com/hitrov/oci-arm-host-capacity) that makes this possible.

Now go build something cool on it. 🚀

---

*If this helped you land your free server, give it a clap and drop a comment about what you're hosting on yours. Happy self-hosting!*
