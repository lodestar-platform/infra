#!/usr/bin/env bash
# The owner's local apply of the github/ root, behind the same policy guard CI uses on plans.
#
# Usage: GITHUB_TOKEN=<a short-lived, fine-grained write token limited to the organization; see github/README.md> scripts/github-apply.sh   (or: make github-apply)
# Also needs the state inputs as TF_VAR_state_bucket and TF_VAR_state_kms_key_id (or github/*.local.tfvars) and your
# own cloud login for the state. Steps: derive the private inputs (scripts/ci-github-inputs.sh, masked and never
# printed), generate the import blocks, init, plan to a temporary file, run scripts/ci-plan-policy.sh on the plan JSON
# (every ALLOW_* false), print the counts, one line per change (never a value) and the policy result. A policy hit exits 3 before anything is applied.
# Otherwise it asks `Type apply to apply this plan:` and applies only the saved plan file on exactly `apply`;
# any other answer exits 0 and applies nothing. The answer is read from /dev/tty only: with no terminal it exits 2 before init. The plan files are removed on exit. No token or ID is printed.
set -Eeuo pipefail

: "${GITHUB_TOKEN:?export GITHUB_TOKEN (a short-lived, fine-grained write token limited to the organization; see github/README.md) first}"
# The confirmation comes from the terminal only, so a pipe cannot answer it; check before init touches the backend.
if ! { : </dev/tty; } 2>/dev/null; then
  echo "✗ Not applied: no terminal. Run \`make github-apply\` in a terminal." >&2
  exit 2
fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "${here}")"
work="$(mktemp -d "${TMPDIR:-/tmp}/github-apply.XXXXXX")"
trap 'rm -rf "$work"' EXIT
export GH_TOKEN="${GITHUB_TOKEN}"
for v in ALLOW_DESTROY ALLOW_GITHUB_DESTROY ALLOW_PRIVILEGED_IAM ALLOW_IDENTITY_CHANGE; do export "${v}=false"; done

# The private inputs: the CI script writes TF_VAR_* lines to $GITHUB_ENV; read them back without printing.
GITHUB_ENV="${work}/env" "${here}/ci-github-inputs.sh" >/dev/null
while IFS='=' read -r k v; do export "${k}=${v}"; done <"${work}/env"

"${here}/github-import-ids.sh" >/dev/null
tofu -chdir="${root}/github" init -no-color -input=false >/dev/null
tofu -chdir="${root}/github" plan -no-color -input=false -out="${work}/plan" >/dev/null
tofu -chdir="${root}/github" show -no-color -json "${work}/plan" >"${work}/plan.json"

# Counts and one line per change: addresses, actions and the dotted paths of changed attributes (at most 8), or a note
# that only sensitivity markers differ; never a value.
jq -r '
  def imp: .change.importing != null;
  def act: .change.actions;
  [(.resource_changes // [])[]] as $c
  | def n(f): [$c[] | select(f)] | length;
  "Plan: \(n(imp)) to import, \(n(act == ["create"])) to add, \(n(act == ["update"])) to change, \(n(act == ["delete"])) to destroy, \(n(act == ["delete", "create"] or act == ["create", "delete"])) to replace.",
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
  echo "✗ the policy check failed (unreadable plan JSON); nothing was applied" >&2
  exit 1
fi
cat "${work}/policy.md"
if [[ "${code}" -ne 0 ]]; then
  echo "Policy: hit; nothing was applied."
  exit "${code}"
fi
echo "Policy: no hits."

# confirm_word <prompt> <word>: asks on the terminal, never stdin; succeeds only when the answer is exactly <word>.
confirm_word() {
  local answer=""
  printf '%s' "$1"
  read -r answer </dev/tty || answer=""
  echo
  [[ "${answer}" == "$2" ]]
}
if ! confirm_word "Type apply to apply this plan: " apply; then
  echo "Not applied."
  exit 0
fi
tofu -chdir="${root}/github" apply -no-color -input=false "${work}/plan" >/dev/null
echo "Applied."
