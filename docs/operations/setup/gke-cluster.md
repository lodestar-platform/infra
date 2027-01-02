# The GKE cluster

- **When:** once, after the project, the network and the node service account.
- **Before you start:** [the project and network](gcp-foundation.md) and the env file, sourced.
- **How long:** 8 to 12 minutes to create the cluster; the rest is not measured.
- **Who:** the owner.

## 5. GKE cluster

Run from: anywhere. Goal: a private, zonal, spot-node Standard cluster, and a working `kubectl`.

### 5.1 Check that your gcloud knows every flag

🔍

```bash
for f in --enable-private-nodes --enable-dataplane-v2 --gateway-api --workload-pool \
         --enable-managed-prometheus --maintenance-window-recurrence --shielded-secure-boot \
         --cluster-secondary-range-name --enable-dns-access --spot; do
  gcloud container clusters create --help 2>/dev/null | grep -q -- "${f}" \
    && printf 'ok       %s\n' "${f}" || printf 'MISSING  %s   (update gcloud, then rerun this check)\n' "${f}"
done
```

Expect: every line starts with `ok`.

### 5.2 Create the cluster

✏️ Takes about 8 to 12 minutes and starts billing.

```bash
gcloud container clusters create "${CLUSTER}" \
  --location="${ZONE}" \
  --release-channel=stable \
  --network="${NETWORK}" --subnetwork="${SUBNET}" \
  --enable-ip-alias \
  --cluster-secondary-range-name=pods --services-secondary-range-name=services \
  --enable-private-nodes \
  --enable-dns-access \
  --enable-dataplane-v2 \
  --workload-pool="${PROJECT_ID}.svc.id.goog" \
  --gateway-api=standard \
  --service-account="${NODE_SA}" \
  --machine-type=e2-standard-2 --disk-type=pd-balanced --disk-size=50 \
  --num-nodes=2 --enable-autoscaling --min-nodes=1 --max-nodes=3 \
  --shielded-secure-boot --shielded-integrity-monitoring \
  --logging=SYSTEM,WORKLOAD --monitoring=SYSTEM --enable-managed-prometheus \
  --maintenance-window-start=2026-11-21T00:00:00Z \
  --maintenance-window-end=2026-11-21T08:00:00Z \
  --maintenance-window-recurrence='FREQ=WEEKLY;BYDAY=SA,SU' \
  --labels=cluster=apps \
  --enable-cost-allocation \
  --spot
```

What each flag is for:

| Flag | Why |
| --- | --- |
| `--location="${ZONE}"` | a **zonal** cluster: one control plane in one zone. Cheaper (the free tier covers the management fee) but the control plane is briefly unavailable during upgrades and some changes. |
| `--release-channel=stable` | Google patches and upgrades for you. The guide says `regular`; the owner chose `stable`. The channel can be changed later. |
| `--network`, `--subnetwork`, `--enable-ip-alias`, `--cluster-secondary-range-name`, `--services-secondary-range-name` | VPC-native cluster using the subnet and its two secondary ranges from section 3. Fixed at creation. |
| `--enable-private-nodes` | nodes get no public IP (they use NAT and Private Google Access). |
| `--enable-dns-access` | the **DNS-based control-plane endpoint**: reached with IAM only, no IP allowlist. CI and your laptop use it, and it keeps working if the public IP endpoint is closed later. |
| `--enable-dataplane-v2` | Cilium-based data plane: **NetworkPolicy is enforced**. Fixed at creation. |
| `--workload-pool` | turns on **Workload Identity for GKE**: Pods act as Google identities without key files. |
| `--gateway-api=standard` | the Gateway API CRDs and GKE's Gateway classes. |
| `--service-account` | nodes run as the minimal account of section 4. |
| `--machine-type`, `--disk-type`, `--disk-size` | `e2-standard-2`, balanced persistent disk, 50 GB per node. |
| `--num-nodes=2`, `--enable-autoscaling --min-nodes=1 --max-nodes=3` | start with 2 nodes; the autoscaler keeps 1 to 3. |
| `--shielded-secure-boot`, `--shielded-integrity-monitoring` | Shielded nodes. |
| `--logging`, `--monitoring`, `--enable-managed-prometheus` | system and workload logs, system metrics, Google Managed Prometheus. |
| `--maintenance-window-*` | upgrades only on Saturday and Sunday 00:00 to 08:00 UTC. GKE needs at least 48 hours of maintenance time in any 32 days, in blocks of 4 hours or more; two 8-hour days a week give 64. A shorter window fails with `Maintenance policy would go longer than 32d without 48h maintenance availability`. |
| `--labels`, `--enable-cost-allocation` | a label for cost reports, and GKE cost allocation. |
| `--spot` | **spot nodes**: about 60 to 91 percent cheaper, but Google can reclaim a node at any time. Right for dev and qa, not for production on its own. |

If the command asks for `--master-ipv4-cidr`, your gcloud still uses the older private-cluster model: add
`--master-ipv4-cidr=172.16.0.32/28` and run it again. A quota error (`CPUS`, `IN_USE_ADDRESSES`,
`SSD_TOTAL_GB`) needs a quota increase (IAM and Admin, Quotas) or smaller nodes.

🔍 Check.

```bash
gcloud container clusters describe "${CLUSTER}" --location="${ZONE}" --format="yaml(
  status, releaseChannel.channel, workloadIdentityConfig.workloadPool,
  networkConfig.datapathProvider, networkConfig.gatewayApiConfig.channel,
  controlPlaneEndpointsConfig.dnsEndpointConfig,
  nodePools[0].config.serviceAccount, nodePools[0].config.spot, nodePools[0].autoscaling)"
```

Expect: `status: RUNNING`; `channel: STABLE`; `workloadPool: <project>.svc.id.goog`;
`datapathProvider: ADVANCED_DATAPATH`; gateway channel `CHANNEL_STANDARD`; `serviceAccount: gke-nodes@...`;
`spot: true`; `autoscaling.enabled: true`; a `dnsEndpointConfig` with an `endpoint:` host name and
`allowExternalTraffic: true`.

Settings that cannot be changed on a live cluster: name, location type, network and ranges, VPC-native, Dataplane V2.
Changeable later: release channel, labels, autoscaling, machine type (through a new pool).

Now managed by OpenTofu in `envs/apps` (module `gcp-gke`, imported). Do not change by hand; change the code
and plan. `deletion_protection` is on in state (the import sets it), so a destroy of the cluster is refused.

#### 5.2.1 A normal node beside the Spot nodes

Google can take a Spot node back with 30 seconds' notice. What must not move all the time gets a node of its own kind: the pool
`standard-pool`. It is off until you switch it on, because **it costs money all the time**, about a full-price `e2-standard-2` and
its disk: look at [Google's calculator](https://cloud.google.com/products/calculator) first.

1. In `envs/apps/main.tf`, in the block `module "gke"`, add a line, and open a pull request:

   ```hcl
   standard_node_count = 1
   ```

2. Read the plan of `envs/apps` in the pull request. Expect `Plan: 1 to add, 0 to change, 0 to destroy.`, and
   `module.gke.google_container_node_pool.standard[0]` with `spot = false`.
3. Merge, then approve the run that waits for `apply-apps`. Creating the pool takes a few minutes.
4. 🔍 Look at the nodes:

   ```bash
   kubectl get nodes -L cloud.google.com/gke-spot,cloud.google.com/gke-nodepool
   ```

   Expect: one more node, `Ready`, `standard-pool`, with nothing in the column `GKE-SPOT`.

A Pod goes there by choice, never by force: a preferred node affinity for nodes **without** the label `cloud.google.com/gke-spot`.

**Way back:** take the line out again by a pull request. Its plan says `1 to destroy`, and the run on `main` stops at the policy check, as
for every destroy. Move the Pods first (`kubectl drain NODE --ignore-daemonsets --delete-emptydir-data`), then start `apply.yml` by hand with `allow_destroy`.

### 5.3 Connect `kubectl`

✏️ (writes the kubeconfig file named by `KUBECONFIG`)

```bash
source ~/gke-setup.env
gcloud container clusters get-credentials "${CLUSTER}" --location="${ZONE}" --dns-endpoint
```

`--dns-endpoint` writes a kubeconfig that uses the DNS-based endpoint, the same way CI connects. Because
`KUBECONFIG` is a separate file, your kind and minikube contexts are untouched.

🔍 Check nodes and Gateway classes.

```bash
kubectl get nodes -o wide
kubectl get gatewayclass
```

Expect: 2 nodes `Ready`, with `<none>` in the EXTERNAL-IP column (private nodes). The class list includes
`gke-l7-global-external-managed` and a few other `gke-l7-*` classes. If `kubectl` reports
`gke-gcloud-auth-plugin not found`, install the plugin (1.1); if it hangs, check `KUBECONFIG` and the node
count.

### 5.4 Prove outbound traffic and NetworkPolicy

This test pulls two public images (it proves NAT works), then shows a deny policy actually blocks traffic
(it proves Dataplane V2 enforces policies). It creates and deletes a throwaway namespace.

✏️ Create the test namespace and a web Pod.

```bash
kubectl create namespace np-test
kubectl -n np-test run web --image=nginxinc/nginx-unprivileged:stable-alpine --port=8080 --labels=app=web
kubectl -n np-test expose pod web --port=8080
kubectl -n np-test wait --for=condition=Ready pod/web --timeout=180s
```

Probe A: with no policy, a client can reach `web` (this also tests cluster DNS, since it uses the name).

✏️ (creates and removes a short-lived Pod)

```bash
kubectl -n np-test run probe-a --rm -i --restart=Never --image=busybox:1.37 -- \
  wget -qO- -T 5 http://web:8080 | grep -o '<title>.*</title>'
```

Expect: `<title>Welcome to nginx!</title>`. If `web` stays in `ImagePullBackOff`, NAT is missing or is in the
wrong region (recheck section 3).

Probe B: deny all ingress, then try again.

✏️

```bash
kubectl -n np-test apply -f - <<'EOF'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny-ingress }
spec: { podSelector: {}, policyTypes: [Ingress] }
EOF
kubectl -n np-test run probe-b --rm -i --restart=Never --image=busybox:1.37 -- \
  wget -qO- -T 5 http://web:8080
printf 'exit=%s\n' "$?"
```

Expect: the `wget` times out and `exit=` is not `0`.

**Pitfall: `bad port '8080;'`.** The guide put `; echo "exit=$?"` on the same line as the `wget`. The `;`
reached `wget` as part of the URL, and the probe failed at once with `bad port '8080;'`, which looks like a
blocked connection but is a malformed URL. The likeliest cause (added for completeness, not from the session:
the record shows only the corrected command) is zsh's `url-quote-magic` (a default of oh-my-zsh), which
backslash-escapes characters such as `;` after something that looks like a URL when you paste. A stray
backslash from another paste route gives the same result. Keep `printf 'exit=%s\n' "$?"` on its own line, as above. The result of probe B is only valid if the failure
is a timeout, not that message.

✏️ Clean up.

```bash
kubectl delete namespace np-test
```

---
