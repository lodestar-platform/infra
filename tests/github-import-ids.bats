#!/usr/bin/env bats
# scripts/github-import-ids.sh against a stub gh on PATH: nothing here reaches GitHub.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  D="$BATS_TEST_TMPDIR"
  mkdir -p "$D/s" "$D/github" "$D/bin"
  cp "$ROOT/scripts/github-import-ids.sh" "$D/s/"
  cat > "$D/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "api orgs/o/repos"*) printf 'infra false\ndeploy true\n' ;;
  "api repos/o/infra/rulesets") echo '[{"id":111,"name":"main"}]' ;;
  "api repos/o/deploy/rulesets") echo '{"message":"Upgrade"}'; exit 1 ;;
  "api repos/o/infra/environments --jq"*) printf 'prod\ngithub-pages\n' ;;
  "api repos/o/infra/environments/prod/deployment-branch-policies") echo '{"branch_policies":[{"id":222,"type":"branch","name":"main"}]}' ;;
  "api repos/o/deploy/environments --jq"*) ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
  chmod +x "$D/bin/gh"
}

@test "writes ruleset and deployment-policy imports, skips 403 repositories and github-pages" {
  PATH="$D/bin:$PATH" run "$D/s/github-import-ids.sh" o
  [ "$status" -eq 0 ]
  [ "$output" = "wrote 2 import blocks" ]
  f="$D/github/imports.local.tf"
  grep -qF 'to = module.repository["infra"].github_repository_ruleset.this["main"]' "$f"
  grep -qF 'id = "infra:111"' "$f"
  grep -qF 'github_repository_environment_deployment_policy.this["prod/branch/main"]' "$f"
  grep -qF 'id = "infra:prod:222"' "$f"
}

@test "a repository whose environments call answers 403 has none, quietly" {
  sed -i \
    -e 's|"api repos/o/deploy/rulesets") .*|"api repos/o/deploy/rulesets") echo '"'"'[{"id":333,"name":"main"}]'"'"' ;;|' \
    -e 's|"api repos/o/deploy/environments --jq"\*) ;;|"api repos/o/deploy/environments --jq"*) echo "gh: Resource not accessible by personal access token (HTTP 403)" >\&2; exit 1 ;;|' \
    "$D/bin/gh"
  PATH="$D/bin:$PATH" run "$D/s/github-import-ids.sh" o
  [ "$status" -eq 0 ]
  if grep -qE '403|Resource not accessible' <<<"$output"; then false; fi
  [ "$output" = "wrote 3 import blocks" ]
  grep -qF 'id = "infra:111"' "$D/github/imports.local.tf"
  grep -qF 'id = "deploy:333"' "$D/github/imports.local.tf"
}

@test "a public repository whose environments call fails is an error" {
  sed -i \
    -e 's|"api repos/o/deploy/environments --jq"\*) ;;|"api repos/o/deploy/environments --jq"*) echo "gh: HTTP 500" >\&2; exit 1 ;;|' \
    -e 's|printf '"'"'infra false\\ndeploy true\\n'"'"'|printf '"'"'infra false\\ndeploy false\\n'"'"'|' \
    "$D/bin/gh"
  PATH="$D/bin:$PATH" run "$D/s/github-import-ids.sh" o
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot list the environments of deploy"* ]]
}
