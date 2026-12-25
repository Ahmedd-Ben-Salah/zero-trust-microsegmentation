# Zero-Trust findings (the "after" phase)

The scenarios of `baseline_findings.md`, replayed against the Zero-Trust lab. Run them with:

```bash
./lab/zerotrust-up.sh
./scripts/zt-check.sh
PHASE=after ./attacks/run-all.sh
```

**Status of these numbers:** each attack result below comes from a single run. They are not yet the 10 repetitions the project requires.

## Test environment of the independent run (2026-11-28)

A second run was made on a separate machine at commit `749d523`, with the scripts as they were at that commit.

| Item | Value |
|---|---|
| OS | Kali GNU/Linux Rolling, kernel 6.19.14+kali-amd64 |
| Docker | 28.5.2 |
| Containerlab | 0.83.0 |
| RAM | 3881 MB |
| Deployment time | 35 s |
| `zt-check.sh` (12 checks at that commit) | 12 passed, 0 failed |

`scripts/setup.sh` targets Ubuntu only, so the tools were installed separately on Kali. The raw result files of this run are not in the repository yet.

## Attack scenarios, before and after

| Scenario | Before | After | Source |
|---|---|---|---|
| S1 recon: open among `80`, `8080`, `22`, `5432` | nginx:80, api:8080, api:22 | nginx:80 | `metrics/recon_*.json` |
| S2 direct access to the database | blocked | blocked | `metrics/pivot_*.json` |
| S3 SSH pivot | tunnel up, 3 rows stolen | no tunnel, 0 rows | `metrics/pivot_*.json` |
| S4 sniffing API to database | 76 packets, readable | 92 packets, no readable data | `metrics/sniff_*.json` |

The run of 2026-11-28 gave the same "after" results, including 92 packets.

**The workstation can still open a TCP connection to `api:8443`.** The recorded `recon_after.json` was produced before `recon.sh` scanned that port, so "only nginx is open" is true only for the four ports listed. A wider scan on 2026-11-28 connected to `api:8443`; the API then rejects the client because it has no certificate. This is what the router rules allow.

**What stops the pivot is the router.** Port 22 is no longer allowed from the front subnet, so the attack ends before any TLS handshake. The SSH server and the weak credential are still present in the API container.

## Identity checks (run of 2026-11-28)

| Test | Observation | Result |
|---|---|---|
| Registered identities | `service/proxy`, `service/api`, `service/db`; none for the workstation | as designed |
| No client certificate to `api:8443` | `fail_verify_no_cert` went from 1 to 2 | rejected |
| nginx's certificate to the database | handshake accepted, `rbac.denied` 0 to 1 | denied by RBAC |
| API's certificate to the database (control) | `rbac.allowed` 3 to 4, no new denial | allowed |

`curl` returned error 52 for both the denied and the allowed identity, so only the Envoy counters distinguish them.

## Revocation

Deleting the `api` registration entry stops new certificates; the one already issued keeps working. Delay until `GET /items` stopped returning data, with a certificate lifetime of 120 s:

| Run | Delay | Note |
|---|---|---|
| First run (2026-11-26/27) | 77 s | recorded in the command history |
| `metrics/revocation_120s.csv`, run 1 | 85 s | |
| `metrics/revocation_120s.csv`, run 2 | 95 s | |
| 2026-11-28 | 79 s | certificate had 78 s left when the entry was deleted |

**Reading:** revocation is not instant. In the run where the remaining lifetime was recorded, access stopped when the certificate expired, so the certificate lifetime bounds the delay. The distribution of delays is not established: there are too few runs, from two machines, and none at 30 s or 300 s.

## Known limits

- Every service uses the selector `unix:uid:0`: any root process in a service's container receives its identity.
- Join tokens with the memory key manager: an agent that restarts cannot attest again; rebuild the lab.
- Traffic is plain text on the loopback inside each container. The threat model is the network.
- The sniffing scenario captures on the API host as root, which assumes the attacker already has root there. The pivot account `admin` does not.
- The monitoring host may reach every service on every port (F8).

## Not measured yet

- Revocation: 10 runs each at 30, 120 and 300 s.
- mTLS overhead: latency and CPU, before and after.
- 10 repetitions of the attack scenarios, and the blast radius over every host:port pair.
