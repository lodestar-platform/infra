#!/usr/bin/env bash
# Decide whether a root's plan job has work: reads changed file paths on stdin, writes run=true|false
# to $GITHUB_OUTPUT. Usage: git diff --name-only HEAD^1 HEAD | scripts/ci-changed.sh <apps|prod|github>
# apps: envs/apps/, modules/. prod: envs/prod/, bootstrap/prod/, modules/. github: github/, modules/github-repository/,
# scripts/github-*.sh and scripts/ci-github-inputs.sh (not the other modules). All: this script, plan.yml, ci-plan.sh,
# lib/redaction.sh, ci-plan-policy.sh and ci-plan-encrypted.sh.
# A manual run (workflow_dispatch) always plans.
set -Eeuo pipefail

root="${1:?usage: ci-changed.sh <apps|prod|github>}"
case "${root}" in
  apps) own='^envs/apps/' ;;
  prod) own='^(envs/prod|bootstrap/prod)/' ;;
  github) own='^(github/|modules/github-repository/|scripts/(github-[a-z-]+|ci-github-inputs)\.sh$)' ;;
  *)
    echo "unknown root: ${root}" >&2
    exit 2
    ;;
esac
shared='^(modules/|scripts/(ci-plan|ci-changed|lib/redaction|ci-plan-policy|ci-plan-encrypted)\.sh$|\.github/workflows/plan\.yml$)'
if [[ "${root}" == github ]]; then shared='^(scripts/(ci-plan|ci-changed|lib/redaction|ci-plan-policy|ci-plan-encrypted)\.sh$|\.github/workflows/plan\.yml$)'; fi

run=false
if [[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch ]]; then
  run=true
else
  while IFS= read -r f; do
    if [[ "${f}" =~ ${own} || "${f}" =~ ${shared} ]]; then run=true; fi
  done
fi
echo "run=${run}" >>"${GITHUB_OUTPUT:-/dev/null}"
