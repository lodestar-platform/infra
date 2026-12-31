#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# What the CI identities and workflows must stay after the repositories moved into the GitHub organization: no input or
# member of the owner transfer, the planner's anchored subject, and every action on the organization's allow-list.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
}

@test "the transfer owner ID and the subject inputs no longer exist in any root, module or example" {
  run ! grep -rnE 'transfer_owner_id|sub_claim_prefix' "${ROOT}/bootstrap" "${ROOT}/envs" "${ROOT}/modules" --include=*.tf --include=*.hcl --include=*.example --include=*.md
  run ! grep -rnE 'principal://[^"]*/subject/' "${ROOT}/modules/gcp-github-wif" "${ROOT}/modules/gcp-ci-planner" "${ROOT}/modules/gcp-ci-applier" --include=*.tf
  for m in gcp-github-wif gcp-ci-planner gcp-ci-applier; do
    run ! grep -qE 'variable "(github_transfer_owner_id|sub_claim_prefix)"' "${ROOT}/modules/${m}/variables.tf"
  done
}

@test "no subject member and no owner-ID list remain: every condition names the owner ID alone" {
  run ! grep -rnE 'repository_owner_id in|google_service_account_iam_member" "(wif|preview|drift)"' "${ROOT}/modules" --include=main.tf
  grep -c "assertion.repository_owner_id=='" "${ROOT}/modules/gcp-github-wif/main.tf" "${ROOT}/modules/gcp-ci-planner/main.tf" "${ROOT}/modules/gcp-ci-applier/main.tf" | grep -vq ':0$'
}

@test "the workflows pass none of the removed variables and reference none of the five transition secrets" {
  run ! grep -nE 'TF_VAR_(github_transfer_owner_id|sub_claim_prefix|github_repository)' "${ROOT}"/.github/workflows/*.yml
  run ! grep -nE 'TF_GITHUB_TRANSFER_OWNER_ID|TF_GITHUB_REPOSITORY|TF_SUB_CLAIM_PREFIX|TF_CI_GITHUB_REPOSITORY|TF_CI_SUB_CLAIM_PREFIX' "${ROOT}"/.github/workflows/*.yml
}

@test "the repository-name input is gone from the modules, envs/apps and the workflows" {
  run ! grep -rn 'TF_VAR_github_repository' "${ROOT}/.github"
  run ! grep -rnE 'variable "github_repository"|tflint-ignore: terraform_unused_declarations' "${ROOT}/modules" "${ROOT}/envs/apps"
  run ! grep -rn 'github_repository' "${ROOT}/modules" "${ROOT}/envs/apps" --exclude-dir=github-repository --include=*.tf --include=*.hcl --include=*.example
  run ! grep -rn 'github_repository *=' "${ROOT}/bootstrap/ci.tf" "${ROOT}/bootstrap/prod/ci.tf" "${ROOT}/envs/prod/main.tf"
}

@test "every action the workflows use is on the organization's allow-list in github/org.tf" {
  # A workflow of the organization itself needs no line in the list.
  grep -h 'uses:' "${ROOT}"/.github/workflows/*.yml | sed -E 's/^[[:space:]-]*uses:[[:space:]]*//; s/[[:space:]]*#.*//; s/@.*//' | grep -v '^\./' | grep -vxE 'lodestar-platform/pipelines/\.github/workflows/reusable-(baseline|labels)\.yml' | LC_ALL=C sort -u | sed 's/$/@*/' > "${BATS_TEST_TMPDIR}/want"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/want")" -ge 5 ]
  sed -n '/^ *patterns_allowed *=/p' "${ROOT}/github/org.tf" | grep -oE '"[^"]+"' | tr -d '"' > "${BATS_TEST_TMPDIR}/have"
  run grep -vxFf "${BATS_TEST_TMPDIR}/have" "${BATS_TEST_TMPDIR}/want"
  echo "not allowed: ${output}"
  [ "${status}" -eq 1 ]
}

@test "the planner's subject term is anchored: the same pattern in the module, the tests and the runbook" {
  p="^repo:[^:]+:(pull_request|ref:refs/heads/main)\$"
  for f in modules/gcp-ci-planner/main.tf bootstrap/tests/bootstrap.tftest.hcl bootstrap/prod/tests/bootstrap-prod.tftest.hcl docs/operations/setup/ci-identity.md; do
    grep -qF "matches('${p}')" "${ROOT}/${f}" || { echo "missing in ${f}"; return 1; }
  done
  run ! grep -rF "matches(':(pull_request" "${ROOT}/modules" "${ROOT}/bootstrap" "${ROOT}/docs"
}
