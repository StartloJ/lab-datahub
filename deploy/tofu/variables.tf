variable "project_id" {
  description = "GCP project ID"
  type        = string
}

variable "operator_email" {
  description = "GCP account email of the operator; granted roles/iap.tunnelResourceAccessor and roles/compute.osLogin"
  type        = string
}

variable "region" {
  description = "GCP region for the VM and GCS bucket"
  type        = string
  default     = "asia-southeast1"
}

variable "zone" {
  description = "GCP zone for the VM"
  type        = string
  default     = "asia-southeast1-a"
}

variable "machine_type" {
  description = "VM machine type. Use e2-standard-8 for 32 GB RAM (comfortable lab use)."
  type        = string
  default     = "e2-standard-4"
}

variable "disk_size_gb" {
  description = "Boot disk size in GB (SSD). Minimum 80; recommended 100."
  type        = number
  default     = 100
}

variable "os_image" {
  description = "GCP OS image family/project."
  type        = string
  default     = "ubuntu-os-cloud/ubuntu-2604-lts-amd64"
}

variable "vm_name" {
  description = "VM instance name (also used in firewall tags)."
  type        = string
  default     = "datahub-lab"
}

variable "network" {
  description = "VPC network name."
  type        = string
  default     = "default"
}
