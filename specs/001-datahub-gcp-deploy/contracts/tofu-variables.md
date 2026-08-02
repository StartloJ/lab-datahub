# Contract: OpenTofu Input Variables

**Feature**: `001-datahub-gcp-deploy`

This document defines the complete interface for the OpenTofu configuration in
`deploy/tofu/`. Operators supply values via `terraform.tfvars` (copied from
`terraform.tfvars.example`).

---

## Required Variables (no default — must be provided)

| Variable | Type | Description |
|----------|------|-------------|
| `project_id` | `string` | GCP project ID (e.g., `my-datahub-project`) |
| `operator_email` | `string` | GCP account email of the operator; granted `roles/iap.tunnelResourceAccessor` and `roles/compute.osLogin` for IAP SSH access |

---

## Optional Variables (with defaults)

| Variable | Type | Default | Description |
|----------|------|---------|-------------|
| `region` | `string` | `"asia-southeast1"` | GCP region for the VM |
| `zone` | `string` | `"asia-southeast1-a"` | GCP zone for the VM |
| `machine_type` | `string` | `"e2-standard-4"` | VM machine type. Use `e2-standard-8` for comfortable lab use. |
| `disk_size_gb` | `number` | `100` | Boot disk size in GB (SSD). Minimum 80; recommended 100. |
| `os_image` | `string` | `"ubuntu-os-cloud/ubuntu-2204-lts"` | OS image family/project. |
| `vm_name` | `string` | `"datahub-lab"` | VM instance name (also used in firewall tags). |
| `network` | `string` | `"default"` | VPC network name. |
| `environment_label` | `string` | `"lab"` | GCP resource label for `environment` tag. |

---

## Outputs

| Output | Type | Description |
|--------|------|-------------|
| `vm_external_ip` | `string` | VM's external IP. Used only for IAP SSH path — not for DataHub access. |
| `ssh_command` | `string` | Ready-to-run `gcloud compute ssh` command with `--tunnel-through-iap`. |
| `state_bucket_name` | `string` | Name of the GCS bucket provisioned for OpenTofu remote state. Use this value when activating `backend.tf.example`. |

---

## terraform.tfvars.example (committed to repository)

```hcl
# Required
project_id     = "YOUR_GCP_PROJECT_ID"
operator_email = "YOUR_GCP_EMAIL@example.com"

# Optional — change from defaults as needed
region       = "asia-southeast1"
zone         = "asia-southeast1-a"
machine_type = "e2-standard-4"   # or "e2-standard-8" for 32GB RAM
disk_size_gb = 100
vm_name      = "datahub-lab"
```

---

## GCP Resources Created

Running `tofu apply` creates the following resources:

| Resource Type | Name / ID | Notes |
|---------------|-----------|-------|
| `google_project_service` × 5 | compute, iap, cloudresourcemanager, oslogin, storage | Idempotent; safe to re-enable |
| `google_storage_bucket` | `<project_id>-tofu-state` | Remote state bucket; versioning enabled |
| `google_service_account` | `datahub-lab-sa@<project>.iam.gserviceaccount.com` | VM identity |
| `google_project_iam_member` (SA) | SA → logging.logWriter, monitoring.metricWriter | Minimum VM roles |
| `google_project_iam_member` (operator) | operator → iap.tunnelResourceAccessor, compute.osLogin | IAP SSH + OS Login |
| `google_compute_instance` | `<vm_name>` | Ubuntu 22.04 LTS, SSD boot disk, startup script |
| `google_compute_firewall` | `<vm_name>-allow-iap-ssh` | TCP 22 from `35.235.240.0/20` only |

**Not created** (by design):
- External load balancer (not needed — Cloudflare Tunnel handles ingress)
- Static external IP (not needed — tunnel is bound to tunnel ID, not IP)
- Cloud SQL / Memorystore (DataHub uses local containers for all persistence)
- Cloud NAT (VM retains an ephemeral external IP for outbound Cloudflare connections)

---

## Idempotency Guarantee

`tofu apply` is idempotent. Running it a second time with the same `terraform.tfvars`
produces:

```
No changes. Your infrastructure matches the configuration.
```

Changing `machine_type` triggers an in-place update (VM restart); all other variables
are update-safe.
