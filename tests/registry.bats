#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/registry_check.py over registry/projects/ and the fixtures of tests/fixtures/registry/: every pass-* set is
# accepted, every fail-* set is refused for its own reason.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  FIXTURES="${BATS_TEST_DIRNAME}/fixtures/registry"
  PY="${ROOT}/.tools/uv-tools/checkov/bin/python"
}

check() { "${PY}" -I "${ROOT}/scripts/registry_check.py" "$@"; }

# cases: <fixture>|<what stderr must say>
cases() {
  cat <<'CASES'
fail-unknown-field|shop.yaml: unknown field window
fail-unknown-env-field|shop.yaml: environments.dev: unknown field quota
fail-missing-field|'profile' is a required property
fail-mode|shop.yaml: mode:
fail-profile|shop.yaml: profile:
fail-watch-with-image-rules|docs.yaml: environments.dev: a watch entry has no image_rules
fail-watch-with-secret-store|docs.yaml: environments.dev: a watch entry has no secret_store
fail-managed-without-image-rules|'image_rules' is a required property
fail-managed-without-secret-store|'secret_store' is a required property
fail-secret-store|shop.yaml: environments.dev.secret_store:
fail-own-signer-in-prod|docs.yaml: environments: accept_own_signer is for dev and qa only
fail-environment|docs.yaml: environments: unknown field staging
fail-no-environment|shop.yaml: environments:
fail-file-name|other.yaml: the file is not named after the entry
fail-name|Shop_1.yaml: name:
fail-name-too-long|.yaml: name:
fail-name-reserved|platform.yaml: name:
fail-namespace|shop.yaml: environments.dev.namespaces.0:
fail-namespace-too-long|shop.yaml: environments.dev.namespaces.0:
fail-namespace-reserved|shop.yaml: environments.dev.namespaces.0:
fail-shared-namespace|shop.yaml: namespace web of cluster apps is already in blog.yaml
fail-shared-namespace-one-entry|shop.yaml: namespace web of cluster apps is already in shop.yaml
fail-same-repository|shop.yaml: the repository is already in blog.yaml
fail-repository-below|shop.yaml: repository:
fail-image-below-another|shop.yaml: allow_images lists an image below the repository of blog.yaml
fail-image-by-tag|shop.yaml: allow_images.0:
fail-image-registry|shop.yaml: allow_images.0:
fail-image-project|shop.yaml: allow_images.0:
fail-email|shop.yaml:11: an e-mail address
fail-domain|shop.yaml:11: a domain
fail-address|shop.yaml:11: an IP address
fail-number|shop.yaml:11: a long number
fail-billing-account|shop.yaml:11: a billing account
fail-duplicate-key|shop.yaml: a key stands twice
fail-not-yaml|shop.yaml: not YAML
fail-not-a-mapping|shop.yaml: top level:
fail-file-type|blog.yml: only <name>.yaml files belong here
fail-empty|no entry
CASES
}

@test "the two real entries pass" {
  run --separate-stderr check
  [ "${status}" -eq 0 ] || { echo "${stderr}"; false; }
  [ "${output}" = "registry: 2 entries, no problem" ]
}

@test "the two real entries are the trial project, managed, and the template, watched only" {
  grep -qx 'mode: managed' "${ROOT}/registry/projects/release-trial.yaml"
  grep -qx 'mode: watch' "${ROOT}/registry/projects/fullstack-template.yaml"
}

@test "every pass-* fixture passes" {
  local d
  for d in "${FIXTURES}"/pass-*; do
    run check "${d}"
    [ "${status}" -eq 0 ] || { echo "${d##*/}: ${output}"; false; }
  done
}

@test "every fail-* fixture is refused, with its reason" {
  local name want
  while IFS='|' read -r name want; do
    run --separate-stderr check "${FIXTURES}/${name}"
    [ "${status}" -eq 1 ] || { echo "${name}: exit ${status}: ${stderr}"; false; }
    [[ "${stderr}" == *"${want}"* ]] || { echo "${name}: ${stderr}"; false; }
  done < <(cases)
}

@test "every fail-* fixture has a case" {
  [ "$(cases | cut -d'|' -f1 | sort)" = "$(cd "${FIXTURES}" && printf '%s\n' fail-* | sort)" ]
}

@test "a refusal does not repeat the identifier it found (CI logs are public)" {
  local name
  for name in fail-email fail-domain fail-address fail-number fail-image-project; do
    run check "${FIXTURES}/${name}"
    [[ "${output}" != *example.com* && "${output}" != *192.0.2.10* && "${output}" != *123456789012* && "${output}" != *some-project* ]] || { echo "${name}: ${output}"; false; }
  done
}

@test "every field of the schema has a description" {
  run "${PY}" -I - "${ROOT}/registry/project.schema.json" <<'PY'
import json, sys
def walk(node, path):
    for name, sub in node.get("properties", {}).items():
        if "$ref" not in sub and "description" not in sub:
            print(f"{path}{name}")
        walk(sub, f"{path}{name}.")
    for sub in node.get("$defs", {}).values():
        walk(sub, f"{path}$defs.")
with open(sys.argv[1]) as f:
    walk(json.load(f), "")
PY
  [ "${status}" -eq 0 ]
  [ -z "${output}" ] || { echo "no description: ${output}"; false; }
}

@test "more than one argument or a missing folder is misuse" {
  run check a b
  [ "${status}" -eq 2 ]
  run check "${BATS_TEST_TMPDIR}/none"
  [ "${status}" -eq 2 ]
}

@test "make check and CI run the check" {
  grep -qE '^check: .*\bregistry-check\b' "${ROOT}/Makefile"
  grep -qE '^ +run: make registry-check$' "${ROOT}/.github/workflows/ci.yml"
}
