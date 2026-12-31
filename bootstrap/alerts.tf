# Alerts on the platform's watches, mailed to the channel of the unseal key's alert. Off until the platform runs on the
# cluster.
module "platform_alerts" {
  source = "../modules/gcp-platform-alerts"
  count  = var.platform_alerts_enabled ? 1 : 0

  project_id              = var.project_id
  cluster_name            = var.platform_alerts_cluster_name
  notification_channel_id = module.openbao_unseal.notification_channel_id

  depends_on = [google_project_service.this]
}
