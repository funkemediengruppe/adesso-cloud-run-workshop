variable "project_id" {
  type        = string
  description = "Die Google Cloud Project ID"
}

variable "region" {
  type        = string
  description = "Die Google Cloud Region (z.B. europe-west3)"
  default     = "europe-west3"
}

variable "name_prefix" {
  type        = string
  description = "Praefix fuer alle Ressourcennamen (z.B. dein Name)"
}

variable "container_image" {
  type        = string
  description = "Das vollstaendige Container-Image (z.B. us-docker.pkg.dev/cloudrun/container/hello oder dein eigenes Artifact Registry Image)"
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}
