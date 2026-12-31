# Mock-provider tests: no credentials, no API calls. prevent_destroy and the list of resources are checked in
# tests/platform-backups.bats.
mock_provider "google" {}

variables {
  project_id = "your-project-id"
}

override_resource {
  target = google_service_account.velero
  values = {
    name  = "projects/your-project-id/serviceAccounts/velero@your-project-id.iam.gserviceaccount.com"
    email = "velero@your-project-id.iam.gserviceaccount.com"
  }
}

override_resource {
  target = google_service_account.bundle
  values = {
    name  = "projects/your-project-id/serviceAccounts/deploy-bundle@your-project-id.iam.gserviceaccount.com"
    email = "deploy-bundle@your-project-id.iam.gserviceaccount.com"
  }
}

override_resource {
  target = google_project_iam_custom_role.velero_snapshots
  values = { name = "projects/your-project-id/roles/veleroSnapshots" }
}

override_resource {
  target = google_project_iam_custom_role.velero_objects
  values = { name = "projects/your-project-id/roles/veleroObjects" }
}

override_resource {
  target = google_project_iam_custom_role.velero_sign
  values = { name = "projects/your-project-id/roles/veleroSignBlob" }
}

override_resource {
  target = google_project_iam_custom_role.bundle_upload
  values = { name = "projects/your-project-id/roles/deployBundleUpload" }
}

run "veleros_bucket_is_private_versioned_and_has_no_retention" {
  command = plan

  assert {
    condition     = google_storage_bucket.velero.name == "your-project-id-velero" && google_storage_bucket.velero.location == "europe-west1" && google_storage_bucket.velero.project == "your-project-id"
    error_message = "own bucket in the region"
  }
  assert {
    condition     = google_storage_bucket.velero.uniform_bucket_level_access && google_storage_bucket.velero.public_access_prevention == "enforced" && !google_storage_bucket.velero.force_destroy
    error_message = "uniform access, no public access, no force destroy"
  }
  assert {
    condition     = google_storage_bucket.velero.versioning[0].enabled && length(google_storage_bucket.velero.lifecycle_rule) == 1
    error_message = "versions on, one lifecycle rule"
  }
  assert {
    condition     = one(one(google_storage_bucket.velero.lifecycle_rule).action).type == "Delete" && one(one(google_storage_bucket.velero.lifecycle_rule).condition).days_since_noncurrent_time == 30
    error_message = "non-current versions are deleted after 30 days"
  }
  assert {
    condition     = length(google_storage_bucket.velero.retention_policy) == 0 && length(google_storage_bucket.velero.encryption) == 0
    error_message = "no retention policy, Google's default encryption"
  }
}

run "the_bundle_bucket_keeps_objects_30_days_deletes_at_90_and_is_not_locked" {
  command = plan

  assert {
    condition     = google_storage_bucket.bundle.name == "your-project-id-deploy-bundle" && google_storage_bucket.bundle.uniform_bucket_level_access && google_storage_bucket.bundle.public_access_prevention == "enforced" && !google_storage_bucket.bundle.force_destroy
    error_message = "a private bucket of its own"
  }
  assert {
    condition     = google_storage_bucket.bundle.versioning[0].enabled
    error_message = "versions on"
  }
  assert {
    condition     = tostring(google_storage_bucket.bundle.retention_policy[0].retention_period) == "2592000" && google_storage_bucket.bundle.retention_policy[0].is_locked == false
    error_message = "30 days, not locked unless asked"
  }
  assert {
    condition     = one(one(google_storage_bucket.bundle.lifecycle_rule).action).type == "Delete" && one(one(google_storage_bucket.bundle.lifecycle_rule).condition).age == 90
    error_message = "deleted after 90 days"
  }
}

run "the_lock_comes_only_from_its_own_switch" {
  command = plan

  variables {
    bundle_retention_lock_enabled = true
  }

  assert {
    condition     = google_storage_bucket.bundle.retention_policy[0].is_locked == true && length(google_storage_bucket.velero.retention_policy) == 0
    error_message = "the switch locks the bundle's retention, never Velero's bucket"
  }
}

run "veleros_rights_are_exactly_the_plugins_list" {
  command = plan

  assert {
    condition = google_project_iam_custom_role.velero_snapshots.permissions == toset([
      "compute.disks.get", "compute.disks.create", "compute.disks.createSnapshot", "compute.projects.get",
      "compute.snapshots.get", "compute.snapshots.create", "compute.snapshots.useReadOnly", "compute.snapshots.delete",
      "compute.snapshots.setLabels", "compute.zones.get",
    ])
    error_message = "the compute permissions"
  }
  assert {
    condition     = google_project_iam_custom_role.velero_objects.permissions == toset(["storage.objects.create", "storage.objects.delete", "storage.objects.get", "storage.objects.list"])
    error_message = "the storage permissions"
  }
  assert {
    condition     = google_project_iam_custom_role.velero_sign.permissions == toset(["iam.serviceAccounts.signBlob"])
    error_message = "signing only"
  }
  assert {
    condition     = google_project_iam_member.this.role == "projects/your-project-id/roles/veleroSnapshots" && google_project_iam_member.this.member == "serviceAccount:velero@your-project-id.iam.gserviceaccount.com"
    error_message = "the one project grant is the snapshot role"
  }
  assert {
    condition     = google_storage_bucket_iam_member.velero.bucket == "your-project-id-velero" && google_storage_bucket_iam_member.velero.role == "projects/your-project-id/roles/veleroObjects" && google_storage_bucket_iam_member.velero.member == "serviceAccount:velero@your-project-id.iam.gserviceaccount.com"
    error_message = "objects of its own bucket only"
  }
  assert {
    condition     = google_service_account_iam_member.velero_sign.service_account_id == google_service_account.velero.name && google_service_account_iam_member.velero_sign.role == "projects/your-project-id/roles/veleroSignBlob" && google_service_account_iam_member.velero_sign.member == "serviceAccount:velero@your-project-id.iam.gserviceaccount.com"
    error_message = "it signs for itself only"
  }
}

run "the_bundles_identity_may_only_create_objects" {
  command = plan

  assert {
    condition     = google_project_iam_custom_role.bundle_upload.permissions == toset(["storage.objects.create"])
    error_message = "create, and no read, delete or overwrite"
  }
  assert {
    condition     = google_storage_bucket_iam_member.bundle.bucket == "your-project-id-deploy-bundle" && google_storage_bucket_iam_member.bundle.role == "projects/your-project-id/roles/deployBundleUpload" && google_storage_bucket_iam_member.bundle.member == "serviceAccount:deploy-bundle@your-project-id.iam.gserviceaccount.com"
    error_message = "on its own bucket only"
  }
}

run "one_kubernetes_account_each_may_use_an_identity" {
  command = plan

  assert {
    condition     = google_service_account_iam_member.velero.role == "roles/iam.workloadIdentityUser" && google_service_account_iam_member.velero.service_account_id == google_service_account.velero.name && google_service_account_iam_member.velero.member == "serviceAccount:your-project-id.svc.id.goog[velero/velero]"
    error_message = "only velero/velero"
  }
  assert {
    condition     = google_service_account_iam_member.bundle.role == "roles/iam.workloadIdentityUser" && google_service_account_iam_member.bundle.service_account_id == google_service_account.bundle.name && google_service_account_iam_member.bundle.member == "serviceAccount:your-project-id.svc.id.goog[platform-backup/deploy-bundle]"
    error_message = "only platform-backup/deploy-bundle"
  }
}

run "the_account_names_are_variables" {
  command = plan

  variables {
    velero_service_account_name = "velero-server"
  }

  assert {
    condition     = google_service_account_iam_member.velero.member == "serviceAccount:your-project-id.svc.id.goog[velero/velero-server]"
    error_message = "the name reaches the member"
  }
}

run "a_name_that_could_widen_the_member_is_rejected" {
  command = plan

  variables {
    velero_service_account_name = "velero]"
    bundle_namespace            = "*"
    bundle_service_account_name = "a/b"
  }

  expect_failures = [var.velero_service_account_name, var.bundle_namespace, var.bundle_service_account_name]
}

run "only_the_projects_owners_keep_the_legacy_read_roles" {
  command = plan

  assert {
    condition     = toset(keys(google_storage_bucket_iam_binding.velero_readers)) == toset(["roles/storage.legacyBucketReader", "roles/storage.legacyObjectReader"]) && toset(keys(google_storage_bucket_iam_binding.bundle_readers)) == toset(["roles/storage.legacyBucketReader", "roles/storage.legacyObjectReader"])
    error_message = "both legacy read roles of both buckets"
  }
  assert {
    condition     = alltrue([for r, b in google_storage_bucket_iam_binding.velero_readers : b.role == r && b.bucket == "your-project-id-velero" && b.members == toset(["projectOwner:your-project-id"])])
    error_message = "Velero's bucket: the owners only, no viewer"
  }
  assert {
    condition     = alltrue([for r, b in google_storage_bucket_iam_binding.bundle_readers : b.role == r && b.bucket == "your-project-id-deploy-bundle" && b.members == toset(["projectOwner:your-project-id"])])
    error_message = "the bundle bucket: the owners only, no viewer"
  }
}

run "what_velero_deletes_stays_recoverable_for_30_days" {
  command = plan

  assert {
    condition     = google_storage_bucket.velero.soft_delete_policy[0].retention_duration_seconds == 2592000
    error_message = "soft delete of 30 days on Velero's bucket"
  }
}
