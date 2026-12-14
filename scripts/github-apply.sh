#!/usr/bin/env bash
# The owner's local apply of the github/ root, behind the same policy guard CI uses on plans.
#
# Usage: GITHUB_TOKEN=<a short-lived, fine-grained write token limited to the organization; see github/README.md> scripts/github-apply.sh [--allow-destroy]   (or: make github-apply)
# Also needs the state inputs as TF_VAR_state_bucket and TF_VAR_state_kms_key_id (or github/*.local.tfvars) and your
# own cloud login for the state. Steps: derive the private inputs (scripts/ci-github-inputs.sh, masked and never
# printed), generate the import blocks, init, plan to a temporary file, run scripts/ci-plan-policy.sh on the plan JSON
# (every ALLOW_* false; --allow-destroy sets only ALLOW_GITHUB_DESTROY), print the counts, one line per change (never a value) and the policy result. A policy hit exits 3 before anything is applied.
# Otherwise it asks for the word `apply` (`destroy` when the plan deletes anything) and applies only the saved plan file on exactly that word;
# any other answer exits 0 and applies nothing. The answer is read from /dev/tty only: with no terminal it exits 2 before init. The plan files are removed on exit. No token or ID is printed.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${here}/lib/common.sh"
lib_init

usage() { echo "Usage: GITHUB_TOKEN=<fine-grained write token> scripts/github-apply.sh [--allow-destroy]   (or: make github-apply); --allow-destroy lets a planned delete of GitHub objects through; -h prints this"; }
allow_github_destroy=false
case "${1:-}" in
  -h | --help) usage && exit 0 ;;
  --allow-destroy) allow_github_destroy=true ;;
  '') ;;
  *) usage_error "unexpected argument: $1" ;;
esac

[[ -n "${GITHUB_TOKEN:-}" ]] || die "GITHUB_TOKEN is not set: export a short-lived, fine-grained write token limited to the organization (see github/README.md)" 2
# The confirmation comes from the terminal only, so a pipe cannot answer it; check before init touches the backend.
{ : </dev/tty; } 2>/dev/null || die "Not applied: no terminal. Run \`make github-apply\` in a terminal." 2
root="$(dirname "${here}")"
work="$(mktemp -d "${TMPDIR:-/tmp}/github-apply.XXXXXX")"
cleanup_add "${work}"
export GH_TOKEN="${GITHUB_TOKEN}"
for v in ALLOW_DESTROY ALLOW_GITHUB_DESTROY ALLOW_PRIVILEGED_IAM ALLOW_IDENTITY_CHANGE; do export "${v}=false"; done
export ALLOW_GITHUB_DESTROY="${allow_github_destroy}"

# The private inputs: the CI script writes TF_VAR_* lines to $GITHUB_ENV; read them back without printing.
GITHUB_ENV="${work}/env" "${here}/ci-github-inputs.sh" >/dev/null
while IFS='=' read -r k v; do export "${k}=${v}"; done <"${work}/env"

"${here}/github-import-ids.sh" >/dev/null
tofu -chdir="${root}/github" init -no-color -input=false >/dev/null
tofu -chdir="${root}/github" plan -no-color -input=false -out="${work}/plan" >/dev/null
tofu -chdir="${root}/github" show -no-color -json "${work}/plan" >"${work}/plan.json"

# Counts (plus ", N to move" only when a moved block applies) and one line per move and per change: addresses, actions and the dotted paths of changed attributes (at most 8), or a note
# that only sensitivity markers differ; never a value.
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
' "${work}/plan.json"

if [[ "${GITHUB_APPLY_SHOW_FULL:-}" == 1 ]]; then
  echo "The full plan below holds IDs; keep it on this screen and do not paste it anywhere."
  tofu -chdir="${root}/github" show -no-color "${work}/plan"
fi

code=0
"${here}/ci-plan-policy.sh" "${work}/plan.json" "${work}/policy.md" >/dev/null || code=$?
if [[ "${code}" -eq 1 ]]; then # no summary file is written on this path
  die "the policy check failed (unreadable plan JSON); nothing was applied"
fi
cat "${work}/policy.md"
if [[ "${code}" -ne 0 ]]; then
  echo "Policy: hit; nothing was applied."
  # Only a github-destroy hit can be let through, and only by the flag: never suggest it for another guard.
  if [[ "${allow_github_destroy}" == false ]] && grep -q -e "- github-destroy:" "${work}/policy.md"; then
    echo "A planned destroy needs --allow-destroy: scripts/github-apply.sh --allow-destroy (docs/operations/github-settings.md)."
  fi
  exit "${code}"
fi
echo "Policy: no hits."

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
  exit 0
fi
tofu -chdir="${root}/github" apply -no-color -input=false "${work}/plan" >/dev/null
echo "Applied."
