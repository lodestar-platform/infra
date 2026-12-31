# gcp-platform-backups

The buckets for the platform's backups and the two identities that write to them. Only `bootstrap/` calls this module,
off by default; how to turn it on, restore and remove it:
[docs/operations/setup/platform-backups.md](../../docs/operations/setup/platform-backups.md).

**Velero's bucket** (`<project>-velero`): uniform access, no public access, versions on, non-current versions deleted
after 30 days, soft delete of 30 days (Velero may delete old versions, but not what is soft-deleted; that storage is
paid for), Google's default encryption, `prevent_destroy`. No retention policy or lock: Velero
can't work with one on Google's storage (the source is the platform plan, not the plugin's README).

**Bundle bucket** (`<project>-deploy-bundle`): the same access rules and `prevent_destroy`, versions on, a 30-day
retention policy that is locked only with `bundle_retention_lock_enabled`, objects deleted after 90 days.

**Velero's identity** (service account `velero`, used by one Kubernetes account through Workload Identity, no key).
The permissions are those of the plugin for Velero 1.18, v1.14.x
([README at v1.14.5](https://github.com/velero-io/velero-plugin-for-gcp/blob/v1.14.5/README.md)), in custom roles:

| Role | Bound on | Permissions |
|---|---|---|
| `veleroSnapshots` | the project | the ten `compute.*` ones for disks and snapshots |
| `veleroObjects` | Velero's bucket | `storage.objects.create`, `delete`, `get`, `list` |
| `veleroSignBlob` | the service account itself | `iam.serviceAccounts.signBlob` (signed addresses for `velero backup logs`, `download`, `describe`) |

The compute grant has no IAM condition, so it reaches every disk and snapshot of the project. **Whoever takes over
Velero can copy any disk of the project, databases and OpenBao included, also into another project,
and can delete every snapshot.** Guard the namespace `velero` like cluster-admin.

**Readers.** On both buckets `roles/storage.legacyBucketReader` and `roles/storage.legacyObjectReader` are bound to the
project's owners only, which takes away the read access Google gives the project's viewers by default.

**Bundle identity** (service account `deploy-bundle`): `deployBundleUpload` (`storage.objects.create` only) on the
bundle bucket. It can't read, list, delete or overwrite, so the upload must be one plain create request.

Inputs: `project_id` (required), `region`, `velero_namespace`, `velero_service_account_name`, `bundle_namespace`,
`bundle_service_account_name`, `bundle_retention_lock_enabled` (default `false`). Outputs: `velero_bucket`,
`bundle_bucket`, `velero_service_account`, `bundle_service_account`, `bundle_retention_locked`.
