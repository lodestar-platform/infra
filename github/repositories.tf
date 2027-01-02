# The organization's repositories as they are live. Environment reviewers are the owner, a private input, so no ID
# or login is written here. (`deploy` is private: its rulesets need the organization's GitHub Team plan.)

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

  # The pull request labels of every public repository; what sets them is "Labels of a pull request" in pipelines' docs.
  labels = {
    "from: person"     = { color = "1d76db", description = "Opened by a person" }
    "from: renovate"   = { color = "0e8a16", description = "Opened by Renovate" }
    "from: dependabot" = { color = "006b75", description = "Opened by Dependabot" }
    "from: release"    = { color = "5319e7", description = "A release pull request opened by a bot" }
    "kind: feature"    = { color = "a2eeef", description = "A new feature (feat)" }
    "kind: fix"        = { color = "d73a4a", description = "A bug fix (fix)" }
    "kind: docs"       = { color = "0075ca", description = "Documentation only (docs)" }
    "kind: ci"         = { color = "fbca04", description = "CI or build changes (ci, build)" }
    "kind: deps"       = { color = "c5def5", description = "A dependency update (deps, deps-dev)" }
    "kind: other"      = { color = "ededed", description = "Any other type of change" }
    "breaking"         = { color = "b60205", description = "Breaks something for users (!)" }
  }

  repositories = {
    pipelines = {
      visibility              = "public"
      has_wiki                = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      labels                  = local.labels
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

    charts = {
      visibility              = "public"
      has_wiki                = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      labels                  = local.labels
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
        # One tag stream per chart, as in app-lib-v1.2.3. Only the release App makes a version tag.
        release-tags = {
          target      = "tag"
          include     = ["refs/tags/app-lib-v*", "refs/tags/tenant-v*", "refs/tags/secret-store-v*", "refs/tags/deletion-guard-v*"]
          bypass_apps = [var.release_app_id]
          rules       = { creation = true, deletion = false, non_fast_forward = false }
        }
        # Nobody moves or deletes one, the App included: a release is published from its tag.
        release-tags-final = {
          target  = "tag"
          include = ["refs/tags/app-lib-v*", "refs/tags/tenant-v*", "refs/tags/secret-store-v*", "refs/tags/deletion-guard-v*"]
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
      rulesets = {
        # No App goes past this one. CodeQL does not run on a private repository here, so there is no code scanning rule.
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules = {
            pull_request_merge_methods = ["squash"]
            required_checks            = local.checks
            strict_checks              = true
          }
        }
        # Argo CD runs what is signed on `platform`. Nobody rewinds or deletes it, the owner included: a rewound branch would
        # hold only good signatures.
        platform-final = {
          target  = "branch"
          include = ["refs/heads/platform"]
          rules   = { deletion = true, non_fast_forward = true }
        }
        # Only an owner of the organization makes and updates it (`make sign-merge`), no App and no other person.
        platform-owner = {
          target            = "branch"
          include           = ["refs/heads/platform"]
          bypass_org_owners = true
          rules             = { creation = true, update = true, deletion = false, non_fast_forward = false }
        }
        # The repository has no tags, and nobody makes one. Argo CD 3.6 takes a tag for a branch of the same short name, and an old
        # commit keeps its good signature: a tag `platform` on one could bring back what was replaced.
        no-tags = {
          target  = "tag"
          include = ["~ALL"]
          rules   = { creation = true, update = true }
        }
      }
    }

    infra = {
      visibility              = "public"
      has_wiki                = true
      security                = local.secure
      allowed_action_patterns = local.action_patterns
      labels                  = local.labels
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
      labels                  = local.labels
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
      labels                  = local.labels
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
      labels                  = local.labels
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
