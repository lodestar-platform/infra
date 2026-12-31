#!/usr/bin/env bash
# The owner's local apply of the github/ root, behind the same policy guard CI uses on plans.
#
# Usage: GITHUB_TOKEN=<token> scripts/github-apply.sh [--allow-destroy] [-v|--verbose]     (make github-apply)
#        scripts/github-apply.sh -h | --help                                              (this text on stdout, exit 0)
#   --allow-destroy  let a planned delete of GitHub objects through (sets only INFRA_ALLOW_GITHUB_DESTROY)
#   -v, --verbose    print each read command as a masked ▷ line on stderr (INFRA_VERBOSE=1, V=1 make)
# Env: GITHUB_TOKEN (required: a short-lived, fine-grained write token limited to the organization; github/README.md),
# TF_VAR_state_bucket and TF_VAR_state_kms_key_id (or github/*.local.tfvars) for the state, GITHUB_APPLY_SHOW_FULL (1
# prints the full plan, IDs included), TMPDIR, TF_PLUGIN_CACHE_DIR (read by github-import-ids.sh), INFRA_VERBOSE,
# INFRA_BANNER, INFRA_ASCII, INFRA_SCRIPT, NO_COLOR, TERM, GITHUB_ACTIONS (the library's). It sets INFRA_ALLOW_DESTROY,
# INFRA_ALLOW_GITHUB_DESTROY, INFRA_ALLOW_PRIVILEGED_IAM and INFRA_ALLOW_IDENTITY_CHANGE itself (false; only
# INFRA_ALLOW_GITHUB_DESTROY follows --allow-destroy), so a caller's values never reach the policy guard.
# Exit codes: 0 applied and the after-check found no changes, or declined (any answer but the word: nothing applied);
# 1 the policy check could not read the plan, the after-check failed, or a command failed (its own status);
# 2 misuse, GITHUB_TOKEN not set, or no terminal (before init); 3 a policy hit (before anything is applied);
# 127 a tool is missing; 129, 130, 143 stopped by HUP, INT or TERM.
#
# Also needs your own cloud login for the state. Steps: derive the private inputs (scripts/ci-github-inputs.sh, masked
# and never printed), generate the import blocks, init, plan to a temporary file, run scripts/ci-plan-policy.sh on the
# plan JSON (every INFRA_ALLOW_* false; --allow-destroy sets only INFRA_ALLOW_GITHUB_DESTROY), print the counts,
# one line per change (never a value) and the policy result. A policy hit exits 3 before anything is applied.
# Otherwise it asks for the word `apply` (`destroy` when the plan deletes anything) and applies only the saved plan
# file on exactly that word; any other answer exits 0 and applies nothing. After an apply a second, read-only plan
# (the same inputs, `-detailed-exitcode`) must show no changes, else the run exits 1 (the after-check: one more state
# read and GitHub reads, about as long as the first plan). A banner (organization, repositories, revision, time,
# command), one step per phase and a result table go to stderr. The answer is read from /dev/tty only: with no
# terminal it exits 2 before init.
# The plan files are removed on exit. No token or ID is printed.
#
# stdout: for people (the plan, the policy result and the outcome; messages, warnings and errors go to stderr)
#
# standard S31: GITHUB_TOKEN is checked by hand, not with need_env: the message adds where the token comes from (exit 2
#   as need_env).
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${here}/lib/common.sh"
lib_init

usage() { usage_from_header "${BASH_SOURCE[0]}"; }
allow_github_destroy=false
all_args=("$@") # the banner shows the command as typed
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
  --allow-destroy) allow_github_destroy=true ;;
  '') ;;
  *) usage_error "unexpected argument: $1" ;;
esac

root="$(dirname "${here}")"
# The repositories this run manages: the keys of local.repositories in github/repositories.tf (no GitHub call).
repo_list="$(awk '/^  repositories = \{/{f=1;next} f&&/^  \}/{f=0} f&&/^    [^ #].* = \{$/{print $1}' "${root}/github/repositories.tf" 2>/dev/null | sed -e 's/^"//' -e 's/"$//' -e 's/^(local.pages_repo)$/<org>.github.io/')" || repo_list=''
repo_count="$(grep -c . <<<"${repo_list}")" || repo_count=0
repo_names="$(paste -sd, - <<<"${repo_list}" | sed 's/,/, /g')"
run_banner "github-apply: $(org_default), ${repo_count} repositories" ${all_args[@]+"${all_args[@]}"}
info "repositories: ${repo_names:-none found in github/repositories.tf}"
step "inputs"
[[ -n "${GITHUB_TOKEN:-}" ]] || die "GITHUB_TOKEN is not set: export a short-lived, fine-grained write token limited to the organization (see github/README.md)" 2
# The confirmation comes from the terminal only, so a pipe cannot answer it; check before init touches the backend.
{ : </dev/tty; } 2>/dev/null || die "Not applied: no terminal. Run \`make github-apply\` in a terminal." 2
work="$(mktemp -d "${TMPDIR:-/tmp}/github-apply.XXXXXX")"
cleanup_add "${work}"
export GH_TOKEN="${GITHUB_TOKEN}"
for v in INFRA_ALLOW_DESTROY INFRA_ALLOW_GITHUB_DESTROY INFRA_ALLOW_PRIVILEGED_IAM INFRA_ALLOW_IDENTITY_CHANGE; do export "${v}=false"; done
export INFRA_ALLOW_GITHUB_DESTROY="${allow_github_destroy}"

# The private inputs: the CI script writes TF_VAR_* lines to $GITHUB_ENV; read them back without printing.
GITHUB_ENV="${work}/env" run_read "${here}/ci-github-inputs.sh" >/dev/null
while IFS='=' read -r k v; do export "${k}=${v}"; done <"${work}/env"

pass "inputs: token set, terminal found, private inputs derived"

step "init"
"${here}/github-import-ids.sh" >/dev/null
tofu -chdir="${root}/github" init -no-color -input=false >/dev/null
pass "init: import blocks written and validated, backend initialized"

step "plan"
run_read tofu -chdir="${root}/github" plan -no-color -input=false -out="${work}/plan" >/dev/null
run_read tofu -chdir="${root}/github" show -no-color -json "${work}/plan" >"${work}/plan.json"

# Counts (plus ", N to move" only when a moved block applies) and one line per move and per change: addresses, actions and the dotted paths of changed attributes (at most 8), or a note
# that only sensitivity markers differ; never a value. (The same lines go to plan.txt; its first line is the count line for the step table.)
jq -r '
  def imp: .change.importing != null;
  def act: .change.actions;
  [(.resource_changes // [])[]] as $c
  | def mv: .previous_address != null and .previous_address != .address;
  def n(f): [$c[] | select(f)] | length;
  "Plan: \(n(imp)) to import, \(n(act == ["create"])) to add, \(n(act == ["update"])) to change, \(n(act == ["delete"])) to destroy, \(n(act == ["delete", "create"] or act == ["create", "delete"])) to replace\(n(mv) as $m | if $m > 0 then ", \($m) to move" else "" end).",
  ($c[] | select(mv) | "move \(.previous_address) -> \(.address)"),
  ($c[] | select((act != ["no-op"] and act != ["read"]) or imp)
    | (act | if . == ["create"] then "create" elif . == ["update"] then "update" elif . == ["delete"] then "delete"
        elif . == ["delete", "create"] or . == ["create", "delete"] then "replace" else "" end) as $a
    | (if imp then (if $a == "" then "import" else "import+\($a)" end) else $a end) as $label
    | ((.change.before // {}) as $b | (.change.after // {}) as $f | (.change.after_unknown // {}) as $u
        | def leaves: [path(.. | select((type != "object" and type != "array") or length == 0))];
          ((($b | leaves) + ($f | leaves)) | unique | map(select(. as $p | ($b | getpath($p)) != ($f | getpath($p))))) as $d
        | ($d | map(map(tostring) | join(".")))
          + [$u | to_entries[] | select(.value == true) | .key] | unique) as $k
    | (.change.before_sensitive != .change.after_sensitive) as $sens
    | "\($label) \(.address)" + (if ($label | endswith("update")) then
        (if ($k | length) > 0 then " (changed: \($k[:8] | join(", "))" + (if ($k | length) > 8 then ", +\($k | length - 8) more" else "" end) + ")"
         elif $sens then " (sensitivity only: same values)" else "" end)
      else "" end))
' "${work}/plan.json" | tee "${work}/plan.txt"

if [[ "${GITHUB_APPLY_SHOW_FULL:-}" == 1 ]]; then
  echo "The full plan below holds IDs; keep it on this screen and do not paste it anywhere."
  run_read tofu -chdir="${root}/github" show -no-color "${work}/plan"
fi

code=0
run_read "${here}/ci-plan-policy.sh" "${work}/plan.json" "${work}/policy.md" >/dev/null || code=$?
if [[ "${code}" -eq 1 ]]; then # no summary file is written on this path
  die "the policy check failed (unreadable plan JSON); nothing was applied"
fi
cat "${work}/policy.md"
if [[ "${code}" -ne 0 ]]; then
  echo "Policy: hit; nothing was applied."
  # Only a github-destroy hit can be let through, and only by the flag: never suggest it for another guard.
  if [[ "${allow_github_destroy}" == false ]] && grep -q -e "- github-destroy:" "${work}/policy.md"; then
    echo "A planned destroy needs --allow-destroy: scripts/github-apply.sh --allow-destroy (docs/operations/setup/github-settings-and-export.md#apply-and-check-the-settings-as-code)."
  fi
  exit "${code}"
fi
echo "Policy: no hits."
pass "plan: $(head -n1 "${work}/plan.txt" | tr -d '.'); policy: no hits"

step "confirm"
# confirm_word dies on a wrong answer; a subshell keeps that to "Not applied." and exit 0 (the library's message is the reason, on stderr).
declined=0
word=apply
deletes="$(jq '[(.resource_changes // [])[] | select(.change.actions | index("delete"))] | length' "${work}/plan.json")"
if [[ "${deletes}" -gt 0 ]]; then
  word=destroy
  echo "This plan destroys ${deletes} GitHub objects (listed above)."
fi
(confirm_word "${word}") || declined=1
echo # the line break after the answer, on stdout as before
if [[ "${declined}" -ne 0 ]]; then
  echo "Not applied."
  summary
  exit 0
fi
pass "confirm: ${word} typed"

step "apply"
tofu -chdir="${root}/github" apply -no-color -input=false "${work}/plan" >/dev/null
echo "Applied."
pass "apply: the saved plan applied"

# S61: the apply is checked, not trusted. A second read-only plan with the same inputs must show no changes: 0 clean, 2 changes left, 1 or a timeout a failed check.
step "after-check"
rc=0
retry --attempts 1 --timeout 900 -- tofu -chdir="${root}/github" plan -no-color -input=false -lock=false -detailed-exitcode >"${work}/after.txt" || rc=$?
case "${rc}" in
  0) pass "after-check: no changes" ;;
  2)
    plan_line="$(grep -m1 '^Plan: ' "${work}/after.txt" || true)"
    add="$(grep -oE '[0-9]+ to add' <<<"${plan_line}" | cut -d' ' -f1)"
    chg="$(grep -oE '[0-9]+ to change' <<<"${plan_line}" | cut -d' ' -f1)"
    del="$(grep -oE '[0-9]+ to destroy' <<<"${plan_line}" | cut -d' ' -f1)"
    fail "after-check: the apply left changes: ${add:-?} to add, ${chg:-?} to change, ${del:-?} to destroy"
    info "Run the plan again (scripts/github-apply.sh, answer anything but apply) and read its change lines; see docs/operations/troubleshooting.md, 'the apply left changes'."
    ;;
  124 | 137) fail "after-check: the plan failed (timed out after 900s); the apply itself finished" ;;
  *) fail "after-check: the plan failed (exit ${rc}); the apply itself finished" ;;
esac
summary
