# GKE hardening

- **When:** once, after the import; a later run repeats the same steps for a change by hand.
- **Before you start:** [the import](state-import-apply.md) with `No changes.`
- **How long:** not measured.
- **Who:** the owner.

## 12. OpenTofu: GKE hardening

Run from: this repository's root, in the terminal of section 11 (or re-source the env file and set the `PATH`).
Goal: the first change to live resources after the import, all in place: Secrets encrypted with a Cloud KMS
key, new RBAC bindings to the all-users groups (`system:authenticated`, `system:unauthenticated`) refused, VPC flow logs, and Data Access audit logs for the container
API. The detail and the acceptance rules are in [the security baseline below](#hardening-runbook-the-gke-security-baseline-task-l14); this is the
command sequence as it was run.

### 12.1 Plan, and the two checks

✏️ (writes a saved plan; changes nothing in the cloud)

```bash
export PATH="${PWD}/.tools/bin:${PATH}"
source ~/gke-setup.env
tofu -chdir=envs/apps init
tofu -chdir=envs/apps plan -out=hardening.tfplan
```

🔍

```bash
tofu -chdir=envs/apps show -no-color hardening.tfplan | grep -nE 'must be replaced|-/\+|will be destroyed|to destroy'
tofu -chdir=envs/apps show -no-color hardening.tfplan | grep -nE '^ *[-~] |will be |^ *\+ (log_config|key_name)'
```

Expect: `Plan: 4 to add, 2 to change, 0 to destroy.` The 4 additions are the KMS key ring, the key, the
key's grant to GKE's service agent, and the project's container audit config. The 2 in-place changes are the
cluster (`database_encryption` `DECRYPTED` to `ENCRYPTED` with a known key name, and the two
`rbac_binding_config` switches `true` to `false`) and the subnet (a `log_config` block added). The first check
may match only the summary; anything else is a hard stop. No line may start with `-`.

### 12.2 Apply, then plan again

Once CI applies are live ([CI applies, rollout step 4](ci-apply-rollout.md#step-4-the-first-real-run)), a change like this
one is a merge, then your approval of the run; until then the by-hand commands below stay valid.

Before applying: enabling Secrets encryption **restarts the cluster control plane**. On a zonal cluster the
control plane is unavailable meanwhile: running Pods keep serving, but `kubectl`, CI deploys, External Secrets
syncs and the autoscaler pause until it is back (an estimate: 10 to 30 minutes, not a promise). Pick a quiet
window and start no deploys.

✏️ Changes the live cluster, subnet and project IAM.

```bash
tofu -chdir=envs/apps apply hardening.tfplan
tofu -chdir=envs/apps plan
```

Expect: `Apply complete! Resources: 4 added, 2 changed, 0 destroyed.` then `No changes.`

If the apply fails after the four creations (for example while the new KMS grant propagates), the saved plan
is stale. Delete it, wait, and plan into a new file. Review with 12.1 (now `0 to add, 2 to change, 0 to
destroy` with the same two changes) and apply that file:

✏️

```bash
rm -f envs/apps/hardening.tfplan
sleep 180
tofu -chdir=envs/apps plan -out=hardening.tfplan
```

### 12.3 Verify against the live setup

🔍

```bash
gcloud container clusters describe "${CLUSTER}" --zone "${ZONE}" --project "${PROJECT_ID}" \
  --format='yaml(databaseEncryption,rbacBindingConfig,securityPostureConfig)'
gcloud compute networks subnets describe apps-subnet --region "${REGION}" --project "${PROJECT_ID}" --format='yaml(logConfig)'
gcloud projects get-iam-policy "${PROJECT_ID}" --format=json \
  | python3 -c 'import json,sys; [print(c["service"], sorted(l["logType"] for l in c["auditLogConfigs"])) for c in json.load(sys.stdin).get("auditConfigs", []) if c["service"] == "container.googleapis.com"]'
{ kubectl get clusterrolebindings -o json; kubectl get rolebindings -A -o json; } \
  | jq -r '.items[] | select(any(.subjects[]?; .name == "system:authenticated" or .name == "system:unauthenticated" or .name == "system:anonymous")) | "\(.kind) \(.metadata.namespace // "-") \(.metadata.name)"'
```

Expect: `databaseEncryption.state: ENCRYPTED`, both RBAC switches `false`, posture `BASIC`; flow logs enabled
(10-minute interval, sampling 0.1); `container.googleapis.com ['ADMIN_READ', 'DATA_WRITE']`; and only the
three built-in bindings `system:basic-user`, `system:discovery`, `system:public-info-viewer`. The RBAC switches
block only *new* bindings; they do not remove existing ones, which is why the last command lists them.

✏️ Clean up.

```bash
rm -f envs/apps/hardening.tfplan
```

Rollback and the one allowed destroy (the audit config) are in the hardening runbook. Never destroy the KMS
key or ring (`prevent_destroy`).

### 12.4 The CI identity (L1.7), as run on 2026-11-27

History: since task L5.3 the planner lives in `bootstrap/`, not in `envs/apps`, so this section is the record of the
2026-11-27 run and no longer matches the code (`envs/apps` has no `ci_*` variables and no `CI_*` outputs). The live
planner moves by [CI applies, rollout step 2](ci-apply-rollout.md#step-2-the-apps-project-by-hand); a new setup follows
[`ci-identity.md`](../setup/ci-identity.md).

Run from: this repository's root, in the terminal of section 11. Goal: a read-only, keyless identity so that pull
requests show a plan summary and a weekly run plans `main` against the live project. The reasons, the limits of
the identity and the rollback are in [`ci-identity.md`](../setup/ci-identity.md); this is the command
sequence as it was run.

**Cloud Billing pre-check.** The identity reads the billing account, and the provider bills such calls to the
project (`user_project_override`), so the Cloud Billing API must be on in the project. The `ci_planner` module
enables it (`google_project_service.this`); the first plan of the identity failed with `SERVICE_DISABLED`
before that resource existed. Enabling an enabled API succeeds, so the pre-check only tells you what to expect.

🔍

```bash
source ~/gke-setup.env
gcloud services list --enabled --project "${PROJECT_ID}" --filter='config.name=cloudbilling.googleapis.com' --format='value(config.name)'
```

Expect: empty output (the plan enables it), or the name when it is already on. Both are fine.

**The repository ID.**

🔍

```bash
unset GH_REPO
export LODESTAR_REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
export LODESTAR_REPO_ID="$(gh api "repos/${LODESTAR_REPO}" --jq .id)"
printf '%s\n' "${LODESTAR_REPO_ID}"
```

Expect: a number.

**The tfvars lines, appended once.**

✏️ Local files only.

```bash
grep -q '^ci_github_repo_id ' envs/apps/terraform.tfvars || printf 'ci_github_repo_id    = "%s"\n' "${LODESTAR_REPO_ID}" >> envs/apps/terraform.tfvars
tofu fmt envs/apps/terraform.tfvars
```

Expect: `tofu fmt` prints the file name only when it changed it. A block run twice without the `grep -q` guards
appends every key twice, and the next plan stops with `Attribute redefined`. To repair such a file, keep the
first occurrence of each key:

✏️ Local files only.

```bash
awk -F' *= *' 'NF < 2 || !seen[$1]++' envs/apps/terraform.tfvars > envs/apps/terraform.tfvars.new
mv envs/apps/terraform.tfvars.new envs/apps/terraform.tfvars
tofu fmt envs/apps/terraform.tfvars
```

Expect: no output from the `awk` and `mv` lines; each key once (`grep -c '^ci_' envs/apps/terraform.tfvars` prints 1).

**Plan, apply, "No changes".**

✏️ (writes a saved plan; changes nothing in the cloud)

```bash
tofu -chdir=envs/apps init
tofu -chdir=envs/apps plan -out=ci-identity.tfplan
```

Expect: `Plan: 12 to add, 0 to change, 0 to destroy.` The 12 adds are listed, with the two mechanical checks, in the CI
identity runbook (step 4). Anything else is a hard stop.

✏️ Changes the live project, its IAM and the billing account's IAM.

```bash
tofu -chdir=envs/apps apply ci-identity.tfplan
rm -f envs/apps/ci-identity.tfplan
tofu -chdir=envs/apps plan
```

Expect: `Apply complete! Resources: 12 added, 0 changed, 0 destroyed.` then `No changes.`

**The 12 secrets and the 2 variables.**

As run, the first two lines read the `envs/apps` outputs `CI_WIF_PROVIDER` and `CI_SERVICE_ACCOUNT`. Phase 5 moved the
planner to `bootstrap/` and removed those outputs, so the lines now read `bootstrap`'s `ci_workload_identity_provider`
and `ci_service_account` ([ci-identity.md](../setup/ci-identity.md)).

🔐 Each value goes from OpenTofu's output or `terraform.tfvars` straight into `gh`; nothing is printed.

```bash
printf '%s' "$(tofu -chdir=bootstrap output -raw ci_workload_identity_provider)" | gh secret set GCP_APPS_PLANNER_WIF_PROVIDER --repo "${LODESTAR_REPO}"
printf '%s' "$(tofu -chdir=bootstrap output -raw ci_service_account)" | gh secret set GCP_APPS_PLANNER_SA --repo "${LODESTAR_REPO}"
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
gh variable set GCP_APPS_REGION --body "${REGION}" --repo "${LODESTAR_REPO}"
gh variable set GCP_APPS_ZONE --body "${ZONE}" --repo "${LODESTAR_REPO}"
```

🔍

```bash
gh secret list --repo "${LODESTAR_REPO}" | cut -f1 | sort | wc -l
gh variable list --repo "${LODESTAR_REPO}" | cut -f1 | sort
```

Expect: `12`, then `GCP_APPS_REGION` and `GCP_APPS_ZONE`.

**The first drift run, and the scan of its public log.** The repository is public, so its Actions log is public.
Before trusting the setup, count the occurrences of each identifying value in the log. The values are read from
`terraform.tfvars` and never printed; only the count per key name is.

✏️ Starts a workflow run (read-only against the project).

```bash
gh workflow run drift.yml --repo "${LODESTAR_REPO}"
sleep 10
gh run watch "$(gh run list --workflow drift.yml --limit 1 --json databaseId --jq '.[0].databaseId' --repo "${LODESTAR_REPO}")" --repo "${LODESTAR_REPO}"
```

Expect: the run succeeds with `Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.` and `No changes.` in its job
summary, and no drift issue is opened.

🔍

```bash
LOG="$(mktemp)"
gh run view "$(gh run list --workflow drift.yml --limit 1 --json databaseId --jq '.[0].databaseId' --repo "${LODESTAR_REPO}")" --log --repo "${LODESTAR_REPO}" > "${LOG}"
for key in project_id project_number billing_account budget_id state_bucket state_kms_key_id github_owner_id github_repo_id ci_github_repo_id; do
  value="$(sed -n "s/^${key} *= *\"\(.*\)\"\$/\1/p" envs/apps/terraform.tfvars | head -n 1)"
  printf '%s: %s\n' "${key}" "$(grep -cF -- "${value}" "${LOG}")"
done
rm -f "${LOG}"
```

Expect: `0` for every key (GitHub shows each secret as `***`). Any other number is a leak: delete the run
(`gh run delete`), then find the step that printed it before running again.

## Hardening runbook: the GKE security baseline (task L1.4)

You run every command here yourself. Nothing in this repository applies anything on its own.
Commands work in bash and zsh. Run them from the repository root, in the same terminal, in order.

What this does: the first change to live resources after the import. Everything is in place: nothing is
replaced or destroyed. But enabling Secrets encryption restarts the cluster control plane, and on a zonal
cluster the control plane is unavailable meanwhile (see step 3). Pick a quiet window.

- RBAC bindings to `system:anonymous`, `system:unauthenticated` and `system:authenticated` are refused.
- Secrets are encrypted at the application layer with a new Cloud KMS key (rotated every 90 days).
- VPC flow logs on the node subnet (10-minute aggregation, 10 percent sampling).
- Data Access audit logs for the container API: `ADMIN_READ` and `DATA_WRITE` only (no reads, which would
  log every get, list and watch). Writes to Kubernetes objects are already in the always-on, free Admin
  Activity logs. The audit config is authoritative for `container.googleapis.com` only.
- Security posture stays `BASIC` (free). Not in this task: node OAuth scopes and spot to on-demand (they
  need a new node pool, planned before go-live).

### 0. Prerequisites

```bash
export PATH="${PWD}/.tools/bin:${PATH}"
source ~/gke-setup.env
gcloud auth application-default login
gcloud auth application-default set-quota-project "${PROJECT_ID}"
printf 'project=%s region=%s zone=%s\n' "${PROJECT_ID}" "${REGION}" "${ZONE}"
```

The env file defines `PROJECT_ID`, `PROJECT_NUMBER`, `REGION`, `ZONE` and `CLUSTER`.

`envs/apps/terraform.tfvars` from the import runbook must still be there. Then `tofu -chdir=envs/apps init`.

### 1. Plan

```bash
tofu -chdir=envs/apps plan -out=hardening.tfplan
```

### 2. Acceptance

The last line must read:

```text
Plan: 4 to add, 2 to change, 0 to destroy.
```

- 4 to add: `module.gke_secrets_key.google_kms_key_ring.this`, `...google_kms_crypto_key.this`,
  `...google_kms_crypto_key_iam_member.this`, and `module.project.google_project_iam_audit_config.this[0]`.
- 2 to change in place:
  - `module.gke.google_container_cluster.this`: `rbac_binding_config` both `true` to `false`, and
    `database_encryption` `DECRYPTED` to `ENCRYPTED` with the key (`key_name` is a known value, not `(known after apply)`);
  - `module.network.google_compute_subnetwork.this`: a `log_config` block added.
- 0 to destroy, nothing replaced.

#### HARD STOP

> If any line says `must be replaced`, `-/+`, `will be destroyed`, or the summary says anything but
> `0 to destroy`: DO NOT APPLY. Delete the plan file (`rm -f envs/apps/hardening.tfplan`), stop and
> paste the plan.

```bash
tofu -chdir=envs/apps show -no-color hardening.tfplan | grep -nE 'must be replaced|-/\+|will be destroyed|to destroy'
```

Only the summary line (`... 0 to destroy.`) may match.

Then check every changed attribute of the saved plan:

```bash
tofu -chdir=envs/apps show -no-color hardening.tfplan | grep -nE '^ *[-~] |will be |^ *\+ (log_config|key_name)'
```

Expected, and nothing else:

- the legend line `~ update in-place`;
- 4 `will be created` lines, 2 `will be updated in-place` lines, and no other `will be` line;
- 2 `~ resource` headers: `google_container_cluster` and `google_compute_subnetwork`;
- under the cluster: `~ database_encryption {` with `~ state = "DECRYPTED" -> "ENCRYPTED"` (never `(known after apply)`) and a `key_name`
  line (`~` or `+`) with the value `"projects/<project>/locations/europe-west1/keyRings/gke/cryptoKeys/secrets"`, and `~ rbac_binding_config {` with
  `~ enable_insecure_binding_system_authenticated = true -> false` and
  `~ enable_insecure_binding_system_unauthenticated = true -> false`;
- under the subnet: one `+ log_config {` line;
- no line starting with `-`.

Any other line: stop, delete the plan file, and paste the plan:

```bash
rm -f envs/apps/hardening.tfplan
```

### 3. Apply the saved plan

Once CI applies are live ([CI applies, rollout step 4](ci-apply-rollout.md#step-4-the-first-real-run)), an
`envs/apps` change like this one is a merge, then your approval of the run; until then the by-hand commands below
stay valid.

Before you apply: enabling Secrets encryption restarts the cluster control plane, and for a zonal cluster
the control plane is unavailable during the restart. Running Pods keep serving, but `kubectl`, CI deploys,
External Secrets syncs and autoscaling stop until it is back. Choose a quiet window and run no deploys (no
GitHub deploy workflows) meanwhile. The update also re-encrypts every Secret; 10-30 minutes is an estimate,
not a promise.

```bash
tofu -chdir=envs/apps apply hardening.tfplan
```

If the apply fails after the four creations (for example while the new KMS grant propagates): delete the
old plan file, wait a few minutes, plan again into a new file and review it with step 2. Expect
`0 to add, 2 to change, 0 to destroy` with the same two in-place changes, then apply that file.

```bash
rm -f envs/apps/hardening.tfplan
sleep 180
tofu -chdir=envs/apps plan -out=hardening.tfplan
```

When the apply is done:

```bash
tofu -chdir=envs/apps plan
```

It must print `No changes. Your infrastructure matches the configuration.`

### 4. Verify against the live setup

```bash
gcloud container clusters describe "${CLUSTER}" --zone "${ZONE}" --project "${PROJECT_ID}" \
  --format='yaml(databaseEncryption,rbacBindingConfig,securityPostureConfig)'
```

Expect `databaseEncryption.state: ENCRYPTED` (with the `gke/cryptoKeys/secrets` key) and both
`rbacBindingConfig` switches `false`; the security posture mode stays `BASIC`.

```bash
gcloud compute networks subnets describe apps-subnet --region "${REGION}" --project "${PROJECT_ID}" \
  --format='yaml(logConfig)'
```

Expect `logConfig.enable: true`, `INTERVAL_10_MIN`, `flowSampling: 0.1`, `INCLUDE_ALL_METADATA`.

```bash
gcloud projects get-iam-policy "${PROJECT_ID}" --format=json \
  | python3 -c 'import json,sys; [print(c["service"], sorted(l["logType"] for l in c["auditLogConfigs"])) for c in json.load(sys.stdin).get("auditConfigs", []) if c["service"] == "container.googleapis.com"]'
```

Expect `container.googleapis.com ['ADMIN_READ', 'DATA_WRITE']`.

The RBAC switches only block NEW bindings; they do not remove existing ones. List every binding whose
subjects include the three groups:

```bash
{ kubectl get clusterrolebindings -o json; kubectl get rolebindings -A -o json; } \
  | jq -r '.items[] | select(any(.subjects[]?; .name == "system:authenticated" or .name == "system:unauthenticated" or .name == "system:anonymous")) | "\(.kind) \(.metadata.namespace // "-") \(.metadata.name)"'
```

Expected, and only these: `ClusterRoleBinding - system:basic-user`, `ClusterRoleBinding - system:discovery`
and `ClusterRoleBinding - system:public-info-viewer`. Anything else: stop and paste it; delete nothing.

### 5. Clean up

```bash
rm -f envs/apps/hardening.tfplan
```

### 6. Rollback

- RBAC and flow logs are reversible by variable: set `insecure_binding_system_*_enabled` to `true` in the
  `gke` module call, or `flow_logs_enabled = false` in the `network` call, then plan and apply as above.
- Decrypting Secrets is possible (`database_encryption_key = null` gives state `DECRYPTED`), but wait until
  the cluster has been stable for more than 4 hours first, and keep the key: never destroy the key or the
  ring. The ring and key have `prevent_destroy`, and Cloud KMS keeps the names anyway.
- The audit config is removed with `container_audit_logs_enabled = false` in the `project` call. That plan
  shows `1 to destroy` (the audit config only): the one exception to the hard stop. Any other destroy, and
  above all of the KMS key or ring, is still a stop.
