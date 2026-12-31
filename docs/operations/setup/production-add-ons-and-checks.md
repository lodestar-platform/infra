# Production: add-ons and verification

- **When:** after `envs/prod` is applied.
- **Before you start:** [production: envs/prod](production-envs-prod.md) and a clone of the template.
- **How long:** not measured.
- **Who:** the owner.

## 6. Add-ons

Run from the template root (your clone of the fullstack template) with `source ~/prod-setup.env` and
`export KUBECONFIG="${PROD_KUBECONFIG}"` done. The template owns these steps; this section only says which
guide section to follow and what differs in production. The helper files hold identifiers: keep them in
`~/platform-config`, never in a repository.

| Add-on | Template guide section | Differs in production |
| --- | --- | --- |
| namespaces and deployer RBAC | `wiki/gke-cluster-setup.md`, 13.2 (ops section 7) | one `<service_name>-production` per service; no database namespace; the deployer is `<deployer_account_id>@<project>` |
| External Secrets operator | `wiki/gke-cluster-setup.md`, 14.1 (ops 8.1) | the same chart version as `apps` |
| Secret Manager grants | `wiki/gke-cluster-setup.md`, 14.2 (ops 8.2) | do NOT run: `envs/prod` created them |
| a `secret-manager` store per namespace | `wiki/gke-cluster-setup.md`, 14.3 (ops 8.3) | stores for the production namespaces and `cloudflared` only |
| the tunnel and `cloudflared` | `wiki/cloudflare-setup.md`, 8.2, 8.3 and 8.7 | its own tunnel `prod`; the secret and the grant exist already; 2 or more replicas across zones |

### 6.1 The namespaces bootstrap, per service

Why: the chart creates no namespaces. The bootstrap creates, per service, the namespace `<service_name>-production`
(restricted Pod Security, a quota and a limit range) and binds the deployer service account to a Role in it. The
deployer's Kubernetes user name is its service account's e-mail, built from the `deployer_account_id` of the tfvars.

🔍 The list to work through:

```bash
cat ~/platform-config/prod-services.tsv
```

Expect: one row per service: key, service name, deployer account ID, repository.

✏️ Run the block once per service, from that service's template-derived repository root (a service that does not use
the template's bootstrap follows its own guide for the namespace and the Role). Set the three values from its row (`KEY` is the service key; the drift account is `gh-drift-<key>`, the `DRIFT_SA` output of step 9). It
renders and applies only; the render never contacts the cluster.

```bash
SVC="your-service-name"
DEP="gh-deployer-web"
KEY="web"
export PATH="${PWD}/.tools/bin:${PATH}"
printf 'deployer:\n  name: %s@%s.iam.gserviceaccount.com\ndrift:\n  name: gh-drift-%s@%s.iam.gserviceaccount.com\n' "${DEP}" "${PROD_PROJECT_ID}" "${KEY}" "${PROD_PROJECT_ID}" > ~/platform-config/bootstrap-values-${SVC}-production.yaml
scripts/k8s-bootstrap.sh production --release "${SVC}" --values ~/platform-config/bootstrap-values-${SVC}-production.yaml > ~/platform-config/bootstrap-${SVC}-production.yaml
yq 'select(.kind == "Namespace")' ~/platform-config/bootstrap-${SVC}-production.yaml | kubectl apply -f -
kubectl apply --dry-run=server -f ~/platform-config/bootstrap-${SVC}-production.yaml
kubectl apply -f ~/platform-config/bootstrap-${SVC}-production.yaml
```

Expect: `namespace/<service>-production created`, then every dry-run line ends `(server dry run)`, then the objects
`created`. The namespaces are applied first because a server dry run of an object in a missing namespace fails with
`NotFound`. A rerun is safe (`configured`). Use a short `SVC`: the chart's `<fullname>-pg-backup-verify` CronJob name
is refused above 52 characters (ops 7).

🔍 Each deployer may deploy in its own namespace and may not change quotas:

```bash
kubectl auth can-i create deployments -n "${SVC}-production" --as="${DEP}@${PROD_PROJECT_ID}.iam.gserviceaccount.com"
kubectl auth can-i create resourcequotas -n "${SVC}-production" --as="${DEP}@${PROD_PROJECT_ID}.iam.gserviceaccount.com"
```

Expect: `yes`, then `no`.

🔍 The drift reader (step 9) may read the service's objects and nothing more: it can list, not patch or delete, and
cannot read a Secret:

```bash
who="gh-drift-${KEY}@${PROD_PROJECT_ID}.iam.gserviceaccount.com"
printf '%s %s %s %s %s\n' \
  "$(kubectl auth can-i list deployments.apps -n "${SVC}-production" --as="${who}")" \
  "$(kubectl auth can-i patch deployments.apps -n "${SVC}-production" --as="${who}")" \
  "$(kubectl auth can-i delete configmaps -n "${SVC}-production" --as="${who}")" \
  "$(kubectl auth can-i get secrets -n "${SVC}-production" --as="${who}")" \
  "$(kubectl auth can-i list secrets -n "${SVC}-production" --as="${who}")"
```

Expect: `yes no no no no`. Repeat the whole of 6.1 for every row of the list.

### 6.2 External Secrets, the same chart version as `apps`

Why: both clusters must run the same operator version. The version is the `external-secrets-chart` row of the
template's `tools/pins.tsv`, which is what ops 8.1 installs.

🔍 The version `apps` runs, then the version the pin file gives:

```bash
KUBECONFIG="${HOME}/.kube/gke-apps.yaml" .tools/bin/helm -n external-secrets list --output json | jq -r '.[0].chart'
awk -F'\t' '$1 == "external-secrets-chart" {print $2}' tools/pins.tsv
```

Expect: `external-secrets-<version>` and then the same `<version>`. If they differ, stop: someone moved the pin after
`apps` was installed. Decide which version both clusters should run (upgrade `apps` first by its own runbook) before
you install here. The `apps` kubeconfig path is the `KUBECONFIG` of `~/gke-setup.env`; adjust it if yours differs.

✏️ Install into the production cluster (the active `KUBECONFIG`). It installs helm and the chart into `.tools`.

```bash
scripts/tools.sh install helm4 external-secrets-chart
ESO_VERSION="$(awk -F'\t' '$1 == "external-secrets-chart" {print $2}' tools/pins.tsv)"
.tools/bin/helm upgrade --install external-secrets ".tools/opt/external-secrets-chart-${ESO_VERSION}/external-secrets" \
  --server-side=true --force-conflicts \
  --namespace external-secrets --create-namespace \
  -f deploy/external-secrets/external-secrets-values.yaml --wait --timeout 5m
```

Expect: `STATUS: deployed`.

🔍

```bash
.tools/bin/helm -n external-secrets list --output json | jq -r '.[0].chart'
kubectl -n external-secrets get deployments
kubectl get crd secretstores.external-secrets.io externalsecrets.external-secrets.io
```

Expect: `external-secrets-<the pinned version>`; three deployments (`external-secrets`,
`external-secrets-cert-controller`, `external-secrets-webhook`), each `1/1`; both CRDs listed. If you set the
production terminal's `KUBECONFIG` wrong, this lands in `apps`: check `kubectl config current-context` first.

### 6.3 The grants are already there; a store in each namespace

The apps runbook created one conditional `secretAccessor` grant per namespace by hand (ops 8.2). In production
`module.secrets` and `module.platform_secrets` of `envs/prod` created them, one per `<service_name>-production`
namespace and one for `cloudflared`. Do not create or change them by hand: it would show as drift.

🔍

```bash
gcloud projects get-iam-policy "${PROD_PROJECT_ID}" --flatten=bindings \
  --filter='bindings.role=roles/secretmanager.secretAccessor' \
  --format='table(bindings.condition.title,bindings.condition.expression)'
```

Expect: one row `eso-<service_name>-production` per service and one `eso-cloudflared`, each with a `startsWith(...)`
condition, and no row without a condition. A missing row: re-run the `envs/prod` plan (3.5); never create it here.

✏️ Apply the store, from the template root, in each production namespace (the one for `cloudflared` is applied in 6.4,
after its namespace exists).

```bash
while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME DEP_ID REPO_NAME; do
  kubectl apply -n "${SVC_NAME}-production" -f deploy/external-secrets/secretstore-secret-manager.yaml
done 3< ~/platform-config/prod-services.tsv
```

Expect: `serviceaccount/external-secrets created` and `secretstore.external-secrets.io/secret-manager created` per
production namespace.

🔍

```bash
kubectl get secretstores --all-namespaces
```

Expect: `secret-manager` in each production namespace (and in `cloudflared` after 6.4), `STATUS Valid`, `READY True`. A first run
can show the store not ready until the operator's webhook is up: apply again after a minute.

### 6.4 `cloudflared`: a tunnel `prod`, 2 or more replicas across zones, a PDB

Why: production's edge is its own tunnel, with its connector in this cluster, so a non-production failure or token
leak cannot touch production traffic. Follow `wiki/cloudflare-setup.md`, sections 8.2 (create the tunnel, named
`prod` after the cluster, and copy its token), 8.3 (run the connector) and 8.7 (notifications). That guide is on the
template's `phase-11` branch until merged. Its production note (9.1) says production repeats 8.2, 8.3 and 8.7. What
differs from the guide's text, which assumes one cluster and the default project:

- Skip its `gcloud secrets create` and `gcloud projects add-iam-policy-binding`: `module.platform_secrets` already
  created the container `cloudflared-tunnel-token` and the grant `eso-cloudflared` (the output
  `CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID` names it).
- Do not `source ~/gke-setup.env`. Name the project in every `gcloud` command, as below.
- Do the namespace and priority class first, then the store for `cloudflared`, then the rest.

Prerequisite, before any manifest of `deploy/cloudflared/` is applied: the connector must carry a zone spread, which
older copies of the template lack. 🔍 From the template root:

```bash
grep -c 'topology.kubernetes.io/zone' deploy/cloudflared/deployment.yaml
```

Expect: `1`. If it prints `0`, the template checkout is too old: run `git switch phase-11` (or use the template's
`main` once that work is merged) and check again. Do not go on with `0`: both replicas could land in one zone.

✏️ From the template root: the namespace, the priority class and the namespace's store.

```bash
kubectl apply -f deploy/cloudflared/namespace.yaml
kubectl apply -f deploy/cloudflared/priorityclass.yaml
kubectl apply -n cloudflared -f deploy/external-secrets/secretstore-secret-manager.yaml
kubectl -n cloudflared get secretstore secret-manager
```

Expect: `namespace/cloudflared created`, `priorityclass.scheduling.k8s.io/cloudflared created`, the service account and the
store `created`, then the store with `STATUS Valid` and `READY True` (apply again after a minute if the webhook was not
up).

✏️ 🔐 The token goes in as a new version of the existing secret, from the prompt, never echoed or put on a command line.

```bash
printf 'Paste the production tunnel token, then press Enter (nothing is shown): '
read -rs TUNNEL_TOKEN
printf '\n'
printf '%s' "${TUNNEL_TOKEN}" | gcloud secrets versions add cloudflared-tunnel-token --project "${PROD_PROJECT_ID}" --data-file=-
unset TUNNEL_TOKEN
```

Expect: `Created version [1] of the secret [cloudflared-tunnel-token].` If it says the secret does not exist, the `envs/prod`
apply (step 3) did not finish: do not create it by hand.

✏️ The token's ExternalSecret, then the connector.

```bash
kubectl apply -f deploy/cloudflared/externalsecret.yaml
kubectl -n cloudflared wait --for=condition=Ready externalsecret/tunnel-token --timeout=120s
kubectl apply -f deploy/cloudflared/deployment.yaml -f deploy/cloudflared/pdb.yaml
kubectl -n cloudflared rollout status deployment/cloudflared --timeout=180s
```

Expect: `condition met`, then `deployment "cloudflared" successfully rolled out`. If the wait times out:
`kubectl -n cloudflared describe externalsecret tunnel-token`; a permission error means the grant of 6.3 is missing.

The connector spreads its replicas over nodes and zones through the constraint checked above (`ScheduleAnyway`), so no
patch is needed. Close its network:

✏️

```bash
kubectl apply -f deploy/cloudflared/networkpolicy.yaml
kubectl -n cloudflared rollout restart deployment/cloudflared
kubectl -n cloudflared rollout status deployment/cloudflared --timeout=180s
```

Expect: the policy `created`, `deployment.apps/cloudflared restarted`, and the rollout completing. The restart makes
new connections under the policy, so the check below cannot pass on connections made before it. Keep `replicas` at 2
or more: with 1 the zone rule and the budget protect nothing.

🔍 Two Pods, in two different zones, and a budget that lets one go at a time.

```bash
kubectl -n cloudflared get pods -l app=cloudflared -o json | jq -r '.items[].spec.nodeName' | while read -r NODE; do
  kubectl get node "${NODE}" -L topology.kubernetes.io/zone --no-headers
done
kubectl -n cloudflared get pdb cloudflared
kubectl -n cloudflared logs deployment/cloudflared --since=3m | grep -c 'Registered tunnel connection'
```

Expect: two node lines ending in different zones (`europe-west1-b` and `europe-west1-c`); the budget with
`MIN AVAILABLE 1` and `ALLOWED DISRUPTIONS 1`; and a count of 1 or more `Registered tunnel connection` lines (the connector reaches Cloudflare through the policy). In the Cloudflare
dashboard the tunnel `prod` shows Healthy. If both Pods share a zone, a zone had no Ready node when they were scheduled (the rule is best effort): check
`kubectl get nodes -L topology.kubernetes.io/zone`, and once nodes in both zones are Ready run
`kubectl -n cloudflared rollout restart deployment/cloudflared` and check again.

## 7. Verification

The same checks as `apps` (hardening runbook section 4, import runbook 11.7, ops 12.3), with production's names.
All are read-only. Use the production terminal.

### 7.1 Private endpoint only

Done in step 5 (`ipEndpointsConfig.enabled: false`). Run it again here after any cluster change.

### 7.2 Secrets are encrypted at the application layer with production's key

🔍

```bash
gcloud container clusters describe "${PROD_CLUSTER}" --region "${PROD_REGION}" --project "${PROD_PROJECT_ID}" \
  --format='yaml(databaseEncryption,rbacBindingConfig,securityPostureConfig)'
```

Expect: `databaseEncryption.state: ENCRYPTED` with `keyName` ending
`/keyRings/prod-gke/cryptoKeys/prod-secrets`, both `rbacBindingConfig` switches `false`, and posture mode `BASIC`.
The key name must be production's, never the `gke/cryptoKeys/secrets` of `apps`.

### 7.3 Flow logs

🔍

```bash
gcloud compute networks subnets describe prod-subnet --region "${PROD_REGION}" --project "${PROD_PROJECT_ID}" \
  --format='yaml(logConfig)'
```

Expect: `enable: true`, `aggregationInterval: INTERVAL_10_MIN`, `flowSampling: 0.1`, `metadata: INCLUDE_ALL_METADATA`.

### 7.4 The container audit config

🔍

```bash
gcloud projects get-iam-policy "${PROD_PROJECT_ID}" --format=json \
  | python3 -c 'import json,sys; [print(c["service"], sorted(l["logType"] for l in c["auditLogConfigs"])) for c in json.load(sys.stdin).get("auditConfigs", []) if c["service"] == "container.googleapis.com"]'
```

Expect: `container.googleapis.com ['ADMIN_READ', 'DATA_WRITE']`, and nothing else (reads would log every get and watch).

### 7.5 Nodes in both zones, and no anonymous bindings

🔍

```bash
kubectl get nodes -L topology.kubernetes.io/zone
{ kubectl get clusterrolebindings -o json; kubectl get rolebindings -A -o json; } \
  | jq -r '.items[] | select(any(.subjects[]?; .name == "system:authenticated" or .name == "system:unauthenticated" or .name == "system:anonymous")) | "\(.kind) \(.metadata.namespace // "-") \(.metadata.name)"'
```

Expect: at least 2 nodes `Ready`, with `europe-west1-b` and `europe-west1-c` each present at least once (a floor of 1 per
zone, a cap of 2). Then only `ClusterRoleBinding - system:basic-user`, `ClusterRoleBinding - system:discovery` and
`ClusterRoleBinding - system:public-info-viewer`. Anything else: stop and paste it; delete nothing. Only one zone shown:
the pool has not balanced yet; wait a few minutes, and if it stays so, paste `gcloud container node-pools describe default-pool --cluster "${PROD_CLUSTER}" --region "${PROD_REGION}" --project "${PROD_PROJECT_ID}"`.

### 7.6 The budget

🔍

```bash
gcloud billing budgets list --billing-account="${BILLING_ACCOUNT}" \
  --format='yaml(displayName,amount.specifiedAmount,budgetFilter.projects,thresholdRules)'
```

Expect: among the account's budgets, one named `Production monthly budget` with `currencyCode: EUR` and `units: '250'`
scoped to `projects/<production project number>`, with `thresholdPercent` 0.5, 0.9, 1.0 and 1.5 of current spend. A
budget alerts; it never stops spending.

### 7.7 The Workload Identity probe, per namespace

Why: it proves a namespace's `secret-manager` store reads its own service's secrets and is refused the secrets of
another service. It needs a value in the secrets, so do step 8 for at least the first key of every service first, then
come back. With one service only, run the first probe and skip the second.

✏️ Creates two `ExternalSecret`s per namespace, then deletes them. `OWN` is the service's first secret, `OTHER` the
first secret of a different service.

```bash
probe() {
kubectl -n "${1}" apply -f - <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: ${2}
spec:
  secretStoreRef: {name: secret-manager, kind: SecretStore}
  refreshInterval: 1h
  target: {name: ${2}}
  data:
    - secretKey: value
      remoteRef: {key: ${3}}
EOF
}
while IFS=$'\t' read -r -u 3 SVC_KEY SVC_NAME DEP_ID REPO_NAME; do
  OWN="$(awk -F'\t' -v s="${SVC_NAME}" '$2 == s {print $2 "-production-" $3; exit}' ~/platform-config/prod-secrets.tsv)"
  OTHER="$(awk -F'\t' -v s="${SVC_NAME}" '$2 != s {print $2 "-production-" $3; exit}' ~/platform-config/prod-secrets.tsv)"
  probe "${SVC_NAME}-production" probe-own "${OWN}"
  kubectl -n "${SVC_NAME}-production" wait externalsecret/probe-own --for=condition=Ready --timeout=60s
  if [ -n "${OTHER}" ]; then
    probe "${SVC_NAME}-production" probe-other "${OTHER}"
    kubectl -n "${SVC_NAME}-production" wait externalsecret/probe-other --for=condition=Ready=false --timeout=60s
    kubectl -n external-secrets logs deployment/external-secrets --tail=500 | grep '"name":"probe-other"' | grep "\"namespace\":\"${SVC_NAME}-production\"" | grep -m1 -o 'PermissionDenied'
    kubectl -n "${SVC_NAME}-production" delete externalsecret probe-other
  fi
  kubectl -n "${SVC_NAME}-production" delete externalsecret probe-own
done 3< ~/platform-config/prod-services.tsv
```

Expect: per namespace, `externalsecret.external-secrets.io/probe-own condition met`; with a second service,
`probe-other condition met` for `Ready=false` and a `PermissionDenied` line from the operator's log (the event itself
only says the data could not be read); then the deletes (they remove the Secret that `probe-own` made too). If
`probe-other` synced: a binding has no condition or a wrong one; stop, and do not deploy. If `probe-own` fails with a
`NotFound`-type message, its secret has no value yet (step 8); with `PermissionDenied`, the grant of 6.3 is missing or
names another namespace.

After the first deploy, `kubectl get externalsecrets --all-namespaces` must show `SecretSynced`, `READY True` for every
one.
