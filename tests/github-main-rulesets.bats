#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# Static checks of the github/ root's repository map (its imports keep a mock-provider test from planning it). Offline.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
}

# block NAME: the repository's entry in github/repositories.tf (NAME as written there, quotes included).
block() { awk -v n="    $1 = {" '$0 == n { p = 1 } p { print } p && /^    }$/ { exit }' "${ROOT}/github/repositories.tf" | grep -v "^ *#"; }

@test ".github gets a main ruleset on the default branch: squash only, its checks on an up-to-date branch" {
  b="$(block '".github"')"
  grep -q 'main = {' <<<"${b}"
  grep -q 'target  = "branch"' <<<"${b}"
  grep -q 'include = \["~DEFAULT_BRANCH"\]' <<<"${b}"
  grep -q 'pull_request_merge_methods = \["squash"\]' <<<"${b}"
  grep -qE 'required_checks +=[ ]local\.checks' <<<"${b}"
  grep -qE 'strict_checks +=[ ]true' <<<"${b}"
}

# ruleset NAME: the ruleset's lines in the repository block on stdin.
ruleset() { awk -v n="        $1 = {" '$0 == n { p = 1 } p { print } p && /^        }$/ { exit }'; }

@test "fullstack_template requires CI OK alone: the shared CI checks the title inside it" {
  b="$(block fullstack_template | ruleset main)"
  grep -q 'required_checks = \["CI OK"\]' <<<"${b}"
  run ! grep -q 'local\.checks' <<<"${b}"
}

@test "pipelines requires its checks on an up-to-date branch" {
  b="$(block pipelines | ruleset main)"
  grep -q 'include = \["~DEFAULT_BRANCH"\]' <<<"${b}"
  grep -q 'pull_request_merge_methods = \["squash"\]' <<<"${b}"
  grep -qE 'required_checks +=[ ]local\.checks' <<<"${b}"
  grep -qE 'strict_checks +=[ ]true' <<<"${b}"
}

@test "pipelines: only the release App makes a version tag" {
  b="$(block pipelines | ruleset release-tags)"
  grep -q 'include     = \["refs/tags/v\*"\]' <<<"${b}"
  grep -q 'bypass_apps = \[var.release_app_id\]' <<<"${b}"
  grep -q 'creation = true' <<<"${b}"
}

@test "pipelines: nobody moves or deletes a version tag, the release App included" {
  b="$(block pipelines | ruleset release-tags-final)"
  grep -q 'include = \["refs/tags/v\*"\]' <<<"${b}"
  grep -q 'update = true, deletion = true, non_fast_forward = true' <<<"${b}"
  run ! grep -q 'bypass' <<<"${b}"
}

# same: the block on stdin without its first line, runs of spaces collapsed, the given tag include replaced.
same() { sed 1d | tr -s ' ' | sed "s#include = $1#include = TAGS#"; }

@test "charts has the settings of pipelines; only its release tag patterns differ" {
  diff <(block pipelines | same '\["refs/tags/v\*"\]') <(block charts | same '\["refs/tags/app-lib-v\*", "refs/tags/tenant-v\*", "refs/tags/secret-store-v\*", "refs/tags/deletion-guard-v\*"\]')
  [ "$(block charts | grep -c 'refs/tags/app-lib-v\*", "refs/tags/tenant-v\*", "refs/tags/secret-store-v\*", "refs/tags/deletion-guard-v\*"')" -eq 2 ]
  jq -e '.charts == .pipelines' "${ROOT}/github/merge-settings.json"
}

@test "the labels to create by hand in the runbook are the labels of the code" {
  local code doc
  code="$(sed -nE 's/^    "([^"]+)" += \{ color = "([0-9a-f]{6})", description = "([^"]+)" \}$/\1|\2|\3/p' "${ROOT}/github/repositories.tf")"
  doc="$(sed -n "/^done <<'LABELS'$/,/^LABELS$/p" "${ROOT}/docs/operations/setup/github-settings-and-export.md" | sed '1d;$d')"
  [ "$(grep -c . <<<"${code}")" -eq 11 ]
  [ "${code}" = "${doc}" ]
}

@test "deploy: main takes pull requests with green checks only, and nobody goes past it" {
  b="$(block deploy | ruleset main)"
  grep -q 'include = \["~DEFAULT_BRANCH"\]' <<<"${b}"
  grep -q 'pull_request_merge_methods = \["squash"\]' <<<"${b}"
  grep -qE 'required_checks +=[ ]local\.checks' <<<"${b}"
  grep -qE 'strict_checks +=[ ]true' <<<"${b}"
  run ! grep -q 'bypass' <<<"${b}"
}

@test "deploy: nobody rewinds or deletes the branch platform, the owner included" {
  b="$(block deploy | ruleset platform-final)"
  grep -q 'include = \["refs/heads/platform"\]' <<<"${b}"
  grep -q 'deletion = true, non_fast_forward = true' <<<"${b}"
  run ! grep -q 'bypass' <<<"${b}"
}

@test "deploy: only the organization's owners make and update platform, no App" {
  b="$(block deploy | ruleset platform-owner)"
  grep -q 'include           = \["refs/heads/platform"\]' <<<"${b}"
  grep -q 'creation = true, update = true, deletion = false, non_fast_forward = false' <<<"${b}"
  grep -q 'bypass_org_owners = true' <<<"${b}"
  run ! grep -q 'bypass_apps' <<<"${b}"
  # one repository only
  [ "$(grep -c 'bypass_org_owners' "${ROOT}/github/repositories.tf")" -eq 1 ]
}

@test "deploy: nobody makes a tag, the owner included: Argo CD could take it for the branch platform" {
  b="$(block deploy | ruleset no-tags)"
  grep -qE 'target += "tag"' <<<"${b}"
  grep -q '\["~ALL"\]' <<<"${b}"
  grep -q 'creation = true, update = true' <<<"${b}"
  run ! grep -q 'bypass' <<<"${b}"
}
