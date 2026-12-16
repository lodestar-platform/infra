#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# Static checks of the production runbook, which lives in four docs/operations/setup/production-*.md files plus
# section 10 of teardown.md and section 11 of troubleshooting.md (DOC is their concatenation, in the runbook's
# order; links are resolved per source file): links resolve, code blocks parse in bash and zsh, and the
# style rules hold (no comments, braced variables, printf, an Expect line after every block, no real values).

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  OPS="${ROOT}/docs/operations"
  PARTS=("${OPS}/setup/production-project-and-state.md" "${OPS}/setup/production-envs-prod.md" "${OPS}/setup/production-add-ons-and-checks.md" "${OPS}/setup/production-secrets-and-variables.md")
  # section 10 is the last section of teardown.md, section 11 the last of troubleshooting.md
  awk '/^## 10\. /{on=1} on' "${OPS}/teardown.md" > "${BATS_TEST_TMPDIR}/10.md"
  awk '/^## 11\. /{on=1} on' "${OPS}/troubleshooting.md" > "${BATS_TEST_TMPDIR}/11.md"
  # the source file of each piece, to resolve its relative links from the right folder
  PIECES=("${PARTS[@]}" "${BATS_TEST_TMPDIR}/10.md" "${BATS_TEST_TMPDIR}/11.md")
  PIECEDIRS=("${OPS}/setup" "${OPS}/setup" "${OPS}/setup" "${OPS}/setup" "${OPS}" "${OPS}")
  DOC="${BATS_TEST_TMPDIR}/production-runbook.md"
  for f in "${PIECES[@]}"; do cat "${f}"; printf '\n'; done > "${DOC}"
}

# usage: blocks <dir>: writes every ```bash block of the runbook to <dir>/NNN.sh
blocks() {
  mkdir -p "$1"
  awk -v d="$1" '
    /^```bash$/ { n++; f = sprintf("%s/%03d.sh", d, n); on = 1; next }
    /^```$/ && on { on = 0; close(f); next }
    on { print > f }
  ' "${DOC}"
}

# GitHub heading slug
slug() { tr '[:upper:]' '[:lower:]' | sed -E 's/[`]//g; s/[^a-z0-9 _-]//g; s/ /-/g'; }

@test "the runbook exists and has a block per step" {
  [ -f "${DOC}" ]
  blocks "${BATS_TEST_TMPDIR}/b"
  [ "$(find "${BATS_TEST_TMPDIR}/b" -mindepth 1 -maxdepth 1 | wc -l)" -gt 30 ]
}

@test "every relative link resolves, anchors included" {
  [ -s "${BATS_TEST_TMPDIR}/10.md" ] && [ -s "${BATS_TEST_TMPDIR}/11.md" ]
  for i in "${!PIECES[@]}"; do
    while IFS= read -r link; do
      path="${link%%#*}"
      anchor=""
      [[ "${link}" == *"#"* ]] && anchor="${link#*#}"
      target="${PIECEDIRS[i]}/${path}"
      [ -z "${path}" ] && target="${PIECES[i]}"
      [ -e "${target}" ] || { echo "broken link in ${PIECES[i]}: ${link}"; return 1; }
      if [ -n "${anchor}" ] && [[ "${target}" == *.md ]]; then
        grep -E '^#{1,6} ' "${target}" | sed -E 's/^#+ +//' | while IFS= read -r h; do printf '%s\n' "${h}" | slug; done | grep -qxF -- "${anchor}" \
          || { echo "missing anchor in ${PIECES[i]}: ${link}"; return 1; }
      fi
    done < <(grep -oE '\]\([^)]+\)' "${PIECES[i]}" | sed -E 's/^\]\(//; s/\)$//' | grep -vE '^(https?:|mailto:)')
  done
}

@test "the operations README and the setup index link to the production runbook" {
  grep -qF '](setup/production-project-and-state.md)' "${OPS}/README.md"
  grep -qF '](production-project-and-state.md)' "${OPS}/setup/README.md"
}

@test "every code block passes bash -n" {
  blocks "${BATS_TEST_TMPDIR}/b"
  for f in "${BATS_TEST_TMPDIR}"/b/*.sh; do bash -n "${f}" || { echo "bash -n failed: ${f}"; return 1; }; done
}

@test "every code block passes zsh -n" {
  command -v zsh >/dev/null || skip "zsh not installed"
  blocks "${BATS_TEST_TMPDIR}/b"
  for f in "${BATS_TEST_TMPDIR}"/b/*.sh; do zsh -n "${f}" || { echo "zsh -n failed: ${f}"; return 1; }; done
}

@test "no comments, no echo, braced variables outside single quotes" {
  blocks "${BATS_TEST_TMPDIR}/b"
  for f in "${BATS_TEST_TMPDIR}"/b/*.sh; do
    if grep -nE '^[[:space:]]*#' "${f}"; then echo "comment in ${f}"; return 1; fi
    if grep -nE '(^|[|;&(]|[[:space:]])echo[[:space:]]' "${f}"; then echo "echo in ${f}"; return 1; fi
    if sed -E "s/'[^']*'//g" "${f}" | grep -nE '\$[A-Za-z_]'; then echo "unbraced variable in ${f}"; return 1; fi
  done
}

@test "every code block is followed by an Expect line" {
  run awk '
    /^```bash$/ { on = 1; next }
    /^```$/ && on { on = 0; wait = 1; blk = NR; next }
    wait && NF { if ($0 !~ /^Expect/) { print "block ending at line " blk " is followed by: " $0; bad = 1 } wait = 0 }
    END { exit bad }
  ' "${DOC}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "no real identifiers: no long digit runs, no e-mail, no key material" {
  run ! grep -nE '[0-9]{9,}|[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.(com|org|net|io)|BEGIN .*PRIVATE|ghp_|gho_' "${DOC}"
}

@test "the add-count arithmetic matches the L4.3 inventory of 51 for 2 services and 3 keys, less the 13 moved to bootstrap/prod" {
  [ "$((9 + 4 + 2 + 2 + 3 + 2 + 1))" -eq 23 ]
  [ "$((23 + 13 + 6 * 2 + 3))" -eq 51 ]
  [ "$((23 + 10 * 2 + 3))" -eq 46 ]
  [ "$((23 + 10 * 3 + 4))" -eq 57 ]
  grep -qF 'N = 23 + 10 * S + K' "${DOC}"
  grep -qF 'K = 4, so N = 23 + 30 + 4 = 57' "${DOC}"
  grep -qF '"$(( 23 + 10 * S + K ))"' "${DOC}"
}

@test "the bootstrap/prod count: 7 APIs, 3 state, 11 planner, 1 custom role and 16 applier resources make 38" {
  [ "$((7 + 3 + 11 + 1 + 16))" -eq 38 ]
  grep -qF 'Plan: 38 to add, 0 to change, 0 to destroy.' "${DOC}"
  grep -qF 'Apply complete! Resources: 38 added, 0 changed, 0 destroyed.' "${DOC}"
  block="$(sed -n '/^cat > bootstrap\/prod\/terraform.tfvars <<EOF$/,/^EOF$/p' "${DOC}")"
  required="$(awk '/^variable "/ {n = $2; gsub(/"/, "", n); d = 0} /^  default / {d = 1} /^}/ && n != "" {if (!d) print n; n = ""}' "${ROOT}/bootstrap/prod/variables.tf")"
  [ "$(wc -l <<<"${required}")" -ge 5 ]
  for v in ${required} github_owner_id applier_enabled planner_admits_apply; do
    grep -qE "^${v} +=" <<<"${block}" || { echo "the tfvars block lacks ${v}"; return 1; }
  done
}

@test "the add-count awk groups a sample plan by module" {
  out="$(printf '%s\n' \
    '  # module.project.google_project_service.this["a.googleapis.com"] will be created' \
    '  # module.github_wif["web"].google_iam_workload_identity_pool.this will be created' \
    '  # module.github_wif["web"].google_iam_workload_identity_pool_provider.this will be created' \
    '  # module.gke.google_container_cluster.this will be updated in-place' \
    | awk '/ will be created$/ {split($2, a, "."); print a[1] "." a[2]}' | LC_ALL=C sort | LC_ALL=C uniq -c | tr -s ' ')"
  [ "${out}" = $' 2 module.github_wif["web"]\n 1 module.project' ]
}

@test "every directory with a lock file is listed in dependabot.yml" {
  cd "${ROOT}"
  missing=""
  while IFS= read -r d; do
    d="/${d%/.terraform.lock.hcl}"
    case "${d}" in
      /modules/*) grep -qE '^      - /modules/\*$' .github/dependabot.yml || missing="${missing} ${d}" ;;
      *) grep -qE "^      - ${d}\$" .github/dependabot.yml || missing="${missing} ${d}" ;;
    esac
  done < <(find bootstrap envs modules -name .terraform.lock.hcl -not -path '*/.terraform/*')
  [ -z "${missing}" ] || { echo "not in dependabot.yml:${missing}"; return 1; }
}
