#!/bin/bash
# Bring up the whole Zero-Trust lab: network, SPIRE server, agents, Envoy sidecars.
set -e
cd "$(dirname "$0")/.."
TOPO=lab/zerotrust.clab.yml
SERVER=clab-zerotrust-spire-server

echo "== cleaning previous run"
docker ps -aq --filter "name=^zt-" | xargs -r docker rm -f >/dev/null
sudo rm -rf /tmp/zt-sockets
sudo containerlab destroy -t $TOPO --cleanup >/dev/null 2>&1 || true

echo "== deploying topology"
sudo containerlab deploy -t $TOPO || true

sleep 3
echo "== network of spire-server (its image has no 'ip' tool)"
PID=$(docker inspect -f '{{.State.Pid}}' $SERVER)
sudo nsenter -t "$PID" -n ip link set eth1 up
sudo nsenter -t "$PID" -n ip addr add 10.0.9.10/24 dev eth1 2>/dev/null || true
sudo nsenter -t "$PID" -n ip route replace default via 10.0.9.1

echo "== waiting for the SPIRE server"
for i in $(seq 1 20); do
  docker exec $SERVER /opt/spire/bin/spire-server healthcheck >/dev/null 2>&1 && break
  sleep 2
done
docker exec $SERVER /opt/spire/bin/spire-server healthcheck

echo "== SPIRE agents (ws gets none: it must have no identity)"
for s in db api nginx; do ./scripts/add-agent.sh $s; done

echo "== Envoy sidecars"
for s in db api nginx; do ./scripts/add-envoy.sh $s; done

echo "== Monitoring (Prometheus & Grafana)"
./scripts/add-monitoring.sh

echo "Zero-Trust lab ready. Next: ./scripts/zt-check.sh"
