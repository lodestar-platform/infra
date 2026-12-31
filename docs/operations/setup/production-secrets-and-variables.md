# Production: secret values and the template's environment variables

- **When:** after the add-ons of production are checked.
- **Before you start:** [production: add-ons and verification](production-add-ons-and-checks.md) and the production terminal.
- **How long:** not measured.
- **Who:** the owner.

## 8. Production secret values

Why: `envs/prod` created only empty secret containers, named `<service_name>-production-<key>`. The values are never in
code or in OpenTofu state, and nothing copies them from `apps`. Each value is typed at a prompt, goes to `gcloud` on
standard input and is unset. Nothing is echoed.

🔍 The containers that exist, one per key of the tfvars (no value printed):

```bash
gcloud secrets list --project "${PROD_PROJECT_ID}" --format='value(name.basename())' | sort
```

Expect: `cloudflared-tunnel-token` and one `<service_name>-production-<key>` per row of `prod-secrets.tsv`, K + 1 names in
all. A name missing: the apply of step 3 did not finish.

✏️ 🔐 Add the first version of every service secret, one prompt per secret. The loop reads the list on file descriptor 3
so the prompt can read your keyboard.

```bash
while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME SECRET_KEY; do
  printf 'Value of %s-production-%s (nothing is shown): ' "${SVC_NAME}" "${SECRET_KEY}"
  read -rs VALUE
  printf '\n'
  printf '%s' "${VALUE}" | gcloud secrets versions add "${SVC_NAME}-production-${SECRET_KEY}" --project "${PROD_PROJECT_ID}" --data-file=-
  unset VALUE
done 3< ~/platform-config/prod-secrets.tsv
```

Expect: one `Created version [1] of the secret [<service>-production-<key>].` per secret. `printf '%s'` adds no trailing
newline to the value; paste or type the value without one. A random password can come from `openssl rand -hex 24`
piped into the same `gcloud secrets versions add` instead of the prompt. The database values of a production
database (Cloud SQL) come with that database, in its own design.

🔍 Each secret now has one enabled version (the names and states only):

```bash
while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME SECRET_KEY; do
  gcloud secrets versions list "${SVC_NAME}-production-${SECRET_KEY}" --project "${PROD_PROJECT_ID}" --format='value(name.basename(),state)'
done 3< ~/platform-config/prod-secrets.tsv
```

Expect: one line `1`, a tab and `ENABLED` (the version number, then the state) per secret, nothing else. Rotation is the same command, which adds version 2; it does not delete
version 1. Now run 7.7.

## 9. The template's `production` environment variables

Why: the template's deploy jobs read `GCP_PROJECT_ID`, `GKE_CLUSTER`, `GKE_LOCATION`, `GCP_WIF_PROVIDER` and
`GCP_DEPLOYER_SA` inside `environment: production` jobs, so production variables set on that environment override any
repository-level value, and no workflow changes. They are set per repository, from the `envs/prod` outputs. The
template's settings script will gain support for this (template task 11.3); until then, these commands. The
`production` environment must already exist in each repository (the settings script of the template creates it): on a
`404` for the environment, create it first, with its reviewers and its `v*` tag rule.

Run from this repository's root (step 6 left you in the template), with `GH_REPO` unset (step 0.2).

🔍 The values to be set (no secret among them; the WIF provider and the deployer account are identifiers):

```bash
cd "${LODESTAR_ROOT}"
pwd
tofu -chdir=envs/prod output -json github_variables | jq .
```

Expect: this repository's root, then one JSON object (the `github_variables` output; the old UPPER_SNAKE outputs stay until 2027-01-15) with `GCP_PROJECT_ID`, `GKE_CLUSTER` = `prod`, `GKE_LOCATION` = `europe-west1`, the maps `GCP_WIF_PROVIDER`,
`GCP_DEPLOYER_SA`, `DRIFT_WIF_PROVIDER` and `DRIFT_SA`, each a map with one entry per service key,
`CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID` and `dns_endpoint`. The production planner's identifiers are not here: they are
the `bootstrap/prod` outputs `ci_workload_identity_provider` and `ci_service_account` (the secrets
`GCP_PROD_PLANNER_WIF_PROVIDER` and `GCP_PROD_PLANNER_SA`, step 4), and the applier's are its `applier_workload_identity_provider`
and `applier_service_account` ([ci-apply-rollout.md, step 5](../deploy/ci-apply-rollout.md#step-5-production)).

✏️ Set them in every service repository. The outputs are read once; any empty value stops the loop before a variable is set.

```bash
cd "${LODESTAR_ROOT}"
OUT_PROJECT="$(tofu -chdir=envs/prod output -json github_variables | jq -r '.GCP_PROJECT_ID // empty')"
OUT_CLUSTER="$(tofu -chdir=envs/prod output -json github_variables | jq -r '.GKE_CLUSTER // empty')"
OUT_LOCATION="$(tofu -chdir=envs/prod output -json github_variables | jq -r '.GKE_LOCATION // empty')"
OUT_WIF="$(tofu -chdir=envs/prod output -json github_variables | jq '.GCP_WIF_PROVIDER // empty')"
OUT_SA="$(tofu -chdir=envs/prod output -json github_variables | jq '.GCP_DEPLOYER_SA // empty')"
if [ -z "${OUT_PROJECT}" ] || [ -z "${OUT_CLUSTER}" ] || [ -z "${OUT_LOCATION}" ] || [ -z "${OUT_WIF}" ] || [ -z "${OUT_SA}" ]; then
  printf 'an output is empty: stop\n'
else
  while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME DEP_ID REPO_NAME; do
    WIF="$(printf '%s' "${OUT_WIF}" | jq -r --arg k "${SVC_KEY}" '.[$k] // empty')"
    SA="$(printf '%s' "${OUT_SA}" | jq -r --arg k "${SVC_KEY}" '.[$k] // empty')"
    if [ -z "${WIF}" ] || [ -z "${SA}" ]; then
      printf 'no output for service key %s: skipped\n' "${SVC_KEY}"
      continue
    fi
    gh variable set GCP_PROJECT_ID --env production --body "${OUT_PROJECT}" -R "${REPO_NAME}"
    gh variable set GKE_CLUSTER --env production --body "${OUT_CLUSTER}" -R "${REPO_NAME}"
    gh variable set GKE_LOCATION --env production --body "${OUT_LOCATION}" -R "${REPO_NAME}"
    gh variable set GCP_WIF_PROVIDER --env production --body "${WIF}" -R "${REPO_NAME}"
    gh variable set GCP_DEPLOYER_SA --env production --body "${SA}" -R "${REPO_NAME}"
  done 3< ~/platform-config/prod-services.tsv
fi
```

Expect: one `Created variable ...` (or `Updated variable ...`) line per command. `an output is empty: stop` means
the `envs/prod` apply did not finish; `no output for service key <key>` means that key is not in
`tofu -chdir=envs/prod output -json github_variables | jq .GCP_WIF_PROVIDER` (compare it with the tfvars). Nothing is set in either case.

✏️ The same for the live-drift check: the environment `drift-production` in each service repository, with no required
reviewers (the weekly run never waits) and deployments limited to `main`, the one ref the provider admits. Only the two
creation commands of the template guide 12.6 (part 4) are used, below; `DRIFT_ENABLED` is not set here (it comes after the first deploy). The in-cluster read-only RBAC is the
namespace bootstrap of 6.1, which sets `drift.name`. `GKE_LOCATION` is the same value as above, and `EDGE_DOMAIN` is copied from that repository's `production` environment. An
empty output stops the loop, as before.

```bash
cd "${LODESTAR_ROOT}"
OUT_PROJECT="$(tofu -chdir=envs/prod output -json github_variables | jq -r '.GCP_PROJECT_ID // empty')"
OUT_CLUSTER="$(tofu -chdir=envs/prod output -json github_variables | jq -r '.GKE_CLUSTER // empty')"
OUT_LOCATION="$(tofu -chdir=envs/prod output -json github_variables | jq -r '.GKE_LOCATION // empty')"
OUT_DWIF="$(tofu -chdir=envs/prod output -json github_variables | jq '.DRIFT_WIF_PROVIDER // empty')"
OUT_DSA="$(tofu -chdir=envs/prod output -json github_variables | jq '.DRIFT_SA // empty')"
if [ -z "${OUT_PROJECT}" ] || [ -z "${OUT_CLUSTER}" ] || [ -z "${OUT_LOCATION}" ] || [ -z "${OUT_DWIF}" ] || [ -z "${OUT_DSA}" ]; then
  printf 'an output is empty: stop\n'
else
  while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME DEP_ID REPO_NAME; do
    DWIF="$(printf '%s' "${OUT_DWIF}" | jq -r --arg k "${SVC_KEY}" '.[$k] // empty')"
    DSA="$(printf '%s' "${OUT_DSA}" | jq -r --arg k "${SVC_KEY}" '.[$k] // empty')"
    EDGE="$(gh variable get EDGE_DOMAIN --env production -R "${REPO_NAME}")"
    if [ -z "${DWIF}" ] || [ -z "${DSA}" ] || [ -z "${EDGE}" ]; then
      printf 'nothing for service key %s: skipped\n' "${SVC_KEY}"
      continue
    fi
    gh api -X PUT "repos/${REPO_NAME}/environments/drift-production" -F 'deployment_branch_policy[protected_branches]=false' -F 'deployment_branch_policy[custom_branch_policies]=true' >/dev/null
    gh api -X POST "repos/${REPO_NAME}/environments/drift-production/deployment-branch-policies" -f name=main -f type=branch >/dev/null
    gh variable set GCP_PROJECT_ID --env drift-production --body "${OUT_PROJECT}" -R "${REPO_NAME}"
    gh variable set GKE_CLUSTER --env drift-production --body "${OUT_CLUSTER}" -R "${REPO_NAME}"
    gh variable set GKE_LOCATION --env drift-production --body "${OUT_LOCATION}" -R "${REPO_NAME}"
    gh variable set DRIFT_WIF_PROVIDER --env drift-production --body "${DWIF}" -R "${REPO_NAME}"
    gh variable set DRIFT_SA --env drift-production --body "${DSA}" -R "${REPO_NAME}"
    gh variable set EDGE_DOMAIN --env drift-production --body "${EDGE}" -R "${REPO_NAME}"
  done 3< ~/platform-config/prod-services.tsv
fi
```

Expect: six `Created variable ...` (or `Updated variable ...`) lines per service. `an output is empty: stop` means the
`envs/prod` apply did not finish; `nothing for service key <key>` means that key has no drift output or no
`EDGE_DOMAIN` on its `production` environment yet. Nothing is set in either case. `DRIFT_ENABLED` is the template's
repository variable and stays unset until after the first deploy; set it then (template guide 12.6, part 4).

🔍 Names only per repository, never a value to paste anywhere public:

```bash
while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME DEP_ID REPO_NAME; do
  printf '%s: ' "${REPO_NAME}"
  gh variable list --env production -R "${REPO_NAME}" | cut -f1 | sort | tr '\n' ' '
  printf '\n'
done 3< ~/platform-config/prod-services.tsv
```

Expect: per repository, `GCP_DEPLOYER_SA GCP_PROJECT_ID GCP_WIF_PROVIDER GKE_CLUSTER GKE_LOCATION`, plus whatever else the template put in `production` (for example `EDGE_DOMAIN`).

🔍 The same for the drift environment:

```bash
while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME DEP_ID REPO_NAME; do
  printf '%s: ' "${REPO_NAME}"
  gh variable list --env drift-production -R "${REPO_NAME}" | cut -f1 | sort | tr '\n' ' '
  printf '\n'
done 3< ~/platform-config/prod-services.tsv
```

Expect: per repository, `drift-production` has exactly `DRIFT_SA DRIFT_WIF_PROVIDER EDGE_DOMAIN GCP_PROJECT_ID GKE_CLUSTER GKE_LOCATION`. Deploys stay off (`DEPLOY_ENABLED` unset) until the
platform rollout.
