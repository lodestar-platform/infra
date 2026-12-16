#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a bats file body
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# The shared test environment (tests/clean-env.bash): a caller's run-wide variables never reach a test, so `V=1 make check` passes.

bats_require_minimum_version 1.5.0
load clean-env

@test "a file that loads clean-env sees none of the run-wide variables, though the caller exports them" {
  printf '#!/usr/bin/env bats\nload "%s/clean-env"\n@test probe { [ -z "${INFRA_VERBOSE+x}${INFRA_BANNER+x}${INFRA_ASCII+x}${DRY_RUN+x}${NO_COLOR+x}" ]; }\n' "${BATS_TEST_DIRNAME}" > "${BATS_TEST_TMPDIR}/probe.bats"
  INFRA_VERBOSE=1 INFRA_BANNER=off INFRA_ASCII=1 DRY_RUN=1 NO_COLOR=1 run "$(command -v bats)" "${BATS_TEST_TMPDIR}/probe.bats"
  [ "${status}" -eq 0 ]
}

@test "every test file loads clean-env" {
  run grep -L '^load clean-env$' "${BATS_TEST_DIRNAME}"/*.bats
  [ -z "${output}" ]
}

@test "a script run by a test that loads clean-env prints no ▷ line, though the caller exported INFRA_VERBOSE=1" {
  printf '#!/usr/bin/env bats\nload "%s/clean-env"\n@test probe { run bash -c '"'"'source "$1/scripts/lib/common.sh"; lib_init; run_read echo hi'"'"' _ "%s/.."; [ "${output}" = hi ]; }\n' "${BATS_TEST_DIRNAME}" "${BATS_TEST_DIRNAME}" > "${BATS_TEST_TMPDIR}/probe2.bats"
  INFRA_VERBOSE=1 run "$(command -v bats)" "${BATS_TEST_TMPDIR}/probe2.bats"
  [ "${status}" -eq 0 ]
}
