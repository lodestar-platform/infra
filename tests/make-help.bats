#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# A bare `make` lists the commands and runs no gate; every .PHONY target has a help row.
# No test runs a bare make or a gate: a default goal of check would run bats and recurse.

bats_require_minimum_version 1.5.0

setup() { cd "${BATS_TEST_DIRNAME}/.." || return 1; }

@test "the default goal is the help recipe: a dry run shows no gate" {
  run --separate-stderr make -n --no-print-directory
  [ "${status}" -eq 0 ]
  [[ "${lines[0]}" == "printf 'Available Makefile commands:"* ]]
  # every line is a printf or one of its row arguments: nothing else (no gate) would run
  for l in "${lines[@]}"; do [[ "${l}" == printf* || "${l}" =~ ^[[:space:]]+[a-z-]+\ \".*\"[[:space:]]*\\?$ ]]; done
}

@test "make help prints the header first" {
  run --separate-stderr make --no-print-directory help
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "Available Makefile commands:" ]
}

@test "help rows match the .PHONY targets, except help itself" {
  phony="$(sed -n '0,/^\.PHONY: /s///p;' Makefile | tr ' ' '\n' | grep -vx help | grep . | sort)"
  rows="$(make --no-print-directory help 2>/dev/null | tail -n +2 | awk 'NF {print $1}' | sort)"
  [ -n "${phony}" ]
  [ "${phony}" = "$(printf '%s\n' "${rows}" | grep -vx help)" ]
  for r in ${rows}; do make -n --no-print-directory "${r}" >/dev/null; done
}

@test "make help lists only the new target names, not the old aliases" {
  rows="$(make --no-print-directory help 2>/dev/null | awk 'NF {print $1}')"
  for old in validate tflint checkov shellcheck secrets actions tools-dry-run; do
    run ! grep -qx "${old}" <<<"${rows}"
  done
  for new in tofu-validate tofu-lint policy-check scripts-lint secrets-check actions-check; do grep -qx "${new}" <<<"${rows}"; done
}

# Each alias prints one warning line on stderr, then runs the new target. make -n shows the delegation without running a gate.
@test "every old target name is an alias: warning on stderr, then the new target" {
  while read -r old new; do
    run --separate-stderr make -n --no-print-directory "${old}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"echo '⚠ make ${old} is now make ${new} (the old name goes on 2027-01-15)' >&2"* ]]
    [[ "${output}" == *"${new}"* ]]
  done <<'PAIRS'
validate tofu-validate
tflint tofu-lint
checkov policy-check
shellcheck scripts-lint
secrets secrets-check
actions actions-check
tools-dry-run tools DRY_RUN=1
PAIRS
}

@test "an alias really prints the one warning line on stderr and runs the new target (tools-dry-run)" {
  run --separate-stderr make --no-print-directory tools-dry-run
  [ "${status}" -eq 0 ]
  [ "${stderr}" = "⚠ make tools-dry-run is now make tools DRY_RUN=1 (the old name goes on 2027-01-15)" ]
}

@test "make tools DRY_RUN=1 passes --dry-run to tools.sh, a plain make tools does not" {
  run make -n --no-print-directory tools DRY_RUN=1
  [[ "${output}" == *"scripts/tools.sh --dry-run install"* ]]
  run make -n --no-print-directory tools
  [[ "${output}" == *"scripts/tools.sh install"* ]]
}
