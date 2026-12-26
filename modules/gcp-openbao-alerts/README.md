# gcp-openbao-alerts

Six alerts on OpenBao in the GKE cluster, built from its log lines only. Cloud Logging has them already: nothing is added
to the cluster. Sealed, no leader and lost metrics show as the audit probe's silence, because the probe needs an
unsealed, active, auditing OpenBao. Every filter names the cluster, the namespace `openbao` and the container. No label
is taken from a log line.

| Alert | Fires when | Container |
|---|---|---|
| OpenBao does not answer (critical) | no `it answers and audits` for 20 minutes | `probe` |
| OpenBao has no new snapshot | no `uploaded openbao/...` for 13 hours | `upload` |
| OpenBao audit log is silent | no audit response line for 20 minutes | `openbao` |
| OpenBao fails to unseal (critical) | a `[WARN] failed to unseal core` line | `openbao` |
| OpenBao administrator login (information) | a login as `bao-admin` | `openbao` |
| OpenBao root token used (critical) | an audit line with the policy `root` | `openbao` |

The first three are absence conditions on log-based counters.

**An absence alert does not fire for a counter that never had a point.** If the line never came after the apply, its
alert stays quiet. So after the apply, check that each of the three counters has a point
([the runbook, section 3](../../docs/operations/setup/openbao-alerts.md#3-check-that-each-counter-has-a-point)). A new
counter counts only lines written after it was made.

The unseal words come from OpenBao's server log. They were seen on the lab with its static key, not with Google KMS.
If OpenBao cannot reach the key at all, it may stop before that line: then the first alert is the one that fires.

**Cost:** three user-defined log-based metrics and six alert policies. No price is recorded in this repository: check the
price page of Google Cloud Observability before the apply.

Only `bootstrap/` calls this module, with `openbao_alerts_enabled = true`; only the owner applies it.

Inputs: `project_id`, `cluster_name`, `notification_channel_id` (all required). Output: `alert_policies` (names).
