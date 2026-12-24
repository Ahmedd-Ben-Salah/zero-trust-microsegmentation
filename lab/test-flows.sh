#!/usr/bin/env bash
#
# test-flows.sh - check every flow of the flow matrix against the running baseline lab.
#
#   ./lab/test-flows.sh
#
# Each line says what the flow matrix expects ("allow" or "deny"), what actually
# happened, and PASS or FAIL. Exit code 0 means every flow behaves as expected.

set -u

PREFIX="${LAB_PREFIX-clab-baseline-}"

# How to run a command inside a lab node. Default: "docker exec" (with sudo if needed).
if [ -n "${EXEC_CMD:-}" ]; then
  read -r -a EXEC <<<"$EXEC_CMD"
else
  EXEC=(docker)
  if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
    EXEC=(sudo docker)
  fi
  EXEC+=(exec)
fi

PASS=0
FAIL=0

in_node() {
  local node="$1"
  shift
  "${EXEC[@]}" "${PREFIX}${node}" "$@"
}

# probe <from> <ip> <port>: succeeds if a TCP connection can be opened.
probe() {
  in_node "$1" sh -c "nc -w 2 $2 $3 </dev/null" >/dev/null 2>&1
}

# check <allow|deny> <from> <ip> <port> <description>
check() {
  local want="$1" from="$2" ip="$3" port="$4" label="$5" got verdict
  if probe "$from" "$ip" "$port"; then got="allow"; else got="deny"; fi
  if [ "$got" = "$want" ]; then
    verdict="PASS"; PASS=$((PASS + 1))
  else
    verdict="FAIL"; FAIL=$((FAIL + 1))
  fi
  printf '%-5s expected %-5s got %-5s  %-11s -> %-13s %-5s  %s\n' \
    "$verdict" "$want" "$got" "$from" "$ip" "$port" "$label"
}

echo "Flows the ACLs must ALLOW"
check allow ws          10.0.1.20 80   "F1 visitor reaches nginx (same segment)"
check allow nginx       10.0.2.10 8080 "F2 nginx proxies to the API"
check allow ws          10.0.2.10 8080 "F3 any front host reaches the API (subnet rule)"
check allow ws          10.0.2.10 22   "F4 SSH to the API from the front subnet"
check allow nginx       10.0.2.10 22   "F4 SSH to the API from nginx"
check allow api         10.0.3.10 5432 "F5 API queries the database"
check allow monitoring  10.0.2.10 8080 "F8 monitoring reaches the API"
check allow monitoring  10.0.3.10 5432 "F8 monitoring reaches the database"

echo
echo "Flows the ACLs must DENY"
check deny  ws          10.0.3.10 5432 "F6 front subnet must not reach the database"
check deny  nginx       10.0.3.10 5432 "F6 nginx must not reach the database"
check deny  ws          10.0.3.10 22   "F6 no port of the database from front"
check deny  db          10.0.2.10 8080 "F7 database never opens connections (to app)"
check deny  db          10.0.1.20 80   "F7 database never opens connections (to front)"
check deny  ws          10.0.2.10 80   "only 8080 and 22 are open on the API"
check deny  api         10.0.1.20 80   "API must not open connections to front"

echo
echo "Management back door (Containerlab's eth0 network)"
check deny  ws          172.20.20.3 5432 "no path around the router"

if [ "${SKIP_E2E:-0}" != "1" ]; then
  echo
  echo "End to end"
  code="$(in_node ws curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://10.0.1.20/items 2>/dev/null)"
  if [ "$code" = "200" ]; then
    printf '%-5s GET http://10.0.1.20/items through nginx, api and db returned HTTP %s\n' "PASS" "$code"
    PASS=$((PASS + 1))
  else
    printf '%-5s GET http://10.0.1.20/items returned HTTP %s (expected 200)\n' "FAIL" "${code:-none}"
    FAIL=$((FAIL + 1))
  fi
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
