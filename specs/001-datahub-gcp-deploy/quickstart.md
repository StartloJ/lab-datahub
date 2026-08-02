# Quickstart Validation Guide: DataHub GCP Single-VM Deployment

**Feature**: `001-datahub-gcp-deploy`
**Date**: 2026-06-28

This guide is the validation script for the deployment. It proves each success
criterion (SC-001 to SC-007) and acceptance scenario (US1–US3) is met. It is not
a step-by-step implementation guide — see `contracts/operator-commands.md` for the
command sequence.

---

## Prerequisites

- [ ] OpenTofu ≥ 1.6.0 installed locally
- [ ] `gcloud` CLI installed and authenticated (`gcloud auth login`)
- [ ] GCP project with billing enabled and Project Editor/Owner IAM role
- [ ] Cloudflare account with a registered domain
- [ ] Cloudflare Tunnel token copied from Zero Trust dashboard
- [ ] `nmap` installed locally (for SC-003 port scan validation)

---

## Phase 1: Infrastructure Provisioning (validates FR-001 to FR-003)

### Step 1.1 — Provision the VM

```bash
cd deploy/tofu
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars: set project_id, confirm region/zone

tofu init
tofu apply
```

**Expected outcome**: `tofu apply` completes with exit code 0.

**Verify**:
```bash
tofu output vm_external_ip    # Returns an IP address (e.g., 34.x.x.x)
tofu output ssh_command       # Returns a gcloud command string
```

**GCP Console check**: Compute Engine → VM instances → `datahub-lab` shows
status: **RUNNING**.

**Idempotency check** (SC-005):
```bash
tofu apply   # Second run — must show "No changes."
```

---

## Phase 2: Startup Script Completion (validates FR-004, FR-005)

Host preparation runs automatically via the GCP VM metadata startup script on first
boot — no manual SSH required. The script installs Docker Engine, adds the `ubuntu`
user to the `docker` group, creates `/opt/datahub/`, and enables the Docker daemon
on boot.

### Step 2.1 — Verify startup script completed

```bash
gcloud compute instances get-serial-port-output datahub-lab \
  --zone=<ZONE> | grep "STARTUP_COMPLETE"
```

**Expected outcome**: The string `STARTUP_COMPLETE` appears in the serial console output.

**If not yet complete**: The startup script is still running. Wait 2–3 minutes and retry.
Allow up to 5 minutes after `tofu apply` completes before the startup script finishes.

**Optional deeper check** — confirm individual components:
```bash
gcloud compute instances get-serial-port-output datahub-lab --zone=<ZONE> | tail -60
```

Look for log lines confirming:
- Docker Engine package installed
- `ubuntu` user added to `docker` group
- `/opt/datahub/` directory created
- Docker daemon enabled on boot

---

## Phase 3: Stack Deployment (validates FR-006 to FR-008, FR-010)

### Step 3.1 — Deploy stack files and create .env

```bash
# From repo root — copies docker-compose.yml + .env.example to VM, then starts the stack
bash deploy/scripts/deploy-stack.sh <ZONE>
```

This script wraps the SCP and SSH commands into a single helper (see `deploy/scripts/deploy-stack.sh`).

Alternatively, run the individual steps manually:
```bash
# Copy compose file and env template to the VM
gcloud compute scp deploy/docker-compose/docker-compose.yml \
  datahub-lab:/opt/datahub/ --tunnel-through-iap --zone=<ZONE>
gcloud compute scp deploy/docker-compose/.env.example \
  datahub-lab:/opt/datahub/.env.example --tunnel-through-iap --zone=<ZONE>

# SSH in and create .env from the template
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=<ZONE>
# Inside VM:
cp /opt/datahub/.env.example /opt/datahub/.env
nano /opt/datahub/.env   # Fill all required values per contracts/env-schema.md
```

**Verify .env completeness** (inside VM):
```bash
grep "REPLACE_WITH" /opt/datahub/.env   # Must return 0 lines
```

### Step 3.2 — Start the stack

```bash
# Inside VM:
cd /opt/datahub
docker compose up -d
```

**Verify startup progress** (inside VM, wait ~5 minutes):
```bash
docker compose ps
# Expected: all services either "Up" or "Up (healthy)"
# Init jobs (kafka-setup, mysql-setup, etc.) show "Exit 0"
```

**Verify DataHub GMS health** (SC-004):
```bash
curl -s http://localhost:8080/health | python3 -m json.tool
# Expected: {"status": "ok"} or similar healthy response
```

**Verify DataHub UI** (SC-002):
```bash
curl -sI http://localhost:9002 | head -5
# Expected: HTTP/1.1 200 OK
```

---

## Phase 4: Security Validation (validates US2, SC-003)

### Step 4.1 — Port scan from external network

```bash
# Run from your local machine (outside GCP):
EXTERNAL_IP=$(cd deploy/tofu && tofu output -raw vm_external_ip)
nmap -Pn -p 22,80,443,8080,9002,9092,9200 "$EXTERNAL_IP"
```

**Expected outcome**:
```
PORT     STATE    SERVICE
22/tcp   filtered ssh
80/tcp   filtered http
443/tcp  filtered https
8080/tcp filtered http-proxy
9002/tcp filtered dynamid-dns
9092/tcp filtered XmlIpcRegSvc
9200/tcp filtered wap-wsp
```

All ports must show `filtered` (not `open`). SC-003 is satisfied when zero ports
are reported as `open`.

### Step 4.2 — Verify Cloudflare Tunnel is active

```bash
# Inside VM:
docker compose logs cloudflared | tail -10
# Expected: "Connection ... registered" or "Registered tunnel connection"
```

**Verify from browser**: Open `https://<subdomain>.<domain>` — DataHub login page
must load (SC-002).

---

## Phase 5: Auto-Restart Validation (validates FR-010, SC-006)

### Step 5.1 — Simulate VM reboot

```bash
# From GCP Console or gcloud:
gcloud compute instances stop datahub-lab --zone=<ZONE>
gcloud compute instances start datahub-lab --zone=<ZONE>

# Wait ~3 minutes, then SSH in:
gcloud compute ssh datahub-lab --tunnel-through-iap --zone=<ZONE> \
  --command="docker compose -f /opt/datahub/docker-compose.yml ps"
```

**Expected outcome**: All services in `Up` or `Up (healthy)` state within 3
minutes of VM start (SC-006).

---

## Phase 6: Update Workflow Validation (validates US3, SC-007)

### Step 6.1 — Update DataHub version

```bash
# Inside VM:
CURRENT=$(grep DATAHUB_VERSION /opt/datahub/.env | cut -d= -f2)
echo "Current version: $CURRENT"

# Edit .env to change DATAHUB_VERSION (1 file change)
sed -i "s/DATAHUB_VERSION=.*/DATAHUB_VERSION=<new-version>/" /opt/datahub/.env

# Update and restart changed containers (1 command)
cd /opt/datahub && docker compose pull && docker compose up -d
```

**Verify**: `docker compose ps` — updated service shows new image digest; other
services unchanged. No data loss: browse DataHub UI and confirm previously ingested
entities are still present.

---

## Validation Summary Checklist

| Criterion | Gate | Verified |
|-----------|------|----------|
| SC-001: Deploy in ≤30 min | Time from `tofu init` to browser-accessible UI | ☐ |
| SC-002: UI accessible via Cloudflare URL | Browser loads DataHub login page | ☐ |
| SC-003: Zero open inbound ports | `nmap` shows all ports `filtered` | ☐ |
| SC-004: All services healthy in ≤5 min | `docker compose ps` all Up | ☐ |
| SC-005: Idempotent re-run | `tofu apply` → "No changes"; `compose up -d` → no restarts | ☐ |
| SC-006: Auto-restart after reboot in ≤3 min | `docker compose ps` after VM restart | ☐ |
| SC-007: Update in ≤1 file + ≤1 command | Edit `.env`, run `compose pull && compose up -d` | ☐ |

---

## Troubleshooting Reference

| Symptom | Check | Runbook |
|---------|-------|---------|
| Cloudflare URL not loading | `docker compose logs cloudflared` | `docs/runbooks/tunnel-restart.md` |
| DataHub UI loads but empty | `docker compose logs datahub-mae-consumer` | Check Kafka consumer lag |
| Disk pressure warning | `df -h /` | `docs/runbooks/disk-full.md` |
| Container restart loop | `docker compose logs <service>` | Check `.env` for missing variables |
| `tofu apply` API error | `gcloud services list --enabled` | Ensure APIs are enabled in project |
