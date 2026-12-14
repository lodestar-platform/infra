#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# The workflows read each CI secret and variable by its new name, else the old one (task I8e1): `${{ secrets.NEW || secrets.OLD }}`.
# tests/fixtures/live-names.tsv is the table: kind, new name, old name, GitHub environment. I8e2 drops the old names and this file's third column.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  TSV="${ROOT}/tests/fixtures/live-names.tsv"
  MODE="(vars.APPLY_MODE || (vars.APPLY_ENABLED == 'true' && 'apply' || vars.APPLY_ENABLED == 'plan' && 'plan' || 'off'))"
  WF=("${ROOT}/.github/workflows/plan.yml" "${ROOT}/.github/workflows/apply.yml" "${ROOT}/.github/workflows/drift.yml")
}

# usage: without_mode <file>: the workflow with the APPLY_MODE expression removed
without_mode() { sed -e "s/$(sed 's/[][\.*^$/|&]/\\&/g' <<<"${MODE}")/MODE/g" "$1"; }

@test "every secret and variable is read only inside a NEW || OLD pair that the table lists" {
  for f in "${WF[@]}"; do
    t="$(without_mode "${f}")"
    # no read outside a pair: removing the pairs leaves no secrets.X or vars.X
    run ! grep -E '(secrets|vars)\.[A-Za-z_]+' <<<"$(sed -E 's/(secrets|vars)\.[A-Z_]+ \|\| (secrets|vars)\.[A-Z_]+//g' <<<"${t}")"
    while read -r kind new kind2 old; do
      [ "${kind}" = "${kind2}" ]
      n="$(awk -F'\t' -v k="${kind}" -v n="${new}" -v o="${old}" '$1==k && $2==n && $3==o' "${TSV}" | wc -l)"
      [ "${n}" -ge 1 ] || { echo "${f}: pair ${kind} ${new} || ${old} is not in the table"; return 1; }
    done < <(grep -oE '(secrets|vars)\.[A-Z_]+ \|\| (secrets|vars)\.[A-Z_]+' <<<"${t}" | sed -E 's/secrets\./secret /g; s/vars\./variable /g; s/ \|\| / /')
  done
}

@test "every table row is read by some workflow, as the pair and as a bare old name nowhere" {
  while IFS=$'\t' read -r kind new old _; do
    [[ "${kind}" == '#'* ]] && continue
    k=secrets; [ "${kind}" = variable ] && k=vars
    grep -qF "${k}.${new} || ${k}.${old}" "${WF[@]}" || { echo "${kind} ${new} || ${old} is read by no workflow"; return 1; }
  done <"${TSV}"
}

@test "the table has 23 secrets and 4 variables, and one new name per row and environment" {
  [ "$(awk -F'\t' '$1=="secret"' "${TSV}" | wc -l)" -eq 23 ]
  [ "$(awk -F'\t' '$1=="variable"' "${TSV}" | wc -l)" -eq 4 ]
  [ "$(awk -F'\t' '$1!~/^#/ {print $2}' "${TSV}" | sort | uniq -d | wc -l)" -eq 0 ]
  [ -z "$(awk -F'\t' '$1!~/^#/ && $2 !~ /^GCP_(APPS|PROD)_/' "${TSV}")" ]
}

@test "no env key of a workflow is a bare old name, and the missing-check loops name the new ones" {
  while IFS=$'\t' read -r kind new old _; do
    [[ "${kind}" == '#'* ]] && continue
    run ! grep -E "^ +${old}: " "${WF[@]}"
  done <"${TSV}"
  run ! grep -E '^ +(for name in )?.*\b(TF_PROJECT_ID|TF_STATE_BUCKET|GCP_CI_SA|TF_PROD_CI_SA)\b.*; do' "${WF[@]}"
}

# The expression is run, not just compared: GitHub's || and && return an operand like Python's or and and, an unset variable is ''.
mode() { # usage: mode <APPLY_MODE> <APPLY_ENABLED>
  local e
  e="$(sed -nE 's/^  APPLY_MODE: \$\{\{ (.*) \}\}$/\1/p' "${ROOT}/.github/workflows/apply.yml")"
  [ -n "${e}" ]
  [ "(${e})" = "(${MODE})" ] || [ "${e}" = "${MODE}" ]
  python3 -I -c '
import sys
e=sys.argv[1].replace("vars.APPLY_MODE","M").replace("vars.APPLY_ENABLED","E").replace("||"," or ").replace("&&"," and ")
print(eval(e,{"__builtins__":{}},{"M":sys.argv[2],"E":sys.argv[3]}))' "${e}" "$1" "$2"
}

@test "APPLY_MODE unset: APPLY_ENABLED true is apply, plan is plan, false and unset are off" {
  [ "$(mode '' true)" = apply ]
  [ "$(mode '' plan)" = plan ]
  [ "$(mode '' false)" = off ]
  [ "$(mode '' '')" = off ]
  [ "$(mode '' anything)" = off ]
}

@test "APPLY_MODE set wins over APPLY_ENABLED, and an unknown value is neither apply nor plan" {
  for e in true plan false ''; do
    [ "$(mode off "${e}")" = off ]
    [ "$(mode plan "${e}")" = plan ]
    [ "$(mode apply "${e}")" = apply ]
  done
  [ "$(mode true plan)" = true ]
}

@test "the apply jobs and steps test the mode only through the one expression or env.APPLY_MODE" {
  run ! grep -n 'APPLY_ENABLED' <<<"$(without_mode "${ROOT}/.github/workflows/apply.yml" | grep -v '^ *#')"
  [ "$(grep -c "APPLY_MODE: \${{ ${MODE} }}" "${ROOT}/.github/workflows/apply.yml")" -eq 1 ]
}
