#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/github-apply.sh against stub gh and tofu on PATH: nothing here reaches GitHub or a backend.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  # github-apply.sh runs on a person's terminal, never in CI. On the GitHub runner GITHUB_ACTIONS=true would make the
  # library print ::error:: annotations instead of the terminal form these tests pin.
  unset GITHUB_ACTIONS
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  D="${BATS_TEST_TMPDIR}"
  mkdir -p "${D}/bin" "${D}/github"
  cp -r "${ROOT}/scripts" "${D}/scripts"
  export TOFU_LOG="${D}/tofu.log"
  : > "${TOFU_LOG}"
  cat > "${D}/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "api orgs/lodestar-platform --jq .id") echo 9001 ;;
  "api orgs/lodestar-platform/repos --paginate --jq .[].id") echo 9002 ;;
  "api orgs/lodestar-platform/repos --paginate --jq .[].name") echo repo1 ;;
  "api orgs/lodestar-platform/members?role=admin --jq .[0].id") echo 9003 ;;
  "api repos/lodestar-platform/fullstack_template/actions/variables/RELEASE_APP_ID --jq .value") echo 9004 ;;
  "api orgs/lodestar-platform/repos --paginate --jq .[] |"*) echo "repo1 false" ;;
  "api repos/lodestar-platform/repo1/rulesets") echo "[]" ;;
  "api repos/lodestar-platform/repo1/environments --jq"*) ;;
  *) echo "unexpected gh: $*" >&2; exit 1 ;;
esac
STUB
  cat > "${D}/bin/tofu" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$TOFU_LOG"
case "$*" in
  *" plan "*-detailed-exitcode*) [[ -z "${AFTER_OUT:-}" ]] || echo "$AFTER_OUT"; exit "${AFTER_RC:-0}" ;;
  *" apply "*) exit "${APPLY_RC:-0}" ;;
  *" show -no-color "[!-]*) echo "STUB FULL PLAN" ;;
  *" show "*) cat "$PLAN_JSON" ;;
  *" plan "*) for a in "$@"; do [[ "$a" == -out=* ]] && echo planfile > "${a#-out=}"; done ;;
esac
STUB
  chmod +x "${D}/bin/gh" "${D}/bin/tofu"
  export PLAN_JSON="${D}/plan.json"
  echo '{"format_version":"1.2","resource_changes":[{"address":"module.repository[\"x\"].github_repository.this","type":"github_repository","change":{"actions":["update"]}}]}' > "${PLAN_JSON}"
}

# The prompt reads /dev/tty, so the script runs on a pseudo-terminal (util-linux script) with the answer typed in.
# A pipe on stdin no longer answers it. Assertions see the terminal's \r\n, so the helper strips \r.
run_apply_tty() {
  PATH="${D}/bin:${PATH}" GITHUB_TOKEN=tok-secret-123 run bash -c 'set -o pipefail; printf "%s\n" "$1" | script -qec "$2" /dev/null | tr -d "\r"' _ "$1" "\"${D}/scripts/github-apply.sh\" ${2:-}"
}

# The sitting's plan: two environments and their two deployment policies replaced (4 deletes, 4 creates).
env_plan() {
  jq -nc '{format_version:"1.2",resource_changes:([("apply-apps","apply-prod")] | map(
    {address:("github_repository_environment.\(.)"),type:"github_repository_environment",change:{actions:["delete"]}},
    {address:("github_repository_environment_deployment_policy.\(.)"),type:"github_repository_environment_deployment_policy",change:{actions:["delete"]}}))}' > "${PLAN_JSON}"
}

@test "it refuses to start without GITHUB_TOKEN" {
  PATH="${D}/bin:${PATH}" run env -u GITHUB_TOKEN "${D}/scripts/github-apply.sh"
  [ "${status}" -ne 0 ]
  [ ! -s "${TOFU_LOG}" ]
}

@test "typing apply applies only the saved plan file, in order, and prints no token or ID" {
  run_apply_tty apply
  [ "${status}" -eq 0 ]
  out="${output}"
  grep -q '^Plan: 0 to import, 0 to add, 1 to change, 0 to destroy, 0 to replace\.$' <<<"${output}"
  grep -q 'Type apply to continue' <<<"${output}"
  run ! grep -E '900[1-4]|tok-secret-123' <<<"${out}"
  # I6: github-import-ids.sh now runs init -backend=false and validate first, and a second plan follows the apply; the I1a order is the lines between
  [ "$(grep -c . "${TOFU_LOG}")" -eq 7 ]
  sed -n 1p "${TOFU_LOG}" | grep -q ' init .*-backend=false'
  sed -n 2p "${TOFU_LOG}" | grep -q ' validate '
  sed -n 3p "${TOFU_LOG}" | grep -q ' init '
  sed -n 4p "${TOFU_LOG}" | grep -q ' plan .*-out='
  sed -n 5p "${TOFU_LOG}" | grep -q ' show '
  sed -n 6p "${TOFU_LOG}" | grep -qE ' apply .* [^ ]+/plan$'
  sed -n 7p "${TOFU_LOG}" | grep -q ' plan .*-detailed-exitcode'
  run ! grep -q -e '-out=' <(sed -n 7p "${TOFU_LOG}")
  run ! grep -q 'auto-approve' "${TOFU_LOG}"
}

@test "any other answer applies nothing and exits 0" {
  for a in yes Apply "" "apply now"; do
    : > "${TOFU_LOG}"
    run_apply_tty "${a}"
    [ "${status}" -eq 0 ]
    run ! grep -q ' apply ' "${TOFU_LOG}"
  done
}

@test "a policy hit exits non-zero before the prompt and applies nothing" {
  echo '{"format_version":"1.2","resource_changes":[{"address":"github_repository.x","type":"github_repository","change":{"actions":["delete"]}}]}' > "${PLAN_JSON}"
  run_apply_tty apply
  [ "${status}" -eq 3 ]
  out="${output}"
  grep -q 'github-destroy' <<<"${out}"
  grep -q 'Policy: hit' <<<"${out}"
  run ! grep -q 'Type apply' <<<"${out}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

@test "a policy hit says Policy: hit; nothing was applied, exits 3, never prompts" {
  echo '{"format_version":"1.2","resource_changes":[{"address":"github_repository.x","type":"github_repository","change":{"actions":["delete"]}}]}' > "${PLAN_JSON}"
  run_apply_tty apply
  [ "${status}" -eq 3 ]
  grep -qx 'Policy: hit; nothing was applied\.' <<<"${output}"
  run ! grep -q 'Type apply' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

@test "an unreadable plan JSON says the policy check failed, exits 1, never prompts" {
  echo '{"resource_changes":[]}' > "${PLAN_JSON}"
  run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q 'github-apply.sh: .*✗.* the policy check failed (unreadable plan JSON); nothing was applied' <<<"${output}"
  run ! grep -q 'Policy: hit' <<<"${output}"
  run ! grep -q 'Type apply' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

@test "the plan files are removed on exit" {
  TMPDIR="${D}/tmp" ; mkdir -p "${TMPDIR}"
  TMPDIR="${TMPDIR}" run_apply_tty no
  [ "${status}" -eq 0 ]
  [ -z "$(ls -A "${TMPDIR}")" ]
}

rich_plan() {
  cat > "${PLAN_JSON}" <<'JSON'
{"format_version":"1.2","resource_changes":[
 {"address":"a.imported","change":{"actions":["no-op"],"importing":{"id":"x"},"before":{"k":1},"after":{"k":1}}},
 {"address":"b.both","change":{"actions":["update"],"importing":{"id":"y"},"before":{"p":1,"q":2,"r":3},"after":{"p":424242,"q":535353,"r":3},"after_unknown":{"s":false}}},
 {"address":"c.new","change":{"actions":["create"],"before":null,"after":{"z":646464}}},
 {"address":"d.gone","change":{"actions":["delete"],"before":{"z":1},"after":null}}]}
JSON
}

@test "each change is listed with its attribute names and no value, and the counts include imports" {
  rich_plan
  run_apply_tty no
  out="${output}"
  grep -qx 'Plan: 2 to import, 1 to add, 1 to change, 1 to destroy, 0 to replace.' <<<"${out}"
  grep -qx 'import a.imported' <<<"${out}"
  grep -qx 'import+update b.both (changed: p, q)' <<<"${out}"
  grep -qx 'create c.new' <<<"${out}"
  grep -qx 'delete d.gone' <<<"${out}"
  run ! grep -E '424242|535353|646464|STUB FULL PLAN' <<<"${out}"
}

@test "GITHUB_APPLY_SHOW_FULL=1 prints the warning and the full plan before the prompt" {
  rich_plan
  GITHUB_APPLY_SHOW_FULL=1 run_apply_tty no
  out="${output}"
  grep -qx 'The full plan below holds IDs; keep it on this screen and do not paste it anywhere.' <<<"${out}"
  grep -q 'STUB FULL PLAN' <<<"${out}"
}

@test "nested paths, sensitivity-only updates and a cap of eight paths, never a value" {
  cat > "${PLAN_JSON}" <<'JSON'
{"format_version":"1.2","resource_changes":[
 {"address":"n.nested","change":{"actions":["update"],"before":{"rules":[{"pr":[{"count":1,"keep":7}]}],"name":"a"},"after":{"rules":[{"pr":[{"count":2777777,"keep":7}]}],"name":"a"}}},
 {"address":"s.sens","change":{"actions":["update"],"importing":{"id":"y"},"before":{"reviewers":[{"id":5}]},"after":{"reviewers":[{"id":5}]},"before_sensitive":{"reviewers":false},"after_sensitive":{"reviewers":[{}]}}},
 {"address":"m.many","change":{"actions":["update"],"before":{"a":1,"b":1,"c":1,"d":1,"e":1,"f":1,"g":1,"h":1,"i":1,"j":1},"after":{"a":3888888,"b":2,"c":2,"d":2,"e":2,"f":2,"g":2,"h":2,"i":2,"j":2}}},
 {"address":"p.provider","change":{"actions":["update"],"before":{"name":"x"},"after":{"name":"x","archive_on_destroy":true}}}]}
JSON
  run_apply_tty no
  out="${output}"
  grep -qx 'update n.nested (changed: rules.0.pr.0.count)' <<<"${out}"
  grep -qx 'import+update s.sens (sensitivity only: same values)' <<<"${out}"
  grep -qx 'update m.many (changed: a, b, c, d, e, f, g, h, +2 more)' <<<"${out}"
  grep -qx 'update p.provider (changed: archive_on_destroy)' <<<"${out}"
  run ! grep -E '2777777|3888888' <<<"${out}"
}

@test "with no terminal it exits 2 before tofu init, even when apply is piped in" {
  PATH="${D}/bin:${PATH}" GITHUB_TOKEN=tok-secret-123 run setsid -w bash -c "printf 'apply\n' | \"${D}/scripts/github-apply.sh\""
  [ "${status}" -eq 2 ]
  grep -q 'Not applied: no terminal. Run `make github-apply` in a terminal.' <<<"${output}"
  [ ! -s "${TOFU_LOG}" ]
}

@test "a typed apply on a terminal applies the saved plan" {
  run_apply_tty apply
  [ "${status}" -eq 0 ]
  grep -qx 'Applied\.' <<<"${output}"
  grep -qE ' apply .* [^ ]+/plan$' "${TOFU_LOG}"
}

@test "another typed word on a terminal says Not applied and exits 0" {
  run_apply_tty yes
  [ "${status}" -eq 0 ]
  grep -qx 'Not applied\.' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

# I5b: the library's output and behaviour (stderr only; stdout data lines are pinned above).
@test "-h prints the usage and exits 0; an unknown argument is a usage error, exit 2, nothing run" {
  run bash "${D}/scripts/github-apply.sh" -h
  [ "${status}" -eq 0 ]
  grep -q '^Usage: GITHUB_TOKEN=' <<<"${output}"
  PATH="${D}/bin:${PATH}" GITHUB_TOKEN=tok-secret-123 run bash "${D}/scripts/github-apply.sh" --nope
  [ "${status}" -eq 2 ]
  grep -q 'github-apply.sh: .*unexpected argument: --nope' <<<"${output}"
  [ ! -s "${TOFU_LOG}" ]
}

@test "a missing GITHUB_TOKEN names the variable in the library's format, exit 2, never the value" {
  PATH="${D}/bin:${PATH}" run env -u GITHUB_TOKEN bash "${D}/scripts/github-apply.sh"
  [ "${status}" -eq 2 ]
  grep -q 'github-apply.sh: .*GITHUB_TOKEN is not set: export a short-lived, fine-grained write token limited to the organization (see github/README.md)' <<<"${output}"
}

@test "a wrong answer says why on stderr (never the typed word) and still exits 0 with Not applied." {
  run_apply_tty yes
  [ "${status}" -eq 0 ]
  grep -q "not confirmed (the answer was not apply); nothing was changed" <<<"${output}"
  run ! grep -q 'tok-secret-123' <<<"${output}"
}

@test "a failing tofu step is reported once with its file:line and the plan files are removed" {
  mkdir -p "${D}/tmp"
  # I6: init -backend=false and validate (github-import-ids.sh) must pass so the failing step is the script's own init
  printf '#!/usr/bin/env bash\ncase "$*" in *-backend=false*|*" validate "*) exit 0 ;; esac\nexit 1\n' > "${D}/bin/tofu"
  TMPDIR="${D}/tmp" run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q 'scripts/github-apply.sh:[0-9]*: command failed (exit 1)' <<<"${output}"
  [ -z "$(ls -A "${D}/tmp")" ]
}

@test "it sources the library and never hard-codes the organization or a retry (no gh call of its own)" {
  grep -q 'source "${here}/lib/common.sh"' "${ROOT}/scripts/github-apply.sh"
  run ! grep -q 'lodestar-platform' "${ROOT}/scripts/github-apply.sh"
  run ! grep -Eq '(^|[^_a-z])gh ' "${ROOT}/scripts/github-apply.sh"
}

# I5b fix 2: a `moved` block is a no-op with previous_address; it must be counted and listed before the prompt.
@test "moves are counted and listed as 'move <from> -> <to>'; no moves leaves the count line unchanged" {
  cat > "${PLAN_JSON}" <<'JSON'
{"format_version":"1.2","resource_changes":[
 {"address":"module.repository[\"x\"].github_repository.this","previous_address":"github_repository.x","change":{"actions":["no-op"],"before":{"k":1},"after":{"k":1}}},
 {"address":"module.repository[\"y\"].github_repository.this","previous_address":"github_repository.y","change":{"actions":["no-op"],"before":{"k":1},"after":{"k":1}}},
 {"address":"a.same","previous_address":"a.same","change":{"actions":["no-op"],"before":{"k":1},"after":{"k":1}}}]}
JSON
  run_apply_tty no
  out="${output}"
  grep -qx 'Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace, 2 to move.' <<<"${out}"
  grep -qx 'move github_repository.x -> module.repository\["x"\].github_repository.this' <<<"${out}"
  grep -qx 'move github_repository.y -> module.repository\["y"\].github_repository.this' <<<"${out}"
  run ! grep -q 'a.same' <<<"${out}"
  echo '{"format_version":"1.2","resource_changes":[{"address":"a.same","change":{"actions":["no-op"]}}]}' > "${PLAN_JSON}"
  run_apply_tty no
  grep -qx 'Plan: 0 to import, 0 to add, 0 to change, 0 to destroy, 0 to replace\.' <<<"${output}"
  run ! grep -q 'to move' <<<"${output}"
}

@test "a move that is also an update is listed as the update and as the move" {
  cat > "${PLAN_JSON}" <<'JSON'
{"format_version":"1.2","resource_changes":[
 {"address":"n.new","previous_address":"o.old","change":{"actions":["update"],"before":{"p":1},"after":{"p":424242}}}]}
JSON
  run_apply_tty no
  grep -qx 'move o.old -> n.new' <<<"${output}"
  grep -qx 'update n.new (changed: p)' <<<"${output}"
  run ! grep -q 424242 <<<"${output}"
}

@test "--allow-destroy: without it a destroy plan exits 3 with the hint and applies nothing" {
  env_plan
  run_apply_tty destroy
  [ "${status}" -eq 3 ]
  grep -qx 'Policy: hit; nothing was applied\.' <<<"${output}"
  grep -qxF 'A planned destroy needs --allow-destroy: scripts/github-apply.sh --allow-destroy (docs/operations/setup/github-settings-and-export.md#apply-and-check-the-settings-as-code).' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

@test "--allow-destroy: a destroy plan asks for destroy; apply is Not applied, destroy applies" {
  env_plan
  run_apply_tty apply --allow-destroy
  [ "${status}" -eq 0 ]
  grep -qx 'Policy: no hits\.' <<<"${output}"
  grep -qF 'This plan destroys 4 GitHub objects (listed above).' <<<"${output}"
  grep -q 'Type destroy to continue' <<<"${output}"
  grep -qx 'Not applied\.' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
  : > "${TOFU_LOG}"
  run_apply_tty destroy --allow-destroy
  [ "${status}" -eq 0 ]
  grep -qx 'Applied\.' <<<"${output}"
  grep -qE ' apply .* [^ ]+/plan$' "${TOFU_LOG}"
}

@test "--allow-destroy: a plan without deletes keeps the word apply" {
  run_apply_tty apply --allow-destroy
  [ "${status}" -eq 0 ]
  out="${output}"
  grep -q 'Type apply to continue' <<<"${out}"
  grep -qx 'Applied\.' <<<"${out}"
  run ! grep -q 'This plan destroys' <<<"${out}"
}

@test "--allow-destroy leaves the other INFRA_ALLOW_* false: a privileged-IAM hit still exits 3" {
  echo '{"format_version":"1.2","resource_changes":[{"address":"google_service_account_key.k","type":"google_service_account_key","change":{"actions":["create"]}}]}' > "${PLAN_JSON}"
  run_apply_tty apply --allow-destroy
  [ "${status}" -eq 3 ]
  grep -qx 'Policy: hit; nothing was applied\.' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

@test "a caller's INFRA_ALLOW_* =true never reaches the guard: a destroy plan without --allow-destroy still exits 3" {
  env_plan
  export INFRA_ALLOW_DESTROY=true INFRA_ALLOW_GITHUB_DESTROY=true INFRA_ALLOW_PRIVILEGED_IAM=true INFRA_ALLOW_IDENTITY_CHANGE=true
  run_apply_tty destroy
  [ "${status}" -eq 3 ]
  grep -qx 'Policy: hit; nothing was applied\.' <<<"${output}"
  run ! grep -q ' apply ' "${TOFU_LOG}"
}

@test "--allow-destroy hint only for a github-destroy hit: a privileged-IAM hit never suggests it" {
  echo '{"format_version":"1.2","resource_changes":[{"address":"google_service_account_key.k","type":"google_service_account_key","change":{"actions":["create"]}}]}' > "${PLAN_JSON}"
  run_apply_tty apply
  [ "${status}" -eq 3 ]
  grep -qx 'Policy: hit; nothing was applied\.' <<<"${output}"
  run ! grep -q 'allow-destroy' <<<"${output}"
}

# --- I6: banner, step table, after-check (S61) -------------------------------------------------------------------------------
# The stub's AFTER_RC/AFTER_OUT answer the second plan (-detailed-exitcode); APPLY_RC the apply. A git repository in ${D} gives the banner a revision.
git_here() {
  git -C "${D}" init -q
  git -C "${D}" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m x
}

@test "after-check: a second plan with exit 0 passes with 'no changes', exit 0, after the apply" {
  run_apply_tty apply
  [ "${status}" -eq 0 ]
  grep -q 'after-check: no changes' <<<"${output}"
  grep -qx 'Applied\.' <<<"${output}"
  grep -q ' plan .*-detailed-exitcode' "${TOFU_LOG}"
}

@test "after-check: exit 2 fails with the counts line and exit 1, never a value" {
  AFTER_RC=2 AFTER_OUT='Plan: 1 to add, 2 to change, 3 to destroy.' run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q 'after-check: the apply left changes: 1 to add, 2 to change, 3 to destroy' <<<"${output}"
  grep -q 'troubleshooting.md' <<<"${output}"
  run ! grep -q 'after-check: no changes' <<<"${output}"
}

@test "after-check: exit 2 with imports in the count line still reads add, change, destroy" {
  AFTER_RC=2 AFTER_OUT='Plan: 4 to import, 0 to add, 1 to change, 0 to destroy.' run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q 'the apply left changes: 0 to add, 1 to change, 0 to destroy' <<<"${output}"
}

@test "after-check: exit 1 fails with 'the plan failed', exit 1, never 'no changes'" {
  AFTER_RC=1 run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q 'after-check: the plan failed' <<<"${output}"
  run ! grep -q 'after-check: no changes' <<<"${output}"
}

@test "after-check: a timeout (124) is 'the plan failed', never 'no changes'" {
  AFTER_RC=124 run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q 'after-check: the plan failed (timed out' <<<"${output}"
  run ! grep -q 'after-check: no changes' <<<"${output}"
}

@test "after-check: a declined confirm, a failed apply and a policy hit run no second plan" {
  run_apply_tty yes
  [ "${status}" -eq 0 ]
  run ! grep -q -e '-detailed-exitcode' "${TOFU_LOG}"
  : > "${TOFU_LOG}"
  APPLY_RC=1 run_apply_tty apply
  [ "${status}" -eq 1 ]
  run ! grep -q -e '-detailed-exitcode' "${TOFU_LOG}"
  run ! grep -q 'after-check' <<<"${output}"
  : > "${TOFU_LOG}"
  echo '{"format_version":"1.2","resource_changes":[{"address":"github_repository.x","type":"github_repository","change":{"actions":["delete"]}}]}' > "${PLAN_JSON}"
  run_apply_tty apply
  [ "${status}" -eq 3 ]
  run ! grep -q -e '-detailed-exitcode' "${TOFU_LOG}"
}

@test "banner: plain form names the organization, repositories, revision and command, and never the token" {
  git_here
  printf 'locals {\n  repositories = {\n    alpha = {\n    }\n    ".github" = {\n    }\n    (local.pages_repo) = {\n    }\n  }\n}\n' > "${D}/github/repositories.tf"
  INFRA_BANNER=plain run_apply_tty apply
  [ "${status}" -eq 0 ]
  grep -q 'github-apply: lodestar-platform, 3 repositories' <<<"${output}"
  grep -q 'repositories: alpha, .github, <org>.github.io' <<<"${output}"
  grep -q '@[0-9a-f]\{7,\} (' <<<"${output}"
  grep -q 'command: .*github-apply.sh' <<<"${output}"
  run ! grep -q 'tok-secret-123' <<<"${output}"
}

@test "banner: box form shows the same facts, no token" {
  git_here
  INFRA_BANNER=box run_apply_tty apply
  [ "${status}" -eq 0 ]
  grep -q '║ github-apply: lodestar-platform' <<<"${output}"
  grep -q '@[0-9a-f]\{7,\}' <<<"${output}"
  grep -q 'github-apply.sh' <<<"${output}"
  run ! grep -q 'tok-secret-123' <<<"${output}"
}

@test "banner: the command line shows the script and its arguments" {
  INFRA_BANNER=plain run_apply_tty apply "--allow-destroy"
  grep -q 'command: .*github-apply.sh --allow-destroy' <<<"${output}"
}

@test "banner: it comes before the token check, so a refused run still shows what it was" {
  INFRA_BANNER=plain PATH="${D}/bin:${PATH}" run env -u GITHUB_TOKEN bash "${D}/scripts/github-apply.sh"
  [ "${status}" -eq 2 ]
  grep -q 'github-apply: lodestar-platform' <<<"${output}"
}

@test "step table: the result lists the phases in order and the check count" {
  INFRA_BANNER=plain run_apply_tty apply
  [ "${status}" -eq 0 ]
  # shellcheck disable=SC2001 # a regex (the terminal's color codes), not a plain substitution
  t="$(sed 's/\x1b\[[0-9;]*m//g' <<<"${output}" | grep -e '^==> ' | sed 's/^==> //' | paste -sd'|')"
  [ "${t}" = "inputs|init|plan|confirm|apply|after-check" ]
  grep -q 'result  *step' <<<"${output}"
  for p in 'inputs:' 'init:' 'plan:' 'confirm:' 'apply:' 'after-check: no changes'; do
    grep -q "✓ .*${p}" <<<"${output}"
  done
  grep -q '6 checks passed' <<<"${output}"
}

@test "step table: a failed after-check shows its row and the failed count" {
  AFTER_RC=2 AFTER_OUT='Plan: 0 to add, 1 to change, 0 to destroy.' run_apply_tty apply
  grep -q '✗ .*after-check: the apply left changes' <<<"${output}"
  grep -q '1 of 6 checks failed' <<<"${output}"
}

@test "under GITHUB_ACTIONS the banner is a group and a failed after-check is an annotation" {
  AFTER_RC=1 GITHUB_ACTIONS=true run_apply_tty apply
  [ "${status}" -eq 1 ]
  grep -q '^::group::github-apply: lodestar-platform' <<<"${output}"
  grep -q '^::error::after-check: the plan failed' <<<"${output}"
}

@test "fix1: the after-check plan is read-only (-lock=false) with -detailed-exitcode; the first plan is unchanged" {
  run_apply_tty apply
  [ "${status}" -eq 0 ]
  grep -q ' plan .*-detailed-exitcode' "${TOFU_LOG}"
  grep ' -detailed-exitcode' "${TOFU_LOG}" | grep -q -e '-lock=false'
  first="$(grep ' plan .*-out=' "${TOFU_LOG}")"
  [[ "${first}" == *"-no-color -input=false -out="* ]]
  [[ "${first}" != *"-lock=false"* && "${first}" != *"-detailed-exitcode"* ]]
}

@test "fix1: a declined confirm prints the step table of what passed, and exits 0" {
  INFRA_BANNER=plain run_apply_tty yes
  [ "${status}" -eq 0 ]
  grep -qx 'Not applied\.' <<<"${output}"
  grep -q 'result  *step' <<<"${output}"
  grep -q '✓ .*plan:' <<<"${output}"
  grep -q '3 checks passed' <<<"${output}"
  run ! grep -q 'confirm: ' <<<"${output}"
}

@test "--verbose prints a ▷ line for each read (plan, show, policy, after-check), none for the backend init or the apply; the output is the same otherwise" {
  export INFRA_BANNER=off
  # strip what differs by nature: the ▷ lines, the durations, the verbose flag in a banner
  norm() { sed -E 's/\x1b\[[0-9;]*m//g' | grep -v '^▷' | sed -E 's/\([0-9]+s\)//'; }
  run_apply_tty apply
  plain="$(norm <<<"${output}")"
  [[ "${output}" != *"▷"* ]]
  : > "${TOFU_LOG}"
  run_apply_tty apply --verbose
  [ "${status}" -eq 0 ]
  v="${output}"
  [ "$(norm <<<"${v}")" = "${plain}" ]
  v="$(sed -E 's/\x1b\[[0-9;]*m//g' <<<"${v}")"
  grep -q '^▷ tofu -chdir=github plan -no-color -input=false -out=' <<<"${v}"
  grep -q '^▷ tofu -chdir=github show -no-color -json ' <<<"${v}"
  grep -q '^▷ tofu -chdir=github plan -no-color -input=false -lock=false -detailed-exitcode' <<<"${v}"
  grep -q '^▷ scripts/ci-plan-policy.sh ' <<<"${v}"
  run ! grep -E '^▷ tofu .* (init -no-color|apply) ' <<<"${v}"
  run ! grep -E 'tok-secret-123' <<<"${v}"
}

@test "-h lists --verbose" {
  PATH="${D}/bin:${PATH}" run "${D}/scripts/github-apply.sh" -h
  [[ "${output}" == *"--verbose"* ]]
}
