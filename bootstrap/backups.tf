# The buckets for the platform's backups and their identities, off by default. Here, not in envs/apps: the CI applier
# has no storage role and may not make custom roles, and only the owner applies this root.
module "platform_backups" {
  source = "../modules/gcp-platform-backups"
  count  = var.platform_backups_enabled ? 1 : 0

  project_id                    = var.project_id
  region                        = var.region
  velero_service_account_name   = var.platform_backups_velero_service_account_name
  bundle_retention_lock_enabled = var.platform_backups_bundle_lock_enabled

  depends_on = [google_project_service.this]
}
