# Mock-provider tests: no credentials, no API calls. The state resources and their values are tested in
# modules/gcp-state-backend; here only what this root owns and how it wires the modules. import_ci_planner is
# false here: tofu test panics on an import under a mock provider (tests/state-moves.bats checks the imports).
mock_provider "google" {
  mock_data "google_storage_project_service_account" {
    defaults = {
      email_address = "service-0@gs-project-accounts.iam.gserviceaccount.com"
    }
  }
}

variables {
  project_id        = "my-project-id"
  project_number    = "123456789012"
  state_bucket_name = "my-tofu-state-bucket"
  billing_account   = "000000-000000-000000"
  github_owner_id   = "111111111"
  ci_github_repo_id = "333333333"
  import_ci_planner = false

  openbao_alert_email = "your-alert-address"
}

override_resource {
  target = module.ci_planner.google_service_account.this
  values = {
    name  = "projects/my-project-id/serviceAccounts/tofu-planner@my-project-id.iam.gserviceaccount.com"
    email = "tofu-planner@my-project-id.iam.gserviceaccount.com"
  }
}

override_resource {
  target = module.applier[0].google_service_account.this
  values = {
    name  = "projects/my-project-id/serviceAccounts/tofu-applier@my-project-id.iam.gserviceaccount.com"
    email = "tofu-applier@my-project-id.iam.gserviceaccount.com"
  }
}

run "apis_include_serviceusage" {
  command = plan

  assert {
    condition     = contains(keys(google_project_service.this), "serviceusage.googleapis.com")
    error_message = "Service Usage must be enabled (envs/apps bills requests to the project)"
  }
  assert {
    condition     = length(google_project_service.this) == 6
    error_message = "cloudkms, storage, serviceusage, secretmanager, monitoring and logging"
  }
}

run "openbao_unseal_key_is_in_this_project_and_region" {
  command = plan

  assert {
    condition     = contains(keys(google_project_service.this), "monitoring.googleapis.com") && contains(keys(google_project_service.this), "logging.googleapis.com")
    error_message = "the alert needs Monitoring and Logging"
  }
  assert {
    condition     = module.openbao_unseal.key_ring == "openbao" && module.openbao_unseal.crypto_key == "unseal" && module.openbao_unseal.location == "europe-west1"
    error_message = "ring openbao, key unseal, in the root's region"
  }
}

run "bucket_name_reaches_the_module" {
  command = plan

  assert {
    condition     = module.state.state_bucket == "my-tofu-state-bucket"
    error_message = "the bucket name must pass through"
  }
}

run "rotation_default_is_90_days" {
  command = plan

  assert {
    condition     = var.kms_rotation_period == "7776000s" && module.state.kms_key_id != ""
    error_message = "the root passes 7776000s (90 days) to the module by default"
  }
}

run "bad_bucket_name_rejected" {
  command = plan

  variables {
    state_bucket_name = "Bad_Name"
  }

  expect_failures = [var.state_bucket_name]
}

# Both flags false: the planner as envs/apps had it, and no applier.
run "defaults_planner_unchanged_no_applier" {
  command = plan

  assert {
    condition     = module.ci_planner.ci_attribute_condition == "assertion.repository_owner_id=='111111111' && assertion.repository_id=='333333333' && assertion.sub.matches('^repo:[^:]+:(pull_request|ref:refs/heads/main)$') && assertion.job_workflow_ref.startsWith(assertion.repository + '/.github/workflows/') && assertion.event_name in ['pull_request', 'schedule', 'workflow_dispatch'] && assertion.job_workflow_ref.matches('^[^/]+/[^/]+/\\\\.github/workflows/(plan|drift)\\\\.yml@refs/(heads/main|pull/[0-9]+/merge)$')"
    error_message = "today's planner condition"
  }
  assert {
    condition     = module.ci_planner.ci_wif_members == ["principalSet://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/github-infra/attribute.planner_repo/333333333"]
    error_message = "the planner's one repository-ID member, no subject member"
  }
  assert {
    condition     = output.ci_workload_identity_provider == "projects/123456789012/locations/global/workloadIdentityPools/github-infra/providers/lodestar-infra" && output.ci_service_account == "tofu-planner@my-project-id.iam.gserviceaccount.com"
    error_message = "the planner's provider and account keep their names (the GCP_APPS_PLANNER_* secrets)"
  }
  assert {
    condition     = length(module.applier) == 0 && output.applier_service_account == null && output.applier_workload_identity_provider == null
    error_message = "no applier by default"
  }
}

run "planner_admits_apply" {
  command = plan

  variables {
    planner_admits_apply = true
  }

  assert {
    condition     = strcontains(module.ci_planner.ci_attribute_condition, "assertion.job_workflow_ref.matches('^[^/]+/[^/]+/\\\\.github/workflows/apply\\\\.yml@refs/heads/main$')")
    error_message = "the condition admits apply.yml on main"
  }
}

run "applier_enabled" {
  command = plan

  variables {
    applier_enabled = true
  }

  assert {
    condition     = length(module.applier) == 1 && output.applier_service_account == "tofu-applier@my-project-id.iam.gserviceaccount.com"
    error_message = "the applier exists"
  }
  assert {
    condition     = output.applier_workload_identity_provider == "projects/123456789012/locations/global/workloadIdentityPools/github-infra-apply/providers/lodestar-infra-apply-apps"
    error_message = "the applier has its own pool"
  }
}

run "no_placeholder_survives" {
  command = plan

  assert {
    condition     = !strcontains(jsonencode(local.applier_roles), "$${") && strcontains(jsonencode(local.applier_roles), "projects/my-project-id/locations/europe-west1")
    error_message = "every placeholder in roles/apps.json is substituted"
  }
}

run "conditions_use_the_owner_id_only" {
  command = plan

  variables {
    github_owner_id = "444444444"
  }

  assert {
    condition     = startswith(module.ci_planner.ci_attribute_condition, "assertion.repository_owner_id=='444444444' && ") && !strcontains(module.ci_planner.ci_attribute_condition, "repository_owner_id in")
    error_message = "the owner term names the one owner ID"
  }
}


run "github_app_secrets_readable_only_by_the_planner" {
  command = plan

  assert {
    condition     = toset(keys(google_secret_manager_secret.this)) == toset(["lodestar-github-app-id", "lodestar-github-key"])
    error_message = "exactly the two GitHub App secret containers"
  }
  assert {
    condition = length(google_secret_manager_secret_iam_member.this) == 2 && alltrue([
      for _, b in google_secret_manager_secret_iam_member.this :
      b.role == "roles/secretmanager.secretAccessor" && b.member == "serviceAccount:${module.ci_planner.ci_service_account}"
    ])
    error_message = "one secret-level secretAccessor member per secret, the planner only"
  }
}

# Deprecated until 2027-01-15: the old names still work, and the new ones win.
run "deprecated_enable_applier_still_works" {
  command = plan

  variables {
    enable_applier = true
  }

  assert {
    condition     = length(module.applier) == 1
    error_message = "enable_applier alone creates the applier"
  }
}

run "applier_enabled_wins_over_enable_applier" {
  command = plan

  variables {
    applier_enabled = false
    enable_applier  = true
  }

  assert {
    condition     = length(module.applier) == 0
    error_message = "applier_enabled = false beats enable_applier = true"
  }
}

run "deprecated_ci_github_owner_id_still_works" {
  command = plan

  variables {
    github_owner_id    = null
    ci_github_owner_id = "555555555"
  }

  assert {
    condition     = startswith(module.ci_planner.ci_attribute_condition, "assertion.repository_owner_id=='555555555' && ")
    error_message = "ci_github_owner_id alone is the owner id"
  }
}

run "github_owner_id_wins_over_ci_github_owner_id" {
  command = plan

  variables {
    github_owner_id    = "444444444"
    ci_github_owner_id = "555555555"
  }

  assert {
    condition     = startswith(module.ci_planner.ci_attribute_condition, "assertion.repository_owner_id=='444444444' && ")
    error_message = "github_owner_id beats the deprecated name"
  }
}

run "an_owner_id_is_required" {
  command = plan

  variables {
    github_owner_id = null
  }

  expect_failures = [var.github_owner_id]
}

run "openbao_alerts_are_off_by_default" {
  command = plan

  assert {
    condition     = length(module.openbao_alerts) == 0
    error_message = "without the switch the root plans no OpenBao alerts"
  }
}

run "openbao_alerts_can_be_switched_on" {
  command = plan

  variables {
    openbao_alerts_enabled = true
  }

  assert {
    condition     = length(module.openbao_alerts) == 1 && length(module.openbao_alerts[0].alert_policies) == 6
    error_message = "the switch adds the alerts"
  }
}

run "platform_alerts_are_off_by_default" {
  command = plan

  assert {
    condition     = length(module.platform_alerts) == 0
    error_message = "without the switch the root plans no platform alerts"
  }
}

run "platform_alerts_can_be_switched_on" {
  command = plan

  variables {
    platform_alerts_enabled = true
  }

  assert {
    condition     = length(module.platform_alerts) == 1 && length(module.platform_alerts[0].alert_policies) == 4 && length(module.openbao_alerts) == 0
    error_message = "the switch adds the four alerts, and no OpenBao alert"
  }
}

run "the_alerts_of_the_nightly_copies_have_switches_of_their_own" {
  command = plan

  variables {
    platform_alerts_enabled                = true
    platform_alerts_velero_backup_enabled = true
    platform_alerts_deploy_bundle_enabled = true
  }

  assert {
    condition     = length(module.platform_alerts[0].alert_policies) == 6
    error_message = "the two switches add their two alerts"
  }
}

run "platform_backups_are_off_by_default" {
  command = plan

  assert {
    condition     = length(module.platform_backups) == 0 && output.platform_backups == null
    error_message = "without the switch the root plans no backup resource and no output"
  }
}

run "platform_backups_can_be_switched_on" {
  command = plan

  override_resource {
    target = module.platform_backups[0].google_service_account.velero
    values = {
      name  = "projects/my-project-id/serviceAccounts/velero@my-project-id.iam.gserviceaccount.com"
      email = "velero@my-project-id.iam.gserviceaccount.com"
    }
  }

  override_resource {
    target = module.platform_backups[0].google_service_account.bundle
    values = {
      name  = "projects/my-project-id/serviceAccounts/deploy-bundle@my-project-id.iam.gserviceaccount.com"
      email = "deploy-bundle@my-project-id.iam.gserviceaccount.com"
    }
  }

  variables {
    platform_backups_enabled = true
  }

  assert {
    condition     = length(module.platform_backups) == 1 && module.platform_backups[0].velero_bucket == "my-project-id-velero" && module.platform_backups[0].bundle_bucket == "my-project-id-deploy-bundle"
    error_message = "the switch adds the two buckets"
  }
  assert {
    condition     = module.platform_backups[0].bundle_retention_locked == false
    error_message = "the retention stays unlocked without the second switch"
  }
}

run "platform_backups_lock_has_its_own_switch" {
  command = plan

  override_resource {
    target = module.platform_backups[0].google_service_account.velero
    values = {
      name  = "projects/my-project-id/serviceAccounts/velero@my-project-id.iam.gserviceaccount.com"
      email = "velero@my-project-id.iam.gserviceaccount.com"
    }
  }

  override_resource {
    target = module.platform_backups[0].google_service_account.bundle
    values = {
      name  = "projects/my-project-id/serviceAccounts/deploy-bundle@my-project-id.iam.gserviceaccount.com"
      email = "deploy-bundle@my-project-id.iam.gserviceaccount.com"
    }
  }

  variables {
    platform_backups_enabled             = true
    platform_backups_bundle_lock_enabled = true
  }

  assert {
    condition     = module.platform_backups[0].bundle_retention_locked == true
    error_message = "the second switch reaches the module"
  }
}
