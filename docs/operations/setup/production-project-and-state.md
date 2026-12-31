# Production runbook: the production project and its regional cluster

- **When:** once, when a project needs production.
- **Before you start:** [the workstation](workstation.md) and your own `gcloud` login.
- **How long:** not measured.
- **Who:** the owner.

You run every command here yourself, by hand, in zsh, with your own `gcloud` login, and paste the output back
when something differs. Nothing in this repository applies anything on its own. It builds the production
project from [`envs/prod`](../../../envs/prod) and [`bootstrap/prod`](../../../bootstrap/prod): its own project, state bucket,
KMS keys, regional GKE cluster `prod`, deploy identities, secret containers and budget. The design is in
`docs/designs/2026-11-27-production-environment.md`. The commands of each stage are adapted from what was run for `apps`: the
[operations runbook](../README.md) (stages named "ops 5.3" and so on), the
[import runbook](../deploy/first-import.md), the [hardening runbook](../deploy/gke-hardening.md) and the
[CI identity runbook](ci-identity.md).

This page is public. It holds no real project ID, number, account, e-mail, ID or secret: every value is a
variable from `~/prod-setup.env` or a placeholder.

## How to read this runbook

After the steps: [rollback and teardown notes](../teardown.md#10-rollback-and-teardown-notes) and
[troubleshooting](../troubleshooting.md#11-troubleshooting).

Marks, as in [the operations runbook](../README.md#legend): 🔍 read-only, ✏️ changes something,
🔐 handles a secret (read with `read -rs`, never echoed, never on a command line). Every command block is followed
by an `Expect` line. If the output differs, stop, and do what the "If it differs" line says; where there is none,
paste the output and do not go on.

- **Run from** the root of this repository, unless a step says "template root". Commands that start with
  `tofu -chdir=` or `make` always run here.
- **One terminal for production,** from step 1 on. Do not `source ~/gke-setup.env` in it: that file sets
  `PROJECT_ID`, `KUBECONFIG` and `GH_REPO` of `apps`, and a production command would then act on `apps`. The
  production variables are all named `PROD_*` for that reason. Every `gcloud` command here names the project.
- **zsh:** brace every variable (`${PROD_PROJECT_ID}`, never `$PROD_PROJECT_ID:...`: zsh reads `$VAR:e` and
  similar as a modifier), use `printf`, not `echo`, and paste only code blocks, never prose. The blocks contain
  no comments for that reason.
- **Saved plans** are applied by file and then deleted; a second apply of the same file fails, so plan again.
- **Never commit** `~/prod-setup.env`, anything in `~/platform-config`, `*.tfvars`, `override.tf` or `*.tfplan`.

## 0. Prerequisites

### 0.1 The `apps` bootstrap refactor is applied first

Why: the state bucket and key of `apps` moved into `modules/gcp-state-backend`, with `moved` blocks. The moves
reach the live state only after you apply them. Use the terminal and the variables of `apps` for this one stage
(`bootstrap/override.tf` from the import runbook must still be there; it is the only record of the backend).

🔍 ✏️ (the first command installs the module; the plan changes nothing)

```bash
export PATH="${PWD}/.tools/bin:${PATH}"
tofu -chdir=bootstrap init
tofu -chdir=bootstrap plan
```

Expect: exactly 3 moves (the key ring, the key and the bucket, each `has moved to module.state...`) and
`Plan: 0 to add, 0 to change, 0 to destroy.` If it differs (an add, a change or a destroy): stop and paste the
plan. Do not apply.

✏️ (state only; nothing changes in Google Cloud)

```bash
tofu -chdir=bootstrap apply
tofu -chdir=bootstrap plan
```

Expect: the apply records the 3 moves (`Apply complete! Resources: 0 added, 0 changed, 0 destroyed.`), then
`No changes. Your infrastructure matches the configuration.` The same steps are in
[`bootstrap/README.md`](../../../bootstrap/README.md#after-the-module-refactor).

### 0.2 Tools and logins (the production terminal)

Open a new terminal. It never sources `~/gke-setup.env`.

🔍

```bash
export PATH="${PWD}/.tools/bin:${PATH}"
export LODESTAR_ROOT="${PWD}"
unset GH_REPO
tofu version
gcloud auth list --filter=status:ACTIVE --format='value(account)'
gh auth status
```

Expect: `OpenTofu v1.13.9` (`LODESTAR_ROOT` remembers this repository's root for the steps that run in the template; if the command is not found, run `make tools` from this root first), your Google
account, and a logged-in GitHub account. `unset GH_REPO` matters: `gh` honours that variable over the current
directory, and the one from the `apps` env file names the template repository.

✏️ (opens a browser; Application Default Credentials are a second, separate login)

```bash
gcloud auth application-default login
```

Expect: a browser login, then `Credentials saved to file`. The quota project is set in step 3, once the production
project exists.

### 0.3 The production env file

✏️ (writes a file with placeholders; then edit the two placeholders by hand)

```bash
cat > ~/prod-setup.env <<'EOF'
export PROD_PROJECT_ID="your-production-project-id"
export PROD_REGION="europe-west1"
export PROD_CLUSTER="prod"
export PROD_KUBECONFIG="${HOME}/.kube/gke-prod.yaml"
export LODESTAR_REPO="your-github-user/lodestar-infra"
EOF
chmod 600 ~/prod-setup.env
```

Expect: no output. Open `~/prod-setup.env` and replace `your-production-project-id` (a new, globally unique project
ID, 6 to 30 characters, lowercase letters, digits and hyphens) and `your-github-user`. Then load it:

🔍

```bash
source ~/prod-setup.env
printf 'project=%s region=%s cluster=%s repo=%s\n' "${PROD_PROJECT_ID}" "${PROD_REGION}" "${PROD_CLUSTER}" "${LODESTAR_REPO}"
```

Expect: your values. An empty one means the file was not sourced or has a typo. Use `export` for every line you
add later, or scripts and child processes do not see the variable.

### 0.4 The private tfvars files and the private folder

The two tfvars files are git-ignored. `envs/prod/terraform.tfvars` is copied once here and filled in by hand in
step 3. `bootstrap/prod/terraform.tfvars` is written at the end of step 1, once the project ID is known to be free
(always with `cat >`, never `>>`: appending twice gives `Attribute redefined`).

✏️

```bash
mkdir -p ~/platform-config
chmod 700 ~/platform-config
[ -e envs/prod/terraform.tfvars ] || cp envs/prod/terraform.tfvars.example envs/prod/terraform.tfvars
git status --porcelain bootstrap/prod envs/prod
```

Expect: no output from `git status` (the file is ignored). The state bucket name must be globally unique;
a clash shows up as an error in step 2, and you then edit the name in the file. If `git status` lists a tfvars
file: stop, it is not ignored.

## 1. Create the project and link billing

Why: the project is the only hand-made resource; everything inside it is OpenTofu. Billing is linked by hand so
that billing-account administration stays out of the code. Use the same billing account as `apps` (EUR).

🔍 Read the billing account of `apps`. The subshell loads the `apps` env file without touching this terminal.

```bash
BILLING_ACCOUNT="$(source ~/gke-setup.env && gcloud billing projects describe "${PROJECT_ID}" --format='value(billingAccountName)' | cut -d/ -f2)"
printf '%s\n' "${BILLING_ACCOUNT}"
```

Expect: one account ID of the form `XXXXXX-XXXXXX-XXXXXX`. If it prints nothing, list the accounts with
`gcloud billing accounts list` and set `BILLING_ACCOUNT` to the right one by hand.

✏️

```bash
printf 'export BILLING_ACCOUNT="%s"\n' "${BILLING_ACCOUNT}" >> ~/prod-setup.env
gcloud projects create "${PROD_PROJECT_ID}"
gcloud billing projects link "${PROD_PROJECT_ID}" --billing-account="${BILLING_ACCOUNT}"
```

Expect: `Create in progress for [https://cloudresourcemanager.googleapis.com/v1/projects/<project>]` and the operation
finishing, then the link's output with `billingEnabled: true` and your project. If the create says the ID
is taken, choose another in `~/prod-setup.env`, source it again and repeat. If your account belongs to an organisation
that requires a parent, add `--organization=<organization-id>` or `--folder=<folder-id>` to the create command.

🔍 Verify, and keep the project number (the tfvars and the IAM names use the number, not the ID).

```bash
gcloud billing projects describe "${PROD_PROJECT_ID}" --format='value(billingEnabled)'
PROD_PROJECT_NUMBER="$(gcloud projects describe "${PROD_PROJECT_ID}" --format='value(projectNumber)')"
printf 'export PROD_PROJECT_NUMBER="%s"\n' "${PROD_PROJECT_NUMBER}" >> ~/prod-setup.env
printf '%s\n' "${PROD_PROJECT_NUMBER}"
```

Expect: `True`, then a 10 to 12 digit number. Nothing that costs money works before billing is on.

🔍 `bootstrap/prod` also holds production's CI identities (the read-only planner, the applier and the custom role the
deployers hold), and they are limited to this repository. Read its numeric IDs:

```bash
LODESTAR_OWNER_ID="$(gh api "users/${LODESTAR_REPO%%/*}" --jq .id)"
LODESTAR_REPO_ID="$(gh api "repos/${LODESTAR_REPO}" --jq .id)"
printf 'owner_id=%s repo_id=%s\n' "${LODESTAR_OWNER_ID}" "${LODESTAR_REPO_ID}"
```

Expect: two numbers, as in [CI identity runbook section 1](ci-identity.md#1-this-repositorys-ids).

✏️ Now that the ID is yours, write the bootstrap's tfvars (whole file, safe to repeat). Both flags are on from the
start, because production is new: the planner admits `apply.yml` and the applier exists
([CI applies, rollout step 5](../deploy/ci-apply-rollout.md#step-5-production)).

```bash
cat > bootstrap/prod/terraform.tfvars <<EOF
project_id           = "${PROD_PROJECT_ID}"
project_number       = "${PROD_PROJECT_NUMBER}"
state_bucket_name    = "${PROD_PROJECT_ID}-tofu-state"
billing_account      = "${BILLING_ACCOUNT}"
github_owner_id      = "${LODESTAR_OWNER_ID}"
ci_github_repo_id    = "${LODESTAR_REPO_ID}"
applier_enabled      = true
planner_admits_apply = true
EOF
grep -c '= ""' bootstrap/prod/terraform.tfvars
git status --porcelain bootstrap/prod
```

Expect: `0` (no empty value), and nothing from `git status` (the file is git-ignored). If you later change the
project ID, run both blocks again.

## 2. The production bootstrap: state bucket and key

Why: production state lives in its own bucket, encrypted with its own key, in the production project, so it never
depends on `apps`. The full procedure, with the exact `override.tf` files, is in
[`bootstrap/prod/README.md`](../../../bootstrap/prod/README.md); this step is its summary with the checks. Order:
(1) apply with a local state, (2) migrate the state into the bucket in a form that still reads plain state,
(3) prove the object is encrypted, (4) switch to the enforced form and plan, (5) only then delete the local state.

### 2.1 The first apply (local state)

✏️ Enables 7 APIs, creates the key ring, the key and the bucket, and every CI identity of production.

```bash
tofu -chdir=bootstrap/prod init
tofu -chdir=bootstrap/prod plan -out=bootstrap-prod.tfplan
```

Expect: `Plan: 38 to add, 0 to change, 0 to destroy.` The 38, all creates, are computed from the config, not yet observed in a real plan; if your plan differs, stop and compare the resource list with `tofu state list`/the plan's resource addresses:

| Address | Resources |
| --- | --- |
| `google_project_service.this` | 7: Cloud KMS, Cloud Storage, Service Usage, Cloud Resource Manager, IAM, IAM Credentials, STS |
| `module.state` | 3: the key ring, the key and the bucket |
| `module.ci_planner` | 11: the pool `github-infra`, its provider, `tofu-planner`, 1 Workload Identity binding by repository ID, 3 project roles, the bucket and key grants, the Cloud Billing API and the billing viewer grant |
| `module.connect_role` | 1: the custom role every deployer holds (defined here, so CI can grant it but never edit it) |
| `module.applier[0]` | 16: the pool `github-infra-apply`, its provider, `tofu-applier`, 1 Workload Identity binding (by repository ID), 3 project roles, 6 conditioned IAM-admin roles, the bucket and key grants and 1 billing role |

A different number: stop and paste the plan. A count per address:
`tofu -chdir=bootstrap/prod show -no-color bootstrap-prod.tfplan | awk '/ will be created$/ {split($2, a, "."); print a[1] "." a[2]}' | sort | uniq -c`.

✏️

```bash
tofu -chdir=bootstrap/prod apply bootstrap-prod.tfplan
rm -f bootstrap/prod/bootstrap-prod.tfplan
```

Expect: `Apply complete! Resources: 38 added, 0 changed, 0 destroyed.` If it fails with `SERVICE_DISABLED` right after an
API was enabled (often `cloudbilling.googleapis.com` on a billing grant): wait 2 to 3 minutes, then plan again into a
new file (the old file is stale: delete it) and apply that. The state is a plain local `terraform.tfstate` until step 2.2.

### 2.2 Migrate the state into the bucket, encrypted

🔍 The two values the `override.tf` files need. Keep this terminal: the variables are used below.

```bash
BUCKET="$(tofu -chdir=bootstrap/prod output -raw state_bucket)"
KEY="$(tofu -chdir=bootstrap/prod output -raw kms_key_id)"
printf 'bucket=%s\nkey=%s\n' "${BUCKET}" "${KEY}"
```

Expect: both lines carry a value (the key is `projects/<project>/locations/europe-west1/keyRings/tofu-state/cryptoKeys/tofu-state`).

✏️ Now run the first `cat > bootstrap/prod/override.tf` block (the one with the fallback) and its `init -migrate-state` of
[`bootstrap/prod/README.md`, section 3](../../../bootstrap/prod/README.md#3-migrate-the-state-into-the-bucket-encrypted),
in this terminal (they read `${BUCKET}` and `${KEY}`). The first `override.tf` has the fallback to plain state; answer
`yes` to copying the state. Then the proof, before anything is deleted:

🔍

```bash
gcloud storage cat "gs://${BUCKET}/bootstrap-prod/default.tfstate" --project "${PROD_PROJECT_ID}" | grep -c encrypted_data
gcloud storage cat "gs://${BUCKET}/bootstrap-prod/default.tfstate" --project "${PROD_PROJECT_ID}" | grep -c '"resources"'
```

Expect: `1` or more, then `0`. If the second is not `0` the object is plain JSON: keep the fallback, run
`tofu -chdir=bootstrap/prod apply` (it must say `No changes` and saves the state again with the new method), and check
again.

✏️ Then the second `override.tf` of the README (no fallback, encryption enforced) and the plan:

```bash
tofu -chdir=bootstrap/prod plan
```

Expect: `No changes. Your infrastructure matches the configuration.` Without the fallback OpenTofu refuses plain state,
so this is a second proof. If it differs: do not delete anything; put the first `override.tf` back and paste the output.

✏️ Only now delete the local copies, and back up the only record of the backend.

```bash
rm -f bootstrap/prod/terraform.tfstate bootstrap/prod/terraform.tfstate.backup
cp bootstrap/prod/override.tf ~/platform-config/bootstrap-prod-override.tf
chmod 600 ~/platform-config/bootstrap-prod-override.tf
```

Expect: no output. `bootstrap/prod/override.tf` is git-ignored: it, or its backup, is the only record of the backend.

🔍 Verify the bucket.

```bash
gcloud storage buckets describe "gs://${BUCKET}" --project "${PROD_PROJECT_ID}" \
  --format='yaml(versioning,uniform_bucket_level_access,public_access_prevention,retention_policy)'
```

Expect: `versioning.enabled: true`, uniform access enabled, `public_access_prevention: enforced`, and no
`retention_policy`.
