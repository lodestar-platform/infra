locals {
  r = var.repository

  # One deployment policy per environment pattern. The key (<env>/branch/<pattern> or <env>/tag/<pattern>) is
  # also what scripts/github-import-ids.sh writes in the import blocks.
  policies = merge([
    for env, e in local.r.environments : merge(
      { for p in e.branch_patterns : "${env}/branch/${p}" => { environment = env, branch = p, tag = null } },
      { for p in e.tag_patterns : "${env}/tag/${p}" => { environment = env, branch = null, tag = p } },
    )
  ]...)
}

resource "github_repository" "this" {
  # checkov:skip=CKV_GIT_1:the platform repositories are public on purpose; visibility is a module input
  name        = var.name
  visibility  = local.r.visibility
  description = local.r.description
  # An empty homepage is the same as none.
  homepage_url = local.r.homepage
  topics       = local.r.topics
  has_wiki     = local.r.has_wiki
  has_issues   = local.r.has_issues
  has_projects = true

  allow_auto_merge            = local.r.allow_auto_merge
  allow_forking               = local.r.allow_forking
  allow_merge_commit          = local.r.allow_merge_commit
  allow_rebase_merge          = local.r.allow_rebase_merge
  allow_squash_merge          = local.r.allow_squash_merge
  allow_update_branch         = local.r.allow_update_branch
  delete_branch_on_merge      = local.r.delete_branch_on_merge
  is_template                 = local.r.is_template
  merge_commit_title          = local.r.merge_commit_title
  merge_commit_message        = local.r.merge_commit_message
  squash_merge_commit_title   = local.r.squash_merge_commit_title
  squash_merge_commit_message = local.r.squash_merge_commit_message

  # A destroy archives the repository instead of deleting it; prevent_destroy refuses the plan outright.
  archive_on_destroy = true

  dynamic "security_and_analysis" {
    for_each = local.r.security == null ? [] : [local.r.security]
    content {
      secret_scanning {
        status = security_and_analysis.value.secret_scanning ? "enabled" : "disabled"
      }
      secret_scanning_push_protection {
        status = security_and_analysis.value.push_protection ? "enabled" : "disabled"
      }
    }
  }

  lifecycle {
    prevent_destroy = true
    # A read-only token's REST view returns null for the merge settings, so a read-only plan or drift would always
    # differ. Their values apply when a repository is created; drift is caught by scripts/github-settings-check.sh.
    ignore_changes = [
      allow_auto_merge, allow_merge_commit, allow_rebase_merge, allow_squash_merge, allow_update_branch,
      delete_branch_on_merge, merge_commit_title, merge_commit_message, squash_merge_commit_title,
      squash_merge_commit_message,
    ]
  }
}

resource "github_repository_pages" "this" {
  count = local.r.pages_build_type == null ? 0 : 1

  repository = github_repository.this.name
  build_type = local.r.pages_build_type

  lifecycle {
    prevent_destroy = true
  }
}

resource "github_repository_ruleset" "this" {
  for_each = local.r.rulesets

  repository  = github_repository.this.name
  name        = each.key
  target      = each.value.target
  enforcement = "active"

  dynamic "bypass_actors" {
    for_each = each.value.bypass_apps
    content {
      actor_id    = bypass_actors.value
      actor_type  = "Integration"
      bypass_mode = "always"
    }
  }

  dynamic "bypass_actors" {
    for_each = each.value.bypass_org_owners ? [1] : []
    content {
      # GitHub's fixed number for the role, not a person's ID.
      actor_id    = 1
      actor_type  = "OrganizationAdmin"
      bypass_mode = "always"
    }
  }

  conditions {
    ref_name {
      include = each.value.include
      exclude = []
    }
  }

  rules {
    creation                = each.value.rules.creation
    deletion                = each.value.rules.deletion
    update                  = each.value.rules.update
    non_fast_forward        = each.value.rules.non_fast_forward
    required_linear_history = each.value.rules.required_linear_history
    required_signatures     = each.value.rules.required_signatures

    dynamic "pull_request" {
      for_each = each.value.rules.pull_request_merge_methods == null ? [] : [each.value.rules.pull_request_merge_methods]
      content {
        allowed_merge_methods             = pull_request.value
        dismiss_stale_reviews_on_push     = false
        require_code_owner_review         = false
        require_last_push_approval        = false
        required_approving_review_count   = 0
        required_review_thread_resolution = false
      }
    }

    dynamic "required_status_checks" {
      for_each = each.value.rules.required_checks == null ? [] : [each.value.rules.required_checks]
      content {
        strict_required_status_checks_policy = each.value.rules.strict_checks
        do_not_enforce_on_create             = false
        dynamic "required_check" {
          for_each = required_status_checks.value
          content {
            context = required_check.value
            # 15368 is the GitHub Actions app: a check only counts when Actions produced it.
            integration_id = 15368
          }
        }
      }
    }

    dynamic "required_code_scanning" {
      for_each = each.value.rules.code_scanning ? [true] : []
      content {
        required_code_scanning_tool {
          tool                      = "CodeQL"
          security_alerts_threshold = "high_or_higher"
          alerts_threshold          = "errors"
        }
      }
    }
  }
}

resource "github_repository_environment" "this" {
  for_each = local.r.environments

  repository          = github_repository.this.name
  environment         = each.key
  wait_timer          = each.value.wait_timer
  can_admins_bypass   = each.value.can_admins_bypass
  prevent_self_review = false

  dynamic "reviewers" {
    for_each = each.value.reviewers_owner ? [1] : []
    content {
      users = [var.owner_user_id]
      teams = []
    }
  }

  dynamic "deployment_branch_policy" {
    for_each = length(each.value.branch_patterns) + length(each.value.tag_patterns) > 0 ? [1] : []
    content {
      protected_branches     = false
      custom_branch_policies = true
    }
  }
}

resource "github_repository_environment_deployment_policy" "this" {
  for_each = local.policies

  repository     = github_repository.this.name
  environment    = github_repository_environment.this[each.value.environment].environment
  branch_pattern = each.value.branch
  tag_pattern    = each.value.tag
}

resource "github_actions_repository_permissions" "this" {
  count = local.r.allowed_action_patterns == null ? 0 : 1

  repository           = github_repository.this.name
  enabled              = true
  allowed_actions      = "selected"
  sha_pinning_required = local.r.sha_pinning_required

  allowed_actions_config {
    github_owned_allowed = false
    verified_allowed     = false
    patterns_allowed     = local.r.allowed_action_patterns
  }
}

# One resource per label: github_issue_labels (plural) would delete every label it does not list.
resource "github_issue_label" "this" {
  for_each = local.r.labels

  repository  = github_repository.this.name
  name        = each.key
  color       = each.value.color
  description = each.value.description
}

# The template's settings script refuses --apply where this variable is set: these settings are code here.
resource "github_actions_variable" "this" {
  repository    = github_repository.this.name
  variable_name = "SETTINGS_AS_CODE"
  value         = "true"
}
