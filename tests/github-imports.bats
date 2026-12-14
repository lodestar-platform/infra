#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# github/imports.tf adopts the environments that exist; an environment with import_enabled = false is created instead.
# A root test cannot plan github/ (OpenTofu's mock providers cannot import), so the real `locals` block of imports.tf is
# evaluated by `tofu console` over a small repositories map, with no provider and no backend.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  W="${BATS_TEST_TMPDIR}/w"
  mkdir -p "${W}"
  sed -n '/^locals {/,/^}/p' "${ROOT}/github/imports.tf" > "${W}/main.tf"
  cat >> "${W}/main.tf" <<'TF'
locals {
  repositories = {
    a = { environments = { kept = {}, explicit = { import_enabled = true }, created = { import_enabled = false } } }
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
