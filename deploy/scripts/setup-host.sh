#!/usr/bin/env bash
# GCP VM metadata startup script — runs as root on first boot (and on each reboot).
# Idempotent: safe to re-run.
set -euo pipefail

LOG="/var/log/startup-script.log"
exec > >(tee -a "$LOG") 2>&1

echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] startup-script: begin"

# ── Docker Engine ────────────────────────────────────────────────────────────
if ! command -v docker &>/dev/null; then
  echo "Installing Docker Engine..."
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl gnupg lsb-release

  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg

  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
    https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" \
    > /etc/apt/sources.list.d/docker.list

  apt-get update -qq
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io \
    docker-buildx-plugin docker-compose-plugin
  echo "Docker Engine installed: $(docker --version)"
else
  echo "Docker Engine already installed: $(docker --version)"
fi

# ── Docker Compose plugin ────────────────────────────────────────────────────
if ! docker compose version &>/dev/null; then
  echo "Installing docker-compose-plugin..."
  apt-get install -y -qq docker-compose-plugin
fi
echo "Docker Compose: $(docker compose version)"

# ── Docker daemon enabled on boot ────────────────────────────────────────────
systemctl enable docker
systemctl start docker
echo "Docker daemon: enabled and running"

# ── ubuntu user in docker group ──────────────────────────────────────────────
if ! id -nG ubuntu 2>/dev/null | grep -qw docker; then
  usermod -aG docker ubuntu
  echo "Added ubuntu to docker group"
else
  echo "ubuntu already in docker group"
fi

# ── DataHub CLI ───────────────────────────────────────────────────────────────
# Host-side tool for ingestion recipes and `datahub check`/`datahub version`
# (https://github.com/datahub-project/datahub/blob/master/docs/quickstart.md).
# NOT `datahub docker quickstart` — this repo's DataHub stack is deployed via
# the pinned deploy/docker-compose/docker-compose.yml, not the CLI's bundled
# compose file (see specs/001-datahub-gcp-deploy/research.md, section 1).
#
# Pinned to Python 3.13 (not the OS default 3.14): acryl-datahub depends on
# pydantic -> pydantic-core, a Rust/PyO3 extension. PyO3 0.24.1 does not
# support CPython 3.14 (max 3.13), and there is no prebuilt 3.14 wheel for
# pydantic-core in acryl-datahub's allowed version range, so pip falls back
# to a from-source build that fails outright. 3.13 has prebuilt wheels.
DATAHUB_VENV=/opt/datahub-cli/.venv
if [[ ! -x "$DATAHUB_VENV/bin/datahub" ]]; then
  echo "Installing DataHub CLI (Python 3.13)..."
  apt-get install -y -qq python3.13 python3.13-venv
  mkdir -p /opt/datahub-cli
  python3.13 -m venv "$DATAHUB_VENV"
  "$DATAHUB_VENV/bin/pip" install --quiet --upgrade pip wheel setuptools
  "$DATAHUB_VENV/bin/pip" install --quiet --upgrade acryl-datahub
  ln -sf "$DATAHUB_VENV/bin/datahub" /usr/local/bin/datahub
  echo "DataHub CLI installed: $(datahub version)"
else
  echo "DataHub CLI already installed: $(datahub version)"
fi

# ── cloudflared (binary only) ────────────────────────────────────────────────
# The tunnel connection itself runs as the `cloudflared` container in
# deploy/docker-compose/docker-compose.yml (token-based, restart: always) —
# see specs/001-datahub-gcp-deploy/research.md, section 2, "Cloudflare Tunnel
# Integration Pattern". A host-level systemd tunnel was explicitly rejected
# there to keep everything in one compose file. This installs just the CLI
# binary so an operator can run `cloudflared tunnel login/create/list` etc.
# over SSH; it does not start a second tunnel daemon.
if ! command -v cloudflared &>/dev/null; then
  echo "Installing cloudflared CLI..."
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
    | gpg --yes --dearmor -o /usr/share/keyrings/cloudflare-main.gpg
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared $(lsb_release -cs) main" \
    > /etc/apt/sources.list.d/cloudflared.list
  apt-get update -qq
  apt-get install -y -qq cloudflared
  echo "cloudflared installed: $(cloudflared --version)"
else
  echo "cloudflared already installed: $(cloudflared --version)"
fi

# ── DataHub working directory ─────────────────────────────────────────────────
mkdir -p /app/datahub
chown -R ubuntu:ubuntu /app
echo "Working directory: /app/datahub (owner: ubuntu)"

# ── Post-install validation ──────────────────────────────────────────────────
# Fails loudly (set -e) before STARTUP_COMPLETE is logged, so deploy-stack.sh's
# serial-console grep for STARTUP_COMPLETE never fires on a broken host.
echo "Running post-install validation..."

validate() {
  local name="$1"; shift
  if "$@" &>/dev/null; then
    echo "  [OK]   $name"
  else
    echo "  [FAIL] $name — command was: $*"
    exit 1
  fi
}

validate "Docker Engine"              docker version
validate "Docker Compose plugin"      docker compose version
validate "Docker daemon active"       systemctl is-active --quiet docker
validate "ubuntu in docker group"     bash -c 'id -nG ubuntu | grep -qw docker'
validate "DataHub CLI (Python 3.13)"  /usr/local/bin/datahub version
validate "cloudflared CLI"            cloudflared --version
validate "DataHub working directory" test -d /app/datahub

echo "Post-install validation: all checks passed"

echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] startup-script: STARTUP_COMPLETE"
