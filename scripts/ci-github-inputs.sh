#!/usr/bin/env bash
# Private inputs of the github/ root in CI, read with the read-only App token (GH_TOKEN). Every value is masked with
# ::add-mask:: the moment it is read, before it is exported to $GITHUB_ENV as TF_VAR_*, and none is ever printed.
# Masked besides: the organization's numeric ID and every repository's numeric ID (the plan and the import blocks
# hold them). Usage: scripts/ci-github-inputs.sh [org]     (default org: lodestar-platform)
set -Eeuo pipefail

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
