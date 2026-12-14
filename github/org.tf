# The organization's Actions policy, as it is live. Both resources are keyed by the organization name.

import {
  to = github_actions_organization_permissions.this
  id = var.org
}

import {
  to = github_actions_organization_workflow_permissions.this
  id = var.org
}

resource "github_actions_organization_permissions" "this" {
  allowed_actions      = "selected"
  enabled_repositories = "all"
  sha_pinning_required = true
  allowed_actions_config {
    github_owned_allowed = false
    patterns_allowed     = ["actions/attest-build-provenance@*", "actions/attest-sbom@*", "actions/attest@*", "actions/cache/restore@*", "actions/cache/save@*", "actions/cache@*", "actions/checkout@*", "actions/create-github-app-token@*", "actions/dependency-review-action@*", "actions/deploy-pages@*", "actions/download-artifact@*", "actions/setup-node@*", "actions/setup-python@*", "actions/upload-artifact@*", "actions/upload-pages-artifact@*", "astral-sh/setup-uv@*", "docker/build-push-action@*", "docker/login-action@*", "docker/setup-buildx-action@*", "github/codeql-action/analyze@*", "github/codeql-action/init@*", "github/codeql-action/upload-sarif@*", "github/codeql-action@*", "google-github-actions/auth@*", "google-github-actions/get-gke-credentials@*", "googleapis/release-please-action@*", "ossf/scorecard-action@*"]
    verified_allowed     = false
  }
}

resource "github_actions_organization_workflow_permissions" "this" {
  can_approve_pull_request_reviews = false
  default_workflow_permissions     = "read"
  organization_slug                = var.org
}
