variable "project_id" {
  type        = string
  description = "Project of the cluster: its logs, its metrics and the alerts."
}

variable "cluster_name" {
  type        = string
  description = "Name of the GKE cluster that runs the platform."

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]*$", var.cluster_name))
    error_message = "cluster_name must be a GKE cluster name: lower-case letters, digits and hyphens."
  }
}

variable "notification_channel_id" {
  type        = string
  description = "Id of the notification channel that every alert uses."
}

variable "velero_backup_alert_enabled" {
  type        = bool
  description = "Alert when a Velero schedule has no good backup for 25 hours. Turn on once Velero's schedules run."
  default     = false
}

variable "deploy_bundle_alert_enabled" {
  type        = bool
  description = "Alert when no nightly bundle of the deploy repository is stored for 25 hours. Turn on once the job runs."
  default     = false
}
