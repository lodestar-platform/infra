# Cluster bootstrap and secrets

- **When:** once the cluster exists, and again for a new environment or a new secret.
- **Before you start:** a clone of the template repository, your admin kubeconfig and the env file.
- **How long:** not measured.
- **Who:** the owner.

## 7. Cluster bootstrap

Run from: the template repository root, with your admin kubeconfig. Goal: the namespaces (restricted Pod
Security, a quota and a limit range) and the deployer RBAC for every environment.

Concept: the chart creates no namespaces and the deploy passes no `--create-namespace`. A cluster admin
renders and applies the bootstrap once per environment. The deployer's Kubernetes user name is its service
account's e-mail; the bootstrap binds a Role to that name in each of the environment's namespaces.

**Choose `SERVICE_NAME` first** (a template bug, open at the time of writing): the chart names a CronJob
`<fullname>-pg-backup-verify`, and the API refuses CronJob names over 52 characters. With a release name that
does not contain the chart's name, `fullname` is `<release>-<chart>`, which makes a long release name fail the
dev and qa deploys with the in-cluster database. Use a short name, or the chart's own name. The owner first
rendered with a longer name, hit this, deleted the empty namespaces and re-rendered (7.5).

### 7.1 Render the bootstrap for each environment

✏️ (writes files in `~/platform-config`), in your template repository. The `PATH` line puts the repository's pinned helm, yq and kubectl first.

```bash
source ~/gke-setup.env
export PATH="${PWD}/.tools/bin:${PATH}"
export SERVICE_NAME="your-service-name"
mkdir -p ~/platform-config && chmod 700 ~/platform-config

for env in dev qa production; do
  printf 'deployer:\n  name: gh-deployer-%s@%s.iam.gserviceaccount.com\n' "${env}" "${PROJECT_ID}" \
    > ~/platform-config/bootstrap-values-${env}.yaml
  scripts/k8s-bootstrap.sh "${env}" --release "${SERVICE_NAME}" \
    --values ~/platform-config/bootstrap-values-${env}.yaml > ~/platform-config/bootstrap-${env}.yaml
done

grep -hE '^kind:' ~/platform-config/bootstrap-*.yaml | sort | uniq -c
```

Expect: counts of each kind (Namespace, ResourceQuota, LimitRange, Role, RoleBinding, ...). Why the values
files live outside the repository: they hold your project ID in the deployer's e-mail, and the template is
public. `k8s-bootstrap.sh` only prints YAML; it never contacts the cluster.

### 7.2 Namespaces first, then a server dry run

**Pitfall: `NotFound` on a dry run.** `kubectl apply --dry-run=server` creates nothing, so objects in a
namespace that does not exist yet are refused with `NotFound`. Create the namespaces first, then dry-run.

✏️ Apply only the Namespace documents, then dry-run everything.

```bash
for env in dev qa production; do
  yq 'select(.kind == "Namespace")' ~/platform-config/bootstrap-${env}.yaml | kubectl apply -f -
done

for env in dev qa production; do kubectl apply --dry-run=server -f ~/platform-config/bootstrap-${env}.yaml; done
```

Expect: `namespace/... created` (or `unchanged`), then every dry-run line ends `(server dry run)` with no error.

### 7.3 Apply

✏️

```bash
for env in dev qa production; do kubectl apply -f ~/platform-config/bootstrap-${env}.yaml; done
```

Expect: objects `created` (or `configured` when you rerun it, which is safe).

### 7.4 Check the deployer's rights

🔍

```bash
for env in dev qa production; do
  printf '%s: %s %s\n' "${env}" \
    "$(kubectl auth can-i create deployments -n "${SERVICE_NAME}-${env}" --as="gh-deployer-${env}@${PROJECT_ID}.iam.gserviceaccount.com")" \
    "$(kubectl auth can-i create resourcequotas -n "${SERVICE_NAME}-${env}" --as="gh-deployer-${env}@${PROJECT_ID}.iam.gserviceaccount.com")"
done
kubectl get namespaces | grep "${SERVICE_NAME}"
```

Expect: `yes no` three times (it may deploy, but not change quotas), and five namespaces:
`<name>-dev`, `<name>-dev-db`, `<name>-qa`, `<name>-qa-db`, `<name>-production`.

### 7.5 If you used the wrong service name

✏️ Destructive: deletes the namespaces and everything in them. Do it only while they are empty.

```bash
kubectl delete namespace "${SERVICE_NAME}-dev" "${SERVICE_NAME}-dev-db" \
  "${SERVICE_NAME}-qa" "${SERVICE_NAME}-qa-db" "${SERVICE_NAME}-production"
```

(Use the *old* name for `SERVICE_NAME` in that command.) Then set the new `SERVICE_NAME` and redo 7.1 to 7.4;
the deployer values files in `~/platform-config` do not change. Not managed by OpenTofu: the bootstrap is
rendered and applied by hand.


---

## 8. Secrets

Run from: the template repository root, env file sourced. Goal: the External Secrets Operator (ESO) reads
each environment's secrets from Secret Manager, and an environment can read only its own.

Concepts: **External Secrets Operator** copies values from an external store (here Google Secret Manager)
into Kubernetes Secrets. Each namespace has its own `SecretStore` that uses the namespace's own
`external-secrets` Kubernetes service account as a Google IAM principal, so there is no Google service
account and no key. IAM grants that principal `secretmanager.secretAccessor` under a **conditional IAM**
binding: the grant applies only to secret names that start with a given prefix. A dev `ExternalSecret` that
asks for a production secret is refused by Google.

### 8.1 Install the operator from the pinned chart

✏️ Installs Helm 4 and the chart into `.tools`, then installs the operator into namespace `external-secrets`.

```bash
scripts/tools.sh install helm4 external-secrets-chart
ESO_VERSION="$(awk -F'\t' '$1 == "external-secrets-chart" {print $2}' tools/pins.tsv)"
.tools/bin/helm upgrade --install external-secrets ".tools/opt/external-secrets-chart-${ESO_VERSION}/external-secrets" \
  --server-side=true --force-conflicts \
  --namespace external-secrets --create-namespace \
  -f deploy/external-secrets/external-secrets-values.yaml --wait --timeout 5m
```

Expect: `STATUS: deployed`. The values pin the images by digest and turn the cluster-wide store controller
off. To upgrade later, run the same lines after the pin moves.

🔍 Check.

```bash
.tools/bin/helm -n external-secrets list --output json | jq -r '.[0].chart'
kubectl -n external-secrets get deployments
kubectl get crd secretstores.external-secrets.io externalsecrets.external-secrets.io
```

Expect: `external-secrets-<the pinned version>`; three deployments (`external-secrets`,
`external-secrets-cert-controller`, `external-secrets-webhook`) each `1/1`; both CRDs listed. Not managed by
OpenTofu: the Helm release is installed by hand.

### 8.2 The Secret Manager API and one conditional grant per namespace

✏️ Enable the API and write the grants. `grant` takes the namespace and the secret-name prefix it may read. The principal names a *namespace and service account* in the
project's one Workload Identity pool (`<PROJECT_ID>.svc.id.goog`), which every cluster in the project shares.

```bash
source ~/gke-setup.env
export SERVICE_NAME="your-service-name"
printf 'export SERVICE_NAME="%s"\n' "${SERVICE_NAME}" >> ~/gke-setup.env
gcloud services enable secretmanager.googleapis.com

pool="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${PROJECT_ID}.svc.id.goog"
grant() {
  gcloud projects add-iam-policy-binding "${PROJECT_ID}" --role=roles/secretmanager.secretAccessor \
    --member="principal://iam.googleapis.com/${pool}/subject/ns/${1}/sa/external-secrets" \
    --condition="expression=resource.name.startsWith(\"projects/${PROJECT_NUMBER}/secrets/${2}\"),title=eso-${1}" \
    --format=none
}
for env in dev qa production; do grant "${SERVICE_NAME}-${env}" "${SERVICE_NAME}-${env}-"; done
for env in dev qa; do grant "${SERVICE_NAME}-${env}-db" "${SERVICE_NAME}-${env}-db-password"; done
```

Expect: no JSON output (`--format=none`), though gcloud still prints `Updated IAM policy for project [...]` to
stderr for each grant. The app namespaces read `<service>-<env>-*`; the database namespaces (dev
and qa) read only `<service>-<env>-db-password`. Because the grant names a namespace, a namespace of the same
name in another cluster of the same project gets the same access: keep to one cluster per project for this
design.

🔍 Check: five bindings, each with a title and a condition.

```bash
gcloud projects get-iam-policy "${PROJECT_ID}" --flatten=bindings \
  --filter='bindings.role=roles/secretmanager.secretAccessor' \
  --format='table(bindings.condition.title,bindings.condition.expression)'
```

Expect: `eso-<service>-dev`, `-qa`, `-production`, `-dev-db`, `-qa-db`, each with a `startsWith(...)`
expression and no row without a condition.

Now managed by OpenTofu in `envs/apps` (module `gcp-secrets`: the five conditional bindings, imported). Do
not change by hand. The Secret Manager API itself is one of the nine managed APIs.

### 8.3 A store in each namespace

✏️ The same manifest in all five namespaces: a service account `external-secrets` and a `SecretStore`
`secret-manager`.

```bash
for ns in "${SERVICE_NAME}-dev" "${SERVICE_NAME}-dev-db" "${SERVICE_NAME}-qa" "${SERVICE_NAME}-qa-db" "${SERVICE_NAME}-production"; do
  kubectl apply -n "${ns}" -f deploy/external-secrets/secretstore-secret-manager.yaml
done
```

🔍 Check.

```bash
kubectl get secretstores --all-namespaces
for ns in dev dev-db qa qa-db production; do
  as="gh-deployer-${ns%-db}@${PROJECT_ID}.iam.gserviceaccount.com"
  printf '%s: %s %s\n' "${ns}" \
    "$(kubectl auth can-i create externalsecrets.external-secrets.io -n "${SERVICE_NAME}-${ns}" --as="${as}")" \
    "$(kubectl auth can-i create secretstores.external-secrets.io -n "${SERVICE_NAME}-${ns}" --as="${as}")"
done
```

Expect: `secret-manager` in five namespaces, `STATUS Valid`, `READY True`; and `yes no` five times (the deployer
may create `ExternalSecret`s but never a store). A first run can show the store not ready until the operator's
webhook is up; run the apply again after a minute. A `no` where `yes` is expected means the bootstrap of
section 7 predates the External Secrets rights: rerun it. Not managed by OpenTofu: the stores are applied by
hand.

### 8.4 Create the secrets without showing them 🔐

The value reaches `gcloud` on standard input (`--data-file=-`), so it is never on a command line, in shell
history or on the screen. Passwords are generated with `openssl rand -hex 24` (URL-safe, so they work inside
a database URL). The dev and qa database user name is not secret: it is the chart's `postgresql.auth.user`
(`app` unless you changed it).

✏️ 🔐 Creates seven secrets. `mk` takes the secret name as its argument and reads the value from standard input; it never shows it.

```bash
cd ~/path/to/the/template/repository
source ~/gke-setup.env

mk() {
  gcloud secrets create "${1}" --replication-policy=user-managed \
    --locations="${REGION}" --data-file=- --format=none
}
for env in dev qa; do
  printf '%s' app                    | mk "${SERVICE_NAME}-${env}-db-user"
  openssl rand -hex 24 | tr -d '\n'  | mk "${SERVICE_NAME}-${env}-db-password"
  openssl rand -hex 24 | tr -d '\n'  | mk "${SERVICE_NAME}-${env}-stats-pass"
done
openssl rand -hex 24 | tr -d '\n'    | mk "${SERVICE_NAME}-production-stats-pass"
```

Why `tr -d '\n'` and `printf '%s'`: a trailing newline would become part of the value. Production's `db-user`
and `db-password` come with the managed database (Cloud SQL) and are created when it exists. `user-managed`
replication with `--locations` keeps the secret in one region.

🔍 Check: seven names, no value printed.

```bash
gcloud secrets list --filter="name~/secrets/${SERVICE_NAME}-" --format='value(name.basename())' | sort
```

Not managed by OpenTofu: the *values*. OpenTofu manages only the secret containers (names, replication),
imported; no secret value ever goes through it, and a test in `make test` fails if a
`google_secret_manager_secret_version` appears in the code.

### 8.5 Prove that dev cannot read production 🔐

One `ExternalSecret` in the dev namespace reads a dev secret; another asks for a production secret that
exists (`production-stats-pass`; the guide's `production-db-user` does not exist yet, which would not prove a
permission denial).

✏️ Creates two `ExternalSecret`s, then deletes them. `probe` takes the name and the remote key as arguments.

```bash
probe() {
kubectl -n "${SERVICE_NAME}-dev" apply -f - <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: ${1}
spec:
  secretStoreRef: {name: secret-manager, kind: SecretStore}
  refreshInterval: 1h
  target: {name: ${1}}
  data:
    - secretKey: value
      remoteRef: {key: ${2}}
EOF
}
probe probe-own "${SERVICE_NAME}-dev-db-user"
probe probe-production "${SERVICE_NAME}-production-stats-pass"

kubectl -n "${SERVICE_NAME}-dev" wait externalsecret/probe-own --for=condition=Ready --timeout=60s
kubectl -n "${SERVICE_NAME}-dev" wait externalsecret/probe-production --for=condition=Ready=false --timeout=60s
kubectl -n "${SERVICE_NAME}-dev" get externalsecrets probe-own probe-production
kubectl -n external-secrets logs deployment/external-secrets --tail=500 \
  | grep '"name":"probe-production"' | grep -m1 -o 'PermissionDenied'

kubectl -n "${SERVICE_NAME}-dev" delete externalsecret probe-own probe-production
```

Expect: `probe-own` shows `SecretSynced`, `READY True`; `probe-production` shows `SecretSyncedError`,
`READY False`, and the operator log prints `PermissionDenied` (the event itself only says the data could not
be read). The `delete` removes both and the Secret that `probe-own` made. If `probe-production` synced, a
binding of 8.2 has no condition or a wrong one: fix it before any deploy.

After the first deploy: `kubectl get externalsecrets --all-namespaces` must show `SecretSynced`, `READY True`
for every one. `SecretSyncedError` there means a secret does not exist yet (8.4) or a namespace lacks its
binding (8.2): `kubectl -n <ns> describe externalsecret <name>` names it.

### 8.6 The Cloudflare tunnel token (`cloudflared` namespace)

The container `cloudflared-tunnel-token` and the one conditional `secretAccessor` grant for the `external-secrets`
service account of namespace `cloudflared` (title `eso-cloudflared`, limited to that secret) are managed by
OpenTofu in `envs/apps` (module `gcp-platform-secret`). Do not create or change them by hand: that would show
as drift. The value never goes through OpenTofu.

1. Plan with your usual variables file. Expect `Plan: 2 to add, 0 to change, 0 to destroy.` (the secret and
   the grant, nothing else).
2. Apply that saved plan.
3. Plan again. Expect `No changes.`
4. Later, after creating the tunnel in Cloudflare, add the token without echoing it:

`PROJECT_ID` comes from the env file: run `source ~/gke-setup.env` first.

```
read -rs TOKEN
printf '%s' "${TOKEN}" | gcloud secrets versions add cloudflared-tunnel-token --project "${PROJECT_ID}" --data-file=-
unset TOKEN
```

5. Rotation: add a new version the same way, then restart the connector:

```
kubectl -n cloudflared rollout restart deployment/cloudflared
```

The output `CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID` gives the secret id for the guide.


### 8.7 Rotations

All of these are (owner) steps: a person with the rights, never CI. Run the blocks from this repository's root.
Secret values are read with `read -rs` or from a file and are never typed on a command line.

#### Rotate a secret version (every Secret Manager secret in the code)

OpenTofu manages only the containers; each rotation adds a new version by hand. The name is `<service>-<env>-<key>` for
the application secrets (`<service>` is `SERVICE_NAME`, `<env>` is `dev`, `qa` or `production`, `<key>` is `db-user`,
`db-password` or `stats-pass`; production has only `stats-pass`), `cloudflared-tunnel-token` for the tunnel, and
`lodestar-github-app-id` and `lodestar-github-key` for the read-only GitHub App (below).

| Secret | Value | Then |
| --- | --- | --- |
| `<service>-<env>-stats-pass` | a new `openssl rand -hex 24` | restart the workload that reads it |
| `<service>-<env>-db-password` (dev, qa) | a new `openssl rand -hex 24` | change the database user's password to the same value in the same window, then restart the workload |
| `<service>-<env>-db-user` | rarely changed | restart the workload |
| `cloudflared-tunnel-token` | the new token from Cloudflare | `kubectl -n cloudflared rollout restart deployment/cloudflared` |
| `lodestar-github-app-id`, `lodestar-github-key` | see "The GitHub App private key" | none: the next plan reads the latest version |

✏️ 🔐 Add a version. `<secret>` is the name from the table.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
source ~/gke-setup.env
openssl rand -hex 24 | tr -d '\n' | gcloud secrets versions add "<secret>" --project "${PROJECT_ID}" --data-file=-
```

Expected: `Created version [N] of the secret [<secret>]`. For a value you hold (the tunnel token), use
`read -rs TOKEN`, `printf '%s' "${TOKEN}" | gcloud secrets versions add ...`, then `unset TOKEN`, as in 8.6.

🔍 Check that the new version is the latest and the workload takes it.

```bash
gcloud secrets versions list "<secret>" --project "${PROJECT_ID}" --limit 3
kubectl get externalsecrets --all-namespaces
```

Expected: the new version `enabled`; every ExternalSecret `SecretSynced`, `READY True` (the operator re-reads on its
`refreshInterval`, 1 hour in 8.5). A pod reads its Secret at start, so restart the workload after the sync:
`kubectl -n <namespace> rollout restart deployment/<name>`.

✏️ Disable, then later destroy, the old version, once nothing reads it. Disable is reversible; destroy is not.

```bash
gcloud secrets versions disable "<old-version>" --secret="<secret>" --project "${PROJECT_ID}"
gcloud secrets versions destroy "<old-version>" --secret="<secret>" --project "${PROJECT_ID}"
```

Expected: the old version shows `disabled`, then `destroyed`.

#### The GitHub App private key

The read-only App's key is read by the plan and drift workflows from the Secret Manager secret
`lodestar-github-key` (its ID is in `lodestar-github-app-id`); nothing about the App is in GitHub secrets. Both
secrets are containers created by `bootstrap/github-app.tf`.

1. (owner) In GitHub, open the organization's Settings, Developer settings, GitHub Apps, the read-only App, and under
   "Private keys" click **Generate a private key**. A `.pem` file downloads. This is a dashboard click: there is no
   command for it here.
2. ✏️ 🔐 (owner) Store it as a new version, then delete the file.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
source ~/gke-setup.env
gcloud secrets versions add lodestar-github-key --project "${PROJECT_ID}" --data-file="<path-to-the-downloaded-file>.pem"
shred -u "<path-to-the-downloaded-file>.pem"
```

Expected: `Created version [N] of the secret [lodestar-github-key]`, and the file is gone.

3. 🔍 Prove it works: run the plan workflow by hand ([operate.md, manual actions](../operate.md#manual-actions)) and
   check that the `plan-github` job is green.
4. (owner) Back in the App's settings, **Delete** the old key (the list shows each key by its last characters and
   date). Then disable the previous Secret Manager version as above.

Expected: the job reads the new key; with the old key deleted, only the new one works. If step 3 fails, restore the old
version (`gcloud secrets versions enable <old-version> --secret=lodestar-github-key ...`) and do not delete the old key.

#### The `lodestar-github-apply` token

The owner's fine-grained token for `make github-apply` is not rotated on a schedule: it is regenerated for each apply
(**Regenerate token**, with a 1-day expiry) and unset afterwards. The steps are in
[github-apply-token.md](github-apply-token.md). An expired token cannot be used; never keep it in a file.

#### The KMS keys

The state keys (`modules/gcp-state-backend`, set by `kms_rotation_period` in the bootstrap roots) and the GKE
secrets keys (`modules/gcp-gke-secrets-key`, `rotation_period`) rotate automatically every `7776000s`
(90 days) by default. Rotation adds a new primary version; old versions stay enabled and still decrypt
what they encrypted, so nothing has to be re-encrypted by hand.

🔍 See the versions and which is primary.

```bash
gcloud kms keys describe "<key>" --keyring="<key-ring>" --location="<region>" --project="<project-id>" --format='value(primary.name,rotationPeriod,nextRotationTime)'
gcloud kms keys versions list --key="<key>" --keyring="<key-ring>" --location="<region>" --project="<project-id>"
```

Expected: the primary version's name, the period and the next rotation time; one `ENABLED` line per version.

✏️ (owner) Rotate now, outside the schedule: create a version and make it primary.

```bash
gcloud kms keys versions create --key="<key>" --keyring="<key-ring>" --location="<region>" --project="<project-id>" --primary
```

Expected: a new version `ENABLED`, the key's primary. The next state write re-encrypts under it; the plan after
shows `No changes`. Never destroy an old version of the state key while any state object still depends on it
([teardown.md](../teardown.md#6-what-cannot-be-deleted-and-the-protections-you-lift)).
