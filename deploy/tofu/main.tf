# ── GCP APIs ─────────────────────────────────────────────────────────────────

locals {
  required_apis = [
    "compute.googleapis.com",
    "iap.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "oslogin.googleapis.com",
    "storage.googleapis.com",
  ]
}

resource "google_project_service" "apis" {
  for_each = toset(local.required_apis)

  project            = var.project_id
  service            = each.key
  disable_on_destroy = false

  depends_on = []
}

# ── GCS Remote State Bucket ───────────────────────────────────────────────────

resource "google_storage_bucket" "tofu_state" {
  name     = "${var.project_id}-tofu-state"
  location = upper(var.region)
  project  = var.project_id

  versioning {
    enabled = true
  }

  uniform_bucket_level_access = true
  force_destroy               = false

  depends_on = [google_project_service.apis]
}

# ── Service Account ───────────────────────────────────────────────────────────

resource "google_service_account" "datahub_sa" {
  account_id   = "datahub-lab-sa"
  display_name = "DataHub Lab VM"
  project      = var.project_id

  depends_on = [google_project_service.apis]
}

# ── IAM: SA roles (logging + monitoring) ─────────────────────────────────────

resource "google_project_iam_member" "sa_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.datahub_sa.email}"
}

resource "google_project_iam_member" "sa_metric_writer" {
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.datahub_sa.email}"
}

# ── IAM: Operator access (IAP SSH + OS Login) ────────────────────────────────

resource "google_project_iam_member" "operator_iap" {
  project = var.project_id
  role    = "roles/iap.tunnelResourceAccessor"
  member  = "user:${var.operator_email}"
}

resource "google_project_iam_member" "operator_oslogin" {
  project = var.project_id
  role    = "roles/compute.osAdminLogin"
  member  = "user:${var.operator_email}"
}

# ── Firewall: Cloudflare ingress (HTTP/HTTPS from Cloudflare edge IPs) ────────
# Source: https://www.cloudflare.com/ips/
# Allows Cloudflare's edge network to reach the VM on ports 80 and 443.
# Restrict to Cloudflare IPs only so the origin is never reachable from the
# public internet directly.

resource "google_compute_firewall" "cloudflare_ingress_ipv4" {
  name    = "${var.vm_name}-allow-cloudflare-ipv4"
  network = var.network
  project = var.project_id

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = [
    # Cloudflare IPv4 — https://www.cloudflare.com/ips-v4
    "173.245.48.0/20",
    "103.21.244.0/22",
    "103.22.200.0/22",
    "103.31.4.0/22",
    "141.101.64.0/18",
    "108.162.192.0/18",
    "190.93.240.0/20",
    "188.114.96.0/20",
    "197.234.240.0/22",
    "198.41.128.0/17",
    "162.158.0.0/15",
    "104.16.0.0/13",
    "104.24.0.0/14",
    "172.64.0.0/13",
    "131.0.72.0/22",
  ]

  target_tags = [var.vm_name]

  depends_on = [google_project_service.apis]
}

resource "google_compute_firewall" "cloudflare_ingress_ipv6" {
  name    = "${var.vm_name}-allow-cloudflare-ipv6"
  network = var.network
  project = var.project_id

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = [
    # Cloudflare IPv6 — https://www.cloudflare.com/ips-v6
    "2400:cb00::/32",
    "2606:4700::/32",
    "2803:f800::/32",
    "2405:b500::/32",
    "2405:8100::/32",
    "2a06:98c0::/29",
    "2c0f:f248::/32",
  ]

  target_tags = [var.vm_name]

  depends_on = [google_project_service.apis]
}

# ── Firewall: IAP SSH only ────────────────────────────────────────────────────
# No other inbound ports are opened. All DataHub traffic flows outbound via
# Cloudflare Tunnel. Direct access to ports 8080/9002/9200 is blocked.

resource "google_compute_firewall" "iap_ssh" {
  name    = "${var.vm_name}-allow-iap-ssh"
  network = var.network
  project = var.project_id

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # 35.235.240.0/20 is the IAP TCP forwarding CIDR range (GCP-managed).
  source_ranges = ["35.235.240.0/20"]
  target_tags   = [var.vm_name]

  depends_on = [google_project_service.apis]
}

# ── VM Instance ───────────────────────────────────────────────────────────────

resource "google_compute_instance" "datahub_vm" {
  name         = var.vm_name
  machine_type = var.machine_type
  zone         = var.zone
  project      = var.project_id
  tags         = [var.vm_name]

  boot_disk {
    initialize_params {
      image = var.os_image
      size  = var.disk_size_gb
      type  = "hyperdisk-balanced" # or "pd-ssd" for faster I/O
    }
  }

  network_interface {
    network = var.network
    # Ephemeral external IP — no Cloud NAT charges; all inbound blocked by firewall.
    access_config {}
  }

  metadata = {
    "enable-oslogin" = "TRUE"
    "startup-script" = file("${path.module}/../scripts/setup-host.sh")
  }

  scheduling {
    provisioning_model          = "SPOT"
    preemptible                 = true
    automatic_restart           = false
    instance_termination_action = "STOP"
    on_host_maintenance         = "TERMINATE"
  }

  service_account {
    email  = google_service_account.datahub_sa.email
    scopes = ["cloud-platform"]
  }

  depends_on = [
    google_project_service.apis,
    google_compute_firewall.iap_ssh,
  ]
}
