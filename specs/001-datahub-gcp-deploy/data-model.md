# Data Model: DataHub GCP Single-VM Deployment

**Feature**: `001-datahub-gcp-deploy`
**Date**: 2026-06-28

This feature is infrastructure configuration, not application data. "Entities" here
are the configurable components an operator must understand and supply values for.

---

## Entity 1: GCP VM Instance

**What it represents**: The single Compute Engine VM that hosts all DataHub services.

**Configuration (OpenTofu input variables)**:

| Variable | Type | Default | Description |
|----------|------|---------|-------------|
| `project_id` | string | — (required) | GCP project ID |
| `region` | string | `"asia-southeast1"` | GCP region |
| `zone` | string | `"asia-southeast1-a"` | GCP zone |
| `machine_type` | string | `"e2-standard-4"` | VM machine type |
| `disk_size_gb` | number | `100` | Boot disk size in GB |
| `os_image` | string | `"ubuntu-os-cloud/ubuntu-2204-lts"` | OS image |
| `vm_name` | string | `"datahub-lab"` | VM instance name |
| `network` | string | `"default"` | VPC network name |
| `operator_email` | string | — (required) | GCP identity of the operator; granted `roles/compute.osLogin` and `roles/iap.tunnelResourceAccessor` for IAP SSH access |

**Outputs**:

| Output | Description |
|--------|-------------|
| `vm_external_ip` | VM's external IP address (not directly used for DataHub access) |
| `ssh_command` | `gcloud compute ssh` command with IAP flag |
| `state_bucket_name` | Name of the GCS bucket provisioned for OpenTofu remote state |

**Key constraints**:
- Machine type MUST have ≥ 16 GB RAM (`e2-standard-4` minimum)
- Disk MUST be SSD-backed (`pd-balanced` or `pd-ssd`) for Elasticsearch write performance; `pd-balanced` is compatible with all machine families including n4
- VM MUST be tagged `datahub-lab` for firewall rule targeting

---

## Entity 2: Cloudflare Tunnel

**What it represents**: The outbound connector from the VM to Cloudflare's edge,
providing HTTPS access to the DataHub frontend without open inbound ports.

**Configuration (`.env` variables)**:

| Variable | Required | Description |
|----------|----------|-------------|
| `CLOUDFLARE_TUNNEL_TOKEN` | Yes | Tunnel token from Cloudflare Zero Trust dashboard |

**Tunnel route** (configured in Cloudflare dashboard, not in code):
- Public hostname: `<DATAHUB_SUBDOMAIN>.<your-domain>` (e.g., `datahub.example.com`)
- Service: `http://datahub-frontend:9002` (internal Docker network)

**States**:
- `starting` → container initializing, tunnel not yet registered
- `healthy` → tunnel established, Cloudflare edge connected
- `unhealthy` → tunnel disconnected; Docker restarts container via `restart: always`

---

## Entity 3: DataHub Stack

**What it represents**: The collection of Docker containers that form the DataHub
application. Defined entirely in `docker-compose.yml`.

**Version configuration**:

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `DATAHUB_VERSION` | Yes | — | DataHub image tag (e.g., `v0.13.3`) |

**Service inventory and restart behaviour**:

| Service Name | Image | Restart Policy | Health Check |
|--------------|-------|---------------|-------------|
| `zookeeper` | `confluentinc/cp-zookeeper` | `always` | TCP port 2181 |
| `broker` | `confluentinc/cp-kafka` | `always` | TCP port 9092 |
| `schema-registry` | `confluentinc/cp-schema-registry` | `always` | HTTP /subjects |
| `kafka-setup` | `linkedin/datahub-kafka-setup` | `on-failure` | (init job) |
| `mysql` | `mysql:8.2` | `always` | `mysqladmin ping` |
| `mysql-setup` | `linkedin/datahub-mysql-setup` | `on-failure` | (init job) |
| `elasticsearch` | `elasticsearch:7.10.1` | `always` | HTTP /_cluster/health |
| `elasticsearch-setup` | `linkedin/datahub-elasticsearch-setup` | `on-failure` | (init job) |
| `datahub-upgrade` | `linkedin/datahub-upgrade` | `on-failure` | (init job) |
| `datahub-gms` | `linkedin/datahub-gms:${DATAHUB_VERSION}` | `always` | HTTP /health |
| `datahub-mae-consumer` | `linkedin/datahub-mae-consumer:${DATAHUB_VERSION}` | `always` | none |
| `datahub-mce-consumer` | `linkedin/datahub-mce-consumer:${DATAHUB_VERSION}` | `always` | none |
| `datahub-frontend` | `linkedin/datahub-frontend-react:${DATAHUB_VERSION}` | `always` | HTTP :9002 |
| `cloudflared` | `cloudflare/cloudflared:<pinned>` | `always` | none |

**Init jobs** (run once, exit 0 on success):
`kafka-setup`, `mysql-setup`, `elasticsearch-setup`, `datahub-upgrade` — all
declare `restart: on-failure` so they do not loop on a healthy system.

---

## Entity 4: Secrets Bundle

**What it represents**: The set of credentials required at runtime. Stored in a
`.env` file on the VM disk; never committed to version control.

**Complete `.env` schema** (see also `contracts/env-schema.md`):

| Variable | Required | Sensitive | Description |
|----------|----------|-----------|-------------|
| `DATAHUB_VERSION` | Yes | No | DataHub image tag |
| `CLOUDFLARE_TUNNEL_TOKEN` | Yes | Yes | Cloudflare Tunnel token |
| `MYSQL_PASSWORD` | Yes | Yes | MySQL root / GMS user password |
| `MYSQL_ROOT_PASSWORD` | Yes | Yes | MySQL root password (used by mysql-setup) |
| `DATAHUB_GMS_SECRET` | Yes | Yes | Internal GMS secret key |
| `DATAHUB_SECRET` | Yes | Yes | Frontend session secret |

**Rules**:
- `.env` MUST be listed in `.gitignore`
- `.env.example` with placeholder values MUST be committed to the repository
- Secrets MUST be generated with sufficient entropy (≥ 32 random characters)

---

## Entity 5: Host Configuration

**What it represents**: The state of the VM filesystem and installed packages after
`setup-host.sh` runs successfully.

**Post-script state** (script runs automatically via GCP VM metadata on first boot; verify via serial console — no manual SSH required):

| Component | State | Verification |
|-----------|-------|-------------|
| Docker Engine | Installed + daemon enabled on boot | `gcloud compute instances get-serial-port-output datahub-lab --zone=<ZONE> \| grep -i "docker"` |
| Docker Compose plugin | Installed (`docker compose` subcommand) | Serial console output during boot |
| `ubuntu` user in `docker` group | Yes | Serial console output during boot |
| `/opt/datahub/` directory | Created, owned by `ubuntu` | Serial console output during boot |
| Startup completion marker | `STARTUP_COMPLETE` written to serial console | `gcloud compute instances get-serial-port-output datahub-lab --zone=<ZONE> \| grep "STARTUP_COMPLETE"` |
| `/opt/datahub/.env` | Operator-created with secrets after startup completes | SSH via IAP: `cat /opt/datahub/.env` |

**Idempotency**: `setup-host.sh` is safe to re-run. Package installs use apt's
idempotent behaviour; directory creation uses `mkdir -p`; Docker group add checks
before adding.
