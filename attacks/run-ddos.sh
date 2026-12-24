#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

echo "============================================================"
echo "Flood without firewall rate limiting"
echo "============================================================"
bash "$ROOT/lab/router-ratelimit.sh" off
DEFENSE=off bash "$HERE/flood.sh"

echo
echo "============================================================"
echo "Flood with firewall rate limiting"
echo "============================================================"
bash "$ROOT/lab/router-ratelimit.sh" on
DEFENSE=on bash "$HERE/flood.sh"
bash "$ROOT/lab/router-ratelimit.sh" off

echo
echo "============================================================"
echo "Security triad (confidentiality, integrity, authentication)"
echo "============================================================"
bash "$HERE/triad.sh"
