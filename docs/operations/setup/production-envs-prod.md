# Production: envs/prod, the planner secrets and cluster access

- **When:** after the production project and its state exist.
- **Before you start:** [production: the project and its state](production-project-and-state.md) and the production terminal.
- **How long:** not measured.
- **Who:** the owner.

## 3. `envs/prod`: plan, apply, "No changes"

Why: this creates everything else in the production project, from scratch (nothing is imported), in an explicit
order: the APIs first, the secrets key before the cluster, and the secret grants after the cluster.

### 3.1 The tfvars

✏️ Point Application Default Credentials at the production project (they bill the provider's requests to it).

```bash
gcloud auth application-default set-quota-project "${PROD_PROJECT_ID}"
```

Expect: `Quota project "<project>" was added to ADC`. This changes your credentials file for every project: for the
`apps` terminal, set it back with the `apps` project (ops 2.5), though the providers of both roots also set
`billing_project` themselves.

🔍 For each service repository, and once for this repository, read the numeric IDs (an owner or repository name can be
renamed; its ID cannot). Set `REPO`, run the block, copy the two values into the tfvars; repeat per repository.

```bash
REPO="example-owner/example-repo"
printf 'owner_id=%s\nrepo_id=%s\n' "$(gh api "users/${REPO%%/*}" --jq .id)" "$(gh api "repos/${REPO}" --jq .id)"
```

Expect: two numbers.
This repository's own values went into `bootstrap/prod/terraform.tfvars` in step 1: `envs/prod` has no `ci_*`
variable.

✏️ Edit `envs/prod/terraform.tfvars` by hand (it was copied from the example in step 0.4): `project_id`,
`project_number` (`${PROD_PROJECT_NUMBER}`), `billing_account` (`${BILLING_ACCOUNT}`), one entry
in `services` per service hosted in production, and the two state values printed here:

```bash
printf 'state_bucket=%s\nstate_kms_key_id=%s\n' "$(tofu -chdir=bootstrap/prod output -raw state_bucket)" "$(tofu -chdir=bootstrap/prod output -raw kms_key_id)"
```

Expect: both values. Rules the variables enforce: service keys are generic and 3 to 20 characters (they build the
pool IDs `gh-<key>` and appear in resource addresses), `deployer_account_id` is 6 to 30 characters and unique,
the entry holds the owner and repository IDs, never a name. CI sets `region` and
`node_locations` itself (`GCP_PROD_REGION`, `GCP_PROD_NODE_LOCATIONS`, step 4), so they must match the tfvars; leave
`budget_display_name` and `state_prefix` at their defaults, because CI cannot set them. Edit the file, do not append to it.

### 3.2 Init and plan

First, read-only: the cluster module sets no default pool, which GKE accepts from 1.36.4-gke.1469000. Check the
release channel's default version (the module's default channel is the one in `modules/gcp-gke/variables.tf`):

```bash
gcloud container get-server-config --project "${PROD_PROJECT_ID}" --location "${PROD_REGION}" \
  --format='yaml(channels)'
```

Expect: the `defaultVersion` of your release channel is `1.36.4-gke.1469000` or later. If it is older, stop before
the apply and say so.

✏️ (writes a saved plan; nothing changes in Google Cloud)

```bash
tofu -chdir=envs/prod init
tofu -chdir=envs/prod plan -out=prod.tfplan
```

Expect: `OpenTofu has been successfully initialized!`, then a plan that ends in
`Plan: N to add, 0 to change, 0 to destroy.` with N computed in 3.3. If `init` cannot reach the bucket, or the plan
fails on a permission or on `SERVICE_DISABLED`, see the troubleshooting table; do not apply a plan that ended in an
error.

### 3.3 The expected add count

The L4.3 report counted 51 resources for 2 services (one with 1 secret key, one with 2). By module:

| Module | Resources | Depends on |
| --- | --- | --- |
| `project` | 9: the 8 APIs and the container audit config | nothing |
| `network` | 4: VPC, subnet, router, NAT | once per root |
| `node_sa` | 2 | once per root |
| `gke` | 2: the cluster and its node pool | once per root |
| `gke_secrets_key` | 3: key ring, key, the GKE service agent's grant | once per root |
| `platform_secrets` | 2: the tunnel token container and its grant | once per root |
| `budget` | 1 | once per root |
| `github_wif["<key>"]` | 9 each: 5 for the deploy identity and 4 for the drift reader (the bindings are by repository ID) | per service |
| `secrets["<key>"]` | 1 each (the conditional grant) plus 1 per secret key | per service, per key |

The custom role and the CI planner (13 of the report's resources) now live in `bootstrap/prod` (step 2). The fixed
part is 9 + 4 + 2 + 2 + 3 + 2 + 1 = 23 (computed from the config, not yet observed in a real plan; if your plan differs, stop and compare the resource list with `tofu state list`/the plan's resource addresses). With S services and K secret keys in total:

`N = 23 + 10 * S + K`

Check against the report: S = 2, K = 3 gives 23 + 20 + 3 = 46 (51 before the drift readers of L4.8, the move of
those 13 and the removal of the subject members). For three services with 1, 2 and 1 keys, S = 3 and K = 4, so N = 23 + 30 + 4 = 57. This count is derived from the report's inventory, not read from a run: if the
number of your plan differs, compare the per-module counts below before deciding; only a destroy or a replace is a
hard stop (3.4).

🔍 Compute N for your own tfvars (the console only evaluates variables; it changes nothing).

```bash
S="$(printf 'length(var.services)' | tofu -chdir=envs/prod console)"
K="$(printf 'length(flatten([for s in values(var.services) : s.secret_keys]))' | tofu -chdir=envs/prod console)"
printf 'S=%s K=%s N=%s\n' "${S}" "${K}" "$(( 23 + 10 * S + K ))"
```

Expect: your S and K, and N equal to the `Plan: N to add` of 3.2. If they differ:

```bash
tofu -chdir=envs/prod show -no-color prod.tfplan | awk '/ will be created$/ {split($2, a, "."); print a[1] "." a[2]}' | sort | uniq -c
```

Expect: one count per module as in the table (for example `11 module.github_wif["web"]`). A module with a different
count tells you which resource is missing or extra; paste it.

### 3.4 Nothing may be destroyed or replaced

🔍 Both checks must pass before any apply.

```bash
tofu -chdir=envs/prod show -no-color prod.tfplan | grep -nE 'must be replaced|-/\+|will be destroyed|to destroy'
tofu -chdir=envs/prod show -no-color prod.tfplan | grep -cE ' will be (updated in-place|destroyed)'
```

Expect: the first prints one line only, the summary `... 0 to destroy.`; the second prints `0`. A line saying
`must be replaced`, `-/+` or `will be destroyed` is a HARD STOP: delete the plan (`rm -f envs/prod/prod.tfplan`),
do not apply, and paste the plan.

### 3.5 Apply, then "No changes"

Wait times: the APIs take about a minute to propagate; a regional cluster takes about 10 to 15 minutes to create,
and its node pool a few more, so the whole apply takes about 15 to 25 minutes. Do not interrupt it. These times are
estimates, not promises.

This first build is applied by hand, here: CI applies of production start after it
([CI applies, rollout step 5](../deploy/ci-apply-rollout.md#step-5-production)). Every later change to `envs/prod` is a
merge, then your approval of the run; until that step is done, these by-hand commands stay valid.

✏️ Creates the production infrastructure and starts billing.

```bash
tofu -chdir=envs/prod apply prod.tfplan
tofu -chdir=envs/prod plan
```

Expect: `Apply complete! Resources: N added, 0 changed, 0 destroyed.`, then
`No changes. Your infrastructure matches the configuration.` Anything else: stop and paste it.

If the apply fails part way: the saved plan is stale. Do not reuse it:

```bash
rm -f envs/prod/prod.tfplan
sleep 180
tofu -chdir=envs/prod plan -out=prod.tfplan
```

Expect: a new plan with fewer adds than before and still `0 to change, 0 to destroy`. Review it with 3.4, then apply
that file. The known first-apply pitfalls, all of them waits for propagation, so re-running is the fix:

- `SERVICE_DISABLED` on an API just enabled: wait 2 to 3 minutes.
- The cluster fails on the key (`cloudkms ... permission`): the GKE service agent's grant has not propagated; wait a few
  minutes and run again.
- `Identity Pool does not exist` on an External Secrets grant: the cluster's pool `<project>.svc.id.goog` appears only
  once the cluster is up; run again once the cluster exists (the code orders the grants after the cluster).
- `SERVICE_DISABLED` for `cloudbilling.googleapis.com` on the budget: `bootstrap/prod`'s planner enables the Cloud
  Billing API (step 2.1); wait 2 to 3 minutes and run again.

✏️ Delete the plan file.

```bash
rm -f envs/prod/prod.tfplan
```

Expect: no output.

### 3.6 Save the service list

The later steps loop over the services. This writes them to the private folder, tab separated: the key, the service
name (the namespace prefix), the deployer account ID and the repository as `owner/name`. `envs/prod` holds only the
repository's ID, so the name is read from GitHub by that ID: a renamed or moved repository gives its current name.
Nothing is printed to a log.

✏️ (writes two files of identifiers in the private folder)

```bash
printf 'jsonencode(var.services)' | tofu -chdir=envs/prod console | jq -r . | jq -r 'to_entries[] | [.key, .value.service_name, .value.deployer_account_id, .value.github_repo_id] | @tsv' | while IFS=$'\t' read -r key svc account repo_id; do printf '%s\t%s\t%s\t%s\n' "${key}" "${svc}" "${account}" "$(gh api "repositories/${repo_id}" --jq .full_name)"; done > ~/platform-config/prod-services.tsv
printf 'jsonencode(var.services)' | tofu -chdir=envs/prod console | jq -r . | jq -r 'to_entries[] | .key as $k | .value.service_name as $s | .value.secret_keys[] | [$k, $s, .] | @tsv' > ~/platform-config/prod-secrets.tsv
chmod 600 ~/platform-config/prod-services.tsv ~/platform-config/prod-secrets.tsv
wc -l ~/platform-config/prod-services.tsv ~/platform-config/prod-secrets.tsv
awk -F'\t' 'NF != 4 || $4 !~ /^[^\/]+\/[^\/]+$/ {print "bad row " NR}' ~/platform-config/prod-services.tsv
cut -f1,4 ~/platform-config/prod-services.tsv
```

Expect: `wc` shows S lines for the first file and K lines for the second, matching 3.3, and no `bad row` line (a
`bad row` means GitHub returned no name for that ID: check `gh auth status` and the ID in the tfvars). The last
lines pair each service key with its repository: each must name that service's own repository. Any other name is a
stop: the ID in the tfvars is wrong, and a wrong ID still resolves, to someone else's repository.

## 4. The CI planner secrets and the first drift run

Why: `plan-prod` and `drift-prod` plan `envs/prod` with its own read-only planner, so nothing in the `apps` project
can read production state. Follow [CI identity runbook, section 9](ci-identity.md#9-production-planner)
in full, with `LODESTAR_REPO` from your env file and `GH_REPO` unset: the 8 secrets and 2 variables, the first
drift run and the public-log identifier scan. Do not copy its commands here.

In the same sitting, set the applier's two secrets of the environment `apply-prod`
([CI applies, rollout step 5](../deploy/ci-apply-rollout.md#step-5-production), item 3): once `APPLY_MODE` is `apply`,
the next merge that touches production waits for your approval and needs them.

Expect (from that section): `gh secret list` shows 8 `GCP_PROD_*` secrets and `gh variable list` shows 2; the run
`Drift envs/prod` succeeds and its summary says `No changes.`; the log scan prints `0`. A permission error right after
the apply is IAM propagation: wait and run the drift again. A scan count above `0` is a leak: delete the run first,
then follow that section.

## 5. Cluster access

Why: a separate kubeconfig keeps production from mixing with `apps` and with local clusters, and the DNS endpoint is
the only way in (the cluster has no IP endpoint), the same way CI connects.

✏️ (writes `~/.kube/gke-prod.yaml`)

```bash
export KUBECONFIG="${PROD_KUBECONFIG}"
gcloud container clusters get-credentials "${PROD_CLUSTER}" --region "${PROD_REGION}" --project "${PROD_PROJECT_ID}" --dns-endpoint
kubectl config current-context
```

Expect: `Fetching cluster endpoint and auth data.` and `kubeconfig entry generated for prod.`, then a context named
`gke_<project>_europe-west1_prod`. Set `KUBECONFIG` in every new production terminal (it is not in the env file on
purpose: the `apps` env file sets the same variable). If `kubectl` reports `gke-gcloud-auth-plugin not found`,
install the plugin (ops 1.1).

🔍 Both nodes, one in each zone, and no external address (private nodes).

```bash
kubectl get nodes -o wide
```

Expect: 2 nodes `Ready` (1 to 2 per zone, the pool starts with 1 in each), `<none>` in `EXTERNAL-IP`. If `kubectl` hangs,
check `printf '%s\n' "${KUBECONFIG}"` and that `gcloud container clusters describe` says `status: RUNNING`.

🔍 The IP endpoint is disabled: the control plane answers on its DNS name only.

```bash
gcloud container clusters describe "${PROD_CLUSTER}" --region "${PROD_REGION}" --project "${PROD_PROJECT_ID}" \
  --format='yaml(controlPlaneEndpointsConfig)'
```

Expect: `dnsEndpointConfig` with `allowExternalTraffic: true` and an `endpoint` host name, and `ipEndpointsConfig` with
`enabled: false`: the module sets `enabled = var.public_endpoint_enabled` and `envs/prod` passes `false`. No public
address may appear anywhere in it. The exact field layout of this output was not seen in a run (the `apps` runbook
checks `enablePublicEndpoint: false`, the field of the earlier private-endpoint switch); if the layout differs but
there is still an IP address, paste it, because that is the one result that must not happen.
