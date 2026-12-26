# Mock-provider tests: no credentials, no API calls.
mock_provider "google" {}

variables {
  project_id              = "your-project-id"
  cluster_name            = "your-cluster"
  notification_channel_id = "projects/your-project-id/notificationChannels/1"
}

run "every_filter_names_the_cluster_the_namespace_and_its_container" {
  command = plan

  assert {
    condition = alltrue([
      for k, c in { openbao_probe_answered = "probe", openbao_snapshot_uploaded = "upload", openbao_audit_lines = "openbao" } :
      startswith(google_logging_metric.this[k].filter, "resource.type=\"k8s_container\"\nresource.labels.cluster_name=\"your-cluster\"\nresource.labels.namespace_name=\"openbao\"\nresource.labels.container_name=\"${c}\"\n")
    ])
    error_message = "each metric filter is bound to the cluster, openbao and its container"
  }
  assert {
    condition = alltrue([
      for p in google_monitoring_alert_policy.match :
      startswith(p.conditions[0].condition_matched_log[0].filter, "resource.type=\"k8s_container\"\nresource.labels.cluster_name=\"your-cluster\"\nresource.labels.namespace_name=\"openbao\"\nresource.labels.container_name=\"openbao\"\n")
    ])
    error_message = "each log filter is bound to the cluster, openbao and the container openbao"
  }
}

run "the_three_counters_count_their_line" {
  command = plan

  assert {
    condition     = length(google_logging_metric.this) == 3 && endswith(google_logging_metric.this["openbao_probe_answered"].filter, "\ntextPayload:\"it answers and audits\"\n")
    error_message = "the probe's line"
  }
  assert {
    condition     = endswith(google_logging_metric.this["openbao_snapshot_uploaded"].filter, "\ntextPayload=~\"^uploaded openbao/\"\n")
    error_message = "the upload line"
  }
  assert {
    condition     = endswith(google_logging_metric.this["openbao_audit_lines"].filter, "\njsonPayload.type=\"response\"\n")
    error_message = "an audit response line"
  }
  assert {
    condition = alltrue([
      for m in google_logging_metric.this :
      m.label_extractors == null && m.value_extractor == null && m.metric_descriptor[0].metric_kind == "DELTA" && m.metric_descriptor[0].value_type == "INT64" && length(m.metric_descriptor[0].labels) == 0
    ])
    error_message = "plain counters, nothing from a line in a label"
  }
}

run "silence_fires_after_30_minutes_13_hours_and_30_minutes" {
  command = plan

  assert {
    condition = { for k, p in google_monitoring_alert_policy.silence : k => p.conditions[1].condition_absent[0].duration } == {
      openbao_probe_answered = "1800s", openbao_snapshot_uploaded = "46800s", openbao_audit_lines = "1800s"
    }
    error_message = "30 minutes, 13 hours, 30 minutes"
  }
  assert {
    condition = alltrue([
      for k, p in google_monitoring_alert_policy.silence :
      p.conditions[1].condition_absent[0].filter == "metric.type=\"logging.googleapis.com/user/${k}\" AND resource.type=\"k8s_container\""
    ])
    error_message = "each alert watches its own counter"
  }
  assert {
    condition = alltrue([
      for p in google_monitoring_alert_policy.silence :
      p.conditions[1].condition_absent[0].aggregations[0].alignment_period == "600s" &&
      p.conditions[1].condition_absent[0].aggregations[0].per_series_aligner == "ALIGN_DELTA" &&
      p.conditions[1].condition_absent[0].aggregations[0].cross_series_reducer == "REDUCE_SUM" &&
      tolist(p.conditions[1].condition_absent[0].aggregations[0].group_by_fields) == tolist(["resource.label.cluster_name"])
    ])
    error_message = "the series of all Pods are summed per cluster"
  }
  assert {
    condition     = google_monitoring_alert_policy.silence["openbao_probe_answered"].severity == "CRITICAL"
    error_message = "no answer is critical"
  }
}

run "zeros_fire_as_well_as_missing_data" {
  command = plan

  assert {
    condition = { for k, p in google_monitoring_alert_policy.silence : k => p.conditions[0].condition_threshold[0].aggregations[0].alignment_period } == {
      openbao_probe_answered = "1800s", openbao_snapshot_uploaded = "46800s", openbao_audit_lines = "1800s"
    }
    error_message = "the windows: 30 minutes, 13 hours, 30 minutes"
  }
  assert {
    condition = alltrue([
      for k, p in google_monitoring_alert_policy.silence :
      p.combiner == "OR" && length(p.conditions) == 2 &&
      p.conditions[0].condition_threshold[0].filter == "metric.type=\"logging.googleapis.com/user/${k}\" AND resource.type=\"k8s_container\"" &&
      p.conditions[0].condition_threshold[0].comparison == "COMPARISON_LT" &&
      p.conditions[0].condition_threshold[0].threshold_value == 1 &&
      p.conditions[0].condition_threshold[0].evaluation_missing_data == "EVALUATION_MISSING_DATA_ACTIVE"
    ])
    error_message = "fewer than one line fires, and missing data counts as none"
  }
  assert {
    # evaluation_missing_data is ignored without a duration.
    condition     = alltrue([for p in google_monitoring_alert_policy.silence : p.conditions[0].condition_threshold[0].duration == "300s"])
    error_message = "a duration above zero"
  }
  assert {
    condition = alltrue([
      for p in google_monitoring_alert_policy.silence :
      p.conditions[0].condition_threshold[0].aggregations[0].per_series_aligner == "ALIGN_DELTA" &&
      p.conditions[0].condition_threshold[0].aggregations[0].cross_series_reducer == "REDUCE_SUM" &&
      tolist(p.conditions[0].condition_threshold[0].aggregations[0].group_by_fields) == tolist(["resource.label.cluster_name"])
    ])
    error_message = "the series of all Pods are summed per cluster"
  }
}

run "a_failed_unseal_a_login_and_a_root_token_fire_on_their_line" {
  command = plan

  assert {
    condition     = length(google_monitoring_alert_policy.match) == 3
    error_message = "three log alerts"
  }
  assert {
    condition     = endswith(google_monitoring_alert_policy.match["unseal_failed"].conditions[0].condition_matched_log[0].filter, "\ntextPayload=~\"\\[WARN\\] +failed to unseal core\"\nNOT textPayload:\"is the server initialized?\"\n")
    error_message = "the server's warning, without a new replica's wait"
  }
  assert {
    condition     = endswith(google_monitoring_alert_policy.match["admin_login"].conditions[0].condition_matched_log[0].filter, "\njsonPayload.type=\"response\"\njsonPayload.request.path=\"auth/kubernetes/login\"\njsonPayload.auth.display_name=\"kubernetes-openbao-bao-admin\"\n")
    error_message = "a granted login as bao-admin"
  }
  assert {
    condition     = endswith(google_monitoring_alert_policy.match["root_token_used"].conditions[0].condition_matched_log[0].filter, "\n(jsonPayload.auth.policies=\"root\" OR jsonPayload.auth.token_policies=\"root\" OR jsonPayload.response.auth.policies=\"root\" OR jsonPayload.response.auth.token_policies=\"root\")\n")
    error_message = "the policy root, used or made"
  }
  assert {
    condition     = google_monitoring_alert_policy.match["root_token_used"].severity == "CRITICAL" && google_monitoring_alert_policy.match["unseal_failed"].severity == "CRITICAL"
    error_message = "root token and unseal are critical"
  }
  assert {
    condition = { for k, p in google_monitoring_alert_policy.match : k => p.alert_strategy[0].notification_rate_limit[0].period } == {
      unseal_failed = "3600s", admin_login = "300s", root_token_used = "300s"
    }
    error_message = "a log alert needs a rate limit"
  }
  assert {
    condition     = alltrue([for p in google_monitoring_alert_policy.match : p.conditions[0].condition_matched_log[0].label_extractors == null])
    error_message = "nothing from a log line in a label"
  }
}

run "every_alert_uses_the_given_channel" {
  command = plan

  assert {
    condition = alltrue([
      for p in concat(values(google_monitoring_alert_policy.silence), values(google_monitoring_alert_policy.match)) :
      tolist(p.notification_channels) == tolist(["projects/your-project-id/notificationChannels/1"])
    ])
    error_message = "one channel, the given one"
  }
}

run "a_cluster_name_cannot_widen_a_filter" {
  command = plan

  variables {
    cluster_name = "a\" OR resource.type=\"global"
  }

  expect_failures = [var.cluster_name]
}
