variable "name" {
  type        = string
  description = "Repository name."
}

variable "owner_user_id" {
  type        = number
  description = "Numeric user ID of the organization owner, for environments with reviewers_owner."
  default     = null
}

variable "repository" {
  description = "The repository's settings. Defaults are the live values of the managed repositories."
  type = object({
    visibility  = string
    description = optional(string, "")
    homepage    = optional(string, "")
    topics      = optional(list(string), [])
    has_wiki    = optional(bool, false)
    has_issues  = optional(bool, true)

    allow_auto_merge            = optional(bool, false)
    allow_forking               = optional(bool, true)
    allow_merge_commit          = optional(bool, true)
    allow_rebase_merge          = optional(bool, true)
    allow_squash_merge          = optional(bool, true)
    allow_update_branch         = optional(bool, false)
    delete_branch_on_merge      = optional(bool, false)
    is_template                 = optional(bool, false)
    merge_commit_title          = optional(string, "MERGE_MESSAGE")
    merge_commit_message        = optional(string, "PR_TITLE")
    squash_merge_commit_title   = optional(string, "COMMIT_OR_PR_TITLE")
    squash_merge_commit_message = optional(string, "COMMIT_MESSAGES")

    # null: no security_and_analysis block (private repositories on the Free plan have no such settings).
    security = optional(object({
      secret_scanning = bool
      push_protection = bool
    }))

    # null or "workflow". Only read on create: Pages is ignored afterwards (see main.tf).
    pages_build_type = optional(string)

    # Actions permissions: null leaves them unmanaged; otherwise "selected" with these patterns.
    allowed_action_patterns = optional(list(string))
    # The organization requires SHA pinning (github/org.tf), so GitHub reports true for every
    # repository; false would plan a change GitHub never makes.
    sha_pinning_required = optional(bool, true)

    rulesets = optional(map(object({
      target      = string
      include     = list(string)
      bypass_apps = optional(list(number), [])
      # true: the organization's owners may go past this ruleset. Every other person and every App stays bound.
      bypass_org_owners = optional(bool, false)
      rules = object({
        creation                = optional(bool, false)
        deletion                = optional(bool, true)
        update                  = optional(bool, false)
        non_fast_forward        = optional(bool, true)
        required_linear_history = optional(bool, false)
        required_signatures     = optional(bool, false)
        # null: no pull_request rule.
        pull_request_merge_methods = optional(list(string))
        # null: no required_status_checks rule.
        required_checks = optional(list(string))
        strict_checks   = optional(bool, false)
        # true: a new CodeQL finding of high severity or worse blocks a merge. CodeQL must run on every pull request of the
        # repository: without a result the merge waits.
        code_scanning = optional(bool, false)
      })
    })), {})

    # Labels of issues and pull requests, keyed by name; a label that is not listed is left alone.
    labels = optional(map(object({
      color       = string
      description = string
    })), {})

    environments = optional(map(object({
      reviewers_owner   = optional(bool, false)
      wait_timer        = optional(number, 0)
      can_admins_bypass = optional(bool, false)
      branch_patterns   = optional(list(string), [])
      tag_patterns      = optional(list(string), [])
    })), {})
  })

  validation {
    condition     = contains(["public", "private"], var.repository.visibility)
    error_message = "visibility must be public or private."
  }

  validation {
    condition     = var.repository.pages_build_type == null || var.repository.pages_build_type == "workflow"
    error_message = "pages_build_type must be null or workflow."
  }

  validation {
    condition     = alltrue([for r in var.repository.rulesets : contains(["branch", "tag"], r.target)])
    error_message = "a ruleset target must be branch or tag."
  }
}
