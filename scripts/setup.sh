#!/usr/bin/env bash
#
# setup.sh - install and verify every dependency of the Zero-Trust lab.
#
# Target: Ubuntu 24.04 or 26.04 (amd64), run as a normal user with sudo rights.
#
#   ./setup.sh                          install everything, then run the checks
#   ./setup.sh --check                  run the checks only
#   SKIP_LAB_TEST=1 ./setup.sh --check  skip the Containerlab smoke test
#
# Safe to re-run: steps that are already done are skipped.
# The versions below must match dependencies.md.

set -uo pipefail

# ---------------------------------------------------------------------------
# Versions (keep in sync with dependencies.md)
# ---------------------------------------------------------------------------
CLAB_VERSION="0.83.0"        # Containerlab (a different installed version only warns)
CHISEL_VERSION="1.11.5"
SCAPY_VERSION="2.8.0"
NUMPY_VERSION="2.5.5"       # AI anomaly-detection agent (ai/detector.py)
HEY_VERSION="0.1.4"          # installed from the Ubuntu "hey" package (universe)
VENV_DIR="$HOME/.venvs/zt-lab"
ME="${USER:-$(id -un)}"

IMAGES=(
  "alpine:3.24.4"
  "nginx:1.31.8-alpine3.24"
  "python:3.11.18-alpine3.23"
  "envoyproxy/envoy:v1.40.2"
  "prom/prometheus:v3.5.5"
  "grafana/grafana:13.1.4"
  "ghcr.io/spiffe/spire-server:1.15.4"
  "ghcr.io/spiffe/spire-agent:1.15.4"
)
POSTGRES_IMAGE="postgres:18.7-alpine3.24"
POSTGRES_FALLBACK="postgres:18.6-alpine3.24"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
PASS=0
FAILS=0
WARNS=0
DOCKER=(docker)

step() { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
pass() { printf '  [ OK ]  %s\n' "$*"; PASS=$((PASS + 1)); }
warn() { printf '  [WARN]  %s\n' "$*"; WARNS=$((WARNS + 1)); }
fail() { printf '  [FAIL]  %s\n' "$*"; FAILS=$((FAILS + 1)); }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Use plain "docker" when the current session can talk to the daemon,
# otherwise fall back to "sudo docker" (right after installation, before
# the new docker group membership applies to this session).
detect_docker() {
  DOCKER=(docker)
  if have docker && ! docker info >/dev/null 2>&1; then
    DOCKER=(sudo docker)
  fi
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------
preflight() {
  step "Preflight"
  [ "$(id -u)" -ne 0 ] || die "Do not run as root. Run as your normal user; the script calls sudo when needed."
  [ -r /etc/os-release ] || die "Cannot read /etc/os-release."
  # shellcheck disable=SC1091
  . /etc/os-release
  [ "${ID:-}" = "ubuntu" ] || die "This script supports Ubuntu only (found: ${ID:-unknown})."
  case "${VERSION_ID:-}" in
    24.04|26.04) info "Ubuntu ${VERSION_ID}" ;;
    *) info "Ubuntu ${VERSION_ID:-?} is untested (24.04 and 26.04 are supported). Continuing." ;;
  esac
  [ "$(dpkg --print-architecture)" = "amd64" ] || die "This script supports amd64 only (found: $(dpkg --print-architecture))."
  have sudo || die "sudo is required."
  sudo -v || die "Could not get sudo rights."
  if [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" != "yes" ]; then
    info "Warning: the system clock is not synchronized. If apt complains about repositories"
    info "that are 'not valid yet', run: sudo timedatectl set-ntp true"
  fi
}

install_base() {
  step "System packages"
  sudo apt-get update -y \
    || die "apt update failed. Check the internet connection and the VM clock (timedatectl)."
  # Let non-root users capture packets with Wireshark/dumpcap.
  echo "wireshark-common wireshark-common/install-setuid boolean true" | sudo debconf-set-selections
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    ca-certificates curl gnupg git jq iproute2 iputils-ping \
    python3 python3-pip python3-venv \
    nmap tcpdump nftables socat netcat-openbsd \
    wireshark gh hey \
    || die "Could not install the base packages."
  if getent group wireshark >/dev/null 2>&1; then
    sudo usermod -aG wireshark "$ME"
  fi
  curl -fsS --max-time 15 -o /dev/null https://download.docker.com/linux/ubuntu/gpg \
    || die "Cannot reach download.docker.com. Check the internet connection."
}

install_docker() {
  step "Docker Engine"
  if have docker && docker --version >/dev/null 2>&1; then
    info "Already installed: $(docker --version)"
  else
    # Remove unofficial packages that conflict with Docker's own (only if present).
    local pkg
    for pkg in docker.io docker-compose docker-compose-v2 docker-doc podman-docker containerd runc; do
      if dpkg -s "$pkg" >/dev/null 2>&1; then
        sudo apt-get remove -y "$pkg" || die "Could not remove conflicting package $pkg."
      fi
    done

    sudo install -m 0755 -d /etc/apt/keyrings
    sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc \
      || die "Could not download Docker's signing key."
    sudo chmod a+r /etc/apt/keyrings/docker.asc

    local tmp codename arch
    # shellcheck disable=SC1091
    codename="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"
    arch="$(dpkg --print-architecture)"
    tmp="$(mktemp)"
    cat > "$tmp" <<DOCKER_SRC
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${codename}
Components: stable
Architectures: ${arch}
Signed-By: /etc/apt/keyrings/docker.asc
DOCKER_SRC
    sudo cp "$tmp" /etc/apt/sources.list.d/docker.sources
    rm -f "$tmp"
    sudo rm -f /etc/apt/sources.list.d/docker.list   # avoid a duplicate source entry

    sudo apt-get update -y || die "apt update failed after adding the Docker repository."
    apt-cache policy docker-ce | grep -q 'Candidate: [0-9]' \
      || die "apt cannot see docker-ce for '${codename}'. Check the output of: sudo apt-get update"
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
      docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
      || die "Docker installation failed."
  fi

  sudo systemctl enable --now docker >/dev/null 2>&1 || true
  if ! id -nG "$ME" | tr ' ' '\n' | grep -qx docker; then
    sudo usermod -aG docker "$ME"
    info "Added $ME to the docker group (takes effect after you log out and back in)."
  fi
}

install_containerlab() {
  step "Containerlab ${CLAB_VERSION}"
  if have containerlab; then
    local v
    v="$(containerlab version 2>/dev/null | grep -i 'version' | head -n1 | awk '{print $NF}')"
    info "Already installed: ${v:-unknown version}"
    if [ -n "$v" ] && [ "$v" != "$CLAB_VERSION" ]; then
      info "Pinned version is ${CLAB_VERSION}. Leaving the installed one as is."
    fi
    return
  fi
  bash -c "$(curl -fsSL https://get.containerlab.dev)" -- -v "$CLAB_VERSION" \
    || die "Containerlab installation failed."
}

pull_images() {
  step "Docker images"
  local img
  for img in "${IMAGES[@]}"; do
    if "${DOCKER[@]}" pull "$img" >/dev/null 2>&1; then
      info "pulled  $img"
    else
      info "FAILED  $img   (the check at the end will report it)"
    fi
  done
  if "${DOCKER[@]}" pull "$POSTGRES_IMAGE" >/dev/null 2>&1; then
    info "pulled  $POSTGRES_IMAGE"
  elif "${DOCKER[@]}" pull "$POSTGRES_FALLBACK" >/dev/null 2>&1; then
    info "pulled  $POSTGRES_FALLBACK   (fallback: update dependencies.md)"
  else
    info "FAILED  postgres   (the check at the end will report it)"
  fi
}

install_chisel() {
  step "chisel ${CHISEL_VERSION}"
  if have chisel && chisel --version 2>&1 | grep -q "$CHISEL_VERSION"; then
    info "Already installed: ${CHISEL_VERSION}"
    return
  fi
  local tmp url
  tmp="$(mktemp)"
  url="https://github.com/jpillora/chisel/releases/download/v${CHISEL_VERSION}/chisel_${CHISEL_VERSION}_linux_amd64.gz"
  curl -fsSL "$url" | gunzip > "$tmp" || die "Could not download chisel from $url"
  sudo install -m 0755 "$tmp" /usr/local/bin/chisel || die "Could not install chisel."
  rm -f "$tmp"
}

install_scapy() {
  step "scapy ${SCAPY_VERSION} (virtual environment: ${VENV_DIR})"
  if [ ! -x "$VENV_DIR/bin/python" ]; then
    mkdir -p "$(dirname "$VENV_DIR")"
    python3 -m venv "$VENV_DIR" || die "Could not create the virtual environment."
  fi
  "$VENV_DIR/bin/python" -m pip install --quiet "scapy==${SCAPY_VERSION}" \
    || die "Could not install scapy ${SCAPY_VERSION}."
  info "Activate it with: . ${VENV_DIR}/bin/activate"
}

install_numpy() {
  step "numpy ${NUMPY_VERSION} (for the AI agent, ai/)"
  if python3 -c "import numpy" >/dev/null 2>&1; then
    local nv
    nv="$(python3 -c "import numpy; print(numpy.__version__)" 2>/dev/null)"
    info "Already installed: ${nv:-unknown version}"
    return
  fi
  if pip install --break-system-packages --quiet "numpy==${NUMPY_VERSION}" 2>/dev/null \
     || pip install --quiet "numpy==${NUMPY_VERSION}" 2>/dev/null; then
    :
  elif pip install --break-system-packages --quiet numpy 2>/dev/null \
     || pip install --quiet numpy 2>/dev/null; then
    info "numpy ${NUMPY_VERSION} was not installable on this Python version; installed the latest compatible version instead. Record the actual version (see the check output) in dependencies.md."
  else
    die "Could not install numpy."
  fi
}

# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------
check_cmd() {   # check_cmd <name> <version command>
  local name="$1" vcmd="$2" out
  if have "$name"; then
    out="$(bash -c "$vcmd" 2>&1 | head -n1 | cut -c1-70)"
    pass "${name}: ${out}"
  else
    fail "${name} is not installed"
  fi
}

show_ver() {   # show_ver <label> <command name> <version command>
  local out="not installed"
  if have "$2"; then
    out="$(bash -c "$3" 2>&1 | head -n1)"
  fi
  printf '    %-15s %s\n' "$1" "$out"
}

check_image() {
  if "${DOCKER[@]}" image inspect "$1" >/dev/null 2>&1; then
    pass "image $1"
  else
    fail "image $1 is missing (docker pull $1)"
  fi
}

lab_smoke_test() {
  if [ "${SKIP_LAB_TEST:-0}" = "1" ]; then
    warn "Containerlab smoke test skipped (SKIP_LAB_TEST=1)"
    return
  fi
  if ! have containerlab; then
    fail "Containerlab smoke test: containerlab is not installed"
    return
  fi
  if ! "${DOCKER[@]}" image inspect alpine:3.24.4 >/dev/null 2>&1; then
    fail "Containerlab smoke test: image alpine:3.24.4 is missing"
    return
  fi

  local dir log
  dir="$(mktemp -d)"
  log="$dir/clab.log"
  cat > "$dir/check.clab.yml" <<'CLAB_YML'
name: ztcheck
topology:
  nodes:
    n1:
      kind: linux
      image: alpine:3.24.4
    n2:
      kind: linux
      image: alpine:3.24.4
  links:
    - endpoints: ["n1:eth1", "n2:eth1"]
CLAB_YML

  # shellcheck disable=SC2024  # $log is in a temp dir owned by the current user
  if ! sudo containerlab deploy -t "$dir/check.clab.yml" --reconfigure >"$log" 2>&1; then
    fail "Containerlab could not deploy a 2-node lab. Last lines:"
    tail -n 8 "$log" | sed 's/^/            /'
    sudo containerlab destroy -t "$dir/check.clab.yml" --cleanup >/dev/null 2>&1 || true
    sudo rm -rf "$dir"
    return
  fi

  "${DOCKER[@]}" exec clab-ztcheck-n1 ip addr add 10.99.99.1/24 dev eth1 >/dev/null 2>&1
  "${DOCKER[@]}" exec clab-ztcheck-n2 ip addr add 10.99.99.2/24 dev eth1 >/dev/null 2>&1
  "${DOCKER[@]}" exec clab-ztcheck-n1 ip link set eth1 up >/dev/null 2>&1
  "${DOCKER[@]}" exec clab-ztcheck-n2 ip link set eth1 up >/dev/null 2>&1
  if "${DOCKER[@]}" exec clab-ztcheck-n1 ping -c 2 -W 2 10.99.99.2 >/dev/null 2>&1; then
    pass "Containerlab smoke test: 2 nodes deployed and ping works"
  else
    fail "Containerlab smoke test: lab deployed but ping between nodes failed"
  fi

  sudo containerlab destroy -t "$dir/check.clab.yml" --cleanup >/dev/null 2>&1 || true
  sudo rm -rf "$dir"
}

run_checks() {
  PASS=0; FAILS=0; WARNS=0

  step "Check: command-line tools"
  check_cmd git     "git --version"
  check_cmd python3 "python3 --version"
  check_cmd curl    "curl --version"
  check_cmd jq      "jq --version"
  check_cmd nmap    "nmap --version | head -1"
  check_cmd tcpdump "tcpdump --version 2>&1 | head -1"
  check_cmd nft     "nft --version"
  check_cmd socat   "socat -V 2>&1 | sed -n 2p"
  check_cmd nc      "nc -h 2>&1 | head -1"
  check_cmd gh      "gh --version | head -1"
  if dpkg -s wireshark >/dev/null 2>&1; then
    pass "wireshark: $(dpkg-query -W -f='${Version}' wireshark)"
  else
    fail "wireshark is not installed"
  fi
  if have gh; then
    if gh auth status >/dev/null 2>&1; then
      pass "gh is logged in to GitHub"
    else
      warn "gh is not logged in yet: run 'gh auth login'"
    fi
  fi

  step "Check: Docker"
  if have docker; then
    pass "$(docker --version)"
    if systemctl is-active --quiet docker; then
      pass "docker service is running"
    else
      fail "docker service is not running (sudo systemctl start docker)"
    fi
    if docker compose version >/dev/null 2>&1; then
      pass "docker compose: $(docker compose version --short 2>/dev/null)"
    else
      fail "docker compose plugin is missing"
    fi
    if id -nG "$ME" | tr ' ' '\n' | grep -qx docker; then
      if id -nG | tr ' ' '\n' | grep -qx docker; then
        pass "docker group is active in this session (no sudo needed)"
      else
        warn "You are in the docker group, but this session predates it: log out and back in"
      fi
    else
      fail "$ME is not in the docker group (sudo usermod -aG docker \$USER, then log out and back in)"
    fi
    if "${DOCKER[@]}" run --rm alpine:3.24.4 true >/dev/null 2>&1; then
      pass "docker can run a container"
    else
      fail "docker could not run a test container (is the alpine image pulled?)"
    fi
  else
    fail "docker is not installed"
  fi

  step "Check: Containerlab"
  if have containerlab; then
    local v
    v="$(containerlab version 2>/dev/null | grep -i 'version' | head -n1 | awk '{print $NF}')"
    if [ "$v" = "$CLAB_VERSION" ]; then
      pass "containerlab ${v}"
    elif [ -n "$v" ]; then
      warn "containerlab ${v} installed (pinned version is ${CLAB_VERSION}); record it in dependencies.md"
    else
      warn "containerlab is installed but its version could not be read"
    fi
  else
    fail "containerlab is not installed"
  fi

  step "Check: tools outside apt"
  if have hey; then
    local hv
    hv="$(dpkg-query -W -f='${Version}' hey 2>/dev/null)"
    case "$hv" in
      "${HEY_VERSION}"*) pass "hey ${hv}" ;;
      "")                pass "hey installed (not from apt, version unknown)" ;;
      *)                 warn "hey ${hv} installed (pinned version is ${HEY_VERSION})" ;;
    esac
  else
    fail "hey is not installed (sudo apt-get install -y hey)"
  fi
  if have chisel; then
    if chisel --version 2>&1 | grep -q "$CHISEL_VERSION"; then
      pass "chisel ${CHISEL_VERSION}"
    else
      warn "chisel installed but version is not ${CHISEL_VERSION}: $(chisel --version 2>&1 | head -n1)"
    fi
  else
    fail "chisel is not installed"
  fi
  if [ -x "$VENV_DIR/bin/python" ]; then
    local sv
    sv="$("$VENV_DIR/bin/python" -m pip show scapy 2>/dev/null | awk '/^Version:/ {print $2}')"
    if [ "$sv" = "$SCAPY_VERSION" ]; then
      pass "scapy ${sv} (in ${VENV_DIR})"
    elif [ -n "$sv" ]; then
      warn "scapy ${sv} installed (pinned version is ${SCAPY_VERSION})"
    else
      fail "scapy is not installed in ${VENV_DIR}"
    fi
  else
    fail "virtual environment ${VENV_DIR} does not exist"
  fi
  if python3 -c "import numpy" >/dev/null 2>&1; then
    local nv2
    nv2="$(python3 -c "import numpy; print(numpy.__version__)" 2>/dev/null)"
    if [ "$nv2" = "$NUMPY_VERSION" ]; then
      pass "numpy ${nv2}"
    else
      warn "numpy ${nv2} installed (pinned version is ${NUMPY_VERSION}); update dependencies.md if this is expected on this Python version"
    fi
  else
    fail "numpy is not installed (needed by ai/detector.py)"
  fi

  step "Check: Docker images"
  local img
  for img in "${IMAGES[@]}"; do
    check_image "$img"
  done
  if "${DOCKER[@]}" image inspect "$POSTGRES_IMAGE" >/dev/null 2>&1; then
    pass "image $POSTGRES_IMAGE"
  elif "${DOCKER[@]}" image inspect "$POSTGRES_FALLBACK" >/dev/null 2>&1; then
    warn "postgres fallback image $POSTGRES_FALLBACK is present (update dependencies.md)"
  else
    fail "no postgres image ($POSTGRES_IMAGE or $POSTGRES_FALLBACK)"
  fi

  step "Check: network"
  if ! have ip; then
    warn "'ip' command not found: could not check for overlapping routes"
  elif ip -4 route show | grep -Eq '(^|[[:space:]])10\.10\.[123]\.'; then
    warn "A route on this machine overlaps the lab subnets 10.10.1-3.0/24"
  else
    pass "no route overlaps the lab subnets 10.10.1.0/24, 10.10.2.0/24, 10.10.3.0/24"
  fi

  step "Check: Containerlab smoke test"
  lab_smoke_test

  step "Versions to record in dependencies.md (section 1)"
  # shellcheck disable=SC1091
  printf '    %-15s %s\n' "Ubuntu:" "$(. /etc/os-release && echo "$PRETTY_NAME")"
  show_ver "Docker Engine:"  docker     "docker --version"
  show_ver "Compose plugin:" docker     "docker compose version --short"
  show_ver "Containerlab:"   containerlab "containerlab version | grep -i version | head -n1 | awk '{print \$NF}'"
  show_ver "Git:"            git        "git --version"
  show_ver "Python:"         python3    "python3 --version"
  show_ver "nmap:"           nmap       "nmap --version | head -n1"
  show_ver "tcpdump:"        tcpdump    "tcpdump --version 2>&1 | head -n1"
  show_ver "nftables:"       nft        "nft --version"
  if dpkg -s hey >/dev/null 2>&1; then
    printf '    %-15s %s\n' "hey:" "$(dpkg-query -W -f='${Version}' hey)"
  else
    printf '    %-15s %s\n' "hey:" "not installed"
  fi
  printf '    %-15s %s\n' "numpy:" "$(python3 -c 'import numpy; print(numpy.__version__)' 2>/dev/null || echo 'not installed')"
  if dpkg -s wireshark >/dev/null 2>&1; then
    printf '    %-15s %s\n' "Wireshark:" "$(dpkg-query -W -f='${Version}' wireshark)"
  else
    printf '    %-15s %s\n' "Wireshark:" "not installed"
  fi

  step "Summary"
  printf '    %d passed, %d warnings, %d failed\n' "$PASS" "$WARNS" "$FAILS"
  if [ "$FAILS" -eq 0 ]; then
    printf '\n    All required checks passed.\n'
    if [ "$WARNS" -gt 0 ]; then
      printf '    Read the [WARN] lines above (for example: log out and back in so the docker group applies).\n'
    fi
    return 0
  fi
  printf '\n    Some checks failed. Fix the [FAIL] lines above, then run: ./setup.sh --check\n'
  return 1
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
usage() {
  sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'
}

main() {
  case "${1:-}" in
    "" | --install)
      preflight
      install_base
      install_docker
      detect_docker
      install_containerlab
      pull_images
      install_chisel
      install_scapy
      install_numpy
      step "Installation finished. Running the checks"
      detect_docker
      run_checks
      ;;
    --check)
      detect_docker
      run_checks
      ;;
    -h | --help)
      usage
      ;;
    *)
      die "Unknown option: $1 (use --check or --help)"
      ;;
  esac
}

main "$@"
