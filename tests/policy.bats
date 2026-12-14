#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031 # bats runs each @test in its own subshell, so an export is per test by design
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/policy.sh against a stub checkov: it must fail on failed checks, parsing errors and a crash.
#   CK_JSON  the JSON the stub prints; with LOG_LEVEL=DEBUG it instead names an unparsed file
#   CK_RC    the stub's exit code (default 1, as checkov exits when it has findings)

bats_require_minimum_version 1.5.0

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
  [[ "${output}" == *"usage: scripts/policy.sh check"* ]]
  run bash "${SCRIPT}" bogus
  [ "${status}" -eq 2 ]
}
