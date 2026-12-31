# CI applies: the rollout

- **When:** to switch CI applies on, and after a merge that changes `bootstrap/`.
- **Before you start:** [the CI apply flow](ci-apply-flow.md), and what [a command by hand](../README.md#before-a-command-by-hand) needs.
- **How long:** not measured.
- **Who:** the owner.

## 8. The bootstrap reminder

`bootstrap/` and `bootstrap/prod/` are never applied from CI. A merge that touches `bootstrap/**` plans no env root
for that reason. A merge that touches a module the bootstrap roots call (`modules/gcp-ci-applier/`, its
`roles/*.json` included, `modules/gcp-ci-planner/`, `modules/gcp-state-backend/`, `modules/gcp-gke-connect-role/`, and the four
of OpenBao and the platform: `gcp-openbao-unseal`, `gcp-openbao-alerts`, `gcp-platform-alerts`, `gcp-platform-backups`)
plans the env roots (`No changes` there) but changes bootstrap. In both cases the run's summary and the merged PR get
`bootstrap changed: apply by hand (docs/operations/deploy/ci-apply-rollout.md#8-the-bootstrap-reminder)`, so the change can't sit unapplied silently.

What you do: apply it by hand, with a saved plan you have read, as in [`bootstrap/README.md`](../../../bootstrap/README.md)
or [`bootstrap/prod/README.md`](../../../bootstrap/prod/README.md):

First [what a command by hand needs](../README.md#before-a-command-by-hand): without `bootstrap/override.tf` the plan would start
from an empty state and want to create everything.

✏️ (the saved plan changes nothing; the apply does)

```bash
export PATH="${PWD}/.tools/bin:${PATH}"
tofu -chdir=bootstrap init
tofu -chdir=bootstrap plan -out=bootstrap-change.tfplan
```

Expect: a plan with exactly the change the PR meant, and `0 to destroy`. Anything else: stop, and
`rm -f bootstrap/bootstrap-change.tfplan`.

✏️ Applies the reviewed plan.

```bash
tofu -chdir=bootstrap apply bootstrap-change.tfplan
rm -f bootstrap/bootstrap-change.tfplan
tofu -chdir=bootstrap plan
```

Expect: `Apply complete!` with the plan's counts, then `No changes.` For `bootstrap/prod`, the same with
`-chdir=bootstrap/prod`, in the production terminal.

When one change needs both, the bootstrap part goes first, in its own PR: for example a new role on the applier's
allowed list (`modules/gcp-ci-applier/roles/<root>.json`) before the env change that grants it. If they came in one
merge, apply bootstrap by hand before you approve the env run, or the apply fails on a permission.

## 9. The rollout

Run once, in order. Each step has its exact expected `Plan:` line and a stop condition; a stop means: delete the
saved plan, apply nothing, and paste the output. Until step 4 is done, the by-hand apply commands in the other
runbooks stay valid; after it, an env root changes through merge and approval only. Tick each step in the plan
(task L5.9) as you finish it.

### Step 1: merge, with APPLY_MODE unset

The Phase 5 pull request merges with `APPLY_MODE` unset, so `apply.yml` runs only `Apply disabled`.

🔍 Before merging, read the PR's `Plan envs/apps` summary (the `Plan` workflow). Expect:
`Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.` and 10 lines `- module.ci_planner.<...>: forget` (the
`removed` block in `envs/apps/main.tf`; nothing is applied yet). Stop if a count isn't 0 or any other address is
listed.

After the merge, the weekly drift run may open "Drift detected in envs/apps" for those 10 forgets; step 2b clears it
(the next drift run closes the issue).

### Step 2: the apps project, by hand

A normal runbook step, not break-glass: each part is its own reviewed plan and apply, in the `apps` terminal. No env
apply may run between 2a and 2b (`APPLY_MODE` stays unset).

**2a. `bootstrap/`, the move.** The planner is imported into `bootstrap/` as it is (`bootstrap/imports.tf`). The
bootstrap needs the planner's inputs, copied once from `envs/apps/terraform.tfvars`; `github_owner_id` is the same
value the planner was built with (it was `ci_github_owner_id` here before 2027-01-15; the old name still works).

✏️ Local files only; nothing is printed.

```bash
source ~/gke-setup.env
unset GH_REPO
export PATH="${PWD}/.tools/bin:${PATH}"
copy_var() {
  grep -q "^${1} " bootstrap/terraform.tfvars || sed -n "s/^${2} *= *\"\(.*\)\"\$/${1} = \"\1\"/p" envs/apps/terraform.tfvars | head -n 1 >> bootstrap/terraform.tfvars
}
copy_var project_number project_number
copy_var billing_account billing_account
copy_var github_owner_id github_owner_id
copy_var ci_github_repo_id ci_github_repo_id
tofu fmt bootstrap/terraform.tfvars
grep -cE '^(project_number|billing_account|github_owner_id|ci_github_repo_id) ' bootstrap/terraform.tfvars
```

Expect: `4`. Fewer: a key is missing in `envs/apps/terraform.tfvars`; add it by hand. `import_ci_planner` must stay
at its default `true` here (`false` would plan creates that conflict with the live planner).

✏️ (writes a saved plan; nothing changes in the cloud)

```bash
tofu -chdir=bootstrap init
tofu -chdir=bootstrap plan -out=ci-move.tfplan
tofu -chdir=bootstrap show -no-color ci-move.tfplan | grep -cE 'will be created|will be destroyed|must be replaced'
tofu -chdir=bootstrap show -no-color ci-move.tfplan | grep -E 'will be updated in-place'
```

Expect: `Plan: 10 to import, 0 to add, 1 to change, 0 to destroy.`, then `0`, then exactly one line,
`# module.ci_planner.google_project_service.this will be updated in-place` (it gains
`disable_on_destroy` and `disable_dependent_services`, which the importer leaves unset: state only, no API call).
With the pinned google provider (8.12.0) the importer already reads both, so the plan may instead show
`0 to change` and no in-place line (as it did on 2026-12-05); either is fine.
Stop on any create (any address under `module.ci_planner` created means an import id is wrong), any other change, or
any destroy.

✏️ State only.

```bash
tofu -chdir=bootstrap apply ci-move.tfplan
rm -f bootstrap/ci-move.tfplan
tofu -chdir=bootstrap plan
```

Expect: `Apply complete! Resources: 10 imported, 0 added, 1 changed, 0 destroyed.` (`0 changed` when the plan showed
`0 to change`), then `No changes.`

**2b. `envs/apps`, the release.** `envs/apps` forgets the planner without destroying it (the `removed` block). Its
`ci_*` tfvars line (`ci_github_repo_id`) is now bootstrap's; remove it first, or every plan warns about undeclared variables.

✏️ Local files only.

```bash
grep -vE '^(ci_github_repo_id) ' envs/apps/terraform.tfvars > envs/apps/terraform.tfvars.new
mv envs/apps/terraform.tfvars.new envs/apps/terraform.tfvars
grep -c '^ci_' envs/apps/terraform.tfvars
```

Expect: `0`.

✏️ (writes a saved plan; nothing changes in the cloud)

```bash
tofu -chdir=envs/apps init
tofu -chdir=envs/apps plan -out=ci-release.tfplan
tofu -chdir=envs/apps show -no-color ci-release.tfplan | grep -c 'will be removed from the OpenTofu state but will not be destroyed'
tofu -chdir=envs/apps show -no-color ci-release.tfplan | grep -cE 'will be (created|destroyed|updated in-place)|must be replaced'
```

Expect: `Plan: 0 to add, 0 to change, 0 to destroy, 10 to forget.`, then `10`, then `0`. Stop on any destroy, or on
any address outside `module.ci_planner`.

✏️ State only.

```bash
tofu -chdir=envs/apps apply ci-release.tfplan
rm -f envs/apps/ci-release.tfplan
tofu -chdir=envs/apps plan
```

Expect: `Apply complete! Resources: 0 added, 0 changed, 0 destroyed, 10 forgotten.`, then `No changes.`

Removed secrets: `TF_CI_GITHUB_REPOSITORY`, `TF_CI_SUB_CLAIM_PREFIX`, `TF_PROD_CI_GITHUB_REPOSITORY`, `TF_PROD_CI_GITHUB_OWNER_ID`, `TF_PROD_CI_GITHUB_REPO_ID` and `TF_PROD_CI_SUB_CLAIM_PREFIX` are no longer read by any gate or root. The transition was removed and applied on 2026-12-06, so the masks for the old subjects are gone from the workflows; the owner has deleted those that were set (looked up on 2026-12-31). No output holds the infra repository's ID any more (its identities live in `bootstrap/`, applied by hand), so `TF_CI_GITHUB_REPO_ID` is no longer read by any workflow and the owner can delete it: `env -u GH_REPO gh secret delete TF_CI_GITHUB_REPO_ID -R "${LODESTAR_REPO}"`.

**2c. `bootstrap/`, the new parts.** The applier (its own pool `github-infra-apply`, the service account
`tofu-applier`, and its conditioned grants) and the planner's provider condition extended to admit `apply.yml` on
`main`. If either flag is already in `bootstrap/terraform.tfvars` as `false`, set it to `true` by hand first: the
block below only appends a missing key.

🔍 The applier's KMS condition is filled from bootstrap's `region`, while the GKE key ring is built in `GCP_APPS_REGION`
(the variable `apply.yml` passes to `envs/apps`). They must be the same; no value is printed:

```bash
unset GH_REPO
b_region="$(sed -n 's/^region *= *"\(.*\)"$/\1/p' bootstrap/terraform.tfvars | head -n 1)"
[ -n "${b_region}" ] || b_region="$(sed -n '/^variable "region"/,/^}/s/^ *default *= *"\(.*\)"$/\1/p' bootstrap/variables.tf)"
e_region="$(gh variable get GCP_APPS_REGION -R "${LODESTAR_REPO}")"
if [ -n "${b_region}" ] && [ "${b_region}" = "${e_region}" ]; then printf 'region: same\n'; else printf 'region: DIFFERENT\n'; fi
unset b_region e_region
```

Expect: `region: same`. `region: DIFFERENT` (or an error from `gh`): stop. Set `region` in
`bootstrap/terraform.tfvars` to the region `envs/apps` is built in, then run the check again.

✏️ Local file, then a saved plan.

```bash
grep -qE '^(applier_enabled|enable_applier) ' bootstrap/terraform.tfvars || printf 'applier_enabled = true\n' >> bootstrap/terraform.tfvars
grep -q '^planner_admits_apply ' bootstrap/terraform.tfvars || printf 'planner_admits_apply = true\n' >> bootstrap/terraform.tfvars
tofu fmt bootstrap/terraform.tfvars
tofu -chdir=bootstrap plan -out=ci-applier.tfplan
tofu -chdir=bootstrap show -no-color ci-applier.tfplan | grep -E 'will be created' | grep -vc 'module.applier\[0\]'
tofu -chdir=bootstrap show -no-color ci-applier.tfplan | grep -E 'will be (updated in-place|destroyed)|must be replaced'
```

Expect: `Plan: 16 to add, 1 to change, 0 to destroy.`, then `0` (every create is under `module.applier[0]`: the pool,
the provider, the service account, 1 Workload Identity binding, 3 project roles, 6 conditioned IAM-admin roles, the
state bucket grant, the state key grant and 1 billing role), then exactly one line,
`# module.ci_planner.google_iam_workload_identity_pool_provider.this will be updated in-place`. Stop on anything else.

🔍 Lint each applier condition in the saved plan with Google's linter, `gcloud alpha iam policies lint-condition`
([Lint conditions in allow policies](https://cloud.google.com/iam/docs/linting-policies); it needs the `alpha`
component: `gcloud components install alpha`). Only the resource address and the number of findings are printed,
never the condition:

```bash
PJ="$(mktemp)"
C="$(mktemp)"
tofu -chdir=bootstrap show -json ci-applier.tfplan > "${PJ}"
jq -r '.resource_changes[] | select(.address | startswith("module.applier[0].")) | select((.change.after.condition // []) | length > 0) | .address' "${PJ}" | while IFS= read -r addr; do
  jq --arg a "${addr}" '.resource_changes[] | select(.address == $a) | .change.after.condition[0] | {title, description, expression}' "${PJ}" > "${C}"
  n="$(gcloud alpha iam policies lint-condition --condition-from-file="${C}" --format=json 2>/dev/null | jq '[.lintResults[]? | select(.severity == "ERROR" or .severity == "WARNING")] | length')"
  printf '%s: %s\n' "${addr}" "${n:-lint failed}"
done
rm -f "${PJ}" "${C}"
```

Expect: 6 lines, one per `module.applier[0].google_project_iam_member.applier_iam_admin["roles/..."]`, each ending
in `: 0`. Stop on any other count or `lint failed`: `rm -f bootstrap/ci-applier.tfplan`, and lint that condition
by hand without `2>/dev/null` (its output names the failing check, `validationUnitName`, but also echoes the
expression, which holds the project ID: don't paste it anywhere public).

✏️ Creates the applier and changes the planner's condition.

```bash
tofu -chdir=bootstrap apply ci-applier.tfplan
rm -f bootstrap/ci-applier.tfplan
tofu -chdir=bootstrap plan
```

Expect: `Apply complete! Resources: 16 added, 1 changed, 0 destroyed.`, then `No changes.` A `SERVICE_DISABLED` or a
permission error right after: wait 2 to 3 minutes, plan into a new file and apply that.

**2d. The environments and their secrets.** `apply-apps` and `apply-prod` (you as the required reviewer,
administrators can't bypass the rules (`can_admins_bypass: false`), `main` only, a 5-minute wait on prod) are code in
`github/` ([its README](../../../github/README.md)): the owner runs `make github-apply` locally. The secrets are never
set by OpenTofu; `scripts/github-settings-check.sh` verifies that each environment has a required reviewer.

🔐 The applier's two outputs go into the environment's secrets without being printed:

```bash
unset GH_REPO
printf '%s' "$(tofu -chdir=bootstrap output -raw applier_workload_identity_provider)" | gh secret set GCP_APPS_APPLIER_WIF_PROVIDER --env apply-apps -R "${LODESTAR_REPO}"
printf '%s' "$(tofu -chdir=bootstrap output -raw applier_service_account)" | gh secret set GCP_APPS_APPLIER_SA --env apply-apps -R "${LODESTAR_REPO}"
gh secret list --env apply-apps -R "${LODESTAR_REPO}" | cut -f1
```

Expect: two `Set Actions secret` lines, then `GCP_APPS_APPLIER_SA` and `GCP_APPS_APPLIER_WIF_PROVIDER`. An error from `tofu output`
(the output is null) means 2c wasn't applied: apply it, then run the block again.

### Step 3: the dry run

✏️ Sets the variable, then starts a read-only run.

```bash
unset GH_REPO
gh variable set APPLY_MODE --body plan -R "${LODESTAR_REPO}"
gh workflow run apply.yml -R "${LODESTAR_REPO}" -f root=apps -f mode=plan
sleep 10
gh run watch "$(gh run list --workflow apply.yml -R "${LODESTAR_REPO}" --limit 1 --json databaseId --jq '.[0].databaseId')" -R "${LODESTAR_REPO}"
```

Expect: the job `Plan envs/apps` succeeds, its summary says `Mode: plan; APPLY_MODE: plan.`,
`Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.` and `No changes.`, and no approval is requested. Stop on
any change (something is pending in `envs/apps`: find out why before going on). A login error
(`The given credential is rejected by the attribute condition` or `getAccessToken denied`) means 2c's condition
hasn't propagated or wasn't applied: wait a few minutes and run again.

🔍 The run's log is public: count every identifier in it, this repository's own IDs from `bootstrap/terraform.tfvars`
included (the values are never printed), and check that neither tfvars file is tracked by Git.

```bash
LOG="$(mktemp)"
gh run view "$(gh run list --workflow apply.yml -R "${LODESTAR_REPO}" --limit 1 --json databaseId --jq '.[0].databaseId')" --log -R "${LODESTAR_REPO}" > "${LOG}"
scan() {
  value="$(sed -n "s/^${2} *= *\"\(.*\)\"\$/\1/p" "${1}" | head -n 1)"
  [ -n "${value}" ] && printf '%s %s: %s\n' "${1}" "${2}" "$(grep -cF -- "${value}" "${LOG}")"
}
for key in project_id project_number billing_account budget_id state_bucket state_kms_key_id github_owner_id github_repo_id; do
  scan envs/apps/terraform.tfvars "${key}"
done
for key in github_owner_id ci_github_owner_id ci_github_repo_id; do
  scan bootstrap/terraform.tfvars "${key}"
done
rm -f "${LOG}"
git ls-files bootstrap/terraform.tfvars envs/apps/terraform.tfvars | wc -l
```

Expect: `0` for every key, then `0` tracked tfvars files. Any other count in the log is a leak: delete the run
(`gh run delete`), and stop. A tracked tfvars file must never be committed: remove it from the index
(`git rm --cached <file>`) before anything is pushed.

### Step 4: the first real run

✏️ Switch the full flow on:

```bash
unset GH_REPO
gh variable set APPLY_MODE --body apply -R "${LODESTAR_REPO}"
```

Expect: `Updated variable APPLY_MODE`. Then open a PR with a small, harmless change to `envs/apps` or a module it
uses: one resource changed in place, for example a description or a label. Its PR plan must read
`Plan: 0 to add, 1 to change, 0 to destroy, 0 to replace.` and name that one resource. Merge it.

Expect, in the `Apply` run of the merge: the job `Plan envs/apps` with the same `Plan:` line and a
`Plan digest (SHA-256)`, the PR comment `### envs/apps: plan, waiting for approval`, then (after your approval,
section 2) `Apply: 0 added, 1 changed, 0 destroyed.` and `Verify: No changes.`, and the PR comment
`### envs/apps: applied and verified`. Stop (reject the run) if the plan differs from the PR's. Run the log scan of
step 3 on this run too. From now on, every change to `envs/apps` goes through merge and approval.

### Step 5: production

When production is built ([production runbook](../setup/production-project-and-state.md)): the same steps, on `bootstrap/prod` and
`apply-prod`. Production is new, so nothing is imported or released: `bootstrap/prod` creates its planner and
its applier from the start.

**Prerequisite:** the owner follow-up 1 of section 10, a detection control for the CI identities' IAM, has landed
before production gets an applier. Don't start step 5 without it.

1. **`bootstrap/prod`** (production runbook step 2.1, with `applier_enabled` and `planner_admits_apply` already `true`
   in its tfvars): first the region check of step 2c, in the production terminal, with `bootstrap/prod` in place of
   `bootstrap` and `GCP_PROD_REGION` in place of `GCP_APPS_REGION` (expect `region: same`; stop otherwise). Then
   `Plan: 38 to add, 0 to change, 0 to destroy.`, all creates (computed from the config, not yet observed in a real plan; if your plan differs, stop and compare the resource list with `tofu state list`/the plan's resource addresses). Stop on anything else.
   Before the apply, lint its applier conditions as in step 2c (`-chdir=bootstrap/prod`, the saved plan's name);
   expect 6 lines, each ending in `: 0`, and stop otherwise.
2. **`envs/prod`**, the first build, by hand (production runbook step 3): `Plan: N to add, 0 to change, 0 to destroy.`
   with N from its step 3.3 (N = 23 + 10 * S + K, computed from the config, not yet observed in a real plan; if your plan differs, stop and compare the resource list with `tofu state list`/the plan's resource addresses), then `No changes.` Stop on any destroy or replace.
3. **The secrets:** the planner's `GCP_PROD_PLANNER_*` and `GCP_PROD_*` secrets (production runbook step 4), and the applier's, in the
   production terminal:

🔐

```bash
unset GH_REPO
printf '%s' "$(tofu -chdir=bootstrap/prod output -raw applier_workload_identity_provider)" | gh secret set GCP_PROD_APPLIER_WIF_PROVIDER --env apply-prod -R "${LODESTAR_REPO}"
printf '%s' "$(tofu -chdir=bootstrap/prod output -raw applier_service_account)" | gh secret set GCP_PROD_APPLIER_SA --env apply-prod -R "${LODESTAR_REPO}"
gh secret list --env apply-prod -R "${LODESTAR_REPO}" | cut -f1
```

Expect: `GCP_PROD_APPLIER_SA` and `GCP_PROD_APPLIER_WIF_PROVIDER`. Set them in the same sitting as the `GCP_PROD_*` secrets: with
`APPLY_MODE=apply`, the next merge that touches prod waits for approval and needs them.

4. **The dry run:** `gh workflow run apply.yml -R "${LODESTAR_REPO}" -f root=prod -f mode=plan`. Expect the job
   `Plan envs/prod` with `Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.` and `No changes.` Stop on any
   change. Scan its log as in production runbook step 4 (with `apply.yml` in place of `drift.yml`).
5. **The first real run:** a harmless change to `envs/prod`, as in step 4: its plan
   `Plan: 0 to add, 1 to change, 0 to destroy, 0 to replace.`; after the approval the 5-minute timer runs, then
   `Apply: 0 added, 1 changed, 0 destroyed.` and `Verify: No changes.`

## 10. Risks not enforced by IAM, and the owner follow-ups

The applier holds no Owner or Editor, and its IAM-admin roles can grant only the roots' own roles
(`modifiedGrantsByRole`, one allowed list per binding). It can't reach the state backend except through its two
state grants. Some reach can't be limited by IAM at all; [ci-applier-roles.md, "Not enforced by
IAM"](../ci-applier-roles.md#not-enforced-by-iam) lists each item with its source. In short:

- service-account-level IAM, and the CI pools and providers (an IAM-admin role can grant `workloadIdentityUser` on
  any service account, `tofu-planner` and `tofu-applier` included);
- Service Usage (disabling an API) and Billing (every budget on the account);
- audit config, IAM policies, custom roles and Principal Access Boundary bindings;
- an unconditioned project-wide `secretAccessor` grant;
- Autokey key handles, and the KMS location-name format (it fails closed).

What still controls them, per item (the guards of section 3):

| Risk | Guard that fires | Otherwise |
| --- | --- | --- |
| service-account IAM and service-account keys | `privileged-iam` | |
| the CI pools and providers, and everything under `gcp-github-wif` | `identity` | |
| a service account itself (create, change) | none | the approval and the audit logs |
| `iam.serviceAccountUser`: a node pool (or another resource) running as any service account, `tofu-applier` included | none | the approval and the audit logs |
| disabling an API | `destroy` (it deletes a `google_project_service`) | |
| enabling an API | none | the approval and the audit logs |
| billing-account IAM | `privileged-iam` | |
| budgets | none | the approval and the audit logs |
| audit config, IAM policies, custom roles, Principal Access Boundary | `privileged-iam` | |
| an unconditioned project-level `secretAccessor` grant | `privileged-iam` | |
| Autokey key handles | none | the approval and the audit logs |
| the KMS location-name format | none | it fails closed: only `keyRings.create` is blocked |

So the approval and the audit logs are the only control for the rows without a guard. So: read every guard hit before you pass an
`allow_*` input, and never pass one on a run whose plan you haven't read.

Also outside IAM: anyone with write access to this repository can change the workflow or the scripts in a PR, and
the planner then runs that code (read-only) on the PR. The applier only runs `apply.yml` from `main`, behind your
approval, and `main` takes pull requests only (no approval is required).

**Owner follow-ups** (open):

1. **A detection control for the CI identities' IAM** (a prerequisite of rollout step 5): for example a scheduled, read-only check that `bootstrap/` and
   `bootstrap/prod/` plan `No changes`, so a grant made outside the code is noticed.
2. **Per-secret grants** (`google_secret_manager_secret_iam_member`) instead of the project-level, conditioned
   `roles/secretmanager.secretAccessor` grants, so a compromised applier can't widen them unnoticed.
