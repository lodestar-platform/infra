#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# N6.4: envs/apps and envs/prod hand the GitHub variables out in one map output, github_variables. The UPPER_SNAKE
# outputs stay until 2027-01-15, deprecated, so the keys of the map are exactly the old output names.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
}

old_outputs() { grep -oE '^output "[A-Z][A-Z0-9_]*"' "${ROOT}/envs/$1/outputs.tf" | cut -d'"' -f2 | LC_ALL=C sort; }
map_keys() { sed -n '/^output "github_variables" {/,/^}/p' "${ROOT}/envs/$1/outputs.tf" | grep -oE '^    [A-Z][A-Z0-9_]* +=' | awk '{print $1}' | LC_ALL=C sort; }

@test "github_variables has the keys of the old outputs, in envs/apps and envs/prod" {
  for e in apps prod; do
    want="$(old_outputs "${e}")"
    [ "$(wc -l <<<"${want}")" -eq 8 ]
    [ "$(map_keys "${e}")" = "${want}" ] || { echo "${e}: the keys differ"; diff <(echo "${want}") <(map_keys "${e}"); false; }
  done
}

@test "each key of github_variables is the same expression as its old output's value" {
  for e in apps prod; do
    for k in $(old_outputs "${e}"); do
      old="$(sed -n "/^output \"${k}\" {/,/^}/p" "${ROOT}/envs/${e}/outputs.tf" | sed -nE 's/^  value +=  *//p')"
      new="$(sed -n '/^output "github_variables" {/,/^}/p' "${ROOT}/envs/${e}/outputs.tf" | sed -nE "s/^    ${k} +=  *//p")"
      [ -n "${old}" ] && [ "${old}" = "${new}" ] || { echo "${e} ${k}: '${old}' vs '${new}'"; false; }
    done
  done
}

@test "every old output says it is deprecated until 2027-01-15, and tflint ignores its name until then" {
  for e in apps prod; do
    for k in $(old_outputs "${e}"); do
      block="$(grep -B2 -A2 "^output \"${k}\" {" "${ROOT}/envs/${e}/outputs.tf")"
      grep -qF '# tflint-ignore: terraform_naming_convention' <<<"${block}" || { echo "${e} ${k}: no tflint-ignore"; false; }
      grep -qF 'Deprecated name, removed on or after 2027-01-15' <<<"${block}" || { echo "${e} ${k}: no removal date"; false; }
      grep -qF 'description = "Deprecated (until 2027-01-15): use github_variables. ' <<<"${block}" || { echo "${e} ${k}: description"; false; }
    done
  done
}

@test "tflint's terraform_naming_convention is on, and only those outputs are ignored" {
  grep -A2 'rule "terraform_naming_convention"' "${ROOT}/.tflint.hcl" | grep -qF 'enabled = true'
  [ "$(git -C "${ROOT}" grep -c 'tflint-ignore: terraform_naming_convention' -- '*.tf' | awk -F: '{s += $2} END {print s}')" -eq 16 ]
}
