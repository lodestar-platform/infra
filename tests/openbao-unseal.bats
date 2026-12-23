#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# What tofu test cannot see in modules/gcp-openbao-unseal: the lifecycle blocks. Offline.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  MAIN="${BATS_TEST_DIRNAME}/../modules/gcp-openbao-unseal/main.tf"
}

# usage: block <resource type>: the text of that resource "this"
block() { awk -v r="resource \"$1\" \"this\" {" '$0 == r { on = 1 } on; on && /^}/ { exit }' "${MAIN}"; }

@test "the key has prevent_destroy and 30 days until a destruction takes effect" {
  for t in google_kms_key_ring google_kms_crypto_key; do
    grep -qE '^[[:space:]]+prevent_destroy[[:space:]]*=[[:space:]]*true$' <<<"$(block "${t}")" || { echo "${t}: no prevent_destroy"; return 1; }
  done
  grep -qE '^[[:space:]]+destroy_scheduled_duration[[:space:]]*=[[:space:]]*"2592000s"' <<<"$(block google_kms_crypto_key)"
}
