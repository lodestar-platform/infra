#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# The workflows read each CI secret and variable by its new name only (task I8e2): `${{ secrets.NEW }}`.
# tests/fixtures/live-names.tsv is the table: kind, new name, old name (which no workflow may name), GitHub environment.
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  TSV="${ROOT}/tests/fixtures/live-names.tsv"
  WF=("${ROOT}/.github/workflows/plan.yml" "${ROOT}/.github/workflows/apply.yml" "${ROOT}/.github/workflows/drift.yml")
}

@test "every secret and variable a workflow reads is a new name that the table lists" {
  for f in "${WF[@]}"; do
    while read -r kind new; do
      n="$(awk -F'\t' -v k="${kind}" -v n="${new}" '$1==k && $2==n' "${TSV}" | wc -l)"
      [ "${n}" -ge 1 ] || { echo "${f}: ${kind} ${new} is not in the table"; return 1; }
    done < <(grep -oE '(^|[^-])(secrets|vars)\.[A-Za-z_]+' "${f}" | sed -E 's/^[^sv]//' | grep -v '^vars\.APPLY_MODE$' | sort -u | sed -E 's/^secrets\./secret /; s/^vars\./variable /')
  done
}

@test "every table row is read by some workflow" {
  while IFS=$'\t' read -r kind new _; do
    [[ "${kind}" == '#'* ]] && continue
    k=secrets; [ "${kind}" = variable ] && k=vars
    grep -qE "${k}\.${new}\b" "${WF[@]}" || { echo "${kind} ${new} is read by no workflow"; return 1; }
  done <"${TSV}"
}

@test "the table has 23 secrets and 4 variables, and one new name per row and environment" {
  [ "$(awk -F'\t' '$1=="secret"' "${TSV}" | wc -l)" -eq 23 ]
  [ "$(awk -F'\t' '$1=="variable"' "${TSV}" | wc -l)" -eq 4 ]
  [ "$(awk -F'\t' '$1!~/^#/ {print $2}' "${TSV}" | sort | uniq -d | wc -l)" -eq 0 ]
  [ -z "$(awk -F'\t' '$1!~/^#/ && $2 !~ /^GCP_(APPS|PROD)_/' "${TSV}")" ]
}

@test "no workflow names any old secret or variable, and the old APPLY_ENABLED is gone" {
  while IFS=$'\t' read -r kind new old _; do
    [[ "${kind}" == '#'* ]] && continue
    run ! grep -E "\b${old}\b" "${WF[@]}"
  done <"${TSV}"
  run ! grep -E 'APPLY_ENABLED|TF_PROD_|GCP_CI_' "${WF[@]}"
}

@test "the environments of the workflows are apply-apps and apply-prod, and the job ids are plan-apps and drift-apps" {
  [ "$(grep -hE '^ +environment:' "${WF[@]}" | sed 's/^ *//' | sort -u | tr '\n' ' ')" = "environment: apply-apps environment: apply-prod " ]
  grep -qx '  plan-apps:' "${ROOT}/.github/workflows/plan.yml"
  grep -qx '  drift-apps:' "${ROOT}/.github/workflows/drift.yml"
  run ! grep -E '^  (plan|drift):' "${ROOT}/.github/workflows/plan.yml" "${ROOT}/.github/workflows/drift.yml"
  run ! grep -E 'infra-apply-(apps|prod)' "${WF[@]}"
}

@test "APPLY_MODE is read bare: unset is neither apply nor plan, so only the notice job runs" {
  [ "$(grep -c '^  APPLY_MODE: \${{ vars.APPLY_MODE }}$' "${ROOT}/.github/workflows/apply.yml")" -eq 1 ]
  # every test of the mode compares it with 'apply' or 'plan' (or runs the notice job on != both)
  run ! grep -E 'vars\.APPLY_MODE' <<<"$(grep -vE "vars\.APPLY_MODE (==|!=) '(apply|plan)'|^  APPLY_MODE: |^ *#|^ *echo " "${ROOT}/.github/workflows/apply.yml")"
}
