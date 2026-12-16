#!/usr/bin/env bash
# Decide whether a root's plan job has work: read changed file paths on stdin, write run=true|false to $GITHUB_OUTPUT.
#
# Usage: git diff --name-only HEAD^1 HEAD | scripts/ci-changed.sh <apps|prod|github>
#        scripts/ci-changed.sh -h | --help   (usage on stdout, exit 0)
# Env: GITHUB_EVENT_NAME (workflow_dispatch always plans), GITHUB_OUTPUT (where run=... goes; default
# /dev/null).
# Exit codes: 0 done (run=true or run=false written); 1 no root argument (bash's own ${1:?} message); 2 unknown root.
#
# apps: envs/apps/, modules/. prod: envs/prod/, bootstrap/prod/, modules/. github: github/, modules/github-repository/,
# scripts/github-*.sh and scripts/ci-github-inputs.sh (not the other modules). All: this script, plan.yml, ci-plan.sh,
# lib/redaction.sh, ci-plan-policy.sh and ci-plan-encrypted.sh.
# A manual run (workflow_dispatch) always plans.
#
# stdout: none (run=true or run=false goes to $GITHUB_OUTPUT; a message goes to stderr)
#
# standard S04: a CI script: it never sources scripts/lib/common.sh (C08), so -h reads its own header inline.
# standard S24: no run banner: a CI step helper that only writes the step output run=true|false to $GITHUB_OUTPUT;
#   the workflow log names the step.
# standard S31: the root is a positional argument checked with ${1:?}, not need_env or need_file (no library).
# standard S50, S51: no ERR trap and no cleanup registry: no library, and it creates nothing to clean up.
# standard S55: a missing root argument exits 1 with bash's own ${1:?} message (frozen: the workflows call it),
#   where the standard says 2; an unknown root exits 2.
set -Eeuo pipefail

usage() { awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }
case "${1:-}" in
  -h | --help) usage && exit 0 ;;
esac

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
