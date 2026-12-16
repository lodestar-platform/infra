#!/usr/bin/env bash
# Writes github/imports.local.tf: the import blocks that need a numeric ID (rulesets and deployment policies).
# It lists what GitHub has, one literal map per kind, and each block filters that map with local.ruleset_keys or
# local.deployment_policy_keys (github/imports.tf, tracked): only what the configuration declares is imported, so removing
# an environment, a pattern or a ruleset from the configuration never leaves an import for a missing address.
#
# Usage: scripts/github-import-ids.sh [-v|--verbose] [org]     (default org: org_default in lib/common.sh; -v prints each read command as a masked ▷ line on stderr (INFRA_VERBOSE=1, V=1 make); -h prints the usage)
# Read-only: it only GETs from the GitHub API with your own `gh auth login` (CI: the GitHub App's token), and writes one untracked file
# (github/imports.local.tf, git-ignored). Needs gh, jq and tofu. Output: stdout is data, one line, `wrote N import blocks`;
# messages, warnings and errors go to stderr (exit 1 a failed read, 2 misuse, 127 a missing tool).
# Each gh call is a read under a 60 s timeout; a call that times out is tried again (3 tries, a warning on stderr); an HTTP error never is.
# Repositories whose rulesets cannot be read get none only when private (a private repository on the Free plan
# answers 403); any other failed read is an error. The file is written to a temp file and renamed over the target
# only after every call succeeded and the blocks written equal the objects found, so a failed run keeps the old file.
# Then `tofu validate` of the github root (init -backend=false into a temporary TF_DATA_DIR: no backend, no state, no variables; a validate failure or timeout (120 s) puts the old file back, or removes the new one, and exits 1).
# The `github-pages` environment is created by GitHub Pages and is not managed.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${here}/lib/common.sh"
lib_init

usage() { echo "Usage: scripts/github-import-ids.sh [-v|--verbose] [org]   (default org: $(org_default)); writes github/imports.local.tf; -v, --verbose prints each read command as a masked ▷ line on stderr (INFRA_VERBOSE=1); -h prints this"; }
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
out="$(dirname "${here}")/github/imports.local.tf"
need_cmd gh jq tofu
# A caller's GH_REPO must not redirect these reads to another repository.
unset GH_REPO
# Every gh call is a read: retry tries a timeout again, never an HTTP error (exit 1); a timeout that persists is an error, never "none".

repos="$(retry --only-timeouts --timeout 60 --attempts 3 -- gh api "orgs/${org}/repos" --paginate --jq '.[] | "\(.name) \(.private)"')" || die "cannot list the repositories of ${org}"
tmp="$(mktemp "$(dirname "${out}")/imports.local.tf.XXXXXX")"
cleanup_add "${tmp}"

# One map entry per object GitHub lists: "<key>" = { repo, name, id }. The keys are those of local.ruleset_keys and local.deployment_policy_keys.
# esc writes a JSON string as an HCL string: HCL reads ${ and %{ in a quoted string as a template, so they become $${ and %%{.
# shellcheck disable=SC2016 # a jq program, not shell
esc='def esc: @json | gsub("\\$\\{"; "$${") | gsub("%\\{"; "%%{");'
rs=""
pol=""
expected=0 # the objects found and kept, counted as they are read, to check the file against
while read -r repo private; do
  # A private repository on the Free plan answers 403 to the rulesets call: treat it as none.
  rc=0
  rulesets="$(retry --only-timeouts --timeout 60 --attempts 3 --discard-stderr -- gh api "repos/${org}/${repo}/rulesets")" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    [[ "${rc}" -ne 124 && "${rc}" -ne 137 ]] || die "timed out listing the rulesets of ${repo}"
    [[ "${private}" == true ]] || die "cannot list the rulesets of ${repo}"
    rulesets="[]"
  fi
  e="$(jq -r --arg r "${repo}" "${esc}"'.[] | "    \(("\($r):\(.name)") | esc) = { repo = \($r | esc), name = \(.name | esc), id = \("\($r):\(.id)" | esc) }"' <<<"${rulesets}")"
  [[ -z "${e}" ]] || {
    rs+="${e}"$'\n'
    expected=$((expected + $(wc -l <<<"${e}")))
  }
  # A private repository on the Free plan has no environments, and the API answers 403: treat it as none.
  rc=0
  envs="$(retry --only-timeouts --timeout 60 --attempts 3 --discard-stderr -- gh api "repos/${org}/${repo}/environments" --jq '.environments[]?.name')" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    [[ "${rc}" -ne 124 && "${rc}" -ne 137 ]] || die "timed out listing the environments of ${repo}"
    [[ "${private}" == true ]] || die "cannot list the environments of ${repo}"
    envs=""
  fi
  while read -r env; do
    [[ -n "${env}" ]] || continue
    [[ "${env}" == github-pages ]] && continue
    e="$(retry --only-timeouts --timeout 60 --attempts 3 -- gh api "repos/${org}/${repo}/environments/${env}/deployment-branch-policies" | jq -r --arg r "${repo}" --arg e "${env}" "${esc}"'.branch_policies[] | "\($e)/\(.type)/\(.name)" as $n | "    \("\($r):\($n)" | esc) = { repo = \($r | esc), name = \($n | esc), id = \("\($r):\($e):\(.id)" | esc) }"')"
    [[ -z "${e}" ]] || {
      pol+="${e}"$'\n'
      expected=$((expected + $(wc -l <<<"${e}")))
    }
  done <<<"${envs}"
done <<<"${repos}"

{
  echo "# Generated by scripts/github-import-ids.sh. Untracked: it holds numeric IDs."
  printf 'import {\n  for_each = { for k, v in {\n%s  } : k => v if contains(local.ruleset_keys, k) }\n' "${rs}"
  printf '  to       = module.repository[each.value.repo].github_repository_ruleset.this[each.value.name]\n  id       = each.value.id\n}\n\n'
  printf 'import {\n  for_each = { for k, v in {\n%s  } : k => v if contains(local.deployment_policy_keys, k) }\n' "${pol}"
  printf '  to       = module.repository[each.value.repo].github_repository_environment_deployment_policy.this[each.value.name]\n  id       = each.value.id\n}\n'
} >"${tmp}"
wrote="$(grep -c '^    "' "${tmp}")" || wrote=0
[[ "${wrote}" -eq "${expected}" ]] || die "import blocks: wrote ${wrote}, expected ${expected}"

# Validate the github root with the new file in place. The root is not initialized when this runs (CI and github-apply.sh run it before init), so
# init into a temporary TF_DATA_DIR with no backend (providers only, a network read): the real backend and state are never touched.
# The init needs no imports file, so it runs first; a failed validate (or a timeout) puts the old file back, or removes the new one.
root="$(dirname "${here}")/github"
data="$(mktemp -d "${TMPDIR:-/tmp}/github-import-ids.XXXXXX")"
cleanup_add "${data}"
export TF_DATA_DIR="${data}" # this script runs no other tofu
[[ -z "${TF_PLUGIN_CACHE_DIR:-}" ]] || mkdir -p "${TF_PLUGIN_CACHE_DIR}"
retry --only-timeouts --stderr-to "${data}/init.err" --timeout 120 --attempts 3 -- tofu "-chdir=${root}" init -backend=false -input=false -no-color -lockfile=readonly >"${data}/init.log" ||
  {
    cat "${data}/init.log" "${data}/init.err" >&2
    die "tofu init -backend=false failed for the github root"
  }
had_old=0
if [[ -e "${out}" ]]; then
  cp -p "${out}" "${data}/imports.local.tf.old"
  had_old=1
fi
chmod 644 "${tmp}" # mktemp makes it 600; keep the mode a plain redirect gave
mv "${tmp}" "${out}"
rc=0
retry --attempts 1 --timeout 120 -- tofu "-chdir=${root}" validate -no-color >"${data}/validate.log" 2>&1 || rc=$?
if [[ "${rc}" -ne 0 ]]; then
  cat "${data}/validate.log" >&2
  if [[ "${had_old}" -eq 1 ]]; then cp -p "${data}/imports.local.tf.old" "${out}"; else rm -f "${out}"; fi
  [[ "${rc}" -ne 124 && "${rc}" -ne 137 ]] || die "tofu validate timed out for the github root; the previous imports file is back (or none was written)"
  die "tofu validate failed for the github root; the previous imports file is back (or none was written)"
fi
echo "wrote ${wrote} import blocks"
