#!/usr/bin/env bash
# Check the GitHub settings that OpenTofu (github/) does not manage; names and verdicts only, read-only.
#
# Usage: scripts/github-settings-check.sh [-v|--verbose] [org]     (default org: org_default in scripts/lib/common.sh)
#        scripts/github-settings-check.sh -h | --help              (this text on stdout, exit 0)
#   -v, --verbose  print each read command as a masked ▷ line on stderr (INFRA_VERBOSE=1, V=1 make)
# Env: GH_TOKEN (CI: the App token, read by gh), INFRA_MERGE_SETTINGS (the merge-settings JSON to compare with; default
# github/merge-settings.json), INFRA_PUBLIC_IMAGES (the images that must pull anonymously, space-separated; default the
# template's four), GH_REPO (unset for every gh call, so it cannot redirect the reads), INFRA_VERBOSE, INFRA_ASCII,
# INFRA_SCRIPT, NO_COLOR, TERM, GITHUB_ACTIONS (the library's).
# Exit codes: 0 every check OK, SKIP or INFO; 1 any check FAILed; 2 misuse; 127 gh, curl or jq missing;
# 129, 130, 143 stopped by HUP, INT or TERM.
#
# Read-only: it only GETs from the GitHub API with your own `gh auth login` (CI: the GitHub App's token). Names and
# verdicts only: no ID, login, e-mail, value or domain is ever printed. Needs: gh, jq, curl.
# stdout: data (one line per check: `OK <check>`, `FAIL <check>: <reason>` or `SKIP <check>: <reason>`, and one `INFO`
# line); messages, warnings and errors go to stderr. The org Actions policy and workflow token permissions need
# admin:org: a 403 there is a SKIP, any other 403 a FAIL. Each gh call is a read under a 60 s timeout; a call that times
# out is tried again (3 tries, a warning on stderr); an HTTP error never is. A read that still times out is never a
# verdict of OK or SKIP: its check prints `FAIL <check>: timed out`, and the run goes on.
#
# standard S03: a checker: it collects its verdicts and does not stop at the first failed check; -Eeuo pipefail is still
#   set.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${here}/lib/common.sh"
lib_init

usage() { usage_from_header "${BASH_SOURCE[0]}"; }
args=()
for a in "$@"; do
  case "${a}" in
    -v | --verbose) verbose_on ;;
    *) args+=("${a}") ;;
  esac
done
set -- ${args[@]+"${args[@]}"}
case "${1:-}" in
  -h | --help) usage && exit 0 ;;
  -*) usage_error "unexpected option: $1" ;;
esac

org="${1:-$(org_default)}"

# --- What must exist (names only; values are never read) -------------------------------------------------------
TEMPLATE=fullstack_template
BASELINE="lodestar baseline"
REPO_VARS=(DEPLOY_ENABLED DEPLOY_ENVS GCP_PROJECT_ID GKE_CLUSTER GKE_LOCATION RELEASE_APP_ID SERVICE_NAME)
ENV_VARS=(EDGE_API_HOST EDGE_MODE SECRET_STORE_NAME TRUST_CF_CONNECTING_IP)
ENV_VAR_ENVIRONMENTS=(dev qa)
INFRA_PUBLIC_IMAGES="${INFRA_PUBLIC_IMAGES:-$(org_default)/${TEMPLATE}/backend $(org_default)/${TEMPLATE}/frontend $(org_default)/${TEMPLATE}/waf $(org_default)/${TEMPLATE}/charts/your-service-name}"
REVIEWED_ENVIRONMENTS=(production apply-apps apply-prod)
# ---------------------------------------------------------------------------------------------------------------

need_cmd gh curl jq
# A caller's GH_REPO must not redirect these reads to another repository.
unset GH_REPO

ERRF="$(mktemp)"
# TOF is not empty once a read timed out (a file, because most reads run in a command substitution): the check that read it fails, never OK or SKIP.
TOF="$(mktemp)"
cleanup_add "${ERRF}" "${TOF}"
failed=0
resp=""

# get ARGS...: gh api, answer in $resp; the error text in $ERRF.
# A read that times out is tried again, an HTTP error never is; $ERRF holds the last try's stderr. A timeout that persists marks $TOF.
get() {
  local rc=0
  resp="$(retry --only-timeouts --timeout 60 --attempts 3 --stderr-to "${ERRF}" -- gh api "$@")" || rc=$?
  timeout_mark "${rc}"
  return "${rc}"
}
# get_quiet ARGS...: like get for a read whose stderr is dropped, answer on stdout (it can sit in a pipe).
get_quiet() {
  local rc=0
  retry --only-timeouts --timeout 60 --attempts 3 --discard-stderr -- gh api "$@" || rc=$?
  timeout_mark "${rc}"
  return "${rc}"
}
# timeout_mark STATUS: a read that ended 124 or 137 (retry's last try timed out) marks the check being run.
timeout_mark() { [[ "$1" != 124 && "$1" != 137 ]] || echo timed out >"${TOF}"; }
# report CHECK PROBLEM...: OK without problems, else one FAIL line. A read of this check that timed out makes it `FAIL <check>: timed out`.
report() {
  local c="$1"
  shift
  if [[ -s "${TOF}" ]]; then
    : >"${TOF}"
    set -- "timed out"
  fi
  if (($# == 0)); then
    echo "OK ${c}"
  else
    failed=1
    local IFS=';'
    echo "FAIL ${c}: ${*}" | sed 's/;/; /g'
  fi
}
# public_repos: the public repository names, one per line. Fails when the list cannot be read or is empty (nothing would be checked).
public_repos() {
  local out
  get "orgs/${org}/repos?per_page=100" --paginate || return 1
  out="$(jq -r '.[] | select(.visibility == "public") | .name' <<<"${resp}")" || return 1
  [[ -n "${out}" ]] || return 1
  printf '%s\n' "${out}"
}
# pages_repos: the public repositories with Pages. Fails when the organization's list cannot be read or is empty; no Pages repository is fine.
pages_repos() {
  get "orgs/${org}/repos?per_page=100" --paginate || return 1
  jq -e -s 'add | length > 0' <<<"${resp}" >/dev/null || return 1
  jq -r '.[] | select(.visibility == "public" and .has_pages == true) | .name' <<<"${resp}"
}

check_org() {
  local p=()
  if ! get "orgs/${org}"; then
    report org-settings "cannot read the organization"
    return
  fi
  jq -e '.two_factor_requirement_enabled == true' <<<"${resp}" >/dev/null || p+=("two_factor_requirement_enabled is off")
  jq -e '.default_repository_permission == "none"' <<<"${resp}" >/dev/null || p+=("default_repository_permission is not none")
  jq -e '.members_can_change_repo_visibility == false' <<<"${resp}" >/dev/null || p+=("members_can_change_repo_visibility is on")
  jq -e '.members_can_delete_repositories == false' <<<"${resp}" >/dev/null || p+=("members_can_delete_repositories is on")
  report org-settings "${p[@]}"
  p=()
  if ! get "orgs/${org}/actions/permissions/workflow"; then
    if [[ ! -s "${TOF}" ]] && grep -q 'HTTP 403' "${ERRF}"; then
      echo "SKIP org-workflow-token: needs admin:org"
    else
      report org-workflow-token "cannot read the workflow permissions"
    fi
    return
  fi
  jq -e '.default_workflow_permissions == "read"' <<<"${resp}" >/dev/null || p+=("default_workflow_permissions is not read")
  jq -e '.can_approve_pull_request_reviews == false' <<<"${resp}" >/dev/null || p+=("can_approve_pull_request_reviews is on")
  report org-workflow-token "${p[@]}"
}

check_actions_policy() {
  local p=()
  if ! get "orgs/${org}/actions/permissions"; then
    if [[ ! -s "${TOF}" ]] && grep -q 'HTTP 403' "${ERRF}"; then
      echo "SKIP org-actions-policy: needs admin:org"
    else
      report org-actions-policy "cannot read the Actions permissions"
    fi
    return
  fi
  jq -e '.allowed_actions == "selected"' <<<"${resp}" >/dev/null || p+=("allowed_actions is not selected")
  jq -e '.sha_pinning_required == true' <<<"${resp}" >/dev/null || p+=("sha_pinning_required is off")
  report org-actions-policy "${p[@]}"
}

check_code_security() {
  local p=() id r repos
  repos="$(public_repos)" || {
    report code-security "cannot read the repository list"
    return
  }
  if ! get "orgs/${org}/code-security/configurations?per_page=100" --paginate; then
    report code-security "cannot read the configurations"
    return
  fi
  id="$(jq -r --arg n "${BASELINE}" '[.[] | select(.name == $n)] | first | .id // empty' <<<"${resp}")"
  if [[ -z "${id}" ]]; then
    report code-security "configuration '${BASELINE}' does not exist"
    return
  fi
  jq -e --arg n "${BASELINE}" '[.[] | select(.name == $n)] | first | .enforcement == "enforced"' <<<"${resp}" >/dev/null || p+=("'${BASELINE}' is not enforced")
  # The baseline's contents: what GitHub applies to every attached repository.
  for f in dependency_graph dependabot_alerts dependabot_security_updates private_vulnerability_reporting secret_scanning secret_scanning_push_protection; do
    jq -e --arg n "${BASELINE}" --arg f "${f}" '[.[] | select(.name == $n)] | first | .[$f] == "enabled"' <<<"${resp}" >/dev/null ||
      p+=("${f} is $(jq -r --arg n "${BASELINE}" --arg f "${f}" '[.[] | select(.name == $n)] | first | .[$f] // "missing"' <<<"${resp}") in the ${BASELINE}")
  done
  if get "orgs/${org}/code-security/configurations/${id}/repositories?per_page=100" --paginate; then
    local attached
    attached="$(jq -r '.[] | select(.status == "attached" or .status == "enforced") | .repository.name' <<<"${resp}")"
    while read -r r; do
      grep -qxF -- "${r}" <<<"${attached}" || p+=("'${BASELINE}' is not attached to ${r}")
    done <<<"${repos}"
  else
    p+=("cannot read the attached repositories")
  fi
  if get "orgs/${org}/code-security/configurations/defaults"; then
    jq -e --arg n "${BASELINE}" 'any(.[]; .configuration.name == $n and (.default_for_new_repos == "public" or .default_for_new_repos == "all"))' <<<"${resp}" >/dev/null ||
      p+=("'${BASELINE}' is not the default for new public repositories")
  else
    p+=("cannot read the defaults")
  fi
  report code-security "${p[@]}"
}

check_pages() {
  local p=() r repos
  repos="$(pages_repos)" || {
    report pages "cannot read the repository list"
    return
  }
  while read -r r; do
    if get "repos/${org}/${r}/pages"; then
      jq -e '.build_type == "workflow"' <<<"${resp}" >/dev/null || p+=("${r} Pages build_type is not workflow")
    elif ! grep -q 'HTTP 404' "${ERRF}"; then
      p+=("cannot read the Pages of ${r}")
    fi
  done <<<"${repos}"
  report pages "${p[@]}"
}

# job_names REPO: the job `name:` values of the default branch workflows, one per line.
job_names() {
  local repo="$1" f
  get "repos/${org}/${repo}/contents/.github/workflows" || return 0
  while read -r f; do
    get_quiet -H "Accept: application/vnd.github.raw" "repos/${org}/${repo}/contents/.github/workflows/${f}" |
      sed -nE 's/^    name:[[:space:]]*//p' | sed -E "s/[[:space:]]+\$//; s/^\"(.*)\"\$/\\1/; s/^'(.*)'\$/\\1/"
  done < <(jq -r '.[] | select(.name | test("\\.ya?ml$")) | .name' <<<"${resp}")
}

# rulesets REPO: each ruleset as one JSON line (the detail, with its rules and bypass actors).
rulesets() {
  local repo="$1" id list
  get "repos/${org}/${repo}/rulesets" || return 1
  list="${resp}"
  while read -r id; do
    get "repos/${org}/${repo}/rulesets/${id}" && jq -c . <<<"${resp}"
  done < <(jq -r '.[].id' <<<"${list}")
}

check_ruleset_contexts() {
  local p=() r jobs rs ctx repos
  repos="$(public_repos)" || {
    report ruleset-contexts "cannot read the repository list"
    return
  }
  while read -r r; do
    jobs="$(job_names "${r}")"
    if ! rs="$(rulesets "${r}")"; then
      p+=("cannot read the rulesets of ${r}")
      continue
    fi
    while read -r ctx; do
      [[ -z "${ctx}" ]] && continue
      grep -qxF -- "${ctx}" <<<"${jobs}" || p+=("${r} requires '${ctx}' but no workflow job has that name")
    done < <(jq -r '.rules[]? | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' <<<"${rs}" | sort -u)
  done <<<"${repos}"
  report ruleset-contexts "${p[@]}"
}

check_release_bypass() {
  local rs app
  if ! rs="$(rulesets "${TEMPLATE}")" || ! get "repos/${org}/${TEMPLATE}/actions/variables/RELEASE_APP_ID"; then
    report release-tags-bypass "cannot read the ruleset or RELEASE_APP_ID of ${TEMPLATE}"
    return
  fi
  app="$(jq -r '.value' <<<"${resp}")"
  # GitHub returns bypass_actors only to callers with write access to the ruleset: a read-only App sees none.
  local rt
  rt="$(jq -c 'select(.name == "release-tags")' <<<"${rs}" 2>/dev/null)"
  if [[ -n "${rt}" ]] && { jq -e '(.bypass_actors // null) == null' <<<"${rt}" >/dev/null ||
    { jq -e '.bypass_actors | length == 0' <<<"${rt}" >/dev/null && ! get_quiet user >/dev/null; }; }; then
    # A timeout of the owner check is no answer: never a SKIP.
    if [[ -s "${TOF}" ]]; then
      report release-tags-bypass
      return
    fi
    echo "SKIP release-tags-bypass: bypass actors are returned only to callers with write access to the ruleset (checked by the owner's token and applies)"
    return
  fi
  if jq -e --arg a "${app}" 'select(.name == "release-tags") | any(.bypass_actors[]?; .actor_type == "Integration" and (.actor_id | tostring) == $a)' <<<"${rs}" 2>/dev/null | grep -qx true; then
    report release-tags-bypass
  else
    report release-tags-bypass "the release-tags ruleset of ${TEMPLATE} has no Integration bypass matching RELEASE_APP_ID"
  fi
}

check_environment_reviewers() {
  local p=() r e repos
  repos="$(public_repos)" || {
    report environment-reviewers "cannot read the repository list"
    return
  }
  while read -r r; do
    get "repos/${org}/${r}/environments" || {
      p+=("cannot read the environments of ${r}")
      continue
    }
    for e in "${REVIEWED_ENVIRONMENTS[@]}"; do
      jq -e --arg e "${e}" 'any(.environments[]?; .name == $e)' <<<"${resp}" >/dev/null || continue
      jq -e --arg e "${e}" 'any(.environments[] | select(.name == $e) | .protection_rules[]?; .type == "required_reviewers" and (.reviewers | length) > 0)' <<<"${resp}" >/dev/null ||
        p+=("${r} environment ${e} has no required reviewer")
    done
  done <<<"${repos}"
  report environment-reviewers "${p[@]}"
}

check_variables() {
  local p=() v e
  if get "repos/${org}/${TEMPLATE}/actions/variables?per_page=30"; then
    for v in "${REPO_VARS[@]}"; do
      jq -e --arg v "${v}" 'any(.variables[]; .name == $v)' <<<"${resp}" >/dev/null || p+=("${TEMPLATE} variable ${v} is missing")
    done
  else
    p+=("cannot read the variables of ${TEMPLATE}")
  fi
  for e in "${ENV_VAR_ENVIRONMENTS[@]}"; do
    if get "repos/${org}/${TEMPLATE}/environments/${e}/variables?per_page=30"; then
      for v in "${ENV_VARS[@]}"; do
        jq -e --arg v "${v}" 'any(.variables[]; .name == $v)' <<<"${resp}" >/dev/null || p+=("${TEMPLATE} environment ${e} variable ${v} is missing")
      done
    else
      p+=("cannot read the variables of ${TEMPLATE} environment ${e}")
    fi
  done
  report variables "${p[@]}"
}

# public-images: each image must hand out an anonymous pull token (a private package fails anonymous cluster pulls).
# No credential is sent and the token is never printed.
check_public_images() {
  local p=() img
  for img in ${INFRA_PUBLIC_IMAGES}; do
    run_read env -u GH_TOKEN -u GITHUB_TOKEN curl -fsS --max-time 20 "https://ghcr.io/token?scope=repository:${img}:pull" 2>/dev/null |
      jq -e '(.token // "") | length > 0' >/dev/null 2>&1 || p+=("${img} is not pullable anonymously (make the package public)")
  done
  report public-images "${p[@]}"
}

# merge-settings: github/merge-settings.json against GraphQL. A read-only token's REST view returns null for these,
# GraphQL returns the real values. The GraphQL enums are the strings the provider uses.
check_merge_settings() {
  local p=() r keys q
  local file="${INFRA_MERGE_SETTINGS:-$(dirname "$0")/../github/merge-settings.json}"
  # shellcheck disable=SC2016  # GraphQL variables, not shell
  q='query($o:String!,$n:String!){repository(owner:$o,name:$n){autoMergeAllowed mergeCommitAllowed rebaseMergeAllowed squashMergeAllowed allowUpdateBranch deleteBranchOnMerge mergeCommitTitle mergeCommitMessage squashMergeCommitTitle squashMergeCommitMessage}}'
  while read -r r; do
    if ! get graphql -f query="${q}" -f o="${org}" -f n="${r}"; then
      p+=("cannot read the merge settings of ${r}")
      continue
    fi
    while read -r keys; do
      p+=("${r} ${keys} differs from merge-settings.json")
    done < <(jq -r --slurpfile want <(jq --arg r "${r}" --arg o "${org}" 'with_entries(.key |= sub("<org>"; $o)) | .[$r]' "${file}") '
      .data.repository as $g
      | {allow_auto_merge: $g.autoMergeAllowed, allow_merge_commit: $g.mergeCommitAllowed, allow_rebase_merge: $g.rebaseMergeAllowed,
         allow_squash_merge: $g.squashMergeAllowed, allow_update_branch: $g.allowUpdateBranch, delete_branch_on_merge: $g.deleteBranchOnMerge,
         merge_commit_title: $g.mergeCommitTitle, merge_commit_message: $g.mergeCommitMessage,
         squash_merge_commit_title: $g.squashMergeCommitTitle, squash_merge_commit_message: $g.squashMergeCommitMessage} as $live
      | $want[0] | to_entries[] | select(.value != $live[.key]) | .key' <<<"${resp}")
  done < <(jq -r --arg o "${org}" 'keys[] | sub("<org>"; $o)' "${file}")
  report merge-settings "${p[@]}"
}

check_org
check_actions_policy
check_code_security
check_pages
check_ruleset_contexts
check_release_bypass
check_environment_reviewers
check_variables
check_public_images
check_merge_settings
# Informational only (never changes the exit code): does the token's REST view of a repository include merge settings?
if get "repos/${org}/infra" && [[ "$(jq -r '.allow_squash_merge' <<<"${resp}")" != null ]]; then
  echo "INFO merge-settings-rest: visible"
elif [[ -s "${TOF}" ]]; then
  : >"${TOF}"
  echo "INFO merge-settings-rest: unknown (timed out)"
else
  echo "INFO merge-settings-rest: hidden"
fi
exit "${failed}"
