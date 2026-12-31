# The OpenBao alerts

- **When:** once, after OpenBao is installed on the cluster.
- **Before you start:** [the alert address of the unseal key](openbao-unseal-key.md#1-set-the-alert-address), and the deploy repository's OpenBao runbook done.
- **How long:** about an hour and a half.
- **Who:** the owner.

Six alerts on OpenBao in the GKE cluster, from its log lines (`modules/gcp-openbao-alerts`, whose
[README](../../../modules/gcp-openbao-alerts/README.md) has the list). `bootstrap/` makes them, so only you apply them.
They mail the address of the [unseal key's alert](openbao-unseal-key.md). Apply them after OpenBao is installed on the
cluster (the deploy repository's runbook `docs/operations/openbao.md`).

Take about an hour and a half: 15 minutes of work, the rest is waiting for Google to count and to mail.

| Step | It worked when |
|---|---|
| 1 and 2. [Switch on](#1-switch-them-on), [plan and apply](#2-plan-and-apply) | the last plan says `No changes.` |
| 3. [Look at the counters](#3-check-that-each-counter-has-a-point) | each of the three has a point above zero, and no OpenBao alert of today is open |
| 4. [See the alerts fire](#4-see-the-alerts-fire) | the mail came, and the probe runs again |

## 1. Switch them on

✏️ Run from this repository's root, on an up-to-date main. `0` means that the setting is not there yet.

```bash
git pull
export PATH="${PWD}/.tools/bin:${PATH}"
grep -c openbao_alerts_enabled bootstrap/terraform.tfvars
```

Add to `bootstrap/terraform.tfvars` (git-ignored, never commit it). Set the second line only if your cluster has another
name than `apps`.

```text
openbao_alerts_enabled      = true
openbao_alerts_cluster_name = "apps"
```

## 2. Plan and apply

✏️ Run from this repository's root.

```bash
tofu -chdir=bootstrap init -input=false
tofu -chdir=bootstrap plan -input=false -out=openbao-alerts.tfplan
```

Expected: `Plan: 9 to add, 0 to change, 0 to destroy.` All nine are under `module.openbao_alerts[0]`: three log-based
metrics and six alert policies. Anything else: stop.

```bash
tofu -chdir=bootstrap apply openbao-alerts.tfplan
rm -f bootstrap/openbao-alerts.tfplan
tofu -chdir=bootstrap plan -input=false
```

Expected: the last plan says `No changes.`

**The first apply may stop at one or more of the three counter alerts.** Google needs up to ten minutes before a new
counter can be used:

```text
Error: Error creating AlertPolicy: googleapi: Error 404: Cannot find metric(s) that match type =
"logging.googleapis.com/user/openbao_probe_answered". If a metric was created recently, it could take up to 10 minutes
to become available. Please try again soon.
```

Everything else is made and stays. Wait ten minutes, then run both blocks above again. The old plan file is of no use any
more, so a new plan is needed; it says `1 to add` when one alert was missing.

**One or two mails may come within minutes of the apply:** `OpenBao audit log is silent`, `OpenBao has no new snapshot` or
`OpenBao does not answer`. The alerts count "no data yet" as silence, and a new counter has none. They close by themselves
when their first lines are counted. They also show that the mails reach you.

## 3. Check that each counter has a point

These alerts may stay quiet for a counter that never had a point. Do this once after the apply.

In the deploy repository, take a snapshot now, so that you need not wait for the next run:

```bash
make openbao-snapshot-now
```

Wait 15 minutes. Then open the Cloud console (`console.cloud.google.com`; `docs.cloud.google.com` is only the
documentation) at this page, and choose the cluster's project at the top left:

```text
https://console.cloud.google.com/monitoring/metrics-explorer
```

1. Set the time range at the top right to the last hour.
2. In row A, click "Select a metric" and search for `openbao`.
3. Choose Kubernetes Container, Logs-based metrics, then one of the three counters, and "Apply". A counter that is
   not listed has no data yet; it shows when "Active" is off.
4. Click the counter's name in row A to choose the next one.

| Counter | What the chart shows |
|---|---|
| `openbao_probe_answered` | one point of 0.017/s (one line in that minute) every 5 minutes, without a gap |
| `openbao_audit_lines` | the same points, and higher ones when something reads or logs in, a snapshot for example |
| `openbao_snapshot_uploaded` | one point for each snapshot: yours, and the scheduled ones |

The line starts at the apply: a counter counts only what is written after it was made.

A counter without a point: its filter finds nothing, and its alert protects nothing. Read the filter (Logging, Log-based
metrics), run it in the Logs explorer, and compare it with what the container writes.

Then open the alerts, in the left menu under Detect, Alerting:

```text
https://console.cloud.google.com/monitoring/alerting
```

*Expected:* six policies whose names start with `OpenBao`, next to `OpenBao unseal key changed`, all enabled, and no open alert of
these six. One that is still open 30 minutes after the apply is no start-up mail: go to [section 5](#5-when-a-mail-comes).
An open `OpenBao unseal key changed` is the one from its own test: it stays open (after 14 hours it still was). Open it and close it by hand.

## 4. See the alerts fire

Each sends a mail to the alert address; look in the spam folder too. `kc` is the `kubectl` of the deploy repository's
runbook ("Every command block"). Start only when section 3 shows no open alert, or you can't tell the test's mail from an old one.

**No answer.** ✏️ Stop the probe for up to an hour. OpenBao keeps running.

```bash
kc patch cronjob openbao-audit-probe -p '{"spec":{"suspend":true}}'
kc get cronjob openbao-audit-probe
date
```

*Expected:* `patched`, and `True` under `SUSPEND`. If it says `patched (no change)`, the probe was in that state
already: compare the word in the command (`true` stops, `false` starts).

The mail should come 35 to 45 minutes later: 30 minutes without a line, 5 more until the alert fires, and the time Google needs.

✏️ When the mail has come, or after 60 minutes, start the probe again. **Nothing else starts it again.** No mail in that
time, not even in the spam folder: the alert does not work yet, so do not rely on it.

```bash
kc patch cronjob openbao-audit-probe -p '{"spec":{"suspend":false}}'
kc get cronjob openbao-audit-probe
```

*Expected:* `patched`, and `False` under `SUSPEND`.

Seen on 2026-12-26, with the probe stopped at 07:07 and started again at 08:00: two mails, because the alert has two conditions, and one
when it closed by itself. Each may come alone; one is enough.

| Time | Mail |
|---|---|
| 07:44 | `[ALERT - Critical] OpenBao does not answer: no line in the window ...` |
| 07:50 | `[ALERT - Critical] OpenBao does not answer: no data ...` |
| 08:04 | `Alert recovered`, four minutes after the probe's first new line |

The audit log's alert may fire too, if nothing else asks OpenBao anything in that time. If apps read secrets, it stays
quiet: it can't be forced without stopping them.

**No snapshot.** ✏️ Only while nothing new is stored in OpenBao: stop the snapshot job for 14 hours, then start it again
and take a snapshot, the last line from your `deploy` checkout.

```bash
kc patch cronjob openbao-snapshot -p '{"spec":{"suspend":true}}'
```

```bash
kc patch cronjob openbao-snapshot -p '{"spec":{"suspend":false}}'
make openbao-snapshot-now
```

**Administrator login.** Every command of the deploy repository that logs in as `bao-admin` sends it, for example
`make openbao-copy-secrets`, or "Log in as the administrator" in its runbook. One mail per five minutes at most.

Seen on 2026-12-26: `[ALERT - No severity] OpenBao administrator login (information) for Kubernetes Container ...`, in the same
minute as the command. Such a mail that nobody on your side caused is serious: [section 5](#5-when-a-mail-comes).

**Unseal failed and root token.** Both are tested with a test Pod that only writes the two lines. OpenBao is not touched.
The Pod is named `openbao` so that its container has that name, and it removes itself after a minute.

✏️ Run it.

```bash
kubectl --kubeconfig "${KUBECONFIG_FILE}" --context "${KUBE_CONTEXT}" -n openbao run openbao --rm -i --restart=Never \
  --image=ghcr.io/openbao/openbao:2.7.4@sha256:6e7c059d654591ae0bc342e9d86d7f8e8c63ecc3353d1b7ea9087da302969908 \
  --override-type=strategic \
  --overrides='{"spec":{"automountServiceAccountToken":false,"securityContext":{"runAsNonRoot":true,"runAsUser":100,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"openbao","securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}' \
  --command -- sh -c 'printf "%s\n" "alert test [WARN]  failed to unseal core: alert test" "{\"type\":\"response\",\"auth\":{\"policies\":[\"root\"]}}"; sleep 60'
```

Expected: the two lines, then `pod "openbao" deleted`, and two mails.

The test also shows the limit of these alerts: whoever may create Pods in the namespace `openbao` can write such lines.

## 5. When a mail comes

| Alert | What it means and what to do (deploy repository, `docs/operations/openbao.md`) |
|---|---|
| OpenBao does not answer | sealed, down, no leader, or the audit log is blocked: `make openbao-status`, then "Status" and "Unseal problems" |
| OpenBao has no new snapshot | two runs missed: `make openbao-snapshot-now` shows why; "Snapshots" |
| OpenBao audit log is silent | the login and root alerts see nothing: read the container's log, check the cluster's logging |
| OpenBao fails to unseal | "Unseal problems"; check the key ([unseal key, section 5](openbao-unseal-key.md#5-when-the-alert-fires)) |
| OpenBao administrator login | yours: nothing to do. Not yours: find who may act as `bao-admin`; "Log in as the administrator" |
| OpenBao root token used | yours during "Break glass": nothing to do. Not yours: revoke it ("Break glass") and treat OpenBao as taken over |

To switch the alerts off, set `openbao_alerts_enabled = false`, plan (9 to destroy) and apply.
