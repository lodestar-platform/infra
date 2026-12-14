#!/usr/bin/env bash
# The policy guards on a plan, before approval (design 5.4).
#
# Usage: scripts/ci-plan-policy.sh <plan-json> <summary-file>
#        scripts/ci-plan-policy.sh -h | --help   (usage on stdout, exit 0)
#
# Reads `tofu show -json` with jq (exactly one object with format_version, else exit 1) and appends one line per hit
# to the summary, inside a fenced text block; the address passes through safe_addr (scripts/lib/redaction.sh):
#   - <guard>: <address> (<actions>[, <role name>])
# Stdout (the public log) gets the hit count only.
# Guards:
#   destroy              any delete, including the delete half of a replace;
#   github-destroy      any delete (a replace included) of a github_repository, github_repository_ruleset or
#                        github_repository_environment, github_actions_repository_permissions, github_actions_variable or github_repository_pages (a delete unpublishes the site); it replaces the destroy hit for those types and only
#                        ALLOW_GITHUB_DESTROY allows it (ALLOW_DESTROY does not);
#   deletion-protection  deletion_protection going from true to false or to unknown;
#   privileged-iam       an IAM member, binding or policy (any scope) created, changed or deleted with a role in
#                        scripts/ci-privileged-roles.txt; a project-level roles/secretmanager.secretAccessor grant
#                        without a condition; any change to a type in $types below: the grants that
#                        modifiedGrantsByRole can't limit (docs/operations/ci-applier-roles.md, "Not enforced by IAM"):
#                          google_service_account_iam_*   item 1, service-account-level IAM (no resource scoping)
#                          google_service_account_key     item 1, a credential for a service account
#                          google_billing_account_iam_*   item 3, Billing has no resource attributes
#                          google_project_iam_audit_config  item 4, audit config
#                          google_{project,folder,organization}_iam_policy  item 4, a policy's auditConfigs
#                          google_{project,organization}_iam_custom_role  a custom role can carry any permission
#                                                         ("Set limits on granting roles" in the same doc)
#                          google_iam_principal_access_boundary_policy, google_iam_{projects,folders,organizations}_
#                          policy_binding                  item 8, Principal Access Boundary
#                        A service account itself, google_project_service (disabling is a delete, caught by
#                        destroy) and budgets are not privileged;
#   identity             any change at or under a module call whose source contains gcp-github-wif (and,
#                        defensively, gcp-ci-planner and gcp-ci-applier), by module_address or address, and any google_iam_workload_identity_pool or _provider anywhere (item 1).
# A role that is unknown at plan time counts as privileged and is printed as "(unknown role)".
# Only addresses, actions and role names from the list are written, never an attribute value; every line goes
# through redaction::redact() (scripts/lib/redaction.sh). If the JSON can't be read, a fixed message is printed and it exits 1.
# Env: CI_MASK_JSON (redaction::mask_json in scripts/lib/redaction.sh: its leaves are masked in this step and redacted from every
# line), ALLOW_DESTROY (destroy, deletion-protection), ALLOW_GITHUB_DESTROY, ALLOW_PRIVILEGED_IAM, ALLOW_IDENTITY_CHANGE: true|false.
# Exits 3 when a hit isn't allowed, 0 otherwise. Each allow_* set to true is printed in the summary.
# Exit codes: 0 no hit, or every hit allowed; 1 the plan JSON can't be read, an ALLOW_* value other than
# true|false, invalid CI_MASK_JSON, or a missing argument; 3 a hit that no allow input lets through.
#
# standard S24, S31: the missing arguments come from ${1:?}, which exits 1 with bash's own message, not need_env's
#   exit 2 (frozen: the I1 goldens pin it).
# standard S50, S51: the script sets no trap at all (no ERR trap, no cleanup registry); it keeps no temp files.
# standard S55: exit 3 is the standard's policy refusal and apply.yml tests `-eq 3`; exit 1, not 2, is used for
#   bad input (frozen, C07); there is no need_cmd, so a missing jq exits 1, not 127.
set -Eeuo pipefail

case "${1:-}" in
  -h | --help)
    cat <<'EOF_USAGE'
Usage: scripts/ci-plan-policy.sh <plan-json> <summary-file>
Checks `tofu show -json` output against the policy guards and appends one line per hit to <summary-file>;
stdout gets the hit count only.
Env: CI_MASK_JSON, ALLOW_DESTROY, ALLOW_GITHUB_DESTROY, ALLOW_PRIVILEGED_IAM, ALLOW_IDENTITY_CHANGE (true|false),
TF_VAR_*, REDACT_*.
Exit: 0 no unallowed hit; 1 unreadable JSON or bad input; 3 a hit that is not allowed.
EOF_USAGE
    exit 0
    ;;
esac

json="${1:?usage: ci-plan-policy.sh <plan-json> <summary-file>}"
summary="${2:?usage: ci-plan-policy.sh <plan-json> <summary-file>}"
here="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source-path=SCRIPTDIR source=lib/redaction.sh
. "${here}/lib/redaction.sh"
redaction::mask_json

for v in ALLOW_DESTROY ALLOW_GITHUB_DESTROY ALLOW_PRIVILEGED_IAM ALLOW_IDENTITY_CHANGE; do
  case "${!v:-false}" in true | false) ;; *)
    echo "::error::${v} must be true or false"
    exit 1
    ;;
  esac
done

hits="$(jq -sr --rawfile roles "${here}/ci-privileged-roles.txt" "${REDACTION_SAFE_ADDR_JQ}"'
  if length == 1 and (.[0] | type == "object" and has("format_version")) then .[0] else error("not a plan") end
  | def strip: gsub("\\[(\"([^\"\\\\]|\\\\.)*\"|[0-9]+)\\]"; "");
  def calls($p): to_entries[] | ($p + "module." + .key) as $m
    | (if (.value.source // "" | test("gcp-(github-wif|ci-planner|ci-applier)")) then $m else empty end),
      (.value.module.module_calls // {} | calls($m + "."));
  ($roles | split("\n") | map(select(length > 0))) as $priv
  | [(.configuration.root_module.module_calls // {}) | calls("")] as $wif
  | [
      "google_service_account_iam_member", "google_service_account_iam_binding", "google_service_account_iam_policy",
      "google_service_account_key",
      "google_billing_account_iam_member", "google_billing_account_iam_binding", "google_billing_account_iam_policy",
      "google_project_iam_audit_config", "google_project_iam_policy", "google_folder_iam_policy",
      "google_organization_iam_policy",
      "google_project_iam_custom_role", "google_organization_iam_custom_role",
      "google_iam_principal_access_boundary_policy", "google_iam_projects_policy_binding",
      "google_iam_folders_policy_binding", "google_iam_organizations_policy_binding"
    ] as $types
  | ["google_iam_workload_identity_pool", "google_iam_workload_identity_pool_provider"] as $idtypes
  | ["github_repository", "github_repository_ruleset", "github_repository_environment",
      "github_actions_repository_permissions", "github_actions_variable", "github_repository_pages"] as $ghtypes
  | (.resource_changes // [])[]
  | select(.change.actions | . != ["no-op"] and . != ["read"])
  | .address as $addr | .type as $t | (.change.actions | join(", ")) as $a
  | (.change.before // {}) as $b | (.change.after // {}) as $f | (.change.after_unknown // {}) as $u
  | ($t | test("^google_.+_iam_policy$")) as $pol
  | def pdata: .policy_data | if type == "string" then (fromjson? // "bad") else null end;
    ($b | pdata) as $pb | ($f | pdata) as $pf
  | [
      (if (.change.actions | index("delete")) then [if ($ghtypes | index($t)) then "github-destroy" else "destroy" end] else empty end),
      (if $b.deletion_protection == true and ($f.deletion_protection == false or $u.deletion_protection == true) then ["deletion-protection"] else empty end),
      ((.module_address // "" | strip) as $ma | ($addr | strip) as $sa
        | if any($wif[]; . as $w | $ma == $w or ($ma | startswith($w + ".")) or ($sa | startswith($w + "."))) or ($idtypes | index($t)) then ["identity"] else empty end),
      (if ($types | index($t)) then ["privileged-iam"] else empty end),
      (if ($t | test("^google_.+_iam_(member|binding|policy)$")) then
        ( [ if $pol then ($pb, $pf | if . == "bad" then "(unknown role)" else (.bindings[]?.role) end)
            else ($b.role, $f.role) end, if ($u.role == true or $u.policy_data == true) then "(unknown role)" else empty end ]
          | map(strings | select(. == "(unknown role)" or (. as $r | $priv | index($r))))
          | unique[] | ["privileged-iam", .] ),
        ( if ($t == "google_project_iam_member" or $t == "google_project_iam_binding")
              and $f.role == "roles/secretmanager.secretAccessor" and (($f.condition // []) | length) == 0
            then ["privileged-iam", "roles/secretmanager.secretAccessor without a condition"]
          elif $t == "google_project_iam_policy" and ($pf | type) == "object"
              and any($pf.bindings[]?; .role == "roles/secretmanager.secretAccessor" and ((.condition // {}) | length) == 0)
            then ["privileged-iam", "roles/secretmanager.secretAccessor without a condition"]
          else empty end )
       else empty end)
    ] | unique[]
  | "\(.[0])\t- \(.[0]): \($addr | safe_addr) (\($a)\(if .[1] then ", " + .[1] else "" end))"
' "${json}" 2>/dev/null)" || {
  echo "::error::the plan JSON could not be read by the policy check; nothing of it is printed"
  exit 1
}

block=0
while IFS=$'\t' read -r guard _; do
  case "${guard}" in
    github-destroy) allow="${ALLOW_GITHUB_DESTROY:-false}" ;;
    destroy | deletion-protection) allow="${ALLOW_DESTROY:-false}" ;;
    privileged-iam) allow="${ALLOW_PRIVILEGED_IAM:-false}" ;;
    identity) allow="${ALLOW_IDENTITY_CHANGE:-false}" ;;
    *) continue ;;
  esac
  [[ "${allow}" == true ]] || block=1
done <<<"${hits}"

{
  for v in ALLOW_DESTROY ALLOW_GITHUB_DESTROY ALLOW_PRIVILEGED_IAM ALLOW_IDENTITY_CHANGE; do
    if [[ "${!v:-false}" == true ]]; then echo "- \`${v,,}\` used"; fi
  done
  if [[ -n "${hits}" ]]; then
    printf '%s\n' '```text'
    cut -f2- <<<"${hits}"
    printf '%s\n' '```'
  fi
} | redaction::redact >>"${summary}"

n=0
if [[ -n "${hits}" ]]; then n="$(wc -l <<<"${hits}")"; fi
echo "policy: ${n} hits, see the summary"
if [[ "${block}" -eq 1 ]]; then
  echo "::error::the plan hits a policy guard that no allow_* input allows; see the summary"
  exit 3
fi
