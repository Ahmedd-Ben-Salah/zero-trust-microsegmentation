#!/bin/bash
# usage: ./identity/revoke-bench.sh <TTL_en_secondes> [N]
# Mesure N fois le delai de revocation. Le TTL doit deja etre regle dans identity/spire-server.conf.
TTL=${1:?usage: $0 <ttl> [N]}
N=${2:-10}
OUT=metrics/revocation_${TTL}s.csv
mkdir -p metrics
echo "essai,secondes" > $OUT
S=clab-zerotrust-spire-server

for i in $(seq 1 $N); do
  echo "=== essai $i/$N (TTL ${TTL}s)"
  ./lab/zerotrust-up.sh >/dev/null 2>&1 || { echo "echec du deploiement"; exit 1; }
  sleep 10
  ID=$(docker exec $S /opt/spire/bin/spire-server entry show -spiffeID spiffe://labzerotrust.local/service/api | awk '/Entry ID/{print $4}')
  if ! docker exec clab-zerotrust-ws curl -s -m 5 http://10.0.1.20/items | grep -q keyboard; then
    echo "le chemin ne marche pas avant la revocation, essai ignore"; continue
  fi
  T0=$(date +%s)
  docker exec $S /opt/spire/bin/spire-server entry delete -entryID $ID >/dev/null
  while docker exec clab-zerotrust-ws curl -s -m 5 http://10.0.1.20/items | grep -q keyboard; do sleep 1; done
  D=$(( $(date +%s) - T0 ))
  echo "$i,$D" >> $OUT
  echo "revocation: ${D}s"
done

python3 - << PY
import csv, statistics as st
v = [int(r['secondes']) for r in csv.DictReader(open('$OUT'))]
if len(v) > 1:
    print('TTL ${TTL}s: n=%d moyenne=%.1f s variance=%.1f ecart-type=%.1f min=%d max=%d' % (len(v), st.mean(v), st.variance(v), st.stdev(v), min(v), max(v)))
else:
    print('pas assez de mesures:', v)
PY
