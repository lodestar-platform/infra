#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# shellcheck disable=SC2016 # single quotes are meant: awk programs and patterns, not shell to expand
# docs/operations/scripts.md cannot drift from the code (S88): every public library function has a row and every row names a function that
# exists; every script under scripts/ is on the page; each script's exit codes on the page are the ones of its header.

bats_require_minimum_version 1.5.0
load clean-env
load header

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  DOC="${ROOT}/docs/operations/scripts.md"
}

# page_section TITLE: the lines of the "## TITLE" section of the page.
page_section() { awk -v t="## $1" '$0 == t { f = 1; next } /^## / { f = 0 } f' "${DOC}"; }

# Public: a name not starting with _ and, for lib::name, a name part not starting with _. A row's names are the first word of each code span in
# its first cell that is written as a function (lower case); REDACTION_SAFE_ADDR_JQ and the like are variables and are not compared.
@test "every public library function has a row on the page, and every row names a function that exists" {
  local defined rows missing extra
  defined="$(grep -hoE '^[a-z_][A-Za-z0-9_]*(::[A-Za-z0-9_]+)?\(\) *\{' "${ROOT}"/scripts/lib/*.sh | sed -E 's/\(\).*//' | grep -vE '^_|::_' | sort -u)"
  [ -n "${defined}" ]
  rows="$(page_section 'The library' | awk '/^\| `/ { sub(/^\| /, ""); sub(/ \| .*/, ""); print }' | grep -oE '`[^`]+`' | tr -d '`' |
    awk '{ print $1 }' | grep -E '^[a-z_][a-z0-9_]*(::[a-z_][a-z0-9_]*)?$' | sort -u)"
  [ -n "${rows}" ]
  missing="$(comm -23 <(echo "${defined}") <(echo "${rows}"))"
  extra="$(comm -13 <(echo "${defined}") <(echo "${rows}"))"
  [ -z "${missing}${extra}" ] || { echo "no row for: ${missing//$'\n'/ }"; echo "row without a function: ${extra//$'\n'/ }"; false; }
}

@test "every script under scripts/ (not scripts/lib/) is on the page" {
  local f bad=""
  for f in "${ROOT}"/scripts/*.sh "${ROOT}"/scripts/*.py; do
    grep -qF -- "scripts/$(basename "${f}")" "${DOC}" || bad+="scripts/$(basename "${f}") is not on the page"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "scripts/README.md has one line for every script" {
  local f bad="" n
  while read -r f; do
    f="$(realpath --relative-to=scripts -m "${f}")"
    n="$(grep -cF -- "| [${f}](${f}) |" "${ROOT}/scripts/README.md")" || true
    [ "${n}" = 1 ] || bad+="${f}: ${n} lines in scripts/README.md, not one"$'\n'
  done < <(git -C "${ROOT}" ls-files scripts tools | grep -E '\.(sh|py|jq)$')
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

# header_codes NAME: the exit codes listed in the Exit codes: section of the header, one per line, sorted.
header_codes() { section "$1" 'Exit codes: ' | grep -oP '(?<=^|: |; |, |\. )[0-9]+(?=[ ,;]|$)' | sort -un; }
# page_codes SCRIPT: the numbers in the second cell of the script's row in "Exit codes per script", sorted.
page_codes() { page_section 'Exit codes per script' | awk -F' \\| ' -v s="| \`scripts/$1.sh\`" 'index($0, s) == 1 { print $2 }' | grep -oE '[0-9]+' | sort -un; }

@test "each script's exit codes on the page are the ones its header lists" {
  local f n bad=""
  for f in "${ROOT}"/scripts/*.sh; do
    n="$(basename "${f}" .sh)"
    [ -n "$(page_codes "${n}")" ] || { bad+="${n}: no row in Exit codes per script"$'\n'; continue; }
    [ "$(header_codes "${n}")" = "$(page_codes "${n}")" ] || bad+="${n}: header says $(header_codes "${n}" | tr '\n' ' '), the page says $(page_codes "${n}" | tr '\n' ' ')"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "the page lists no script that does not exist" {
  local p bad=""
  for p in $(page_section 'Exit codes per script' | grep -oE '^\| `scripts/[a-z-]+\.sh`' | grep -oE 'scripts/[a-z-]+\.sh'); do
    [ -f "${ROOT}/${p}" ] || bad+="${p}: no such script"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}
