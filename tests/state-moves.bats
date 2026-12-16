#!/usr/bin/env bats
# shellcheck disable=SC2013 # the words are identifiers matched by [a-z_]+, never spaces or globs
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# bootstrap/ is the LIVE root holding the owner's state bucket. Its plan must show moves only, so every
# resource it held before the module refactor either keeps its address there or has a moved block into the module.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  B="${ROOT}/bootstrap"
  M="${ROOT}/modules/gcp-state-backend/main.tf"
  # Collapse every .tf file of bootstrap/ into one whitespace-free string.
  SRC="$(cat "${B}"/*.tf | tr -d ' \n\t')"
}

# The pre-refactor addresses of bootstrap/ (hard-coded on purpose). The root's moved blocks stop at the module's old address;
# the module's moved.tf carries them on to this (N6.2), and NEWNAME gives that name.
STAYS=('google_project_service.this')
MOVES=(
  'google_kms_key_ring.state'
  'google_kms_crypto_key.state'
  'google_kms_crypto_key_iam_member.gcs_agent'
  'google_storage_bucket.state'
  'google_storage_bucket_iam_member.admins'
  'google_kms_crypto_key_iam_member.admins'
)

declare -gA NEWNAME=(
  ['google_kms_key_ring.state']=this
  ['google_kms_crypto_key.state']=this
  ['google_storage_bucket.state']=this
  ['google_storage_bucket_iam_member.admins']=this
)

@test "resources that stay keep their exact address" {
  for a in "${STAYS[@]}"; do
    grep -qE "^resource \"${a%%.*}\" \"${a#*.}\" \{" "${B}/main.tf"
  done
}

@test "every moved resource has a moved block into the module, and lives there, not in the root" {
  for a in "${MOVES[@]}"; do
    b="${a%%.*}.${NEWNAME[${a}]:-${a#*.}}"
    [[ "${SRC}" == *"moved{from=${a}to=module.state.${a}}"* ]] || false
    grep -qE "^resource \"${b%%.*}\" \"${b#*.}\" \{" "${M}"
    run ! grep -qE "^resource \"${a%%.*}\" \"${a#*.}\" \{" "${B}/main.tf"
  done
}

@test "the root calls the module under the name the moved blocks target" {
  grep -qE '^module "state" \{' "${B}/main.tf"
  grep -q 'source *= "../modules/gcp-state-backend"' "${B}/main.tf"
}

@test "prevent_destroy survives on the ring, the key and the bucket" {
  [ "$(grep -c 'prevent_destroy = true' "${M}")" -eq 3 ]
}

# The CI planner moves from envs/apps into bootstrap/ by import: one block per resource instance, nothing created.
PM="modules/gcp-ci-planner/main.tf"

@test "planner imports: the addresses match the module's resources one to one" {
  # wif_by_id (now google_service_account_iam_member.this) is keyed on the repository ID: created, never imported.
  want="$(sed -nE 's/^resource "([a-z_]+)" "([a-z_]+)" \{$/module.ci_planner.\1.\2/p' "${ROOT}/${PM}" | grep -v 'google_service_account_iam_member\.this$' | LC_ALL=C sort)"
  got="$(sed -nE 's/^[[:space:]]+to[[:space:]]*=[[:space:]]*(module\.ci_planner\.[a-z_]+\.[a-z_]+)(\[each\.key\])?$/\1/p' "${B}/imports.tf" | LC_ALL=C sort)"
  [ -n "${want}" ]
  [ "${got}" = "${want}" ] || { diff <(echo "${want}") <(echo "${got}"); false; }
  # for_each'd resources are imported per instance, the others once
  for r in $(grep -B3 -E '^  for_each = ' "${ROOT}/${PM}" | sed -nE 's/^resource "([a-z_]+)" "([a-z_]+)" \{$/\1.\2/p'); do
    grep -qF "to       = module.ci_planner.${r}[each.key]" "${B}/imports.tf" || { echo "${r}: not imported per instance"; false; }
  done
}

@test "planner imports: the per-instance keys and the names are the module's" {
  # the project roles
  want="$(sed -n '/project_roles = toset(\[/,/\])/p' "${ROOT}/${PM}" | grep -oE '"roles/[A-Za-z.]+"' | LC_ALL=C sort)"
  got="$(grep -E '^  planner_project_roles' "${B}/imports.tf" | grep -oE '"roles/[A-Za-z.]+"' | LC_ALL=C sort)"
  [ -n "${want}" ] && [ "${got}" = "${want}" ]
  run ! grep -rnE 'subjects|sub_claim_prefix' "${ROOT}/${PM}" "${B}/imports.tf"
  # pool, provider and account names are the module defaults
  grep -A3 'variable "pool_id"' "${ROOT}/modules/gcp-ci-planner/variables.tf" | grep -qF 'default     = "github-infra"'
  grep -A3 'variable "provider_id"' "${ROOT}/modules/gcp-ci-planner/variables.tf" | grep -qF 'default     = "lodestar-infra"'
  grep -qF 'account_id   = "tofu-planner"' "${ROOT}/${PM}"
  grep -qF 'workloadIdentityPools/github-infra"' "${B}/imports.tf"
  grep -qF '/providers/lodestar-infra"' "${B}/imports.tf"
  grep -qF '"tofu-planner@${var.project_id}.iam.gserviceaccount.com"' "${B}/imports.tf"
}

@test "planner imports: every id is built from variables or locals, with no literal project, number or account" {
  ids="$(grep -E '^[[:space:]]+id[[:space:]]*=' "${B}/imports.tf")"
  [ "$(wc -l <<<"${ids}")" -eq 8 ]
  run ! grep -vE '\$\{(var|local)\.|= local\.[a-z_]+$' <<<"${ids}"
  run ! grep -E '[0-9]{12}|[0-9A-Fa-f]{6}-[0-9A-Fa-f]{6}-[0-9A-Fa-f]{6}|projects/[^$]|@[^$]' <<<"${ids}"
}

@test "the planner's call keeps today's inputs, and the applier is behind its flag" {
  grep -qE '^module "ci_planner" \{' "${B}/ci.tf"
  for s in 'github_owner_id  = local.github_owner_id' 'github_repo_id   = var.ci_github_repo_id' \
    'state_bucket     = module.state.state_bucket' 'state_kms_key_id = module.state.kms_key_id' \
    'billing_account  = var.billing_account' 'admits_apply     = var.planner_admits_apply'; do
    grep -qF "  ${s}" "${B}/ci.tf" || { echo "missing: ${s}"; false; }
  done
  grep -qF 'count  = local.applier_enabled ? 1 : 0' "${B}/ci.tf"
  grep -A3 'variable "enable_applier"' "${B}/variables.tf" | grep -qF 'default     = false'
  grep -A4 'variable "applier_enabled"' "${B}/variables.tf" | grep -qF 'default     = null'
  grep -qF 'applier_enabled = coalesce(var.applier_enabled, var.enable_applier, false)' "${B}/ci.tf"
  grep -A3 'variable "planner_admits_apply"' "${B}/variables.tf" | grep -qF 'default     = false'
}

# N6.2: every moved block of every root and module. A `from` is gone from the configuration, a `to` is declared in it.
# Prints "<dir> <from> <to>" for each block of each .tf file under bootstrap, envs, github and modules.
moved_blocks() {
  local f
  while IFS= read -r f; do
    awk -v d="$(dirname "${f}")" '
      /^moved \{/ { inb = 1; from = ""; to = "" }
      inb && /^  from[[:space:]]*=/ { from = $3 }
      inb && /^  to[[:space:]]*=/ { to = $3 }
      inb && /^\}/ { print d, from, to; inb = 0 }' "${f}"
  done < <(git -C "${ROOT}" ls-files 'bootstrap/*.tf' 'envs/*.tf' 'github/*.tf' 'modules/*.tf' | sed "s|^|${ROOT}/|")
}

# resolve <dir> <address>: prints "<module dir> <type.name>" for a (module-qualified) address, with index keys and data. removed.
resolve() {
  local dir="$1" addr="${2%%\[*}" name src
  while [[ "${addr}" == module.* ]]; do
    name="${addr#module.}"
    name="${name%%.*}"
    addr="${addr#module.*.}"
    src="$(awk -v n="${name}" '$0 ~ "^module \"" n "\" \\{" { inb = 1 } inb && /^  source[[:space:]]*=/ { gsub(/"/, "", $3); print $3; exit }' "${dir}"/*.tf)"
    [ -n "${src}" ] || return 1
    dir="$(cd "${dir}/${src}" && pwd)"
  done
  printf '%s %s\n' "${dir}" "${addr}"
}

# declared <dir> <address>: true when the address names a resource or data source of the configuration.
declared() {
  local dir addr kind=resource
  read -r dir addr < <(resolve "$1" "$2") || return 1
  if [[ "${addr}" == data.* ]]; then kind=data; addr="${addr#data.}"; fi
  grep -qE "^${kind} \"${addr%%.*}\" \"${addr#*.}\" \{" "${dir}"/*.tf
}

# chained <dir> <address>: true when a moved block of the address's module has it as its from (a move that continues).
chained() {
  local dir addr
  read -r dir addr < <(resolve "$1" "$2") || return 1
  moved_blocks | awk -v d="${dir}" -v a="${addr}" '$1 == d && $2 == a { found = 1 } END { exit !found }'
}

@test "every moved block: its to address is declared (or moves on), its from address is not" {
  n=0
  while read -r dir from to; do
    [ -n "${to}" ] || { echo "no to in a block of ${dir}"; false; }
    declared "${dir}" "${to}" || chained "${dir}" "${to}" || { echo "${dir}: to ${to} is neither declared nor moved on"; false; }
    if declared "${dir}" "${from}"; then echo "${dir}: from ${from} still exists"; false; fi
    n=$((n + 1))
  done < <(moved_blocks)
  [ "${n}" -ge 40 ]
}

@test "every move to this is of a type that is the only one of its kind in its directory" {
  while read -r dir from to; do
    [[ "${to}" == *.this && "${to}" != module.* ]] || continue
    type="${to%.this}"
    type="${type##*.}"
    [ "$(cat "${dir}"/*.tf | grep -cE "^(resource|data) \"${type}\" ")" -eq 1 ] || { echo "${dir}: several ${type}"; false; }
  done < <(moved_blocks)
}
