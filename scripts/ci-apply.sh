#!/usr/bin/env bash
# Apply the approved, encrypted plan in CI, then verify it, without ever printing the apply or plan output.
#
# Usage: scripts/ci-apply.sh <plan-file> <expected-sha256> <summary-file>
#        scripts/ci-apply.sh -h | --help   (usage on stdout, exit 0)
# Env: INFRA_PLAN_DIR (the env root, already initialised); INFRA_MASK_JSON (redaction::mask_json in scripts/lib/redaction.sh, run
# before anything else: ::add-mask:: lasts only for its job, so this job registers the leaves itself).
#
# The plan file and the summary file must be absolute paths; the digest is 64 lowercase hex characters.
# Exit codes: 4 no plan, a symlinked plan, a malformed or wrong digest, or a plan that is not encrypted (tofu never
# runs); 5 the apply or the verify plan failed; 6 the apply finished but the verify plan shows changes;
# 0 applied, and the verify plan reports "No changes". 1 is a usage error or invalid INFRA_MASK_JSON.
# A stale saved plan (OpenTofu's "Error: Saved plan is stale") exits 5 with "stale: re-run the workflow" first.
# The plan is copied (never through a symlink) into a private temporary directory (mode 700), and only that copy is
# hashed, checked and applied. All tofu output goes to a file there too. The directory, and the original plan file
# once it is known to be a regular file, are deleted on every exit, signals included.
# The log gets one count line; the summary the counts and the verify result (the changed addresses, through
# safe_addr, in a fenced text block). On a failure, only redaction::error_clauses (scripts/lib/redaction.sh) are printed.
# Also read: TF_VAR_*, REDACT_*, RUNNER_TEMP. Calls scripts/ci-plan-encrypted.sh.
#
# stdout: for people (the one count line, the verify notes and ::error:: lines of the public log; the summary file holds
#   the rest)
#
# standard S24, S31: the missing arguments come from ${1:?}, which exits 1 with bash's own message, not need_env's
#   exit 2 (frozen: the I1 goldens pin it).
# standard S50, S51: the script sets its own EXIT, HUP, INT and TERM traps (exit 129, 130, 143) and has no ERR
#   trap; failures go through refuse() (exit 4) and fail() (exit 5).
# standard S55: the exit table above is the frozen one (C07: apply.yml tests it); there is no need_cmd, so a
#   missing tofu exits 5 ("tofu apply failed"), not 127.
set -Eeuo pipefail

case "${1:-}" in
  -h | --help)
    cat <<'EOF_USAGE'
Usage: scripts/ci-apply.sh <plan-file> <expected-sha256> <summary-file>
Applies the approved, encrypted plan, then verifies it with a second plan; prints one count line only.
<plan-file> and <summary-file> are absolute paths; the digest is 64 lowercase hex characters.
Env: INFRA_PLAN_DIR (required: the initialised env root), INFRA_MASK_JSON, TF_VAR_*, REDACT_*, RUNNER_TEMP.
Exit: 0 applied and verified; 1 usage error or invalid INFRA_MASK_JSON; 4 refused (no plan, symlink, bad or wrong
digest, not encrypted); 5 apply or verify plan failed; 6 verify plan shows changes.
EOF_USAGE
    exit 0
    ;;
esac

work=""
owned=""
trap '[[ -z "$work" ]] || rm -rf "$work"; [[ -z "$owned" ]] || rm -f "$plan"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

usage="usage: ci-apply.sh <plan-file> <expected-sha256> <summary-file>"
plan="${1:?${usage}}"
want="${2:?${usage}}"
summary="${3:?${usage}}"
dir="${INFRA_PLAN_DIR:?INFRA_PLAN_DIR must name the env root}"
for f in "${plan}" "${summary}"; do
  [[ "${f}" == /* ]] || {
    echo "::error::the plan file and the summary file must be absolute paths"
    exit 1
  }
done

here="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source-path=SCRIPTDIR source=lib/redaction.sh
. "${here}/lib/redaction.sh"
redaction::mask_json

# refuse <message>: the log gets it as an ::error:: annotation; the summary (and so the issue) the plain message.
refuse() {
  echo "::error::$1"
  printf '%s\n' "$1" >"${summary}"
  exit 4
}

[[ ! -L "${plan}" ]] || refuse "the plan file is a symlink"
[[ -f "${plan}" ]] || refuse "no plan: re-run the workflow"
owned=1
work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-apply.XXXXXX")"
chmod 700 "${work}"
log="${work}/tofu.log"
copy="${work}/plan"
: >"${log}"
cp -P -- "${plan}" "${copy}"
[[ -f "${copy}" && ! -L "${copy}" ]] || refuse "the plan file is a symlink"
[[ "${want}" =~ ^[0-9a-f]{64}$ ]] || refuse "the expected digest is not 64 lowercase hex characters"
[[ "$(sha256sum "${copy}" | cut -d' ' -f1)" == "${want}" ]] || refuse "the plan digest does not match"
"${here}/ci-plan-encrypted.sh" "${copy}" || {
  printf 'the plan file is not an OpenTofu encrypted plan\n' >"${summary}"
  exit 4
}

fail() {
  local e
  e="$(redaction::error_clauses <"${log}" || true)"
  if grep -qx 'Error: Saved plan is stale' <<<"${e}"; then set -- "stale: re-run the workflow (the state changed after the plan; nothing was applied)"; fi
  echo "::error::$1; the full log is not published, only its error clauses follow"
  [[ -z "${e}" ]] || printf '%s\n' "${e}"
  {
    [[ -z "${counts:-}" ]] || printf '%s\n\n' "${counts}"
    printf '%s\n\n```text\n' "$1"
    [[ -z "${e}" ]] || printf '%s\n' "${e}"
    printf '```\n'
  } >"${summary}"
  exit 5
}

tofu -chdir="${dir}" apply -input=false -no-color -lock-timeout=5m "${copy}" >"${log}" 2>&1 || fail "tofu apply failed"

line="$(grep -E '^Apply complete! Resources: ' "${log}" | tail -n 1 || true)"
n() { if [[ "${line}" =~ ([0-9]+)\ $1 ]]; then echo "${BASH_REMATCH[1]}"; else echo "?"; fi; }
counts="Apply: $(n added) added, $(n changed) changed, $(n destroyed) destroyed."
echo "${counts}"

code=0
tofu -chdir="${dir}" plan -input=false -no-color -detailed-exitcode -lock-timeout=5m >"${log}" 2>&1 || code=$?
case "${code}" in
  0)
    printf '%s\n\nVerify: No changes.\n' "${counts}" >"${summary}"
    exit 0
    ;;
  2)
    echo "::error::apply left changes"
    addrs="$(sed -nE -e 's/^  # (.+) is tainted, so must be replaced$/\1/p' -e t \
      -e 's/^  # (.+) (will be|must be|has moved to) .*/\1/p' "${log}" | jq -Rr "${REDACTION_SAFE_ADDR_JQ}"'"- \(safe_addr)"' | redaction::redact)"
    {
      printf '%s\n\n' "${counts}"
      if [[ -n "${addrs}" ]]; then
        printf 'Verify: apply left changes.\n\n%s\n%s\n%s\n' '```text' "${addrs}" '```'
      elif grep -q '^Changes to Outputs:' "${log}"; then
        echo "Verify: output values changed only"
      else
        echo "Verify: changes found; no resource address parsed"
      fi
    } >"${summary}"
    exit 6
    ;;
  *) fail "tofu verify plan failed" ;;
esac
