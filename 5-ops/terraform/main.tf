# ------------------------------------------------------------------------------
# 1. Artifact Registry (Aufgabe 0)
# ------------------------------------------------------------------------------
resource "google_artifact_registry_repository" "workshop_repo" {
  location      = var.region
  repository_id = "${var.name_prefix}-repo"
  description   = "Docker repository für den Cloud Run Workshop"
  format        = "DOCKER"
}

# ------------------------------------------------------------------------------
# 2. Service Accounts & Least Privilege IAM (Aufgabe 1)
# ------------------------------------------------------------------------------

# Cloud Build Service Account
resource "google_service_account" "cloudbuild_sa" {
  account_id   = "${var.name_prefix}-cloudbuild-sa"
  display_name = "${var.name_prefix}-cloudbuild-sa"
  description  = "Dedizierter Build Service Account für Cloud Build"
}

# Minimalrollen für Cloud Build SA
resource "google_project_iam_member" "cloudbuild_logging" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.cloudbuild_sa.email}"
}

resource "google_project_iam_member" "cloudbuild_artifactregistry" {
  project = var.project_id
  role    = "roles/artifactregistry.writer"
  member  = "serviceAccount:${google_service_account.cloudbuild_sa.email}"
}

resource "google_project_iam_member" "cloudbuild_storage" {
  project = var.project_id
  role    = "roles/storage.objectUser"
  member  = "serviceAccount:${google_service_account.cloudbuild_sa.email}"
}

# Cloud Run Runtime Service Account
resource "google_service_account" "cloudrun_sa" {
  account_id   = "${var.name_prefix}-cloudrun-sa"
  display_name = "${var.name_prefix}-cloudrun-sa"
  description  = "Dedizierter Runtime Service Account für Cloud Run"
}

# ------------------------------------------------------------------------------
# 3. VPC-Netzwerk & Subnetz für Direct VPC Egress (Aufgabe 2)
# ------------------------------------------------------------------------------
resource "google_compute_network" "custom_vpc" {
  name                    = "${var.name_prefix}-vpc"
  auto_create_subnetworks = false
  description             = "VPC für Cloud Run Direct VPC Egress"
}

resource "google_compute_subnetwork" "custom_subnet" {
  name          = "${var.name_prefix}-subnet"
  ip_cidr_range = "10.0.0.0/24"
  region        = var.region
  network       = google_compute_network.custom_vpc.id
  description   = "Subnetz für Cloud Run Instanzen"
}

# ------------------------------------------------------------------------------
# 4. Cloud Storage Bucket & Volume Mount IAM (Aufgabe 3)
# ------------------------------------------------------------------------------
resource "google_storage_bucket" "app_bucket" {
  name                        = "${var.project_id}-${var.name_prefix}-storage"
  location                    = var.region
  uniform_bucket_level_access = true
  force_destroy               = true
}

# IAM-Rolle für den Runtime Service Account auf dem Bucket
resource "google_storage_bucket_iam_member" "runtime_storage_access" {
  bucket = google_storage_bucket.app_bucket.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.cloudrun_sa.email}"
}

# ------------------------------------------------------------------------------
# 5. Cloud Run v2 Service (Zusammenfassung aller Features)
# ------------------------------------------------------------------------------
resource "google_cloud_run_v2_service" "app" {
  name     = "${var.name_prefix}-full-setup"
  location = var.region

  deletion_protection = false

  template {
    service_account       = google_service_account.cloudrun_sa.email
    execution_environment = "EXECUTION_ENVIRONMENT_GEN2"

    # Direct VPC Egress
    vpc_access {
      egress = "PRIVATE_RANGES_ONLY"
      network_interfaces {
        network    = google_compute_network.custom_vpc.id
        subnetwork = google_compute_subnetwork.custom_subnet.id
      }
    }

    containers {
      image = var.container_image

      ports {
        container_port = 8080
      }

      env {
        name  = "STORAGE_MOUNT_PATH"
        value = "/mnt/storage"
      }

      # Cloud Storage Volume Mount
      volume_mounts {
        name       = "storage-volume"
        mount_path = "/mnt/storage"
      }

      # HTTP Startup Probe
      startup_probe {
        initial_delay_seconds = 0
        timeout_seconds       = 1
        period_seconds        = 2
        failure_threshold     = 10
        http_get {
          path = "/healthz"
          port = 8080
        }
      }
    }

    # Definition des GCS-Volumes
    volumes {
      name = "storage-volume"
      gcs {
        bucket    = google_storage_bucket.app_bucket.name
        read_only = false
      }
    }
  }

  depends_on = [
    google_project_iam_member.cloudbuild_logging,
    google_storage_bucket_iam_member.runtime_storage_access,
  ]
}

# ------------------------------------------------------------------------------
# 6. IAM Invoker Policy (Oeffentlicher oder geschuetzter Zugriff)
# ------------------------------------------------------------------------------
resource "google_cloud_run_v2_service_iam_member" "public_access" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.app.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
