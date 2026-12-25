# Command history

The commands used to build the project so far, in the order you would run them to reproduce it, with what each one does. Run everything from the repository root unless a step says otherwise. Exact versions are in `dependencies.md`; the reasons behind the choices are in `decisions.md`.

---

## 1. Create the repository (the lead, once)

```bash
gh auth login                      # log in to GitHub from the VM (a one-time code is confirmed in a browser)
gh auth status                     # check that the login worked

git config --global user.name "Your Name"          # who your commits are from
git config --global user.email "you@example.com"

gh repo create zero-trust-microsegmentation --private --clone --add-readme
cd zero-trust-microsegmentation    # creates the repo on GitHub, adds a README and clones it here

mkdir lab attacks identity ai metrics docs scripts
touch lab/.gitkeep attacks/.gitkeep identity/.gitkeep ai/.gitkeep metrics/.gitkeep
                                   # the project folders; Git does not track empty folders, so each gets a placeholder file
```

A `.gitignore` keeps secrets and generated files out of the repository:

```bash
cat > .gitignore << 'EOT'
*.key
*.pem
*.crt
*join_token*
.env
clab-*/
*.bak
__pycache__/
.venv/
.DS_Store
.vscode/
EOT
```

First commit, and inviting the team:

```bash
git add .
git commit -m "Initial structure: folders, gitignore, README"
git push origin main                                  # publish it

gh api -X PUT repos/<owner>/zero-trust-microsegmentation/collaborators/<username>
                                   # invite one teammate (repeat for each); they accept by e-mail
```

---

## 2. Set up a machine (every member)

```bash
gh repo clone <owner>/zero-trust-microsegmentation    # get the repository (after accepting the invitation)
cd zero-trust-microsegmentation
chmod +x scripts/setup.sh                             # make the script executable
./scripts/setup.sh 2>&1 | tee setup.log               # install everything, then check it; also saves a log
```

What `setup.sh` does, in order:

1. **Preflight:** refuses to run as root, checks the Ubuntu version and CPU type.
2. **apt packages:** git, python3 (with pip and venv), jq, nmap, tcpdump, nftables, socat, netcat, wireshark, gh, hey.
3. **Docker Engine:** adds Docker's official apt repository and installs Engine, the Compose plugin and Buildx; adds you to the `docker` group.
4. **Containerlab:** installs the pinned version.
5. **Docker images:** pulls every image listed in `dependencies.md`.
6. **chisel and scapy:** downloads chisel, and installs scapy into a virtual environment at `~/.venvs/zt-lab`.
7. **Checks:** every tool and version, the Docker service, the images, and a smoke test that deploys and removes a two-node Containerlab lab.

```bash
./scripts/setup.sh --check                  # run only the checks (use after logging out and back in)
SKIP_LAB_TEST=1 ./scripts/setup.sh --check  # same, without the Containerlab smoke test
```

After the first run, **log out and back in** so the `docker` group takes effect. Then `docker run hello-world` works without `sudo`.

### Hello-world lab (proves Docker and Containerlab work together)

```bash
cat > /tmp/hello.clab.yml <<'EOT'
name: hello
topology:
  nodes:
    n1: {kind: linux, image: alpine:3.24.4}
    n2: {kind: linux, image: alpine:3.24.4}
  links:
    - endpoints: ["n1:eth1", "n2:eth1"]
EOT

sudo containerlab deploy -t /tmp/hello.clab.yml                # start two containers joined by one virtual cable
docker exec clab-hello-n1 ip addr add 10.99.0.1/24 dev eth1    # give each end an address
docker exec clab-hello-n2 ip addr add 10.99.0.2/24 dev eth1
docker exec clab-hello-n1 ping -c 3 10.99.0.2                  # three replies = it works
sudo containerlab destroy -t /tmp/hello.clab.yml --cleanup     # remove everything
```

---

## 3. Build the images

```bash
docker build -t lab-base:0.1 lab/images/base
docker build -t lab-api:0.1 lab/images/api
```

- `lab-base` is Alpine Linux plus the network tools (`ip`, `nft`, `tcpdump`, `nmap`, `socat`, `nc`, `curl`). The router, the switch and the workstation use it.
- `lab-api` is the small Python API, with its PostgreSQL driver installed.
- `-t name:tag` names the image. Rebuild after changing a Dockerfile or `app.py`.

---

## 4. Deploy the lab

```bash
sudo containerlab deploy -t lab/baseline.clab.yml
sleep 10
```

Containerlab reads the topology file and:

1. starts seven containers (`router`, `sw-front`, `nginx`, `ws`, `api`, `db`, `monitoring`) without any management network;
2. connects them with virtual cables;
3. runs each node's `exec:` commands: addresses, routes, the switch bridge, and on the router, IP forwarding and `nft -f /lab/router-nft.conf` to load the firewall rules.

The `sleep` gives PostgreSQL time to create its database from `lab/db/init.sql` on the first start. The table Containerlab prints shows `N/A` for addresses; that is expected, because there is no management network.

---

## 5. Check that it works

```bash
./lab/test-flows.sh
```

It tries every flow of the flow matrix from the right node and prints PASS or FAIL for each: 4 flows that must work, 7 that must be refused, the absence of any path around the router, and a real HTTP request through front, app and db. The last line should be:

```
17 passed, 0 failed
```

`SKIP_E2E=1 ./lab/test-flows.sh` skips the HTTP request.

---

## 6. Look around

```bash
W=clab-baseline-ws        # shortcut for the attacker node's container name

docker exec $W curl -s http://10.0.1.20/health      # the website answers; the API behind it is healthy
docker exec $W curl -s http://10.0.1.20/items       # request travels front -> app -> db and returns three products
docker exec $W nc -zv -w 3 10.0.3.10 5432           # try to reach the database: refused, as designed
docker exec $W nmap -Pn -p 22,80,5432,8080 10.0.1.20 10.0.2.10 10.0.3.10
```

- `curl -s` downloads a URL quietly. `nc -zv -w 3` tests whether a TCP port accepts connections (3-second limit).
- `nmap` scans ports. `-Pn` skips the ping step, because the router refuses pings between segments. Expect port 80 open on `nginx`, port 8080 open on `api`, and port 5432 on `db` reported as filtered.

```bash
docker exec clab-baseline-router nft list ruleset    # the active firewall rules, with a counter of refused packets
docker exec clab-baseline-api ip -4 addr             # the addresses of one node
docker logs clab-baseline-db 2>&1 | tail -5          # the last lines of a node's output
docker exec -it clab-baseline-ws sh         # open a shell inside a node (type exit to leave)
sudo containerlab inspect -a                         # list the running labs
```

---

## 7. Change something and redeploy

```bash
docker exec clab-baseline-router nft -f /lab/router-nft.conf
```

Reloads the firewall rules in the running router after you edit `lab/router-nft.conf`. No redeploy needed.

For any other change (the topology, `app.py`, a Dockerfile, the nginx config, the database script):

```bash
sudo containerlab destroy -t lab/baseline.clab.yml --cleanup     # remove the running lab
docker build -t lab-api:0.1 lab/images/api                       # only if the API or its Dockerfile changed
sudo containerlab deploy -t lab/baseline.clab.yml                # start it again from scratch
```

---

## 7b. Replay the attack scenarios (S1–S4)

```bash
./attacks/run-all.sh
```

Reproduces figure 5.2 of the design report against the running baseline:

- `recon.sh` (S1): `nmap` from the workstation across the three subnets; only the API answers (8080, 22), the database is not directly reachable.
- `pivot.sh` (S2 + S3): the direct `workstation -> db:5432` attempt is dropped (F6); then an SSH tunnel through the API host with the weak lab credential (`ssh -L 5433:10.0.3.10:5432 admin@10.0.2.10`, F4) reaches PostgreSQL and reads the `customers` table.
- `sniff.sh` (S4): `tcpdump` on the API host captures the API-to-database traffic while legitimate requests run; the query and the rows are readable because PostgreSQL is unencrypted.

Each script writes `metrics/<scenario>_before.json`. The results are written up in `docs/baseline_findings.md`. Phase 2 runs the same scripts with `PHASE=after`.

## 8. Tear down

```bash
sudo containerlab destroy -t lab/baseline.clab.yml --cleanup
```

Stops and removes all seven containers and the files Containerlab created for the lab.

---

## 9. Share your work with Git

```bash
git checkout main && git pull              # get everyone's latest changes
git checkout -b lab/baseline               # a new branch for your task (area/topic)
git status                                 # what changed
git add lab                                # stage the files you want to share
git commit -m "Baseline lab: router ACLs, real services, isolated management network"
git push -u origin lab/baseline            # publish the branch, then open a pull request on GitHub
```

Nobody pushes straight to `main`: work on a branch and open a pull request.
