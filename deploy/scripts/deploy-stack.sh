#!/usr/bin/env bash
# Deploys the DataHub stack to the GCP VM.
# Run from the repository root after `tofu apply` completes.
#
# Usage:
#   ZONE=asia-southeast3-a bash deploy/scripts/deploy-stack.sh
#   or with args:
#   bash deploy/scripts/deploy-stack.sh --zone asia-southeast3-a --vm datahub-lab --user startpher_devta_gmail_com
#
# SSH_USER: GCP OS Login username (email with @ and . replaced by _).
#   e.g. startpher.devta@gmail.com → startpher_devta_gmail_com
set -euo pipefail

# ── Defaults ────────────────────────────────────────────────────────────────
ZONE="${ZONE:-asia-southeast3-a}"
VM_NAME="${VM_NAME:-datahub-lab}"
SSH_USER="${SSH_USER:-startpher_devta_gmail_com}"
ENV_FILE="${ENV_FILE:-deploy/docker-compose/.env}"
COMPOSE_FILE="${COMPOSE_FILE:-deploy/docker-compose/docker-compose.yml}"
STARTUP_TIMEOUT=300  # seconds to wait for STARTUP_COMPLETE

# Parse optional CLI args
while [[ $# -gt 0 ]]; do
  case "$1" in
    --zone)    ZONE="$2";    shift 2 ;;
    --vm)      VM_NAME="$2"; shift 2 ;;
    --user)    SSH_USER="$2"; shift 2 ;;
    *)         echo "Unknown arg: $1"; exit 1 ;;
  esac
done

echo "==> Deploying DataHub stack"
echo "    VM:   $VM_NAME"
echo "    Zone: $ZONE"
echo "    User: $SSH_USER"

# ── Check .env exists ─────────────────────────────────────────────────────────
if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: $ENV_FILE not found."
  echo "  Copy deploy/docker-compose/.env.example to $ENV_FILE and fill all secrets."
  exit 1
fi

# ── Wait for VM startup script to complete ────────────────────────────────────
echo "==> Waiting for startup script to complete (timeout: ${STARTUP_TIMEOUT}s)..."
elapsed=0
while true; do
  if gcloud compute instances get-serial-port-output "$VM_NAME" \
      --zone="$ZONE" 2>/dev/null | grep -q "STARTUP_COMPLETE"; then
    echo "    Startup complete."
    break
  fi
  if [[ $elapsed -ge $STARTUP_TIMEOUT ]]; then
    echo "ERROR: Startup script did not complete within ${STARTUP_TIMEOUT}s."
    echo "  Check serial port output:"
    echo "  gcloud compute instances get-serial-port-output $VM_NAME --zone=$ZONE"
    exit 1
  fi
  sleep 10
  elapsed=$((elapsed + 10))
  echo "    Waiting... ${elapsed}s elapsed"
done

# ── Ensure destination directory exists on VM ────────────────────────────────
gcloud compute ssh "${SSH_USER}@${VM_NAME}" \
  --tunnel-through-iap \
  --zone="$ZONE" \
  --command="sudo mkdir -p /app/datahub && sudo chown ${SSH_USER}:${SSH_USER} /app/datahub"

# ── Copy compose file and .env to VM ─────────────────────────────────────────
echo "==> Copying docker-compose.yml to VM..."
gcloud compute scp "$COMPOSE_FILE" \
  "${SSH_USER}@${VM_NAME}:/app/datahub/docker-compose.yml" \
  --tunnel-through-iap \
  --zone="$ZONE"

echo "==> Copying .env to VM..."
gcloud compute scp "$ENV_FILE" \
  "${SSH_USER}@${VM_NAME}:/app/datahub/.env" \
  --tunnel-through-iap \
  --zone="$ZONE"

# ── Start the DataHub stack ───────────────────────────────────────────────────
echo "==> Starting DataHub stack (docker compose up -d)..."
gcloud compute ssh "${SSH_USER}@${VM_NAME}" \
  --tunnel-through-iap \
  --zone="$ZONE" \
  --command="cd /app/datahub && docker compose up -d"

echo ""
echo "==> DataHub stack started."
echo "    Check status: gcloud compute ssh ${SSH_USER}@${VM_NAME} --tunnel-through-iap --zone=$ZONE --command='docker compose -f /app/datahub/docker-compose.yml ps'"
echo "    Wait ~5 minutes for all services to become healthy."
