#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/common.sh"

WS=ws
ROUTER=router
FLOOD_IP="${FLOOD_IP:-10.0.2.10}"
FLOOD_PORT="${FLOOD_PORT:-8080}"
PROBE_URL="${PROBE_URL:-http://10.0.1.20/items}"
DURATION="${DURATION:-15}"
CONC="${CONC:-80}"
DEFENSE="${DEFENSE:-off}"

probe() {
  local total="$1" ok=0 sum=0 out code t
  for _ in $(seq 1 "$total"); do
    out=$(in_node "$WS" curl -s -o /dev/null -m 3 -w '%{http_code} %{time_total}' "$PROBE_URL" 2>/dev/null) || out="000 3"
    code="${out%% *}"
    t="${out##* }"
    [ "$code" = "200" ] && ok=$((ok + 1))
    sum=$(awk -v s="$sum" -v x="$t" 'BEGIN{print s + x}')
  done
  awk -v o="$ok" -v n="$total" -v s="$sum" 'BEGIN{printf "%d %d %.3f", o, n, (n ? s / n : 0)}'
}

echo "S5/S6 - flood (flood.sh), phase ${PHASE}, defense=${DEFENSE}, cible ${FLOOD_IP}:${FLOOD_PORT}"

read -r b_ok b_tot b_lat <<<"$(probe 20)"
echo "sans flood : ${b_ok}/${b_tot} ok, ${b_lat}s de moyenne"

echo "flood de ${FLOOD_IP}:${FLOOD_PORT} pendant ${DURATION}s ..."
end=$(( $(date +%s) + DURATION ))
pids=()
if in_node "$WS" sh -c 'command -v hping3 >/dev/null 2>&1'; then
  in_node "$WS" sh -c "timeout ${DURATION} hping3 -S -p ${FLOOD_PORT} --flood ${FLOOD_IP}" >/dev/null 2>&1 &
  pids+=($!)
  mode="syn flood (hping3)"
else
  for _ in $(seq 1 "$CONC"); do
    in_node "$WS" sh -c "while [ \$(date +%s) -lt ${end} ]; do curl -s -o /dev/null -m 1 http://${FLOOD_IP}:${FLOOD_PORT}/ ; done" >/dev/null 2>&1 &
    pids+=($!)
  done
  mode="flood de connexions HTTP (curl x${CONC})"
fi

sleep 2
read -r f_ok f_tot f_lat <<<"$(probe 20)"
echo "pendant le flood : ${f_ok}/${f_tot} ok, ${f_lat}s de moyenne"
wait "${pids[@]}" 2>/dev/null

avail=$(awk -v a="$f_ok" -v b="$f_tot" 'BEGIN{printf "%.0f", (b ? 100 * a / b : 0)}')
drops=$(in_node "$ROUTER" sh -c "nft list table inet ddos 2>/dev/null | grep -oE 'counter packets [0-9]+' | grep -oE '[0-9]+' | awk '{s+=\$1} END{print s+0}'" 2>/dev/null)
[ -z "$drops" ] && drops=0
echo "disponibilite legitime pendant le flood : ${avail}% ; paquets ecretes par le routeur : ${drops}"

write_metric "{
  \"scenario\": \"S5-S6\",
  \"name\": \"flood\",
  \"phase\": \"${PHASE}\",
  \"defense\": \"${DEFENSE}\",
  \"mode\": \"$(json_escape "$mode")\",
  \"target\": \"${FLOOD_IP}:${FLOOD_PORT}\",
  \"workers\": ${CONC},
  \"duration_s\": ${DURATION},
  \"baseline_ok\": ${b_ok},
  \"baseline_total\": ${b_tot},
  \"baseline_latency_s\": ${b_lat},
  \"flood_ok\": ${f_ok},
  \"flood_total\": ${f_tot},
  \"flood_latency_s\": ${f_lat},
  \"availability_percent\": ${avail},
  \"router_dropped_packets\": ${drops}
}" "flood_${DEFENSE}.json"
