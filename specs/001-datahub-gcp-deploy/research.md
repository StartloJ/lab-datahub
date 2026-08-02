# Research: DataHub GCP Single-VM Deployment with Cloudflare Tunnel

**Feature**: `001-datahub-gcp-deploy`
**Date**: 2026-06-28

## 1. DataHub Docker Compose Architecture

### Decision
Use DataHub's official Docker Compose quickstart as the base, customized with:
pinned image versions via `DATAHUB_VERSION` env var, `restart: always` on all
services, Docker health checks, and resource limits (memory caps per container).

### Rationale
DataHub's official quickstart compose file is maintained by the DataHub team and
documents the required service dependency order. Building from scratch would
re-invent this dependency graph incorrectly. Customizing only what we need (health
checks, restart policy, version pinning, cloudflared addition) satisfies Principle
VIII (Simplicity First).

### Services in the Stack
| Container | Role | Dependency |
|-----------|------|------------|
| `zookeeper` | Kafka coordination | none |
| `broker` | Kafka message broker | zookeeper |
| `schema-registry` | Avro schema registry | broker |
| `kafka-setup` | Create required topics (init job) | broker |
| `mysql` | Metadata store (GMS backend) | none |
| `mysql-setup` | Run GMS schema migrations (init job) | mysql |
| `elasticsearch` | Full-text search and indexing | none |
| `elasticsearch-setup` | Create ES indices (init job) | elasticsearch |
| `datahub-upgrade` | Run DataHub migrations (init job) | mysql, elasticsearch |
| `datahub-gms` | Generalized Metadata Service (API) | mysql, elasticsearch, broker |
| `datahub-mae-consumer` | Metadata Audit Event consumer | broker, datahub-gms |
| `datahub-mce-consumer` | Metadata Change Event consumer | broker, datahub-gms |
| `datahub-frontend` | React frontend (port 9002 internal) | datahub-gms |
| `cloudflared` | Cloudflare Tunnel connector | datahub-frontend |

### Alternatives Considered
- **kubernetes + helm**: Rejected — Principle VI (Simplicity & YAGNI); single VM
  does not justify k8s overhead.
- **datahub CLI quickstart**: Rejected — `datahub docker quickstart` wraps compose
  but hides the compose file, making customization harder and violating Principle I
  (Infrastructure-as-Code must be explicit).

## 2. Cloudflare Tunnel Integration Pattern

### Decision
Run `cloudflared` as a Docker container inside the compose stack with
`restart: always`. Tunnel token injected via `CLOUDFLARE_TUNNEL_TOKEN` env var.
The tunnel routes `https://<subdomain>.<domain>` → `http://datahub-frontend:9002`
(internal Docker network).

### Rationale
- Container-based: no additional systemd unit to manage; consistent with
  "everything in compose" principle; restarts automatically on crash via Docker.
- `restart: always` on all containers + Docker daemon enabled on boot satisfies
  FR-010 (auto-restart on VM reboot) without a separate orchestrator.
- Token-based tunnel (vs. config-file-based) is simpler: one env var, no YAML
  config file inside the container.

### Cloudflare Tunnel Setup Prerequisites (operator pre-work)
1. Create a tunnel in the Cloudflare Zero Trust dashboard (or via `cloudflared`
   CLI): `cloudflared tunnel create datahub-lab`
2. Add a public hostname route: `<subdomain>.<domain>` → `http://localhost:9002`
   (or the service name `datahub-frontend:9002` if the tunnel runs inside Docker
   network — requires `ingress` config file approach instead of token-only).
3. Copy the tunnel token.

**Note on token vs. config-file tunnel**: The `--token` flag approach routes all
traffic to a single service; it does not support multi-hostname ingress rules in
the token-only mode. For a single DataHub frontend, the token approach is
sufficient. If multiple services need to be exposed in future, migrate to a
config-file-based tunnel.

### Alternatives Considered
- **cloudflared as systemd service on host**: More resilient (independent of
  Docker), but requires a separate systemd unit file and complicates the
  "everything in one compose file" operator experience. Rejected for simplicity.
- **Nginx reverse proxy in front of DataHub**: Not needed — Cloudflare Tunnel
  terminates TLS and forwards to the frontend directly.

## 3. GCP VM Sizing

### Decision
Default machine type: `e2-standard-4` (4 vCPU, 16 GB RAM). Recommended for
comfortable lab use: `e2-standard-8` (8 vCPU, 32 GB). Boot disk: 100 GB SSD.

### Memory Budget (e2-standard-4, 16 GB total)
| Service | Recommended Limit |
|---------|------------------|
| elasticsearch | 4 GB (JVM heap 2 GB) |
| broker (Kafka) | 2 GB |
| mysql | 1 GB |
| datahub-gms | 2 GB |
| datahub-frontend | 512 MB |
| datahub-mae-consumer | 512 MB |
| datahub-mce-consumer | 512 MB |
| zookeeper | 512 MB |
| schema-registry | 512 MB |
| cloudflared | 128 MB |
| OS + Docker overhead | ~2 GB |
| **Total** | ~14 GB (fits in 16 GB, tightly) |

`e2-standard-8` (32 GB) is the comfortable choice; `e2-standard-4` is the
cost-effective minimum.

### Disk Budget
| Component | Estimate |
|-----------|----------|
| Docker images (all DataHub images) | ~10–15 GB |
| Elasticsearch indices (lab data) | 20 GB |
| MySQL metadata store | 5 GB |
| Kafka log segments | 10 GB |
| OS + system packages | 5 GB |
| **Recommended disk** | **100 GB SSD** |

### Rationale
Disk sizing is the most critical variable. Kafka and Elasticsearch accumulate data
continuously. 100 GB is adequate for a lab deployment with periodic cleanup; the
runbook documents cleanup procedures.

## 4. SSH Access via GCP IAP

### Decision
SSH access via GCP Identity-Aware Proxy (IAP). OpenTofu adds a firewall rule
allowing TCP port 22 from IAP's source range `35.235.240.0/20`. No direct port 22
open to the internet (SC-003 satisfied).

### Operator SSH Command
```bash
gcloud compute ssh datahub-vm --tunnel-through-iap --project=<PROJECT_ID> --zone=<ZONE>
```

### Required IAM for Operators
- `roles/iap.tunnelResourceAccessor` on the project
- `roles/compute.osLogin` or `roles/compute.instanceAdmin.v1` to connect

### OpenTofu Resources
- `google_compute_firewall.iap-ssh`: allows TCP 22 from `35.235.240.0/20`
- `google_project_iam_member`: grants operator account IAP access (optional, can
  be done manually)

### Alternatives Considered
- **Open port 22 directly**: Rejected — violates SC-003 (zero open inbound ports
  to internet) and Principle III (Security-First).
- **Cloudflare Access SSH**: Valid alternative; adds another Cloudflare service;
  more complex initial setup. Documented as a future enhancement in the quickstart.

## 5. Auto-Start on VM Reboot

### Decision
Rely on Docker daemon's `restart: always` policy + Docker daemon enabled on boot
(systemd). All compose containers (including cloudflared) declare `restart: always`.
No custom systemd unit needed.

### How It Works
1. `systemctl enable docker` — Docker daemon starts on VM boot.
2. All containers with `restart: always` are restarted by the daemon
   automatically after daemon startup.
3. The compose stack is started once via `docker compose up -d`; subsequent reboots
   are handled by Docker without operator intervention (SC-006, FR-010).

### Startup Time Estimate
- Docker daemon start: ~5–10 seconds
- Containers start in dependency order: ~60–90 seconds
- DataHub GMS health check passes: ~2–3 minutes
- Total from VM boot to DataHub ready: < 3 minutes (SC-006: within 3 minutes ✅)

### Alternatives Considered
- **systemd unit wrapping `docker compose up`**: Cleaner recovery after Docker
  daemon crash, but more complex to set up and debug. `restart: always` is
  sufficient for the lab topology; document as a future hardening step.
- **GCP startup script (metadata)**: Runs only on first boot by default; not
  suitable for reboot-triggered restart.

## 6. OpenTofu Google Provider Resources

### Required Resources
| Resource | Purpose |
|----------|---------|
| `google_project_service` | Enable required GCP APIs |
| `google_service_account` | VM identity (least-privilege) |
| `google_project_iam_member` | Bind SA to required roles |
| `google_compute_instance` | The VM itself |
| `google_compute_firewall` (iap-ssh) | Allow IAP SSH (TCP 22 from `35.235.240.0/20`) |

### APIs to Enable
- `compute.googleapis.com`
- `iap.googleapis.com`
- `cloudresourcemanager.googleapis.com`
- `oslogin.googleapis.com` (for OS Login, recommended)

### Service Account Roles (minimum)
- `roles/logging.logWriter` — write VM logs to Cloud Logging
- `roles/monitoring.metricWriter` — write metrics to Cloud Monitoring

### Key Design Choices
- **No `google_compute_address` (static IP)**: Not needed because all external
  access goes via Cloudflare Tunnel. The tunnel is bound to a tunnel ID, not an IP.
- **No external IP** (optional hardening): The VM can be configured with
  `access_config {}` removed to have no external IP at all, relying on
  Cloud NAT for outbound connectivity. This is the most secure option but adds a
  Cloud NAT resource. For the lab, a standard external IP is retained for simplicity
  but all inbound traffic is blocked by firewall rules.
- **Default VPC**: Used to keep setup simple. Custom VPC is documented as a future
  hardening step.

## 7. DataHub Version Pinning Strategy

### Decision
Pin DataHub version via `DATAHUB_VERSION` variable in the `.env` file. All images
reference `${DATAHUB_VERSION}` in `docker-compose.yml`. To upgrade, the operator
changes one line in `.env` and runs `docker compose pull && docker compose up -d`.

### Supported Update Workflow (SC-007)
```
1. Edit .env: DATAHUB_VERSION=v0.X.Y
2. docker compose pull
3. docker compose up -d
→ verify: docker compose ps (all services healthy)
```

One file changed, one command to apply (SC-007: ≤1 file, ≤1 command after pull ✅).

### Current Stable Version
As of this writing, use the latest stable DataHub release tag from
`https://github.com/datahub-project/datahub/releases`. Set `DATAHUB_VERSION=vX.Y.Z`
in `.env.example`. Do not use `latest` (Principle I: explicit version pins only).
