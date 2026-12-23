variable "project_id" {
  type        = string
  description = "Project that holds the key and runs the cluster."
}

variable "project_number" {
  type        = string
  description = "Numeric project number (digits only); it appears in the principal of the Kubernetes ServiceAccount."

  validation {
    condition     = can(regex("^[0-9]+$", var.project_number))
    error_message = "project_number must be digits only."
  }
}

variable "region" {
  type        = string
  description = "Region of the key ring: the cluster's region."
  default     = "europe-west1"
}

variable "kms_key_ring_name" {
  type        = string
  description = "Name of the KMS key ring that holds the unseal key."
  default     = "openbao"
}

variable "kms_key_name" {
  type        = string
  description = "Name of the KMS key that unseals OpenBao."
  default     = "unseal"
}

variable "rotation_period" {
  type        = string
  description = "Rotation period in seconds (default 90 days). Old versions stay enabled: OpenBao needs them."
  default     = "7776000s"
}

variable "namespace" {
  type        = string
  description = "Kubernetes namespace of OpenBao."
  default     = "openbao"
}

variable "service_account_name" {
  type        = string
  description = "Kubernetes ServiceAccount of OpenBao."
  default     = "openbao"
}

variable "alert_email" {
  type        = string
  description = "E-mail address that the alert on the key notifies."
  sensitive   = true
}
