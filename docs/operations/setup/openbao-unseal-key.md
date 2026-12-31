# The OpenBao unseal key

- **When:** once, before OpenBao is installed.
- **Before you start:** this repository's `bootstrap/` applied once, and your own `gcloud` login.
- **How long:** not measured.
- **Who:** the owner.

OpenBao keeps its data encrypted and opens it at start with a Cloud KMS key: key ring `openbao`, key `unseal`, in the
cluster's region. `bootstrap/` makes it (`modules/gcp-openbao-unseal`), so only you apply it, never CI.

**A key ring and a key can never be deleted.** Once applied, the names `openbao` and `unseal` stay in the project.
**Without the key's versions OpenBao can't be unsealed again, and its data is lost.**

## 1. Set the alert address

Add one line to `bootstrap/terraform.tfvars` (git-ignored, never commit it), with the address the alert should reach:

```text
openbao_alert_email = "your-alert-address"
```

## 2. Plan and apply

✏️ Run from this repository's root.

```bash
tofu -chdir=bootstrap init -input=false
tofu -chdir=bootstrap plan -input=false -out=openbao.tfplan
```

Expected: `Plan: 8 to add, 0 to change, 0 to destroy.` The eight are the `monitoring` and `logging` APIs, and under
`module.openbao_unseal` the key ring, the key, two IAM members on the key, the notification channel and the alert
policy. Anything else: stop.

```bash
tofu -chdir=bootstrap apply openbao.tfplan
rm -f bootstrap/openbao.tfplan
tofu -chdir=bootstrap plan -input=false
```

Expected: the last plan says `No changes.` If the channel or the alert fails because an API was just enabled, wait a few
minutes and plan again.

## 3. Check

🔍 Use the region of `bootstrap/` (default `europe-west1`).

```bash
source ~/gke-setup.env
gcloud kms keys describe unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}" \
  --format='yaml(purpose,rotationPeriod,destroyScheduledDuration)'
gcloud kms keys get-iam-policy unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
```

Expected: `ENCRYPT_DECRYPT`, `7776000s`, `2592000s`; two bindings, `roles/cloudkms.cryptoKeyEncrypterDecrypter` and
`roles/cloudkms.viewer`, each with the one member that ends in `subject/ns/openbao/sa/openbao`. In the Cloud console,
Monitoring, Alerting, the policy `OpenBao unseal key changed` is enabled.

## 4. See the alert fire once

Do this once, before OpenBao uses the key. Later, a disabled key keeps every OpenBao Pod that restarts sealed. Disabling
a version loses nothing: it can be enabled again at any time.

```bash
source ~/gke-setup.env
gcloud kms keys versions list --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
```

Expected: version `1`, `ENABLED`.

✏️ Switch it off, wait a minute, and switch it on again.

```bash
gcloud kms keys versions disable 1 --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
sleep 60
gcloud kms keys versions enable 1 --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
gcloud kms keys versions list --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
```

Expected: `state: DISABLED` after the first command, and `ENABLED` in the last list. Don't leave before it says `ENABLED`.

The mail comes within a few minutes, from Google Cloud Alerting. Its subject starts with
`[ALERT - No severity] OpenBao unseal key changed for Cloud KMS CryptoKeyVersion`, and it says `Log alert fired`. Look in
the spam folder too. The policy sends at most one mail in five minutes, so the two changes give one mail.

Seen on 2026-12-25: the mail came in the same minute as the start time that it names. If none comes within 15 minutes, look
for the change with the `gcloud logging read` command of section 5. If it is there, check the policy and the address of
its notification channel (Monitoring, Alerting).

The alert stays open afterwards (14 hours later it still was). Close it in the console: Monitoring, Alerting, click the alert,
close it. Then an open one always means a new change.

## 5. When the alert fires

It fires when a version of the key is scheduled for destruction or changed (disabled, for example), or the IAM
policy of the key or its ring is set. A role given on the whole project doesn't fire it. A change you made yourself, or your own apply that changes the key's bindings, needs nothing more.
Otherwise restore the version first, then find who did it. A version scheduled for destruction can be restored for
30 days; after that it is gone.

```bash
source ~/gke-setup.env
gcloud kms keys versions list --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
```

✏️ Restore the version that is `DESTROY_SCHEDULED`, then enable it (a restored version is `DISABLED`). For a version
that was only disabled, run the `enable` command alone.

```bash
VERSION="paste-the-version-number-here"
gcloud kms keys versions restore "${VERSION}" --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
gcloud kms keys versions enable "${VERSION}" --key=unseal --keyring=openbao --location="${REGION}" --project="${PROJECT_ID}"
```

🔍 Who did it, and whether the IAM policy changed:

```bash
gcloud logging read 'protoPayload.serviceName="cloudkms.googleapis.com" AND protoPayload.resourceName:"keyRings/openbao"' \
  --project="${PROJECT_ID}" --freshness=7d \
  --format='table(timestamp,protoPayload.methodName,protoPayload.authenticationInfo.principalEmail)'
```

For a binding you did not make, a plan of `bootstrap/` shows only missing members, not added ones: read the policy
(section 3; for the ring: `gcloud kms keyrings get-iam-policy`) and remove the extra binding with
`gcloud kms keys remove-iam-policy-binding`, or `gcloud kms keyrings remove-iam-policy-binding`.
