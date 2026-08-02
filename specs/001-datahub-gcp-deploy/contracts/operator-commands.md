# Contract: Operator Command Sequence

**Feature**: `001-datahub-gcp-deploy`

This document defines the 3-command sequence an operator follows to deploy the
DataHub stack from a clean GCP project. This is the primary operator interface
contract (FR-009, SC-001).

---

## Prerequisites (done once, before any commands)

| Prerequisite | How to obtain |
|-------------|--------------|
| GCP project with billing enabled | GCP Console |
| Operator IAM role: Project Editor or Owner | GCP IAM |
| `gcloud` CLI installed and authenticated | `gcloud auth login` |
| `tofu` (OpenTofu) installed (≥ 1.6.0) | `https://opentofu.org/docs/intro/install/` |
| Cloudflare account with a domain | Cloudflare dashboard |
| Cloudflare Tunnel created and token copied | Zero Trust → Tunnels → Create a tunnel |

---

## The 3-Command Deployment Sequence

### Command 1: Provision GCP infrastructure

```bash
cd deploy/tofu
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars: set project_id and operator_email
tofu init && tofu apply
```

**Verify**:
- `tofu output vm_external_ip` returns an IP address
- `tofu output ssh_command` shows the IAP SSH command
- `tofu output state_bucket_name` shows the GCS bucket name
- GCP Console shows the VM in RUNNING state

**What happens automatically**: The VM startup script begins running immediately
after the instance reaches RUNNING state. It installs Docker Engine, configures
the `ubuntu` user, and creates `/opt/datahub/`. No operator action required.

---

### Command 2: Create the secrets file (.env)

```bash
cp deploy/docker-compose/.env.example deploy/docker-compose/.env
# Edit deploy/docker-compose/.env — fill all values:
#   CLOUDFLARE_TUNNEL_TOKEN — from Cloudflare Zero Trust dashboard
#   MYSQL_ROOT_PASSWORD     — openssl rand -hex 32
#   MYSQL_PASSWORD          — openssl rand -hex 32
#   DATAHUB_GMS_SECRET      — openssl rand -hex 32
#   DATAHUB_SECRET          — openssl rand -hex 32
```

**Verify .env completeness locally**:
```bash
bash deploy/scripts/validate-env.sh deploy/docker-compose/.env
# Expected: "OK: All required variables are set"
```

---

### Command 3: Deploy the stack

```bash
ZONE=asia-southeast1-a bash deploy/scripts/deploy-stack.sh
```

This script:
1. Polls the VM serial port until `STARTUP_COMPLETE` appears (waits for the Docker
   install to finish)
2. Copies `docker-compose.yml` to `/opt/datahub/` on the VM
3. Copies `.env` to `/opt/datahub/.env` on the VM
4. Runs `docker compose up -d` on the VM

**Verify** (≈5 minutes after command 3 completes):
```bash
# SSH in to check container health:
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=asia-southeast1-a \
  --command="docker compose -f /opt/datahub/docker-compose.yml ps"
```

**Verify from browser**: Open `https://<your-datahub-subdomain>.<domain>` →
DataHub login page loads (SC-002).

---

## Optional: Activate GCS Remote State (recommended for team use)

After Command 1 completes, migrate OpenTofu state to the GCS bucket:

```bash
cd deploy/tofu
BUCKET=$(tofu output -raw state_bucket_name)
cp backend.tf.example backend.tf
sed -i "s/<GCS_BUCKET_NAME>/$BUCKET/" backend.tf
tofu init -migrate-state
# Confirm migration, then remove local state:
rm -f terraform.tfstate terraform.tfstate.backup
```

---

## Day-2 Operations

### Update DataHub version (SC-007: ≤1 file, ≤1 command)

```bash
# Edit .env on the VM to change DATAHUB_VERSION:
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=<ZONE> \
  --command="nano /opt/datahub/.env"

# Pull and restart changed containers:
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=<ZONE> \
  --command="cd /opt/datahub && docker compose pull && docker compose up -d"
```

### Rollback

```bash
# Revert DATAHUB_VERSION to the previous tag, then:
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=<ZONE> \
  --command="cd /opt/datahub && docker compose pull && docker compose up -d"
```

### Apply OpenTofu changes (e.g., resize VM)

```bash
cd deploy/tofu
# Edit terraform.tfvars
tofu apply
```

---

## Reboot Recovery (automatic — no operator action)

When the VM reboots:
1. Docker daemon starts automatically (enabled on boot by startup script)
2. All containers with `restart: always` are restarted by Docker
3. DataHub stack reaches healthy state within ~3 minutes (SC-006)
4. Cloudflare Tunnel reconnects automatically

No operator action required.
