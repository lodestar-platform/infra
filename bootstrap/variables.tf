variable "project_id" {
  type        = string
  description = "GCP project that holds the state bucket and the KMS key."
}

variable "region" {
  type        = string
  description = "Location of the bucket and the key ring."
  default     = "europe-west1"
}

variable "state_bucket_name" {
  type        = string
  description = "Globally unique name of the state bucket."

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be 3-63 characters: lowercase letters, digits, '-', '_' or '.', starting and ending with a letter or digit."
  }

  validation {
    condition     = !strcontains(var.state_bucket_name, "..")
    error_message = "state_bucket_name must not contain two consecutive dots."
  }
}

variable "kms_key_ring_name" {
  type        = string
  description = "Name of the KMS key ring."
  default     = "tofu-state"
}

variable "kms_key_name" {
  type        = string
  description = "Name of the KMS key used for OpenTofu state encryption."
  default     = "tofu-state"
}

variable "kms_rotation_period" {
  type        = string
  description = "Automatic key rotation period, in seconds (default 90 days)."
  default     = "7776000s"

  validation {
    condition     = can(regex("^[0-9]+s$", var.kms_rotation_period)) && tonumber(trimsuffix(var.kms_rotation_period, "s")) >= 86400
    error_message = "kms_rotation_period must be whole seconds with an 's' suffix (for example 7776000s) and at least 86400s (one day)."
  }
}

variable "bucket_cmek_enabled" {
  type        = bool
  description = "Also encrypt the bucket's objects with the KMS key (default encryption)."
  default     = false
}

variable "state_admins" {
  type        = list(string)
  description = "IAM members (for example a CI identity) allowed to use the bucket and the key."
  default     = []

  validation {
    condition     = !anytrue([for m in var.state_admins : contains(["allUsers", "allAuthenticatedUsers"], m)])
    error_message = "state_admins must not contain allUsers or allAuthenticatedUsers."
  }
}

variable "noncurrent_versions_kept" {
  type        = number
  description = "Newer versions that must exist before an old version may be deleted."
  default     = 20

  validation {
    condition     = var.noncurrent_versions_kept > 0
    error_message = "noncurrent_versions_kept must be positive."
  }
}

variable "noncurrent_days" {
  type        = number
  description = "Days a version must have been noncurrent before it may be deleted."
  default     = 90

  validation {
    condition     = var.noncurrent_days > 0
    error_message = "noncurrent_days must be positive."
  }
}

variable "project_number" {
  type        = string
  description = "Numeric project number (digits only); it appears in the CI principal member strings."
}

variable "billing_account" {
  type        = string
  description = "Billing account ID (XXXXXX-XXXXXX-XXXXXX); the planner reads it, the applier manages the budget on it."
}

variable "github_owner_id" {
  type        = string
  description = "Numeric GitHub owner ID of this infrastructure repository (digits only). Required until ci_github_owner_id is removed; set this one."
  default     = null

  validation {
    condition     = var.github_owner_id != null || var.ci_github_owner_id != null
    error_message = "Set github_owner_id (ci_github_owner_id is its deprecated name)."
  }
}

variable "ci_github_owner_id" {
  type        = string
  description = "Deprecated (until 2027-01-15): use github_owner_id."
  default     = null
}

variable "ci_github_repo_id" {
  type        = string
  description = "Numeric ID of this infrastructure repository (digits only)."
}

variable "applier_enabled" {
  type        = bool
  description = "Create the CI applier (its own pool, service account and conditioned grants). null falls back to enable_applier, then false."
  default     = null
}

variable "enable_applier" {
  type        = bool
  description = "Deprecated (until 2027-01-15): use applier_enabled."
  default     = false
}

variable "planner_admits_apply" {
  type        = bool
  description = "Extend the planner's provider condition to admit apply.yml on main (an in-place update)."
  default     = false
}

variable "import_ci_planner" {
  type        = bool
  description = "Import the existing planner (true for the apps project, whose planner envs/apps created). False only for a project without a planner, and in the mock tests. False on the apps project fails closed: the creates conflict with the live objects, and any create under module.ci_planner is a stop."
  default     = true
}

variable "openbao_alert_email" {
  type        = string
  description = "E-mail address that the alert on the OpenBao unseal key notifies."
  sensitive   = true
}

variable "openbao_alerts_enabled" {
  type        = bool
  description = "Create the alerts on OpenBao's log lines. Turn on once OpenBao runs on the cluster."
  default     = false
}

variable "openbao_alerts_cluster_name" {
  type        = string
  description = "Name of the GKE cluster whose OpenBao the alerts watch."
  default     = "apps"
}

variable "platform_alerts_enabled" {
  type        = bool
  description = "Create the alerts on the platform's watches and policies. Turn on once the platform runs on the cluster."
  default     = false
}

variable "platform_alerts_cluster_name" {
  type        = string
  description = "Name of the GKE cluster whose platform the alerts watch."
  default     = "apps"
}

variable "platform_alerts_velero_backup_enabled" {
  type        = bool
  description = "With platform_alerts_enabled: also alert on a Velero schedule without a good backup. Turn on once Velero's schedules run."
  default     = false
}

variable "platform_alerts_deploy_bundle_enabled" {
  type        = bool
  description = "With platform_alerts_enabled: also alert on a night without a bundle of the deploy repository. Turn on once the job runs."
  default     = false
}

variable "platform_backups_enabled" {
  type        = bool
  description = "Create the buckets for Velero and the deploy bundle and their identities."
  default     = false
}

variable "platform_backups_velero_service_account_name" {
  type        = string
  description = "Kubernetes ServiceAccount of Velero, in the namespace velero."
  default     = "velero"
}

variable "platform_backups_bundle_lock_enabled" {
  type        = bool
  description = "Lock the 30-day retention of the bundle bucket. A lock can never be taken back."
  default     = false
}
