#!/usr/bin/env bash
set -u
PREFIX="${LAB_PREFIX:-clab-loadbalance-}"
DOCK=(docker)
if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
  DOCK=(sudo docker)
fi
N="${N:-40}"

count() {
  "${DOCK[@]}" logs "${PREFIX}$1" 2>&1 | grep -c "GET /items"
}

echo "test de répartition de charge (test-lb.sh), ${N} requêtes vers nginx (10.0.1.20)"

if ! "${DOCK[@]}" exec "${PREFIX}ws" curl -s -o /dev/null -m 3 http://10.0.1.20/items; then
  echo "le service ne répond pas ; vérifier le déploiement de loadbalance.clab.yml"
  exit 1
fi

a0=$(count api)
b0=$(count api2)
for _ in $(seq 1 "$N"); do
  "${DOCK[@]}" exec "${PREFIX}ws" curl -s -o /dev/null -m 3 http://10.0.1.20/items
done
a1=$(count api)
b1=$(count api2)
da=$((a1 - a0))
db=$((b1 - b0))

echo "api  (10.0.2.10) a traité : ${da} requêtes"
echo "api2 (10.0.2.11) a traité : ${db} requêtes"
echo "total réparti : $((da + db)) / ${N}"
if [ "$da" -gt 0 ] && [ "$db" -gt 0 ]; then
  echo "répartition confirmée : les deux instances servent le trafic"
else
  echo "une seule instance a servi le trafic ; vérifier la configuration"
fi
