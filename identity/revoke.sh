#!/bin/bash
# usage: ./identity/revoke.sh   (mesure le délai entre la suppression de l'entry api et le blocage)
S=clab-zerotrust-spire-server
ID=$(docker exec $S /opt/spire/bin/spire-server entry show -spiffeID spiffe://labzerotrust.local/service/api | awk '/Entry ID/{print $4}')
echo "entry: $ID"
docker exec clab-zerotrust-ws curl -s -m 5 http://10.0.1.20/items | grep -q keyboard || { echo "le chemin ne marche pas avant la revocation"; exit 1; }
T0=$(date +%s)
docker exec $S /opt/spire/bin/spire-server entry delete -entryID $ID
while docker exec clab-zerotrust-ws curl -s -m 5 http://10.0.1.20/items | grep -q keyboard; do sleep 1; done
echo "REVOCATION: $(( $(date +%s) - T0 )) secondes"
