# DataHub GCP Single-VM Deployment Guide

This guide walks you through deploying a production-ready DataHub instance on GCP,
accessible from the internet via Cloudflare Tunnel. No inbound firewall ports are
opened — all external access flows through Cloudflare's edge network.

**Estimated time**: 20–30 minutes (excluding GCP/Cloudflare account setup).

---

## Prerequisites

Complete these once before running the 3-command sequence:

| Prerequisite | Details |
|-------------|---------|
| GCP project with billing enabled | GCP Console → Billing |
| Operator IAM: Project Editor or Owner | GCP IAM → your email |
| `gcloud` CLI authenticated | `gcloud auth login` |
| OpenTofu ≥ 1.6.0 installed | [opentofu.org/docs/intro/install](https://opentofu.org/docs/intro/install/) |
| Cloudflare account with a registered domain | cloudflare.com |
| Cloudflare Tunnel created + token copied | Zero Trust → Networks → Tunnels → Create |

**Generate your Cloudflare Tunnel token**:
1. Go to Cloudflare Zero Trust → Networks → Tunnels
2. Create a tunnel → choose "Cloudflared" type
3. Configure public hostname: `datahub.<your-domain>` → Service: `http://datahub-frontend:9002`
4. Copy the tunnel token (long string starting with `eyJ...`)

---

## The 3-Command Deployment

### Command 1 — Provision GCP Infrastructure

```bash
cd deploy/tofu
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` with your values:
```hcl
project_id     = "my-gcp-project"
operator_email = "you@example.com"
region         = "asia-southeast1"    # or your preferred region
zone           = "asia-southeast1-a"
```

Then apply:
```bash
tofu init && tofu apply
```

**Expected output** (≈5 minutes):
```
Apply complete! Resources: 12 added, 0 changed, 0 destroyed.

Outputs:
  vm_external_ip    = "34.x.x.x"
  ssh_command       = "gcloud compute ssh datahub-lab --tunnel-through-iap --zone=..."
  state_bucket_name = "my-gcp-project-tofu-state"
```

The VM startup script begins running immediately — it installs Docker in the
background. You do not need to SSH in at this point.

---

### Command 2 — Create the Secrets File

```bash
cp deploy/docker-compose/.env.example deploy/docker-compose/.env
```

Open `.env` and fill in all values:

```bash
# Generate random secrets:
openssl rand -hex 32   # run 4 times, one value for each secret field
```

```dotenv
DATAHUB_VERSION=v0.13.3              # keep this version, or update to latest release
CLOUDFLARE_TUNNEL_TOKEN=<your-token> # from step above
MYSQL_ROOT_PASSWORD=<32-char-random>
MYSQL_PASSWORD=<32-char-random>
DATAHUB_GMS_SECRET=<32-char-random>
DATAHUB_SECRET=<32-char-random>
```

Verify the file is complete:
```bash
bash deploy/scripts/validate-env.sh deploy/docker-compose/.env
# Expected: OK: All required variables are set
```

---

### Command 3 — Deploy the Stack

```bash
ZONE=asia-southeast1-a bash deploy/scripts/deploy-stack.sh
```

This script:
1. Polls the VM serial console until `STARTUP_COMPLETE` appears (~3–5 min)
2. Copies `docker-compose.yml` and `.env` to `/app/datahub/` on the VM via IAP
3. Runs `docker compose up -d` on the VM

**Expected output** (≈2 minutes after startup completes):
```
==> Deploying DataHub stack
    VM:   datahub-lab
    Zone: asia-southeast1-a
==> Waiting for startup script to complete...
    Startup complete.
==> Copying docker-compose.yml to VM...
==> Copying .env to VM...
==> Starting DataHub stack (docker compose up -d)...
==> DataHub stack started.
```

---

## Verify Deployment (≈5 minutes after Command 3)

### Check container health
```bash
ZONE=asia-southeast1-a
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="docker compose -f /app/datahub/docker-compose.yml ps"
```

Expected: all services show `Up` or `Up (healthy)`. Init jobs (`kafka-setup`,
`mysql-setup`, `elasticsearch-setup`, `datahub-upgrade`) show `Exit 0`.

### Verify GMS health
```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="curl -s http://localhost:8080/health"
# Expected: {"status":"ok"} or similar
```

### Verify from browser
Open `https://datahub.<your-domain>` — DataHub login page loads.
Default credentials: `datahub` / `datahub`

---

## Optional: Activate GCS Remote State

After Command 1, migrate OpenTofu state to the GCS bucket for team access:

```bash
cd deploy/tofu
BUCKET=$(tofu output -raw state_bucket_name)
cp backend.tf.example backend.tf
sed -i "s/<GCS_BUCKET_NAME>/$BUCKET/" backend.tf
tofu init -migrate-state
rm -f terraform.tfstate terraform.tfstate.backup
```

Verify: `tofu state list` reads from GCS.

---

## Day-2 Operations

### Update DataHub version (1 file + 1 command)

```bash
ZONE=asia-southeast1-a

# Edit the version in .env on the VM
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="sed -i 's/DATAHUB_VERSION=.*/DATAHUB_VERSION=v0.14.0/' /app/datahub/.env"

# Pull and restart changed containers
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="cd /app/datahub && docker compose pull && docker compose up -d"
```

### Rollback

```bash
# Revert to previous version tag:
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="sed -i 's/DATAHUB_VERSION=.*/DATAHUB_VERSION=v0.13.3/' /app/datahub/.env && cd /app/datahub && docker compose pull && docker compose up -d"
```

### Resize VM (e.g., upgrade to e2-standard-8)

```bash
cd deploy/tofu
# Edit terraform.tfvars: machine_type = "e2-standard-8"
tofu apply
```

This triggers an in-place VM restart; the DataHub stack auto-recovers within 3 min.

### SSH into the VM

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=asia-southeast1-a
```

---

## Troubleshooting

| Symptom | First check | Runbook |
|---------|-------------|---------|
| Cloudflare URL not loading | `docker compose logs cloudflared` | [tunnel-restart.md](runbooks/tunnel-restart.md) |
| DataHub UI loads but catalogs empty | `docker compose logs datahub-mae-consumer` | Check Kafka consumer lag |
| Disk space warning | `df -h /` | [disk-full.md](runbooks/disk-full.md) |
| Container restart loop | `docker compose logs <service>` | Check `.env` for missing/wrong values |
| `tofu apply` fails with API error | `gcloud services list --enabled` | Enable APIs manually if needed |
| Startup script never completes | `gcloud compute instances get-serial-port-output datahub-lab --zone=<ZONE>` | Check for apt errors; re-run script via SSH |

---

## Validation Checklist (Success Criteria)

| Criterion | Verification | Status |
|-----------|-------------|--------|
| SC-001: Deploy in ≤30 min | Time from `tofu init` to browser load | ☐ |
| SC-002: UI via Cloudflare URL | Browser loads DataHub login page | ☐ |
| SC-003: Zero open inbound ports | `nmap -Pn -p 22,80,443,8080,9002 <VM_IP>` — all `filtered` | ☐ |
| SC-004: All services healthy ≤5 min | `docker compose ps` — all Up | ☐ |
| SC-005: Idempotent re-run | `tofu apply` → "No changes"; `compose up -d` → no restarts | ☐ |
| SC-006: Auto-restart after reboot ≤3 min | VM stop/start → `docker compose ps` healthy | ☐ |
| SC-007: Update in ≤1 file + ≤1 cmd | Edit `.env`, run `compose pull && compose up -d` | ☐ |
