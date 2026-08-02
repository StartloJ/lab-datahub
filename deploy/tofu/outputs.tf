output "vm_external_ip" {
  description = "VM's external IP address. Used for IAP SSH path only — not for DataHub access."
  value       = google_compute_instance.datahub_vm.network_interface[0].access_config[0].nat_ip
}

output "ssh_command" {
  description = "Ready-to-run gcloud IAP SSH command."
  value       = "gcloud compute ssh ${google_compute_instance.datahub_vm.name} --tunnel-through-iap --zone=${var.zone}"
}

output "state_bucket_name" {
  description = "Name of the GCS bucket provisioned for OpenTofu remote state."
  value       = google_storage_bucket.tofu_state.name
}
