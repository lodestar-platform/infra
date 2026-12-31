variable "project_id" {
  type        = string
  description = "Project that holds the buckets and runs the cluster."
}

variable "region" {
  type        = string
  description = "Location of both buckets: the cluster's region."
  default     = "europe-west1"
}

variable "velero_namespace" {
  type        = string
  description = "Kubernetes namespace of Velero."
  default     = "velero"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.velero_namespace))
    error_message = "velero_namespace must be a Kubernetes name: lowercase letters, digits and -."
  }
}

variable "velero_service_account_name" {
  type        = string
  description = "Kubernetes ServiceAccount of Velero."
  default     = "velero"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.velero_service_account_name))
    error_message = "velero_service_account_name must be a Kubernetes name: lowercase letters, digits and -."
  }
}

variable "bundle_namespace" {
  type        = string
  description = "Kubernetes namespace of the job that uploads the bundle."
  default     = "platform-backup"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.bundle_namespace))
    error_message = "bundle_namespace must be a Kubernetes name: lowercase letters, digits and -."
  }
}

variable "bundle_service_account_name" {
  type        = string
  description = "Kubernetes ServiceAccount of the job that uploads the bundle."
  default     = "deploy-bundle"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.bundle_service_account_name))
    error_message = "bundle_service_account_name must be a Kubernetes name: lowercase letters, digits and -."
  }
}

variable "bundle_retention_lock_enabled" {
  type        = bool
  description = "Lock the bundle bucket's retention policy. A lock can never be taken back."
  default     = false
}
