#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/lib/redaction.sh pinned directly (contracts: lib/redaction.sh). Every secret-like value is a SENTINEL-* literal.
# Each case runs in `env -i bash -c` so no TF_VAR_* or REDACT_* of the caller leaks in, and so exports are visible.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  LIB="${BATS_TEST_DIRNAME}/../scripts/lib/redaction.sh"
  export LIB
}

# usage: sh <env assignment>... -- <bash snippet>: runs the snippet with the library sourced, in a clean environment
sh() {
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done
  shift
  env -i PATH="${PATH}" LIB="${LIB}" "${envs[@]}" bash -c '. "$LIB"; '"$1"
}

@test "redaction::redact: stdin to stdout, every TF_VAR_* and REDACT_* value becomes ***" {
  run sh TF_VAR_a=SENTINEL-a REDACT_B=SENTINEL-b -- 'printf "x SENTINEL-a y\nSENTINEL-b SENTINEL-a\nnothing\n" | redaction::redact'
  [ "${status}" -eq 0 ]
  [ "${output}" = $'x *** y\n*** ***\nnothing' ]
}

@test "redaction::redact: longest value first, so a prefix never leaves a tail" {
  run sh TF_VAR_short=SENTINEL-v TF_VAR_long=SENTINEL-v-longer -- 'echo "SENTINEL-v-longer and SENTINEL-v" | redaction::redact'
  [ "${output}" = "*** and ***" ]
}

@test "redaction::redact: literal match, no regex or glob meaning" {
  run sh 'REDACT_D=SENTINEL.d+(x)*' -- 'printf "SENTINEL.d+(x)* SENTINELxd+(x)*\n" | redaction::redact'
  [ "${output}" = "*** SENTINELxd+(x)*" ]
}

@test "redaction::redact: TF_VAR_region and TF_VAR_zone are not secrets, other TF_VAR_* are; empty values and other names are ignored" {
  run sh TF_VAR_region=SENTINEL-region TF_VAR_zone=SENTINEL-zone TF_VAR_empty= OTHER=SENTINEL-other TF_VAR_x=SENTINEL-x -- \
    'echo "SENTINEL-region SENTINEL-zone SENTINEL-other SENTINEL-x" | redaction::redact'
  [ "${status}" -eq 0 ]
  [ "${output}" = "SENTINEL-region SENTINEL-zone SENTINEL-other ***" ]
}

@test "redaction::redact: no values set passes the text through" {
  run sh -- 'echo "SENTINEL-plain" | redaction::redact'
  [ "${output}" = "SENTINEL-plain" ]
}

@test "redaction::mask_json: every string and number leaf is masked and exported as REDACT_LEAF_<n>" {
  run sh 'INFRA_MASK_JSON=J1' 'J1={"a":"SENTINEL-s","n":12345,"b":true,"z":null,"l":["SENTINEL-l",{"k":"SENTINEL-k"}],"e":""}' -- \
    'redaction::mask_json; echo "rc=$?"; env | grep ^REDACT_LEAF_ | sort -V'
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf '%s\n' \
    '::add-mask::12345' '::add-mask::SENTINEL-k' '::add-mask::SENTINEL-l' '::add-mask::SENTINEL-s' 'rc=0' \
    'REDACT_LEAF_1=12345' 'REDACT_LEAF_2=SENTINEL-k' 'REDACT_LEAF_3=SENTINEL-l' 'REDACT_LEAF_4=SENTINEL-s')" ]
}

@test "redaction::mask_json: an owner/repo leaf also masks the owner, the repo and the escaped forms of a dotted one" {
  run sh 'INFRA_MASK_JSON=J1' 'J1={"r":"SENTINEL-own/SENTINEL.repo"}' -- 'redaction::mask_json; env | grep ^REDACT_LEAF_ | sort -V'
  [ "${status}" -eq 0 ]
  [[ "${output}" == *'::add-mask::SENTINEL-own/SENTINEL.repo'* ]]
  [[ "${output}" == *'::add-mask::SENTINEL-own'$'\n'* ]]
  [[ "${output}" == *'::add-mask::SENTINEL.repo'* ]]
  [[ "${output}" == *'::add-mask::SENTINEL\.repo'* ]]
  [[ "${output}" == *'::add-mask::SENTINEL\\.repo'* ]]
  [[ "${output}" == *'REDACT_LEAF_1='* ]]
}

@test "redaction::mask_json: several variables share one counter, and the leaves then redaction::redact" {
  run sh 'INFRA_MASK_JSON=J1 J2' 'J1={"a":"SENTINEL-one"}' 'J2=["SENTINEL-two",7]' -- \
    'redaction::mask_json >/dev/null; env | grep ^REDACT_LEAF_ | sort -V; echo "SENTINEL-one SENTINEL-two 7" | redaction::redact'
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf '%s\n' 'REDACT_LEAF_1=SENTINEL-one' 'REDACT_LEAF_2=7' 'REDACT_LEAF_3=SENTINEL-two' '*** *** ***')" ]
}

@test "redaction::mask_json: invalid JSON exits 1, names the variable and prints no value" {
  run --separate-stderr sh 'INFRA_MASK_JSON=J1' 'J1={"a":"SENTINEL-s",' -- 'redaction::mask_json'
  [ "${status}" -eq 1 ]
  [ "${output}" = "::error::J1 is not valid JSON" ]
  run ! grep -q SENTINEL <<<"${output}${stderr}"
}

@test "redaction::mask_json: no INFRA_MASK_JSON does nothing" {
  run sh 'J1={"a":"SENTINEL-s"}' -- 'redaction::mask_json; echo "rc=$?"; env | grep -c ^REDACT_LEAF_ || true'
  [ "${output}" = $'rc=0\n0' ]
}

@test "redaction::mask_json: a name that is not set masks nothing and succeeds (an unset input is silent)" {
  # bug: recorded in OPEN (apply path, a later PR of its own)
  run sh 'INFRA_MASK_JSON=NOPE' -- 'redaction::mask_json; echo "rc=$?"'
  [ "${output}" = "rc=0" ]
}

@test "redaction::error_clauses: the headline only, the detail after the first ': ' never prints" {
  run sh -- 'printf "%s\n" "Error: Failed to create thing: SENTINEL-path/detail 10.0.0.1" "│ Error: Second one: more" "plain line" "  Error: indented" | redaction::error_clauses'
  [ "${status}" -eq 0 ]
  [ "${output}" = $'Error: Failed to create thing\nError: Second one' ]
  run ! grep -q SENTINEL <<<"${output}"
}

@test "redaction::error_clauses: an Error NNN code anywhere in the line is kept" {
  run sh -- 'echo "Error: googleapi: Error 403: SENTINEL-detail" | redaction::error_clauses'
  [ "${output}" = "Error: googleapi (Error 403)" ]
}

@test "redaction::error_clauses: redacts first, then turns unsafe characters into ?" {
  run sh TF_VAR_t=SENTINEL-secret -- 'echo "Error: SENTINEL-secret \`x\` <y> & #z: tail" | redaction::error_clauses'
  [ "${output}" = 'Error: *** ?x? ?y? ? ?z' ]
  run ! grep -q SENTINEL <<<"${output}"
  run ! grep -q '[`<>#&]' <<<"${output}"
}

@test "redaction::error_clauses: at most 20 lines" {
  run sh -- 'for i in $(seq 1 25); do echo "Error: e$i: d"; done | redaction::error_clauses'
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 20 ]
  [ "${lines[0]}" = "Error: e1" ]
  [ "${lines[19]}" = "Error: e20" ]
}

@test "redaction::error_clauses: no Error line gives no output" {
  run sh -- 'echo "all fine" | redaction::error_clauses'
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "REDACTION_SAFE_ADDR_JQ: secrets become ***, longest first, region and zone stay, other characters become ?" {
  run sh TF_VAR_a=SENTINEL-v TF_VAR_b=SENTINEL-v-longer REDACT_C=SENTINEL-c TF_VAR_region=SENTINEL-region -- \
    'jq -nr "$REDACTION_SAFE_ADDR_JQ"'"'"' "mod.x[\"SENTINEL-v-longer\"] SENTINEL-v SENTINEL-c SENTINEL-region #`<>&" | safe_addr'"'"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'mod.x["***"]?***?***?SENTINEL-region??????' ]
}
