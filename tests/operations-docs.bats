#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# Proves that the split of the old operations runbook into docs/operations/ lost nothing: every fenced block, Expect
# line, table row and heading of the pre-split file (tests/fixtures/operations-runbook.pre-split.md, a committed
# copy so a shallow clone needs no git history) is in the new set. Also: links resolve, blocks parse, no new style
# violations. Since I8c the new set is the category folders of docs/operations/ (setup/, deploy/ and the single files).

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  # The fixture minus what was retired with the old settings script: the "Not managed by OpenTofu" line, 13.4 (its dry run and apply), and 9.2 and 9.4 (rewritten: they
  # no longer run the template script on the organization's repositories) with the section 9 intro.
  OLD="${BATS_TEST_TMPDIR}/pre-split.md"
  awk '
    /^## 9\./ { print; skip = 1; next }
    /^### 9\.[1356]/ { skip = 0 }
    /^### 9\.[24]/ { skip = 1 }
    /^## / && !/^## 9\./ { skip = 0 }
    /^### 13\.4/ { skip = 1 }
    /^Not managed by OpenTofu: GitHub settings stay/ { next }
    !skip
  ' "${BATS_TEST_DIRNAME}/fixtures/operations-runbook.pre-split.md" > "${OLD}"
  NEWDIR="${ROOT}/docs/operations"
  mapfile -t NEW < <(find "${NEWDIR}" -name '*.md' | sort)
  SETUP="${NEWDIR}/setup"
  DEPLOY="${NEWDIR}/deploy"
  # the production runbook's four topic files, in reading order
  PROD=("${SETUP}/production-project-and-state.md" "${SETUP}/production-envs-prod.md" "${SETUP}/production-add-ons-and-checks.md" "${SETUP}/production-secrets-and-variables.md")
}

# usage: blocks <file>...: one line per fenced block, newlines replaced by a form feed
blocks() {
  awk '
    /^```/ { if (on) { print buf; on = 0 } else { on = 1; buf = "" } next }
    on { buf = buf $0 "\f" }
  ' "$@"
}

# usage: outside <file>...: the lines that are not inside a fenced block
outside() {
  awk 'FNR == 1 { on = 0 } /^```/ { on = !on; next } !on' "$@"
}

# usage: bashfiles <dir>: writes every ```bash block of the new set to <dir>/<file>-NNN.sh
bashfiles() {
  mkdir -p "$1"
  for doc in "${NEW[@]}"; do
    awk -v d="$1" -v p="$(realpath --relative-to="${NEWDIR}" "${doc}" | sed -E 's/\.md$//; s|/|_|g')" '
      /^```bash$/ { n++; f = sprintf("%s/%s-%03d.sh", d, p, n); on = 1; next }
      /^```/ && on { on = 0; close(f); next }
      on { print > f }
    ' "${doc}"
  done
}

# GitHub heading slug
slug() { tr '[:upper:]' '[:lower:]' | sed -E 's/[`]//g; s/[^a-z0-9 _-]//g; s/ /-/g'; }

# usage: headings <file>...: heading text without its number
headings() { outside "$@" | grep -E '^#{1,6} ' | sed -E 's/^#+ +//; s/^[0-9]+(\.[0-9]+)*\.? +//' | LC_ALL=C sort -u; }

@test "the new set exists, the retired pages are gone, the pointers are short, cloudflare.md is not written yet" {
  for f in README glossary ci-applier-roles operate debug teardown troubleshooting; do
    [ -f "${NEWDIR}/${f}.md" ] || { echo "missing: ${f}.md"; return 1; }
  done
  for f in README workstation gcp-foundation gke-cluster github-identity cluster-bootstrap-and-secrets github-settings-and-export \
    ci-identity production-project-and-state production-envs-prod production-add-ons-and-checks production-secrets-and-variables; do
    [ -f "${SETUP}/${f}.md" ] || { echo "missing: setup/${f}.md"; return 1; }
  done
  for f in README ci-apply-flow ci-apply-rollout state-import-apply first-import gke-hardening; do
    [ -f "${DEPLOY}/${f}.md" ] || { echo "missing: deploy/${f}.md"; return 1; }
  done
  for f in workstation gcp-foundation gke github-identity opentofu moving-repositories; do
    [ ! -e "${NEWDIR}/${f}.md" ] || { echo "retired page still there: ${f}.md"; return 1; }
  done
  [ ! -e "${NEWDIR}/cloudflare.md" ]
  # a pointer is 5 to 15 lines and links its new place
  for f in docs/ci-identity-runbook.md docs/import-runbook.md docs/hardening-runbook.md docs/production-runbook.md \
    docs/operations/ci-applies.md docs/operations/secrets.md docs/operations/github-settings.md; do
    n="$(wc -l < "${ROOT}/${f}")"
    { [ "${n}" -ge 5 ] && [ "${n}" -le 15 ]; } || { echo "${f}: ${n} lines, not a pointer"; return 1; }
    grep -qE '^\| .*\]\(' "${ROOT}/${f}" || { echo "${f}: no section-to-topic table"; return 1; }
  done
  [ "$(wc -l < "${ROOT}/docs/operations-runbook.md")" -lt 30 ]
  grep -qF '](operations/README.md)' "${ROOT}/docs/operations-runbook.md"
}

@test "each folder's README is its index: every topic is linked once, and nothing else" {
  for dir in "${SETUP}" "${DEPLOY}"; do
    [ "$(head -1 "${dir}/README.md")" = "# $(basename "${dir}" | sed 's/^./\U&/')" ] || { echo "${dir}: the first heading is not the category name"; return 1; }
    find "${dir}" -maxdepth 1 -name '*.md' ! -name README.md -printf '%f\n' > "${BATS_TEST_TMPDIR}/files"
    outside "${dir}/README.md" | sed -nE 's/^\|[^[]*\[[a-z0-9-]+\.md\]\(([a-z0-9-]+\.md)\).*/\1/p' > "${BATS_TEST_TMPDIR}/linked"
    [ "$(sort "${BATS_TEST_TMPDIR}/linked" | uniq -d | wc -l)" -eq 0 ] || { echo "${dir}: a topic is linked twice"; return 1; }
    run diff <(sort "${BATS_TEST_TMPDIR}/files") <(sort "${BATS_TEST_TMPDIR}/linked")
    echo "${output}"
    [ "${status}" -eq 0 ]
  done
}

@test "N10.1: a single-file category is under 800 lines, a folder topic under 650, a folder only where one file would pass 800" {
  for f in operate debug teardown troubleshooting; do
    [ "$(wc -l < "${NEWDIR}/${f}.md")" -lt 800 ] || { echo "${f}.md is 800 lines or more: make it a folder"; return 1; }
  done
  for dir in "${SETUP}" "${DEPLOY}"; do
    total=0
    for f in "${dir}"/*.md; do
      [ "$(basename "${f}")" = README.md ] && continue
      n="$(wc -l < "${f}")"
      [ "${n}" -lt 650 ] || { echo "${f}: ${n} lines, split it"; return 1; }
      total=$((total + n))
    done
    [ "${total}" -gt 800 ] || { echo "${dir}: ${total} lines in all, it fits one file"; return 1; }
  done
}

@test "the section map: every moved H2 is in its file, once" {
  [ "$(wc -l < "${BATS_TEST_DIRNAME}/operations-docs.sections.txt")" -gt 80 ]
  while IFS='|' read -r src h2 dest; do
    [ -f "${NEWDIR}/${dest}" ] || { echo "no such file: ${dest}"; return 1; }
    n="$(outside "${NEWDIR}/${dest}" | grep -cxF -e "## ${h2}" -e "### ${h2}" || true)"
    [ "${n}" -eq 1 ] || { echo "${src}: '${h2}' is ${n} times in ${dest}"; return 1; }
  done < "${BATS_TEST_DIRNAME}/operations-docs.sections.txt"
}

# The only intended edits to code blocks (zsh does not treat # as a comment by default, echo is against the rules, and a
# bare <placeholder> is a redirect in zsh, so four placeholders became quoted variables set on the line before):
# the three comment lines of the 9.1 vars-file block moved to prose before it, and `echo "exit=$?"` became printf.
# Phase 5 (final review): the 12.4 secrets block reads the planner's outputs from bootstrap/, where it moved, since
# envs/apps no longer has CI_WIF_PROVIDER or CI_SERVICE_ACCOUNT.
# Removing the owner-transfer transition dropped the repository-name and subject-prefix inputs from the old runbook's
# blocks (the secrets, the tfvars lines and the prefix export): the sed lines below delete or rewrite exactly those.
# The old prose, Expect and table lines it rewrote are listed verbatim in operations-docs.edited.txt.
# Applied to the old blocks before comparing, so any OTHER block change still fails.
oldblocks() {
  blocks "${OLD}" | sed \
    -e "s/grep -q '^ci_github_repository ' [^[:cntrl:]]*\f//" \
    -e "s/grep -q '^ci_sub_claim_prefix ' [^[:cntrl:]]*\f//" \
    -e 's/set_secret TF_GITHUB_REPOSITORY github_repository\f//' \
    -e 's/set_secret TF_SUB_CLAIM_PREFIX sub_claim_prefix\f//' \
    -e 's/set_secret TF_CI_GITHUB_REPOSITORY ci_github_repository\f//' \
    -e 's/set_secret TF_CI_SUB_CLAIM_PREFIX ci_sub_claim_prefix\f//' \
    -e 's/set_secret TF_CI_GITHUB_REPO_ID ci_github_repo_id\f//' \
    -e 's/github_repository   = "${GH_REPO}"\f//' \
    -e 's/sub_claim_prefix    = "${SUB_PREFIX}"\f//' \
    -e "s/export LODESTAR_SUB_PREFIX=[^[:cntrl:]]*\f//" \
    -e 's/printf '"'"'%s\\n'"'"' "${LODESTAR_REPO_ID}" "${LODESTAR_SUB_PREFIX}"/printf '"'"'%s\\n'"'"' "${LODESTAR_REPO_ID}"/' \
    -e "s/tofu -chdir=envs\/apps import 'module.github_wif.google_service_account_iam_member.drift[^[:cntrl:]]*\f//" \
    -e 's/\bGCP_CI_WIF_PROVIDER\b/GCP_APPS_PLANNER_WIF_PROVIDER/g' \
    -e 's/\bGCP_CI_SA\b/GCP_APPS_PLANNER_SA/g' \
    -e 's/\bTF_PROJECT_ID\b/GCP_APPS_PROJECT_ID/g' \
    -e 's/\bTF_PROJECT_NUMBER\b/GCP_APPS_PROJECT_NUMBER/g' \
    -e 's/\bTF_BILLING_ACCOUNT\b/GCP_APPS_BILLING_ACCOUNT/g' \
    -e 's/\bTF_BUDGET_ID\b/GCP_APPS_BUDGET_ID/g' \
    -e 's/\bTF_BUDGET_DISPLAY_NAME\b/GCP_APPS_BUDGET_DISPLAY_NAME/g' \
    -e 's/\bTF_GITHUB_OWNER_ID\b/GCP_APPS_GITHUB_OWNER_ID/g' \
    -e 's/\bTF_GITHUB_REPO_ID\b/GCP_APPS_GITHUB_REPO_ID/g' \
    -e 's/\bTF_STATE_BUCKET\b/GCP_APPS_STATE_BUCKET/g' \
    -e 's/\bTF_STATE_KMS_KEY_ID\b/GCP_APPS_STATE_KMS_KEY_ID/g' \
    -e 's/\bTF_REGION\b/GCP_APPS_REGION/g' \
    -e 's/\bTF_ZONE\b/GCP_APPS_ZONE/g' \
    -e 's/make secrets\f/make secrets-check\f/' \
    -e 's/# Repository variables\f//' \
    -e 's/# Environment variables (the same provider, a different deployer each)\f//' \
    -e 's/# Script input, never sent as a variable: the production reviewer (you)\f//' \
    -e 's/tofu -chdir=envs\/apps output -raw CI_WIF_PROVIDER/tofu -chdir=bootstrap output -raw ci_workload_identity_provider/' \
    -e 's/tofu -chdir=envs\/apps output -raw CI_SERVICE_ACCOUNT/tofu -chdir=bootstrap output -raw ci_service_account/' \
    -e 's/echo "exit=\$?"/printf '"'"'exit=%s\\n'"'"' "$?"/g' \
    -e 's|gh run rerun <run-id> --repo "${GH_REPO}"|RUN_ID="paste-the-run-id-here"\fgh run rerun "${RUN_ID}" --repo "${GH_REPO}"|' \
    -e 's|gh run view <run-id> --repo "${GH_REPO}"|RUN_ID="paste-a-run-id-here"\fgh run view "${RUN_ID}" --repo "${GH_REPO}"|' \
    -e 's|git push origin <commit>:refs/heads/main|COMMIT="paste-the-commit-sha-here"\fgit push origin "${COMMIT}:refs/heads/main"|' \
    -e 's|gh secret set RELEASE_APP_PRIVATE_KEY --env release --repo "${GH_REPO}" < ~/Downloads/<the-file>.private-key.pem \\\f  \&\& rm -f ~/Downloads/<the-file>.private-key.pem|KEY_FILE="${HOME}/Downloads/paste-the-file-name.private-key.pem"\fgh secret set RELEASE_APP_PRIVATE_KEY --env release --repo "${GH_REPO}" < "${KEY_FILE}" \\\f  \&\& rm -f "${KEY_FILE}"|'
}

@test "every fenced block of the old file (with the documented edits) is still in the new set, verbatim, once" {
  oldblocks | LC_ALL=C sort > "${BATS_TEST_TMPDIR}/old"
  # The runbook-origin topics repeat 11 blocks of the stage pages (the runbooks were outside this file before the move), so
  # they are left out here (production-runbook.bats and the section tests cover them); section 12 of the hardening file is
  # stage-page text and stays in.
  stage=()
  for f in "${NEW[@]}"; do
    case "${f}" in
      "${SETUP}/ci-identity.md" | "${SETUP}"/production-*.md | "${DEPLOY}/first-import.md" | "${DEPLOY}/gke-hardening.md") ;;
      *) stage+=("${f}") ;;
    esac
  done
  section "${DEPLOY}/gke-hardening.md" '^## 12\. ' > "${BATS_TEST_TMPDIR}/s12.md"
  blocks "${stage[@]}" "${BATS_TEST_TMPDIR}/s12.md" | LC_ALL=C sort > "${BATS_TEST_TMPDIR}/new"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/old")" -gt 100 ]
  run env LC_ALL=C comm -23 "${BATS_TEST_TMPDIR}/old" "${BATS_TEST_TMPDIR}/new"
  echo "${output}" | tr '\f' '~' | head -20
  [ -z "${output}" ]
  run env LC_ALL=C comm -12 "${BATS_TEST_TMPDIR}/old" <(uniq -d "${BATS_TEST_TMPDIR}/new")
  echo "${output}" | tr '\f' '~' | head -20
  [ -z "${output}" ]
}

@test "every prose line of the old file is in the new set, except the listed intended edits" {
  # Allowlist of old lines that were intentionally rewritten: the intro and the hardening and CI-identity pointers
  # (relative links gained ../), the production pointer (its "below" is gone and its link gained ../), and the
  # numbered Contents list (now the section map table).
  # Phase 5: the "CI never applies" line of section 11, corrected to the CI-applies model.
  # Also two lines that name the echo line of the 5.4 probe, which became a printf line (the second is a table row;
  # the table test has its own substitution for it).
  allow=(
    "| \`wget: bad port '8080;'\` in the NetworkPolicy probe | the \`;\` of \`...:8080; echo \"exit=\$?\"\` reached \`wget\` as part of the URL | put \`echo \"exit=\$?\"\` on its own line (5.4) |"
    'backslash from another paste route gives the same result. Keep `echo "exit=$?"` on its own line, as above. The result of probe B is only valid if the failure'
    '[`import-runbook.md`](import-runbook.md), [`hardening-runbook.md`](hardening-runbook.md) and'
    '[`production-runbook.md`](production-runbook.md) (the separate production project and cluster). It collects the'
    'The production project and its regional cluster are built by [`production-runbook.md`](production-runbook.md),'
    "which reuses the commands of sections 5, 7, 8 and 12 below with production's names."
    'API. The detail and the acceptance rules are in [`hardening-runbook.md`](hardening-runbook.md); this is the'
    'the identity and the rollback are in [`ci-identity-runbook.md`](ci-identity-runbook.md); this is the command'
    '(section 10). Every command here is run by hand; CI never holds credentials and never applies.'
  )
  outside "${OLD}" | grep -v '^[[:space:]]*$' > "${BATS_TEST_TMPDIR}/oldp"
  outside "${NEW[@]}" > "${BATS_TEST_TMPDIR}/newp"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/oldp")" -gt 800 ]
  bad=0
  while IFS= read -r line; do
    grep -qxF -- "${line}" "${BATS_TEST_TMPDIR}/newp" && continue
    [[ "${line}" =~ ^[0-9]+\.\ \[.*\]\(#[a-z0-9-]+\)$ ]] && continue
    skip=0
    for a in "${allow[@]}"; do [ "${line}" = "${a}" ] && skip=1; done
    grep -qxF -- "${line}" "${BATS_TEST_DIRNAME}/operations-docs.edited.txt" && skip=1
    [ "${skip}" = 1 ] && continue
    echo "dropped or edited: ${line}"
    bad=1
  done < "${BATS_TEST_TMPDIR}/oldp"
  [ "${bad}" -eq 0 ]
}

@test "every Expect line of the old file is in the new set" {
  outside "${OLD}" | grep -E '^Expect' | grep -vxFf "${BATS_TEST_DIRNAME}/operations-docs.edited.txt" | LC_ALL=C sort > "${BATS_TEST_TMPDIR}/old"
  outside "${NEW[@]}" | grep -E '^Expect' | LC_ALL=C sort > "${BATS_TEST_TMPDIR}/new"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/old")" -gt 60 ]
  run env LC_ALL=C comm -23 "${BATS_TEST_TMPDIR}/old" "${BATS_TEST_TMPDIR}/new"
  echo "${output}"
  [ -z "${output}" ]
}

@test "every table row of the old file is in the new set" {
  # One intended edit: the fix column of the bad-port row names the printf line that replaced the echo line.
  outside "${OLD}" | grep -E '^\|' | sed -e 's/put `echo "exit=\$?"` on its own line (5.4)/put `printf '"'"'exit=%s\\n'"'"' "$?"` on its own line (5.4)/' | grep -vxFf "${BATS_TEST_DIRNAME}/operations-docs.edited.txt" | LC_ALL=C sort > "${BATS_TEST_TMPDIR}/old"
  outside "${NEW[@]}" | grep -E '^\|' | LC_ALL=C sort > "${BATS_TEST_TMPDIR}/new"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/old")" -gt 50 ]
  run env LC_ALL=C comm -23 "${BATS_TEST_TMPDIR}/old" "${BATS_TEST_TMPDIR}/new"
  echo "${output}"
  [ -z "${output}" ]
}

@test "every heading of the old file is a heading in the new set" {
  headings "${OLD}" > "${BATS_TEST_TMPDIR}/old"
  headings "${NEW[@]}" > "${BATS_TEST_TMPDIR}/new"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/old")" -gt 60 ]
  run env LC_ALL=C comm -23 "${BATS_TEST_TMPDIR}/old" "${BATS_TEST_TMPDIR}/new"
  echo "${output}"
  [ -z "${output}" ]
}

@test "every relative link resolves, anchors included" {
  for doc in "${NEW[@]}" "${ROOT}/docs/ci-identity-runbook.md" "${ROOT}/docs/import-runbook.md" "${ROOT}/docs/hardening-runbook.md" \
    "${ROOT}/docs/production-runbook.md" "${ROOT}/README.md" "${ROOT}/docs/operations-runbook.md" "${ROOT}/bootstrap/README.md" "${ROOT}/bootstrap/prod/README.md"; do
    while IFS= read -r link; do
      path="${link%%#*}"
      anchor=""
      [[ "${link}" == *"#"* ]] && anchor="${link#*#}"
      target="$(dirname "${doc}")/${path}"
      [ -z "${path}" ] && target="${doc}"
      [ -e "${target}" ] || { echo "broken link in ${doc}: ${link}"; return 1; }
      if [ -n "${anchor}" ] && [[ "${target}" == *.md ]]; then
        outside "${target}" | grep -E '^#{1,6} ' | sed -E 's/^#+ +//' | while IFS= read -r h; do printf '%s\n' "${h}" | slug; done | grep -qxF -- "${anchor}" \
          || { echo "missing anchor in ${doc}: ${link}"; return 1; }
      fi
    done < <(outside "${doc}" | grep -oE '\]\([^)]+\)' | sed -E 's/^\]\(//; s/\)$//' | grep -vE '^(https?:|mailto:)')
  done
}

@test "every bash block passes bash -n" {
  bashfiles "${BATS_TEST_TMPDIR}/b"
  [ "$(find "${BATS_TEST_TMPDIR}/b" -mindepth 1 -maxdepth 1 | wc -l)" -gt 100 ]
  for f in "${BATS_TEST_TMPDIR}"/b/*.sh; do bash -n "${f}" || { echo "bash -n failed: ${f}"; return 1; }; done
}

@test "every bash block passes zsh -n" {
  command -v zsh >/dev/null || skip "zsh not installed"
  bashfiles "${BATS_TEST_TMPDIR}/b"
  for f in "${BATS_TEST_TMPDIR}"/b/*.sh; do zsh -n "${f}" || { echo "zsh -n failed: ${f}"; return 1; }; done
}

@test "no code block has a comment line (a #! line aside) or an echo" {
  blocks "${NEW[@]}" | tr '\f' '\n' > "${BATS_TEST_TMPDIR}/all"
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/all")" -gt 500 ]
  run grep -nE '^[[:space:]]*#([^!]|$)|(^|[|;&(]|[[:space:]])echo[[:space:]]' "${BATS_TEST_TMPDIR}/all"
  echo "${output}"
  [ "${status}" -eq 1 ]
}

# usage: section <file> <heading-regex>: the lines from the matching heading to the next heading of the same or a
# higher level, outside fenced blocks included
section() {
  awk -v re="$2" '
    /^```/ { fence = !fence }
    !fence && /^#+ / { lvl = length($1); if (on && lvl <= start) on = 0; if ($0 ~ re) { on = 1; start = lvl } }
    on
  ' "$1"
}

# usage: links_resolve <file>...: every relative link of each file exists, and every anchor is a heading there
links_resolve() {
  for doc in "$@"; do
    while IFS= read -r link; do
      path="${link%%#*}"
      anchor=""
      [[ "${link}" == *"#"* ]] && anchor="${link#*#}"
      target="$(dirname "${doc}")/${path}"
      [ -z "${path}" ] && target="${doc}"
      [ -e "${target}" ] || { echo "broken link in ${doc}: ${link}"; return 1; }
      if [ -n "${anchor}" ] && [[ "${target}" == *.md ]]; then
        outside "${target}" | grep -E '^#{1,6} ' | sed -E 's/^#+ +//' | while IFS= read -r h; do printf '%s\n' "${h}" | slug; done | grep -qxF -- "${anchor}" \
          || { echo "missing anchor in ${doc}: ${link}"; return 1; }
      fi
    done < <(outside "${doc}" | grep -oE '\]\([^)]+\)' | sed -E 's/^\]\(//; s/\)$//' | grep -vE '^(https?:|mailto:)')
  done
}

@test "CI applies: its ten sections and Manual actions exist, each in its category, and the links and anchors resolve, the design file included" {
  for n in 1 2 3 4 5; do
    outside "${DEPLOY}/ci-apply-flow.md" | grep -qE "^## ${n}\. " || { echo "missing section ${n} in ci-apply-flow.md"; return 1; }
  done
  for n in 8 9 10; do
    outside "${DEPLOY}/ci-apply-rollout.md" | grep -qE "^## ${n}\. " || { echo "missing section ${n} in ci-apply-rollout.md"; return 1; }
  done
  for n in 6 7; do
    outside "${NEWDIR}/debug.md" | grep -qE "^## ${n}\. " || { echo "missing section ${n} in debug.md"; return 1; }
  done
  outside "${NEWDIR}/operate.md" | grep -qx '## Manual actions'
  grep -qF '](../../designs/2026-11-28-ci-applies.md)' "${DEPLOY}/ci-apply-flow.md"
  links_resolve "${DEPLOY}/ci-apply-flow.md" "${DEPLOY}/ci-apply-rollout.md" "${NEWDIR}/debug.md" "${NEWDIR}/operate.md" \
    "${SETUP}/ci-identity.md" "${DEPLOY}/gke-hardening.md" "${ROOT}/bootstrap/README.md" "${ROOT}/bootstrap/prod/README.md"
}

@test "CI applies rollout: every step names its expected Plan: line, and the exact counts are there" {
  doc="${DEPLOY}/ci-apply-rollout.md"
  for n in 1 2 3 4 5; do
    s="$(section "${doc}" "^### Step ${n}: ")"
    [ -n "${s}" ] || { echo "missing rollout step ${n}"; return 1; }
    grep -qE '`Plan: [0-9]+ to ' <<<"${s}" || { echo "step ${n} names no Plan: line"; return 1; }
  done
  r="$(section "${doc}" '^## 9\. ')"
  for line in \
    'Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.' \
    'Plan: 10 to import, 0 to add, 1 to change, 0 to destroy.' \
    'Plan: 0 to add, 0 to change, 0 to destroy, 10 to forget.' \
    'Plan: 16 to add, 1 to change, 0 to destroy.' \
    'Plan: 0 to add, 1 to change, 0 to destroy, 0 to replace.' \
    'Plan: 38 to add, 0 to change, 0 to destroy.'; do
    grep -qF -- "${line}" <<<"${r}" || { echo "missing: ${line}"; return 1; }
  done
  grep -qF 'Plan: 38 to add, 0 to change, 0 to destroy.' "${PROD[@]}"
}

@test "CI applies: the exit codes, the issue, the superseded rule, force-unlock and the risks are covered" {
  flow="${DEPLOY}/ci-apply-flow.md"
  rollout="${DEPLOY}/ci-apply-rollout.md"
  debug="${NEWDIR}/debug.md"
  for code in 0 1 4 5 6; do grep -qE "^\| ${code} \| " "${debug}" || { echo "exit code ${code} missing"; return 1; }; done
  grep -qF 'Apply failed in envs/<root>' "${debug}"
  grep -qF 'stale: re-run the workflow' "${flow}"
  grep -qF 'no plan: re-run the workflow' "${debug}"
  grep -qF 'approve prod after that run has applied apps' "${flow}"
  grep -qF 'force-unlock "${LOCK_ID}"' "${debug}"
  grep -qF 'bootstrap changed: apply by hand (docs/operations/ci-applies.md)' "${rollout}"
  grep -qF '](../ci-applier-roles.md#not-enforced-by-iam)' "${rollout}"
  grep -qF 'A detection control for the CI identities' "${rollout}"
  grep -qF 'Per-secret grants' "${rollout}"
}

@test "README: CI applies after approval, a Break-glass section, and no \"never from CI\"" {
  run ! grep -qiF 'never from CI' "${ROOT}/README.md"
  run ! grep -qF 'never runs' "${ROOT}/README.md"
  grep -qx '## Applying' "${ROOT}/README.md"
  grep -qx '### Break-glass' "${ROOT}/README.md"
  grep -qF '](docs/operations/deploy/ci-apply-flow.md)' "${ROOT}/README.md"
}

@test "github-identity.md 6.8 covers the five gaps of L4.8" {
  s="$(section "${SETUP}/github-identity.md" '^### 6\.8 ')"
  for phrase in 'Why the plan file is deleted' 'Check the variable names afterwards' 'How to undo' \
    "The env file's variables" 'The `remove_default_node_pool` warning'; do
    grep -qF -- "**${phrase}" <<<"${s}" || { echo "6.8 lacks: ${phrase}"; return 1; }
  done
  grep -qF '](../README.md#the-env-file-and-the-private-folder)' <<<"${s}"
  grep -qF '](../deploy/ci-apply-' <<<"${s}"
}

@test "the by-hand env-root applies point at the CI flow, and the bootstrap READMEs name their CI identities" {
  for f in "${DEPLOY}/gke-hardening.md" "${SETUP}/github-identity.md"; do
    grep -qF 'ci-apply-rollout.md#step-' "${f}" || { echo "no pointer to the CI flow in ${f}"; return 1; }
    grep -qF 'stay valid' "${f}" || { echo "no 'stay valid' line in ${f}"; return 1; }
  done
  grep -qF 'stay valid' "${DEPLOY}/state-import-apply.md"
  grep -qF 'ci-apply-rollout.md#step-' "${PROD[@]}"
  grep -qF 'stay valid' "${PROD[@]}"
  run ! grep -qF 'grants its own planner' "${ROOT}/bootstrap/README.md" "${ROOT}/bootstrap/prod/README.md"
  grep -qF 'tofu-applier' "${ROOT}/bootstrap/README.md"
  grep -qF 'tofu-applier' "${ROOT}/bootstrap/prod/README.md"
  grep -qF '`bootstrap` output `applier_service_account`' "${SETUP}/ci-identity.md"
  run ! grep -qF 'envs/apps output -raw CI_' "${SETUP}/ci-identity.md"
}

@test "the secrets nothing reads point to their deletion section, and the computed prod counts are marked" {
  for f in "${DEPLOY}/ci-apply-rollout.md" "${SETUP}/ci-identity.md"; do
    grep -qF 'operate.md#10-after-the-transition-is-removed' "${f}" || { echo "no removal line in ${f}"; return 1; }
  done
  [ "$(cat "${PROD[@]}" | grep -cF 'computed from the config, not yet observed in a real plan')" -ge 2 ]
  [ "$(cat "${DEPLOY}/ci-apply-flow.md" "${DEPLOY}/ci-apply-rollout.md" | grep -cF 'computed from the config, not yet observed in a real plan')" -ge 2 ]
}

# usage: list_len <file> <local name>: the number of quoted items in that one-line list local
list_len() { grep -E "^ +${2} += \[" "$1" | grep -oE '"[^"]*"' | wc -l; }

# usage: imports <imports.tf>: the number of resource instances its import blocks import
imports() {
  local f="$1" n=0 fe
  while IFS= read -r fe; do
    case "${fe}" in
      *local.planner_import*) n=$((n + 1)) ;;
      *local.planner_project_roles*) n=$((n + $(list_len "${f}" planner_project_roles))) ;;
      *) echo "unknown for_each: ${fe}" >&2; return 1 ;;
    esac
  done < <(awk '/^import \{/ {on = 1} on && /for_each/ {print; on = 0}' "${f}")
  printf '%s\n' "${n}"
}

# usage: applier_adds <roles json>: the gcp-ci-applier resources for that root (single resources plus one per role)
applier_adds() {
  local single per
  single="$(awk '/^resource "/ {r = 1; fe = 0; next} r && /^  for_each/ {fe = 1} r && /^}/ {if (!fe) n++; r = 0} END {print n}' "${ROOT}/modules/gcp-ci-applier/main.tf")"
  per="$(jq '(.project_roles | length) + (.iam_admin_roles | length) + (.billing_roles | length)' "$1")"
  printf '%s\n' "$((single + per))"
}

# usage: para <file> <start> <end>: the lines from the one starting with <start> up to (not including) <end>
para() { awk -v a="$2" -v b="$3" 'index($0, b) == 1 && on {exit} index($0, a) == 1 {on = 1} on' "$1"; }

@test "the rollout counts are derived from the code: 2a imports, 2b forgets, 2c and prod adds" {
  doc="${DEPLOY}/ci-apply-rollout.md"
  imp="$(imports "${ROOT}/bootstrap/imports.tf")"
  [ "${imp}" -gt 0 ]
  adds="$(applier_adds "${ROOT}/modules/gcp-ci-applier/roles/apps.json")"
  s2a="$(para "${doc}" '**2a.' '**2b.')"
  s2b="$(para "${doc}" '**2b.' '**2c.')"
  s2c="$(para "${doc}" '**2c.' '**2d.')"
  grep -qF "Plan: ${imp} to import, 0 to add, 1 to change, 0 to destroy." <<<"${s2a}" || { echo "2a: not ${imp} to import"; return 1; }
  grep -qF "Resources: ${imp} imported, 0 added, 1 changed, 0 destroyed." <<<"${s2a}"
  grep -qF "Plan: 0 to add, 0 to change, 0 to destroy, ${imp} to forget." <<<"${s2b}" || { echo "2b: not ${imp} to forget"; return 1; }
  grep -qF "Resources: 0 added, 0 changed, 0 destroyed, ${imp} forgotten." <<<"${s2b}"
  grep -qF "Plan: ${adds} to add, 1 to change, 0 to destroy." <<<"${s2c}" || { echo "2c: not ${adds} to add"; return 1; }
  grep -qF "Resources: ${adds} added, 1 changed, 0 destroyed." <<<"${s2c}"
  apis="$(grep -E '^  for_each = toset\(\[' "${ROOT}/bootstrap/prod/main.tf" | grep -oE '"[^"]*"' | wc -l)"
  prod="$((apis + 3 + imp + 1 + 1 + $(applier_adds "${ROOT}/modules/gcp-ci-applier/roles/prod.json")))"
  grep -qF "Plan: ${prod} to add, 0 to change, 0 to destroy." <<<"$(section "${doc}" '^### Step 5: ')" || { echo "step 5: not ${prod}"; return 1; }
  grep -qF "Plan: ${prod} to add, 0 to change, 0 to destroy." "${PROD[@]}"
  grep -qF "Resources: ${prod} added, 0 changed, 0 destroyed." "${PROD[@]}"
}

# A grep on tofu's output breaks when a color code sits before the text (bold "Plan:" hides it from '^Plan:'), so a piped
# tofu command that prints a plan, state or log carries -no-color. state list, output and state show print no color.
# In a table row the cell separator is a bare |, and a pipe inside a code span is written \|, so a table row counts
# only \| as a pipe; any other line counts |.
tofu_pipes_without_no_color() {
  local cmd='(tofu|terraform)( +-[^ ]+)* +(plan|apply|destroy|show|import|refresh|init)( |$|\\|\|)'
  grep -nHE "${cmd}" "$@" | grep -v -- '-no-color' | while IFS= read -r hit; do
    local text="${hit#*:*:}"
    if [[ "${text}" == '|'* ]]; then
      grep -qE "${cmd}.*\\\\\|" <<<"${text}" || continue
    else
      grep -qE "${cmd}.*\|" <<<"${text}" || continue
    fi
    printf '%s\n' "${hit}"
  done
}

@test "the -no-color scan flags piped plan commands, in prose and in tables, and nothing else" {
  f="${BATS_TEST_TMPDIR}/d.md"
  cat >"${f}" <<'MD'
tofu -chdir=bootstrap plan -input=false 2>&1 | grep -E '^Plan:'
tofu -chdir=bootstrap plan -input=false -no-color 2>&1 | grep -E '^Plan:'
tofu -chdir=envs/apps state list | grep x
| step | `tofu plan -input=false 2>&1 \| grep '^Plan:'` |
| step | `tofu plan -input=false -no-color 2>&1 \| grep '^Plan:'` |
| a local `tofu plan` piped to `tail` prints nothing | cause | fix |
MD
  run tofu_pipes_without_no_color "${f}"
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == *":1:tofu -chdir=bootstrap plan -input=false 2>&1"* ]]
  [[ "${lines[1]}" == *":4:| step | \`tofu plan -input=false 2>&1"* ]]
}

@test "piped tofu commands in the docs use -no-color" {
  cd "${ROOT}"
  local files=() f
  shopt -s globstar nullglob
  for f in docs/**/*.md README.md bootstrap/**/*.md github/**/*.md modules/**/*.md; do files+=("${f}"); done
  run tofu_pipes_without_no_color "${files[@]}"
  [ -z "${output}" ] || { printf 'piped tofu command without -no-color:\n%s\n' "${output}" >&2; return 1; }
}
