#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a literal pattern or a bash -c body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# The apply path against the real, pinned tofu (.tools/bin/tofu, made by `make tools`), with no cloud: a fixture root
# under BATS_TEST_TMPDIR holds one builtin terraform_data resource (no provider, so no network), local state, and an
# `encryption` block with a throwaway pbkdf2 passphrase. ci-plan.sh -> ci-plan-encrypted.sh -> ci-apply.sh run on it
# through apply, a stale plan and a verify plan that finds changes. This pins the real "Apply complete! Resources:" and
# "Error: Saved plan is stale" texts that ci-apply.sh parses (tests/ci-apply.bats only has a stub with copies of them).
# Never skipped: without the pinned tofu every test fails. The passphrase is a SENTINEL-* literal that no log, summary,
# GITHUB_OUTPUT or GITHUB_ENV may contain. Every negative assertion uses `run !`.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  D="${BATS_TEST_TMPDIR}"
  if [[ ! -x "${ROOT}/.tools/bin/tofu" ]]; then
    echo "the pinned tofu is missing at .tools/bin/tofu: run make tools" >&2
    return 1
  fi
  mkdir -p "${D}/home" "${D}/cache" "${D}/rt" "${D}/root"
  : > "${D}/cli.rc"
  : > "${D}/gh-output"
  : > "${D}/gh-env"
  export PATH="${ROOT}/.tools/bin:${PATH}" HOME="${D}/home" TF_PLUGIN_CACHE_DIR="${D}/cache" TF_CLI_CONFIG_FILE="${D}/cli.rc"
  export RUNNER_TEMP="${D}/rt" GITHUB_OUTPUT="${D}/gh-output" GITHUB_ENV="${D}/gh-env" INFRA_PLAN_DIR="${D}/root"
  unset INFRA_MASK_JSON INFRA_PLAN_OUT INFRA_PLAN_JSON TF_VAR_v TF_VAR_tick
  cat > "${D}/root/main.tf" <<'TF'
terraform {
  encryption {
    key_provider "pbkdf2" "k" {
      passphrase = "SENTINEL-passphrase-0123456789"
    }
    method "aes_gcm" "m" {
      keys = key_provider.pbkdf2.k
    }
    state {
      method   = method.aes_gcm.m
      enforced = true
    }
    plan {
      method   = method.aes_gcm.m
      enforced = true
    }
  }
}

variable "v" {
  default = "one"
}

variable "tick" {
  default = false
}

resource "terraform_data" "r" {
  input = var.v
}

# timestamp() is unknown at plan time and new at every plan, so a verify plan after apply always finds an update.
resource "terraform_data" "t" {
  count = var.tick ? 1 : 0
  input = timestamp()
}
TF
}

# vars <v> <tick>: the root's variables.
vars() { printf 'v = "%s"\ntick = %s\n' "$1" "$2" > "${D}/root/x.auto.tfvars"; }

# plan <plan-file>: ci-plan.sh with the plan kept at that path; asserts the plan is an encrypted plan.
plan() {
  INFRA_PLAN_OUT="$1" INFRA_PLAN_JSON="${D}/plan.json" run "${ROOT}/scripts/ci-plan.sh" "${D}/plan-summary.md"
  [ "${status}" -eq 0 ]
  "${ROOT}/scripts/ci-plan-encrypted.sh" "$1"
}

# apply <plan-file>: ci-apply.sh with the plan's digest; $status, $output and $D/apply-summary.md.
apply() {
  run "${ROOT}/scripts/ci-apply.sh" "$1" "$(sha256sum "$1" | cut -d' ' -f1)" "${D}/apply-summary.md"
}

# quiet: no stream the scripts wrote holds the passphrase or any other SENTINEL value.
quiet() {
  run ! grep -q SENTINEL <<<"${output}"
  run ! grep -q SENTINEL "${D}/plan-summary.md" "${D}/gh-output" "${D}/gh-env"
  [[ ! -f "${D}/apply-summary.md" ]] || run ! grep -q SENTINEL "${D}/apply-summary.md"
}

@test "the fixture uses the pinned tofu, offline, and reads no user configuration" {
  [ "$(command -v tofu)" = "${ROOT}/.tools/bin/tofu" ]
  tofu version | head -n 1 | grep -qF "$(awk -F'\t' '$1 == "tofu" { print $2 }' "${ROOT}/tools/pins.tsv" | head -n 1)"
  [ "${TF_CLI_CONFIG_FILE}" = "${D}/cli.rc" ]
  [[ "${TF_PLUGIN_CACHE_DIR}" == "${D}"/* ]]
}

@test "real tofu text: the count line, the stale error and the verify address that ci-apply.sh parses" {
  vars one false
  tofu -chdir="${D}/root" init -input=false -no-color > "${D}/init.log" 2>&1
  tofu -chdir="${D}/root" plan -input=false -no-color -out="${D}/p0.tfplan" > /dev/null
  run tofu -chdir="${D}/root" apply -input=false -no-color -lock-timeout=5m "${D}/p0.tfplan"
  [ "${status}" -eq 0 ]
  grep -qxF 'Apply complete! Resources: 1 added, 0 changed, 0 destroyed.' <<<"${output}"
  # two plans of the same state (and the same variables): the second apply is stale
  vars two false
  tofu -chdir="${D}/root" plan -input=false -no-color -out="${D}/p1.tfplan" > /dev/null
  tofu -chdir="${D}/root" plan -input=false -no-color -out="${D}/p2.tfplan" > /dev/null
  tofu -chdir="${D}/root" apply -input=false -no-color "${D}/p2.tfplan" > /dev/null
  run tofu -chdir="${D}/root" apply -input=false -no-color -lock-timeout=5m "${D}/p1.tfplan"
  [ "${status}" -eq 1 ]
  grep -qxF 'Error: Saved plan is stale' <<<"${output}"
  # a verify plan with changes: the exit code and the address line
  vars two true
  tofu -chdir="${D}/root" plan -input=false -no-color -out="${D}/p3.tfplan" > /dev/null
  tofu -chdir="${D}/root" apply -input=false -no-color "${D}/p3.tfplan" > /dev/null
  run tofu -chdir="${D}/root" plan -input=false -no-color -detailed-exitcode -lock-timeout=5m
  [ "${status}" -eq 2 ]
  grep -qxF '  # terraform_data.t[0] will be updated in-place' <<<"${output}"
  run ! grep -q SENTINEL <<<"${output}"
}

@test "plan, encryption check and apply: exit 0, the real counts, and a clean verify" {
  vars one false
  plan "${D}/a.tfplan"
  grep -qx 'exitcode=2' "${D}/gh-output"
  apply "${D}/a.tfplan"
  [ "${status}" -eq 0 ]
  [ "${output}" = "Apply: 1 added, 0 changed, 0 destroyed." ]
  [ "$(cat "${D}/apply-summary.md")" = "$(printf 'Apply: 1 added, 0 changed, 0 destroyed.\n\nVerify: No changes.')" ]
  [ ! -e "${D}/a.tfplan" ]
  [ -z "$(ls -A "${D}/rt")" ]
  quiet
  # a second round: a change, not an addition
  vars two false
  plan "${D}/b.tfplan"
  apply "${D}/b.tfplan"
  [ "${status}" -eq 0 ]
  [ "${output}" = "Apply: 0 added, 1 changed, 0 destroyed." ]
  quiet
}

@test "a plan that the state moved past is stale: exit 5, stale message, nothing applied" {
  vars one false
  plan "${D}/a.tfplan"
  plan "${D}/b.tfplan"
  apply "${D}/a.tfplan"
  [ "${status}" -eq 0 ]
  apply "${D}/b.tfplan"
  [ "${status}" -eq 5 ]
  [ "$(printf '%s\n' "${output}" | sed -n 1p)" = "::error::stale: re-run the workflow (the state changed after the plan; nothing was applied); the full log is not published, only its error clauses follow" ]
  [ "$(printf '%s\n' "${output}" | sed -n 2p)" = "Error: Saved plan is stale" ]
  [ "$(cat "${D}/apply-summary.md")" = "$(printf '%s\n\n```text\n%s\n```' \
    'stale: re-run the workflow (the state changed after the plan; nothing was applied)' 'Error: Saved plan is stale')" ]
  [ ! -e "${D}/b.tfplan" ]
  [ -z "$(ls -A "${D}/rt")" ]
  quiet
}

@test "a verify plan that still finds a change exits 6 with the address" {
  vars two true
  plan "${D}/a.tfplan"
  apply "${D}/a.tfplan"
  [ "${status}" -eq 6 ]
  [ "${output}" = "$(printf '%s\n%s' 'Apply: 2 added, 0 changed, 0 destroyed.' '::error::apply left changes')" ]
  [ "$(cat "${D}/apply-summary.md")" = "$(printf '%s\n\n%s\n\n```text\n%s\n```' \
    'Apply: 2 added, 0 changed, 0 destroyed.' 'Verify: apply left changes.' '- terraform_data.t[0]')" ]
  [ -z "$(ls -A "${D}/rt")" ]
  quiet
}
