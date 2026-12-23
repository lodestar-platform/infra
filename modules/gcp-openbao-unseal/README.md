# gcp-openbao-unseal

The Cloud KMS key that unseals OpenBao in the GKE cluster: key ring `openbao` in the cluster's region, key `unseal`
(ENCRYPT_DECRYPT, rotated every 90 days, old versions stay enabled), and on this key only,
`roles/cloudkms.cryptoKeyEncrypterDecrypter` and `roles/cloudkms.viewer` for the Kubernetes ServiceAccount `openbao`
in the namespace `openbao` (Workload Identity Federation for GKE, no Google service account).

The ring and the key carry `prevent_destroy = true`, and a version scheduled for destruction is destroyed only after
30 days. Cloud KMS never deletes a ring or a key name. An alert e-mails `alert_email` when a version of this key is
scheduled for destruction or changed, or the IAM policy of the key or its ring is set. It does not watch the IAM
policy of the project.

Only `bootstrap/` calls this module, and only the owner applies `bootstrap/`. The CI applier's
`roles/cloudkms.admin` is conditioned to the key ring `gke` (`prod-gke` in production), so CI can't grant itself the
use of this key.

Inputs: `project_id`, `project_number` (digits only), `alert_email` (all required), `region`, `kms_key_ring_name`,
`kms_key_name`, `rotation_period` (default `7776000s`), `namespace`, `service_account_name`. Outputs: `key_ring`,
`crypto_key`, `location` (names, not ids).

Apply it and answer its alert: [docs/operations/setup/openbao-unseal-key.md](../../docs/operations/setup/openbao-unseal-key.md).
