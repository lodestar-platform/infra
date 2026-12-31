#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# What tofu test cannot see of modules/gcp-platform-backups: the lifecycle blocks, the full list of resources and
# who calls it. Offline.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  MAIN="${ROOT}/modules/gcp-platform-backups/main.tf"
}

# usage: block <resource type> <name>: the text of that resource
block() { awk -v r="resource \"$1\" \"$2\" {" '$0 == r { on = 1 } on; on && /^}/ { exit }' "${MAIN}"; }

@test "both buckets have prevent_destroy" {
  for n in velero bundle; do
    grep -qE '^[[:space:]]+prevent_destroy[[:space:]]*=[[:space:]]*true$' <<<"$(block google_storage_bucket "${n}")" || { echo "${n}: no prevent_destroy"; return 1; }
  done
}

@test "the module holds exactly these resources, so no grant can be added unseen" {
  run diff <(sed -nE 's/^resource "([^"]+)" "([^"]+)".*/\1.\2/p' "${MAIN}" | LC_ALL=C sort) - <<'LIST'
google_project_iam_custom_role.bundle_upload
google_project_iam_custom_role.velero_objects
google_project_iam_custom_role.velero_sign
google_project_iam_custom_role.velero_snapshots
google_project_iam_member.velero
google_service_account.bundle
google_service_account.velero
google_service_account_iam_member.bundle
google_service_account_iam_member.velero
google_service_account_iam_member.velero_sign
google_storage_bucket.bundle
google_storage_bucket.velero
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
