# The organization's repositories as they are live. Environment reviewers are the owner, a private input, so no ID
# or login is written here. (`deploy` is private on the Free plan: it can hold no rulesets.)

locals {
  owner_user_id = var.owner_user_id

  pages_repo = "${var.org}.github.io"

  checks = ["CI OK", "PR title (Conventional Commits)"]

  # The same allow-list on every repository.
  action_patterns = [
    "actions/attest-build-provenance@*", "actions/attest-sbom@*", "actions/attest@*", "actions/cache/restore@*",
    "actions/cache/save@*", "actions/cache@*", "actions/checkout@*", "actions/create-github-app-token@*",
    "actions/dependency-review-action@*", "actions/deploy-pages@*", "actions/download-artifact@*",
    "actions/setup-node@*", "actions/setup-python@*", "actions/upload-artifact@*", "actions/upload-pages-artifact@*",
    "astral-sh/setup-uv@*", "docker/build-push-action@*", "docker/login-action@*", "docker/setup-buildx-action@*",
    "github/codeql-action/analyze@*", "github/codeql-action/init@*", "github/codeql-action/upload-sarif@*",
    "github/codeql-action@*", "google-github-actions/auth@*", "google-github-actions/get-gke-credentials@*",
    "googleapis/release-please-action@*", "ossf/scorecard-action@*",
  ]

  # The merge settings of every repository, shared with scripts/github-settings-check.sh. `<org>` stands for the organization name.
  merge_settings = { for k, v in jsondecode(file("${path.module}/merge-settings.json")) : replace(k, "<org>", var.org) => v }

  secure = { secret_scanning = true, push_protection = true }

  repositories = {
    pipelines = {
      visibility              = "public"
      has_wiki                = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      rulesets = {
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules = {
            pull_request_merge_methods = ["squash"]
            required_checks            = local.checks
            strict_checks              = true
            code_scanning              = true
          }
        }
        # Only the release App makes a version tag.
        release-tags = {
          target      = "tag"
          include     = ["refs/tags/v*"]
          bypass_apps = [var.release_app_id]
          rules       = { creation = true, deletion = false, non_fast_forward = false }
        }
        # Nobody moves or deletes one, the App included: projects run these workflows by tag, and clusters trust the tag's signature.
        release-tags-final = {
          target  = "tag"
          include = ["refs/tags/v*"]
          rules   = { update = true, deletion = true, non_fast_forward = true }
        }
      }
      environments = {
        # Holds the release App's key.
        release = { can_admins_bypass = true, branch_patterns = ["main"], import_enabled = false }
      }
    }

    deploy = {
      visibility              = "private"
      allow_forking           = false
      allowed_action_patterns = local.action_patterns
    }

    infra = {
      visibility              = "public"
      has_wiki                = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      rulesets = {
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules = {
            pull_request_merge_methods = ["squash"]
            required_checks            = local.checks
            strict_checks              = true
            code_scanning              = true
          }
        }
      }
      environments = {
        # New environments: import_enabled = false, because an import needs an object that already exists.
        apply-apps = { reviewers_owner = true, branch_patterns = ["main"], import_enabled = false }
        apply-prod = { reviewers_owner = true, wait_timer = 5, branch_patterns = ["main"], import_enabled = false }
      }
    }

    fullstack_template = {
      visibility              = "public"
      homepage                = "https://${var.org}.github.io/fullstack_template/"
      has_wiki                = true
      is_template             = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      sha_pinning_required    = true
      rulesets = {
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules = {
            pull_request_merge_methods = ["merge", "squash", "rebase"]
            # The shared CI checks the title inside `CI OK`; a separate title check would stay pending for ever.
            required_checks = ["CI OK"]
          }
        }
        release-tags = {
          target      = "tag"
          include     = ["refs/tags/v*"]
          bypass_apps = [var.release_app_id]
          rules = {
            creation         = true
            update           = true
            non_fast_forward = false
          }
        }
      }
      environments = {
        dev = { can_admins_bypass = true, branch_patterns = ["main"], tag_patterns = ["v*"] }
        qa  = { can_admins_bypass = true, branch_patterns = ["main"], tag_patterns = ["v*"] }
        # The template calls production "prod" since 5.0. production goes once prod is in use.
        prod       = { can_admins_bypass = true, reviewers_owner = true, tag_patterns = ["v*"], import_enabled = false }
        production = { can_admins_bypass = true, reviewers_owner = true, tag_patterns = ["v*"] }
        release    = { can_admins_bypass = true, branch_patterns = ["main"] }
      }
    }

    ".github" = {
      visibility              = "public"
      description             = "The Lodestar Platform organization's profile and brand"
      has_wiki                = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      rulesets = {
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules = {
            pull_request_merge_methods = ["squash"]
            required_checks            = local.checks
            strict_checks              = true
            code_scanning              = true
          }
        }
      }
    }

    (local.pages_repo) = {
      visibility              = "public"
      description             = "Documentation for the Lodestar platform"
      homepage                = "https://${local.pages_repo}"
      pages_build_type        = "workflow"
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      rulesets = {
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules = {
            pull_request_merge_methods = ["squash"]
            required_checks            = local.checks
            strict_checks              = true
            code_scanning              = true
          }
        }
      }
    }
  }
}

module "repository" {
  source   = "../modules/github-repository"
  for_each = local.repositories

  name          = each.key
  repository    = merge(each.value, local.merge_settings[each.key])
  owner_user_id = local.owner_user_id
}
