#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# Golden files for every exit path of the apply-path scripts (contract C01, task I1b): ci-apply.sh, ci-plan.sh,
# ci-plan-policy.sh and ci-plan-encrypted.sh against stub tofu binaries on PATH. Nothing here reaches a cloud API.
#
# Each scenario compares only the contract streams, one file per stream under tests/golden/apply-path/:
#   <script>-<scenario>.log      stdout and stderr together (what the script prints itself)
#   <script>-<scenario>.summary  the summary file
#   <script>-<scenario>.output   $GITHUB_OUTPUT
#   <script>-<scenario>.env      $GITHUB_ENV
#   <script>-<scenario>.exit     the exit code
# A stream that is empty has no file; a file that exists must match exactly. Before comparing, the helper replaces the
# temp root (BATS_TEST_TMPDIR) with <TMP>, the repository root with <ROOT>, mktemp suffixes with XXXXXX, and bash's own
# ": line N:" diagnostics with ": line N:".
#
# A changed golden file needs a reason in the PR: these files pin what the apply path prints today.
# UPDATE_GOLDEN=1 bats tests/apply-path-golden.bats rewrites them (review the git diff before committing).
# Every token, ID and address value in a stub is a SENTINEL-* literal; no stream may contain one (checked per scenario).
# Every negative assertion uses `run !`.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  GOLD="${ROOT}/tests/golden/apply-path"
  FX="${ROOT}/tests/fixtures/plans"
  D="${BATS_TEST_TMPDIR}"
  mkdir -p "${D}/bin" "${D}/rt" "${GOLD}"
  S="${D}/summary.md"
  export GITHUB_OUTPUT="${D}/gh-output" GITHUB_ENV="${D}/gh-env" RUNNER_TEMP="${D}/rt" INFRA_PLAN_DIR="${D}/env"
  : > "${GITHUB_OUTPUT}"
  : > "${GITHUB_ENV}"
  export PATH="${D}/bin:${PATH}" STUB_DIR="${D}"
  export TF_VAR_project_id="SENTINEL-PROJECT-4242" TF_VAR_zone="europe-west1-b"
  unset INFRA_MASK_JSON INFRA_PLAN_OUT INFRA_PLAN_JSON TOFU_FAIL TOFU_CODE TOFU_EMPTY APPLY_FAIL VERIFY_CODE VERIFY_MODE \
    INFRA_ALLOW_DESTROY INFRA_ALLOW_GITHUB_DESTROY INFRA_ALLOW_PRIVILEGED_IAM INFRA_ALLOW_IDENTITY_CHANGE
  ENCRYPTED='{"encrypted_data":"QUJD","encryption_version":"v0","meta":{}}'
}

# The tofu stub for ci-apply.sh, as in tests/ci-apply.bats (APPLY_FAIL stale|api, VERIFY_CODE, VERIFY_MODE).
apply_stub() {
  cat > "${D}/bin/tofu" <<'STUB'
#!/usr/bin/env bash
echo "  name = \"SENTINEL-VALUE-DO-NOT-PRINT\""
printf '%s\n' '╷' '│ Warning: Deprecated attribute' '│ SENTINEL-VALUE-DO-NOT-PRINT' '╵' >&2
if [[ " $* " == *" apply "* ]]; then
  if [[ "${APPLY_FAIL:-}" == stale ]]; then
    printf '%s\n' '╷' '│ Error: Saved plan is stale' '│' '│ The given plan file can no longer be applied because the state was changed' '╵'
    exit 1
  fi
  if [[ -n "${APPLY_FAIL:-}" ]]; then
    echo "Error: creating instance: googleapi: Error 403: denied on projects/SENTINEL-PATH/zones/z1/instances/i for SENTINEL-MAIL@example.invalid from 192.0.2.77, id 98765432109, forbidden"
    echo "Error: creating ${TF_VAR_project_id} failed"
    echo "  detail SENTINEL-VALUE-DO-NOT-PRINT"
    exit 1
  fi
  echo "Apply complete! Resources: 3 added, 1 changed, 2 destroyed."
  exit 0
fi
case "${VERIFY_CODE:-0}" in
  0) echo "No changes. Your infrastructure matches the configuration." ;;
  2) case "${VERIFY_MODE:-addr}" in
       addr) echo "  # module.a.google_x.one[\"${TF_VAR_project_id}\"] will be updated in-place"
             echo "  # module.b.google_y.two must be replaced"
             echo "  # module.c.google_w.four is tainted, so must be replaced" ;;
       outputs) printf '%s\n' 'Changes to Outputs:' '  ~ x = "SENTINEL-VALUE-DO-NOT-PRINT" -> "y"' ;;
       *) echo "Plan: 0 to add, 0 to change, 0 to destroy." ;;
     esac ;;
  *) echo "Error: verify ${TF_VAR_project_id} broke" ;;
esac
exit "${VERIFY_CODE:-0}"
STUB
  chmod +x "${D}/bin/tofu"
}

# The tofu stub for ci-plan.sh, as in tests/ci-plan.bats (TOFU_FAIL init|plan|show, TOFU_CODE, TOFU_EMPTY).
plan_stub() {
  cat > "${D}/bin/tofu" <<'STUB'
#!/usr/bin/env bash
args=" $* "
err() { printf 'Error: %s\n' "$1"; }
if [[ "$args" == *" init "* ]]; then
  if [[ "${TOFU_FAIL:-}" == init ]]; then err "backend ${TF_VAR_project_id} failed"; echo "  detail SENTINEL-DETAIL"; exit 1; fi
  echo "Initializing SENTINEL-INIT"; exit 0
fi
if [[ "$args" == *" plan "* ]]; then
  if [[ "${TOFU_FAIL:-}" == plan ]]; then err "reading ${TF_VAR_project_id} failed"; echo "  detail SENTINEL-DETAIL"; exit 1; fi
  echo "  + name = SENTINEL-PLAN"
  for a in "$@"; do case "$a" in -out=*) echo opaque > "${a#-out=}" ;; esac; done
  exit "${TOFU_CODE:-2}"
fi
if [[ "$args" == *" show "* ]]; then
  if [[ "${TOFU_FAIL:-}" == show ]]; then echo "  + name = SENTINEL-SHOW" >&2; err 'show failed' >&2; exit 1; fi
  if [[ -n "${TOFU_EMPTY:-}" ]]; then echo '{"resource_changes":[]}'; exit 0; fi
  cat <<'JSON'
{"resource_changes":[
 {"address":"module.a.google_x.one","change":{"actions":["create"],"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.a.google_x.two[\"k\"]","change":{"actions":["update"],"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.b.google_y.three","change":{"actions":["delete","create"],"after":{"name":"SENTINEL-AFTER"}}},
 {"address":"module.b.google_y.four","change":{"actions":["delete"]}}
]}
JSON
  exit 0
fi
exit 0
STUB
  chmod +x "${D}/bin/tofu"
}

# norm: stdin to stdout with the temp root, the repository root, mktemp suffixes and bash's line numbers normalised.
norm() {
  sed -E -e "s#${D}#<TMP>#g" -e "s#${ROOT}#<ROOT>#g" -e 's#(ci-(apply|plan))\.[A-Za-z0-9]{6}#\1.XXXXXX#g' \
    -e 's#: line [0-9]+:#: line N:#g'
}

# golden <script> <scenario>: after a `run`, compares log, summary, output, env and exit with the golden files.
golden() {
  local base="${GOLD}/$1-$2" s a g
  printf '%s\n' "${output}" | norm > "${D}/actual.log"
  [[ ! -f "${S}" ]] || norm < "${S}" > "${D}/actual.summary"
  norm < "${GITHUB_OUTPUT}" > "${D}/actual.output"
  norm < "${GITHUB_ENV}" > "${D}/actual.env"
  echo "${status}" > "${D}/actual.exit"
  for s in log summary output env exit; do
    a="${D}/actual.${s}"
    g="${base}.${s}"
    [[ -f "${a}" ]] || : > "${a}"
    # a log of only an empty line counts as empty
    [[ "${s}" != log || "$(cat "${a}")" != "" ]] || : > "${a}"
    if [[ -n "${UPDATE_GOLDEN:-}" ]]; then
      if [[ -s "${a}" ]]; then cp "${a}" "${g}"; else rm -f "${g}"; fi
    elif [[ -f "${g}" ]]; then
      diff -u "${g}" "${a}" || return 1
    else
      [[ ! -s "${a}" ]] || { echo "no golden file ${g}, but the stream is not empty:"; cat "${a}"; return 1; }
    fi
  done
  # the contract streams never hold a secret-like value
  run ! grep -q SENTINEL "${D}/actual.log" "${D}/actual.summary" "${D}/actual.output" "${D}/actual.env"
}

# --- ci-apply.sh ---------------------------------------------------------------------------------------------------

# apply [args...]: the plan, digest and summary unless given.
apply() {
  PLAN="${D}/apps.tfplan"
  [[ -e "${PLAN}" || -L "${PLAN}" ]] || printf '%s' "${ENCRYPTED}" > "${PLAN}"
  if [[ "$#" -eq 0 ]]; then set -- "${PLAN}" "$(sha256sum "${PLAN}" | cut -d' ' -f1)" "${S}"; fi
  run "${ROOT}/scripts/ci-apply.sh" "$@"
}

@test "ci-apply exit 0: applied, verify reports no changes" {
  apply_stub
  apply
  [ "${status}" -eq 0 ]
  golden ci-apply ok
}

@test "ci-apply exit 1: a missing summary argument is a usage error" {
  # bug: recorded in OPEN (apply path, a later PR of its own; the golden changes then)
  apply_stub
  apply "${D}/apps.tfplan" "$(printf '0%.0s' $(seq 1 64))"
  [ "${status}" -eq 1 ]
  golden ci-apply usage-missing-argument
}

@test "ci-apply exit 1: a relative plan path" {
  apply_stub
  apply "apps.tfplan" "$(printf '0%.0s' $(seq 1 64))" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-apply usage-relative-path
}

@test "ci-apply exit 1: invalid JSON in INFRA_MASK_JSON" {
  apply_stub
  export TF_VAR_services='not json SENTINEL-BAD' INFRA_MASK_JSON=TF_VAR_services
  apply
  [ "${status}" -eq 1 ]
  golden ci-apply usage-invalid-mask-json
}

@test "ci-apply exit 4: no plan" {
  apply_stub
  apply "${D}/apps.tfplan" "$(printf '0%.0s' $(seq 1 64))" "${S}"
  [ "${status}" -eq 4 ]
  golden ci-apply refuse-no-plan
}

@test "ci-apply exit 4: a symlinked plan" {
  apply_stub
  printf '%s' "${ENCRYPTED}" > "${D}/target"
  ln -s "${D}/target" "${D}/apps.tfplan"
  apply "${D}/apps.tfplan" "$(printf '0%.0s' $(seq 1 64))" "${S}"
  [ "${status}" -eq 4 ]
  golden ci-apply refuse-symlink
}

@test "ci-apply exit 4: a malformed digest" {
  apply_stub
  printf '%s' "${ENCRYPTED}" > "${D}/apps.tfplan"
  apply "${D}/apps.tfplan" "ABC" "${S}"
  [ "${status}" -eq 4 ]
  golden ci-apply refuse-malformed-digest
}

@test "ci-apply exit 4: a digest that does not match" {
  apply_stub
  printf '%s' "${ENCRYPTED}" > "${D}/apps.tfplan"
  apply "${D}/apps.tfplan" "$(printf '0%.0s' $(seq 1 64))" "${S}"
  [ "${status}" -eq 4 ]
  golden ci-apply refuse-digest-mismatch
}

@test "ci-apply exit 4: a plan that is not encrypted" {
  apply_stub
  printf 'PK\003\004plain' > "${D}/apps.tfplan"
  apply "${D}/apps.tfplan" "$(sha256sum "${D}/apps.tfplan" | cut -d' ' -f1)" "${S}"
  [ "${status}" -eq 4 ]
  golden ci-apply refuse-not-encrypted
}

@test "ci-apply exit 5: a stale saved plan" {
  apply_stub
  APPLY_FAIL=stale apply
  [ "${status}" -eq 5 ]
  golden ci-apply stale
}

@test "ci-apply exit 5: the apply failed" {
  apply_stub
  APPLY_FAIL=api apply
  [ "${status}" -eq 5 ]
  golden ci-apply apply-failed
}

@test "ci-apply exit 5: the verify plan failed" {
  apply_stub
  VERIFY_CODE=1 apply
  [ "${status}" -eq 5 ]
  golden ci-apply verify-failed
}

@test "ci-apply exit 5: tofu is missing (bash's own message goes to the unpublished log, so no clause is printed)" {
  # bug: recorded in OPEN (apply path, a later PR of its own; the golden changes then)
  local c
  mkdir -p "${D}/nobin"
  for c in bash env dirname mktemp chmod cp sha256sum cut rm grep jq sed tr sort head tail wc awk cat; do
    ln -s "$(command -v "${c}")" "${D}/nobin/${c}"
  done
  [ ! -e "${D}/nobin/tofu" ]
  PATH="${D}/nobin" apply
  [ "${status}" -eq 5 ]
  golden ci-apply tofu-missing
}

@test "ci-apply exit 6: the verify plan shows changes (addresses)" {
  apply_stub
  VERIFY_CODE=2 apply
  [ "${status}" -eq 6 ]
  golden ci-apply verify-changes
}

@test "ci-apply exit 6: the verify plan changes outputs only" {
  apply_stub
  VERIFY_CODE=2 VERIFY_MODE=outputs apply
  [ "${status}" -eq 6 ]
  golden ci-apply verify-outputs-only
}

@test "ci-apply exit 6: the verify plan changes something with no address" {
  apply_stub
  VERIFY_CODE=2 VERIFY_MODE=none apply
  [ "${status}" -eq 6 ]
  golden ci-apply verify-no-address
}

# --- ci-plan.sh ----------------------------------------------------------------------------------------------------

@test "ci-plan exitcode 2: changes" {
  plan_stub
  run "${ROOT}/scripts/ci-plan.sh" "${S}"
  [ "${status}" -eq 0 ]
  golden ci-plan changes
}

@test "ci-plan exitcode 0: no changes" {
  plan_stub
  TOFU_CODE=0 TOFU_EMPTY=1 run "${ROOT}/scripts/ci-plan.sh" "${S}"
  [ "${status}" -eq 0 ]
  golden ci-plan no-changes
}

@test "ci-plan exit 1: init fails" {
  plan_stub
  TOFU_FAIL=init run "${ROOT}/scripts/ci-plan.sh" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-plan fail-init
}

@test "ci-plan exit 1: plan fails" {
  plan_stub
  TOFU_FAIL=plan run "${ROOT}/scripts/ci-plan.sh" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-plan fail-plan
}

@test "ci-plan exit 1: show fails" {
  plan_stub
  TOFU_FAIL=show run "${ROOT}/scripts/ci-plan.sh" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-plan fail-show
}

@test "ci-plan exit 1: a relative INFRA_PLAN_OUT" {
  plan_stub
  INFRA_PLAN_OUT=plan.out run "${ROOT}/scripts/ci-plan.sh" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-plan fail-relative-out
}

# --- ci-plan-policy.sh ---------------------------------------------------------------------------------------------

@test "ci-plan-policy exit 0: a clean plan" {
  : > "${S}"
  run "${ROOT}/scripts/ci-plan-policy.sh" "${FX}/clean.json" "${S}"
  [ "${status}" -eq 0 ]
  golden ci-plan-policy clean
}

@test "ci-plan-policy exit 0: a hit that its allow input lets through" {
  : > "${S}"
  INFRA_ALLOW_DESTROY=true run "${ROOT}/scripts/ci-plan-policy.sh" "${FX}/delete.json" "${S}"
  [ "${status}" -eq 0 ]
  golden ci-plan-policy allowed
}

@test "ci-plan-policy exit 3: a hit that no allow input lets through" {
  : > "${S}"
  run "${ROOT}/scripts/ci-plan-policy.sh" "${FX}/delete.json" "${S}"
  [ "${status}" -eq 3 ]
  golden ci-plan-policy blocked
}

@test "ci-plan-policy exit 1: the plan JSON cannot be read" {
  : > "${S}"
  run "${ROOT}/scripts/ci-plan-policy.sh" "${FX}/invalid.json" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-plan-policy unreadable-json
}

@test "ci-plan-policy exit 1: an allow value other than true or false" {
  : > "${S}"
  INFRA_ALLOW_DESTROY=maybe run "${ROOT}/scripts/ci-plan-policy.sh" "${FX}/clean.json" "${S}"
  [ "${status}" -eq 1 ]
  golden ci-plan-policy bad-allow-value
}

# --- ci-plan-encrypted.sh ------------------------------------------------------------------------------------------

@test "ci-plan-encrypted exit 0: an encrypted plan" {
  printf '%s' "${ENCRYPTED}" > "${D}/p.tfplan"
  run "${ROOT}/scripts/ci-plan-encrypted.sh" "${D}/p.tfplan"
  [ "${status}" -eq 0 ]
  golden ci-plan-encrypted encrypted
}

@test "ci-plan-encrypted exit 1: a plain plan zip" {
  printf 'PK\003\004plain' > "${D}/p.tfplan"
  run "${ROOT}/scripts/ci-plan-encrypted.sh" "${D}/p.tfplan"
  [ "${status}" -eq 1 ]
  golden ci-plan-encrypted plain
}

# --- -h / --help (task I3a) ----------------------------------------------------------------------------------------

@test "-h and --help: usage on stdout, exit 0, before any argument or tool is needed" {
  local s
  for s in ci-plan ci-apply ci-plan-policy ci-plan-encrypted; do
    run "${ROOT}/scripts/${s}.sh" -h
    [ "${status}" -eq 0 ]
    golden "${s}" help
    run "${ROOT}/scripts/${s}.sh" --help
    [ "${status}" -eq 0 ]
    golden "${s}" help
  done
}
