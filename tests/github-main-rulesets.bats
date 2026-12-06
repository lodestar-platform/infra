#!/usr/bin/env bats
# Static checks of the github/ root's repository map (the root's imports keep a mock-provider test from planning it). Offline.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

# block NAME: the repository's entry in github/repositories.tf (NAME as written there, quotes included).
block() { awk -v n="    $1 = {" '$0 == n { p = 1 } p { print } p && /^    }$/ { exit }' "$ROOT/github/repositories.tf" | grep -v "^ *#"; }

@test "pipelines and .github get a main ruleset on the default branch: squash only, no required checks" {
  for r in pipelines '".github"'; do
    b="$(block "$r")"
    grep -q 'main = {' <<<"$b"
    grep -q 'target  = "branch"' <<<"$b"
    grep -q 'include = \["~DEFAULT_BRANCH"\]' <<<"$b"
    grep -q 'pull_request_merge_methods = \["squash"\]' <<<"$b"
    run ! grep -qE 'required_checks[[:space:]]+=[[:space:]]+local|strict_checks[[:space:]]+=' <<<"$b"
  done
}

@test "pipelines and .github allow squash merges only" {
  for r in pipelines .github; do
    run jq -e --arg r "$r" '.[$r] | .allow_squash_merge and (.allow_merge_commit | not) and (.allow_rebase_merge | not)' "$ROOT/github/merge-settings.json"
    [ "$status" -eq 0 ]
  done
}

@test "pipelines and .github merge settings equal infra's" {
  run jq -e '.pipelines == .infra and .[".github"] == .infra' "$ROOT/github/merge-settings.json"
  [ "$status" -eq 0 ]
}
