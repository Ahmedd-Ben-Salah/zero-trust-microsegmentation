# Zero-Trust Micro-segmentation and Workload Identity

A cybersecurity mini-project: show, with a working lab and measured numbers, that a **Zero-Trust, identity-based architecture** closes a security gap that a traditional **VLAN/ACL perimeter** cannot.

> **Status:** both labs are built and measured, the seven attack scenarios run, the DDoS hardening and the anomaly-detection agent are in place, and the final report is written. Delivery early December (extended by a week); design report delivered November 16.

---

## 1. The project in brief

**Before (baseline).** A small company network (nginx front, API, PostgreSQL database) separated into segments with static ACLs (nftables). If an attacker compromises one machine, they can scan, pivot to the database, and read unencrypted traffic.

**After (Zero-Trust).** Every service gets a cryptographic identity (**SPIFFE/SPIRE**). Every connection is mutually authenticated and encrypted (**mTLS via Envoy**). Access depends on identity, not on IP address. The router switches to *default-deny*.

**Demonstration.** The same attacks, replayed before and after. Before: the pivot succeeds. After: it fails.

### Where the project stands

| Done | Notes |
|---|---|
| Baseline lab: 4 zones (front, app, data, mgmt), router, nginx, API, PostgreSQL | `lab/test-flows.sh` passes all 17 flow checks |
| Zero-Trust lab: SPIRE identities, Envoy mTLS, RBAC by SPIFFE ID, default-deny router | one command, `lab/zerotrust-up.sh`; `scripts/zt-check.sh` passes |
| Seven attacks replayed before and after | recon, direct access, pivot, sniff, SYN flood, HTTP flood, ARP sniff |
| mTLS overhead and revocation measured | +0.39 ms per request; revocation bounded by the SVID lifetime |
| DDoS hardening | per-source firewall rate limiting and nginx load balancing |
| Anomaly-detection agent | `ai/`: learns normal traffic, flags and classifies an attack, proposes a response |
| Final report | one merged PDF in `../rapport/` |
| Still open | fold in the Prometheus/Grafana branch, record the install and pitch videos |

### The four measurements

| Measurement | What it shows | How |
|---|---|---|
| Blast radius | Services reachable from one compromised host | Script that tries every known host:port pair |
| Attack success rate | Whether scan, pivot and sniffing succeed | Scripted attacks, before vs after |
| mTLS overhead | Extra latency and CPU from encryption | `hey` + `docker stats`, before vs after |
| Revocation propagation time | Delay between revoking an identity and it being blocked | Timed retry loop, at several SVID TTLs |

Every measurement is repeated **10 times**. Report mean and variance, never a single run.

---

## 2. Repository layout

```
README.md             this file
dependencies.md       every version the lab depends on (single source of truth)
scripts/              setup.sh: installs and checks everything
lab/                  the baseline lab
  baseline.clab.yml     Containerlab topology (7 nodes)
  router-nft.conf       router ACLs (nftables)
  test-flows.sh         checks every flow of the flow matrix
  nginx/                nginx configuration
  db/                   PostgreSQL init script (fake data)
  images/base/          lab-base image (router, switch, workstation)
  images/api/           lab-api image (the API)
attacks/              attack scripts (recon, pivot, sniff, flood, triad)
identity/             SPIRE config, Envoy configs, revocation scripts
ai/                   anomaly-detection agent (train, detect, respond) and its datasets
metrics/              measurement results (JSON/CSV) and measurement scripts
docs/                 architecture, decisions, command history, reports
```

Files in `docs/`:

- `architecture.md`: segments, services, addressing and the flow matrix.
- `decisions.md`: the main design decisions and why they were made.
- `history.md`: the exact commands used to build the project so far, and what each does.
- `baseline_findings.md`: findings from the "before" phase (to be written).

---

## 3. Setup (every team member, once)

You need one Linux VM each: **Ubuntu 24.04 or 26.04 LTS, 4 vCPU, 8 GB RAM, 40 GB disk.** Containerlab needs a Linux kernel, so the lab cannot run directly on Windows or macOS.

Write your own versions in section 1 of `dependencies.md` so everyone can compare.

### Quick setup (recommended)

The script lives in the repository, so **get the repository first (section 3.5)**, then run it from the repository root.
It installs everything listed in `dependencies.md` and then checks it:

```bash
chmod +x scripts/setup.sh        # only needed if the file is not executable
./scripts/setup.sh 2>&1 | tee setup.log
```

It asks for your `sudo` password once, skips whatever is already installed (safe to re-run), and finishes with a pass/warning/fail summary. Afterwards:

1. **Log out and back in** so the `docker` group applies, then run `./scripts/setup.sh --check`.
2. Log in to GitHub with `gh auth login` if the check says you are not logged in.
3. Paste the "Versions to record" block from the end of the output into section 1 of `dependencies.md`.

The steps below do the same thing by hand. Use them if the script fails, or to see what it installs.

### 3.1 Update the system

```bash
sudo apt update && sudo apt upgrade -y
```

### 3.2 Install Docker Engine (official apt repository)

Official instructions: https://docs.docker.com/engine/install/ubuntu/ (check the page if a step below stops working).

Remove any conflicting unofficial packages (it is fine if none are installed):

```bash
sudo apt remove $(dpkg --get-selections docker.io docker-compose docker-compose-v2 docker-doc podman-docker containerd runc | cut -f1)
```

Add Docker's signing key:

```bash
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
```

Add Docker's repository (the file is written to `/tmp` first, then copied with sudo):

```bash
cat > /tmp/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
cat /tmp/docker.sources
sudo cp /tmp/docker.sources /etc/apt/sources.list.d/docker.sources
sudo apt update
```

`cat` should show your Ubuntu codename (for example `resolute` or `noble`) and `amd64`. `apt update` should list a line for `download.docker.com`.

Check that apt can see Docker, then install it:

```bash
apt-cache policy docker-ce          # must show a "Candidate:" version
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo docker run hello-world         # must print "Hello from Docker!"
```

Allow your user to run Docker without `sudo`, then **log out and back in** (or reboot):

```bash
sudo usermod -aG docker $USER
docker run hello-world              # should now work without sudo
```

### 3.3 Install Containerlab

```bash
bash -c "$(curl -sL https://get.containerlab.dev)"
containerlab version
```

To install the pinned version (`0.83.0`, see `dependencies.md`):

```bash
bash -c "$(curl -sL https://get.containerlab.dev)" -- -v 0.83.0
```

### 3.4 Install the remaining tools

```bash
sudo apt install -y git python3 python3-pip python3-venv jq nmap tcpdump wireshark nftables socat netcat-openbsd hey
```

If the Wireshark installer asks whether non-root users can capture packets, answer **Yes**.

Not available through apt (install commands and pinned versions are in section 4 of `dependencies.md`):

- `chisel` (pivoting)
- `scapy` (inside a Python virtual environment)
- Prometheus and Grafana (official Docker images)

### 3.5 Get the repository

```bash
sudo apt install -y gh
gh auth login                       # choose GitHub.com, HTTPS, "Login with a web browser"
gh auth status                      # confirm you are logged in

git config --global user.name "Your Name"
git config --global user.email "you@example.com"

gh repo clone <owner>/zero-trust-microsegmentation
cd zero-trust-microsegmentation
```

You must first **accept the invitation** sent to you by e-mail. `gh auth login` shows a one-time code: enter it at https://github.com/login/device in a browser where you are logged in to GitHub.

### 3.6 Hello-world lab (required before moving on)

Every team member must pass this test. From inside the repo:

```bash
cat > lab/hello.clab.yml <<'EOF'
name: hello
topology:
  nodes:
    n1:
      kind: linux
      image: alpine:3.24.4
    n2:
      kind: linux
      image: alpine:3.24.4
  links:
    - endpoints: ["n1:eth1", "n2:eth1"]
EOF

sudo containerlab deploy -t lab/hello.clab.yml
docker exec clab-hello-n1 ip addr add 10.0.0.1/24 dev eth1
docker exec clab-hello-n2 ip addr add 10.0.0.2/24 dev eth1
docker exec clab-hello-n1 ping -c 3 10.0.0.2
```

Three replies from `10.0.0.2` means success. If the ping fails, bring the interfaces up and retry:

```bash
docker exec clab-hello-n1 ip link set eth1 up
docker exec clab-hello-n2 ip link set eth1 up
docker exec clab-hello-n1 ping -c 3 10.0.0.2
```

Clean up:

```bash
sudo containerlab destroy -t lab/hello.clab.yml --cleanup
```

---

## 4. Using the lab

Everything below assumes the setup is finished and you are in the repository root (`cd ~/zero-trust-microsegmentation`). Containerlab commands need `sudo`.

### 4.1 What the lab contains

| Node | Role | Address | Image |
|---|---|---|---|
| `router` | Forwards and filters between the zones | `10.0.1.1`, `10.0.2.1`, `10.0.3.1`, `10.0.9.1` | `lab-base` |
| `sw-front` | Switch joining the front segment | none | `lab-base` |
| `nginx` | nginx reverse proxy | `10.0.1.20` | `nginx` |
| `ws` | The attacker's starting point | `10.0.1.10` | `lab-base` |
| `api` | The API (Python) and an SSH server (`admin` / `admin`, lab only) | `10.0.2.10` | `lab-api` |
| `db` | PostgreSQL with fake data | `10.0.3.10` | `postgres` |
| `monitoring` | Placeholder for Prometheus/Grafana in the MGMT zone | `10.0.9.20` | `lab-base` |

Container names are `clab-baseline-<node>`, for example `clab-baseline-router`. The design is explained in `docs/architecture.md`.

The nodes have no management network, so `containerlab inspect` shows `N/A` for addresses. That is expected. Run commands inside nodes with `docker exec`.

### 4.2 Build the images

Needed once, and again after you change a Dockerfile or `app.py`:

```bash
docker build -t lab-base:0.1 lab/images/base
docker build -t lab-api:0.1 lab/images/api
```

### 4.3 Deploy the lab

```bash
sudo containerlab deploy -t lab/baseline.clab.yml
sleep 10                      # PostgreSQL needs a few seconds to initialise
```

The router loads its ACLs from `lab/router-nft.conf` automatically.

### 4.4 Check that it works

```bash
./lab/test-flows.sh
```

It tests every flow of the flow matrix (4 that must work, 7 that must be refused), the absence of any path around the router, and a real HTTP request through front, app and db. You want:

```
17 passed, 0 failed
```

`SKIP_E2E=1 ./lab/test-flows.sh` skips the HTTP request.

### 4.5 Look around

```bash
W=clab-baseline-ws

docker exec $W curl -s http://10.0.1.20/health            # through front to the API
docker exec $W curl -s http://10.0.1.20/items             # front -> app -> db
docker exec $W nc -zv -w 3 10.0.3.10 5432                 # can the workstation reach the database? (it must not)
docker exec $W nmap -Pn -p 22,80,5432,8080 10.0.1.20 10.0.2.10 10.0.3.10   # reconnaissance

docker exec clab-baseline-router nft list ruleset          # active ACLs and how many packets were refused
docker exec clab-baseline-api ip -4 addr                   # a node's addresses
docker logs clab-baseline-db 2>&1 | tail -5                # a node's logs
docker exec -it clab-baseline-ws sh               # open a shell in a node
```

### 4.5b Replay the attack scenarios (S1–S4)

These reproduce figure 5.2 of the design report against the running baseline and write a JSON result per scenario to `metrics/`:

```bash
./attacks/run-all.sh          # recon.sh, pivot.sh, sniff.sh in order
./attacks/recon.sh            # S1: nmap from the workstation
./attacks/pivot.sh            # S2 direct access (blocked) + S3 SSH pivot to the database
./attacks/sniff.sh            # S4: tcpdump on the API host, cleartext query and rows
```

In phase 2 the same scripts run against the Zero-Trust lab with `PHASE=after ./attacks/run-all.sh`, producing `metrics/*_after.json` for the before/after comparison. Findings are written up in `docs/baseline_findings.md`.

### 4.6 Change something and redeploy

```bash
# edited router-nft.conf: reload the rules without redeploying
docker exec clab-baseline-router nft -f /lab/router-nft.conf

# edited app.py, a Dockerfile, the topology or any config: rebuild and redeploy
sudo containerlab destroy -t lab/baseline.clab.yml --cleanup
docker build -t lab-api:0.1 lab/images/api
sudo containerlab deploy -t lab/baseline.clab.yml
```

### 4.7 Tear down

```bash
sudo containerlab destroy -t lab/baseline.clab.yml --cleanup
```

### 4.8 The Zero-Trust lab

The second lab rebuilds the same network with workload identity. Every service gets a short-lived SPIFFE identity from SPIRE, every connection between services is mutual-TLS through an Envoy sidecar, access is decided by identity (RBAC on the SPIFFE ID), and the router drops everything by default.

One command brings the whole thing up:

```bash
sudo ./lab/zerotrust-up.sh
```

It deploys the topology (`lab/zerotrust.clab.yml`), starts the SPIRE server, gives nginx, the API and the database each an agent and an identity, then generates and starts the three Envoy sidecars. On our machine it takes about 35 seconds. Container names are `clab-zerotrust-<node>`.

Check the policy the same way as the baseline:

```bash
./scripts/zt-check.sh
```

It confirms the legitimate path works and that the workstation can reach neither the API (8080, 22), the database (5432, 8443) nor the SPIRE server, that a TLS connection without a certificate is rejected, and that nginx and the API cannot bypass their sidecar.

Replay the four attacks against it and write the "after" results:

```bash
PHASE=after LAB_PREFIX=clab-zerotrust- ./attacks/run-all.sh
```

The pivot now reads nothing and the capture is unreadable TLS 1.3. The before and after numbers land in `metrics/`.

### 4.9 DDoS hardening: firewall and load balancing

Two extra attacks flood the API across the router: a SYN flood and an HTTP flood (`attacks/flood.sh`). Two defences answer them. The router rate-limits new connections **per source address**, so the attacker is throttled while the proxy keeps its own budget (`lab/router-ratelimit.sh`). nginx spreads legitimate load across two API instances and caps requests per client (`lab/nginx/default-lb.conf`).

Run the whole before and after demo on the baseline lab:

```bash
LAB_PREFIX=clab-baseline- ./attacks/run-ddos.sh
```

It floods once with the firewall off, once with it on, then runs the security-triad checks. In our run the flood pushed legitimate latency from 21 ms to 71 ms without the firewall; with per-source rate limiting the router dropped 2862 flood packets and latency stayed at 18 ms.

Toggle the firewall by hand:

```bash
LAB_PREFIX=clab-baseline- ./lab/router-ratelimit.sh on     # or off, or status
```

The load balancing has its own topology, which adds a second API instance (`10.0.2.11`) behind a switch in the APP zone, so you can see the traffic split for real:

```bash
sudo containerlab destroy -t lab/baseline.clab.yml --cleanup
sudo containerlab deploy -t lab/loadbalance.clab.yml
./lab/test-lb.sh
```

`test-lb.sh` sends 40 requests through nginx and counts what each instance served (from their logs). In our run it split 27 / 13 across the two APIs.

### 4.10 The anomaly-detection agent

`ai/` holds a small agent that reads the supervision metrics, learns what normal traffic looks like, and flags an attack. It needs only `numpy`: a Gaussian model scores each reading by its distance from normal traffic, and the agent tells a denial of service apart from an identity attack by which signals spike. On a flag it proposes an action, throttle at the router or revoke an identity, for an operator to confirm.

Train it and check it on the reference traces:

```bash
python3 ai/make_dataset.py      # build the datasets
python3 ai/train.py             # fit the model, writes ai/model.json
python3 ai/test_agent.py        # 100% detection, 0.1% false positives
```

Watch it react to a recorded attack, or to live metrics:

```bash
python3 ai/agent.py --source replay --trace ai/data/attack-ddos.csv --limit 5
python3 ai/agent.py --source prometheus --prom http://10.0.9.20:9090
```

With a `GEMINI_API_KEY` set, the agent also phrases each alert in plain language; without one it uses a built-in template, so the demo never depends on the network.

The full list of commands used to build the project, with explanations, is in `docs/history.md`.

---

## 5. Working with Git

Team rules:

1. **Nobody pushes directly to `main`.**
2. One branch per task, named `area/topic`: `identity/spire-prototype`, `network/nftables-acl`, `attacks/pivot-script`.
3. Small, frequent commits with clear messages ("add nftables rules from app to data").
4. Every branch goes through a pull request. The lead reviews and merges.

Daily workflow:

```bash
git checkout main && git pull                  # get everyone's latest changes
git checkout -b network/nftables-acl           # create your branch
# ... edit files ...
git status                                     # see what changed
git add .
git commit -m "Describe what changed"
git push -u origin network/nftables-acl        # publish your branch
```

Then open the pull request on GitHub ("Compare & pull request"). Later pushes to the same branch need only `git push`.

To bring `main`'s newest changes into your branch:

```bash
git checkout main && git pull
git checkout network/nftables-acl
git merge main
```

### What goes in Git

**Yes:** Dockerfiles, Containerlab files, configs, scripts, measurement results, documentation. Everything needed to rebuild the lab with one command.

**No:**

- Private keys, certificates, SPIRE join tokens (`.gitignore` blocks common patterns, but stay alert).
- Docker images or VMs copied by hand.
- Containerlab runtime folders (`clab-*/`).

If you commit a secret by mistake, **tell the lead immediately**. Deleting it in a new commit does not remove it from the history.

---

## 6. Task tracking

A **GitHub Projects** board (the Projects tab of the repo) with four columns: **To do, In progress, Blocked, Done.**

- Every task has **one owner** and **a date**.
- If you are stuck, move the card to "Blocked" and write what you are waiting for.
- **Stuck for more than an hour: say so in the group chat.** Your problem has often been solved by someone else already.

---

## 7. Keeping the lab reproducible

- **Pin every Docker image version** (never `latest`). The exact list lives in `dependencies.md`.
- SPIRE and Envoy config formats change between versions: **check the official docs for the version you use** before copying a config.
- The lab must deploy **from scratch with one command**. If a manual step is needed, document it or script it.
- At least one integration check per week: everyone runs `git pull` on `main`, deploys the full lab, and confirms it works.
- Record the machine specs (CPU, RAM) with every set of measurements, and compare before and after **on the same machine**.

### Firewall notes

- The lab nodes have no management network (`network-mode: none` in the topology), so nothing can go around the router. Do not add one back.
- Docker only supports `iptables-nft` and `iptables-legacy` rules on the host. Apply the project's nftables ACLs **inside the router container**, not on the VM itself.
- Ports published by Docker bypass `ufw`/`firewalld`, so do not rely on them for lab isolation.

---

## 8. Everyday commands

### Containerlab

```bash
sudo containerlab deploy -t lab/baseline.clab.yml                # start the lab
sudo containerlab inspect -a                                     # list running labs
sudo containerlab destroy -t lab/baseline.clab.yml --cleanup     # stop and remove the lab
```

### Docker

```bash
docker ps                                  # running containers
docker ps -a                               # all containers, including stopped
docker images                              # downloaded images
docker exec -it <container> sh             # open a shell inside a container
docker logs <container>                    # read a container's logs
docker stats --no-stream                   # CPU and memory snapshot
docker build -t lab-api:latest .           # build an image from a Dockerfile
docker pull <image>:<tag>                  # download an image
docker compose up -d                       # start a Compose file in the background
docker compose down                        # stop it
```

Containerlab names containers `clab-<labname>-<node>`, for example `clab-baseline-router`.

### Network checks

```bash
docker exec clab-baseline-router nft -f /lab/router-nft.conf     # apply router ACL rules
docker exec clab-baseline-router nft list ruleset                # show active rules
nmap -sV <target>                                                # scan a target (lab only)
sudo tcpdump -i <interface> -w capture.pcap                      # capture traffic
```

### Measurements

```bash
hey -z 30s <url>                           # 30-second load test
docker stats --no-stream                   # CPU snapshot (repeat 10 times)
```

### SPIRE

```bash
./spire-server run -config identity/server.conf &
./spire-server token generate -spiffeID spiffe://labzerotrust.local/agent/api
./spire-agent run -config identity/agent.conf -joinToken <token> &
./spire-server entry create -spiffeID spiffe://labzerotrust.local/service/api \
  -parentID spiffe://labzerotrust.local/agent/api -selector unix:uid:1000
./spire-agent api fetch x509 -socketPath /tmp/agent.sock
./spire-server entry delete -entryID <id>                        # revoke an identity
```

SPIRE and Envoy configs change between versions. Treat these as a starting point and check the official docs.

---

## 9. Safety and ethics

The attack tools (nmap, SSH pivots, chisel, scapy, sniffing) are used **only inside the isolated lab network**. Never run them against a school network, a home network, or any machine that is not one of your containers.

---

## 10. Team and roles

| Role | Owner | Backup |
|---|---|---|
| Lead / architect / integration | | |
| Network A (topology, bridges, addressing) | | |
| Network B (baseline services, nftables, default-deny) | | |
| Identity A (SPIRE, entries, revocation) | | |
| Identity B (Envoy, mTLS, RBAC by SPIFFE ID) | | |
| Attacker / red team | | |
| Metrology + report | | |
| (8th member: to be assigned) | | |

---

## 11. Schedule

| Dates | Goal |
|---|---|
| Nov 10-12 | Roles, repo, VMs, hello-world lab; identity pair starts the SPIRE/Envoy prototype |
| Nov 12-16 | Design report (**due Nov 16**); prototype continues |
| Nov 17-19 | Baseline lab built; attack scripts written; **decision checkpoint Nov 19** |
| Nov 20-22 | "Before" measurements; SPIRE + Envoy deployed on the real topology |
| Nov 23-25 | Identity-based rules, default-deny, attacks replayed |
| Nov 26-27 | "After" measurements, revocation test, Wireshark capture; **feature freeze Nov 27** |
| Nov 28-30 | Final report, dashboards, demo rehearsal, repo cleanup; **delivery Nov 30** |

**Priorities if time runs short** (most to least important):

1. Baseline lab, a pivot that succeeds, traffic readable in Wireshark.
2. Working mTLS with SPIRE + Envoy, the same attack failing, a blast-radius table.
3. Revocation with measured delay, latency and CPU measurements.
4. Grafana dashboards and AI detection (a fixed threshold is enough).

---

## 12. Resources

- NIST SP 800-207, Zero Trust Architecture: https://csrc.nist.gov/pubs/sp/800/207/final
- SPIFFE / SPIRE: https://spiffe.io
- SPIRE tutorials: https://github.com/spiffe/spire-tutorials
- SPIRE examples: https://github.com/spiffe/spire-examples
- Containerlab: https://containerlab.dev (FRR example: https://containerlab.dev/lab-examples/frr01)
- Docker Engine on Ubuntu: https://docs.docker.com/engine/install/ubuntu/
- Envoy: https://www.envoyproxy.io
- MITRE ATT&CK, Lateral Movement: https://attack.mitre.org/tactics/TA0008/

## 13. When something breaks

1. Read the full error message.
2. Search the official documentation, for the **correct version**.
3. Ask in the group chat, pasting the exact error and the command you ran.
4. Write down what you learned: a design choice goes in `docs/decisions.md`, a command you needed goes in `docs/history.md`. Nobody should lose the same time twice
