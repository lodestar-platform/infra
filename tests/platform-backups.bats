#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# What tofu test cannot see of modules/gcp-platform-backups: the lifecycle blocks, the full list of resources and
# who calls it. Offline.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  MOD="${ROOT}/modules/gcp-platform-backups"
  RUNBOOK="${ROOT}/docs/operations/setup/platform-backups.md"
}

# usage: block <resource type> <name>: the text of that resource
block() { cat "${MOD}"/*.tf | awk -v r="resource \"$1\" \"$2\" {" '$0 == r { on = 1 } on; on && /^}/ { exit }'; }

@test "both buckets have prevent_destroy" {
  for n in velero bundle; do
    grep -qE '^[[:space:]]+prevent_destroy[[:space:]]*=[[:space:]]*true$' <<<"$(block google_storage_bucket "${n}")" || { echo "${n}: no prevent_destroy"; return 1; }
  done
}

@test "the module holds exactly these resources, so no grant can be added unseen" {
  run diff <(sed -nE 's/^resource "([^"]+)" "([^"]+)".*/\1.\2/p' "${MOD}"/*.tf | LC_ALL=C sort) - <<'LIST'
google_project_iam_custom_role.bundle_upload
google_project_iam_custom_role.velero_objects
google_project_iam_custom_role.velero_sign
google_service_account.bundle
google_service_account.velero
google_service_account_iam_member.bundle
google_service_account_iam_member.velero
google_service_account_iam_member.velero_sign
google_storage_bucket.bundle
google_storage_bucket.velero
google_storage_bucket_iam_binding.bundle_readers
google_storage_bucket_iam_binding.velero_readers
google_storage_bucket_iam_member.bundle
google_storage_bucket_iam_member.velero
LIST
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "only bootstrap/ calls the module, which CI never applies" {
  run grep -rlE --include='*.tf' --exclude-dir=.terraform 'modules/gcp-platform-backups' "${ROOT}/bootstrap" "${ROOT}/envs" "${ROOT}/modules" "${ROOT}/github"
  [ "${output}" = "${ROOT}/bootstrap/backups.tf" ]
}

@test "bootstrap/backups.tf holds no resource of its own" {
  run ! grep -nE '^[[:space:]]*resource[[:space:]]' "${ROOT}/bootstrap/backups.tf"
}

@test "the one policy exception stands in the two bucket resources and nowhere else in the module" {
  skip_line='  # checkov:skip=CKV_GCP_62: access logs need a third bucket (more to protect and pay for); Cloud Audit Logs data access can be enabled on the project instead.'
  [ "$(cat "${MOD}"/*.tf | grep -c 'checkov:skip')" -eq 2 ]
  for n in velero bundle; do
    grep -qxF -- "${skip_line}" <<<"$(block google_storage_bucket "${n}")" || { echo "${n}: no exception"; return 1; }
  done
}

@test "the runbook counts 16 resources and checks that no viewer is left on a bucket" {
  grep -qF 'Plan: 16 to add, 0 to change, 0 to destroy.' "${RUNBOOK}"
  grep -qF '16 to destroy' "${RUNBOOK}"
  grep -qF 'get-iam-policy' "${RUNBOOK}"
  grep -qF 'No line names `projectViewer`' "${RUNBOOK}"
}

@test "Velero has no right to disks or snapshots, and no grant on the project" {
  run ! grep -nE '"compute[.]|^resource "google_project_iam_(member|binding|policy)"' "${MOD}"/*.tf
}

@test "the docs name the reach of Velero and of the CI applier" {
  for f in "${RUNBOOK}" "${MOD}/README.md"; do
    grep -qF 'under its own identity' "${f}" || { echo "${f}: who makes the snapshots"; return 1; }
    grep -qiF 'guard the namespace `velero`' "${f}" || { echo "${f}: the namespace"; return 1; }
    grep -qF 'soft-deleted' "${f}" || { echo "${f}: soft delete"; return 1; }
  done
  grep -qF 'CI applier' "${RUNBOOK}"
  grep -qF 'the backup accounts' "${ROOT}/docs/operations/ci-applier-roles.md"
}

@test "the runbook lifts prevent_destroy on a local branch, verifies a bundle and gets deleted objects back" {
  grep -qF 'local branch (never merged)' "${RUNBOOK}"
  run ! grep -qF 'In a pull request' "${RUNBOOK}"
  for s in 'git bundle verify' 'gcloud storage ls --all-versions' 'gcloud storage restore' 'not run' 'for 7 days'; do
    grep -qF -- "${s}" "${RUNBOOK}" || { echo "missing: ${s}"; return 1; }
  done
}
