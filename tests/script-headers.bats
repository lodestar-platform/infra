#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# shellcheck disable=SC2016 # single quotes are meant: awk and sed programs, not shell to expand
# The header of each people-run and CI helper script (standard S02, S20, S91) and its -h, which prints that header.
# The apply-path scripts (ci-apply, ci-plan*, ci-superseded) are pinned by their goldens, not here.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
}

# header NAME: the header text of scripts/NAME.sh, comment markers stripped (the line after the shebang to the first non-comment line).
# Written with sed on purpose: the scripts' own -h uses awk, so the two cannot share a bug.
header() { sed -n -e '2,${/^#/!q;s/^# \{0,1\}//;p;}' "${ROOT}/scripts/$1.sh"; }
# section NAME LABEL: the lines from the one that starts with LABEL up to the next blank line.
section() { header "$1" | awk -v l="$2" 'index($0, l) == 1 { f = 1 } f && $0 == "" { exit } f'; }
# code NAME: the script's code with comment lines dropped.
code() { grep -vE '^[[:space:]]*#' "${ROOT}/scripts/$1.sh"; }
# codes NAME: the exit codes the code can return (a literal exit N, a die with a code, usage_error, need_cmd, ${1:?} and a die without one).
codes() {
  {
    code "$1" | grep -oE '\bexit [0-9]+' | cut -d' ' -f2 || true
    code "$1" | sed -nE '/\bdie /{s/.*" ([0-9]+)([^0-9"].*)?$/\1/p}'
    ! code "$1" | grep -qE '\busage_error\b' || echo 2
    ! code "$1" | grep -qE '\bneed_cmd\b' || echo 127
    ! code "$1" | grep -qE '\$\{[A-Za-z_0-9]+:\?' || echo 1
    ! code "$1" | grep -E '\bdie "' | grep -qvE '" [0-9]+([^0-9"].*)?$' || echo 1
  } | sort -un
}

# assigned FILE: the UPPER_SNAKE names a file assigns itself (NAME=, NAME+=, for NAME in, declare -A NAME, and the space-separated
# words of a read or local line), comment lines dropped.
assigned() {
  {
    grep -vE '^[[:space:]]*#' "$1" | grep -oE '(^|[^A-Za-z0-9_$])[A-Z][A-Z0-9_]*\+?=' | sed -E 's/^[^A-Z]*//; s/\+?=$//'
    grep -vE '^[[:space:]]*#' "$1" | grep -oE '\bfor [A-Z][A-Z0-9_]* in' | cut -d' ' -f2
    grep -vE '^[[:space:]]*#' "$1" | grep -oE 'declare -[A-Za-z]+ [A-Z][A-Z0-9_]*' | cut -d' ' -f3
    grep -vE '^[[:space:]]*#' "$1" | grep -E '\b(read|local|mapfile|readarray) ' | sed -E 's/[<$(|].*//' | grep -oE '\b[A-Z][A-Z0-9_]*\b' || true
  } | sort -u
}
# IGNORED: the shell's and the runner's own names, which a script reads without owning them (no Env: entry needed).
IGNORED=" PATH HOME PWD IFS EUID UID SECONDS RANDOM LINENO FUNCNAME BASH_SOURCE BASH_LINENO BASH_REMATCH BASH_COMMAND BASH_VERSION "
# env_reads NAME: the UPPER_SNAKE names the script reads ($NAME, ${NAME...}) that neither it nor the library assigns, minus IGNORED.
env_reads() {
  local f="${ROOT}/scripts/$1.sh" v own internal=" "
  # the script's own state variables, set empty up front and read back with ${NAME:-} under set -u: not environment
  [[ "$1" != tools ]] || internal=" TMP PART "
  own="$({ assigned "${f}"; assigned "${ROOT}/scripts/lib/common.sh"; assigned "${ROOT}/scripts/lib/redaction.sh"; } | sort -u)"
  {
  # a ${NAME:-x}, ${NAME-x}, ${NAME:?x}, ${NAME:=x} or ${NAME:+x} is a read even where the script also assigns NAME (NAME="${NAME:-default}")
  for v in $(grep -vE '^[[:space:]]*#' "${f}" | grep -oE '\$\{[A-Z][A-Z0-9_]*:?[-?=+]' | tr -d '${:?=+-' | sort -u); do
    [[ "${IGNORED}${internal}" == *" ${v} "* ]] || echo "${v}"
  done
  for v in $(grep -vE '^[[:space:]]*#' "${f}" | grep -oE '\$\{?[A-Z][A-Z0-9_]*' | tr -d '${' | sort -u); do
    [[ "${IGNORED}" != *" ${v} "* ]] || continue
    [[ $'\n'"${own}"$'\n' == *$'\n'"${v}"$'\n'* ]] || echo "${v}"
  done
  } | sort -u
}
# has_code SECTION-TEXT N: N stands as a listed code (after the label, "; " or ", " or at a line start), not as a stray digit in prose.
has_code() { grep -qE "(^|: |; |, )$2( |,|;|\$)" <<<"$1"; }

# check_header NAME ENV...: purpose, Usage:, Env: (naming each variable), Exit codes: (naming each code), 120 columns.
check_header() {
  local n="$1" first c v
  shift
  first="$(header "${n}" | head -n1)"
  [[ "${first}" =~ ^[A-Z] && "${first}" != Usage:* && "${first}" != Env:* ]] # the purpose
  header "${n}" | grep -q '^Usage: '
  section "${n}" 'Env: ' | grep -q .
  section "${n}" 'Exit codes: ' | grep -q .
  for v in "$@"; do
    section "${n}" 'Env: ' | grep -qw -- "${v}" || { echo "${n}: Env: lacks ${v}"; return 1; }
  done
  for c in $(codes "${n}"); do
    has_code "$(section "${n}" 'Exit codes: ')" "${c}" || { echo "${n}: Exit codes: lacks ${c}"; return 1; }
  done
  # a script that sources the library also ends with 129, 130 and 143 on a signal
  if code "${n}" | grep -q '^lib_init$'; then
    for c in 129 130 143; do has_code "$(section "${n}" 'Exit codes: ')" "${c}" || { echo "${n}: Exit codes: lacks ${c}"; return 1; }; done
  fi
  # every UPPER_SNAKE name the code reads and nothing assigns (INFRA_* included) is in Env:
  for v in $(env_reads "${n}") $(code "${n}" | grep -oE 'INFRA_[A-Z]+' | sort -u); do
    section "${n}" 'Env: ' | grep -qw -- "${v}" || { echo "${n}: Env: lacks ${v}"; return 1; }
  done
  # 120 columns or fewer (characters, not bytes: the ▷ glyph is one)
  run env LC_ALL=C.UTF-8 awk 'NR == 1 { next } !/^#/ { exit } length($0) > 120 { print NR ": " length($0); bad = 1 } END { exit bad }' "${ROOT}/scripts/${n}.sh"
  [ "${status}" -eq 0 ] || { echo "${n}: header line too long: ${output}"; return 1; }
}

# check_standard NAME RULE...: a `# standard ...` line names each RULE and gives a reason after it.
check_standard() {
  local n="$1" r
  shift
  for r in "$@"; do
    grep -qE "^# standard (S[0-9]+, )*${r}(, S[0-9]+)*: ." "${ROOT}/scripts/${n}.sh" || { echo "${n}: no '# standard ${r}: <reason>' line"; return 1; }
  done
}

# check_help NAME [--no-arg-misuse ARGS...]: -h and --help print the header text and exit 0, nothing on stderr; the misuse run exits 2.
check_help() {
  local n="$1" s="${ROOT}/scripts/$1.sh"
  shift
  run --separate-stderr "${s}" -h
  [ "${status}" -eq 0 ]
  [ -z "${stderr}" ]
  [ "${output}" = "$(header "${n}")" ]
  [[ "${output}" == *"Usage: "* && "${output}" == *"Exit codes: "* ]]
  run --separate-stderr "${s}" --help
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(header "${n}")" ]
  if [[ $# -gt 0 ]]; then
    run --separate-stderr "${s}" "$@"
    [ "${status}" -eq 2 ]
    [ -z "${output}" ]
    [[ "${stderr}" == *"$(header "${n}")"* ]] # the whole header, not a truncation
  fi
}

@test "ci-changed: header has a purpose, Usage, Env and Exit codes; S91 lines; -h prints it" {
  check_header ci-changed GITHUB_EVENT_NAME GITHUB_OUTPUT
  check_standard ci-changed S24 S31 S50 S51
  check_help ci-changed
}

@test "ci-github-inputs: header has a purpose, Usage, Env and Exit codes; S91 lines; -h prints it" {
  check_header ci-github-inputs GH_TOKEN GITHUB_ENV GH_REPO
  check_standard ci-github-inputs S24 S31 S50 S51
  check_help ci-github-inputs
}

@test "policy: header has a purpose, Usage, Env and Exit codes; a data script; -h prints it; misuse exits 2" {
  check_header policy GITHUB_STEP_SUMMARY INFRA_ASCII NO_COLOR GITHUB_ACTIONS
  grep -q '^# stdout: data' "${ROOT}/scripts/policy.sh"
  check_standard policy S03
  check_help policy bogus
}

@test "github-apply: header has a purpose, Usage, Env and Exit codes; -h prints it; misuse exits 2" {
  check_header github-apply GITHUB_TOKEN GITHUB_APPLY_SHOW_FULL TMPDIR TF_VAR_state_bucket TF_VAR_state_kms_key_id TF_PLUGIN_CACHE_DIR INFRA_BANNER INFRA_ASCII NO_COLOR
  section github-apply 'Exit codes: ' | grep -qw 3
  check_standard github-apply S31
  check_help github-apply --nope
}

@test "github-import-ids: header has a purpose, Usage, Env and Exit codes; a data script; -h prints it; misuse exits 2" {
  check_header github-import-ids GH_TOKEN GH_REPO TMPDIR TF_PLUGIN_CACHE_DIR INFRA_ASCII NO_COLOR GITHUB_ACTIONS
  grep -q '^# stdout: data' "${ROOT}/scripts/github-import-ids.sh"
  run grep -q '^# Output: stdout is data' "${ROOT}/scripts/github-import-ids.sh"
  [ "${status}" -eq 1 ]
  check_standard github-import-ids S24
  check_help github-import-ids --bogus
}

@test "github-settings-check: header has a purpose, Usage, Env and Exit codes; a data script; -h prints it; misuse exits 2" {
  check_header github-settings-check GH_TOKEN MERGE_SETTINGS PUBLIC_IMAGES GH_REPO INFRA_ASCII NO_COLOR GITHUB_ACTIONS
  grep -q '^# stdout: data' "${ROOT}/scripts/github-settings-check.sh"
  check_standard github-settings-check S03
  check_help github-settings-check --bogus
}

@test "tools: header has a purpose, Usage, Env and Exit codes; list is data; S91 lines; -h prints it; misuse exits 2" {
  check_header tools PINS REQS TOOLS_DIR TOOLS_PROTO TMPDIR INFRA_ASCII
  grep -q '^# stdout: data' "${ROOT}/scripts/tools.sh"
  check_standard tools S04 S24 S31 S50 S51
  check_help tools bogus
}

@test "names: header has a purpose, Usage, Env and Exit codes; S91 lines; -h prints it; misuse exits 2" {
  check_header names HOME INFRA_ASCII
  grep -q '^# stdout: data' "${ROOT}/scripts/names.sh"
  check_standard names S03 S04 S31 S50 S51
  check_help names
  run --separate-stderr "${ROOT}/scripts/names.sh" --bogus
  [ "${status}" -eq 2 ]
  [[ "${stderr}" == *"$(header names)"* ]]
}

@test "ci-changed and ci-github-inputs: the S24 lines say what the script really writes" {
  grep -q '^# standard S24: .*GITHUB_OUTPUT' "${ROOT}/scripts/ci-changed.sh"
  run grep -q 'no mutator' "${ROOT}/scripts/ci-changed.sh"
  [ "${status}" -eq 1 ]
  grep -q '^# standard S24: .*::error::.*GITHUB_ENV' "${ROOT}/scripts/ci-github-inputs.sh"
  run grep -q 'prints nothing but' "${ROOT}/scripts/ci-github-inputs.sh"
  [ "${status}" -eq 1 ]
}

@test "env_reads finds a variable the script reads and nothing assigns, and ignores an assigned one and a shell name" {
  printf '#!/usr/bin/env bash\nOWN=1\necho "${OWN} ${READ_ME:-} $HOME ${BASH_SOURCE[0]} ${AGAIN}"\nfor AGAIN in a; do :; done\n' > "${BATS_TEST_TMPDIR}/x.sh"
  ROOT="${BATS_TEST_TMPDIR}/r"
  mkdir -p "${ROOT}/scripts/lib"
  cp "${BATS_TEST_TMPDIR}/x.sh" "${ROOT}/scripts/x.sh"
  : > "${ROOT}/scripts/lib/common.sh"
  : > "${ROOT}/scripts/lib/redaction.sh"
  printf 'DEF="${DEF:-1}"\n' >> "${ROOT}/scripts/x.sh"
  run env_reads x
  [ "${output}" = $'DEF\nREAD_ME' ] || [ "${output}" = $'READ_ME\nDEF' ]
}

@test "has_code matches a listed code, not a digit in prose" {
  has_code "Exit codes: 0 done; 12 a thing, 3 a refusal" 3
  has_code "Exit codes: 0 done; 12 a thing, 3 a refusal" 0
  run has_code "Exit codes: 0 done; 12 a thing" 1
  [ "${status}" -ne 0 ]
  run has_code "Exit codes: 0 done; see section 2 of x" 2
  [ "${status}" -ne 0 ]
}
