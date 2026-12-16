#!/usr/bin/env bash
# The IaC security scan as a strict gate: checkov over every OpenTofu file, tests excluded.
#
# Usage: scripts/policy.sh [-v|--verbose] check     (make policy-check, V=1 make policy-check)
#        scripts/policy.sh -h | --help              (this text on stdout, exit 0)
#   -v, --verbose  print each checkov call as a masked ▷ line on stderr (INFRA_VERBOSE=1)
# Env: GITHUB_STEP_SUMMARY (the file the numbers-only table is appended to; none when unset), INFRA_VERBOSE,
# INFRA_ASCII, INFRA_SCRIPT (the name shown), NO_COLOR, TERM, GITHUB_ACTIONS (the library's, see scripts/lib/common.sh).
# Exit codes: 0 no failed check and no unparsed file; 1 a failed check, a file checkov could not parse, a scan that did
# not complete, or no JSON result; 2 misuse (anything but the one argument check); 127 checkov or jq missing;
# 129, 130, 143 stopped by HUP, INT or TERM.
#
# Run from the repository root. Fails on any failed check AND on any file checkov could not parse (checkov itself only
# warns on those, so a real .tf file could silently escape scanning). Appends a numbers-only table to
# GITHUB_STEP_SUMMARY. Needs: checkov, jq.
# stdout: data (the one `checkov <version>: Passed checks: ...` line); messages and the failure lists go to stderr.
#
# standard S03: a checker: it collects its verdicts (failed checks, unparsed files, a scan that did not complete) and
#   exits once at the end instead of stopping at the first failure; -Eeuo pipefail is still set.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${here}/lib/common.sh"
lib_init

usage() { usage_from_header "${BASH_SOURCE[0]}"; }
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
esac
[[ "${1:-}" == check && $# -eq 1 ]] || usage_error "expected exactly one argument, check (got: ${*:-none})"
need_cmd checkov jq

# Skipped: .tools, any directory named exactly tests (no infrastructure module may be named tests), .tftest.hcl.
# Slash-delimited and without alternation: a (^|/) group makes checkov print FutureWarnings.
SKIP=(--skip-path '/\.tools/' --skip-path '/tests/' --skip-path '\.tftest\.hcl$')
ARGS=(-d . --framework terraform --compact --skip-download "${SKIP[@]}")
OUT="$(mktemp)"
cleanup_add "${OUT}"

# checkov exits non-zero on failed checks; the counts decide below, but a non-zero exit with clean counts
# (a crash after the output) or unreadable JSON is a failure too.
ck_rc=0
run_read checkov "${ARGS[@]}" --quiet -o json >"${OUT}" || ck_rc=$?
JQ_ONE='if type == "array" then .[0] else . end'
read -r PASSED FAILED SKIPPED PARSE VERSION < <(jq -r "${JQ_ONE} | .summary | [.passed // 0, .failed // 0, .skipped // 0, .parsing_errors // 0, .checkov_version // \"unknown\"] | @tsv" "${OUT}") ||
  die "checkov gave no JSON result"

echo "checkov ${VERSION}: Passed checks: ${PASSED}, Failed checks: ${FAILED}, Skipped checks: ${SKIPPED}, Parsing errors: ${PARSE}"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### IaC security scan (checkov)"
    echo "| version | passed | failed | skipped | parsing errors |"
    echo "| --- | --- | --- | --- | --- |"
    echo "| ${VERSION} | ${PASSED} | ${FAILED} | ${SKIPPED} | ${PARSE} |"
  } >>"${GITHUB_STEP_SUMMARY}"
fi

rc=0
if ((ck_rc != 0 && FAILED == 0 && PARSE == 0)); then
  err "checkov exited ${ck_rc} with no failed checks and no parsing errors: the scan did not complete"
  rc=1
fi
if ((FAILED > 0)); then
  err "failed checks:"
  jq -r "${JQ_ONE} | .results.failed_checks[]? | \"  \(.check_id) \(.resource) \(.file_path)\"" "${OUT}" >&2
  rc=1
fi
if ((PARSE > 0)); then
  err "files checkov could not parse:"
  run_read env LOG_LEVEL=DEBUG checkov "${ARGS[@]}" --quiet 2>&1 | sed -n 's/.*failed while parsing file //p' | sort -u | sed 's/^/  /' >&2 || true
  rc=1
fi
exit "${rc}"
