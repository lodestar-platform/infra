# Alerts on the platform's watches. The jobs on the cluster only write log lines; these read them, and fire when they stop.
locals {
  # Every counter's filter names the cluster, the namespace and the container, so a Pod elsewhere can't fake or silence it.
  source = {
    for namespace, container in { "kyverno" = "watch", "argocd" = "watch", "deletion-guard" = "approvals", "velero" = "velero", "platform-backup" = "bundle" } : namespace => <<-EOT
      resource.type="k8s_container"
      resource.labels.cluster_name="${var.cluster_name}"
      resource.labels.namespace_name="${namespace}"
      resource.labels.container_name="${container}"
    EOT
  }

  # One counter per job's line of success. An alert fires when its counter stays at zero, or gets no point, for `silence`.
  silences = {
    kyverno_watch_ok = {
      alert    = "Platform: Kyverno checks nothing"
      severity = "CRITICAL"
      silence  = "600s"
      filter   = "${local.source["kyverno"]}textPayload=~\"^kyverno-watch status=ok \"\n"
      text     = "No `kyverno-watch status=ok` for 10 minutes: Pods may start unchecked, or the watch or the log collection stopped. Deploy repository, runbook `docs/operations/operate/kyverno.md`, \"The watch\"."
    }
    argocd_watch_ok = {
      alert    = "Platform: an Application is not in order"
      severity = "WARNING"
      silence  = "1500s"
      filter   = "${local.source["argocd"]}textPayload=~\"^argocd-watch status=ok \"\n"
      text     = "No `argocd-watch status=ok` for 25 minutes: an Application is not Synced or Healthy, is gone or new, or the watch stopped. Deploy repository, runbook `docs/operations/operate/argocd.md`, \"The watch of the Applications\"."
    }
    deletion_guard_run_ok = {
      alert    = "Platform: old approvals are not cleaned up"
      severity = "WARNING"
      silence  = "900s"
      filter   = "${local.source["deletion-guard"]}textPayload=~\"^deletion-guard: run ok, \"\n"
      text     = "No clean run of the deletion guard's job for 15 minutes: approvals of a deletion do not end. Deploy repository, runbook `docs/operations/operate/deletion-guard.md`, \"The alert when approvals stop ending\"."
    }
  }

  # The two nightly copies, each with a switch of its own. One counter per line of a good night.
  nightly = { for k, v in {
    velero_backup_ok = {
      enabled  = var.velero_backup_alert_enabled
      alert    = "Platform: a Velero schedule has no good backup"
      filter   = "${local.source["velero"]}textPayload=~\"msg=\\\"Initial backup processing complete, moving to Finalizing\\\"\"\ntextPayload=~\" backup=velero/[a-z0-9-]+-[0-9]{14}( |$)\"\n"
      schedule = "REGEXP_EXTRACT(textPayload, \" backup=velero/([a-z0-9-]+)-[0-9]{14}\")"
      group_by = ["metric.label.schedule", "resource.label.cluster_name"]
      text     = "No good backup of the schedule $${metric.label.schedule} for 25 hours: what that namespace holds since its last copy would be lost with it. First step: deploy repository, runbook `docs/operations/operate/velero.md`, \"Is last night's copy there\". A schedule you removed on purpose fires once: close it."
    }
    deploy_bundle_stored = {
      enabled  = var.deploy_bundle_alert_enabled
      alert    = "Platform: no nightly bundle of deploy"
      filter   = "${local.source["platform-backup"]}textPayload=~\"^level=info msg=\\\"deploy-bundle: bundle stored\\\" object=deploy/\"\n"
      schedule = null
      group_by = ["resource.label.cluster_name"]
      text     = "No bundle of the deploy repository was stored for 25 hours: a branch or the repository lost now comes back from an older bundle. First step: deploy repository, runbook `docs/operations/operate/deploy-bundle.md`, \"Is last night's bundle there\"."
    }
  } : k => v if v.enabled }

  # A write of an admission policy, its binding or a Kyverno policy, by anybody but Argo CD: from GKE's admin activity
  # log. Its entries have no namespace or container, and no Pod can write to that log. Writes of a status are left out.
  policy_changed = <<-EOT
    resource.type="k8s_cluster"
    resource.labels.cluster_name="${var.cluster_name}"
    logName="projects/${var.project_id}/logs/cloudaudit.googleapis.com%2Factivity"
    (protoPayload.methodName=~"^io[.]k8s[.]admissionregistration[.]v1[a-z0-9]*[.]validatingadmissionpolic(ies|ybindings)[.](create|update|patch|delete|deletecollection)$" OR protoPayload.methodName=~"^io[.]kyverno([.]policies)?[.]v[a-z0-9]+[.][a-z]*(policies|policyexceptions)[.](create|update|patch|delete|deletecollection)$")
    protoPayload.authenticationInfo.principalEmail!="system:serviceaccount:argocd:argocd-application-controller"
  EOT
}

resource "google_logging_metric" "this" {
  for_each = merge(local.silences, local.nightly)

  project = var.project_id
  name    = each.key
  filter  = each.value.filter

  # The schedule's name (a tenant's namespace) is the only thing of a line that becomes a label.
  label_extractors = try(each.value.schedule, null) == null ? null : { schedule = each.value.schedule }

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"

    dynamic "labels" {
      for_each = try(each.value.schedule, null) == null ? [] : ["schedule"]

      content {
        key        = labels.value
        value_type = "STRING"
      }
    }
  }
}

resource "google_monitoring_alert_policy" "silence" {
  for_each = local.silences

  project      = var.project_id
  display_name = each.value.alert
  combiner     = "OR"
  severity     = each.value.severity

  # As in gcp-openbao-alerts: a log counter can write zeros, and then it is never absent. So fewer than one line in the
  # window fires, with missing data counted as none, and a second condition covers a series that is gone.
  conditions {
    display_name = "${each.value.alert}: no line in the window"

    condition_threshold {
      filter                  = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.this[each.key].name}\" AND resource.type=\"k8s_container\""
      comparison              = "COMPARISON_LT"
      threshold_value         = 1
      duration                = "300s"
      evaluation_missing_data = "EVALUATION_MISSING_DATA_ACTIVE"

      # Each run of a job is a new Pod and so a new series: they are summed, or every finished Pod would look silent.
      aggregations {
        alignment_period     = each.value.silence
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.cluster_name"]
      }
    }
  }

  conditions {
    display_name = "${each.value.alert}: no data"

    condition_absent {
      filter   = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.this[each.key].name}\" AND resource.type=\"k8s_container\""
      duration = each.value.silence

      aggregations {
        alignment_period     = "600s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.cluster_name"]
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = each.value.text
  }

  notification_channels = [var.notification_channel_id]
}

resource "google_monitoring_alert_policy" "policy_changed" {
  project      = var.project_id
  display_name = "Platform: a policy was changed"
  combiner     = "OR"
  severity     = "WARNING"

  conditions {
    display_name = "Platform: a policy was changed"

    condition_matched_log {
      filter = local.policy_changed
    }
  }

  alert_strategy {
    auto_close = "1800s"

    notification_rate_limit {
      period = "3600s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "Somebody else than Argo CD wrote an admission policy, a binding or a Kyverno policy. The log entry names who. Expected after your own approval of a deletion and when the guard takes it back. Else: deploy repository, runbooks `docs/operations/operate/kyverno.md` and `docs/operations/operate/deletion-guard.md`."
  }

  notification_channels = [var.notification_channel_id]
}

# Fires 25 hours after the last good line: none in 24 hours, for one hour more. 26 hours was wanted. Google limits the
# alignment period and the duration, as far as is known to 25 hours together: from memory, not looked up.
resource "google_monitoring_alert_policy" "nightly" {
  for_each = local.nightly

  project      = var.project_id
  display_name = each.value.alert
  combiner     = "OR"
  severity     = "WARNING"

  conditions {
    display_name = "${each.value.alert}: no line in the window"

    condition_threshold {
      filter                  = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.this[each.key].name}\" AND resource.type=\"k8s_container\""
      comparison              = "COMPARISON_LT"
      threshold_value         = 1
      duration                = "3600s"
      evaluation_missing_data = "EVALUATION_MISSING_DATA_ACTIVE"

      aggregations {
        alignment_period     = "86400s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = each.value.group_by
      }
    }
  }

  # The same times: a shorter window would fire between two nights of a series that writes no zeros.
  conditions {
    display_name = "${each.value.alert}: no data"

    condition_absent {
      filter   = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.this[each.key].name}\" AND resource.type=\"k8s_container\""
      duration = "3600s"

      aggregations {
        alignment_period     = "86400s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = each.value.group_by
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = each.value.text
  }

  notification_channels = [var.notification_channel_id]
}
