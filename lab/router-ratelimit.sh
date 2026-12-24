#!/usr/bin/env bash
set -u
PREFIX="${LAB_PREFIX:-clab-zerotrust-}"
ROUTER="${PREFIX}router"

EXEC=(docker exec -i)
if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
  EXEC=(sudo docker exec -i)
fi

action="${1:-on}"

case "$action" in
  on)
    "${EXEC[@]}" "$ROUTER" nft -f - <<'RULES'
table inet ddos {
    chain forward {
        type filter hook forward priority -10; policy accept;
        ip daddr 10.0.2.10 tcp dport 8080 ct state new meter ddos4 { ip saddr limit rate over 50/second burst 20 packets } counter drop
        ip daddr 10.0.2.10 tcp dport 8443 ct state new meter ddos6 { ip saddr limit rate over 50/second burst 20 packets } counter drop
    }
}
RULES
    echo "anti-DDoS rate limiting enabled on ${ROUTER}"
    ;;
  off)
    if "${EXEC[@]}" "$ROUTER" nft delete table inet ddos 2>/dev/null; then
      echo "anti-DDoS rate limiting disabled on ${ROUTER}"
    else
      echo "no anti-DDoS table to remove on ${ROUTER}"
    fi
    ;;
  status)
    "${EXEC[@]}" "$ROUTER" nft list table inet ddos 2>/dev/null || echo "inactive"
    ;;
  *)
    echo "usage: $0 on|off|status"
    exit 1
    ;;
esac
