#!/usr/bin/env bash
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"

for s in recon pivot sniff; do
  echo "============================================================"
  bash "$HERE/${s}.sh" || echo "[$s] exited non-zero"
  echo
done
