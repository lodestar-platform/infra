#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031 # bats runs each @test in its own subshell, so an export is per test by design
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/ci-plan.sh against a stub tofu on PATH: nothing here reaches a cloud API.
# The stub writes a recognisable value into its plan output and into the attribute values of the JSON,
# so the tests can prove neither reaches stdout, stderr or the summary.
#   TOFU_FAIL   init, plan, show, long, sa or nested: that step exits 1 and prints error lines
#               (long: one 300-character Error line that contains the project id in the middle;
#               leaf: the Error line names every leaf of the fake services JSON
#               sa: the Error line names REDACT_SA; nested: it names TF_VAR_nested, which contains the project id)
#               show writes its plan text and Error line to STDERR, as the real tofu does
#               api: a Google API headline with a resource path, an email, an IP and a numeric id after its first ": "
#   TOFU_CODE   exit code of plan (default 2)
#   TOFU_EMPTY  show answers a plan with no resource changes
#   TOFU_PLAN_JSON  show answers with this file (a tests/fixtures/plans/*.json plan)
# Without -no-color the stub colours its error lines, so a missing flag shows up as an escape character.
# Every negative assertion uses `run !` (a bare `! cmd` in the middle of a test never fails it).

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  SCRIPT="${ROOT}/scripts/ci-plan.sh"
  D="${BATS_TEST_TMPDIR}"
  mkdir -p "${D}/bin"
  cat > "${D}/bin/tofu" <<'STUB'
#!/usr/bin/env bash
args=" $* "
esc=$'\033[31m'; off=$'\033[0m'
if [[ "$args" == *" -no-color "* ]]; then esc=""; off=""; fi
err() { printf '%sError: %s%s\n' "$esc" "$1" "$off"; }
if [[ "$args" == *" init "* ]]; then
  if [[ -n "${TOFU_NEED_MASK:-}" && -z "${REDACT_LEAF_1:-}" ]]; then err 'tofu ran before the leaves were registered'; exit 1; fi
  if [[ "${TOFU_FAIL:-}" == init ]]; then err 'backend ***masked*** failed'; echo "  detail SENTINEL-DETAIL"; exit 1; fi
  echo "Initializing SENTINEL-INIT"; exit 0
fi
if [[ "$args" == *" plan "* ]]; then
  if [[ "${TOFU_FAIL:-}" == plan ]]; then err 'reading ***masked*** failed'; echo "  detail SENTINEL-DETAIL"; exit 1; fi
  if [[ "${TOFU_FAIL:-}" == leaf ]]; then err "denied for acme-SENTINEL/shop-SENTINEL, owner 424242 and prefix repo:acme-SENTINEL@424242/shop-SENTINEL@777"; exit 1; fi
  if [[ "${TOFU_FAIL:-}" == sa ]]; then err "denied for ${REDACT_SA}"; exit 1; fi
  if [[ "${TOFU_FAIL:-}" == nested ]]; then err "see ${TF_VAR_nested}"; exit 1; fi
  if [[ "${TOFU_FAIL:-}" == api ]]; then
    err "reading bucket: googleapi: Error 404: projects/SENTINEL-PATH/buckets/b not found for SENTINEL-MAIL@example.invalid at 192.0.2.77, id 98765432109"
    exit 1
  fi
  if [[ "${TOFU_FAIL:-}" == long ]]; then
    pad="$(printf 'x%.0s' $(seq 1 300))"
    err "${pad} ${TF_VAR_project_id} ${pad}"
    echo "  detail SENTINEL-DETAIL"; exit 1
  fi
  echo "  + name = SENTINEL-PLAN"
  for a in "$@"; do case "$a" in -out=*) echo opaque > "${a#-out=}" ;; esac; done
  exit "${TOFU_CODE:-2}"
fi
if [[ "$args" == *" show "* ]]; then
  if [[ "${TOFU_FAIL:-}" == show ]]; then echo "  + name = SENTINEL-SHOW" >&2; err 'show failed' >&2; exit 1; fi
  if [[ -n "${TOFU_PLAN_JSON:-}" ]]; then cat "${TOFU_PLAN_JSON}"; exit 0; fi
  if [[ -n "${TOFU_ADDR:-}" ]]; then
    printf '{"resource_changes":[{"address":"module.x.this[\\"%s:pull_request\\"]","change":{"actions":["create"]}},{"address":"module.x.that[\\"%s\\"]","change":{"actions":["update"]}}]}\n' "${TF_VAR_project_id}" "${REDACT_LEAF_1}"; exit 0
  fi
  if [[ -n "${TOFU_FORGET:-}" ]]; then
    printf '{"resource_changes":[{"address":"module.ci_planner.google_service_account_iam_member.wif[\\"%s:pull_request\\"]","change":{"actions":["forget"]}}]}\n' "${TOFU_FORGET}"; exit 0
  fi
  if [[ -n "${TOFU_INJECT:-}" ]]; then
    jq -n '{resource_changes: [{address: "module.x.this[\"##[warning]x ::stop-commands::x `<!-- ``` \n y&>\"]",
      change: {actions: ["create"]}}]}'; exit 0
  fi
  if [[ -n "${TOFU_IMPORT:-}" ]]; then
    cat <<'JSON'
{"resource_changes":[
 {"address":"module.r.github_repository.a","change":{"actions":["no-op"],"importing":{"id":"SENTINEL-ID"},"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.r.github_repository.b","change":{"actions":["update"],"importing":{"id":"SENTINEL-ID"},"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.r.github_repository.c","change":{"actions":["create"]}},
 {"address":"module.r.github_repository.d","change":{"actions":["no-op"]}}
]}
JSON
    exit 0
  fi
  if [[ -n "${TOFU_RS:-}" ]]; then
    case "$TOFU_RS" in
      hidden) b='{"name":"r","bypass_actors":[]}'; f='{"name":"r","bypass_actors":[{"actor_id":7}]}'; t=github_repository_ruleset ;;
      other) b='{"name":"r","bypass_actors":[]}'; f='{"name":"q","bypass_actors":[{"actor_id":7}]}'; t=github_repository_ruleset ;;
      visible) b='{"name":"r","bypass_actors":[{"actor_id":1}]}'; f='{"name":"r","bypass_actors":[{"actor_id":7}]}'; t=github_repository_ruleset ;;
      nonruleset) b='{"name":"r","bypass_actors":[]}'; f='{"name":"r","bypass_actors":[{"actor_id":7}]}'; t=github_repository ;;
    esac
    printf '{"resource_changes":[{"address":"module.r.%s.x","type":"%s","change":{"actions":["update"],"before":%s,"after":%s}}]}\n' "$t" "$t" "$b" "$f"; exit 0
  fi
  if [[ -n "${TOFU_EMPTY:-}" ]]; then echo '{"resource_changes":[]}'; exit 0; fi
  cat <<'JSON'
{"resource_changes":[
 {"address":"module.a.google_x.one","change":{"actions":["create"],"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.a.google_x.two[\"k\"]","change":{"actions":["update"],"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.b.google_y.three","change":{"actions":["delete","create"],"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.b.google_y.four","change":{"actions":["delete"]}},
 {"address":"module.b.google_y.five","change":{"actions":["no-op"]}},
 {"address":"module.b.data.google_z.six","change":{"actions":["read"]}}
]}
JSON
  exit 0
fi
exit 0
STUB
  chmod +x "${D}/bin/tofu"
  export PATH="${D}/bin:${PATH}"
  export RUNNER_TEMP="${D}"
  export GITHUB_OUTPUT="${D}/out"
  export TF_VAR_project_id="SENTINEL-PROJECT-4242"
  export TF_VAR_zone="europe-west1-b"
  export REDACT_SA="sa-SENTINEL@example.invalid"
  : > "${GITHUB_OUTPUT}"
}

@test "the summary holds counts and addresses with actions, and nothing else" {
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 1 to add, 1 to change, 1 to destroy, 1 to replace." ]
  [ "$(sed -n 3p "${D}/summary.md")" = '```text' ]
  grep -qxF -- '- module.a.google_x.one: create' "${D}/summary.md"
  grep -qxF -- '- module.b.google_y.three: delete, create' "${D}/summary.md"
  [ "$(tail -n 1 "${D}/summary.md")" = '```' ]
  run ! grep -q 'five\|six' "${D}/summary.md"
  run ! grep -q SENTINEL "${D}/summary.md"
  grep -qx 'exitcode=2' "${GITHUB_OUTPUT}"
}

@test "imports are counted and listed, with addresses and actions only" {
  TOFU_IMPORT=1 run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 2 to import, 1 to add, 1 to change, 0 to destroy, 0 to replace." ]
  grep -qxF -- '- module.r.github_repository.a: import' "${D}/summary.md"
  grep -qxF -- '- module.r.github_repository.b: import+update' "${D}/summary.md"
  grep -qxF -- '- module.r.github_repository.c: create' "${D}/summary.md"
  run ! grep -q 'github_repository.d\|SENTINEL' "${D}/summary.md"
}

@test "a ruleset update that only adds a bypass list is hidden: not counted, listed apart, exitcode 0" {
  TOFU_RS=hidden run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace. (1 ruleset bypass list(s) not visible to the read-only App)" ]
  grep -qxF -- '- module.r.github_repository_ruleset.x: bypass actors not visible to the read-only App' "${D}/summary.md"
  grep -qx 'exitcode=0' "${GITHUB_OUTPUT}"
}

@test "a bypass diff with another attribute diff, visible bypass actors before, or a non-ruleset type is a normal change" {
  for m in other visible nonruleset; do
    : > "${GITHUB_OUTPUT}"
    TOFU_RS=${m} run "${SCRIPT}" "${D}/summary.md"
    [ "${status}" -eq 0 ]
    [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 0 to add, 1 to change, 0 to destroy, 0 to replace." ]
    grep -qxF -- '- module.r.'"$( [ "${m}" = nonruleset ] && echo github_repository || echo github_repository_ruleset )"'.x: update' "${D}/summary.md"
    grep -qx 'exitcode=2' "${GITHUB_OUTPUT}"
  done
}

@test "nothing of the plan or of the init output is printed" {
  run "${SCRIPT}" "${D}/summary.md"
  out="${output}"
  run ! grep -q SENTINEL <<<"${out}"
}

@test "no changes reports exitcode 0 and no resource list" {
  TOFU_EMPTY=1 TOFU_CODE=0 run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qx 'exitcode=0' "${GITHUB_OUTPUT}"
  [ "$(cat "${D}/summary.md")" = "$(printf 'Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace.\n\nNo changes.')" ]
}

@test "a failing plan prints only the error line, uncoloured, and exits 1" {
  TOFU_FAIL=plan run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="${output}"
  grep -qF 'Error: reading ***masked*** failed' <<<"${out}"
  run ! grep -q 'SENTINEL' <<<"${out}"
  run ! grep -q $'\033' <<<"${out}"
}

@test "a failing init prints only the error line and exits 1" {
  TOFU_FAIL=init run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="${output}"
  grep -qF 'Error: backend' <<<"${out}"
  run ! grep -q 'SENTINEL' <<<"${out}"
  run ! grep -q $'\033' <<<"${out}"
}

@test "a long error line is not cut and its identifying value is redacted whole" {
  TOFU_FAIL=long run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="${output}"
  [ "$(grep -c '^Error: ' <<<"${out}")" -eq 1 ]
  grep -qF -- '*** xxx' <<<"${out}"
  run ! grep -q 'SENTINEL' <<<"${out}"
  run ! grep -q 'PROJECT' <<<"${out}"
  [ "$(grep "^Error: " <<<"${out}" | wc -c)" -gt 600 ]
}

@test "a failing show prints no plan text" {
  TOFU_FAIL=show run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="${output}"
  run ! grep -q 'SENTINEL' <<<"${out}"
}

@test "a failing show keeps its error line (stderr reaches the log) and still prints no plan text" {
  TOFU_FAIL=show run "${SCRIPT}" "${D}/summary.md"
  out="${output}"
  grep -qF 'Error: show failed' <<<"${out}"
}

@test "an API headline prints only its clause and its Error code" {
  TOFU_FAIL=api run --separate-stderr "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  [ -z "${stderr}" ]
  [ "$(grep -v '^::' <<<"${output}")" = "Error: reading bucket (Error 404)" ]
  for v in SENTINEL example.invalid 192.0.2.77 98765432109 projects/; do run ! grep -qF "${v}" <<<"${output}"; done
}

@test "REDACT_SA is replaced in an error line" {
  TOFU_FAIL=sa run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="${output}"
  grep -qxF 'Error: denied for ***' <<<"${out}"
  run ! grep -q 'SENTINEL' <<<"${out}"
}

@test "a value that contains another value is redacted whole, longest first" {
  export TF_VAR_nested="${TF_VAR_project_id}-suffix"
  TOFU_FAIL=nested run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="${output}"
  grep -qxF 'Error: see ***' <<<"${out}"
  run ! grep -q 'suffix' <<<"${out}"
}

@test "the plan file and the log are removed on exit" {
  run "${SCRIPT}" "${D}/summary.md"
  [ -z "$(find "${D}" -maxdepth 1 -name 'ci-plan.*')" ]
  TOFU_FAIL=plan run "${SCRIPT}" "${D}/summary.md"
  [ -z "$(find "${D}" -maxdepth 1 -name 'ci-plan.*')" ]
}

@test "a missing summary path is a usage error" {
  run "${SCRIPT}"
  [ "${status}" -ne 0 ]
}

# Fake services JSON: every value is a leaf that must be masked and redacted.
services_json() {
  cat <<'JSON'
{"shop":{"service_name":"shop-SENTINEL","github_repository":"acme-SENTINEL/shop-SENTINEL","github_owner_id":"424242","github_repo_id":"777","sub_claim_prefix":"repo:acme-SENTINEL@424242/shop-SENTINEL@777","deployer_account_id":"deployer-SENTINEL","secret_keys":["KEY_ONE_SENTINEL","KEY_TWO_SENTINEL"]}}
JSON
}

@test "every leaf of a structured input is masked before tofu runs, and owner and repo too" {
  TF_VAR_services="$(services_json)"
  export TF_VAR_services INFRA_MASK_JSON=TF_VAR_services
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  for leaf in shop-SENTINEL acme-SENTINEL/shop-SENTINEL 424242 777 repo:acme-SENTINEL@424242/shop-SENTINEL@777 \
    deployer-SENTINEL KEY_ONE_SENTINEL KEY_TWO_SENTINEL acme-SENTINEL; do
    grep -qxF "::add-mask::${leaf}" <<<"${output}"
  done
  run ! grep -v '^::add-mask::' <<<"${output}"
}

@test "the leaves are redacted from an error line, and the unmasked JSON is never printed" {
  TF_VAR_services="$(services_json)"
  export TF_VAR_services INFRA_MASK_JSON=TF_VAR_services
  TOFU_FAIL=leaf run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  out="$(grep -v '^::add-mask::' <<<"${output}")"
  grep -qxF 'Error: denied for ***, owner *** and prefix ***' <<<"${out}"
  run ! grep -q 'SENTINEL\|424242' <<<"${out}"
}

@test "invalid JSON in a masked input fails without printing it" {
  export TF_VAR_services="not json SENTINEL-BAD" INFRA_MASK_JSON=TF_VAR_services
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  run ! grep -q 'SENTINEL' <<<"${output}"
}

@test "without INFRA_MASK_JSON nothing is masked" {
  run "${SCRIPT}" "${D}/summary.md"
  run ! grep -q '::add-mask::' <<<"${output}"
}

@test "the summary file is redacted: a TF_VAR value and a leaf inside an address" {
  TF_VAR_services="$(services_json)"
  export TF_VAR_services INFRA_MASK_JSON=TF_VAR_services TOFU_ADDR=1
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qxF -- '- module.x.this["***:pull_request"]: create' "${D}/summary.md"
  run ! grep -q 'SENTINEL' "${D}/summary.md"
}

@test "masking happens before tofu init" {
  TF_VAR_services="$(services_json)"
  export TF_VAR_services INFRA_MASK_JSON=TF_VAR_services TOFU_NEED_MASK=1
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
}

@test "the escaped forms of a dotted repository name are masked" {
  export TF_VAR_services='{"a":{"github_repository":"own/my.repo"}}' INFRA_MASK_JSON=TF_VAR_services
  run "${SCRIPT}" "${D}/summary.md"
  grep -qxF '::add-mask::my\.repo' <<<"${output}"
  grep -qxF '::add-mask::my\\.repo' <<<"${output}"
}

@test "with INFRA_PLAN_OUT and INFRA_PLAN_JSON the plan file and its JSON are kept there" {
  INFRA_PLAN_OUT="${D}/kept.tfplan" INFRA_PLAN_JSON="${D}/kept.json" run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  [ "$(cat "${D}/kept.tfplan")" = opaque ]
  jq -e '.resource_changes | length == 6' "${D}/kept.json"
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 1 to add, 1 to change, 1 to destroy, 1 to replace." ]
  [ -z "$(find "${D}" -maxdepth 1 -name 'ci-plan.*')" ]
  run ! grep -q SENTINEL <<<"${output}"
}

@test "an address with workflow commands, markdown and a newline is rendered harmlessly" {
  TOFU_INJECT=1 run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  grep -qxF -- '- module.x.this["??[warning]x?::stop-commands::x????--???????y??"]: create' "${D}/summary.md"
  [ "$(grep -c '```' "${D}/summary.md")" -eq 2 ]
  run ! grep -q '##\|<\|&' "${D}/summary.md"
}

@test "INFRA_PLAN_OUT and INFRA_PLAN_JSON must be absolute paths" {
  INFRA_PLAN_OUT=rel.tfplan run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
  grep -qF 'must be absolute paths' <<<"${output}"
  INFRA_PLAN_JSON=rel.json run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 1 ]
}

@test "a state address holding the infra repo's subject prefix is redacted by REDACT_CI_SUB_CLAIM_PREFIX" {
  prefix="repo:acme-SENTINEL@424242/infra-SENTINEL@777777"
  export TOFU_FORGET="${prefix}" REDACT_CI_SUB_CLAIM_PREFIX="${prefix}" REDACT_CI_GITHUB_REPO_ID="777777"
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qxF -- '- module.ci_planner.google_service_account_iam_member.wif["***:pull_request"]: forget' "${D}/summary.md"
  run ! grep -qF -- "${prefix}" "${D}/summary.md"
  run ! grep -q 'SENTINEL\|777777' "${D}/summary.md"
}

@test "an empty REDACT_CI_* value is ignored: the summary is unchanged" {
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  cp "${D}/summary.md" "${D}/want.md"
  export REDACT_CI_SUB_CLAIM_PREFIX="" REDACT_CI_GITHUB_REPO_ID="" REDACT_CI_GITHUB_REPOSITORY=""
  run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  cmp "${D}/want.md" "${D}/summary.md"
  run ! grep -qF '***' "${D}/summary.md"
}

@test "redaction::redact() ignores an empty REDACT_* value" {
  . "${ROOT}/scripts/lib/redaction.sh"
  [ "$(printf 'repo:x@1/y@2 line\n' | REDACT_CI_GITHUB_REPO_ID="" redaction::redact)" = 'repo:x@1/y@2 line' ]
  [ "$(printf 'repo:x@1/y@2 line\n' | REDACT_CI_GITHUB_REPO_ID="2" redaction::redact)" = 'repo:x@1/y@*** line' ]
}

# Moves and output changes (fixtures in tests/fixtures/plans): a plan holding only these is a plan with changes.
FXP() { echo "${ROOT}/tests/fixtures/plans/$1.json"; }

@test "moves only: exitcode 2, every move listed, no value printed" {
  TOFU_PLAN_JSON="$(FXP moves)" run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qx 'exitcode=2' "${GITHUB_OUTPUT}"
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace, 2 to move." ]
  grep -qxF -- '- module.repo["a"].github_repository.this → module.repo["b"].github_repository.this: move' "${D}/summary.md"
  grep -qxF -- '- google_x.old → google_x.new: move' "${D}/summary.md"
  run ! grep -q SENTINEL "${D}/summary.md"
  run ! grep -q SENTINEL <<<"${output}"
}

@test "outputs only: exitcode 2, changed outputs listed, no-op ones and every value left out" {
  TOFU_PLAN_JSON="$(FXP outputs)" run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qx 'exitcode=2' "${GITHUB_OUTPUT}"
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace, 2 output changes." ]
  grep -qxF -- '- output github_variables: create' "${D}/summary.md"
  grep -qxF -- '- output secret_one: update' "${D}/summary.md"
  run ! grep -q 'kept\|SENTINEL' "${D}/summary.md"
  run ! grep -q SENTINEL <<<"${output}"
}

@test "moves and outputs: exitcode 2, both counted and listed" {
  TOFU_PLAN_JSON="$(FXP moves-outputs)" run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qx 'exitcode=2' "${GITHUB_OUTPUT}"
  [ "$(sed -n 1p "${D}/summary.md")" = "Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace, 2 to move, 2 output changes." ]
  grep -qxF -- '- google_x.old → google_x.new: move' "${D}/summary.md"
  grep -qxF -- '- output github_variables: create' "${D}/summary.md"
  [ "$(grep -c '```' "${D}/summary.md")" -eq 2 ]
}

@test "a hidden ruleset address that was moved still does not count: exitcode 0" {
  TOFU_PLAN_JSON="$(FXP hidden-moved)" run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qx 'exitcode=0' "${GITHUB_OUTPUT}"
  run ! grep -q 'move' "${D}/summary.md"
}

@test "no-op and read only (outputs unchanged): exitcode 0 and No changes" {
  TOFU_PLAN_JSON="$(FXP noop-read)" run "${SCRIPT}" "${D}/summary.md"
  [ "${status}" -eq 0 ]
  grep -qx 'exitcode=0' "${GITHUB_OUTPUT}"
  [ "$(cat "${D}/summary.md")" = "$(printf 'Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace.\n\nNo changes.')" ]
}

@test "a moved address goes through safe_addr and redaction" {
  jq '.resource_changes[0].previous_address = "m.x[\"SENTINEL-PROJECT-4242\"]"' "$(FXP moves)" > "${D}/m.json"
  TOFU_PLAN_JSON="${D}/m.json" run "${SCRIPT}" "${D}/summary.md"
  grep -qxF -- '- m.x["***"] → module.repo["b"].github_repository.this: move' "${D}/summary.md"
  run ! grep -q SENTINEL "${D}/summary.md"
}
