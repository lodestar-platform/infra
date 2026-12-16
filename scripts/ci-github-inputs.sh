#!/usr/bin/env bash
# Read the github/ root private inputs in CI with the read-only App token: mask each, export it to $GITHUB_ENV.
#
# Usage: scripts/ci-github-inputs.sh [org]     (default org: lodestar-platform)
#        scripts/ci-github-inputs.sh -h | --help   (usage on stdout, exit 0)
# Env: GH_TOKEN (the App token, required), GITHUB_ENV (the file the TF_VAR_* lines are appended to, required),
# GH_REPO (unset for every gh call, so it cannot redirect the reads).
# Exit codes: 0 done; 1 GH_TOKEN or GITHUB_ENV not set (bash's own ${:?} message), an empty or null private input, or a
# failed gh read (gh's own status, passed through).
#
# Every value is masked with ::add-mask:: the moment it is read, before it is exported to $GITHUB_ENV as TF_VAR_*, and
# none is ever printed. Masked besides: the organization's numeric ID and every repository's numeric ID (the plan and
# the import blocks hold them). The ::add-mask:: lines on stdout are workflow commands for the runner, not data.
#
# stdout: for people (workflow commands for the runner: ::add-mask:: and ::error:: lines; no data)
#
# standard S04: a CI script: it never sources scripts/lib/common.sh (C08), so -h reads its own header inline.
# standard S24: no run banner: a CI step helper; it masks values, reports ::error:: lines, appends to $GITHUB_ENV;
#   the workflow log names the step.
# standard S31: GH_TOKEN and GITHUB_ENV are checked with ${:?} (exit 1), not need_env (exit 2): no library.
# standard S50, S51: no ERR trap and no cleanup registry: no library, and it creates nothing to clean up.
set -Eeuo pipefail

usage() { awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }
case "${1:-}" in
  -h | --help) usage && exit 0 ;;
esac

org="${1:-lodestar-platform}"
: "${GH_TOKEN:?GH_TOKEN (the App token) is required}"
: "${GITHUB_ENV:?GITHUB_ENV is required}"
gh() { env -u GH_REPO gh "$@"; }

mask_all() { while IFS= read -r v; do [[ -z "${v}" ]] || echo "::add-mask::${v}"; done; }

gh api "orgs/${org}" --jq .id | mask_all
gh api "orgs/${org}/repos" --paginate --jq '.[].id' | mask_all

owner_id="$(gh api "orgs/${org}/members?role=admin" --jq '.[0].id')" || owner_id=""
# an empty admin list prints the word null: refuse before it is masked across the job log
[[ -n "${owner_id}" && "${owner_id}" != null ]] || {
  echo "::error::no organization admin id could be read (the list is empty, null or unreadable)"
  exit 1
}
echo "::add-mask::${owner_id}"
release_app_id="$(gh api "repos/${org}/fullstack_template/actions/variables/RELEASE_APP_ID" --jq .value)"
echo "::add-mask::${release_app_id}"
[[ -n "${owner_id}" && -n "${release_app_id}" ]] || {
  echo "::error::a private input is empty"
  exit 1
}

{
  echo "TF_VAR_owner_user_id=${owner_id}"
  echo "TF_VAR_release_app_id=${release_app_id}"
} >>"${GITHUB_ENV}"
