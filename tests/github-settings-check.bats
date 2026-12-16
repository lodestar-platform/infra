#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/github-settings-check.sh against a stub gh on PATH: canned JSON per endpoint, nothing reaches GitHub.
# The stub answers `gh api <path>` from $D/api/<path with / ? = replaced by _>; a file named <that>.403 answers 403.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  # CI sets GITHUB_ACTIONS=true, which makes the library print ::error:: annotations instead of the terminal form these tests pin;
  # the annotation test sets it itself.
  unset GITHUB_ACTIONS
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  D="${BATS_TEST_TMPDIR}"
  A="${D}/api"
  mkdir -p "${A}" "${D}/bin"
  # a no-wait sleep, so retry's pauses cost nothing
  printf '#!/bin/sh\nexit 0\n' > "${D}/bin/sleep"
  chmod +x "${D}/bin/sleep"
  export CALLS="${D}/calls"
  cat > "${D}/bin/gh" <<'STUB'
#!/usr/bin/env bash
[[ "$1" == api ]] || exit 2
shift
path=""
while (($#)); do
  case "$1" in -H|-f|-F) shift ;; -*) ;; *) path="$1" ;; esac
  shift
done
path="${path%%\?*}"
key="${path//[\/?=]/_}"
echo "$key" >> "$CALLS"
# <key>.timeout: every call times out (124); <key>.timeout1: only the first one does
if [[ -e "$A/$key.timeout" ]]; then exit 124; fi
if [[ -e "$A/$key.timeout1" ]]; then rm "$A/$key.timeout1"; exit 124; fi
if [[ -e "$A/$key.ratelimit" ]]; then echo "gh: HTTP 403: API rate limit exceeded" >&2; exit 1; fi
if [[ -e "$A/$key.403" ]]; then echo "gh: HTTP 403" >&2; exit 1; fi
if [[ -e "$A/$key" ]]; then cat "$A/$key"; exit 0; fi
echo "gh: HTTP 404 $path" >&2
exit 1
STUB
  chmod +x "${D}/bin/gh"
  # curl stub: logs its arguments and environment's auth, answers from $CURL_MODE (ok, http, notoken)
  cat > "${D}/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CURL_LOG"
[[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]] || echo "credential in env" >> "$CURL_LOG"
case "${CURL_MODE:-ok}" in
  ok) echo '{"token":"sekret-anon-token"}' ;;
  http) echo "curl: (22) The requested URL returned error: 404" >&2; exit 22 ;;
  notoken) echo '{"errors":[]}' ;;
esac
STUB
  chmod +x "${D}/bin/curl"
  export CURL_LOG="${D}/curl.log"
  export A
  # One repository in the merge settings; the stub answers graphql the same for every repository.
  printf '%s\n' '{"infra":{"allow_auto_merge":true,"allow_merge_commit":false,"allow_rebase_merge":false,"allow_squash_merge":true,"allow_update_branch":true,"delete_branch_on_merge":true,"merge_commit_title":"MERGE_MESSAGE","merge_commit_message":"PR_TITLE","squash_merge_commit_title":"PR_TITLE","squash_merge_commit_message":"PR_BODY"}}' > "${D}/merge-settings.json"
  export INFRA_MERGE_SETTINGS="${D}/merge-settings.json"
  put graphql '{"data":{"repository":{"autoMergeAllowed":true,"mergeCommitAllowed":false,"rebaseMergeAllowed":false,"squashMergeAllowed":true,"allowUpdateBranch":true,"deleteBranchOnMerge":true,"mergeCommitTitle":"MERGE_MESSAGE","mergeCommitMessage":"PR_TITLE","squashMergeCommitTitle":"PR_TITLE","squashMergeCommitMessage":"PR_BODY"}}}'

  put orgs_o '{"two_factor_requirement_enabled":true,"default_repository_permission":"none","members_can_change_repo_visibility":false,"members_can_delete_repositories":false}'
  put orgs_o_actions_permissions_workflow '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'
  put orgs_o_actions_permissions '{"allowed_actions":"selected","sha_pinning_required":true}'
  put orgs_o_repos '[{"name":"infra","visibility":"public"},{"name":"fullstack_template","visibility":"public"},{"name":"o.github.io","visibility":"public","has_pages":true},{"name":"deploy","visibility":"private"}]'
  put orgs_o_code-security_configurations '[{"id":7,"name":"lodestar baseline","enforcement":"enforced","dependency_graph":"enabled","dependabot_alerts":"enabled","dependabot_security_updates":"enabled","private_vulnerability_reporting":"enabled","secret_scanning":"enabled","secret_scanning_push_protection":"enabled"},{"id":8,"name":"other","enforcement":"unenforced"}]'
  put orgs_o_code-security_configurations_7_repositories '[{"status":"attached","repository":{"name":"infra"}},{"status":"attached","repository":{"name":"fullstack_template"}},{"status":"enforced","repository":{"name":"o.github.io"}}]'
  put orgs_o_code-security_configurations_defaults '[{"default_for_new_repos":"public","configuration":{"name":"lodestar baseline"}}]'
  put repos_o_o.github.io_pages '{"build_type":"workflow"}'
  local r
  for r in infra fullstack_template o.github.io; do
    put "repos_o_${r}_contents_.github_workflows" '[{"name":"ci.yml","type":"file"},{"name":"pr-title.yaml","type":"file"}]'
    put "repos_o_${r}_contents_.github_workflows_ci.yml" $'name: CI\njobs:\n  ok:\n    name: CI OK\n    steps:\n      - name: not a job\n'
    put "repos_o_${r}_contents_.github_workflows_pr-title.yaml" $'jobs:\n  title:\n    name: "PR title (Conventional Commits)"\n'
    put "repos_o_${r}_rulesets" '[]'
    put "repos_o_${r}_environments" '{"environments":[]}'
  done
  local checks='{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"CI OK"},{"context":"PR title (Conventional Commits)"}]}}'
  for r in infra fullstack_template o.github.io; do
    put "repos_o_${r}_rulesets" '[{"id":1,"name":"main"}]'
    put "repos_o_${r}_rulesets_1" "{\"name\":\"main\",\"bypass_actors\":[],\"rules\":[${checks}]}"
  done
  put repos_o_fullstack_template_rulesets '[{"id":1,"name":"main"},{"id":2,"name":"release-tags"}]'
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","bypass_actors":[{"actor_id":424242,"actor_type":"Integration"}],"rules":[]}'
  put repos_o_fullstack_template_actions_variables_RELEASE_APP_ID '{"name":"RELEASE_APP_ID","value":"424242"}'
  put repos_o_infra_environments '{"environments":[{"name":"apply-apps","protection_rules":[{"type":"required_reviewers","reviewers":[{"type":"User"}]}]},{"name":"apply-prod","protection_rules":[{"type":"required_reviewers","reviewers":[{"type":"User"}]}]}]}'
  put repos_o_fullstack_template_environments '{"environments":[{"name":"dev","protection_rules":[]},{"name":"production","protection_rules":[{"type":"wait_timer"},{"type":"required_reviewers","reviewers":[{"type":"User"}]}]}]}'
  put repos_o_fullstack_template_actions_variables '{"variables":[{"name":"DEPLOY_ENABLED"},{"name":"DEPLOY_ENVS"},{"name":"GCP_PROJECT_ID"},{"name":"GKE_CLUSTER"},{"name":"GKE_LOCATION"},{"name":"RELEASE_APP_ID"},{"name":"SERVICE_NAME"}]}'
  local e
  for e in dev qa; do
    put "repos_o_fullstack_template_environments_${e}_variables" '{"variables":[{"name":"EDGE_API_HOST"},{"name":"EDGE_MODE"},{"name":"SECRET_STORE_NAME"},{"name":"TRUST_CF_CONNECTING_IP"}]}'
  done
}

put() { printf '%s\n' "$2" > "${A}/$1"; }

run_check() { PATH="${D}/bin:${PATH}" run "${ROOT}/scripts/github-settings-check.sh" o; }

@test "all good: exit 0, only OK, SKIP and INFO lines, no run of six digits" {
  run_check
  [ "${status}" -eq 0 ]
  local out="${output}"
  run ! grep -qv -e '^OK ' -e '^SKIP ' -e '^INFO ' <<<"${out}"
  grep -q '^OK ' <<<"${out}"
  run ! grep -qE '[0-9]{6,}' <<<"${out}"
}

@test "2FA off fails and names the setting" {
  put orgs_o '{"two_factor_requirement_enabled":false,"default_repository_permission":"none","members_can_change_repo_visibility":false,"members_can_delete_repositories":false}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*two_factor_requirement_enabled' <<<"${output}"
}

@test "a required context no workflow reports fails with repository and context" {
  put repos_o_infra_rulesets_1 '{"name":"main","bypass_actors":[],"rules":[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"Ghost job"}]}}]}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*infra.*Ghost job' <<<"${output}"
}

@test "release-tags bypass that is not the release App fails, without printing IDs" {
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","bypass_actors":[{"actor_id":555555,"actor_type":"Integration"}],"rules":[]}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*release-tags' <<<"${output}"
  run ! grep -qE '[0-9]{6,}' <<<"${output}"
}

@test "production without a required reviewer fails" {
  put repos_o_fullstack_template_environments '{"environments":[{"name":"production","protection_rules":[{"type":"wait_timer"}]}]}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*production' <<<"${output}"
}

@test "a missing variable name fails and names it" {
  put repos_o_fullstack_template_environments_qa_variables '{"variables":[{"name":"EDGE_MODE"}]}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*qa.*EDGE_API_HOST' <<<"${output}"
}

@test "Pages in legacy mode fails" {
  put repos_o_o.github.io_pages '{"build_type":"legacy"}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*o.github.io' <<<"${output}"
}

@test "baseline not attached to a public repository fails" {
  put orgs_o_code-security_configurations_7_repositories '[{"status":"attached","repository":{"name":"infra"}},{"status":"attached","repository":{"name":"o.github.io"}}]'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL .*fullstack_template' <<<"${output}"
}

@test "baseline with all six fields enabled is OK" {
  run_check
  grep -q '^OK code-security' <<<"${output}"
}

@test "baseline field disabled fails and is named" {
  put orgs_o_code-security_configurations '[{"id":7,"name":"lodestar baseline","enforcement":"enforced","dependency_graph":"enabled","dependabot_alerts":"enabled","private_vulnerability_reporting":"enabled","secret_scanning":"enabled","secret_scanning_push_protection":"enabled","dependabot_security_updates":"disabled"}]'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL code-security: dependabot_security_updates is disabled in the lodestar baseline' <<<"${output}"
}

@test "baseline field missing fails and is named" {
  put orgs_o_code-security_configurations '[{"id":7,"name":"lodestar baseline","enforcement":"enforced","dependency_graph":"enabled","dependabot_alerts":"enabled","private_vulnerability_reporting":"enabled","secret_scanning":"enabled","secret_scanning_push_protection":"enabled"}]'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL code-security: dependabot_security_updates is missing in the lodestar baseline' <<<"${output}"
}

@test "org Actions policy answering 403 is a SKIP, not a failure" {
  : > "${A}/orgs_o_actions_permissions.403"
  run_check
  [ "${status}" -eq 0 ]
  grep -q '^SKIP .*needs admin:org' <<<"${output}"
}

@test "a 403 elsewhere is a failure" {
  : > "${A}/orgs_o.403"
  run_check
  [ "${status}" -eq 1 ]
}

@test "org workflow token permissions answering 403 is a SKIP" {
  : > "${A}/orgs_o_actions_permissions_workflow.403"
  run_check
  [ "${status}" -eq 0 ]
  grep -q '^SKIP org-workflow-token' <<<"${output}"
}

@test "merge settings that match the file are OK" {
  run_check
  grep -q '^OK merge-settings' <<<"${output}"
}

@test "a merge setting that differs fails and names the repository and attribute" {
  put graphql '{"data":{"repository":{"autoMergeAllowed":true,"mergeCommitAllowed":true,"rebaseMergeAllowed":false,"squashMergeAllowed":true,"allowUpdateBranch":true,"deleteBranchOnMerge":true,"mergeCommitTitle":"MERGE_MESSAGE","mergeCommitMessage":"PR_TITLE","squashMergeCommitTitle":"PR_TITLE","squashMergeCommitMessage":"PR_BODY"}}}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL merge-settings: .*infra.*allow_merge_commit' <<<"${output}"
}

@test "merge-settings-rest is informational: visible when the REST view has the field, hidden when null, and the exit code is unchanged" {
  put repos_o_infra '{"allow_squash_merge":false}'
  PATH="${D}/bin:${PATH}" run bash -c "'${ROOT}/scripts/github-settings-check.sh' o"
  s1="${status}"; grep -qx 'INFO merge-settings-rest: visible' <<<"${output}"
  put repos_o_infra '{"allow_squash_merge":null}'
  PATH="${D}/bin:${PATH}" run bash -c "'${ROOT}/scripts/github-settings-check.sh' o"
  grep -qx 'INFO merge-settings-rest: hidden' <<<"${output}"
  [ "${status}" -eq "${s1}" ]
}

@test "public-images: OK with a token, FAIL on an HTTP error or a response without a token, no credential and no token printed" {
  GH_TOKEN=ghp_x CURL_MODE=ok run_check
  [ "${status}" -eq 0 ]
  grep -qx 'OK public-images' <<<"${output}"
  run ! grep -q 'sekret-anon-token' <<<"${output}"
  run ! grep -qiE 'authorization|credential in env' "${CURL_LOG}"
  grep -q 'scope=repository:lodestar-platform/fullstack_template/backend:pull' "${CURL_LOG}"
  for m in http notoken; do
    CURL_MODE=${m} run_check
    [ "${status}" -eq 1 ]
    grep -q '^FAIL public-images: lodestar-platform/fullstack_template/backend is not pullable anonymously (make the package public)' <<<"${output}"
    run ! grep -q 'sekret-anon-token' <<<"${output}"
  done
}

@test "public-images checks all four public template images by default" {
  CURL_MODE=ok run_check
  for i in backend frontend waf charts/your-service-name; do
    grep -q "scope=repository:lodestar-platform/fullstack_template/${i}:pull" "${CURL_LOG}"
  done
  [ "$(grep -c 'scope=repository' "${CURL_LOG}")" -eq 4 ]
}

@test "INFRA_PUBLIC_IMAGES replaces the default: only that image is checked" {
  INFRA_PUBLIC_IMAGES=acme/one/img CURL_MODE=ok run_check
  grep -q 'scope=repository:acme/one/img:pull' "${CURL_LOG}"
  [ "$(grep -c 'scope=repository' "${CURL_LOG}")" -eq 1 ]
}

@test "release-tags-bypass: SKIP when the field is absent or null, and when it is empty under an App; the owner is verified" {
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","rules":[]}'
  run_check
  [ "${status}" -eq 0 ]
  grep -q '^SKIP release-tags-bypass: bypass actors are returned only to callers with write access' <<<"${output}"
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","bypass_actors":null,"rules":[]}'
  run_check
  grep -q '^SKIP release-tags-bypass' <<<"${output}"
  # empty and no `gh api user` answer (an App installation): SKIP
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","bypass_actors":[],"rules":[]}'
  run_check
  [ "${status}" -eq 0 ]
  grep -q '^SKIP release-tags-bypass' <<<"${output}"
  # empty for a user (the owner): verified, and it fails
  put user '{"login":"owner"}'
  run_check
  [ "${status}" -eq 1 ]
  grep -q '^FAIL release-tags-bypass' <<<"${output}"
  # the owner with the right bypass: OK
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","bypass_actors":[{"actor_id":424242,"actor_type":"Integration"}],"rules":[]}'
  run_check
  grep -qx 'OK release-tags-bypass' <<<"${output}"
}

# Data-stream characterization: stdout is the product (drift.yml and plan.yml cat it into the step summary), so the
# exact lines, their order and the exit code are pinned, and stderr is kept apart.
run_split() { GH_TOKEN=SENTINEL-gh-token PATH="${D}/bin:${PATH}" run --separate-stderr "${ROOT}/scripts/github-settings-check.sh" o; }

@test "stdout, healthy: exactly these lines in this order, exit 0, nothing on stderr" {
  run_split
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf '%s\n' \
    'OK org-settings' 'OK org-workflow-token' 'OK org-actions-policy' 'OK code-security' 'OK pages' 'OK ruleset-contexts' \
    'OK release-tags-bypass' 'OK environment-reviewers' 'OK variables' 'OK public-images' 'OK merge-settings' \
    'INFO merge-settings-rest: hidden')" ]
  [ -z "${stderr}" ]
  run ! grep -q SENTINEL <<<"${output}${stderr}"
}

@test "stdout, failing: the FAIL line replaces the OK line in place, the rest is unchanged, exit 1" {
  put orgs_o '{"two_factor_requirement_enabled":false,"default_repository_permission":"none","members_can_change_repo_visibility":false,"members_can_delete_repositories":false}'
  run_split
  [ "${status}" -eq 1 ]
  [ "${output}" = "$(printf '%s\n' \
    'FAIL org-settings: two_factor_requirement_enabled is off' \
    'OK org-workflow-token' 'OK org-actions-policy' 'OK code-security' 'OK pages' 'OK ruleset-contexts' \
    'OK release-tags-bypass' 'OK environment-reviewers' 'OK variables' 'OK public-images' 'OK merge-settings' \
    'INFO merge-settings-rest: hidden')" ]
  run ! grep -q SENTINEL <<<"${output}${stderr}"
}

@test "stdout, every line starts with OK, FAIL, SKIP or INFO, and a FAIL anywhere gives exit 1" {
  put repos_o_o.github.io_pages '{"build_type":"legacy"}'
  run_split
  [ "${status}" -eq 1 ]
  out="${output}"
  grep -q '^FAIL ' <<<"${out}"
  run ! grep -vE '^(OK|FAIL|SKIP|INFO) ' <<<"${out}"
}

# I2a: a failed or empty repository list is a FAIL on the data stream, never an OK with nothing checked.
repo_list_checks=(code-security pages ruleset-contexts environment-reviewers)

@test "repository list rate-limited: each check that reads it fails closed, exit 1" {
  : > "${A}/orgs_o_repos.ratelimit"
  run_check
  [ "${status}" -eq 1 ]
  local c out="${output}"
  for c in "${repo_list_checks[@]}"; do
    grep -qxF "FAIL ${c}: cannot read the repository list" <<<"${out}"
    run ! grep -qxF "OK ${c}" <<<"${out}"
  done
}

@test "repository list empty: each check that reads it fails closed, exit 1" {
  put orgs_o_repos '[]'
  run_check
  [ "${status}" -eq 1 ]
  local c
  for c in "${repo_list_checks[@]}"; do
    grep -qxF "FAIL ${c}: cannot read the repository list" <<<"${output}"
  done
}

@test "repository list readable: the healthy stream has no list FAIL" {
  run_check
  [ "${status}" -eq 0 ]
  run ! grep -q 'cannot read the repository list' <<<"${output}"
}

# --- the shared library: usage, tools, timeouts, annotations --------------------------------------------------------------
@test "-h prints the usage and exits 0; an unknown option exits 2" {
  run "${ROOT}/scripts/github-settings-check.sh" -h
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Usage: scripts/github-settings-check.sh [-v|--verbose] [org]"* ]]
  PATH="${D}/bin:${PATH}" run --separate-stderr "${ROOT}/scripts/github-settings-check.sh" --bogus
  [ "${status}" -eq 2 ]
  [[ "${stderr}" == *"--bogus"* && "${stderr}" == *"Usage:"* ]]
  [ ! -e "${CALLS}" ]
}

nocurl() {
  mkdir -p "${D}/nocurl"
  local c
  for c in dirname basename jq; do ln -sf "$(command -v "${c}")" "${D}/nocurl/${c}"; done
  ln -sf "${D}/bin/gh" "${D}/nocurl/gh"
}

@test "a missing curl is exit 127 with the library's message" {
  nocurl
  run --separate-stderr /usr/bin/env PATH="${D}/nocurl" /usr/bin/bash "${ROOT}/scripts/github-settings-check.sh" o
  [ "${status}" -eq 127 ]
  [[ "${stderr}" == *"curl not found; run make tools"* ]]
  [ -z "${output}" ]
}

@test "under GITHUB_ACTIONS a failure prints the annotation and stdout stays empty" {
  nocurl
  run --separate-stderr /usr/bin/env GITHUB_ACTIONS=true PATH="${D}/nocurl" /usr/bin/bash "${ROOT}/scripts/github-settings-check.sh" o
  [ "${status}" -eq 127 ]
  [[ "${stderr}" == *"::error::github-settings-check.sh: curl not found"* ]]
  [ -z "${output}" ]
}

@test "a read that times out once is tried again and answers: the stream is unchanged, a warning is on stderr" {
  : > "${A}/orgs_o_actions_permissions.timeout1"
  run_split
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf '%s\n' \
    'OK org-settings' 'OK org-workflow-token' 'OK org-actions-policy' 'OK code-security' 'OK pages' 'OK ruleset-contexts' \
    'OK release-tags-bypass' 'OK environment-reviewers' 'OK variables' 'OK public-images' 'OK merge-settings' \
    'INFO merge-settings-rest: hidden')" ]
  [[ "${stderr}" == *"gh failed (exit 124), attempt 2 of 3"* ]]
  [ "$(grep -c '^orgs_o_actions_permissions$' "${CALLS}")" -eq 2 ]
}

@test "a read that times out every time is FAIL <check>: timed out, the other checks run, exit 1" {
  : > "${A}/orgs_o_actions_permissions.timeout"
  run_split
  [ "${status}" -eq 1 ]
  [ "${output}" = "$(printf '%s\n' \
    'OK org-settings' 'OK org-workflow-token' 'FAIL org-actions-policy: timed out' 'OK code-security' 'OK pages' 'OK ruleset-contexts' \
    'OK release-tags-bypass' 'OK environment-reviewers' 'OK variables' 'OK public-images' 'OK merge-settings' \
    'INFO merge-settings-rest: hidden')" ]
  [ "$(grep -c '^orgs_o_actions_permissions$' "${CALLS}")" -eq 3 ]
}

@test "a timeout is never a SKIP: the workflow token, and the release-tags owner check" {
  : > "${A}/orgs_o_actions_permissions_workflow.timeout"
  run_check
  [ "${status}" -eq 1 ]
  grep -qxF 'FAIL org-workflow-token: timed out' <<<"${output}"
  run ! grep -q '^SKIP' <<<"${output}"
  rm "${A}/orgs_o_actions_permissions_workflow.timeout"
  put repos_o_fullstack_template_rulesets_2 '{"name":"release-tags","bypass_actors":[],"rules":[]}'
  : > "${A}/user.timeout"
  run_check
  [ "${status}" -eq 1 ]
  grep -qxF 'FAIL release-tags-bypass: timed out' <<<"${output}"
  run ! grep -q '^SKIP' <<<"${output}"
}

@test "a timeout inside a check that would otherwise be OK still fails it (a workflow file read)" {
  : > "${A}/repos_o_infra_contents_.github_workflows_ci.yml.timeout"
  run_check
  [ "${status}" -eq 1 ]
  grep -qxF 'FAIL ruleset-contexts: timed out' <<<"${output}"
}

@test "a 403 on the Actions policy is still a SKIP and is not retried" {
  : > "${A}/orgs_o_actions_permissions.403"
  run_split
  [ "${status}" -eq 0 ]
  grep -qxF 'SKIP org-actions-policy: needs admin:org' <<<"${output}"
  [[ "${stderr}" != *"attempt 2"* ]]
  [ "$(grep -c '^orgs_o_actions_permissions$' "${CALLS}")" -eq 1 ]
}

@test "static: sources the library, names no org, unsets GH_REPO, every gh api read goes through retry --only-timeouts" {
  f="${ROOT}/scripts/github-settings-check.sh"
  grep -q 'source .*lib/common.sh' "${f}"
  grep -q '^lib_init$' "${f}"
  if grep -v '^ *#' "${f}" | grep -q 'lodestar-platform'; then false; fi
  n="$(grep -v '^ *#' "${f}" | grep -c 'gh api')"
  [ "${n}" -ge 2 ]
  [ "$(grep -v '^ *#' "${f}" | grep -c 'retry --only-timeouts --timeout 60 --attempts 3 .* gh api')" -eq "${n}" ]
  grep -q '^unset GH_REPO$' "${f}"
  if grep -v '^ *#' "${f}" | grep -q 'gh() '; then false; fi
}

@test "merge-settings-rest: a read that times out is 'unknown (timed out)', not hidden, and the exit code is unchanged" {
  : > "${A}/repos_o_infra.timeout"
  run_split
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = 'INFO merge-settings-rest: unknown (timed out)' ]
  run ! grep -q 'hidden' <<<"${output}"
  [ "$(grep -c '^repos_o_infra$' "${CALLS}")" -eq 3 ]
}

@test "--verbose prints a ▷ line for each gh read and curl, none without it; stdout is byte-identical" {
  PATH="${D}/bin:${PATH}" run --separate-stderr "${ROOT}/scripts/github-settings-check.sh" o
  plain="${output}"
  [[ "${stderr}" != *"▷"* ]]
  PATH="${D}/bin:${PATH}" run --separate-stderr "${ROOT}/scripts/github-settings-check.sh" --verbose o
  [ "${output}" = "${plain}" ]
  [[ "${stderr}" == *"▷ gh api orgs/o"* ]]
  [[ "${stderr}" == *"▷ gh api -H Accept:\\ application/vnd.github.raw repos/o/infra/contents/.github/workflows/ci.yml"* ]]
  [[ "${stderr}" == *"▷ env -u GH_TOKEN -u GITHUB_TOKEN curl -fsS --max-time 20"* ]]
  PATH="${D}/bin:${PATH}" INFRA_VERBOSE=1 run --separate-stderr "${ROOT}/scripts/github-settings-check.sh" -v o
  [ "${output}" = "${plain}" ]
}

@test "a token in the environment or an argument never shows in a ▷ line" {
  PATH="${D}/bin:${PATH}" GH_TOKEN=ghp_FAKEenvtoken REDACT_ARG=o.github.io run --separate-stderr "${ROOT}/scripts/github-settings-check.sh" --verbose o
  [[ "${stderr}" != *"ghp_FAKEenvtoken"* ]]
  [[ "${stderr}" != *"o.github.io"* ]]
  [[ "${stderr}" == *"▷ gh api 'repos/o/***/pages'"* ]]
}

@test "-h lists --verbose" {
  run "${ROOT}/scripts/github-settings-check.sh" -h
  [[ "${output}" == *"--verbose"* ]]
}
