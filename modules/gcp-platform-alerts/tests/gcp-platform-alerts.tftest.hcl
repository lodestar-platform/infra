# Mock-provider tests: no credentials, no API calls.
mock_provider "google" {}

variables {
  project_id              = "your-project-id"
  cluster_name            = "your-cluster"
  notification_channel_id = "projects/your-project-id/notificationChannels/1"
}

run "each_log_counter_names_the_cluster_the_namespace_and_the_container" {
  command = plan

  assert {
    condition = alltrue([
      for k, s in {
        kyverno_watch_ok      = ["kyverno", "watch"]
        argocd_watch_ok       = ["argocd", "watch"]
        deletion_guard_run_ok = ["deletion-guard", "approvals"]
      } :
      startswith(google_logging_metric.this[k].filter, "resource.type=\"k8s_container\"\nresource.labels.cluster_name=\"your-cluster\"\nresource.labels.namespace_name=\"${s[0]}\"\nresource.labels.container_name=\"${s[1]}\"\n")
    ])
    error_message = "each counter is bound to the cluster, the namespace and the container"
  }
  assert {
    condition = length(google_logging_metric.this) == 3 && alltrue([
      for k, line in {
        kyverno_watch_ok      = "textPayload=~\"^kyverno-watch status=ok \""
        argocd_watch_ok       = "textPayload=~\"^argocd-watch status=ok \""
        deletion_guard_run_ok = "textPayload=~\"^deletion-guard: run ok, \""
      } : endswith(google_logging_metric.this[k].filter, "\n${line}\n")
    ])
    error_message = "the line of success of each job, and no other"
  }
  assert {
    condition = alltrue([
      for m in google_logging_metric.this :
      m.label_extractors == null && m.value_extractor == null && m.metric_descriptor[0].metric_kind == "DELTA" && m.metric_descriptor[0].value_type == "INT64" && length(m.metric_descriptor[0].labels) == 0
    ])
    error_message = "plain counters, nothing from a line in a label"
  }
}

run "a_silence_is_at_least_three_runs_and_fires_on_zeros_and_on_missing_data" {
  command = plan

  # Seconds between two runs: the CronJobs' schedules in the deploy repository and the chart deletion-guard.
  assert {
    condition = alltrue([
      for k, every in { kyverno_watch_ok = 60, argocd_watch_ok = 300, deletion_guard_run_ok = 300 } :
      tonumber(trimsuffix(google_monitoring_alert_policy.silence[k].conditions[0].condition_threshold[0].aggregations[0].alignment_period, "s")) >= 3 * every &&
      tonumber(trimsuffix(google_monitoring_alert_policy.silence[k].conditions[1].condition_absent[0].duration, "s")) >= 3 * every
    ])
    error_message = "a silence is at least three times the job's schedule"
  }
  assert {
    condition = { for k, p in google_monitoring_alert_policy.silence : k => [p.conditions[0].condition_threshold[0].aggregations[0].alignment_period, p.conditions[1].condition_absent[0].duration] } == {
      kyverno_watch_ok = ["600s", "600s"], argocd_watch_ok = ["1500s", "1500s"], deletion_guard_run_ok = ["900s", "900s"]
    }
    error_message = "10, 25 and 15 minutes"
  }
  assert {
    condition = alltrue([
      for k, p in google_monitoring_alert_policy.silence :
      p.combiner == "OR" && length(p.conditions) == 2 &&
      p.conditions[0].condition_threshold[0].filter == "metric.type=\"logging.googleapis.com/user/${k}\" AND resource.type=\"k8s_container\"" &&
      p.conditions[1].condition_absent[0].filter == p.conditions[0].condition_threshold[0].filter &&
      p.conditions[0].condition_threshold[0].comparison == "COMPARISON_LT" &&
      p.conditions[0].condition_threshold[0].threshold_value == 1 &&
      p.conditions[0].condition_threshold[0].duration == "300s" &&
      p.conditions[0].condition_threshold[0].evaluation_missing_data == "EVALUATION_MISSING_DATA_ACTIVE"
    ])
    error_message = "fewer than one line fires, missing data counts as none, and each alert watches its own counter"
  }
  assert {
    condition = alltrue(flatten([
      for p in google_monitoring_alert_policy.silence : [
        for a in [p.conditions[0].condition_threshold[0].aggregations[0], p.conditions[1].condition_absent[0].aggregations[0]] :
        a.per_series_aligner == "ALIGN_DELTA" && a.cross_series_reducer == "REDUCE_SUM" && tolist(a.group_by_fields) == tolist(["resource.label.cluster_name"])
      ]
    ]))
    error_message = "the series of all Pods are summed per cluster"
  }
  assert {
    condition = { for k, p in google_monitoring_alert_policy.silence : k => p.severity } == {
      kyverno_watch_ok = "CRITICAL", argocd_watch_ok = "WARNING", deletion_guard_run_ok = "WARNING"
    }
    error_message = "only Kyverno is critical"
  }
}

# An audit log entry has no namespace or container label. Its log name is one that no Pod can write to.
run "a_policy_change_by_anybody_but_argo_cd_fires_from_the_audit_log" {
  command = plan

  assert {
    condition     = startswith(google_monitoring_alert_policy.policy_changed.conditions[0].condition_matched_log[0].filter, "resource.type=\"k8s_cluster\"\nresource.labels.cluster_name=\"your-cluster\"\nlogName=\"projects/your-project-id/logs/cloudaudit.googleapis.com%2Factivity\"\n")
    error_message = "bound to the cluster and the admin activity log of the project"
  }
  assert {
    condition     = endswith(google_monitoring_alert_policy.policy_changed.conditions[0].condition_matched_log[0].filter, "\nprotoPayload.authenticationInfo.principalEmail!=\"system:serviceaccount:argocd:argocd-application-controller\"\n")
    error_message = "Argo CD's controller is left out"
  }
  # The method names the filter's two patterns must and must not match.
  assert {
    condition = alltrue([
      for name in [
        "io.k8s.admissionregistration.v1.validatingadmissionpolicies.delete",
        "io.k8s.admissionregistration.v1.validatingadmissionpolicybindings.patch",
        "io.kyverno.policies.v1.imagevalidatingpolicies.update",
        "io.kyverno.policies.v1.validatingpolicies.create",
        "io.kyverno.v1.clusterpolicies.deletecollection",
        "io.kyverno.v2.policyexceptions.create",
      ] : anytrue([for p in regexall("methodName=~\"([^\"]+)\"", google_monitoring_alert_policy.policy_changed.conditions[0].condition_matched_log[0].filter) : can(regex(p[0], name))])
    ])
    error_message = "every write of a policy or binding"
  }
  assert {
    condition = !anytrue([
      for name in [
        "io.k8s.admissionregistration.v1.validatingadmissionpolicies.status.patch",
        "io.k8s.admissionregistration.v1.validatingadmissionpolicies.get",
        "io.k8s.admissionregistration.v1.validatingwebhookconfigurations.update",
        "io.kyverno.policies.v1.imagevalidatingpolicies.status.update",
        "io.kyverno.v1.clusterpolicyreports.update",
      ] : anytrue([for p in regexall("methodName=~\"([^\"]+)\"", google_monitoring_alert_policy.policy_changed.conditions[0].condition_matched_log[0].filter) : can(regex(p[0], name))])
    ])
    error_message = "no reads, no status, no reports, no webhooks"
  }
  assert {
    condition     = google_monitoring_alert_policy.policy_changed.severity == "WARNING" && google_monitoring_alert_policy.policy_changed.alert_strategy[0].notification_rate_limit[0].period == "3600s"
    error_message = "a warning, at most one mail an hour"
  }
  assert {
    condition     = google_monitoring_alert_policy.policy_changed.conditions[0].condition_matched_log[0].label_extractors == null
    error_message = "nothing from a log line in a label"
  }
}

# The pages of the deploy repository an alert may name. They exist at its commit 7d47f3e.
run "every_alert_names_a_runbook_page_of_the_deploy_repository_and_uses_the_given_channel" {
  command = plan

  assert {
    condition = alltrue([
      for p in concat(values(google_monitoring_alert_policy.silence), [google_monitoring_alert_policy.policy_changed]) :
      length(regexall("docs/[A-Za-z0-9_./-]+[.]md", p.documentation[0].content)) > 0 && alltrue([
        for page in regexall("docs/[A-Za-z0-9_./-]+[.]md", p.documentation[0].content) : contains([
          "docs/operations/operate/argocd.md",
          "docs/operations/operate/deletion-guard.md",
          "docs/operations/operate/kyverno.md",
        ], page)
      ])
    ])
    error_message = "each text names a page that exists"
  }
  assert {
    condition = alltrue([
      for p in concat(values(google_monitoring_alert_policy.silence), [google_monitoring_alert_policy.policy_changed]) :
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

run "the_alerts_of_the_nightly_copies_are_off_by_default" {
  command = plan

  assert {
    condition     = length(google_logging_metric.this) == 3 && length(google_monitoring_alert_policy.nightly) == 0 && length(output.alert_policies) == 4
    error_message = "without a switch there is no counter and no policy"
  }
}

run "each_switch_adds_its_own_alert_only" {
  command = plan

  variables {
    velero_backup_alert_enabled = true
  }

  assert {
    condition     = contains(keys(google_logging_metric.this), "velero_backup_ok") && !contains(keys(google_logging_metric.this), "deploy_bundle_stored") && keys(google_monitoring_alert_policy.nightly) == ["velero_backup_ok"]
    error_message = "the Velero switch adds the Velero alert, and not the bundle's"
  }
}

run "the_bundle_switch_adds_the_bundle_alert_only" {
  command = plan

  variables {
    deploy_bundle_alert_enabled = true
  }

  assert {
    condition     = contains(keys(google_logging_metric.this), "deploy_bundle_stored") && !contains(keys(google_logging_metric.this), "velero_backup_ok") && keys(google_monitoring_alert_policy.nightly) == ["deploy_bundle_stored"]
    error_message = "the bundle switch adds the bundle alert, and not Velero's"
  }
}

run "the_nightly_counters_count_the_line_of_a_good_night" {
  command = plan

  variables {
    velero_backup_alert_enabled = true
    deploy_bundle_alert_enabled = true
  }

  assert {
    condition     = google_logging_metric.this["velero_backup_ok"].filter == "resource.type=\"k8s_container\"\nresource.labels.cluster_name=\"your-cluster\"\nresource.labels.namespace_name=\"velero\"\nresource.labels.container_name=\"velero\"\ntextPayload=~\"msg=\\\"Initial backup processing complete, moving to Finalizing\\\"\"\ntextPayload=~\" backup=velero/[a-z0-9-]+-[0-9]{14}( |$)\"\n"
    error_message = "Velero's line of a good backup, bound to the cluster, the namespace and the container"
  }
  assert {
    condition     = google_logging_metric.this["deploy_bundle_stored"].filter == "resource.type=\"k8s_container\"\nresource.labels.cluster_name=\"your-cluster\"\nresource.labels.namespace_name=\"platform-backup\"\nresource.labels.container_name=\"bundle\"\ntextPayload=~\"^level=info msg=\\\"deploy-bundle: bundle stored\\\" object=deploy/\"\n"
    error_message = "the line of a stored bundle, bound to the cluster, the namespace and the container"
  }
  # The name of the schedule, and nothing else of the line, becomes a label: one series for each schedule.
  assert {
    condition = google_logging_metric.this["velero_backup_ok"].label_extractors == tomap({
      schedule = "REGEXP_EXTRACT(textPayload, \" backup=velero/([a-z0-9-]+)-[0-9]{14}\")"
    }) && [for l in google_logging_metric.this["velero_backup_ok"].metric_descriptor[0].labels : l.key] == ["schedule"]
    error_message = "one label, the schedule"
  }
  assert {
    condition     = google_logging_metric.this["deploy_bundle_stored"].label_extractors == null && length(google_logging_metric.this["deploy_bundle_stored"].metric_descriptor[0].labels) == 0
    error_message = "a plain counter"
  }
  # The patterns of the filter and of the label, on the name a backup of the schedule `cart-dev-db` gets and on others.
  assert {
    condition     = regex(regex("\"(.+)\"[)]$", google_logging_metric.this["velero_backup_ok"].label_extractors["schedule"])[0], " backup=velero/cart-dev-db-20270101010200 logSource=x")[0] == "cart-dev-db"
    error_message = "the schedule is the name without its time"
  }
  assert {
    condition = !anytrue([
      for line in [" backup=velero/one-cart-dev logSource=x", " backup=velero/cart-dev-2027 logSource=x"] :
      can(regex(regex("textPayload=~\"( backup=[^\"]+)\"", google_logging_metric.this["velero_backup_ok"].filter)[0], line))
    ])
    error_message = "a name without a schedule's time is not counted"
  }
}

run "a_night_without_a_copy_fires_after_25_hours_for_each_schedule" {
  command = plan

  variables {
    velero_backup_alert_enabled = true
    deploy_bundle_alert_enabled = true
  }

  assert {
    condition = alltrue([
      for p in google_monitoring_alert_policy.nightly :
      p.combiner == "OR" && p.severity == "WARNING" && length(p.conditions) == 2 &&
      p.conditions[0].condition_threshold[0].comparison == "COMPARISON_LT" &&
      p.conditions[0].condition_threshold[0].threshold_value == 1 &&
      p.conditions[0].condition_threshold[0].evaluation_missing_data == "EVALUATION_MISSING_DATA_ACTIVE" &&
      p.conditions[0].condition_threshold[0].aggregations[0].alignment_period == "86400s" &&
      p.conditions[0].condition_threshold[0].duration == "3600s" &&
      p.conditions[1].condition_absent[0].aggregations[0].alignment_period == "86400s" &&
      p.conditions[1].condition_absent[0].duration == "3600s" &&
      p.conditions[1].condition_absent[0].filter == p.conditions[0].condition_threshold[0].filter &&
      tolist(p.notification_channels) == tolist(["projects/your-project-id/notificationChannels/1"])
    ])
    error_message = "no line in 24 hours, for one hour more"
  }
  assert {
    condition = alltrue([
      for k, p in google_monitoring_alert_policy.nightly :
      p.conditions[0].condition_threshold[0].filter == "metric.type=\"logging.googleapis.com/user/${k}\" AND resource.type=\"k8s_container\""
    ])
    error_message = "each alert watches its own counter"
  }
  assert {
    condition = alltrue([
      for a in [
        google_monitoring_alert_policy.nightly["velero_backup_ok"].conditions[0].condition_threshold[0].aggregations[0],
        google_monitoring_alert_policy.nightly["velero_backup_ok"].conditions[1].condition_absent[0].aggregations[0],
      ] : a.per_series_aligner == "ALIGN_DELTA" && a.cross_series_reducer == "REDUCE_SUM" && tolist(a.group_by_fields) == tolist(["metric.label.schedule", "resource.label.cluster_name"])
    ])
    error_message = "each schedule is watched alone"
  }
  assert {
    condition     = tolist(google_monitoring_alert_policy.nightly["deploy_bundle_stored"].conditions[0].condition_threshold[0].aggregations[0].group_by_fields) == tolist(["resource.label.cluster_name"])
    error_message = "one bundle a night, summed per cluster"
  }
  assert {
    condition = alltrue([
      for k, page in { velero_backup_ok = "docs/operations/operate/velero.md", deploy_bundle_stored = "docs/operations/operate/deploy-bundle.md" } :
      regexall("docs/[A-Za-z0-9_./-]+[.]md", google_monitoring_alert_policy.nightly[k].documentation[0].content) == tolist([page])
    ])
    error_message = "each text names its runbook page"
  }
  assert {
    condition     = length(output.alert_policies) == 6
    error_message = "both names are in the output"
  }
}
