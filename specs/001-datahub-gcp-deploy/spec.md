# Feature Specification: DataHub GCP Single-VM Deployment with Cloudflare Tunnel

**Feature Branch**: `001-datahub-gcp-deploy`

**Created**: 2026-06-28

**Status**: Draft

**Input**: User description: "Provision the DataHub stack on a single VM instance on GCP,
integrated with Cloudflare Tunnels for secure internet access. Deliver OpenTofu
configuration to provision the GCP instance and supporting services, a shell script to
prepare the host, and a Docker Compose file to run the full DataHub stack with minimal
operator effort."

## User Scenarios & Testing *(mandatory)*

### User Story 1 — Bootstrap a Production-Ready DataHub Instance (Priority: P1)

An operator (DevOps engineer or data platform admin) starts from a clean GCP project
and deploys a fully functional DataHub instance, accessible from the internet, by
following a documented sequence of at most 3 commands. The deployment uses Cloudflare
Tunnel so no inbound firewall ports need to be opened. Host preparation (Docker
installation, runtime configuration) runs automatically via a GCP VM metadata startup
script on first boot — no manual SSH step required.

**Why this priority**: This is the primary objective. Without a working deployment,
no other story has value.

**Independent Test**: Run `tofu apply` against an empty GCP project. Verify startup
script completion via serial port output. Copy `.env` to the VM and start the compose
stack. Confirm the DataHub UI is reachable at the Cloudflare-issued public URL within
20 minutes. No other test dependencies required.

**Acceptance Scenarios**:

1. **Given** a GCP project with billing enabled and Cloudflare account with a registered
   domain, **When** the operator runs the provisioning sequence (init → apply → stack up),
   **Then** the DataHub UI is accessible at `https://<subdomain>.<domain>` within
   20 minutes.
2. **Given** the DataHub instance is running, **When** an operator visits the public URL
   without VPN or SSH tunnelling, **Then** the DataHub login page loads correctly over
   HTTPS.
3. **Given** all DataHub containers started, **When** the operator checks container
   health, **Then** all services report healthy within 5 minutes.
4. **Given** the stack is already running, **When** the operator re-runs provisioning
   commands without changes, **Then** no resources are recreated and no service restarts
   occur (idempotent).

---

### User Story 2 — Secure, Zero-Open-Port Internet Exposure (Priority: P2)

The DataHub UI and API are reachable from the public internet exclusively via a
Cloudflare Tunnel. No inbound TCP ports are open on the GCP VM firewall. Outbound
connections from the VM to Cloudflare are the only required network path.

**Why this priority**: Security principle III of this project's constitution requires
that the DataHub UI is never directly reachable without an authentication/proxy
gateway. Cloudflare Tunnel fulfils this requirement by design.

**Independent Test**: After deployment, run a port scan against the VM's public IP.
Confirm no inbound ports (22, 80, 443, 9002, 9200, etc.) are reachable from the
internet. Confirm DataHub UI still loads via the Cloudflare URL.

**Acceptance Scenarios**:

1. **Given** the VM is deployed, **When** a port scan is performed against the VM's
   public IP from an external network, **Then** zero open inbound ports are returned.
2. **Given** the Cloudflare Tunnel is configured, **When** an operator accesses the
   DataHub URL from any browser, **Then** the request is served via Cloudflare (HTTPS)
   and never hits the VM's public IP directly.
3. **Given** an operator needs SSH access, **When** they connect, **Then** access is
   possible only via Identity-Aware Proxy (IAP) using GCP OS Login — authenticated
   via GCP identity, no SSH key files, no open port 22.

---

### User Story 3 — Day-2 Operations: Update and Re-Deploy (Priority: P3)

An operator can update the DataHub version or configuration and re-deploy the stack
without restarting the VM or losing existing metadata. The rollback path is documented
and verified.

**Why this priority**: A deployment artifact that cannot be upgraded or rolled back
safely becomes a liability. This story ensures the deliverables support the full
operations lifecycle, not just initial setup.

**Independent Test**: Change the DataHub image tag in the Docker Compose file, re-run
the stack update command, and confirm the new version is running without data loss. Then
roll back to the previous tag and verify the original metadata is intact.

**Acceptance Scenarios**:

1. **Given** the DataHub stack is running, **When** the operator updates the Docker
   Compose image tags and re-runs the update command, **Then** only the changed
   services restart and no metadata is lost.
2. **Given** a failed update, **When** the operator runs the rollback command,
   **Then** the previous version is restored and the UI is accessible within 5 minutes.
3. **Given** an updated OpenTofu configuration (e.g., VM machine type change), **When**
   the operator runs `tofu apply`, **Then** only the affected GCP resource is modified
   and the stack continues to run.

---

### Edge Cases

- What happens when the Cloudflare Tunnel daemon crashes or loses connectivity?
  DataHub must continue running locally; the tunnel restarts automatically via the
  container restart policy.
- What happens if the VM disk fills up (Elasticsearch / Kafka logs)?
  Operator must be alerted before capacity is exhausted; the guide MUST document
  disk sizing recommendations.
- What happens if the GCP VM is stopped and restarted?
  The DataHub stack and Cloudflare Tunnel MUST restart automatically on VM boot.
- What if the operator runs provisioning in a GCP project where the required APIs are
  not enabled? The provisioning tooling MUST enable required APIs or surface a clear
  error with the remediation step.
- What if the VM startup script fails to complete before the operator proceeds to
  start the Docker Compose stack? The operator MUST verify startup script completion
  via GCP serial port output (`gcloud compute instances get-serial-port-output`) and
  may re-trigger the script via SSH if necessary.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The infrastructure code MUST provision: (a) a GCP virtual machine
  instance with configurable machine type and disk size; (b) a GCS bucket for remote
  OpenTofu state storage — using a declarative IaC tool.
- **FR-002**: The infrastructure code MUST configure: (a) a GCP service account with
  minimum required IAM roles (`roles/logging.logWriter`, `roles/monitoring.metricWriter`);
  (b) an OS Login IAM binding granting operators `roles/compute.osLogin` for SSH access;
  (c) a firewall rule blocking all inbound traffic except IAP SSH (TCP 22 from
  `35.235.240.0/20`); (d) VM metadata `enable-oslogin = true`. The VM retains an
  ephemeral external IP; all inbound traffic is blocked by firewall rules (lower-cost
  option — no Cloud NAT required).
- **FR-003**: The infrastructure code MUST enable all required GCP APIs as part of
  provisioning: `compute.googleapis.com`, `iap.googleapis.com`,
  `cloudresourcemanager.googleapis.com`, `oslogin.googleapis.com`,
  `storage.googleapis.com`.
- **FR-004**: The host preparation steps MUST be embedded as a GCP VM metadata startup
  script, running automatically on first boot to install all software dependencies
  (Docker Engine, Docker Compose plugin) and configure the runtime environment without
  requiring manual operator SSH access.
- **FR-005**: The startup script MUST configure Docker daemon to start automatically
  on VM boot (`systemctl enable docker`) so the DataHub stack recovers after any VM
  reboot without operator intervention.
- **FR-006**: The Docker Compose configuration MUST bring up the complete DataHub
  stack including all required backing services (metadata store, search engine,
  message broker).
- **FR-007**: The Docker Compose configuration MUST include health checks and restart
  policies for all services.
- **FR-008**: All secrets (Cloudflare tunnel token, DataHub internal secrets —
  GMS secret key, frontend session key, database passwords) MUST be injected via
  environment variables or a `.env` file excluded from version control; no secrets
  committed to the repository. GCP authentication is provided via the VM's
  instance-attached service account — no JSON key file is needed or stored.
- **FR-009**: An operator MUST be able to deploy the full stack by following no more
  than 3 documented commands after cloning the repository: (1) `tofu init && tofu apply`,
  (2) create and copy `.env` to the VM, (3) `docker compose up -d`. Host preparation
  is automatic via the VM startup script.
- **FR-010**: The entire stack MUST start automatically when the VM is rebooted,
  without operator intervention.
- **FR-011**: The deployment guide MUST document disk sizing, scaling limits, and
  backup recommendations for the single-VM topology.
- **FR-012**: Re-running any provisioning or deployment command on an already-deployed
  system MUST be safe (idempotent — no duplicate resources, no data loss).

### Key Entities *(include if feature involves data)*

- **GCP VM Instance**: The single compute node hosting all DataHub services; key
  attributes are machine type, disk size, OS image, region, and OS Login enabled.
  Retains an ephemeral external IP; all inbound access blocked by firewall (except
  IAP SSH from `35.235.240.0/20`).
- **GCS State Bucket**: A Cloud Storage bucket that stores OpenTofu remote state,
  enabling reproducible and team-shareable infrastructure management.
- **Cloudflare Tunnel**: A persistent outbound connector from the VM to Cloudflare's
  edge network; routes public HTTPS traffic to the DataHub frontend port on the VM
  without exposing any inbound ports.
- **DataHub Stack**: The collection of containerized services (metadata service,
  frontend, event consumers, search engine, message broker, metadata store) that
  together form the DataHub application.
- **Host Configuration**: The set of packages, system services, and environment
  configuration applied to the VM automatically via the GCP metadata startup script
  on first boot.
- **Secrets Bundle**: The set of credentials and tokens required at runtime,
  stored outside version control and injected at deployment time.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: An operator with no prior experience with this project can deploy a
  running DataHub instance by following the guide in under 30 minutes (excluding
  account setup time for GCP and Cloudflare).
- **SC-002**: The DataHub UI is accessible at a Cloudflare-protected public URL
  within 5 minutes of the Docker Compose stack reaching healthy status.
- **SC-003**: A port scan of the VM's public IP returns zero open inbound ports.
- **SC-004**: All DataHub services report healthy status within 5 minutes of the
  compose stack starting on a cold boot.
- **SC-005**: Re-running the full deployment sequence on a live system causes zero
  service restarts and zero data loss (idempotency verified).
- **SC-006**: The DataHub stack and Cloudflare Tunnel resume automatically after VM
  reboot within 3 minutes, without operator action.
- **SC-007**: Updating the DataHub version requires changing no more than 1 file
  and re-running 1 command.

## Assumptions

- The operator has a GCP project with billing enabled and appropriate IAM permissions
  (Project Editor or Owner) before running the provisioning steps.
- The operator has a Cloudflare account with a registered domain and has generated a
  Cloudflare Tunnel token before running the host preparation script.
- The target region and machine type are configurable as input variables; defaults
  are chosen for cost-effective lab use (e.g., `e2-standard-4`, 100 GB SSD).
- SSH access to the VM is managed via GCP Identity-Aware Proxy (IAP) with OS Login
  enabled (`enable-oslogin = true`); operators authenticate via their GCP identity —
  no SSH key files to manage or rotate.
- A GCS bucket for OpenTofu remote state is provisioned as part of the IaC stack;
  the bucket name is derived from the GCP project ID to ensure global uniqueness.
- The VM retains an ephemeral external IP address; all inbound TCP traffic is blocked
  by GCP firewall rules. This is the lower-cost option — no Cloud NAT resource charges.
- No GCP Cloud Monitoring alert policies are provisioned; lab-scale observability is
  provided by Docker health checks (`docker compose ps`), container logs, and the
  operational runbooks.
- A single VM deployment is the target topology; high availability and multi-node
  clustering are explicitly out of scope for this feature.
- DataHub's existing Docker Compose quickstart is used as the basis for the compose
  configuration; customizations are limited to health checks, restart policies,
  resource limits, and environment variable injection.
- Persistent data (Elasticsearch indices, MySQL data, Kafka logs) is stored on the
  VM's attached disk; no external managed database is provisioned in this feature.
- The Cloudflare Tunnel exposes only the DataHub frontend port; direct API access
  from external clients is out of scope for this feature.
- The `.env` file pattern is used for secrets; integration with GCP Secret Manager
  or Vault is out of scope but noted as a recommended next step.

## Clarifications

### Session 2026-06-28

- Q: Should OpenTofu provision a GCS bucket for remote Terraform state storage? → A: Yes — provision a GCS bucket for remote state (adds `google_storage_bucket` + `backend "gcs"` block to OpenTofu config).
- Q: Should the VM have no external IP (Cloud NAT) or retain an ephemeral external IP? → A: Retain ephemeral external IP — all inbound traffic blocked by GCP firewall; lower cost (no Cloud NAT resource charges).
- Q: Should host preparation run via GCP VM metadata startup script or manual SSH? → A: GCP VM metadata startup script — runs automatically on first boot; reduces operator commands to ≤3.
- Q: Should OpenTofu provision GCP Cloud Monitoring alert policies? → A: No — rely on Docker health checks and operational runbooks for lab-scale observability.
- Q: Should SSH authentication use GCP OS Login or project-level SSH keys? → A: GCP OS Login — `enable-oslogin = true` on VM; `roles/compute.osLogin` IAM binding; no SSH key files to manage.
