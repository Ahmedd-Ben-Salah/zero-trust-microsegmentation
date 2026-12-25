# Dependencies and versions

This file is the **single source of truth** for every version the lab depends on. If you change a version, update it here and add a line to `docs/decisions.md`.

Versions below were chosen on **2026-11-13** from each project's current release page.

`scripts/setup.sh` installs and checks everything listed in this file. The version block at the top of that script must match this file: change both together.

Rules:

- **Exact versions only.** No `latest`, no moving tags like `stable`, no partial versions like `13.1`.
- **Stable releases only.** No release candidates (`rc`), dev builds or `tools-dev` images.
- A version counts as **verified** only after `docker pull <image>:<tag>` succeeds on your machine.

---

## 1. Host environment

Each member records their own values here (or in a comment on the pull request).

| Component             | Version                                   | How to check                                                                                |
| --------------------- | ----------------------------------------- | ------------------------------------------------------------------------------------------- |
| Ubuntu                | 26.04.1 LTS (lead)                        | `lsb_release -ds`                                                                           |
| VM software           | Mostly Any                                | VirtualBox's default NAT network is `10.0.2.0/24`; the lab reuses it safely because lab nodes have no route to the VM's networks |
| Docker Engine         | 29.9.3 (lead)                             | `docker --version`                                                                          |
| Docker Compose plugin | v5.7.1                                    | `docker compose version`                                                                    |
| Containerlab          | pinned `0.83.0` (installed by `setup.sh`) | `containerlab version`                                                                      |
| Git                   | 2.53.0 (lead)                             | `git --version`                                                                             |
| Python                | 3.14.3 (lead)                             | `python3 --version`                                                                         |
| nmap                  | 7.98 (lead)                               | `nmap --version \| head -1`                                                                 |
| tcpdump               | 4.99.6 (lead)                             | `tcpdump --version 2>&1 \| head -1`                                                         |
| nftables              | 1.1.6 (lead)                              | `nft --version`                                                                             |
| Wireshark             | 4.6.4 (lead)                              | `wireshark --version \| head -1`                                                            |
| GitHub CLI (gh)       | 2.46.0 (lead)                             | `gh --version`                                                                              |

Capture them all at once:

```bash
{
  echo "Ubuntu: $(lsb_release -ds)"
  docker --version
  docker compose version
  containerlab version
  git --version
  python3 --version
  nmap --version | head -1
  tcpdump --version 2>&1 | head -1
  nft --version
  wireshark --version | head -1
} 2>&1
```

Network ranges already in use on the lead's VM (do not reuse them for the lab):

| Range | Used by |
|---|---|
| `10.0.2.0/24` | VM's own NAT network |
| `172.17.0.0/16` | default Docker bridge |
| `172.20.20.0/24` | Containerlab management network |

Lab subnets: `10.0.1.0/24` (front), `10.0.2.0/24` (app), `10.0.3.0/24` (data).

---

## 2. Container images

| Image                         | Used for                                      | Tag                  | Status          | Why this version                                                                                                                                                                                                     |
| ----------------------------- | --------------------------------------------- | -------------------- | --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `alpine`                      | Router, hello-world lab, possibly workstation | `3.24.4`             | Verified (lead) | Exact version                                                                                                                                                                                                        |
| `nginx`                       | front                                         | `1.31.8-alpine3.24`  | Verified (lead) | Exact version. 1.31.x is nginx's *mainline* branch (newest features); the *stable* branch is 1.30.x. Mainline is fine for this lab.                                                                                  |
| `python`                      | app (API base image)                          | `3.11.18-alpine3.23` | Verified (lead) | Exact version. Alpine 3.23 here vs 3.24 elsewhere: acceptable.                                                                                                                                                       |
| `postgres`                    | db                                            | `18.7-alpine3.24`    | Pull to confirm | PostgreSQL 14 reached end of life on 2026-11-12, and 19 is still a release candidate. 18 is the newest stable major. 18.7 was released on 2026-11-12, so if the tag is not on Docker Hub yet, use `18.6-alpine3.24`. |
| `envoyproxy/envoy`            | Envoy sidecars                                | `v1.40.2`            | Pull to confirm | Latest Envoy release (2026-10-27). Release tags start with `v`.                                                                                                                                                      |
| `prom/prometheus`             | Metrics                                       | `v3.5.5`             | Pull to confirm | The 3.5 line is Prometheus's long-term-support line; newer 3.x releases exist but are not needed. Tags start with `v`.                                                                                               |
| `grafana/grafana`             | Dashboards                                    | `13.1.4`             | Pull to confirm | Exact version of the 13.1 line you were already using. The default image is fine; the `-slim` variant is not needed.                                                                                                 |
| `ghcr.io/spiffe/spire-server` | SPIRE server                                  | `1.15.4`             | Pull to confirm | Latest SPIRE release. Tags have no leading `v`. If `1.15.4` is missing, use `1.15.2`.                                                                                                                                |
| `ghcr.io/spiffe/spire-agent`  | SPIRE agent                                   | `1.15.4`             | Pull to confirm | **Must match the server version.**                                                                                                                                                                                   |

Custom images built by the team (pin their base image in the Dockerfile `FROM` line, and tag your own builds with a version, never `latest`):

| Image | Based on | Tag | Contents |
|---|---|---|---|
| `lab-workstation` | `alpine:3.24.4` (proposal) | `0.1` | nmap, netcat, socat, tcpdump, chisel, scapy |
| `lab-api` | `python:3.11.18-alpine3.23` | `0.1` | The API, plus an SSH server for the pivot path (decision D1) |

---

## 3. Pull everything

One command per image, with a result line for each:

```bash
for img in \
  alpine:3.24.4 \
  nginx:1.31.8-alpine3.24 \
  python:3.11.18-alpine3.23 \
  envoyproxy/envoy:v1.40.2 \
  prom/prometheus:v3.5.5 \
  grafana/grafana:13.1.4 \
  ghcr.io/spiffe/spire-server:1.15.4 \
  ghcr.io/spiffe/spire-agent:1.15.4
do
  docker pull "$img" > /dev/null 2>&1 && echo "OK      $img" || echo "FAILED  $img"
done

# postgres with a fallback, because 18.7 is brand new
docker pull postgres:18.7-alpine3.24 > /dev/null 2>&1 \
  && echo "OK      postgres:18.7-alpine3.24" \
  || { docker pull postgres:18.6-alpine3.24 > /dev/null 2>&1 \
       && echo "OK      postgres:18.6-alpine3.24 (fallback: update the table above)" \
       || echo "FAILED  postgres"; }
```

If a line says `FAILED`, check the exact tag on the image's Docker Hub or GitHub page, fix it in the table above, and re-run.

To check that a single tag exists without downloading it:

```bash
docker manifest inspect <image>:<tag> > /dev/null && echo "exists"
```

Optional, the strictest pin (an exact content fingerprint that cannot change):

```bash
docker image inspect <image>:<tag> --format '{{index .RepoDigests 0}}'
```

---

## 4. Tools outside apt

Not installed by `apt`, so pinned and recorded here.

| Tool | Used for | Version | Where it runs |
|---|---|---|---|
| `hey` | Load testing (latency) | `0.1.4` (apt) | Measurement host (the VM or the workstation container) |
| `chisel` | Pivot / tunnelling | `1.11.5` | Workstation and app containers |
| `scapy` | Custom packets | `2.8.0` | Workstation container |

### hey 0.1.4

`0.1.4` is the latest tagged release, and Ubuntu 24.04 and 26.04 both ship it in the `universe` repository. `setup.sh` installs it with apt:

```bash
sudo apt-get install -y hey
dpkg-query -W -f='${Version}\n' hey      # should start with 0.1.4
```

(The download link that most tutorials use for a prebuilt binary, on `hey-release.s3.us-east-2.amazonaws.com`, now returns 403, so don't rely on it.)

### chisel 1.11.5

Chisel's `1.12.0` is still a release candidate, so use `1.11.5`. Check that the download exists before relying on it:

```bash
curl -fsIL https://github.com/jpillora/chisel/releases/download/v1.11.5/chisel_1.11.5_linux_amd64.gz | head -1
```

A `200` means it exists. Install and verify:

```bash
curl -fsSL https://github.com/jpillora/chisel/releases/download/v1.11.5/chisel_1.11.5_linux_amd64.gz | gunzip > chisel
chmod +x chisel
./chisel --version                 # should print 1.11.5
```

### scapy 2.8.0

Install inside a virtual environment (recent Ubuntu blocks system-wide `pip install`):

```bash
python3 -m venv .venv
. .venv/bin/activate
pip install scapy==2.8.0
pip show scapy | grep ^Version
```

For the workstation image, put `scapy==2.8.0` in a `requirements.txt` next to the Dockerfile.

## 5. Change rules

1. Change a version only through a pull request.
2. After changing a version, re-pull and re-test the lab, and note the change in `docs/decisions.md`.
3. SPIRE and Envoy configuration formats change between versions: when you bump either, check the official docs for that version before reusing old configs.
4. Everyone's host table in section 1 should be filled in before the first integration check.
