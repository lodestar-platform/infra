# OpenTofu: state, import and apply

- **When:** to build the state backend, to import, and to apply by hand when CI can't.
- **Before you start:** ADC and the quota project, the tools and the live export (sections 1, 2 and 10).
- **How long:** not measured.
- **Who:** the owner.

## 11. OpenTofu: state, import, apply

Run from: this repository's root. Needs: ADC and the quota project (2.5), the tools (1.2), and the live export
(section 10). Every command here is run by hand. Since Phase 5, CI applies `envs/apps` and `envs/prod` after the
owner's approval, as `tofu-applier` ([ci-apply-flow.md](ci-apply-flow.md)); `bootstrap/` and `bootstrap/prod/` are only
ever applied by hand, and the commands here stay valid for break-glass and for the bootstrap roots.

Concepts:

- **State** is OpenTofu's record of which real resource each block of code owns. It is a file; whoever
  holds it holds sensitive data.
- **Remote state** here is a versioned GCS bucket. **State encryption** (`gcp_kms` key provider plus the
  `aes_gcm` method) encrypts the state and the plan files with a Cloud KMS key *before* they are written, so
  even a reader of the bucket sees only `encrypted_data`.
- The **bootstrap root** creates that bucket and key. It starts with local state (nothing to store the state
  in yet), then migrates it into the bucket it created.
- The **fallback** (`unencrypted` method) lets the first migration read the old plain state. It is removed in
  the final form, which also sets `enforced = true`, so OpenTofu refuses to read or write plain state.
- **`import` blocks** (`envs/apps/imports.tf`) tell OpenTofu "this existing resource is that block". A plan
  with imports changes nothing in the cloud; applying the plan only writes state.
- **Saved plans** (`-out=file`) are reviewed, then applied by name, so what runs is exactly what you read.
- **Drift** is any difference between the code, the state and the real resource. `tofu plan` showing
  `No changes` after the import is the proof there is none.

### 11.1 Prepare the budget values and the bootstrap variables

🔍 ✏️ (writes the git-ignored `bootstrap/terraform.tfvars`)

```bash
make tools
export PATH="${PWD}/.tools/bin:${PATH}"
tofu version

source ~/gke-setup.env
printf 'project=%s region=%s zone=%s\n' "${PROJECT_ID}" "${REGION}" "${ZONE}"

grep -c '^name:' ~/platform-config/live/budget.yaml
BUDGET_NAME="$(sed -n 's/^name: //p' ~/platform-config/live/budget.yaml)"
BILLING_ACCOUNT="$(printf '%s' "${BUDGET_NAME}" | cut -d/ -f2)"
BUDGET_ID="$(printf '%s' "${BUDGET_NAME}" | cut -d/ -f4)"
BUDGET_DISPLAY_NAME="$(sed -n 's/^displayName: //p' ~/platform-config/live/budget.yaml | sed "s/^['\"]//; s/['\"]\$//")"
printf 'account=%s id=%s name=%s\n' "${BILLING_ACCOUNT}" "${BUDGET_ID}" "${BUDGET_DISPLAY_NAME}"

cat > bootstrap/terraform.tfvars <<EOF
project_id        = "${PROJECT_ID}"
state_bucket_name = "${PROJECT_ID}-tofu-state"
EOF
```

Expect: `1` from the `grep -c` (the parsing below assumes exactly one budget on the billing account; with
more, trim the export to the right one first), then all three budget values print non-empty (`name` has the form
`billingAccounts/<account>/budgets/<id>`). The bucket name must be globally unique; if the apply later says it
is taken, choose another in `bootstrap/terraform.tfvars`, plan again and apply the new plan. Never commit a `*.tfvars` file.

### 11.2 Plan and apply the bootstrap (local state)

✏️ `init` downloads providers; `plan -out` writes the saved plan (no change); `apply` creates the key ring,
key, bucket and three APIs.

```bash
tofu -chdir=bootstrap init
tofu -chdir=bootstrap plan -out=bootstrap.tfplan
```

Expect: `Plan: 6 to add, 0 to change, 0 to destroy.` (the APIs `cloudkms`, `storage`, `serviceusage`; key ring,
key, bucket). Read it, then apply exactly that plan:

✏️

```bash
tofu -chdir=bootstrap apply bootstrap.tfplan
rm -f bootstrap/bootstrap.tfplan
```

Pitfall: the plan file is in `bootstrap/`. `tofu apply "bootstrap.tfplan"` from the repository root, without
`-chdir=bootstrap`, fails to find it. A second apply of a deleted plan file also fails; plan again. If the
apply reports `SERVICE_DISABLED` for Cloud KMS right after the API was enabled, wait a minute, plan
again into a new file and apply that file: the saved plan was deleted, and is stale after a partial apply. The key ring, key and bucket have `prevent_destroy`: key rings can never be deleted in Cloud KMS.

### 11.3 Migrate the bootstrap's own state into the bucket, encrypted

✏️ Read the bucket and key, write the migration form of `bootstrap/override.tf` (git-ignored), and migrate.
`override.tf` has the backend and the encryption block, with the plain fallback.

```bash
BUCKET="$(tofu -chdir=bootstrap output -raw state_bucket)"
KEY="$(tofu -chdir=bootstrap output -raw kms_key_id)"
printf 'bucket=%s\nkey=%s\n' "${BUCKET}" "${KEY}"

cat > bootstrap/override.tf <<EOF
terraform {
  backend "gcs" {
    bucket = "${BUCKET}"
    prefix = "bootstrap"
  }

  encryption {
    key_provider "gcp_kms" "state" {
      kms_encryption_key = "${KEY}"
      key_length         = 32
    }

    method "aes_gcm" "state" {
      keys = key_provider.gcp_kms.state
    }

    method "unencrypted" "migrate" {}

    state {
      method = method.aes_gcm.state
      fallback {
        method = method.unencrypted.migrate
      }
    }

    plan {
      method = method.aes_gcm.state
      fallback {
        method = method.unencrypted.migrate
      }
    }
  }
}
EOF
tofu -chdir=bootstrap init -migrate-state
```

Answer `yes` to copying the state to the new backend.

🔍 Proof 1: the object in the bucket is encrypted.

```bash
gcloud storage cat "gs://${BUCKET}/bootstrap/default.tfstate" --project "${PROJECT_ID}" | grep -c encrypted_data
gcloud storage cat "gs://${BUCKET}/bootstrap/default.tfstate" --project "${PROJECT_ID}" | grep -c '"resources"'
```

Expect: a count of `1` or more for `encrypted_data`, and `0` for `"resources"`. If it is plain JSON, keep the
fallback, run `tofu -chdir=bootstrap apply` (expect `No changes`; it saves the state again with the new
method) and check again.

✏️ Write the final form: no fallback, no `unencrypted` method, encryption enforced.

```bash
cat > bootstrap/override.tf <<EOF
terraform {
  backend "gcs" {
    bucket = "${BUCKET}"
    prefix = "bootstrap"
  }

  encryption {
    key_provider "gcp_kms" "state" {
      kms_encryption_key = "${KEY}"
      key_length         = 32
    }

    method "aes_gcm" "state" {
      keys = key_provider.gcp_kms.state
    }

    state {
      method   = method.aes_gcm.state
      enforced = true
    }

    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }
}
EOF
tofu -chdir=bootstrap plan
```

🔍 Proof 2: expect `No changes`. Without the fallback OpenTofu refuses plain state, so this also proves the
state is encrypted. Only then delete the old local copies, and back up the only record of the backend:

✏️

```bash
rm -f bootstrap/terraform.tfstate bootstrap/terraform.tfstate.backup
cp bootstrap/override.tf ~/platform-config/bootstrap-override.tf
chmod 600 ~/platform-config/bootstrap-override.tf
ls -la bootstrap/ | grep -E 'tfstate|override'
```

Expect: only `override.tf` is listed (no `tfstate`). Why the backup: `override.tf` is git-ignored and holds the bucket
name; if it is lost, the state in the bucket cannot be found again by the code.

### 11.4 The import plan

✏️ Writes the git-ignored `envs/apps/terraform.tfvars`, initialises, and writes the saved import plan (no
change in the cloud).

```bash
tofu -chdir=bootstrap plan

STATE_BUCKET="${BUCKET}"
STATE_KMS_KEY_ID="${KEY}"

cat > envs/apps/terraform.tfvars <<EOF
project_id          = "${PROJECT_ID}"
project_number      = "${PROJECT_NUMBER}"
region              = "${REGION}"
zone                = "${ZONE}"
github_owner_id     = "${GH_OWNER_ID}"
github_repo_id      = "${GH_REPO_ID}"
billing_account     = "${BILLING_ACCOUNT}"
budget_display_name = "${BUDGET_DISPLAY_NAME}"
budget_id           = "${BUDGET_ID}"
state_bucket        = "${STATE_BUCKET}"
state_kms_key_id    = "${STATE_KMS_KEY_ID}"
EOF
grep -c '""' envs/apps/terraform.tfvars
git status --porcelain envs/apps

tofu -chdir=envs/apps init
tofu -chdir=envs/apps plan -out=import.tfplan
```

Expect: `No changes` for the bootstrap plan; `0` from the `grep` (no empty value); nothing from `git status`
(the tfvars file is ignored); then a plan ending in
`Plan: 38 to import, 3 to add, N to change, 0 to destroy.` with at most 10 in-place updates. The 3 adds are the
deployers' impersonation members, keyed on the repository ID. The owner's earlier run, before the members were keyed
on the repository ID, said `41 to import, 0 to add, 1 to change, 0 to destroy`: only the cluster's state-only labels
changed, and the APIs showed no change.

**Pitfall: Service Usage 403.** If the plan ends in errors with
`403 ... serviceusage.googleapis.com ... SERVICE_DISABLED`, the Service Usage API is not enabled in the
project (or has not propagated yet). The root bills its requests to the project (`user_project_override`),
so the nine `google_project_service` reads fail without it. The current bootstrap already enables it (it is
among the 6 additions of 11.2), so today this means the bootstrap apply was skipped or has not propagated: wait
2 to 3 minutes. The owner's first plan failed this way because his bootstrap had been applied *before* that API
was added to it. A plan that ends in errors must never be applied: delete it. Only for a bootstrap applied
before the fix, add the API through the bootstrap root and plan again:

✏️

```bash
rm -f envs/apps/import.tfplan
tofu -chdir=bootstrap plan -out=bootstrap.tfplan
tofu -chdir=bootstrap show -no-color bootstrap.tfplan | grep -E '# .* will be|^Plan:'
```

Expect (for that older bootstrap only): exactly one addition,
`google_project_service.this["serviceusage.googleapis.com"]`, `Plan: 1 to add`.
Apply that saved plan, delete it, and wait for the API to propagate before planning `envs/apps` again:

✏️

```bash
tofu -chdir=bootstrap apply bootstrap.tfplan
rm -f bootstrap/bootstrap.tfplan

sleep 180
gcloud services list --enabled --project "${PROJECT_ID}" --filter='config.name=serviceusage.googleapis.com' --format='value(config.name)'
```

Expect: `serviceusage.googleapis.com`. If the apply of a saved plan finds no file (it was deleted after an earlier apply), or the API is not yet
visible, plan again into a new file.

### 11.5 Two mechanical checks on the saved plan

✏️ (writes a saved plan file locally; nothing in the cloud) 🔍 Both checks must pass before any apply. The
first must match only the summary line.

```bash
tofu -chdir=envs/apps plan -out=import.tfplan
tofu -chdir=envs/apps show -no-color import.tfplan | grep -nE 'must be replaced|-/\+|will be destroyed|to destroy'
tofu -chdir=envs/apps show -no-color import.tfplan | grep -nE '^ *[-+~] |will be updated in-place'
```

Expect, check 1: one line only, the summary `... 0 to destroy.` A line saying `must be replaced`, `-/+`
or `will be destroyed` is a **hard stop**: do not apply; paste the plan to someone who can read it.

Expect, check 2, and nothing else: the legend line `~ update in-place`; at most 10 `will be updated in-place`
headers (9 `google_project_service` and 1 `google_container_cluster`); under each API that appears a
`~ disable_dependent_services` and a `~ disable_on_destroy` line; under the cluster a
`~ resource_labels = {` and a `~ terraform_labels = {` line, each followed by `+ "cluster" = "apps"`. These
are provider-side or state-only fields; applying them does not change Google Cloud. In the owner's run only the
cluster line appeared (`1 to change`) and the APIs showed no change.

The summary also lists what is imported: 9 APIs, 4 network, 2 node service account, 8 Workload Identity, 5
conditional secret accessors, 7 secrets, 1 budget, 2 cluster and pool: 38 in all. Any other changed
attribute (for example a node pool `kubelet_config`) is a stop.

### 11.6 Apply the import, then prove "No changes"

✏️ Writes state and creates the 3 impersonation members. Nothing else is created or deleted in Google Cloud.

```bash
tofu -chdir=envs/apps apply import.tfplan
tofu -chdir=envs/apps plan
```

Expect: `Apply complete! Resources: 38 imported, 3 added, N changed, 0 destroyed.` (N was 1 in the owner's run) and then
`No changes. Your infrastructure matches the configuration.` Anything else: stop.

✏️ Delete the plan file.

```bash
rm -f envs/apps/import.tfplan
```

### 11.7 Three live checks

🔍 The cluster is still healthy.

```bash
gcloud container clusters describe "${CLUSTER}" --zone "${ZONE}" --project "${PROJECT_ID}" \
  --format='yaml(status,releaseChannel.channel,controlPlaneEndpointsConfig.dnsEndpointConfig.allowExternalTraffic,privateClusterConfig.enablePrivateNodes)'
```

Expect: `status: RUNNING`, channel `STABLE`, external traffic allowed on the DNS endpoint, private nodes on.

🔍 The provider's condition still pins your IDs and the workflow file.

```bash
actual="$(gcloud iam workload-identity-pools providers describe github-oidc \
  --project "${PROJECT_ID}" --location=global --workload-identity-pool=github --format='value(attributeCondition)')"
[[ "${actual}" == *"repository_owner_id=='${GH_OWNER_ID}'"* && "${actual}" == *"repository_id=='${GH_REPO_ID}'"* && "${actual}" == *"deploy-ops"* ]] \
  && printf 'condition matches\n' || printf 'DIFFERENT: compare by eye\n'
```

🔍 Each deployer can be impersonated only by its own environment.

```bash
for env in dev qa production; do
  printf '%s: ' "${env}"
  gcloud iam service-accounts get-iam-policy "gh-deployer-${env}@${PROJECT_ID}.iam.gserviceaccount.com" \
    --project "${PROJECT_ID}" --format='value(bindings.members)'
done
```

Expect: each line ends with `/attribute.repo_env/<GH_REPO_ID>/<env>` for its own environment. A member made by hand
(a `/subject/...` one) is not managed: remove it with `gcloud iam service-accounts remove-iam-policy-binding`.

### 11.8 Rollback of the import

Nothing in Google Cloud changed, so to undo, remove the resources from state (`state rm` never deletes
anything in the cloud) and start again at 11.4:

✏️ (state only)

```bash
tofu -chdir=envs/apps state list
for m in project network node_sa github_wif secrets budget gke; do
  tofu -chdir=envs/apps state rm "module.${m}"
done
```

The `github_variables` output (keys `GCP_PROJECT_ID`, `GKE_CLUSTER`, `GKE_LOCATION`, `GCP_WIF_PROVIDER`, `GCP_DEPLOYER_SA`,
and the rest; `dns_endpoint` stays its own output) holds the GitHub variables of 9.1; read them with `tofu -chdir=envs/apps output -json github_variables | jq .`.

**From here on, the resources of sections 2 to 6, 8.2 and the secret containers of 8.4 are managed by OpenTofu in `envs/apps`: change the
code and plan; do not change them by hand.** A manual change shows up as drift in the next `plan`.


### Recreate one resource

Use this when the resource exists but is broken or must be rebuilt (a node pool in a bad state, a service account
whose key must be reissued) and the code is right. OpenTofu destroys it and creates it again in one plan. Do **not**
use `state rm` for that: `state rm` only makes OpenTofu forget a resource, so the real one stays and the next plan
tries to create a second one (or fails because the name exists). `state rm` is for a resource that must stay in the
cloud but leave this root (the rollback in 11.8). A resource under `prevent_destroy`, or a cluster with deletion
protection, cannot be replaced until the protection is lifted ([teardown.md](../teardown.md#6-what-cannot-be-deleted-and-the-protections-you-lift)).

🔍 Find the address.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
tofu -chdir=envs/apps state list | grep '<part-of-the-name>'
```

Expected: one line, the address (quote it in the next step: addresses with `[` and `"` need single quotes in zsh).

✏️ (owner) Plan the replacement, read it, apply the saved plan.

```bash
tofu -chdir=envs/apps plan -replace='<address>' -out=replace.tfplan
tofu -chdir=envs/apps show replace.tfplan
tofu -chdir=envs/apps apply replace.tfplan
rm -f envs/apps/replace.tfplan
tofu -chdir=envs/apps plan
```

Expected: the plan says `Plan: 1 to add, 0 to change, 1 to destroy.` for the address, plus whatever depends on it, and
nothing else. After the apply, the last plan says `No changes.` For `envs/apps` and `envs/prod` an apply from your
terminal is break-glass: CI is the normal route ([ci-apply-flow.md](ci-apply-flow.md)). Do not use `-replace` on the state
bucket, the KMS key or a cluster that holds data you cannot rebuild.

### Restore state from an earlier object version

Use this when the state object was overwritten or damaged. The bucket is versioned, so every earlier save is kept
until the lifecycle rule deletes it: only when at least `noncurrent_versions_kept` (default 20) newer versions exist
and it has been noncurrent for `noncurrent_days` (default 90 days).

How encryption matters. The state object is encrypted by OpenTofu itself (`aes_gcm` with a key from the
`gcp_kms` provider, `enforced = true`), before it reaches the bucket; the bucket may add its own default key on top
(`bucket_cmek_enabled`). Each version is a complete encrypted state. A version restores cleanly while the KMS key that
encrypted it still has an enabled version: key rotation adds a primary version and keeps the old ones, so the same
key decrypts older objects. If the state was encrypted under a different key (you replaced the key in the root's
`encryption` block since then), OpenTofu cannot read it with the new configuration: add the old key as a second
`key_provider` and `method`, and name that method in a `fallback` block under `state` and `plan`, as the migration form
in 11.3 does for the plain state. Remove the `fallback` after one clean apply. A key whose versions were destroyed
cannot decrypt anything: that state is lost.

The object path is `<prefix>/default.tfstate` in the state bucket. The prefix is `bootstrap` for `bootstrap/`
(from its `override.tf`), and `state_prefix` in the `terraform.tfvars` of the other roots. The lock object next to it is
`default.tflock`: check no lock is held ([debug.md](../debug.md#7-force-unlock-break-glass), section 7) before you copy.

🔍 List the versions of the object. Each line ends with `#<generation>`.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
gcloud storage ls --all-versions --long "gs://<state-bucket>/<prefix>/default.tfstate"
```

Expected: one line per version: size, creation time and the generation. The live one is the newest. Choose the last
good one by time (a state saved by a good apply).

✏️ (owner) Keep a copy of the current object, then copy the chosen generation back as the live version. Copying a
version onto its own name creates a new live version; nothing is deleted.

```bash
gcloud storage cp "gs://<state-bucket>/<prefix>/default.tfstate" "gs://<state-bucket>/<prefix>/default.tfstate.damaged"
gcloud storage cp "gs://<state-bucket>/<prefix>/default.tfstate#<generation>" "gs://<state-bucket>/<prefix>/default.tfstate"
```

Expected: two `Copying ...` lines. If the lock object is held, the copy is not blocked (the lock is advisory), so be
sure no apply is running.

🔍 Re-initialise and prove the restored state matches reality.

```bash
tofu -chdir=envs/apps init -input=false
tofu -chdir=envs/apps plan
```

Expected: `init` reads the backend without a decryption error, and the plan says `No changes.` Anything else means the
restored state is older or newer than the real infrastructure: read the plan, pick a different generation, or
`import` what is missing ([first-import.md](first-import.md)). Delete the `default.tfstate.damaged` copy only
when you are done with it: `gcloud storage rm "gs://<state-bucket>/<prefix>/default.tfstate.damaged"`.

---
