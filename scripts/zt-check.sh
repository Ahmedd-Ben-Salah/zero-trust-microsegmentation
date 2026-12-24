#!/bin/bash
# Zero-Trust checks. Every line must say PASS.
P=clab-zerotrust-
pass=0; fail=0
ex() { docker exec "${P}$1" "${@:2}"; }
check() {  # check "description" ok|fail command...
  local desc="$1" want="$2" got; shift 2
  if "$@" >/dev/null 2>&1; then got=ok; else got=fail; fi
  if [ "$got" = "$want" ]; then echo "PASS  $desc"; pass=$((pass+1))
  else echo "FAIL  $desc (expected $want, got $got)"; fail=$((fail+1)); fi
}

echo "--- sidecars and identities"
check "Envoy db is live"    ok sh -c "docker exec ${P}db  wget -qO- http://127.0.0.1:9901/ready | grep -q LIVE"
check "Envoy api is live"   ok sh -c "docker exec ${P}api wget -qO- http://127.0.0.1:9901/ready | grep -q LIVE"
check "Envoy nginx is live" ok sh -c "docker exec ${P}nginx wget -qO- http://127.0.0.1:9901/ready | grep -q LIVE"

echo "--- the legitimate path works (nginx -> Envoy -> api -> Envoy -> db)"
check "GET /items from the workstation returns data" ok sh -c "docker exec ${P}ws curl -s -m 10 http://10.0.1.20/items | grep -q keyboard"

echo "--- the workstation has no identity and no way around"
check "ws cannot reach api:8080 (plain HTTP)" fail ex ws nc -z -w 3 10.0.2.10 8080
check "ws cannot reach api:22 (SSH)"          fail ex ws nc -z -w 3 10.0.2.10 22
check "ws cannot reach db:5432"               fail ex ws nc -z -w 3 10.0.3.10 5432
check "ws cannot reach db:8443"               fail ex ws nc -z -w 3 10.0.3.10 8443
check "ws cannot reach the SPIRE server:8081" fail ex ws nc -z -w 3 10.0.9.10 8081
check "ws TLS to api:8443 is rejected (no certificate)" fail ex ws curl -sk -m 5 https://10.0.2.10:8443/

echo "--- services only have the Envoy door"
check "api cannot reach db:5432 directly"     fail ex api nc -z -w 3 10.0.3.10 5432
check "nginx cannot reach api:8080 directly"  fail ex nginx nc -z -w 3 10.0.2.10 8080

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
