output "alert_policies" {
  description = "Display names of the alert policies."
  value       = concat([for p in google_monitoring_alert_policy.silence : p.display_name], [for p in google_monitoring_alert_policy.match : p.display_name])
}
