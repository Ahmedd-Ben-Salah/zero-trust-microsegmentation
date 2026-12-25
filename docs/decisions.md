# Decisions

The main choices behind the project, and why we made them. If you change one, update this file in the same pull request.

## Working together

- **One private GitHub repo. Nobody pushes to `main`; every task gets its own branch and a pull request.** It keeps `main` working and leaves a review trail.
- **A GitHub Projects board tracks tasks, each with one owner and a date.** Everybody can see who is doing what and what is stuck.
- **The documentation is in English.** The setup instructions do not translate well.

## Environment

- **Each member runs their own Ubuntu VM (24.04 or 26.04; 4 vCPU, 8 GB RAM, 40 GB disk).** Everyone can test the lab without disturbing anyone else, and Docker supports both Ubuntu releases.
- **Docker Engine comes from Docker's official apt repository, not Docker Desktop.** Engine is what the lab needs on a Linux VM.
- **`scripts/setup.sh` installs and checks everything.** One command gives every machine the same tools, and the check run shows where a machine differs.

## Versions

- **Every Docker image is pinned to an exact, stable version.** No `latest`, no moving tags (`stable`, `13.1`), no release candidates. Two people pulling a month apart must get the same image. The list is in `dependencies.md`.
- **PostgreSQL 18.** PostgreSQL 14 reached end of life on 2026-11-12, and 19 is still a release candidate.
- **Envoy `v1.40.2`.** A normal release tag; the `tools-dev` builds are not the Envoy proxy.
- **nginx `1.31.8`.** It is nginx's mainline branch (the stable branch is 1.30.x), which is fine for a lab.
- **Prometheus `v3.5.5` and Grafana `13.1.4`.** Exact versions that exist on Docker Hub; newer releases bring nothing we need.
- **SPIRE `1.15.4`, the same version for server and agent.** They must match.
- **Containerlab `0.83.0`.** The version that passed the hello-world lab.
- **chisel `1.11.5`.** chisel 1.12.0 is still a release candidate.
- **scapy `2.8.0` in a Python virtual environment.** Recent Ubuntu refuses system-wide `pip install`.
- **hey `0.1.4` from the Ubuntu package.** The prebuilt-binary download most tutorials link to now returns an error, and apt provides the same version.

## Lab design

- **The lab matches the design report handed to the professor (chapter 5) exactly: four zones FRONT `10.0.1.0/24`, APP `10.0.2.0/24`, DATA `10.0.3.0/24`, MGMT `10.0.9.0/24`, node names `ws`, `nginx`, `api`, `db`, `monitoring` (listing 5.2, table 4.4).** The report cannot change, so the lab follows it. `10.0.2.0/24` is also VirtualBox's NAT network, but this does not clash: with `network-mode: none` the containers have no route to the VM's own networks, and the VM has no route into the lab.
- **The router is a plain Linux container with static routing and nftables, without FRRouting.** Three directly connected subnets do not need a routing protocol.
- **The front segment has a small switch (a Linux bridge in a container).** `nginx` and `ws` must share one subnet, and a plain cable only joins two things.
- **The attacker's `ws` sits inside the front segment.** The ACLs trust whole subnets, so it inherits everything the front segment is allowed to do. That is the weakness of the perimeter model, and the project is built to show it.
- **The router follows the flow matrix F1–F8 of the design report (chapter 5).** It drops everything by default and allows: the front subnet to the API on ports 8080 and 22 (F2, F3, F4), the API to the database on port 5432 (F5), and the monitoring host to everything (F8). Rules match the input interface as well as the addresses, as in the report's listing 5.1. Replies to allowed connections pass through connection tracking.
- **SSH on the API is open to the whole front subnet, with the weak credential `admin` / `admin` and TCP forwarding enabled.** These are the deliberate weaknesses of section 5.6: a convenience admin rule plus a weak password let the attacker pivot to the database without any software exploit. Lab only; the network has no outside access.
- **A fourth zone, MGMT (`10.0.9.0/24`), is part of the baseline.** The report places the SPIRE Server (`.10`), Prometheus/Grafana (`.20`) and the AI agent (`.30`) there. For now a single `monitoring` node at `.20` holds the place, linked directly to the router; a switch is added when a second MGMT host arrives.
- **Host numbers follow table 5.1: `ws` `10.0.1.10`, `nginx` `10.0.1.20`, `api` `10.0.2.10`, `db` `10.0.3.10`, `monitoring` `10.0.9.20`.**
- **Refused traffic is silently dropped (`counter drop`), as in listing 5.1 of the report.** Scans of refused ports wait for a timeout and report them as "filtered"; `test-flows.sh` uses a 2-second timeout per probe.
- **The nodes have no management network (`network-mode: none`).** Containerlab otherwise gives every container a second interface on a shared network. The workstation could reach the database through it without passing the router, and the ACLs would prove nothing. The consequence: Containerlab shows `N/A` for addresses, and we use `docker exec` to reach nodes.
- **The nftables rules are applied inside the router container, never on the VM.** Docker's documentation says firewall rules created with nft are not supported on a host running Docker.
- **A common `lab-base` image (Alpine plus network tools) serves the router, switch and workstation.** The real services use their official images, and the API has its own image.
- **The API is a small Python server using the pure-Python PostgreSQL driver `pg8000`.** It needs no compilers on Alpine. It offers `/health`, which needs no database, and `/items`, which reads from it.
- **The database holds fake data, including a `customers` table.** That table is what an attacker would be after. The `labuser`/`labpass` credentials are for the lab only.
- **`lab/test-flows.sh` checks the flow matrix.** It confirms that every allowed flow works, every other flow is refused, no path goes around the router, and a real request still reaches the database.

## Attacks and measurements

- **Attack tools: nmap, netcat/socat, SSH tunnels or chisel, scapy and tcpdump.** crackmapexec, NetExec and impacket are not used: they target Windows and Active Directory, and the lab is Linux containers.
- **Revocation means deleting the SPIRE registration entry.** An identity certificate already issued stays valid until it expires, so we measure revocation time at lifetimes of 30, 120 and 300 seconds. The report must not call revocation instant.
- **Every measurement is repeated 10 times and reported as mean and variance.** Single runs on a VM are noisy. Before and after runs use the same machine, and the machine's specs are recorded.
- **Scope priority if time runs short:** the baseline lab and a successful pivot first; then mTLS with SPIRE and Envoy and a failed pivot; then revocation and latency measurements; Grafana dashboards and AI detection last. A fixed alert threshold replaces the AI model if needed.
