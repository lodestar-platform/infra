#!/usr/bin/env bash
# Plan envs/apps in CI without ever printing the plan.
#
# Usage: scripts/ci-plan.sh <summary-file>
#        scripts/ci-plan.sh -h | --help   (usage on stdout, exit 0)
#
# Reads the OpenTofu variables from the TF_VAR_* environment (the workflow maps repository secrets to
# them, so GitHub masks every value). Runs init and `plan -lock=false -detailed-exitcode -out`, with all
# tofu output going to a runner-local log. The summary is built from `tofu show -json` with jq and holds
# only the counts (imports, moves and output changes included) and, per changed or imported resource, per move
# ("<from> → <to>: move") and per changed output ("output <name>: <action>"), its address or name and actions: never an
# attribute or output value.
# On a failure it prints only the clause of each log line that starts with "Error: " (at most 20; redaction::error_clauses in
# scripts/lib/redaction.sh), after replacing every TF_VAR_* value (except region and zone) and every REDACT_* value
# with *** by literal match. GitHub masks
# only a whole registered value, so a line is never cut; the redaction is a second layer.
# The workflow sets REDACT_WIF_PROVIDER and REDACT_SA from the CI identity secrets.
# The plan file and the log live in a temporary directory that is removed on exit and never uploaded.
# The summary is redacted the same way (addresses can carry values as keys, and issue bodies are not masked), and
# its addresses pass through safe_addr (scripts/lib/redaction.sh) inside a fenced text block.
# Writes `exitcode=0` (no changes) or `exitcode=2` (changes) to $GITHUB_OUTPUT.
# Structured inputs: INFRA_MASK_JSON names environment variables (space-separated) that hold JSON, such as
# TF_VAR_services. Before any tofu command (redaction::mask_json, scripts/lib/redaction.sh), every string and number leaf in
# them, and the owner and the repo of every leaf shaped <owner>/<repo>, is registered with ::add-mask:: and exported as REDACT_LEAF_<n> for the literal
# redaction (longest first). The value is read from the environment and never echoed; a parse failure prints no value.
# Keeping the plan: with INFRA_PLAN_OUT set, the plan file is written there (and not removed on exit), and with
# INFRA_PLAN_JSON set, `tofu show -json` is written there; the caller deletes both.
# Env: INFRA_PLAN_DIR (default envs/apps), INFRA_MASK_JSON (default none), INFRA_PLAN_OUT and INFRA_PLAN_JSON (default: the
# temporary directory). Also read: TF_VAR_*, REDACT_*, RUNNER_TEMP, GITHUB_OUTPUT.
# Exit codes: 0 planned (GITHUB_OUTPUT exitcode=0 or 2); 1 any failure (init, plan or show failed, a relative
# INFRA_PLAN_OUT or INFRA_PLAN_JSON, invalid INFRA_MASK_JSON, a missing argument).
#
# stdout: for people (::error:: lines and the error clauses on a failure; the summary goes to a file)
#
# standard S24, S31: the missing <summary-file> argument comes from ${1:?}, which exits 1 with bash's own message,
#   not need_env's exit 2 (frozen: the I1 goldens pin it).
# standard S50, S51: the script sets its own EXIT trap and has no ERR trap; every failure goes through fail().
# standard S55: the exit table above is the frozen one (C07); there is no need_cmd, so a missing tofu fails
#   init with exit 1, not 127.
set -Eeuo pipefail

case "${1:-}" in
  -h | --help)
    cat <<'EOF_USAGE'
Usage: scripts/ci-plan.sh <summary-file>
Plans INFRA_PLAN_DIR (default envs/apps) without printing the plan; writes the redacted summary to <summary-file>
and exitcode=0 (no changes) or exitcode=2 (changes) to $GITHUB_OUTPUT.
Env: INFRA_PLAN_DIR, INFRA_MASK_JSON, INFRA_PLAN_OUT, INFRA_PLAN_JSON (the last two absolute), TF_VAR_*, REDACT_*.
Exit: 0 planned; 1 failure.
EOF_USAGE
    exit 0
    ;;
esac

summary="${1:?usage: ci-plan.sh <summary-file>}"
dir="${INFRA_PLAN_DIR:-envs/apps}"
work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-plan.XXXXXX")"
trap 'rm -rf "$work"' EXIT
log="${work}/tofu.log"
plan="${INFRA_PLAN_OUT:-${work}/plan}"
json="${INFRA_PLAN_JSON:-${work}/plan.json}"
for f in "${plan}" "${json}"; do
  [[ "${f}" == /* ]] || {
    echo "::error::INFRA_PLAN_OUT and INFRA_PLAN_JSON must be absolute paths"
    exit 1
  }
done

# shellcheck source-path=SCRIPTDIR source=lib/redaction.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/redaction.sh"
redaction::mask_json

fail() {
  echo "::error::$1; the full log is not published, only its error lines follow"
  redaction::error_clauses <"${log}" || true
  exit 1
}

tofu -chdir="${dir}" init -no-color -input=false >"${log}" 2>&1 || fail "tofu init failed"

code=0
tofu -chdir="${dir}" plan -no-color -lock=false -input=false -detailed-exitcode -out="${plan}" >>"${log}" 2>&1 || code=$?
if [[ "${code}" -ne 0 && "${code}" -ne 2 ]]; then fail "tofu plan failed"; fi

tofu -chdir="${dir}" show -no-color -json "${plan}" >"${json}" 2>>"${log}" || fail "tofu show failed"

# A ruleset update whose only difference is its bypass list, with none visible before, is hidden: GitHub returns
# bypass_actors only to callers with write access, so the read-only App always plans to add it. It is listed apart and
# does not count as a change (nor does it make the exit code 2); the owner's token and applies enforce the list.
# shellcheck disable=SC2016
jq_defs="${REDACTION_SAFE_ADDR_JQ}"'
  def imp: .change.importing != null;
  def hidden: (.type == "github_repository_ruleset" or .type == "github_organization_ruleset")
    and .change.actions == ["update"] and (imp | not)
    and ((.change.before // {}) as $b | (.change.after // {}) as $f | (.change.after_unknown // {}) as $u
      | (([($b | keys[]), ($f | keys[])] | unique | map(select($b[.] != $f[.])))
          + [$u | to_entries[] | select(.value == true) | .key] | unique) == ["bypass_actors"])
    and ((.change.before.bypass_actors // []) | length == 0);
  def moved: (.previous_address // null) as $p | $p != null and $p != .address;
  def lbl: if hidden then "bypass actors not visible to the read-only App" else
    (.change.actions | join(", ")) as $a
    | if imp then (if $a == "no-op" then "import" else "import+\($a)" end) else $a end end;
'
# shellcheck disable=SC2016
jq_summary='
  [(.resource_changes // [])[] | select(imp or (.change.actions | . != ["no-op"] and . != ["read"]))] as $c
  | [(.resource_changes // [])[] | select(moved and (hidden | not))] as $m
  | [(.output_changes // {}) | to_entries[] | select(.value.actions != ["no-op"])] as $o
  | def n(f): [$c[] | select(f)] | length;
  n(hidden) as $h
  | "Plan: \(n(imp)) to import, \(n(.change.actions == ["create"])) to add, \(n(.change.actions == ["update"] and (hidden | not))) to change, \(n(.change.actions == ["delete"])) to destroy, \(n(.change.actions == ["delete", "create"] or .change.actions == ["create", "delete"])) to replace"
    + (if ($m | length) > 0 then ", \($m | length) to move" else "" end)
    + (if ($o | length) > 0 then ", \($o | length) output changes" else "" end) + "."
    + (if $h > 0 then " (\($h) ruleset bypass list(s) not visible to the read-only App)" else "" end),
  "",
  (if ($c | length) + ($m | length) + ($o | length) == 0 then "No changes."
   else "```text", ($c[] | "- \(.address | safe_addr): \(lbl)"),
     ($m[] | "- \(.previous_address | safe_addr) → \(.address | safe_addr): move"),
     ($o[] | "- output \(.key | safe_addr): \(.value.actions | join(", "))"), "```" end)
'
jq -r "${jq_defs}${jq_summary}" "${json}" | redaction::redact >"${summary}"

# The effective exit code: 2 (changes) only when something other than a hidden bypass list changed: a resource change,
# an import, a move (previous_address differs from address) or an output change (output_changes, values never read).
if [[ "${code}" -eq 2 ]]; then
  jq -e "${jq_defs}"'
    [(.resource_changes // [])[] | select(hidden | not) | select(moved or imp or (.change.actions | . != ["no-op"] and . != ["read"]))] as $r
    | [(.output_changes // {})[] | select(.actions != ["no-op"])] as $o | ($r | length) + ($o | length) == 0' "${json}" >/dev/null && code=0
fi

echo "exitcode=${code}" >>"${GITHUB_OUTPUT:-/dev/null}"
