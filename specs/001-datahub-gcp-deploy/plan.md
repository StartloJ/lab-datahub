# Implementation Plan: DataHub GCP Single-VM Deployment with Cloudflare Tunnel

**Branch**: `001-datahub-gcp-deploy` | **Date**: 2026-06-28 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/001-datahub-gcp-deploy/spec.md`

## Summary

Deploy the full DataHub metadata catalog stack on a single GCP Compute Engine VM,
accessible from the internet via Cloudflare Tunnel (zero open inbound ports). Deliver
three artifacts: (1) OpenTofu configuration to provision the GCP VM and supporting
resources, (2) a Bash host preparation script, and (3) a Docker Compose file for the
DataHub stack including the Cloudflare Tunnel connector. An operator completes the
full deployment in ≤5 commands and ≤30 minutes.

## Technical Context

**Language/Version**: HCL (OpenTofu ≥ 1.6.0); Bash 5.x; YAML (Docker Compose spec
v3.8+)

**Primary Dependencies**:
- OpenTofu ≥ 1.6.0 with `hashicorp/google` provider ~> 5.0
- Docker Engine ≥ 24.x + Docker Compose v2 (compose plugin, not standalone binary)
- DataHub containers (`linkedin/datahub-*`) — version pinned via `DATAHUB_VERSION`
  variable in `.env`
- `cloudflare/cloudflared` — pinned version; run as a Docker container inside the
  compose stack (simpler than systemd, satisfies FR-010 via `restart: always`)
- GCP resources: Compute Engine VM, SSD persistent disk, VPC firewall rules,
  service account, IAM bindings, GCP APIs

**Storage**: VM-attached SSD persistent disk (default 100 GB ext4). Stores
Elasticsearch indices, MySQL data volume, Kafka log segments, and Docker image cache.
No external managed database in scope.

**Testing**: Manual validation per `quickstart.md`; `docker compose ps` + `docker
compose logs` for container health; `nmap`/`nc` port scan for SC-003 (zero open
ports).

**Target Platform**: GCP Compute Engine — Ubuntu 22.04 LTS
(`ubuntu-os-cloud/ubuntu-2204-lts`); single-VM; Linux x86_64.

**Project Type**: Infrastructure deployment (IaC + shell scripts + Docker Compose).
No application source code.

**Performance Goals**: All DataHub containers reach `healthy` status within 5 minutes
of `docker compose up -d` completing (SC-004). DataHub UI responds within that window.

**Constraints**:
- ≤5 operator commands from repo clone to running stack (FR-009, SC-001)
- Zero inbound TCP ports open to the internet on GCP firewall; IAP SSH rule only
  (allows `35.235.240.0/20` on port 22) (SC-003)
- Stack auto-restarts on VM reboot within 3 minutes (SC-006, FR-010) — achieved via
  `restart: always` on all containers + Docker daemon enabled on boot
- All secrets in `.env` file on VM disk; `.env` in `.gitignore`; nothing committed
  (FR-008)
- Idempotency: `tofu apply` + `docker compose up -d` must be safely re-runnable
  (SC-005, FR-012)

**Scale/Scope**: Single-VM lab deployment. Minimum: `e2-standard-4` (4 vCPU, 16 GB
RAM). Recommended: `e2-standard-8` (8 vCPU, 32 GB). HA and multi-node are explicitly
out of scope.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Principle | Status |
|------|-----------|--------|
| All infrastructure defined as code (OpenTofu + Compose + scripts) | I. Infrastructure-as-Code | ✅ |
| Completeness baseline defined — see note below | II. Completeness & Data Quality First | ✅* |
| Secrets in `.env`; none committed; no hardcoded values | III. Security-First Deployment | ✅ |
| Docker health checks + restart policies on all containers | IV. Observability by Default | ✅ |
| `tofu apply` and `docker compose up -d` are idempotent | V. Idempotent & Reproducible Deployments | ✅ |
| No new service/dependency without concrete justification | VI. Simplicity & YAGNI | ✅ |
| Research complete; all assumptions documented in spec | VII. Think Before Coding | ✅ |
| No speculative features; only what FR-001 to FR-012 require | VIII. Simplicity First | ✅ |
| Only `deploy/`, `docs/`, and `scripts/` paths touched | IX. Surgical Changes | ✅ |
| SC-001 to SC-007 defined; each task has a verification check | X. Goal-Driven Execution | ✅ |

*\* Principle II targets ingestion pipelines; this is the infrastructure deployment
that enables ingestion. "Completeness" is interpreted for this feature as: all DataHub
services healthy (SC-004) and UI accessible (SC-002). Justified exception; no
violation.*

## Project Structure

### Documentation (this feature)

```text
specs/001-datahub-gcp-deploy/
├── plan.md              # This file
├── research.md          # Phase 0 research output
├── data-model.md        # Phase 1 entity/config model
├── quickstart.md        # Phase 1 validation guide
├── contracts/           # Phase 1 interface contracts
│   ├── operator-commands.md   # Operator command sequence
│   ├── env-schema.md          # .env file required variables
│   └── tofu-variables.md      # OpenTofu input variables
└── tasks.md             # Phase 2 output (/speckit-tasks — NOT created here)
```

### Source Code (repository root)

```text
deploy/
├── tofu/                          # OpenTofu GCP provisioning
│   ├── main.tf                    # VM, disk, firewall, service account, IAM, APIs
│   ├── variables.tf               # Input variables with defaults
│   ├── outputs.tf                 # External IP, SSH command, tunnel URL placeholder
│   ├── versions.tf                # Provider and OpenTofu version pins
│   └── terraform.tfvars.example   # Template for operator-supplied values
├── docker-compose/
│   ├── docker-compose.yml         # DataHub full stack + cloudflared container
│   └── .env.example               # Required environment variables template
└── scripts/
    └── setup-host.sh              # Docker install, user setup, stack directory init

docs/
├── quickstart.md                  # End-to-end operator deployment guide
└── runbooks/
    ├── tunnel-restart.md          # Recovering from Cloudflare Tunnel failure
    └── disk-full.md               # Handling disk capacity pressure
```

**Structure Decision**: Pure infrastructure layout under `deploy/`. No application
`src/` directories. Mirrors the constitution's `deploy/` directory convention and the
constitution's Technical Standards section.

## Complexity Tracking

> All constitution gates pass. No complexity justification required.
