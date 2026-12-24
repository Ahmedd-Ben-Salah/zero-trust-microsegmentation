#!/bin/bash
# usage: ./scripts/add-envoy.sh <db|nginx|api>
set -e
SVC=$1
[ -z "$SVC" ] && { echo "usage: $0 <db|nginx|api>"; exit 1; }
CFG=$SVC
[ "$SVC" = "nginx" ] && CFG=proxy

docker rm -f zt-envoy-$SVC 2>/dev/null || true
docker run -d --name zt-envoy-$SVC \
  --network container:clab-zerotrust-$SVC \
  --pid container:clab-zerotrust-$SVC \
  --entrypoint /usr/local/bin/envoy \
  -v "$PWD/identity/envoy/$CFG.yaml:/etc/envoy/envoy.yaml:ro" \
  -v /tmp/zt-sockets/$SVC:/run/spire/sockets \
  envoyproxy/envoy:v1.40.2 \
  -c /etc/envoy/envoy.yaml

for i in $(seq 1 15); do
  if docker exec clab-zerotrust-$SVC wget -qO- http://127.0.0.1:9901/ready 2>/dev/null | grep -q LIVE; then
    echo "envoy $SVC: LIVE"
    exit 0
  fi
  sleep 2
done
echo "envoy $SVC not ready, check: docker logs zt-envoy-$SVC"
exit 1
