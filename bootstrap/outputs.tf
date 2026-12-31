output "state_bucket" {
  description = "Name of the state bucket."
  value       = module.state.state_bucket
}

output "kms_key_id" {
  description = "Id of the KMS key for OpenTofu state encryption."
  value       = module.state.kms_key_id
}

# CI identity of this repository: the secrets GCP_APPS_PLANNER_WIF_PROVIDER and GCP_APPS_PLANNER_SA.
output "ci_workload_identity_provider" {
  description = "Workload Identity provider full name for the plan and drift workflows."
  value       = module.ci_planner.ci_workload_identity_provider
}

output "ci_service_account" {
  description = "Read-only planner service account e-mail."
  value       = module.ci_planner.ci_service_account
}

output "applier_workload_identity_provider" {
  description = "Workload Identity provider full name for apply.yml (null until applier_enabled)."
  value       = one(module.applier[*].applier_workload_identity_provider)
}

output "applier_service_account" {
  description = "Applier service account e-mail (null until applier_enabled)."
  value       = one(module.applier[*].applier_service_account)
}

output "platform_backups" {
  description = "Private inputs for the deploy repository: bucket names and service account e-mails (null while off)."
  value       = one([for m in module.platform_backups : { velero_bucket = m.velero_bucket, velero_service_account = m.velero_service_account, bundle_bucket = m.bundle_bucket, bundle_service_account = m.bundle_service_account }])
  sensitive   = true
}
