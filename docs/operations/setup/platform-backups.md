# The platform backups

Two private Cloud Storage buckets and their identities (`modules/gcp-platform-backups`, whose
[README](../../../modules/gcp-platform-backups/README.md) lists the rights). `bootstrap/` makes them, so only you apply
them. They are off until you set `platform_backups_enabled`.

| Bucket | Holds | Written by |
|---|---|---|
| `<project>-velero` | Velero's backups of the cluster's objects; disk snapshots are kept by Compute Engine | the Kubernetes account `velero` in the namespace `velero` |
| `<project>-deploy-bundle` | a nightly Git bundle of the `deploy` repository | the account `deploy-bundle` in the namespace `platform-backup`, which may create objects and nothing else |

The Kubernetes accounts and their jobs do not exist yet. Until then nothing writes to the buckets.

**Who can read them.** Project owners and editors. Google also gives a new bucket's read roles to the project's viewers
by default, and the CI planner is a viewer. Velero's backups can hold Secrets: decide before the first backup whether
that is acceptable.

| Step | It worked when |
|---|---|
| 1 and 2. [Switch on](#1-switch-them-on), [plan and apply](#2-plan-and-apply) | the last plan says `No changes.` |
| 3. [Lock the retention](#3-lock-the-retention-your-decision) | only if you decide to |

## 1. Switch them on

The compute, IAM and IAM credentials APIs must be on already: `envs/apps` enables them.

✏️ Run from this repository's root, on an up-to-date main. `0` means that the setting is not there yet.

```bash
git pull
export PATH="${PWD}/.tools/bin:${PATH}"
grep -c platform_backups bootstrap/terraform.tfvars
```

Add to `bootstrap/terraform.tfvars` (git-ignored, never commit it):

```text
platform_backups_enabled = true
```

If Velero's Kubernetes account has another name than `velero`, set `platform_backups_velero_service_account_name` too.

## 2. Plan and apply

✏️ Run from this repository's root.

```bash
tofu -chdir=bootstrap init -input=false
tofu -chdir=bootstrap plan -input=false -out=platform-backups.tfplan
```

Expected: `Plan: 14 to add, 0 to change, 0 to destroy.` All 14 are under `module.platform_backups[0]`: two buckets, two
service accounts, four custom roles and six grants. The output `platform_backups` is new and sensitive. Anything else:
stop.

```bash
tofu -chdir=bootstrap apply platform-backups.tfplan
rm -f bootstrap/platform-backups.tfplan
tofu -chdir=bootstrap plan -input=false
```

Expected: the last plan says `No changes.`

The bundle bucket has versions and a retention policy. If Google refuses that pair when it creates the bucket, stop and
change the module: no mock test can show it.

The names and addresses that `deploy` needs as private inputs. They are printed to your terminal: do not paste them into
an issue or a pull request.

```bash
tofu -chdir=bootstrap output -json platform_backups
```

## 3. Lock the retention, your decision

The bundle bucket keeps every object for 30 days. Unlocked, an owner of the project can shorten or remove that.
**Locked, nobody ever can**, not you and not Google support: the bucket can only be deleted once each object in it is 30
days old.

To lock it, add the line below, then plan and apply as in section 2. Expected: `Plan: 0 to add, 1 to change, 0 to
destroy.` on `module.platform_backups[0].google_storage_bucket.bundle`, with `is_locked` going to `true`.

```text
platform_backups_bundle_lock_enabled = true
```

## 4. Restore from them

Velero reads its own bucket with its own identity; its runbook is in the `deploy` repository. For the bundle, you read
with your own login: the job's account cannot.

```bash
BUCKET="$(tofu -chdir=bootstrap output -json platform_backups | jq -r .bundle_bucket)"
gcloud storage ls -l "gs://${BUCKET}/"
```

Copy the newest one and clone from it:

```bash
OBJECT="paste-the-object-name-here"
gcloud storage cp "gs://${BUCKET}/${OBJECT}" deploy.bundle
git clone deploy.bundle deploy-restored
```

## 5. What they cost

Per month: stored GiB times the region's storage price, plus operations; disk snapshots are billed per stored GiB.
Prices: <https://cloud.google.com/storage/pricing> and <https://cloud.google.com/compute/disks-image-pricing>.

| What | Stored size, roughly |
|---|---|
| Velero's bucket | size of one backup times the backups Velero keeps, plus what was deleted in the last 30 days (old versions) and in the soft delete window |
| Bundle bucket | size of one bundle times 90 nights, plus the soft delete window |
| Disk snapshots | the used blocks of the disks, then only what changed |

## 6. Take them away again

Both buckets carry `prevent_destroy`, so switching off alone makes the plan fail. That is on purpose.

1. Stop Velero and the nightly job, and delete Velero's backups with Velero, so that its disk snapshots go too.
2. In a pull request, remove both `prevent_destroy` lines from `modules/gcp-platform-backups/main.tf`.
3. Empty the buckets. An unlocked retention must go first. A locked one can't: wait until the last object is 30 days old.

```bash
VELERO_BUCKET="$(tofu -chdir=bootstrap output -json platform_backups | jq -r .velero_bucket)"
BUCKET="$(tofu -chdir=bootstrap output -json platform_backups | jq -r .bundle_bucket)"
gcloud storage buckets update "gs://${BUCKET}" --clear-retention-period
gcloud storage rm --recursive --all-versions "gs://${VELERO_BUCKET}/**"
gcloud storage rm --recursive --all-versions "gs://${BUCKET}/**"
```

4. Set `platform_backups_enabled = false`, plan (14 to destroy) and apply. A locked bucket refuses a change to its
   lock setting, so leave `platform_backups_bundle_lock_enabled` as it is.

Google keeps the name of a deleted custom role reserved for some weeks. Switching on again in that time needs the role
undeleted (`gcloud iam roles undelete`) and imported.
