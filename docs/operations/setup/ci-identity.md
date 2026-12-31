# CI identity runbook: PR plans and weekly drift (task L1.7)

- **When:** once, to give CI its plan and apply identities; section 8 takes them away again.
- **Before you start:** [the first import](../deploy/first-import.md) is done, and `gh` is logged in.
- **How long:** not measured.
- **Who:** the owner.

You run every command here yourself. Nothing in this repository applies anything on its own.
Commands work in bash and zsh. Run them from the repository root, in the same terminal, in order.

What this does: gives this repository's CI a read-only, keyless identity, so that:

- every pull request that touches `envs/apps/`, `modules/` or the plan workflow shows a plan summary in its job
  summary (`plan.yml`);
- a weekly run (Monday 06:00 UTC, or on demand) plans `main` and opens one issue "Drift detected in
  envs/apps" when the live project differs from the code (`drift.yml`). It closes that issue when the drift is gone.

Until you finish this runbook both workflows succeed without planning and write "CI identity not configured yet"
to the job summary.

**Where the identity lives.** Since task L5.3 the planner is defined in the bootstrap roots, next to the state
backend: `bootstrap/ci.tf` for the `apps` project and `bootstrap/prod/ci.tf` for production. The env roots hold no CI
identity and no grant on the state bucket or key, so no CI apply can change them. The bootstrap roots also hold the
CI applier (section 10), and you apply them by hand.

- **The `apps` project, where `envs/apps` created the planner first:** don't run sections 2 to 5. The planner moves
  into `bootstrap/` by import, with nothing destroyed:
  [CI applies, rollout step 2](../deploy/ci-apply-rollout.md#step-2-the-apps-project-by-hand). Sections 1, 6 and 7 still
  apply, with the outputs read from `bootstrap/`.
- **A project with no planner yet:** sections 1 to 7 create it in `bootstrap/`, with `import_ci_planner = false`.
- **Production:** section 9.

## What the identity can and cannot do

- A new pool `github-infra` and provider `lodestar-infra` (the pool of the application deploy workflows is not touched).
  The provider admits only this repository (immutable owner and repository IDs), only `plan.yml` and `drift.yml`,
  only on `main` or a pull request merge ref, and only for the events `pull_request`, `schedule` and `workflow_dispatch`.
- The service account `tofu-planner` can be impersonated by one member only, keyed on this repository's ID. The
  provider's condition limits the jobs to pull requests of this repository and `main`. The jobs use no GitHub environment.
- Roles, none of which writes: `roles/viewer`, `roles/iam.securityReviewer` and `roles/serviceusage.serviceUsageConsumer`
  on the project; `roles/storage.objectViewer` on the state bucket; `roles/cloudkms.cryptoKeyEncrypterDecrypter` on
  the state key (the state encryption calls Encrypt as well as Decrypt, so a decrypt-only role fails); and
  `roles/billing.viewer` on the billing account, **which includes cost data** (spend and budget). Custom
  billing roles need an organization, which this account does not have.
- It can read the encrypted state, and it is read-only, but anyone who can push a branch to this repository can
  read whatever the planner can read: the plan runs the branch's code with the planner identity, so a changed
  `plan.yml`, `scripts/ci-plan.sh`, a `.tf` file (for example a `data "external"`) or a provider change is enough.
  Give write access to this repository only to people you trust with that.
- Public logs: every identifying input is a repository secret, so GitHub masks it. The plan is never printed or
  uploaded; the job summary holds counts and resource addresses with their actions, never attribute values.
  A failing run prints only the `Error: ` lines, with every secret value replaced by `***` first (never cut).

### No custom OIDC subject template

Neither the organization nor any repository may set a custom OIDC subject template, a repository-level
`use_default: false` included. The planner's term (`assertion.sub.matches('^repo:[^:]+:(pull_request|ref:refs/heads/main)$')`)
assumes GitHub's default or immutable format, `repo:<...>:<context>`. A template changes that format: depending on its
keys it could refuse every plan, and one with `repo` and `ref` keys gives `repo:o/r:ref:refs/heads/main`, which could
admit an environment-bound job on main.

🔍 Look (`SERVICE_REPO` is a service repository, as owner/name):

```bash
unset GH_REPO
ORG="lodestar-platform"
SERVICE_REPO="paste-the-service-repository-as-owner-slash-name-here"
for r in "${LODESTAR_REPO}" "${SERVICE_REPO}"; do gh api "repos/${r}/actions/oidc/customization/sub" --jq .use_default; done
gh api "orgs/${ORG}/actions/oidc/customization/sub" > /dev/null 2>&1 && printf 'org template: SET\n' || printf 'org template: none\n'
```

Expect: `true` for each repository, then `org template: none` (the organization endpoint answers 404). A `false`, or
`org template: SET`: stop, and reset the template to the default.

## 1. This repository's IDs

```bash
source ~/gke-setup.env
unset GH_REPO
export LODESTAR_REPO="${GH_OWNER}/lodestar-infra"
export LODESTAR_REPO_ID="$(gh api "repos/${LODESTAR_REPO}" --jq .id)"
printf '%s\n' "${LODESTAR_REPO_ID}"
```

Expect: one number.

Save them:

```bash
grep -q '^export LODESTAR_REPO=' ~/gke-setup.env || printf 'export LODESTAR_REPO="%s"\n' "${LODESTAR_REPO}" >> ~/gke-setup.env
grep -q '^export LODESTAR_REPO_ID=' ~/gke-setup.env || printf 'export LODESTAR_REPO_ID="%s"\n' "${LODESTAR_REPO_ID}" >> ~/gke-setup.env
```

## 2. Add the variables to the bootstrap

The planner's inputs go into `bootstrap/terraform.tfvars`. `GH_OWNER_ID` and `PROJECT_NUMBER` come from the env file;
the billing account is copied from `envs/apps/terraform.tfvars`. `import_ci_planner = false` says there is no planner
to import. Each line is appended only if its key is absent, so running the block twice is harmless (a second copy of a
key fails every later plan with "Attribute redefined"):

```bash
grep -qE '^(github_owner_id|ci_github_owner_id) ' bootstrap/terraform.tfvars || printf 'github_owner_id = "%s"\n' "${GH_OWNER_ID}" >> bootstrap/terraform.tfvars
grep -q '^ci_github_repo_id ' bootstrap/terraform.tfvars || printf 'ci_github_repo_id = "%s"\n' "${LODESTAR_REPO_ID}" >> bootstrap/terraform.tfvars
grep -q '^project_number ' bootstrap/terraform.tfvars || printf 'project_number = "%s"\n' "${PROJECT_NUMBER}" >> bootstrap/terraform.tfvars
grep -q '^billing_account ' bootstrap/terraform.tfvars || sed -n 's/^billing_account *= *"\(.*\)"$/billing_account = "\1"/p' envs/apps/terraform.tfvars | head -n 1 >> bootstrap/terraform.tfvars
grep -q '^import_ci_planner ' bootstrap/terraform.tfvars || printf 'import_ci_planner = false\n' >> bootstrap/terraform.tfvars
tofu fmt bootstrap/terraform.tfvars
grep -c '= ""' bootstrap/terraform.tfvars
```

Expect: `0` (no empty value; `tofu fmt` may print the file name first). `terraform.tfvars` is git-ignored: never
commit it. If a key is already there with an old value, edit that line by hand: the block never overwrites.

## 3. Plan

First check whether the Cloud Billing API is on in the project:

```bash
gcloud services list --enabled --project "${PROJECT_ID}" --filter='config.name=cloudbilling.googleapis.com' --format='value(config.name)'
```

Empty output is expected: the plan's `cloudbilling` resource enables it. If the name is printed, the API is already on;
that is fine, because enabling an enabled API succeeds, so the apply is idempotent.

```bash
git pull
tofu -chdir=bootstrap init
tofu -chdir=bootstrap plan -out=ci-identity.tfplan
```

## 4. Acceptance

The `Plan:` line must read (with `-out`, the notes on outputs and the saved plan follow it):

```text
Plan: 11 to add, 0 to change, 0 to destroy.
```

The 11 adds, and nothing else:

- `module.ci_planner.google_iam_workload_identity_pool.this`
- `module.ci_planner.google_iam_workload_identity_pool_provider.this`
- `module.ci_planner.google_service_account.this`
- `module.ci_planner.google_service_account_iam_member.this` (keyed on the repository ID)
- 3 x `module.ci_planner.google_project_iam_member.this[...]` (`roles/viewer`, `roles/iam.securityReviewer`, `roles/serviceusage.serviceUsageConsumer`)
- `module.ci_planner.google_storage_bucket_iam_member.this`
- `module.ci_planner.google_kms_crypto_key_iam_member.this`
- `module.ci_planner.google_project_service.this`
- `module.ci_planner.google_billing_account_iam_member.this`

Two mechanical checks:

```bash
tofu -chdir=bootstrap show -no-color ci-identity.tfplan | grep -nE 'must be replaced|-/\+|will be destroyed|will be updated|to change|to destroy'
```

Only the summary line (`... 0 to change, 0 to destroy.`) may match.

```bash
tofu -chdir=bootstrap show -no-color ci-identity.tfplan | grep -E '^  # .* will be ' | sort
```

Expect exactly 11 lines, all `will be created`, all starting with `module.ci_planner.`, matching the list above.

### HARD STOP

> If the summary says anything but `11 to add, 0 to change, 0 to destroy`, if any other address appears, if
> any line says `must be replaced` or `will be destroyed`, or if one of the three role lists differs: DO NOT
> APPLY. Delete the plan file (`rm -f bootstrap/ci-identity.tfplan`), stop and paste the plan.

## 5. Apply

```bash
tofu -chdir=bootstrap apply ci-identity.tfplan
rm -f bootstrap/ci-identity.tfplan
tofu -chdir=bootstrap plan
```

The last command must print `No changes. Your infrastructure matches the configuration.`

If the apply fails on the billing member with `SERVICE_DISABLED` / "has not been used in project" right after the API was
enabled, the enablement has not propagated yet. Delete the plan file, wait, plan again into a new file (expect
`Plan: 1 to add, 0 to change, 0 to destroy.`, only the billing member) and apply that file:

```bash
rm -f bootstrap/ci-identity.tfplan
sleep 180
tofu -chdir=bootstrap plan -out=ci-identity-2.tfplan
tofu -chdir=bootstrap apply ci-identity-2.tfplan
rm -f bootstrap/ci-identity-2.tfplan
```

## 6. Set the secrets without printing them

Each value is its own repository secret, so GitHub masks each one in every log. Nothing below prints a value.

```bash
printf '%s' "$(tofu -chdir=bootstrap output -raw ci_workload_identity_provider)" | gh secret set GCP_APPS_PLANNER_WIF_PROVIDER --repo "${LODESTAR_REPO}"
printf '%s' "$(tofu -chdir=bootstrap output -raw ci_service_account)" | gh secret set GCP_APPS_PLANNER_SA --repo "${LODESTAR_REPO}"
```

The other nine secrets come from `envs/apps/terraform.tfvars`. The function reads one key and pipes it to `gh`:

```bash
set_secret() {
  sed -n "s/^${2} *= *\"\(.*\)\"\$/\1/p" envs/apps/terraform.tfvars | head -n 1 | tr -d '\n' | gh secret set "${1}" --repo "${LODESTAR_REPO}"
}
set_secret GCP_APPS_PROJECT_ID project_id
set_secret GCP_APPS_PROJECT_NUMBER project_number
set_secret GCP_APPS_BILLING_ACCOUNT billing_account
set_secret GCP_APPS_BUDGET_ID budget_id
set_secret GCP_APPS_BUDGET_DISPLAY_NAME budget_display_name
set_secret GCP_APPS_GITHUB_OWNER_ID github_owner_id
set_secret GCP_APPS_GITHUB_REPO_ID github_repo_id
set_secret GCP_APPS_STATE_BUCKET state_bucket
set_secret GCP_APPS_STATE_KMS_KEY_ID state_kms_key_id
```

Expect: one `Set Actions secret` line per secret. Removed secrets: `TF_CI_GITHUB_REPO_ID`, `TF_PROD_CI_GITHUB_REPOSITORY`, `TF_PROD_CI_GITHUB_OWNER_ID`, `TF_PROD_CI_GITHUB_REPO_ID` and `TF_PROD_CI_SUB_CLAIM_PREFIX` are no longer read by any gate or root. The secrets `TF_GITHUB_REPOSITORY`, `TF_SUB_CLAIM_PREFIX`, `TF_GITHUB_TRANSFER_OWNER_ID`, `TF_CI_GITHUB_REPOSITORY` and `TF_CI_SUB_CLAIM_PREFIX` are not set any more and no workflow reads them; the transition was removed and applied on 2026-12-06, and the owner deletes them as in [Delete the secrets of the removed transfer](#delete-the-secrets-of-the-removed-transfer). `TF_CI_GITHUB_REPO_ID` is no longer read by any workflow or script: the owner may delete it with `env -u GH_REPO gh secret delete TF_CI_GITHUB_REPO_ID -R "${LODESTAR_REPO}"`. The `ci_github_repo_id` line in the untracked `bootstrap/terraform.tfvars` stays, because `bootstrap` still reads it. Check that all eleven apps secrets exist (names only; once section 9 is done the list also holds the 8 `TF_PROD_*` secrets, 19 in total):

```bash
gh secret list --repo "${LODESTAR_REPO}" | cut -f1 | sort
```

Expect these 11 names (plus the `TF_PROD_*` ones after section 9): `GCP_APPS_PLANNER_SA`, `GCP_APPS_PLANNER_WIF_PROVIDER`, `GCP_APPS_BILLING_ACCOUNT`, `GCP_APPS_BUDGET_DISPLAY_NAME`,
`GCP_APPS_BUDGET_ID`, `GCP_APPS_GITHUB_OWNER_ID`, `GCP_APPS_GITHUB_REPO_ID`, `GCP_APPS_PROJECT_ID`, `GCP_APPS_PROJECT_NUMBER`,
`GCP_APPS_STATE_BUCKET`, `GCP_APPS_STATE_KMS_KEY_ID`.

If a secret is wrong, run `set_secret` for it again. Never set a secret with `echo`.

The region and the zone are not identifying, so they are repository variables, not secrets. They must be
the values your live cluster uses (the ones in `~/gke-setup.env`): the workflows pass them to `region` and
`zone`, and a different value would plan a replacement of the cluster and everything in the region.

```bash
gh variable set GCP_APPS_REGION --body "${REGION}" --repo "${LODESTAR_REPO}"
gh variable set GCP_APPS_ZONE --body "${ZONE}" --repo "${LODESTAR_REPO}"
gh variable list --repo "${LODESTAR_REPO}"
```

Expect exactly these 2 variables, `GCP_APPS_REGION` and `GCP_APPS_ZONE`, with your region and zone. The workflows check all
13 values (11 secrets and 2 variables) and skip the plan with the "not configured yet" notice if one is missing.

### Delete the secrets of the removed transfer

The owner-transfer transition was removed and applied on 2026-12-06 (`envs/apps` through CI, `bootstrap/` by hand, then
a drift run without drift). No state or output holds the old subjects any more, so the workflows no longer mask them
and nothing reads these five secrets. The owner deletes them:

```bash
env -u GH_REPO gh secret delete TF_GITHUB_TRANSFER_OWNER_ID -R "${LODESTAR_REPO}"
env -u GH_REPO gh secret delete TF_GITHUB_REPOSITORY -R "${LODESTAR_REPO}"
env -u GH_REPO gh secret delete TF_SUB_CLAIM_PREFIX -R "${LODESTAR_REPO}"
env -u GH_REPO gh secret delete TF_CI_GITHUB_REPOSITORY -R "${LODESTAR_REPO}"
env -u GH_REPO gh secret delete TF_CI_SUB_CLAIM_PREFIX -R "${LODESTAR_REPO}"
```

Expect: `gh secret list -R "${LODESTAR_REPO}"` no longer shows them.

## 7. First run

```bash
gh workflow run drift.yml --repo "${LODESTAR_REPO}"
gh run watch --repo "${LODESTAR_REPO}"
```

Expect: the run succeeds, its job summary says `Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.` and
`No changes.`, and no drift issue is opened. A permission error right after the apply can be IAM propagation:
wait a few minutes and run it again.

A pull request that touches `envs/apps/`, `modules/`, `scripts/ci-plan.sh`, `scripts/ci-changed.sh` or `plan.yml` now
shows its plan summary in the job summary of the `Plan` workflow (the apps job; the production job is section 9).

## 8. Rollback

- In `bootstrap/`: remove the `ci_planner` module call (and the `applier` call, which depends on it) from `ci.tf`,
  the import blocks of `imports.tf` and the two `ci_*` outputs. Plan: only destroys under `module.ci_planner` (and
  `module.applier[0]`) (the one allowed destroy case; anything else is a stop), then apply, by hand.
- Delete the 2 variables and the 11 secrets:

```bash
for name in GCP_APPS_PLANNER_SA GCP_APPS_PLANNER_WIF_PROVIDER GCP_APPS_BILLING_ACCOUNT GCP_APPS_BUDGET_DISPLAY_NAME GCP_APPS_BUDGET_ID GCP_APPS_GITHUB_OWNER_ID GCP_APPS_GITHUB_REPO_ID GCP_APPS_PROJECT_ID GCP_APPS_PROJECT_NUMBER GCP_APPS_STATE_BUCKET GCP_APPS_STATE_KMS_KEY_ID; do
  gh secret delete "${name}" --repo "${LODESTAR_REPO}"
done
gh variable delete GCP_APPS_REGION --repo "${LODESTAR_REPO}"
gh variable delete GCP_APPS_ZONE --repo "${LODESTAR_REPO}"
```

- A deleted Workload Identity pool or provider is soft-deleted for 30 days, and its id cannot be reused until
  it is purged: to recreate the identity right away, undelete it (`gcloud iam workload-identity-pools undelete`)
  and import it, or pick another `pool_id`.

## 9. Production planner

Production has its own read-only planner (its own pool, provider and service account in the production project),
defined in `bootstrap/prod/ci.tf`, so nothing in the non-production project can read production state. The jobs `plan-prod` in `plan.yml` and
`drift-prod` in `drift.yml` use only the secrets and variable below. Until all of them exist the jobs succeed without
planning and write "Production CI identity not configured yet" to the job summary. The pull-request job plans only
when `envs/prod/`, `bootstrap/prod/`, `modules/`, `scripts/ci-plan.sh`, `scripts/ci-changed.sh` or `plan.yml` changed.

Apply `bootstrap/prod` and `envs/prod` first ([production runbook](production-project-and-state.md), steps 2 and 3), then set
these. Where each value comes from:

| Name | Kind | Source |
|---|---|---|
| `GCP_PROD_PLANNER_WIF_PROVIDER` | secret | `bootstrap/prod` output `ci_workload_identity_provider` |
| `GCP_PROD_PLANNER_SA` | secret | `bootstrap/prod` output `ci_service_account` |
| `GCP_PROD_PROJECT_ID` | secret | `envs/prod/terraform.tfvars`, `project_id` |
| `GCP_PROD_PROJECT_NUMBER` | secret | tfvars, `project_number` |
| `GCP_PROD_BILLING_ACCOUNT` | secret | tfvars, `billing_account` |
| `GCP_PROD_SERVICES` | secret | tfvars, `services` as one compact JSON line (below) |
| `GCP_PROD_STATE_BUCKET` | secret | `bootstrap/prod` output `state_bucket` (also tfvars `state_bucket`) |
| `GCP_PROD_STATE_KMS_KEY_ID` | secret | `bootstrap/prod` output `kms_key_id` (also tfvars `state_kms_key_id`) |
| `GCP_PROD_REGION` | variable | tfvars, `region` (the region is not identifying) |
| `GCP_PROD_NODE_LOCATIONS` | variable | tfvars, `node_locations` as a JSON list |

The planner is not tied to any `apps` value. `GCP_PROD_NODE_LOCATIONS` is a variable holding a JSON list of zones, for
example `["europe-west1-b","europe-west1-c"]` (it must equal `node_locations` in your tfvars). `budget_display_name`
and `state_prefix` must keep their defaults, because CI cannot set them. A different `state_prefix` makes CI plan
against an empty state: a full create plan and a drift issue listing every address.

Choose generic service keys in `services` (for example `site`, not a project's real name): the keys appear in resource
addresses and in the pool IDs `gh-<key>`, and they are not masked.

Set the two outputs without printing them. `GH_REPO` must be unset first, or `gh` targets another repository:

```bash
unset GH_REPO
printf '%s' "$(tofu -chdir=bootstrap/prod output -raw ci_workload_identity_provider)" | gh secret set GCP_PROD_PLANNER_WIF_PROVIDER -R "${LODESTAR_REPO}"
printf '%s' "$(tofu -chdir=bootstrap/prod output -raw ci_service_account)" | gh secret set GCP_PROD_PLANNER_SA -R "${LODESTAR_REPO}"
```

The string keys come from `envs/prod/terraform.tfvars`. The function reads one key and pipes it to `gh`:

```bash
set_prod_secret() {
  sed -n "s/^${2} *= *\"\(.*\)\"\$/\1/p" envs/prod/terraform.tfvars | head -n 1 | tr -d '\n' | gh secret set "${1}" -R "${LODESTAR_REPO}"
}
set_prod_secret GCP_PROD_PROJECT_ID project_id
set_prod_secret GCP_PROD_PROJECT_NUMBER project_number
set_prod_secret GCP_PROD_BILLING_ACCOUNT billing_account
set_prod_secret GCP_PROD_STATE_BUCKET state_bucket
set_prod_secret GCP_PROD_STATE_KMS_KEY_ID state_kms_key_id
```

`services` is a map of objects, so it goes in as one secret holding compact JSON. `tofu console` evaluates the
variable from the tfvars file and `jq -c` makes it one line (GitHub masks a multi-line secret line by line, so a
pretty-printed value would mask `{` and `}`). Nothing is printed:

```bash
printf 'jsonencode(var.services)' | tofu -chdir=envs/prod console | jq -r . | jq -c . | gh secret set GCP_PROD_SERVICES -R "${LODESTAR_REPO}"
```

If `tofu console` asks for a backend, run `tofu -chdir=envs/prod init` first. Then the region variable:

```bash
sed -n 's/^region *= *"\(.*\)"$/\1/p' envs/prod/terraform.tfvars | head -n 1 | tr -d '\n' | gh variable set GCP_PROD_REGION -R "${LODESTAR_REPO}"
```

If `region` is not in the tfvars, the default is `europe-west1`: set it with `gh variable set GCP_PROD_REGION --body europe-west1 -R "${LODESTAR_REPO}"`.
The zones (not identifying):

```bash
gh variable set GCP_PROD_NODE_LOCATIONS --body '["europe-west1-b","europe-west1-c"]' -R "${LODESTAR_REPO}"
```

Check the names (never the values):

```bash
gh secret list -R "${LODESTAR_REPO}" | cut -f1 | grep '^GCP_PROD_' | sort
gh variable list -R "${LODESTAR_REPO}" | cut -f1 | grep '^GCP_PROD_'
```

Expect 8 secrets and 2 variables.

How the logs stay clean: every value is a secret, so GitHub masks it. For `GCP_PROD_SERVICES` the job also parses the JSON
with `jq` before any `tofu` command and registers every string and number in it with `::add-mask::`, plus the owner
and the repository of every `<owner>/<repo>` value. The same values go to the literal redaction of error lines,
longest first. The JSON is read from the environment and never echoed; invalid JSON fails the job without printing it.

### First production drift run

```bash
gh workflow run drift.yml -R "${LODESTAR_REPO}"
gh run watch -R "${LODESTAR_REPO}"
```

Expect: the job `Drift envs/prod` succeeds, its summary says `No changes.`, and no issue "Drift detected in envs/prod"
exists. A permission error right after the apply can be IAM propagation: wait and run it again.

### Public-log identifier scan

The repository is public, so scan the finished run's log for every identifier before you trust the setup. The values are
read from the tfvars file and never printed; `grep -F -f` reads the patterns from stdin, and `-c` prints counts only:

```bash
RUN_ID="$(gh run list --workflow drift.yml -R "${LODESTAR_REPO}" --limit 1 --json databaseId --jq '.[0].databaseId')"
gh run view "${RUN_ID}" -R "${LODESTAR_REPO}" --log > "${TMPDIR:-/tmp}/prod-run.log"
{
  sed -n -e '/^region /d' -e 's/^[a-z_]* *= *"\([^"]\{3,\}\)"$/\1/p' envs/prod/terraform.tfvars bootstrap/prod/terraform.tfvars
  printf 'jsonencode(var.services)' | tofu -chdir=envs/prod console | jq -r . | jq -r '.. | strings | select(length > 2) | (., (select(test("^[^/]+/[^/]+$")) | split("/")[]))'
} | grep -F -f - -c "${TMPDIR:-/tmp}/prod-run.log"
rm -f "${TMPDIR:-/tmp}/prod-run.log"
```

Expect `0`. Any other number is a leak: delete the run (`gh run delete`), rotate what leaked, and fix the masking before
the next run. The `region` line is left out because the plan step always prints it (it is not identifying). A dotted
repository name appears regex-escaped (`\\.`) inside the provider's attribute condition, so an error line quoting that
condition is masked on the escaped form only if the job registered it: the job masks the plain and the escaped forms,
and the scan above would not find the escaped one, so also run `grep -c` for each dotted name written with `\.`.

### Rollback of the production planner

Delete the 8 secrets and the 2 variables:

```bash
for name in GCP_PROD_PLANNER_WIF_PROVIDER GCP_PROD_PLANNER_SA GCP_PROD_PROJECT_ID GCP_PROD_PROJECT_NUMBER GCP_PROD_BILLING_ACCOUNT GCP_PROD_SERVICES GCP_PROD_STATE_BUCKET GCP_PROD_STATE_KMS_KEY_ID; do
  gh secret delete "${name}" -R "${LODESTAR_REPO}"
done
gh variable delete GCP_PROD_REGION -R "${LODESTAR_REPO}"
gh variable delete GCP_PROD_NODE_LOCATIONS -R "${LODESTAR_REPO}"
```

The production jobs then skip with the "not configured yet" notice.

## 10. The CI applier: environment secrets

CI applies (`apply.yml`) use a second identity per project, the applier `tofu-applier`, in its own pool
`github-infra-apply`. It is defined next to the planner (`module "applier"` in `bootstrap/ci.tf` and
`bootstrap/prod/ci.tf`, behind `applier_enabled`), and it logs in only from `apply.yml` on `main`, in the GitHub
environment `apply-<root>`, after your approval. Its two values are secrets of that environment, not repository
secrets, so only a job that passed the approval can read them:

| Name | Environment | Source |
|---|---|---|
| `GCP_APPS_APPLIER_WIF_PROVIDER` | `apply-apps` | `bootstrap` output `applier_workload_identity_provider` |
| `GCP_APPS_APPLIER_SA` | `apply-apps` | `bootstrap` output `applier_service_account` |
| `GCP_PROD_APPLIER_WIF_PROVIDER` | `apply-prod` | `bootstrap/prod` output `applier_workload_identity_provider` |
| `GCP_PROD_APPLIER_SA` | `apply-prod` | `bootstrap/prod` output `applier_service_account` |

The commands, the environments (code in `github/`, see [its README](../../../github/README.md)) and the order are in
[CI applies, rollout step 2](../deploy/ci-apply-rollout.md#step-2-the-apps-project-by-hand) (`apps`) and
[step 5](../deploy/ci-apply-rollout.md#step-5-production) (production). An apply job that says
`not configured: GCP_<ROOT>_APPLIER_WIF_PROVIDER GCP_<ROOT>_APPLIER_SA (GCP_<ROOT>_APPLIER_* are secrets of the environment apply-<root>)` stops before
it logs in: set the two secrets, then start a new run. How approvals, dry runs and failures work:
[CI applies](../deploy/ci-apply-flow.md).

## 11. The owner's sitting after the rename merge

The workflows read only the names `GCP_<ROOT>_<ROLE>_<THING>` and `APPLY_MODE`, and the approval environments are `apply-apps` and `apply-prod`. This sitting finishes the move; until step 3 is done, an apply job stops with `not configured`. Do the steps in order.

1. **bootstrap.** The applier's binding names the new environment, so it is replaced:

```bash
tofu -chdir=bootstrap plan -input=false -no-color 2>&1 | grep -E '^Plan:|No changes|^Error'
```

Expect `Plan: 1 to add, 0 to change, 1 to destroy.` `-no-color` keeps the color code from hiding `Plan:` from `^Plan:`, and `^Error` shows a failed plan instead of nothing. Then `tofu -chdir=bootstrap apply -input=false`, and answer `yes` only on that same line. Production, once built: the same with `bootstrap/prod`.

2. **github.** `scripts/github-apply.sh --allow-destroy` (not `make github-apply`: the plan deletes GitHub objects, which the default refuses), after the token routine of [the GitHub settings page](github-settings-and-export.md#apply-and-check-the-settings-as-code). The two environments get new names, and a GitHub environment's name is its identity, so each old one is destroyed and a new one created (with its reviewer, wait timer and deployment policy). Expect the summary line `Plan: 0 to import, 4 to add, 0 to change, 4 to destroy, 0 to replace.` (the script's own format; it appends `, 8 to move` when the eight moves of [CI applies](../deploy/ci-apply-flow.md) are still pending), the four lines `delete module.repository["infra"].github_repository_environment.this["infra-apply-apps"]`, the same for `infra-apply-prod`, and the two `delete ...github_repository_environment_deployment_policy.this["infra-apply-<root>/branch/main"]` lines (2 environments and 2 deployment policies), then `Policy: no hits.` and `This plan destroys 4 GitHub objects (listed above).` Type `destroy` only if exactly those 4 are listed. How that is derived: in `modules/github-repository/main.tf` each environment is one `github_repository_environment` and one `github_repository_environment_deployment_policy` per branch pattern; `github/repositories.tf` has two environments with one pattern (`main`) each, so 2 + 2 = 4 added under the new names and 4 destroyed under the old ones. The new environments carry `import_enabled = false` in `github/repositories.tf`, so they are created, not imported, and the line keeps `0 to import`. Nothing else in the plan depends on the environment names.

3. **The two applier secrets in `apply-apps`.** The old environment took its secrets with it. `gh` prefers a `GITHUB_TOKEN` in the environment over its stored login, and the fine-grained apply token cannot write secrets, so the block starts by unsetting it:

```bash
unset GITHUB_TOKEN GH_TOKEN
set_env_output() {
  local v
  v="$(tofu -chdir=bootstrap output -raw "${3}" 2>/dev/null)"
  if [ -z "${v}" ]; then printf 'MISSING: %s (bootstrap output %s)\n' "${2}" "${3}"; return 1; fi
  printf '%s' "${v}" | gh secret set "${2}" --env "${1}" --repo "${LODESTAR_REPO}"
}
set_env_output apply-apps GCP_APPS_APPLIER_WIF_PROVIDER applier_workload_identity_provider
set_env_output apply-apps GCP_APPS_APPLIER_SA applier_service_account
gh secret list --env apply-apps -R "${LODESTAR_REPO}" | cut -f1
```

Expect one `Set Actions secret` line per secret, then `GCP_APPS_APPLIER_SA` and `GCP_APPS_APPLIER_WIF_PROVIDER`. Production gets the same with `apply-prod`, `GCP_PROD_APPLIER_*` and `-chdir=bootstrap/prod`, once production is built.

4. **Delete the old repository-level names.** The environment secrets went with their environment.

```bash
unset GH_REPO
for name in GCP_CI_WIF_PROVIDER GCP_CI_SA TF_PROJECT_ID TF_PROJECT_NUMBER TF_BILLING_ACCOUNT TF_BUDGET_ID TF_BUDGET_DISPLAY_NAME TF_GITHUB_OWNER_ID TF_GITHUB_REPO_ID TF_STATE_BUCKET TF_STATE_KMS_KEY_ID \
  TF_PROD_CI_WIF_PROVIDER TF_PROD_CI_SA TF_PROD_PROJECT_ID TF_PROD_PROJECT_NUMBER TF_PROD_BILLING_ACCOUNT TF_PROD_SERVICES TF_PROD_STATE_BUCKET TF_PROD_STATE_KMS_KEY_ID; do
  gh secret delete "${name}" -R "${LODESTAR_REPO}"
done
for name in TF_REGION TF_ZONE TF_PROD_REGION TF_PROD_NODE_LOCATIONS APPLY_ENABLED; do
  gh variable delete "${name}" -R "${LODESTAR_REPO}"
done
{ gh secret list -R "${LODESTAR_REPO}" | cut -f1; gh variable list -R "${LODESTAR_REPO}" | cut -f1; } | grep -c -E '^(GCP_CI_|TF_PROJECT_|TF_BILLING_|TF_BUDGET_|TF_GITHUB_OWNER_ID|TF_GITHUB_REPO_ID|TF_STATE_|TF_REGION|TF_ZONE|TF_PROD_|APPLY_ENABLED)' || true
```

Expect no output for a name that is gone, and `HTTP 404` for one that was never set (harmless). The last line counts the old names left: it must print `0`. The old names map one to one: `GCP_CI_*` to `GCP_APPS_PLANNER_*`, `TF_PROD_CI_*` to `GCP_PROD_PLANNER_*`, `APPLY_WIF_PROVIDER` and `APPLY_SA` to `GCP_<ROOT>_APPLIER_*`, and `TF_<X>` and `TF_PROD_<X>` to `GCP_APPS_<X>` and `GCP_PROD_<X>`.

5. **A drift run.** Dispatch `drift.yml` (Actions, Drift, Run workflow). Expect every root green with no changes (no drift issue opened).
