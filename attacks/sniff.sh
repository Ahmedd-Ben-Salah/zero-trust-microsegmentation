#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/common.sh"

WS=ws
API=api
NGINX_IP=10.0.1.20
DB_IP=10.0.3.10
CAP=/tmp/appdb.pcap
DBPORT=5432
[ "$PHASE" = after ] && DBPORT=8443
SECONDS_CAP="${SECONDS_CAP:-8}"

echo "S4 - sniffing on the API host (sniff.sh), phase ${PHASE}"
echo "  capturing API <-> database traffic on ${API} for ${SECONDS_CAP}s"

in_node "$API" rm -f "$CAP" >/dev/null 2>&1 || true

in_node "$API" sh -c \
  "timeout ${SECONDS_CAP} tcpdump -i eth1 -s 0 -w ${CAP} 'tcp port ${DBPORT} and host ${DB_IP}' >/dev/null 2>&1" &
CAP_PID=$!

sleep 1
echo "  generating legitimate traffic: GET http://${NGINX_IP}/items through nginx and the API"
for _ in 1 2 3 4; do
  in_node "$WS" curl -s "http://${NGINX_IP}/items" >/dev/null 2>&1
  sleep 1
done

wait "$CAP_PID" 2>/dev/null || true

DUMP="$(in_node "$API" sh -c "tcpdump -r ${CAP} -A -n 2>/dev/null")"
HITS="$(printf '%s\n' "$DUMP" | grep -iaoE 'SELECT [a-z, ]*FROM [a-z]+|keyboard|monitor|usb cable' | sort -u)"

echo
if [ -n "$HITS" ]; then
  echo "  cleartext application data recovered from the capture:"
  printf '%s\n' "$HITS" | sed 's/^/    /'
  READABLE=true
else
  echo "  no readable application data found in the capture"
  READABLE=false
fi

PACKETS="$(printf '%s\n' "$DUMP" | grep -c '^[0-9]')"

echo
if $READABLE; then
  echo "Expected baseline result: the API-to-database traffic is unencrypted and readable."
fi

hits_json=""
while IFS= read -r h; do
  [ -z "$h" ] && continue
  hits_json="${hits_json:+$hits_json, }\"$(json_escape "$h")\""
done <<<"$HITS"

write_metric "{
  \"scenario\": \"S4\",
  \"name\": \"sniff\",
  \"phase\": \"${PHASE}\",
  \"captured_on\": \"api\",
  \"packets\": ${PACKETS:-0},
  \"cleartext_samples\": [${hits_json}],
  \"traffic_readable\": ${READABLE},
  \"success\": ${READABLE}
}" "sniff_${PHASE}.json"
