# The platform alerts

- **When:** once the platform runs on the cluster (the deploy repository's runbook `docs/operations/setup/argocd.md`), and again when a mail of these alerts comes.
- **Before you start:** this repository with its `bootstrap/terraform.tfvars`, `gcloud` logged in, and the alert address of the [unseal key's alert](openbao-unseal-key.md). Section 4 also needs a kubeconfig of the cluster.
- **How long:** not measured.
- **Who:** the owner. `bootstrap/` makes the alerts, so only you apply them.

Four alerts, and two more on the nightly copies, off unless you switch them on (`modules/gcp-platform-alerts`, whose
[README](../../../modules/gcp-platform-alerts/README.md) has the list).
They go to the same address as the OpenBao alerts. **Not tried against Google:** no step of this page was run.

| Step | It worked when |
|---|---|
| 1 and 2. [Switch on](#1-switch-them-on), [plan and apply](#2-plan-and-apply) | the last plan says `No changes.` |
| 3. [Look at the counters](#3-check-that-each-counter-has-a-point) | each counter has a point above zero |
| 4. [See the alerts fire](#4-see-the-alerts-fire) | each alert's mail came, and the jobs run again |

## 1. Switch them on

✏️ Run from this repository's root, on an up-to-date main. `0` means that the setting is not there yet.

```bash
git pull
export PATH="${PWD}/.tools/bin:${PATH}"
grep -c platform_alerts_enabled bootstrap/terraform.tfvars
```

Add to `bootstrap/terraform.tfvars` (git-ignored, never commit it). Set the second line only if your cluster has another
name than `apps`.

```text
platform_alerts_enabled      = true
platform_alerts_cluster_name = "apps"
```

The two on the nightly copies: add each line only once its job runs (the deploy repository's runbooks
`docs/operations/setup/velero.md` and `docs/operations/setup/deploy-bundle.md`).

```text
platform_alerts_velero_backup_enabled = true
platform_alerts_deploy_bundle_enabled = true
```

## 2. Plan and apply

✏️ Changes the cluster's Google Cloud project. Run from this repository's root.

```bash
tofu -chdir=bootstrap init -input=false
tofu -chdir=bootstrap plan -input=false -out=platform-alerts.tfplan
```

Expected: `Plan: 7 to add, 0 to change, 0 to destroy.` All seven are under `module.platform_alerts[0]`: three log-based
metrics and four alert policies. Each line of the nightly copies adds 2 (one metric, one policy): `11 to add` with both
from the start, `4 to add` when the four are there already. Anything else: stop.

```bash
tofu -chdir=bootstrap apply platform-alerts.tfplan
rm -f bootstrap/platform-alerts.tfplan
tofu -chdir=bootstrap plan -input=false
```

Expected: the last plan says `No changes.`

The first apply may stop with `Error 404: Cannot find metric(s) that match type` for a counter alert: Google needs up to
ten minutes before a new counter can be used. Wait, then run both blocks again. Mails of the three silence alerts may
also come within minutes of the apply, because a new counter has no data. They close by themselves.

## 3. Check that each counter has a point

A counter that never had a point may leave its alert quiet, so do this once after the apply. Wait 20 minutes, then open
Monitoring, Metrics explorer, in the Cloud console and choose the cluster's project:

```text
https://console.cloud.google.com/monitoring/metrics-explorer
```

For each of `kyverno_watch_ok`, `argocd_watch_ok` and `deletion_guard_run_ok` (Kubernetes Container, Logs-based
metrics) the chart must show a point at every run: each minute for the first, every 5 minutes for the others. A counter
without a point: run its filter (Logging, Log-based metrics) in the Logs explorer and compare it with what the job
writes. Its alert protects nothing until then.

**The nightly copies.** Look the day after the first night with the switch on; a new counter counts only lines written
after it exists. `velero_backup_ok` must have one line in the chart for **each** schedule, under the label `schedule`.
Compare with the schedules (kubeconfig and names as in section 4):

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n velero get schedules
```

A schedule without a line has no series: **its alert never fires.** Look at its backups (deploy repository,
`docs/operations/operate/velero.md`). Do the same for each new tenant. `deploy_bundle_stored` must have one point a night.

## 4. See the alerts fire

Start only when no platform alert is open. The commands reach the cluster and the project named here; set the three once. Not run.

```bash
PROJECT_ID="the-cluster-s-project"
CONFIG="${HOME}/path/to/kubeconfig"
CTX="name-of-the-context"
```

**A silent job.** ✏️ Stop one job, wait for its mail, start it again. **Nothing else starts it again.** While the
deletion guard's job is stopped, approvals do not end; while a watch is stopped, nothing is watched.

| Namespace and CronJob | Mail after about |
|---|---|
| `kyverno`, `kyverno-watch` | 15 to 25 minutes |
| `argocd`, `argocd-watch` | 30 to 40 minutes |
| `deletion-guard`, `deletion-guard` | 20 to 30 minutes |

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n kyverno patch cronjob kyverno-watch -p '{"spec":{"suspend":true}}'
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n kyverno get cronjob kyverno-watch
```

Expected: `patched`, and `True` under `SUSPEND`. If Argo CD sets it back, the test ends by itself and shows nothing.

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n kyverno patch cronjob kyverno-watch -p '{"spec":{"suspend":false}}'
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n kyverno get cronjob kyverno-watch
```

Expected: `patched`, and `False` under `SUSPEND`.

**A night without a copy.** ✏️ Each nightly alert, once, after its counter has a point. Nothing else starts these again,
and no copy is made while they are stopped. The mail comes about 25 to 26 hours after the last good line. Not tried. A
schedule: pause one, `cart-dev` here.

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n velero patch schedule cart-dev --type merge -p '{"spec":{"paused":true}}'
```

The bundle:

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n platform-backup patch cronjob deploy-bundle -p '{"spec":{"suspend":true}}'
```

After the mail, start them again, and see `false` in both:

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n velero patch schedule cart-dev --type merge -p '{"spec":{"paused":false}}'
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n platform-backup patch cronjob deploy-bundle -p '{"spec":{"suspend":false}}'
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n velero get schedule cart-dev -o jsonpath='{.spec.paused}{"\n"}'
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" -n platform-backup get cronjob deploy-bundle -o jsonpath='{.spec.suspend}{"\n"}'
```

**A changed policy.** ✏️ Add a label to a binding of the deletion guard and take it away. It changes nothing that the
binding does.

```bash
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" label validatingadmissionpolicybinding deletion-guard-protect alert-test=1
kubectl --kubeconfig "${CONFIG:?}" --context "${CTX:?}" label validatingadmissionpolicybinding deletion-guard-protect alert-test-
```

Expected: `labeled`, then `unlabeled`, and one mail within minutes. No mail: the alert does not work. Find the entry and
compare its `protoPayload.methodName` with the filter of the alert:

```bash
gcloud logging read 'logName:"cloudaudit.googleapis.com%2Factivity" AND protoPayload.methodName:"validatingadmissionpolicybindings"' --project="${PROJECT_ID:?}" --limit=2 --format='value(protoPayload.methodName,protoPayload.authenticationInfo.principalEmail)'
```

A Kyverno policy has its own form of name, `io.kyverno.policies.v1.imagevalidatingpolicies.patch`: look once after the
first change of one that the entry is there.

## 5. When a mail comes

| Alert | What to do (deploy repository) |
|---|---|
| Platform: Kyverno checks nothing | `docs/operations/operate/kyverno.md`, "The watch": the last line says `bad` or `unknown`, or there is none |
| Platform: an Application is not in order | `docs/operations/operate/argocd.md`, "The watch of the Applications". For up to an hour after a first install, a rebuild or a new project this is expected |
| Platform: old approvals are not cleaned up | `docs/operations/operate/deletion-guard.md`, "The alert when approvals stop ending": look at the job |
| Platform: a Velero schedule has no good backup | `docs/operations/operate/velero.md`, "Is last night's copy there": the mail names the schedule. A removed tenant: close it |
| Platform: no nightly bundle of deploy | `docs/operations/operate/deploy-bundle.md`, "Is last night's bundle there": look at the job |
| Platform: a policy was changed | the entry names who. Yours, or the deletion guard taking an approval back: nothing to do. Else find out how that account got the right |

## 6. Silence them, or switch them off

While the cluster is off on purpose ([pause](../operate.md#161-pause-and-resume-the-cluster-cost-control)), every
silence alert fires. Before the pause, in the Cloud console under Monitoring, Alerting, create a snooze: choose
every `Platform:` policy (and the OpenBao ones) and a time range that ends after the resume. Not tried.

To switch the alerts off, set `platform_alerts_enabled = false`, plan (7 to destroy, 2 more for each nightly
alert) and apply.

## What these alerts do not see

- **The daily workflow `platform-watch` going silent.** GitHub mails failed runs only. Once a month, in the deploy
  repository, look that the newest run is from today: `gh run list --workflow platform-watch.yml --limit 3`
- **A cluster that is off on purpose** looks like a broken one: snooze as above.
- **Kyverno's webhook failing open** while its Pods are ready. No alert counts it.
- **A line written by a Pod in the same namespace and container name.** Whoever may create Pods there can feed a counter.

**Cost:** three log-based metrics and four alert policies with seven conditions; each nightly alert adds one metric and
one policy with two conditions. Not looked up: see the
[price page](https://cloud.google.com/products/observability/pricing).
