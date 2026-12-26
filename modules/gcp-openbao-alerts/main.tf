# Alerts on OpenBao, from its log lines only (Cloud Logging has them already): nothing is added to the cluster.
locals {
  # Every filter names the cluster, the namespace and the container, so a Pod of another namespace can't fake or silence an alert.
  source = {
    for container in ["openbao", "probe", "upload"] : container => <<-EOT
      resource.type="k8s_container"
      resource.labels.cluster_name="${var.cluster_name}"
      resource.labels.namespace_name="openbao"
      resource.labels.container_name="${container}"
    EOT
  }

  # One counter per expected line. An alert fires when its counter stays at zero, or gets no point, for `silence`.
  silences = {
    openbao_probe_answered = {
      alert    = "OpenBao does not answer"
      severity = "CRITICAL"
      silence  = "1800s"
      filter   = "${local.source["probe"]}textPayload:\"it answers and audits\"\n"
      text     = "The audit probe (every 5 minutes) has not succeeded for 30 minutes: OpenBao is sealed, down, without a leader or cannot write its audit log, or the probe or the log collection stopped. Run `make openbao-status` in the deploy repository; its runbook `docs/operations/openbao.md`, \"Status\" and \"Unseal problems\"."
    }
    openbao_snapshot_uploaded = {
      alert    = "OpenBao has no new snapshot"
      severity = "WARNING"
      silence  = "46800s"
      filter   = "${local.source["upload"]}textPayload=~\"^uploaded openbao/\"\n"
      text     = "No snapshot was uploaded for 13 hours (two runs missed). Run `make openbao-snapshot-now` in the deploy repository: it shows the log of a failure. Runbook `docs/operations/openbao.md`, \"Snapshots\"."
    }
    openbao_audit_lines = {
      alert    = "OpenBao audit log is silent"
      severity = "WARNING"
      silence  = "1800s"
      filter   = "${local.source["openbao"]}jsonPayload.type=\"response\"\n"
      text     = "No audit line for 30 minutes: the alerts on logins and root tokens see nothing. Look at `kubectl -n openbao logs openbao-0 -c openbao` and at the cluster's log collection. Runbook `docs/operations/openbao.md`, \"Status\"."
    }
  }

  # One alert per matching line. No label extractors: nothing from a log line is copied into a label.
  matches = {
    unseal_failed = {
      alert      = "OpenBao fails to unseal"
      severity   = "CRITICAL"
      rate_limit = "3600s"
      # A new replica logs the same words while it waits for the store: left out.
      filter = "${local.source["openbao"]}textPayload=~\"\\[WARN\\] +failed to unseal core\"\nNOT textPayload:\"is the server initialized?\"\n"
      text   = "OpenBao could not open its store with the KMS key. Read `kubectl -n openbao logs openbao-0 -c openbao`, then the deploy repository's runbook `docs/operations/openbao.md`, \"Unseal problems\"."
    }
    admin_login = {
      alert      = "OpenBao administrator login (information)"
      severity   = null
      rate_limit = "300s"
      filter     = "${local.source["openbao"]}jsonPayload.type=\"response\"\njsonPayload.request.path=\"auth/kubernetes/login\"\njsonPayload.auth.display_name=\"kubernetes-openbao-bao-admin\"\n"
      text       = "Someone logged in to OpenBao as bao-admin. Nothing to do if it was you. If not: see who may create tokens for the ServiceAccount `bao-admin` in the namespace `openbao`, and read the audit lines. Deploy repository, runbook `docs/operations/openbao.md`, \"Log in as the administrator\"."
    }
    root_token_used = {
      alert      = "OpenBao root token used"
      severity   = "CRITICAL"
      rate_limit = "300s"
      filter     = "${local.source["openbao"]}(jsonPayload.auth.policies=\"root\" OR jsonPayload.auth.token_policies=\"root\" OR jsonPayload.response.auth.policies=\"root\" OR jsonPayload.response.auth.token_policies=\"root\")\n"
      text       = "A request used or made a root token. Expected only during your own break glass. If not: treat OpenBao as taken over. Deploy repository, runbook `docs/operations/openbao.md`, \"Break glass\" (revoke the token)."
    }
  }
}

resource "google_logging_metric" "this" {
  for_each = local.silences

  project = var.project_id
  name    = each.key
  filter  = each.value.filter

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
  }
}

resource "google_monitoring_alert_policy" "silence" {
  for_each = local.silences

  project      = var.project_id
  display_name = each.value.alert
  combiner     = "OR"
  severity     = each.value.severity

  # A log counter can write zeros while no line matches, and then it is never absent: so fewer than one line in the
  # window fires, and missing data counts as none. The window is long enough for a late log line (up to 10 minutes).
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

  # The counter's series is gone altogether.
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

resource "google_monitoring_alert_policy" "match" {
  for_each = local.matches

  project      = var.project_id
  display_name = each.value.alert
  combiner     = "OR"
  severity     = each.value.severity

  conditions {
    display_name = each.value.alert

    condition_matched_log {
      filter = each.value.filter
    }
  }

  alert_strategy {
    auto_close = "1800s"

    notification_rate_limit {
      period = each.value.rate_limit
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = each.value.text
  }

  notification_channels = [var.notification_channel_id]
}
