#!/bin/bash
# usage: ./scripts/add-agent.sh <db|nginx|ws|api>
set -e
SVC=$1
ID=$SVC
[ "$SVC" = "nginx" ] && ID=proxy
[ -z "$SVC" ] && { echo "usage: $0 <service>"; exit 1; }
SERVER=clab-zerotrust-spire-server
SPIRE=/opt/spire/bin/spire-server
TD=spiffe://labzerotrust.local

mkdir -p /tmp/zt-sockets/$SVC
docker rm -f zt-agent-$SVC 2>/dev/null || true

TOKEN=$(docker exec $SERVER $SPIRE token generate -spiffeID $TD/agent/$ID | awk '{print $2}')
echo "token: $TOKEN"

docker run -d --name zt-agent-$SVC \
  --network container:clab-zerotrust-$SVC \
  --pid container:clab-zerotrust-$SVC \
  -v "$PWD/identity/spire-agent-api.conf:/opt/spire/conf/agent/agent.conf:ro" \
  -v /tmp/zt-sockets/$SVC:/run/spire/sockets \
  ghcr.io/spiffe/spire-agent:1.15.4 \
  -config /opt/spire/conf/agent/agent.conf -joinToken "$TOKEN"

sleep 3
docker logs zt-agent-$SVC 2>&1 | grep -E "attestation|error" | tail -3

docker exec $SERVER $SPIRE entry create \
  -parentID $TD/spire/agent/join_token/$TOKEN \
  -spiffeID $TD/service/$ID \
  -selector unix:uid:0

for i in $(seq 1 15); do
  if docker exec zt-agent-$SVC /opt/spire/bin/spire-agent api fetch x509 \
       -socketPath /run/spire/sockets/agent.sock 2>/dev/null; then
    exit 0
  fi
  sleep 2
done
echo "no identity issued after 30s, check: docker logs zt-agent-$SVC"
exit 1
