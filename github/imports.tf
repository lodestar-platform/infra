# Import blocks keyed by name only. The ones that need a numeric ID (rulesets, deployment policies) are generated
# into the untracked imports.local.tf by scripts/github-import-ids.sh. The blocks do nothing once the resources
# are in state; they may stay. A new environment sets `import_enabled = false` in repositories.tf to be created instead.

locals {
  environment_imports = merge([
    for repo, v in local.repositories : { for env, e in try(v.environments, {}) : "${repo}:${env}" => { repo = repo, env = env } if try(e.import_enabled, true) }
  ]...)
}

import {
  for_each = local.repositories
  to       = module.repository[each.key].github_repository.this
  id       = each.key
}

import {
  for_each = local.repositories
  to       = module.repository[each.key].github_actions_repository_permissions.this[0]
  id       = each.key
}

import {
  for_each = local.environment_imports
  to       = module.repository[each.value.repo].github_repository_environment.this[each.value.env]
  id       = each.key
}

# Pages is imported by repository name.
import {
  for_each = { for k, v in local.repositories : k => v if try(v.pages_build_type, null) != null }
  to       = module.repository[each.key].github_repository_pages.this[0]
  id       = each.key
}
