output "service_url" {
  description = "Die URL des bereitgestellten Cloud Run Services"
  value       = google_cloud_run_v2_service.app.uri
}

output "artifact_registry_repo" {
  description = "Das erstellte Artifact Registry Repository"
  value       = google_artifact_registry_repository.workshop_repo.name
}

output "cloudbuild_service_account" {
  description = "E-Mail des Cloud Build Service Accounts"
  value       = google_service_account.cloudbuild_sa.email
}

output "cloudrun_service_account" {
  description = "E-Mail des Cloud Run Runtime Service Accounts"
  value       = google_service_account.cloudrun_sa.email
}

output "vpc_network_name" {
  description = "Name des benutzerdefinierten VPC-Netzwerks"
  value       = google_compute_network.custom_vpc.name
}

output "storage_bucket_name" {
  description = "Name des erstellten Cloud Storage Buckets"
  value       = google_storage_bucket.app_bucket.name
}
