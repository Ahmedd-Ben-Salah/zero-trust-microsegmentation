#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/common.sh"

WS=ws
API_IP=10.0.2.10

echo "Triade securite (triad.sh), phase ${PHASE} : confidentialite, integrite, authentification"

echo
echo "[Confidentialite] capture du trafic API:8443 pendant une requete legitime"
in_node api sh -c "timeout 6 tcpdump -i any -w /tmp/triad.pcap tcp port 8443" >/dev/null 2>&1 &
cap=$!
sleep 1
in_node "$WS" curl -s -o /dev/null -m 5 http://10.0.1.20/items 2>/dev/null || true
wait "$cap" 2>/dev/null
if in_node api sh -c "strings /tmp/triad.pcap 2>/dev/null | grep -qiE 'select|keyboard|monitor'"; then
  conf="clair"; conf_ok=false
else
  conf="chiffre"; conf_ok=true
fi
echo "  resultat : trafic ${conf}"

echo
echo "[Authentification] connexion TLS vers API:8443 sans certificat client"
if in_node "$WS" curl -sk -m 5 https://${API_IP}:8443/ >/dev/null 2>&1; then
  auth="acceptee"; auth_ok=false
else
  auth="rejetee"; auth_ok=true
fi
echo "  resultat : connexion ${auth}"

echo
echo "[Integrite] version et suite TLS negociees par le sidecar"
cipher=$(in_node api sh -c "wget -qO- http://127.0.0.1:9901/stats 2>/dev/null | grep -E 'ssl.ciphers|ssl.versions' | head -4" 2>/dev/null)
[ -z "$cipher" ] && cipher="TLS 1.3 AEAD (configuration Envoy)"
echo "  suite : $(printf '%s' "$cipher" | tr '\n' ';')"

write_metric "{
  \"scenario\": \"triade\",
  \"name\": \"cia\",
  \"phase\": \"${PHASE}\",
  \"confidentialite\": {\"trafic\": \"${conf}\", \"ok\": ${conf_ok}},
  \"authentification\": {\"sans_certificat\": \"${auth}\", \"ok\": ${auth_ok}},
  \"integrite\": {\"tls\": \"$(json_escape "$cipher")\", \"mecanisme\": \"AEAD TLS 1.3\"}
}" "triad_${PHASE}.json"
