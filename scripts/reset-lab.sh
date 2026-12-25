#!/usr/bin/env bash
#
# reset-lab.sh - destroy any lab topology that might still be running.
# Safe to run even if nothing is deployed. Useful before/after demo.sh,
# or if a run was interrupted midway.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

for t in lab/baseline.clab.yml lab/zerotrust.clab.yml lab/loadbalance.clab.yml; do
  if [ -f "$t" ]; then
    echo "==> destroying $t (if deployed)"
    sudo containerlab destroy -t "$t" --cleanup >/dev/null 2>&1
  fi
done

echo "==> remaining clab-* containers:"
docker ps -a --filter "name=clab-" --format '  {{.Names}}  ({{.Status}})'
echo "(if any are listed above, remove them by hand with: docker rm -f <name>)"
