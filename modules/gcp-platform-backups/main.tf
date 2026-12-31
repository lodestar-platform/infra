# The platform's backups: a bucket for Velero and one for the nightly Git bundle of the deploy repository, each
# written by one Kubernetes account through Workload Identity, without a key.
locals {
  velero_member = "serviceAccount:${google_service_account.velero.email}"
}

# No retention policy and no lock on this bucket: Velero can't work with one on Google's storage (platform plan).
resource "google_storage_bucket" "velero" {
  name                        = "${var.project_id}-velero"
  project                     = var.project_id
  location                    = var.region
  force_destroy               = false
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  labels = {
    managed-by = "opentofu"
    purpose    = "velero-backups"
  }

  versioning {
    enabled = true
  }

  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      days_since_noncurrent_time = 30
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_storage_bucket" "bundle" {
  name                        = "${var.project_id}-deploy-bundle"
  project                     = var.project_id
  location                    = var.region
  force_destroy               = false
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  labels = {
    managed-by = "opentofu"
    purpose    = "deploy-bundle"
  }

  versioning {
    enabled = true
  }

  # A locked retention policy can never be shortened or removed: it is locked only when the owner asks.
  retention_policy {
    retention_period = 30 * 24 * 60 * 60
    is_locked        = var.bundle_retention_lock_enabled
  }

  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      age = 90
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# --- Velero ---

resource "google_service_account" "velero" {
  project      = var.project_id
  account_id   = "velero"
  display_name = "Velero backups"
}

# The one Kubernetes account that may act as it.
resource "google_service_account_iam_member" "velero" {
  service_account_id = google_service_account.velero.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${var.velero_namespace}/${var.velero_service_account_name}]"
}

# The permissions of velero-plugin-for-gcp v1.14.x (Velero 1.18), from its README at tag v1.14.5.
resource "google_project_iam_custom_role" "velero_snapshots" {
  project = var.project_id
  role_id = "veleroSnapshots"
  title   = "Velero disk snapshots"
  stage   = "GA"
  permissions = [
    "compute.disks.get",
    "compute.disks.create",
    "compute.disks.createSnapshot",
    "compute.projects.get",
    "compute.snapshots.get",
    "compute.snapshots.create",
    "compute.snapshots.useReadOnly",
    "compute.snapshots.delete",
    "compute.snapshots.setLabels",
    "compute.zones.get",
  ]
}

# No IAM condition: Velero's disks and snapshots have names that are not known beforehand, and the role also reads
# the project and the zones, which a condition on disks and snapshots would deny.
resource "google_project_iam_member" "velero" {
  project = var.project_id
  role    = "projects/${var.project_id}/roles/${google_project_iam_custom_role.velero_snapshots.role_id}"
  member  = local.velero_member
}

resource "google_project_iam_custom_role" "velero_objects" {
  project     = var.project_id
  role_id     = "veleroObjects"
  title       = "Velero backup objects"
  stage       = "GA"
  permissions = ["storage.objects.create", "storage.objects.delete", "storage.objects.get", "storage.objects.list"]
}

resource "google_storage_bucket_iam_member" "velero" {
  bucket = google_storage_bucket.velero.name
  role   = "projects/${var.project_id}/roles/${google_project_iam_custom_role.velero_objects.role_id}"
  member = local.velero_member
}

resource "google_project_iam_custom_role" "velero_sign" {
  project     = var.project_id
  role_id     = "veleroSignBlob"
  title       = "Velero signed addresses"
  stage       = "GA"
  permissions = ["iam.serviceAccounts.signBlob"]
}

# On its own service account only: it signs as itself and as nobody else.
resource "google_service_account_iam_member" "velero_sign" {
  service_account_id = google_service_account.velero.name
  role               = "projects/${var.project_id}/roles/${google_project_iam_custom_role.velero_sign.role_id}"
  member             = local.velero_member
}

# --- the bundle of the deploy repository ---

resource "google_service_account" "bundle" {
  project      = var.project_id
  account_id   = "deploy-bundle"
  display_name = "Nightly bundle of the deploy repository"
}

resource "google_service_account_iam_member" "bundle" {
  service_account_id = google_service_account.bundle.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${var.bundle_namespace}/${var.bundle_service_account_name}]"
}

# Create only: without storage.objects.delete an object can't be overwritten either.
resource "google_project_iam_custom_role" "bundle_upload" {
  project     = var.project_id
  role_id     = "deployBundleUpload"
  title       = "Upload the deploy bundle"
  stage       = "GA"
  permissions = ["storage.objects.create"]
}

resource "google_storage_bucket_iam_member" "bundle" {
  bucket = google_storage_bucket.bundle.name
  role   = "projects/${var.project_id}/roles/${google_project_iam_custom_role.bundle_upload.role_id}"
  member = "serviceAccount:${google_service_account.bundle.email}"
}
