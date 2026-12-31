# gcp-platform-alerts

Four alerts on the platform in the GKE cluster. Nothing is added to the cluster: the jobs that look there write log
lines, and Cloud Logging has them already.

| Alert | Fires when | Read from |
|---|---|---|
| Platform: Kyverno checks nothing (critical) | no `kyverno-watch status=ok` for 10 minutes (one run a minute) | namespace `kyverno`, container `watch` |
| Platform: an Application is not in order | no `argocd-watch status=ok` for 25 minutes (one run in 5) | namespace `argocd`, container `watch` |
| Platform: old approvals are not cleaned up | no `deletion-guard: run ok` for 15 minutes (three runs) | namespace `deletion-guard`, container `approvals` |
| Platform: a policy was changed | a write of an admission policy, a binding or a Kyverno policy by anybody but Argo CD; at most one mail an hour | GKE's admin activity log |

The first three have the two conditions of [gcp-openbao-alerts](../gcp-openbao-alerts/README.md) on a log-based
counter, with the same limit: **a counter that never had a point may stay quiet**. Check each after the apply
([the runbook, section 3](../../docs/operations/setup/platform-alerts.md#3-check-that-each-counter-has-a-point)).

The fourth reads `protoPayload.methodName` in the audit log. Its entries have no namespace or container label, so the
filter names the cluster and the log; a Pod cannot write to that log. The form of the method names is Google's; it was
written from memory, **not looked up and not seen on a cluster**
([the runbook, section 4](../../docs/operations/setup/platform-alerts.md#4-see-the-alerts-fire) tries it).

**Not here:** Kyverno's webhook failing open (`apiserver_admission_webhook_fail_open_count`). The cluster collects no
control plane metrics, turning them on is billed by samples, and whether GKE offers this one was not checked.

**Cost:** three user-defined log-based metrics and four alert policies. Not looked up; check the
[price page](https://cloud.google.com/products/observability/pricing) before the apply.

Only `bootstrap/` calls this module, with `platform_alerts_enabled = true`; only the owner applies it.

Inputs: `project_id`, `cluster_name`, `notification_channel_id` (all required). Output: `alert_policies` (names).
