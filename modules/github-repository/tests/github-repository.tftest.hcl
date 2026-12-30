# Mock-provider tests: no credentials, no API calls.
mock_provider "github" {}

variables {
  name = "r"
  repository = {
    visibility = "public"
    security   = { secret_scanning = true, push_protection = true }
    rulesets = {
      main = {
        target  = "branch"
        include = ["~DEFAULT_BRANCH"]
        rules   = { pull_request_merge_methods = ["squash"], required_checks = ["CI OK"] }
      }
    }
    environments = {
      prod = { reviewers_owner = true, wait_timer = 5, branch_patterns = ["main"], tag_patterns = ["v*"] }
    }
    allowed_action_patterns = ["actions/checkout@*"]
  }
  owner_user_id = 1
}

run "plan_shape" {
  command = plan

  assert {
    condition     = join(",", output.ruleset_names) == "main"
    error_message = "one ruleset named main"
  }
  assert {
    condition     = length(github_repository_environment_deployment_policy.this) == 2
    error_message = "one policy per pattern"
  }
  assert {
    condition     = github_repository.this.archive_on_destroy == true
    error_message = "a destroy archives"
  }
  assert {
    condition     = length(github_actions_repository_permissions.this) == 1
    error_message = "permissions managed when patterns are given"
  }
  assert {
    condition     = github_actions_variable.this.variable_name == "SETTINGS_AS_CODE" && github_actions_variable.this.value == "true"
    error_message = "every repository is marked SETTINGS_AS_CODE=true"
  }
}

run "private_free_repository_has_no_extras" {
  command = plan

  variables {
    repository = { visibility = "private" }
  }

  assert {
    condition     = length(github_repository_ruleset.this) == 0 && length(github_actions_repository_permissions.this) == 0
    error_message = "no rulesets, no permissions by default"
  }
  assert {
    condition     = github_actions_variable.this.value == "true"
    error_message = "the marker variable is unconditional"
  }
}

run "bad_visibility_refused" {
  command = plan

  variables {
    repository = { visibility = "internal" }
  }

  expect_failures = [var.repository]
}

run "pages_only_when_asked" {
  command = plan

  assert {
    condition     = length(github_repository_pages.this) == 0
    error_message = "no Pages resource by default"
  }
}

run "pages_resource_with_build_type" {
  command = plan

  variables {
    repository = { visibility = "public", pages_build_type = "workflow" }
  }

  assert {
    condition     = length(github_repository_pages.this) == 1 && github_repository_pages.this[0].build_type == "workflow"
    error_message = "one Pages resource, built by a workflow"
  }
}

# The github root passes import_enabled (read only by github/imports.tf) inside an environment: the module's type
# drops an attribute it does not declare, so the type needs no change.
run "an_unknown_environment_attribute_is_dropped" {
  command = plan

  variables {
    repository = {
      visibility   = "public"
      environments = { new = { branch_patterns = ["main"], import_enabled = false } }
    }
  }

  assert {
    condition     = length(github_repository_environment.this) == 1 && length(github_repository_environment_deployment_policy.this) == 1
    error_message = "the environment and its policy are planned with the extra attribute present"
  }
}

run "no_code_scanning_rule_by_default" {
  command = plan

  assert {
    condition     = length(github_repository_ruleset.this["main"].rules[0].required_code_scanning) == 0
    error_message = "a ruleset has no code scanning rule unless it is asked for"
  }
}

run "code_scanning_blocks_new_serious_findings" {
  command = plan

  variables {
    repository = {
      visibility = "public"
      rulesets = {
        main = {
          target  = "branch"
          include = ["~DEFAULT_BRANCH"]
          rules   = { code_scanning = true }
        }
      }
    }
  }

  assert {
    condition = [
      for t in github_repository_ruleset.this["main"].rules[0].required_code_scanning[0].required_code_scanning_tool :
      "${t.tool} ${t.security_alerts_threshold} ${t.alerts_threshold}"
    ] == ["CodeQL high_or_higher errors"]
    error_message = "CodeQL alone, security findings from high, other findings from error"
  }
}

run "no_labels_by_default" {
  command = plan

  assert {
    condition     = length(github_issue_label.this) == 0
    error_message = "no label is managed unless it is asked for"
  }
}

run "one_resource_per_label" {
  command = plan

  variables {
    repository = {
      visibility = "public"
      labels     = { "from: person" = { color = "1d76db", description = "Opened by a person" } }
    }
  }

  assert {
    condition = [for n, l in github_issue_label.this : "${n}|${l.name}|${l.color}|${l.description}|${l.repository}"] == [
      "from: person|from: person|1d76db|Opened by a person|r"
    ]
    error_message = "one label resource, keyed and named by the label"
  }
}

run "nobody_goes_past_a_ruleset_by_default" {
  command = plan

  assert {
    condition     = length(github_repository_ruleset.this["main"].bypass_actors) == 0
    error_message = "a ruleset has no bypass unless it is asked for"
  }
}

run "the_owners_may_go_past_one_ruleset_only" {
  command = plan

  variables {
    repository = {
      visibility = "private"
      rulesets = {
        final = { target = "branch", include = ["refs/heads/platform"], rules = {} }
        owner = {
          target            = "branch"
          include           = ["refs/heads/platform"]
          bypass_org_owners = true
          rules             = { update = true, deletion = false, non_fast_forward = false }
        }
      }
    }
  }

  assert {
    condition     = length(github_repository_ruleset.this["final"].bypass_actors) == 0
    error_message = "the bypass of one ruleset reached another"
  }
  assert {
    condition     = join(",", [for a in github_repository_ruleset.this["owner"].bypass_actors : "${a.actor_type}/${a.actor_id}/${a.bypass_mode}"]) == "OrganizationAdmin/1/always"
    error_message = "exactly the organization's owners"
  }
}
