# Empty containers for the read-only GitHub App that the github root uses to read the repository settings. They live
# here, next to the CI identities, so no CI apply can change who reads them. The values are added by hand with
# `gcloud secrets versions add` and never go through OpenTofu (they would land in state): no secret version resource.
locals {
  github_app_secrets = toset(["lodestar-github-app-id", "lodestar-github-key"])
}

resource "google_secret_manager_secret" "this" {
  # checkov:skip=CKV_GCP_82:deletion protection is not part of the hand-built secrets pattern
  # checkov:skip=CKV_GCP_83:Google-managed encryption, as the app secrets
  # checkov:skip=CKV2_GCP_20:rotation is done by hand by adding a version
  for_each = local.github_app_secrets

  project   = var.project_id
  secret_id = each.key

  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }

  depends_on = [google_project_service.this]
}

# Secret-level grants (not project-level): only the read-only planner, which plan and drift both use, reads them.
resource "google_secret_manager_secret_iam_member" "this" {
  for_each = google_secret_manager_secret.this

  project   = var.project_id
  secret_id = each.value.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${module.ci_planner.ci_service_account}"
}
