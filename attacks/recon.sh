#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/common.sh"

WS=ws

echo "S1 - reconnaissance (recon.sh), phase ${PHASE}"
echo "Scanning the three subnets from the workstation (${WS})."
echo

in_node "$WS" nmap -Pn -n --open --host-timeout 15s -p 22,80,5432,8080 \
  10.0.1.20 10.0.2.10 10.0.3.10

echo
echo "Reachability from the workstation:"

declare -A TARGET=(
  ["nginx 10.0.1.20:80"]="nginx 10.0.1.20 80"
  ["api 10.0.2.10:8080"]="api 10.0.2.10 8080"
  ["api 10.0.2.10:22"]="api 10.0.2.10 22"
  ["db 10.0.3.10:5432"]="db 10.0.3.10 5432"
)

OPEN=()
CLOSED=()
for label in "nginx 10.0.1.20:80" "api 10.0.2.10:8080" "api 10.0.2.10:22" "db 10.0.3.10:5432"; do
  read -r _ ip port <<<"${TARGET[$label]}"
  if reachable "$WS" "$ip" "$port"; then
    echo "  OPEN   $label"
    OPEN+=("$label")
  else
    echo "  closed $label"
    CLOSED+=("$label")
  fi
done

DB_BLOCKED=true
reachable "$WS" 10.0.3.10 5432 && DB_BLOCKED=false

echo
if $DB_BLOCKED; then
  echo "Expected baseline result: the API answers on 8080 and 22, the database is not directly reachable."
else
  echo "Unexpected: the database is directly reachable from the workstation."
fi

open_json=""
for o in "${OPEN[@]}"; do open_json="${open_json:+$open_json, }\"$(json_escape "$o")\""; done

write_metric "{
  \"scenario\": \"S1\",
  \"name\": \"reconnaissance\",
  \"phase\": \"${PHASE}\",
  \"from\": \"workstation\",
  \"open\": [${open_json}],
  \"database_directly_reachable\": $([ "$DB_BLOCKED" = true ] && echo false || echo true),
  \"success\": $([ ${#OPEN[@]} -ge 1 ] && echo true || echo false)
}" "recon_${PHASE}.json"
