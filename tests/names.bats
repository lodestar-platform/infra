#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/names.sh, the names gate (NAMING.md section 17). Each test builds a throwaway git repository in BATS_TEST_TMPDIR, copies the
# script and NAMING.md into it (so the toplevel is the scratch repository) and tracks only the files the test names: the gate reads git ls-files.
# Per rule: one violating tree is reported with its rule id and one conforming tree is not; then the modes, the exceptions, the tree and the checksum.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  R="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${R}/scripts" "${R}/tools"
  cp "${ROOT}/scripts/names.sh" "${R}/scripts/names.sh"
  cp "${ROOT}/NAMING.md" "${R}/NAMING.md"
  git -C "${R}" init -q
  git -C "${R}" config user.name "names test"
  git -C "${R}" config user.email "names@example.invalid"
  export NO_COLOR=1
}

# put FILE [TEXT]: write the file in the scratch repository and track it.
put() {
  mkdir -p "$(dirname "${R}/$1")"
  printf '%s\n' "${2:-x}" > "${R}/$1"
  git -C "${R}" add -- "$1"
}
gate() { run --separate-stderr "${R}/scripts/names.sh" check "$@"; }
hit() { [[ $'\n'"${output}" == *$'\n'"names: $1 $2: "* ]]; }
# violates RULE SUBJECT: blocking mode exits 1 and prints the line.
violates() { gate; [ "${status}" -eq 1 ]; hit "$1" "$2"; }
# conforms: blocking mode exits 0 with no violation.
conforms() { gate; [ "${status}" -eq 0 ]; [[ "${output}" == *"names: 0 violations"* ]]; }

# --- the modes ---------------------------------------------------------------------------------------------------------------------
@test "--report exits 0 and blocking exits 1 on the same violation" {
  put scripts/probe-it.sh
  gate --report
  [ "${status}" -eq 0 ]
  hit N4.1 scripts/probe-it.sh
  [[ "${output}" == *"1 violations, 0 excepted (report only)"* ]]
  gate
  [ "${status}" -eq 1 ]
  hit N4.1 scripts/probe-it.sh
}

@test "-h prints the usage and exits 0; no verb or an unknown argument exits 2" {
  run --separate-stderr "${R}/scripts/names.sh" -h
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Usage: scripts/names.sh check"* ]]
  run --separate-stderr "${R}/scripts/names.sh"
  [ "${status}" -eq 2 ]
  run --separate-stderr "${R}/scripts/names.sh" check --nope
  [ "${status}" -eq 2 ]
}

# --- N4.1, N4.3, N4.5: make targets and script names -------------------------------------------------------------------------------
@test "N4.1: a bare target that is not a whole-system verb is reported; an area-verb target is not" {
  put Makefile $'.PHONY: help names-check validate\nhelp:\n\t@printf \'%s\\n\' \\\n\t  names-check "x" \\\n\t  validate "x"\nnames-check:\n\t@true\nvalidate:\n\t@true'
  violates N4.1 Makefile:validate
  [[ "${output}" != *"Makefile:names-check"* ]]
}

@test "N4.1: a script whose first segment is not an area word is reported; one that is, is not" {
  put scripts/probe-it.sh
  violates N4.1 scripts/probe-it.sh
  git -C "${R}" rm -q -f --cached scripts/probe-it.sh
  put scripts/ci-probe.sh
  conforms
}

@test "N4.3: test-<suite> is reported; <suite>-test is not" {
  put Makefile $'.PHONY: help test-names\nhelp:\n\t@printf \'%s\\n\' \\\n\t  test-names "x"\ntest-names:\n\t@true'
  violates N4.3 Makefile:test-names
}

@test "N4.5: a target without .PHONY or a help line is reported; a complete one is not" {
  put Makefile $'.PHONY: help\nhelp:\n\t@printf \'%s\\n\' \\\n\t  help "x"\nnames-check:\n\t@true'
  gate
  hit N4.5 Makefile:names-check
  put Makefile $'.PHONY: help names-check\nhelp:\n\t@printf \'%s\\n\' \\\n\t  names-check "x"\nnames-check:\n\t@true'
  conforms
}

# --- N5: shell ---------------------------------------------------------------------------------------------------------------------
@test "N5.2: a camelCase function is reported; a snake_case one is not" {
  put scripts/ci-probe.sh $'doThing() { :; }'
  violates N5.2 scripts/ci-probe.sh:doThing
  put scripts/ci-probe.sh $'do_thing() { :; }'
  conforms
}

@test "N5.3: a library function without the library prefix is reported; the prefixed forms are not" {
  put scripts/lib-probe.sh $'mask_it() { :; }'
  violates N5.3 scripts/lib-probe.sh:mask_it
  put scripts/lib-probe.sh $'probe::mask() { :; }\n_probe::step() { :; }'
  conforms
}

@test "N5.3: scripts/lib/common.sh stays flat (not reported), but N5.2 still applies to it" {
  put scripts/lib/common.sh $'flat_fn() { :; }\n_private_fn() { :; }'
  conforms
  put scripts/lib/common.sh $'flat_fn() { :; }\ndoThing() { :; }'
  violates N5.2 scripts/lib/common.sh:doThing
  run grep -c "N5.3 scripts/lib/common.sh" <<< "${output}"
  [ "${output}" = 0 ]
}

@test "N5.5: a global assigned twice and a one-letter global are reported; a single constant is not" {
  put scripts/ci-probe.sh $'count=1\ncount=2\nX=1'
  gate
  hit N5.5 scripts/ci-probe.sh:X
  put scripts/ci-probe.sh $'LIMIT=1\ncount=1'
  conforms
  put scripts/ci-probe.sh $'LIMIT=1\nLIMIT=2'
  violates N5.5 scripts/ci-probe.sh:LIMIT
}

@test "N5.6: a snake_case long option is reported; a kebab-case one is not" {
  put scripts/ci-probe.sh $'case "$1" in\n  --dry_run) : ;;\nesac'
  violates N5.6 scripts/ci-probe.sh:--dry_run
  put scripts/ci-probe.sh $'case "$1" in\n  --dry-run) : ;;\nesac'
  conforms
}

# --- N3: environment variables -----------------------------------------------------------------------------------------------------
@test "N3.3: a name under a reserved prefix is reported; the tool's own name is not" {
  put scripts/ci-probe.sh $'export TF_MY_THING=1'
  violates N3.3 scripts/ci-probe.sh:TF_MY_THING
  put scripts/ci-probe.sh $'export TF_DATA_DIR=x'
  conforms
}

@test "N3.4: a run-wide variable without the INFRA_ prefix is reported; with it, it is not" {
  put scripts/ci-probe.sh $'export MY_SETTING=1'
  violates N3.4 scripts/ci-probe.sh:MY_SETTING
  put scripts/ci-probe.sh $'export INFRA_MY_SETTING=1'
  conforms
}

@test "N3.6: a negative boolean name is reported; the positive form is not" {
  put scripts/ci-probe.sh $'export INFRA_DISABLE_THING=1'
  violates N3.6 scripts/ci-probe.sh:INFRA_DISABLE_THING
  put scripts/ci-probe.sh $'export INFRA_THING_ENABLED=1'
  conforms
}

@test "N3.8: a bare timeout is reported; a name with its unit is not" {
  put scripts/ci-probe.sh $'export INFRA_WAIT_TIMEOUT=1'
  violates N3.8 scripts/ci-probe.sh:INFRA_WAIT_TIMEOUT
  put scripts/ci-probe.sh $'export INFRA_WAIT_SECONDS=1'
  conforms
}

# --- N6: OpenTofu ------------------------------------------------------------------------------------------------------------------
@test "N6.2: the only resource of a type not named this is reported; this is not" {
  put modules/gcp-probe/main.tf $'resource "google_service_account" "applier" {\n}'
  violates N6.2 modules/gcp-probe/main.tf:resource.google_service_account.applier
  put modules/gcp-probe/main.tf $'resource "google_service_account" "this" {\n}'
  conforms
}

@test "N6.2: two of a type named this are reported; role nouns are not" {
  put modules/gcp-probe/main.tf $'resource "google_storage_bucket" "this" {\n}\nresource "google_storage_bucket" "logs" {\n}'
  violates N6.2 modules/gcp-probe/main.tf:resource.google_storage_bucket.this
  put modules/gcp-probe/main.tf $'resource "google_storage_bucket" "state" {\n}\nresource "google_storage_bucket" "logs" {\n}'
  conforms
}

@test "N6.3: an enable_<feature> variable is reported; <feature>_enabled is not" {
  put modules/gcp-probe/variables.tf $'variable "enable_audit" {\n}'
  violates N6.3 modules/gcp-probe/variables.tf:variable.enable_audit
  put modules/gcp-probe/variables.tf $'variable "audit_enabled" {\n}'
  conforms
}

@test "N6.6: versions.tf and a variable outside variables.tf are reported; terraform.tf and variables.tf are not" {
  put modules/gcp-probe/versions.tf $'terraform {\n}'
  put modules/gcp-probe/main.tf $'variable "audit_enabled" {\n}'
  gate
  hit N6.6 modules/gcp-probe/versions.tf
  hit N6.6 modules/gcp-probe/main.tf:variable.audit_enabled
  git -C "${R}" rm -q -f --cached modules/gcp-probe/versions.tf modules/gcp-probe/main.tf
  put modules/gcp-probe/terraform.tf $'terraform {\n}'
  put modules/gcp-probe/variables.tf $'variable "audit_enabled" {\n}'
  conforms
}

@test "N6.6 and N6.9: the github/ root is checked: versions.tf and a misnamed test file are reported" {
  put github/versions.tf $'terraform {\n}'
  put github/tests/main.tftest.hcl
  gate
  hit N6.6 github/versions.tf
  hit N6.9 github/tests/main.tftest.hcl
  git -C "${R}" rm -q -f --cached github/versions.tf github/tests/main.tftest.hcl
  put github/terraform.tf $'terraform {\n}'
  put github/tests/github.tftest.hcl
  conforms
}

@test "N6.9: a test file not named after its module or root is reported; the right name is not" {
  put modules/gcp-probe/tests/main.tftest.hcl
  violates N6.9 modules/gcp-probe/tests/main.tftest.hcl
  git -C "${R}" rm -q -f --cached modules/gcp-probe/tests/main.tftest.hcl
  put modules/gcp-probe/tests/gcp-probe.tftest.hcl
  conforms
}

@test "N6.9: the envs tests are <suite directory>.tftest.hcl" {
  put tests/envs-apps/apps.tftest.hcl
  violates N6.9 tests/envs-apps/apps.tftest.hcl
  git -C "${R}" rm -q -f --cached tests/envs-apps/apps.tftest.hcl
  put tests/envs-apps/envs-apps.tftest.hcl
  conforms
}

# --- N8.2: workflow job ids --------------------------------------------------------------------------------------------------------
@test "N8.2: a job id that is not kebab-case, and a ci.yml without ci-ok, are reported; kebab-case with ci-ok is not" {
  put .github/workflows/ci.yml $'jobs:\n  plan_apps:\n    name: x'
  gate
  hit N8.2 .github/workflows/ci.yml:plan_apps
  hit N8.2 .github/workflows/ci.yml:ci-ok
  put .github/workflows/ci.yml $'jobs:\n  plan-apps:\n    name: x\n  ci-ok:\n    name: CI OK'
  conforms
}

# --- N17: the checksum -------------------------------------------------------------------------------------------------------------
@test "N17: a hand-edited shared part is reported; the real file is not" {
  conforms
  printf '\nan edit\n' >> "${R}/NAMING.md"
  sed -i 's/^## 0\. Case forms/## 0. Case forms (edited)/' "${R}/NAMING.md"
  violates N17 NAMING.md
}

@test "NAMING.md: the line-1 checksum matches the shared block" {
  line1="$(head -n 1 "${ROOT}/NAMING.md")"
  [[ "${line1}" =~ ^'<!-- lodestar-naming '[0-9]+\.[0-9]+\.[0-9]+' sha256='([0-9a-f]{64})' -->'$ ]]
  got="$(awk '$0 == "<!-- naming:shared:end -->" { on = 0 } on { print } $0 == "<!-- naming:shared:start -->" { on = 1 }' "${ROOT}/NAMING.md" | sha256sum | cut -d' ' -f1)"
  [ "${BASH_REMATCH[1]}" = "${got}" ]
}

# --- the exceptions ----------------------------------------------------------------------------------------------------------------
@test "an exception silences its violation and is counted" {
  put scripts/probe-it.sh
  put tools/naming-exceptions.txt $'N4.1 scripts/probe-it.sh  # class A, test: a probe name'
  gate
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"names: 0 violations, 1 excepted (blocking)"* ]]
}

@test "a stale exception fails in both modes" {
  put tools/naming-exceptions.txt $'N4.1 scripts/gone.sh  # class A, test: a name that no longer exists'
  gate --report
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"stale exception"* ]]
  gate
  [ "${status}" -eq 1 ]
}

@test "a malformed exception fails in both modes" {
  put tools/naming-exceptions.txt $'N4.1 scripts/probe-it.sh'
  gate --report
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"malformed"* ]]
  gate
  [ "${status}" -eq 1 ]
}

# --- the tree ----------------------------------------------------------------------------------------------------------------------
@test "the tree in --report mode exits 0 and prints the count line" {
  cd "${ROOT}"
  run --separate-stderr scripts/names.sh check --report
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"violations,"*"excepted (report only)"* ]]
}

@test "the tree has no N3.4 violation outside scripts/tools.sh (I8f1)" {
  cd "${ROOT}"
  run --separate-stderr scripts/names.sh check --report
  [ "${status}" -eq 0 ]
  rest="$(grep -E '^names: N3\.4 ' <<<"${output}" | grep -v '^names: N3\.4 scripts/tools\.sh:' || true)"
  [ -z "${rest}" ]
}

@test "make names-check blocks: non-zero and names the rule on a tree with one violation (I8f3)" {
  cp "${ROOT}/Makefile" "${R}/Makefile"
  put scripts/probe-it.sh
  run --separate-stderr make -C "${R}" names-check
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"names: N4.1 scripts/probe-it.sh: "* ]]
  [[ "${output}" == *"(blocking)"* ]]
}

@test "make names-check passes on the repository as it is (I8f3)" {
  cd "${ROOT}"
  run --separate-stderr make names-check
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"names: 0 violations"* ]]
}

@test "an exception line with a # but no reason is malformed and fails (I8f3)" {
  put scripts/probe-it.sh
  put tools/naming-exceptions.txt $'N4.1 scripts/probe-it.sh  #'
  gate
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"malformed"* ]]
}

# --- S95 (I7a) ---------------------------------------------------------------------------------------------------------------------
@test "--verbose prints a ▷ line for each git read on stderr; without it none; stdout is identical" {
  put scripts/probe-it.sh
  gate --report
  plain="${output}"
  [[ "${stderr}" != *"▷"* ]]
  gate --report --verbose
  [ "${output}" = "${plain}" ]
  [[ "${stderr}" == *"▷ git ls-files -z"* ]]
  [[ "${stderr}" == *"▷ git -C "*" rev-parse --show-toplevel"* ]]
  run --separate-stderr env INFRA_VERBOSE=1 INFRA_ASCII=1 "${R}/scripts/names.sh" check --report -v
  [[ "${stderr}" == *"< git ls-files -z"* ]]
}

@test "-h lists --verbose" {
  run "${R}/scripts/names.sh" -h
  [[ "${output}" == *"--verbose"* ]]
}

@test "the ▷ line shows the script's repository as a relative path, whatever path the script is called by" {
  put scripts/probe-it.sh
  gate --report --verbose
  [[ "${stderr}" == *"▷ git -C scripts rev-parse --show-toplevel"* ]]
  [[ "${stderr}" != *"${R}"* ]]
}

@test "a bad INFRA_VERBOSE exits 2 and names it, like the library" {
  for v in 2 maybe; do
    run --separate-stderr env INFRA_VERBOSE="${v}" "${R}/scripts/names.sh" check --report
    [ "${status}" -eq 2 ]
    [[ "${stderr}" == *"INFRA_VERBOSE=${v}: use 1 or 0"* ]]
  done
  run --separate-stderr env INFRA_VERBOSE=0 "${R}/scripts/names.sh" check --report
  [ "${status}" -eq 0 ]
}
