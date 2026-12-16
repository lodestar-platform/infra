#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# shellcheck disable=SC2016 # single quotes are meant: patterns, not shell to expand
# scripts/scripts-skeleton.sh, the template of a script (docs/operations/scripts.md, "Writing a script"). It is a template to copy, mode 644: it
# is run here with bash, from a copy beside a copy of the library (its path to lib/ is relative to itself).

bats_require_minimum_version 1.5.0
load clean-env
load header

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  export PATH="${ROOT}/.tools/bin:${PATH}"
  mkdir -p "${BATS_TEST_TMPDIR}/t/scripts"
  cp -r "${ROOT}/scripts/lib" "${BATS_TEST_TMPDIR}/t/scripts/lib"
  cp "${ROOT}/scripts/scripts-skeleton.sh" "${BATS_TEST_TMPDIR}/t/scripts/"
  S="${BATS_TEST_TMPDIR}/t/scripts/scripts-skeleton.sh"
  printf 'one\ntwo\nthree\n' >"${BATS_TEST_TMPDIR}/in.txt"
}

@test "the skeleton is not executable (mode 644 in git): it is a template to copy, not a script to run" {
  [ ! -x "${ROOT}/scripts/scripts-skeleton.sh" ]
  [ "$(git -C "${ROOT}" ls-files -s -- scripts/scripts-skeleton.sh | cut -c1-6)" = 100644 ]
}

@test "-h prints the header on stdout and exits 0; --help too" {
  run --separate-stderr bash "${S}" -h
  [ "${status}" -eq 0 ]
  [ -z "${stderr}" ]
  [ "${output}" = "$(header scripts-skeleton)" ]
  [[ "${output}" == *"Usage: "* && "${output}" == *"Env: "* && "${output}" == *"Exit codes: "* ]]
  run --separate-stderr bash "${S}" --help
  [ "${status}" -eq 0 ]
}

@test "misuse (an unknown option, an extra argument) exits 2 with the header on stderr and nothing on stdout" {
  local a
  for a in --bogus "a b"; do
    # shellcheck disable=SC2086 # "a b" is two arguments on purpose
    run --separate-stderr bash "${S}" ${a}
    [ "${status}" -eq 2 ]
    [ -z "${output}" ]
    [[ "${stderr}" == *"$(header scripts-skeleton)"* ]]
  done
}

@test "a run writes its data line on stdout and the steps and the result on stderr, exit 0" {
  run --separate-stderr bash "${S}" "${BATS_TEST_TMPDIR}/in.txt"
  [ "${status}" -eq 0 ]
  [ "${output}" = "lines 3" ]
  [[ "${stderr}" == *"✓"* ]]
}

@test "--verbose shows the read as a ▷ line on stderr; without it there is none" {
  run --separate-stderr bash "${S}" --verbose "${BATS_TEST_TMPDIR}/in.txt"
  [ "${status}" -eq 0 ]
  [[ "${stderr}" == *"▷ "* ]]
  run --separate-stderr bash "${S}" "${BATS_TEST_TMPDIR}/in.txt"
  [[ "${stderr}" != *"▷ "* ]]
}

@test "a missing file exits 1; a missing tool exits 127, naming make tools" {
  run --separate-stderr bash "${S}" "${BATS_TEST_TMPDIR}/none.txt"
  [ "${status}" -eq 1 ]
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  ln -s "$(command -v dirname)" "${BATS_TEST_TMPDIR}/bin/dirname"
  ln -s "$(command -v basename)" "${BATS_TEST_TMPDIR}/bin/basename"
  run -127 --separate-stderr env PATH="${BATS_TEST_TMPDIR}/bin" "$(command -v bash)" "${S}"
  [ "${status}" -eq 127 ]
  [[ "${stderr}" == *"make tools"* ]]
}

@test "shellcheck and shfmt are clean on the skeleton" {
  run shellcheck "${ROOT}/scripts/scripts-skeleton.sh"
  [ "${status}" -eq 0 ] || { echo "${output}"; false; }
  run shfmt -d -i 2 -ci "${ROOT}/scripts/scripts-skeleton.sh"
  [ "${status}" -eq 0 ] || { echo "${output}"; false; }
}

@test "every line of the skeleton is 120 columns or fewer" {
  run env LC_ALL=C.UTF-8 awk 'length($0) > 120 { print NR ": " length($0); bad = 1 } END { exit bad }' "${ROOT}/scripts/scripts-skeleton.sh"
  [ "${status}" -eq 0 ] || { echo "too long: ${output}"; false; }
}

@test "-h shows the purpose, Usage, Env, Exit codes and stdout, and none of the template notes (they follow the header, for the author of a copy)" {
  run --separate-stderr bash "${S}" -h
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Usage: "* && "${output}" == *"Env: "* && "${output}" == *"Exit codes: "* && "${output}" == *"stdout: data"* ]]
  [[ "${output}" != *"Template notes"* && "${output}" != *"Mode 644"* && "${output}" != *"delete"* ]]
  grep -q '^# Template notes (delete this block in a copy)' "${ROOT}/scripts/scripts-skeleton.sh"
}
