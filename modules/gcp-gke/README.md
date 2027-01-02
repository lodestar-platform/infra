# gcp-gke

The Standard zonal GKE cluster `apps` and its autoscaled node pool `default-pool`, as two resources
(`google_container_cluster.this`, `google_container_node_pool.this`). Private nodes, the DNS-based
control-plane endpoint (external traffic allowed; the public IP endpoint is on by default and
`public_endpoint_enabled = false` turns it off), Dataplane V2, a Workload Identity pool, Gateway API
standard, Shielded nodes with Secure Boot, a release channel, a weekly Saturday/Sunday 8-hour maintenance
window, managed Prometheus plus system and workload logging, a spot node pool running as the dedicated
node service account, and labels. Binary Authorization is off until `binary_authorization_mode` is set
(phase 11).

Inputs: `project_id`, `network`, `subnetwork`, `node_service_account` (required; the default compute
account is refused), and defaults for the cluster, zone, channel, ranges, maintenance window, labels, pool
name, machine, disk, node counts and `spot`, and the security inputs below. For a regional cluster:
`node_locations`, `location_policy` (`ANY` or `BALANCED`), and `oauth_scopes`; defaults keep the zonal `apps` cluster.
`min_node_count` and `max_node_count` are per zone; `min_node_count` is also `initial_node_count` (per zone,
create-only, ignored afterwards). The maintenance window's start date must fall on a weekday listed in the recurrence. Outputs: `cluster_name`, `location`, `dns_endpoint`.

## Built to be imported

The cluster was first created by hand and both resources are meant to be imported, not created: every set
argument equals the live value, and everything else is left unset so the provider keeps what the API
reports. The cluster sets no `remove_default_node_pool`, `initial_node_count` or `node_config`, so a new cluster
is created without a default pool (this needs GKE 1.36.4-gke.1469000 or later). It still ignores `node_pool`,
`node_config`, `initial_node_count` and `remove_default_node_pool`, because the live cluster was made with
gcloud, so the pool managed by the separate resource never fights it. The pool ignores `node_count` (the autoscaler
owns it) and `initial_node_count` (create-only). `deletion_protection` is a provider-only setting.

## Security baseline (task L1.4)

All in-place changes on the live cluster, each behind a variable whose default is the hardened value:

- `rbac_binding_config`: bindings to `system:anonymous`, `system:unauthenticated` and
  `system:authenticated` are refused (`insecure_binding_system_unauthenticated_enabled` and
  `insecure_binding_system_authenticated_enabled`, both false).
- `database_encryption`: application-layer Secrets encryption with `database_encryption_key` (the
  `key_id` output of `gcp-gke-secrets-key`). Null leaves Secrets DECRYPTED.
- `security_posture_config`: mode `BASIC` (free). Enterprise is paid and refused. `vulnerability_mode` is
  left unset: GKE shut down workload vulnerability scanning (container OS scanning on July 31, 2025,
  advanced insights on June 16, 2026), so there is no free tier left to set.

`standard_node_count` above 0 adds a second pool, `standard-pool`, whose nodes are not spot and have no autoscaler. It is off by
default: [how to switch it on](../../docs/operations/setup/gke-cluster.md#521-a-normal-node-beside-the-spot-nodes).

Deferred, not in this task: the node pool's OAuth scopes (`cloud-platform`) and spot to on-demand. Both
force a new node pool, so they wait for one planned pool swap before go-live. The resource
`google_container_node_pool.this` gets a name for its role then too.
