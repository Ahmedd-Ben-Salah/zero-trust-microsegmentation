# Architecture (DRAFT v0.1)

> Status: **proposal by the lead, open for comments.** Anything marked **TBD** or listed in section 9 still needs a decision. Once the team agrees, update this file and record the decision in `docs/decisions.md`.

## 1. Goal of the lab

One small company network, built twice:

1. **Baseline:** four zones separated by a router with static, subnet-based ACLs. No encryption.
2. **Zero-Trust:** the same network, with SPIRE identities, Envoy sidecars doing mTLS, identity-based RBAC, and a default-deny router.

The same scripted attacks run against both, and we compare the results (blast radius, attack success rate, mTLS overhead, revocation time).

## 2. Topology (baseline)

The network has **one router and four zones** (FRONT, APP, DATA, MGMT), as in chapter 5 of the design report. Each zone is its own subnet, and the router has one interface in each.

**Router.** It has four interfaces: `10.0.1.1` (eth1, front), `10.0.2.1` (eth2, app), `10.0.3.1` (eth3, data) and `10.0.9.1` (eth4, mgmt). It forwards traffic between segments and applies the nftables ACLs. Nothing can move from one segment to another without passing through it.

**Front segment (`10.0.1.0/24`).** It holds two machines:

- `ws`, the attacker's foothold, at `10.0.1.10`.
- `nginx`, the nginx reverse proxy, at `10.0.1.20`.

Both are on the same subnet, so they can talk to each other directly without going through the router.

**App segment (`10.0.2.0/24`).** It holds one machine: `api`, the API service, at `10.0.2.10`.

**Data segment (`10.0.3.0/24`).** It holds one machine: `db`, the PostgreSQL database, at `10.0.3.10`.

**MGMT segment (`10.0.9.0/24`).** Reserved for the SPIRE Server (`.10`), Prometheus/Grafana (`.20`) and the AI agent (`.30`). In the baseline only `monitoring` (`.20`) exists.

**Legitimate traffic path.** A user request reaches `nginx`. `nginx` sends it to `api` through the router, and `api` queries `db` through the router. So the normal chain is front, then app, then db, and the router sits between every pair.

**Why the workstation matters.** The workstation is inside the front segment. The ACLs trust the front *subnet*, not the individual machine, so the workstation inherits everything the front segment is allowed to do. That is the premise of the project.

## 3. Nodes and addressing

| Node | Role | Segment | IP | Notes |
|---|---|---|---|---|
| router | Forwards and filters between segments | all | 10.0.1.1, 10.0.2.1, 10.0.3.1, 10.0.9.1 | IP forwarding on; nftables ACLs |
| ws | Attacker foothold (workstation) | front | 10.0.1.10 | nmap, socat, ssh, sshpass, tcpdump |
| nginx | Reverse proxy | front | 10.0.1.20 | Public-facing service |
| api | API service + SSH | app | 10.0.2.10 | Talks to the database; SSH `admin`/`admin` (lab only) |
| db | PostgreSQL | data | 10.0.3.10 | Critical asset |
| monitoring | Prometheus/Grafana placeholder | mgmt | 10.0.9.20 | Scrapes metrics (F8) |

Every host uses its segment's router address (`.1`) as its default gateway.

## 4. Flow matrix (baseline ACLs)

Same numbering as table 5.2 of the design report. ACLs work on **subnets**, not on individual machines. That is exactly what the project demonstrates.

| # | Source | Destination | Port | Decision | Why |
|---|---|---|---|---|---|
| F1 | workstation | nginx | 80 | allow | Same segment, legitimate client traffic (does not cross the router) |
| F2 | nginx | API | 8080 | allow | The proxy forwards to the API |
| F3 | any front host | API | 8080 | allow | Weakness: rule written for the whole subnet |
| F4 | front subnet | API | 22 | allow | Weakness: admin SSH left open "for convenience" |
| F5 | API | PostgreSQL | 5432 | allow | The API reads the database |
| F6 | front subnet | PostgreSQL | any | deny | The perimeter promise: database unreachable from front |
| F7 | PostgreSQL | any | any (new) | deny | The data zone never initiates connections |
| F8 | monitoring (10.0.9.20) | services | any | allow | Prometheus scrape; ports narrowed once metrology fixes them |

Everything else is refused. Replies to allowed connections pass (`ct state established,related accept`). `lab/test-flows.sh` checks each row.

**Consequence worth stating in the report:** the workstation lives in the front subnet, so F3 and F4 apply to it too. It can reach the API and SSH on `api` without being the `nginx` service. From `api`, F5 gives it a path to PostgreSQL.

## 5. Planned attack path (baseline)

1. **Recon:** `nmap` from the workstation across `10.0.1.0/24`, `10.0.2.0/24`, `10.0.3.0/24`.
2. **Foothold on app:** SSH to `api` (a lab-only weak credential, see D1).
3. **Pivot:** SSH tunnel or `chisel` from `api` to `db:5432`; connect to PostgreSQL from the workstation through the tunnel.
4. **Sniff:** `tcpdump` on `api` captures app-to-db traffic; open in Wireshark, readable in plaintext.

Expected baseline result: scan finds services, pivot reaches the database, traffic is readable. Implemented as `attacks/recon.sh` (S1), `attacks/pivot.sh` (S2+S3) and `attacks/sniff.sh` (S4); results in `metrics/` and `docs/baseline_findings.md`.

## 6. Zero-Trust target (phase 2)

- **SPIRE** (trust domain `labzerotrust.local`) issues short-lived SVIDs to each service.
- Planned SPIFFE IDs:

| Service | SPIFFE ID |
|---|---|
| nginx (proxy) | `spiffe://labzerotrust.local/service/proxy` |
| api | `spiffe://labzerotrust.local/service/api` |
| db | `spiffe://labzerotrust.local/service/db` |
| ws | none (an unregistered workload gets no identity) |

- **Envoy sidecars** terminate and originate mTLS using certificates fetched from SPIRE via SDS.
- **RBAC rules** on each Envoy listener allow only the expected caller SPIFFE IDs (`proxy` to `api`, `api` to `db`).
- **Router:** policy changes to default-deny, allowing only the Envoy mTLS ports (TBD, proposal: 8443 for the API, 5433 for the database).
- **Expected result:** the workstation has no valid identity, so scans find only mTLS ports, the pivot fails at the TLS handshake, and captured traffic is encrypted.
- **Revocation:** deleting a registration entry stops new SVIDs from being issued; an already-issued SVID stays valid until its TTL expires. We measure revocation time at several TTLs (30 s, 120 s, 300 s).

## 7. Container images

**Exact versions live in `dependencies.md`**, which is the single source of truth. This table only says which image each node uses, so the two files cannot drift apart.

Rule: exact tags only (never `latest`, never a moving tag like `stable` or a partial version), each verified with `docker pull`.

| Node / tool | Image | Notes |
|---|---|---|
| nginx | `nginx` | Official image |
| db | `postgres` | Official image, stable release only |
| api | custom image (Dockerfile in `lab/`) | Python base; add an SSH server for the pivot path (D1) |
| router | minimal Linux image + nftables (e.g. Alpine) | See decision D2 |
| ws | custom image (Dockerfile in `lab/`) | nmap, socat, netcat, chisel, tcpdump, scapy |
| SPIRE server / agent | `ghcr.io/spiffe/spire-server`, `ghcr.io/spiffe/spire-agent` | Same version for both |
| Envoy | `envoyproxy/envoy` | A release tag (`vX.Y.Z`), not a dev or tools build |
| Prometheus | `prom/prometheus` | |
| Grafana | `grafana/grafana` | |

Host-side tools (Ubuntu, Docker Engine, Containerlab) are recorded in `dependencies.md` as well.

## 8. Mapping to the four measurements

| Measurement | Baseline source | Zero-Trust source |
|---|---|---|
| Blast radius | Script tries every host:port pair from the workstation (`metrics/blast_before.json`) | Same script (`metrics/blast_after.json`) |
| Attack success rate | `attacks/recon.sh`, `pivot.sh`, `sniff.sh` | Same scripts |
| mTLS overhead | `hey` against front, `docker stats` | Same, through Envoy |
| Revocation time | n/a | `identity/revoke.sh` + timed retry loop at several TTLs |

The flow matrix in section 4 is the reference list of host:port pairs for the blast-radius script.

## 9. Open decisions

| ID | Question | Proposal | Owner | Status |
|---|---|---|---|---|
| D1 | How does the attacker get from the workstation to `api`? | SSH on `api` with the weak lab credential `admin`/`admin`, allowed by F4 | Lead + Red team | Done |
| D2 | Does the router need FRRouting? | No: three directly connected subnets only need static routing and nftables. Use FRR only if the team wants dynamic routing. | Network A/B | Open |
| D3 | **Management network isolation.** Containerlab creates a management bridge (observed on the lead's VM: `172.20.20.0/24`) and attaches containers to it. If the workstation can reach `db` over it, the router ACLs are bypassed and the experiment is invalid. | Check the Containerlab docs for how to disable or isolate the management network for lab nodes, and verify with a test that `ws` cannot reach `db` except through the router. | Network A/B | Done: `network-mode: none`, checked by `test-flows.sh` |
| D4 | Where is traffic sniffed? | `tcpdump` on `api` (sees app-to-db) | Red team + Metrology | Open |
| D5 | Envoy mTLS ports | 8443 (API), 5433 (database) | Identity A/B | Open |
| D6 | SPIRE node attestation and selectors | Use per-service selectors (for example distinct UIDs or Docker labels), not the same `unix:uid` for every service | Identity A/B | Open |

## 10. Change log

| Date | Change | Author |
|---|---|---|
| 2026-11-13 | First draft | Lead |
| 2026-11-13 | Lab subnets moved from 10.0.x.0/24 to 10.10.x.0/24 (10.0.2.0/24 is the VirtualBox NAT network on the VM); image versions moved to `dependencies.md` | Lead |
| 2026-11-20 | Baseline aligned exactly with the design report (chapter 5): back to `10.0.x.0/24`, MGMT zone, node names `ws`/`nginx`/`api`, flow matrix F1–F8, SSH on the API, `counter drop` | Ahmed |
| 2026-11-20 | Attack scenarios S1–S4 scripted (`attacks/`), baseline findings recorded | Ahmed |
