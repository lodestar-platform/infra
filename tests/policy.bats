#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031 # bats runs each @test in its own subshell, so an export is per test by design
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/policy.sh against a stub checkov: it must fail on failed checks, parsing errors and a crash.
#   CK_JSON  the JSON the stub prints; with LOG_LEVEL=DEBUG it instead names an unparsed file
#   CK_RC    the stub's exit code (default 1, as checkov exits when it has findings)

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../scripts/policy.sh"
  D="${BATS_TEST_TMPDIR}"
  mkdir -p "${D}/bin"
  cat > "${D}/bin/checkov" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CK_LOG"
if [[ "${LOG_LEVEL:-}" == DEBUG ]]; then echo "[DEBUG]  failed while parsing file /x/modules/m/main.tf"; exit 0; fi
echo "$CK_JSON"
exit "${CK_RC:-1}"
STUB
  chmod +x "${D}/bin/checkov"
  export CK_LOG="${D}/ck.log" PATH="${D}/bin:${PATH}"
  unset GITHUB_STEP_SUMMARY
  # CI sets GITHUB_ACTIONS=true, which makes the library print ::error:: annotations instead of the terminal form these tests pin;
  # the annotation test sets it itself.
  unset GITHUB_ACTIONS
}

json() { printf '{"check_type":"terraform","results":{"failed_checks":%s},"summary":{"passed":5,"failed":%s,"skipped":1,"parsing_errors":%s,"checkov_version":"9.9.9"}}' "$3" "$1" "$2"; }

@test "0 failed and 0 parsing errors passes and prints the summary line" {
  CK_JSON="$(json 0 0 '[]')"
  export CK_JSON CK_RC=0
  run bash "${SCRIPT}" check
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Passed checks: 5, Failed checks: 0, Skipped checks: 1, Parsing errors: 0"* ]]
}

@test "a failed check fails and is named" {
  CK_JSON="$(json 1 0 '[{"check_id":"CKV_X_1","resource":"google_x.y","file_path":"/main.tf"}]')"
  export CK_JSON
  run bash "${SCRIPT}" check
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"CKV_X_1 google_x.y"* ]]
}

@test "a parsing error fails and names the file" {
  CK_JSON="$(json 0 1 '[]')"
  export CK_JSON
  run bash "${SCRIPT}" check
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"/x/modules/m/main.tf"* ]]
}

@test "a non-zero exit with clean 0/0 JSON fails" {
  CK_JSON="$(json 0 0 '[]')"
  export CK_JSON CK_RC=2
  run bash "${SCRIPT}" check
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"did not complete"* ]]
}

@test "missing or invalid JSON fails" {
  export CK_JSON="not json" CK_RC=0
  run bash "${SCRIPT}" check
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"no JSON result"* ]]
}

@test "a summary without parsing_errors still reads the other fields" {
  export CK_JSON='{"summary":{"passed":5,"failed":0,"skipped":1,"checkov_version":"9.9.9"}}' CK_RC=0
  run bash "${SCRIPT}" check
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Skipped checks: 1, Parsing errors: 0"* ]]
}

@test ".tools, tests directories and .tftest.hcl files are skipped, with exactly these arguments" {
  CK_JSON="$(json 0 0 '[]')"
  export CK_JSON CK_RC=0
  run bash "${SCRIPT}" check
  [ "${status}" -eq 0 ]
  grep -qF -- '--skip-path /\.tools/ --skip-path /tests/ --skip-path \.tftest\.hcl$' "${CK_LOG}"
}

@test "GITHUB_STEP_SUMMARY gets a numbers-only table" {
  CK_JSON="$(json 0 0 '[]')"
  export CK_JSON CK_RC=0 GITHUB_STEP_SUMMARY="${D}/sum.md"
  run bash "${SCRIPT}" check
  [ "${status}" -eq 0 ]
  grep -q '^| 9.9.9 | 5 | 0 | 1 | 0 |$' "${D}/sum.md"
}

# Data-stream characterization: the step summary text and the stdout line, byte for byte.
@test "step summary: exactly this heading and table, stdout line exactly as printed, exit 0" {
  CK_JSON="$(json 0 0 '[]')"
  export CK_JSON CK_RC=0 GITHUB_STEP_SUMMARY="${D}/sum.md"
  run --separate-stderr bash "${SCRIPT}" check
  [ "${status}" -eq 0 ]
  [ "${output}" = "checkov 9.9.9: Passed checks: 5, Failed checks: 0, Skipped checks: 1, Parsing errors: 0" ]
  [ -z "${stderr}" ]
  [ "$(cat "${D}/sum.md")" = "$(printf '%s\n' '### IaC security scan (checkov)' \
    '| version | passed | failed | skipped | parsing errors |' '| --- | --- | --- | --- | --- |' '| 9.9.9 | 5 | 0 | 1 | 0 |')" ]
}

@test "step summary on failure: written before the exit 1, counts only, no resource or file name in it" {
  CK_JSON="$(json 2 0 '[{"check_id":"CKV_X_1","resource":"SENTINEL-res","file_path":"/SENTINEL-file.tf"}]')"
  export CK_JSON GITHUB_STEP_SUMMARY="${D}/sum.md"
  run --separate-stderr bash "${SCRIPT}" check
  [ "${status}" -eq 1 ]
  [ "$(cat "${D}/sum.md")" = "$(printf '%s\n' '### IaC security scan (checkov)' \
    '| version | passed | failed | skipped | parsing errors |' '| --- | --- | --- | --- | --- |' '| 9.9.9 | 5 | 2 | 1 | 0 |')" ]
  [[ "${stderr}" == *"failed checks:"* ]]
  run ! grep -q SENTINEL "${D}/sum.md"
}

@test "step summary is appended, not replaced" {
  CK_JSON="$(json 0 0 '[]')"
  export CK_JSON CK_RC=0 GITHUB_STEP_SUMMARY="${D}/sum.md"
  echo "earlier step" > "${D}/sum.md"
  run bash "${SCRIPT}" check
  [ "$(head -1 "${D}/sum.md")" = "earlier step" ]
  [ "$(wc -l < "${D}/sum.md")" -eq 5 ]
}

@test "a missing or unknown verb prints the usage and exits 2" {
  run bash "${SCRIPT}"
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"usage: scripts/policy.sh [-v|--verbose] check"* ]]
  run bash "${SCRIPT}" bogus
  [ "${status}" -eq 2 ]
}

@test "-h and --help print the usage on stdout and exit 0" {
  run --separate-stderr bash "${SCRIPT}" -h
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"usage: scripts/policy.sh [-v|--verbose] check"* ]]
  [ -z "${stderr}" ]
  run bash "${SCRIPT}" --help
  [ "${status}" -eq 0 ]
  [ ! -e "${CK_LOG}" ]
}

@test "an unknown option or extra argument exits 2 with the usage on stderr" {
  run --separate-stderr bash "${SCRIPT}" --bogus
  [ "${status}" -eq 2 ]
  [ -z "${output}" ]
  [[ "${stderr}" == *"--bogus"* && "${stderr}" == *"usage: scripts/policy.sh [-v|--verbose] check"* ]]
  run bash "${SCRIPT}" check extra
  [ "${status}" -eq 2 ]
  [ ! -e "${CK_LOG}" ]
}

# a PATH with the basics but without the tool named $1
without() {
  mkdir -p "${D}/without-$1"
  local c
  for c in dirname basename mktemp rm cat sed sort date env checkov jq; do
    [ "${c}" = "$1" ] || ln -sf "$(command -v "${c}")" "${D}/without-$1/${c}"
  done
}

@test "a missing checkov or jq is exit 127 with the library's message" {
  without checkov
  run -127 --separate-stderr /usr/bin/env PATH="${D}/without-checkov" /usr/bin/bash "${SCRIPT}" check
  [ "${status}" -eq 127 ]
  [[ "${stderr}" == *"policy.sh: "*"checkov not found; run make tools"* ]]
  [ -z "${output}" ]
  without jq
  run -127 --separate-stderr /usr/bin/env PATH="${D}/without-jq" /usr/bin/bash "${SCRIPT}" check
  [ "${status}" -eq 127 ]
  [[ "${stderr}" == *"jq not found; run make tools"* ]]
  [ -z "${output}" ]
}

# The did-not-complete condition needs 0 failed and 0 parsing errors, so it never holds together with the other two:
# the most that can hold at once is failed checks plus parsing errors.
@test "failed checks and parsing errors at once give both messages and exit 1 (a checker collects verdicts)" {
  CK_JSON="$(json 1 1 '[{"check_id":"CKV_X_1","resource":"google_x.y","file_path":"/main.tf"}]')"
  export CK_JSON CK_RC=2
  run --separate-stderr bash "${SCRIPT}" check
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"failed checks:"* ]]
  [[ "${stderr}" == *"CKV_X_1 google_x.y /main.tf"* ]]
  [[ "${stderr}" == *"files checkov could not parse:"* ]]
  [[ "${stderr}" == *"/x/modules/m/main.tf"* ]]
  [[ "${stderr}" != *"did not complete"* ]]
}

@test "under GITHUB_ACTIONS a failure message is an annotation" {
  export CK_JSON="not json" CK_RC=0
  run --separate-stderr /usr/bin/env GITHUB_ACTIONS=true bash "${SCRIPT}" check
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"::error::policy.sh: checkov gave no JSON result"* ]]
  [[ "${stderr}" != *"✗"* ]]
  [ -z "${output}" ]
}

@test "under GITHUB_ACTIONS a failed check is an annotation too (the err path)" {
  CK_JSON="$(json 1 0 '[{"check_id":"CKV_X_1","resource":"google_x.y","file_path":"/main.tf"}]')"
  export CK_JSON
  run --separate-stderr /usr/bin/env GITHUB_ACTIONS=true bash "${SCRIPT}" check
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"::error::policy.sh: failed checks:"* ]]
  [[ "${stderr}" != *"✗ policy.sh: "* ]]
}

@test "static: sources the library, calls lib_init, no trap of its own" {
  f="${BATS_TEST_DIRNAME}/../scripts/policy.sh"
  grep -q 'source .*lib/common.sh' "${f}"
  grep -q '^lib_init$' "${f}"
  if grep -v '^ *#' "${f}" | grep -q 'trap '; then false; fi
}

@test "--verbose prints a ▷ line for each checkov read; without it none; stdout is identical" {
  CK_JSON="$(json 0 1 '[]')"
  export CK_JSON
  run --separate-stderr bash "${SCRIPT}" check
  plain="${output}"
  [[ "${stderr}" != *"▷"* ]]
  run --separate-stderr bash "${SCRIPT}" --verbose check
  [ "${output}" = "${plain}" ]
  [[ "${stderr}" == *"▷ checkov -d . --framework terraform"* ]]
  [[ "${stderr}" == *"▷ env LOG_LEVEL=DEBUG checkov"* ]]
  run --separate-stderr env INFRA_VERBOSE=1 bash "${SCRIPT}" check -v
  [[ "${stderr}" == *"▷ checkov "* ]]
}

@test "-h lists --verbose" {
  run bash "${SCRIPT}" -h
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"--verbose"* ]]
}
