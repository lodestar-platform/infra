#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/ci-changed.sh: which root's plan a pull request's changed files trigger.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  SCRIPT="${ROOT}/scripts/ci-changed.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/out"
  : > "${GITHUB_OUTPUT}"
  unset GITHUB_EVENT_NAME
}

# usage: files <root> <path>...
files() { local r="$1"; shift; printf '%s\n' "$@" | "${SCRIPT}" "${r}"; }

@test "envs/apps changes trigger apps and not prod" {
  files apps envs/apps/main.tf
  grep -qx 'run=true' "${GITHUB_OUTPUT}"
  : > "${GITHUB_OUTPUT}"
  files prod envs/apps/main.tf
  grep -qx 'run=false' "${GITHUB_OUTPUT}"
}

@test "envs/prod and bootstrap/prod changes trigger prod and not apps" {
  files prod envs/prod/main.tf
  grep -qx 'run=true' "${GITHUB_OUTPUT}"
  : > "${GITHUB_OUTPUT}"
  files prod bootstrap/prod/main.tf
  grep -qx 'run=true' "${GITHUB_OUTPUT}"
  : > "${GITHUB_OUTPUT}"
  files apps envs/prod/main.tf bootstrap/prod/main.tf
  grep -qx 'run=false' "${GITHUB_OUTPUT}"
}

@test "modules trigger both" {
  files apps modules/gcp-gke/main.tf
  files prod modules/gcp-gke/main.tf
  [ "$(grep -cx 'run=true' "${GITHUB_OUTPUT}")" -eq 2 ]
}

@test "the plan scripts and the plan workflow trigger both" {
  for f in scripts/ci-plan.sh scripts/ci-changed.sh scripts/lib/redaction.sh scripts/ci-plan-policy.sh \
    scripts/ci-plan-encrypted.sh .github/workflows/plan.yml; do
    : > "${GITHUB_OUTPUT}"; files apps "${f}"; grep -qx 'run=true' "${GITHUB_OUTPUT}"
    : > "${GITHUB_OUTPUT}"; files prod "${f}"; grep -qx 'run=true' "${GITHUB_OUTPUT}"
  done
}

@test "unrelated files and look-alike prefixes trigger neither" {
  for r in apps prod; do
    : > "${GITHUB_OUTPUT}"
    files "${r}" README.md docs/x.md envs/apps-old/a.tf envs/production/a.tf bootstrap/prod2/a.tf bootstrap/main.tf
    grep -qx 'run=false' "${GITHUB_OUTPUT}"
  done
}

@test "an empty file list triggers nothing" {
  run "${SCRIPT}" prod < /dev/null
  [ "${status}" -eq 0 ]
  grep -qx 'run=false' "${GITHUB_OUTPUT}"
}

@test "workflow_dispatch always runs" {
  GITHUB_EVENT_NAME=workflow_dispatch run "${SCRIPT}" prod < /dev/null
  grep -qx 'run=true' "${GITHUB_OUTPUT}"
}

@test "an unknown root is a usage error" {
  run "${SCRIPT}" staging < /dev/null
  [ "${status}" -ne 0 ]
}

@test "github changes trigger github and not the env roots" {
  for p in github/org.tf modules/github-repository/main.tf scripts/github-settings-check.sh scripts/github-import-ids.sh scripts/ci-github-inputs.sh scripts/ci-plan.sh .github/workflows/plan.yml; do
    : > "${GITHUB_OUTPUT}"
    files github "${p}"
    grep -qx 'run=true' "${GITHUB_OUTPUT}"
  done
  for r in apps prod; do
    : > "${GITHUB_OUTPUT}"
    files "${r}" github/org.tf scripts/github-settings-check.sh
    grep -qx 'run=false' "${GITHUB_OUTPUT}"
  done
}

@test "other modules and env roots do not trigger github" {
  files github modules/gcp-ci-planner/main.tf envs/apps/main.tf bootstrap/main.tf
  grep -qx 'run=false' "${GITHUB_OUTPUT}"
}

@test "a change of the project registry alone plans no root and starts no apply" {
  for r in apps prod github; do
    : > "${GITHUB_OUTPUT}"
    files "${r}" registry/projects/a.yaml registry/project.schema.json registry/README.md scripts/registry_check.py
    grep -qx 'run=false' "${GITHUB_OUTPUT}"
  done
  # the workflows' own path filters: neither plan.yml nor apply.yml starts for it
  run ! grep -E '^ +- "(registry|\*\*)|scripts/(\*\*|\*\.py|registry)' "${ROOT}/.github/workflows/plan.yml" "${ROOT}/.github/workflows/apply.yml"
}
