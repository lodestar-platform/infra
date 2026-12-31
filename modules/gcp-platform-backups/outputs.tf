output "velero_bucket" {
  description = "Name of Velero's bucket."
  value       = google_storage_bucket.velero.name
}

output "bundle_bucket" {
  description = "Name of the bundle bucket."
  value       = google_storage_bucket.bundle.name
}

output "velero_service_account" {
  description = "E-mail of Velero's service account, for the annotation of its Kubernetes ServiceAccount."
  value       = google_service_account.velero.email
}

output "bundle_service_account" {
  description = "E-mail of the bundle job's service account."
  value       = google_service_account.bundle.email
}

output "bundle_retention_locked" {
  description = "Whether the bundle bucket's retention policy is locked."
  value       = google_storage_bucket.bundle.retention_policy[0].is_locked
}
