#!/usr/bin/env bash
#
# demo.sh - run the full project demo in order, for showing the professor.
#
# Follows the "quick tour" (section 8) of docs/GUIDE_DE_TEST.md / the test guide:
#   1. build images
#   2. baseline lab + test-flows.sh          (expect: 17 passed)
#   3. attacks/run-all.sh                    (pivot succeeds, traffic readable)
#   4. zero-trust lab + zt-check.sh          (everything blocked)
#   5. attacks/run-all.sh in "after" mode    (pivot fails, traffic encrypted)
#   6. DDoS demo on the baseline (run-ddos.sh)
#   7. load-balancing lab + test-lb.sh
#   8. AI agent: test_agent.py, then a replay
#
# Usage:
#   ./scripts/demo.sh            interactive: pauses between steps (good for a live demo)
#   ./scripts/demo.sh --auto     no pauses, just runs straight through
#   ./scripts/demo.sh --from 4   start at a given step (1-8), e.g. to retry after a fix
#   ./scripts/demo.sh --only 2   run a single step
#
# Everything printed is also saved to demo-<timestamp>.log.
#
# This script only calls the project's own scripts in the documented order and
# checks their exit codes / expected output; it does not reimplement any of them.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1   # repo root, assuming this script lives in scripts/

LOGFILE="demo-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOGFILE") 2>&1

MODE="interactive"
FROM=1
ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --auto) MODE="auto" ;;
    --from) FROM="$2"; shift ;;
    --only) ONLY="$2"; shift ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
BOLD=$(tput bold 2>/dev/null || true)
RESET=$(tput sgr0 2>/dev/null || true)
GREEN=$(tput setaf 2 2>/dev/null || true)
RED=$(tput setaf 1 2>/dev/null || true)
YELLOW=$(tput setaf 3 2>/dev/null || true)

STEP_OK=0
STEP_FAIL=0
declare -a RESULTS=()

header() {
  echo
  echo "${BOLD}======================================================================${RESET}"
  echo "${BOLD} $*${RESET}"
  echo "${BOLD}======================================================================${RESET}"
}

pause() {
  [ "$MODE" = "auto" ] && return
  echo
  read -rp "${YELLOW}-- press Enter to continue (or Ctrl+C to stop) --${RESET} " _
}

ok()   { echo "${GREEN}[OK]${RESET} $*";   STEP_OK=$((STEP_OK + 1)); }
bad()  { echo "${RED}[FAIL]${RESET} $*";   STEP_FAIL=$((STEP_FAIL + 1)); }
note() { echo "${YELLOW}[NOTE]${RESET} $*"; }

# require <path>: fail loudly and skip the step if a file the demo depends on is missing.
require() {
  for f in "$@"; do
    if [ ! -e "$f" ]; then
      bad "missing file: $f (is your branch up to date? try: git pull)"
      return 1
    fi
  done
  return 0
}

run_step() {  # run_step <number> <title> <function>
  local n="$1" title="$2" fn="$3"
  if [ "$ONLY" -ne 0 ] && [ "$n" -ne "$ONLY" ]; then return; fi
  if [ "$ONLY" -eq 0 ] && [ "$n" -lt "$FROM" ]; then return; fi
  header "Step $n: $title"
  local before=$STEP_FAIL
  "$fn"
  if [ "$STEP_FAIL" -gt "$before" ]; then
    RESULTS+=("${RED}FAIL${RESET}  Step $n: $title")
  else
    RESULTS+=("${GREEN}OK${RESET}    Step $n: $title")
  fi
  pause
}

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

step1_build() {
  require lab/images/base/Dockerfile lab/images/api/Dockerfile || return
  if docker build -t lab-base:0.1 lab/images/base && docker build -t lab-api:0.1 lab/images/api; then
    ok "lab-base:0.1 and lab-api:0.1 built"
  else
    bad "image build failed"
  fi
}

step2_baseline() {
  require lab/baseline.clab.yml lab/test-flows.sh || return
  sudo containerlab deploy -t lab/baseline.clab.yml || { bad "containerlab deploy failed"; return; }
  echo "Waiting for PostgreSQL to start..."
  sleep 10
  local out
  out="$(./lab/test-flows.sh 2>&1)"
  echo "$out"
  if echo "$out" | grep -qE '^[0-9]+ passed, 0 failed'; then
    ok "flow matrix: $(echo "$out" | grep -E '^[0-9]+ passed')"
  else
    bad "test-flows.sh did not report 0 failed"
  fi
}

step3_attacks_before() {
  require attacks/run-all.sh || return
  if ./attacks/run-all.sh; then
    ok "attacks/run-all.sh finished (check metrics/ for the pivot and sniff results)"
    note "expected: the pivot succeeds and the sniffed SQL traffic is in clear text"
  else
    bad "attacks/run-all.sh exited with an error"
  fi
}

step4_zerotrust_up() {
  require lab/zerotrust-up.sh scripts/zt-check.sh || return
  sudo containerlab destroy -t lab/baseline.clab.yml --cleanup >/dev/null 2>&1
  if sudo ./lab/zerotrust-up.sh; then
    ok "Zero-Trust lab deployed (SPIRE, identities, Envoy sidecars)"
  else
    bad "zerotrust-up.sh failed"
    return
  fi
  local out
  out="$(./scripts/zt-check.sh 2>&1)"
  echo "$out"
  if echo "$out" | grep -qE '^[0-9]+ passed, 0 failed'; then
    ok "zt-check.sh: $(echo "$out" | grep -E '^[0-9]+ passed')"
  else
    bad "zt-check.sh did not report '... passed, 0 failed' (see output above)"
  fi
}

step5_attacks_after() {
  require attacks/run-all.sh || return
  if PHASE=after LAB_PREFIX=clab-zerotrust- ./attacks/run-all.sh; then
    ok "attacks/run-all.sh (after) finished"
    note "expected: the pivot fails and the capture is unreadable TLS"
  else
    bad "attacks/run-all.sh (after) exited with an error"
  fi
}

step6_ddos() {
  require attacks/run-ddos.sh || return
  sudo containerlab destroy -t lab/zerotrust.clab.yml --cleanup >/dev/null 2>&1
  sudo containerlab deploy -t lab/baseline.clab.yml || { bad "containerlab deploy (baseline) failed"; return; }
  sleep 10
  if LAB_PREFIX=clab-baseline- ./attacks/run-ddos.sh; then
    ok "run-ddos.sh finished (see output above for latency and dropped-packet numbers)"
  else
    bad "run-ddos.sh exited with an error"
  fi
}

step7_loadbalance() {
  require lab/loadbalance.clab.yml lab/test-lb.sh || return
  sudo containerlab destroy -t lab/baseline.clab.yml --cleanup >/dev/null 2>&1
  sudo containerlab deploy -t lab/loadbalance.clab.yml || { bad "containerlab deploy (loadbalance) failed"; return; }
  sleep 10
  local out
  out="$(./lab/test-lb.sh 2>&1)"
  echo "$out"
  if echo "$out" | grep -qi "confirm"; then
    ok "load balancing confirmed (see split above)"
  else
    bad "test-lb.sh did not confirm a split (see output above)"
  fi
}

step8_ai() {
  require ai/test_agent.py ai/agent.py ai/data/attack-ddos.csv || return
  if python3 ai/test_agent.py; then
    ok "ai/test_agent.py finished (check detection rate / false positives above)"
  else
    bad "ai/test_agent.py exited with an error"
  fi
  echo
  note "Replaying a recorded DDoS trace through the agent:"
  python3 ai/agent.py --source replay --trace ai/data/attack-ddos.csv --limit 5
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
header "Zero-Trust micro-segmentation: full demo"
echo "Mode: $MODE   |   Log: $LOGFILE"
[ "$MODE" = "interactive" ] && echo "Each step pauses before the next; press Ctrl+C any time to stop."
pause

run_step 1 "Build the Docker images"                step1_build
run_step 2 "Baseline lab + flow matrix"             step2_baseline
run_step 3 "Attacks against the baseline"           step3_attacks_before
run_step 4 "Zero-Trust lab + policy checks"         step4_zerotrust_up
run_step 5 "Attacks replayed (after)"               step5_attacks_after
run_step 6 "DDoS hardening demo"                    step6_ddos
run_step 7 "Load-balancing lab"                     step7_loadbalance
run_step 8 "Anomaly-detection agent"                step8_ai

header "Summary"
for r in "${RESULTS[@]}"; do echo -e "$r"; done
echo
echo "Total: ${GREEN}$STEP_OK OK${RESET}, ${RED}$STEP_FAIL FAIL${RESET}"
echo "Full log: $LOGFILE"

[ "$STEP_FAIL" -eq 0 ]
