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
