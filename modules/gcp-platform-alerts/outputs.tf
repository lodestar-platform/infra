output "alert_policies" {
  description = "Display names of the alert policies."
  value       = concat([for p in google_monitoring_alert_policy.silence : p.display_name], [google_monitoring_alert_policy.policy_changed.display_name], [for p in google_monitoring_alert_policy.nightly : p.display_name])
}
