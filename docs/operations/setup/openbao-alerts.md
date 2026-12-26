# The OpenBao alerts

Six alerts on OpenBao in the GKE cluster, from its log lines (`modules/gcp-openbao-alerts`, whose
[README](../../../modules/gcp-openbao-alerts/README.md) has the list). `bootstrap/` makes them, so only you apply them.
They mail the address of the [unseal key's alert](openbao-unseal-key.md). Apply them after OpenBao is installed on the
cluster (the deploy repository's runbook `docs/operations/openbao.md`).

## 1. Switch them on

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

Expected: the last plan says `No changes.` If an alert policy fails because it cannot find its metric, wait ten minutes
and plan and apply again.

## 3. Check that each counter has a point

These alerts may stay quiet for a counter that never had a point. Do this once after the apply.

In the deploy repository, take a snapshot now, so that you need not wait for the next run:

```bash
make openbao-snapshot-now
```

Wait 15 minutes. Then, in the Cloud console, Monitoring, Metrics explorer, open each metric and see at least one point:

- `logging.googleapis.com/user/openbao_probe_answered`
- `logging.googleapis.com/user/openbao_snapshot_uploaded`
- `logging.googleapis.com/user/openbao_audit_lines`

A metric without a point: its filter finds nothing, and its alert protects nothing. Read the metric's filter
(Logging, Log-based metrics), run it in the Logs explorer, and compare it with what the container writes.

## 4. See the alerts fire

Each sends a mail to the alert address; look in the spam folder too. `kc` is the `kubectl` of the deploy repository's
runbook.

**No answer.** ✏️ Stop the probe for up to an hour. OpenBao keeps running.

```bash
kc patch cronjob openbao-audit-probe -p '{"spec":{"suspend":true}}'
```

✏️ When the mail has come, or after 60 minutes, start it again. Nothing else starts it again. No mail in that time, not
even in the spam folder: the alert does not work yet, so do not rely on it.

```bash
kc patch cronjob openbao-audit-probe -p '{"spec":{"suspend":false}}'
```

The audit log's alert may fire too, if nothing else asks OpenBao anything in that time. If apps read secrets, it stays
quiet: it can't be forced without stopping them.

**No snapshot.** ✏️ Only while nothing new is stored in OpenBao: stop the snapshot job for 14 hours, then start it again
and take a snapshot.

```bash
kc patch cronjob openbao-snapshot -p '{"spec":{"suspend":true}}'
```

```bash
kc patch cronjob openbao-snapshot -p '{"spec":{"suspend":false}}'
make openbao-snapshot-now
```

**Administrator login.** In the deploy repository, log in as the administrator (its runbook, "Log in as the
administrator"). One mail per five minutes.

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
