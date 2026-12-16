#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# github/imports.tf adopts the environments that exist; an environment with import_enabled = false is created instead.
# A root test cannot plan github/ (OpenTofu's mock providers cannot import), so the real `locals` block of imports.tf is
# evaluated by `tofu console` over a small repositories map, with no provider and no backend.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  W="${BATS_TEST_TMPDIR}/w"
  mkdir -p "${W}"
  sed -n '/^locals {/,/^}/p' "${ROOT}/github/imports.tf" > "${W}/main.tf"
  cat >> "${W}/main.tf" <<'TF'
locals {
  repositories = {
    a = {
      environments = { kept = {}, explicit = { import_enabled = true }, created = { import_enabled = false, branch_patterns = ["main"], tag_patterns = ["v*"] } }
      rulesets     = { main = {} }
    }
    b = { visibility = "public" }
    c = { environments = { created = { import_enabled = false } } }
  }
}
TF
}

@test "environment_imports keeps an environment without the flag or with true, and drops import_enabled = false" {
  keys="$(cd "${W}" && echo 'join(",", sort(keys(local.environment_imports)))' | tofu console)"
  [ "${keys}" = '"a:explicit,a:kept"' ]
}

@test "the new approval environments are created, not imported" {
  for e in apply-apps apply-prod; do
    grep -qE "^ +${e} = \{.*import_enabled = false" "${ROOT}/github/repositories.tf"
  done
}

console() { (cd "${W}" && echo "$1" | tofu console); }

@test "deployment_policy_keys has the declared branch and tag patterns, and not an undeclared environment or pattern" {
  [ "$(console 'join(",", sort(local.deployment_policy_keys))')" = '"a:created/branch/main,a:created/tag/v*"' ]
}

@test "ruleset_keys has the declared rulesets only" {
  [ "$(console 'join(",", sort(local.ruleset_keys))')" = '"a:main"' ]
}

@test "a generated-style map filtered by the keys drops what the configuration no longer declares" {
  [ "$(console 'join(",", sort(keys({ for k, v in { "a:created/branch/main" = 1, "a:old-env/branch/main" = 2, "a:created/branch/dev" = 3 } : k => v if contains(local.deployment_policy_keys, k) })))')" = '"a:created/branch/main"' ]
  [ "$(console 'join(",", sort(keys({ for k, v in { "a:main" = 1, "a:gone" = 2 } : k => v if contains(local.ruleset_keys, k) })))')" = '"a:main"' ]
}

# `validate` does not plan imports, so this proves only that a generated file in the new shape (one declared and one
# undeclared policy, referencing local.deployment_policy_keys and local.ruleset_keys of imports.tf) is valid configuration.
@test "a generated file with one declared and one undeclared policy validates in a copy of github/" {
  V="${BATS_TEST_TMPDIR}/v"
  mkdir -p "${V}"
  cp "${ROOT}"/github/*.tf "${ROOT}"/github/*.json "${V}/"
  rm "${V}/backend.tf"
  sed -i "s#\.\./modules#${ROOT}/modules#" "${V}"/*.tf
  cat > "${V}/imports.local.tf" <<'TF'
import {
  for_each = { for k, v in {
    "infra:main" = { repo = "infra", name = "main", id = "infra:1" }
  } : k => v if contains(local.ruleset_keys, k) }
  to = module.repository[each.value.repo].github_repository_ruleset.this[each.value.name]
  id = each.value.id
}

import {
  for_each = { for k, v in {
    "infra:apply-apps/branch/main"       = { repo = "infra", name = "apply-apps/branch/main", id = "infra:apply-apps:2" }
    "infra:infra-apply-apps/branch/main" = { repo = "infra", name = "infra-apply-apps/branch/main", id = "infra:infra-apply-apps:3" }
  } : k => v if contains(local.deployment_policy_keys, k) }
  to = module.repository[each.value.repo].github_repository_environment_deployment_policy.this[each.value.name]
  id = each.value.id
}
TF
  cd "${V}"
  tofu init -backend=false -input=false >/dev/null
  tofu validate
}
