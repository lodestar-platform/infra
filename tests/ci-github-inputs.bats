#!/usr/bin/env bats
# scripts/ci-github-inputs.sh against a stub gh on PATH (contract: its GITHUB_ENV keys, its ::add-mask:: lines and their
# order). Every ID is a SENTINEL-* literal. Nothing here reaches GitHub.
#   ADMIN, APPVAR  what the stub answers for the first admin id and for RELEASE_APP_ID ("" answers nothing)

bats_require_minimum_version 1.5.0

setup() {
  S="$BATS_TEST_DIRNAME/../scripts/ci-github-inputs.sh"
  D="$BATS_TEST_TMPDIR"
  mkdir -p "$D/bin"
  cat > "$D/bin/gh" <<'STUB'
#!/usr/bin/env bash
# a value on GITHUB_ENV before the last call would be an export before every mask is in place
[[ ! -s "$GITHUB_ENV" ]] || echo "env-written-early" >> "$D/early"
echo "$*" >> "$D/calls"
case "$*" in
  "api orgs/o --jq .id") echo SENTINEL-org ;;
  "api orgs/o/repos --paginate --jq .[].id") printf 'SENTINEL-r1\nSENTINEL-r2\n' ;;
  "api orgs/o/members?role=admin --jq .[0].id") [[ -z "${ADMIN-SENTINEL-admin}" ]] || echo "${ADMIN-SENTINEL-admin}" ;;
  "api repos/o/fullstack_template/actions/variables/RELEASE_APP_ID --jq .value") [[ -z "${APPVAR-SENTINEL-app}" ]] || echo "${APPVAR-SENTINEL-app}" ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
  chmod +x "$D/bin/gh"
  export D GH_TOKEN=SENTINEL-token GITHUB_ENV="$D/env" PATH="$D/bin:$PATH"
  : > "$GITHUB_ENV"
}

@test "masks every value, in order, before anything is exported; GITHUB_ENV holds exactly two keys" {
  run --separate-stderr "$S" o
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '::add-mask::SENTINEL-org' '::add-mask::SENTINEL-r1' '::add-mask::SENTINEL-r2' \
    '::add-mask::SENTINEL-admin' '::add-mask::SENTINEL-app')" ]
  [ "$(cat "$GITHUB_ENV")" = "$(printf '%s\n' 'TF_VAR_owner_user_id=SENTINEL-admin' 'TF_VAR_release_app_id=SENTINEL-app')" ]
  [ ! -e "$D/early" ]
  [ -z "$stderr" ]
  # stdout carries a value only inside an ::add-mask:: line
  run ! grep -v '^::add-mask::' <<<"$output"
}

@test "the gh calls are exactly the four reads, in order, with the token never printed" {
  run --separate-stderr "$S" o
  [ "$status" -eq 0 ]
  [ "$(cat "$D/calls")" = "$(printf '%s\n' 'api orgs/o --jq .id' 'api orgs/o/repos --paginate --jq .[].id' \
    'api orgs/o/members?role=admin --jq .[0].id' 'api repos/o/fullstack_template/actions/variables/RELEASE_APP_ID --jq .value')" ]
  run ! grep -q SENTINEL-token <<<"$output$stderr"
  run ! grep -q SENTINEL-token "$GITHUB_ENV"
}

@test "the default org is lodestar-platform (the stub knows only org o, so the first call fails)" {
  run "$S"
  [ "$status" -ne 0 ]
  [ "$(head -1 "$D/calls")" = "api orgs/lodestar-platform --jq .id" ]
}

@test "GH_TOKEN and GITHUB_ENV are required, and nothing is written without them" {
  run env -u GH_TOKEN "$S" o
  [ "$status" -eq 1 ]
  [[ "$output" == *"GH_TOKEN"* ]]
  run env -u GITHUB_ENV "$S" o
  [ "$status" -eq 1 ]
  [[ "$output" == *"GITHUB_ENV"* ]]
  [ ! -e "$D/calls" ]
}

@test "an empty RELEASE_APP_ID is refused: ::error::, exit 1, nothing exported" {
  APPVAR="" run --separate-stderr "$S" o
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::a private input is empty"* ]]
  # bug: fixed in I2d (the empty value is masked as a bare ::add-mask:: line before the refusal)
  grep -qx '::add-mask::' <<<"$output"
  [ ! -s "$GITHUB_ENV" ]
  run ! grep -q SENTINEL-token <<<"$output$stderr"
}

@test "an empty admin list answers null today: ::add-mask::null and TF_VAR_owner_user_id=null (bug: fixed in I2d)" {
  # bug: fixed in I2d (gh --jq '.[0].id' prints the word null for an empty list; the script masks and exports it)
  ADMIN=null run "$S" o
  [ "$status" -eq 0 ]
  grep -qx '::add-mask::null' <<<"$output"
  grep -qx 'TF_VAR_owner_user_id=null' "$GITHUB_ENV"
}
