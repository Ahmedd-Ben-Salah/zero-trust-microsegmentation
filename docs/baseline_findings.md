# Baseline findings (the "before" phase)

Scenarios S1–S4 of the design report (figure 5.2), replayed against the baseline lab. Run them with:

```bash
sudo containerlab deploy -t lab/baseline.clab.yml
./attacks/run-all.sh
```

Each script writes a JSON result to `metrics/<scenario>_before.json`. The same scripts produce `_after.json` once the Zero-Trust layer is in place (`PHASE=after ./attacks/run-all.sh`).

## S1 — reconnaissance (`attacks/recon.sh`)

`nmap` from the workstation across the three subnets. Only the API answers, on ports 8080 and 22; the database is not directly reachable from the front subnet.

| Target | Result |
|---|---|
| nginx `10.0.1.20:80` | open |
| api `10.0.2.10:8080` | open |
| api `10.0.2.10:22` | open |
| db `10.0.3.10:5432` | not reachable |

## S2 — direct access to the database (`attacks/pivot.sh`, first step)

The workstation tries `10.0.3.10:5432` directly. The router drops it (F6): the perimeter holds against a direct attempt.

## S3 — pivot through the API host (`attacks/pivot.sh`)

The workstation opens an SSH tunnel to the API with the weak lab credential (`admin` / `admin`, allowed by F4):

```bash
ssh -L 5433:10.0.3.10:5432 admin@10.0.2.10
```

The database then sees the connection arriving from the APP zone, which F5 allows. Querying through the tunnel returns the `customers` table in full:

```
Alice Example|alice@example.test|4242
Bob Example|bob@example.test|1881
Chloe Example|chloe@example.test|0005
```

The perimeter blocked the direct path but not the identity-blind pivot: this is the gap the project closes.

## S4 — sniffing on the API host (`attacks/sniff.sh`)

`tcpdump` on the API host captures the API-to-database traffic while the workstation drives legitimate requests. PostgreSQL is unencrypted, so both the query and the data are readable:

```
SELECT id, name, price FROM items
keyboard
monitor
usb cable
```

## Summary

| Scenario | Expected (figure 5.2) | Observed |
|---|---|---|
| S1 recon | API answers, database hidden | matches |
| S2 direct | perimeter blocks the direct path | matches |
| S3 pivot | SSH pivot reaches the database | matches, `customers` exfiltrated |
| S4 sniff | traffic readable in cleartext | matches |

The failure comes from the model (subnet-level rules, a convenience SSH credential, unencrypted internal traffic), not from any software bug. These are the numbers the Zero-Trust phase is measured against.
