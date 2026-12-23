locals {
  # The Kubernetes ServiceAccount of OpenBao, through Workload Identity Federation for GKE (no Google service account).
  openbao = "principal://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject/ns/${var.namespace}/sa/${var.service_account_name}"

  ring_name = "projects/${var.project_id}/locations/${var.region}/keyRings/${var.kms_key_ring_name}"
  key_name  = "${local.ring_name}/cryptoKeys/${var.kms_key_name}"

  # Admin activity audit entries of this key, its versions and its ring (a role on the ring reaches the key). These are always written, at no cost.
  alert_filter = <<-EOT
    protoPayload.serviceName="cloudkms.googleapis.com"
    protoPayload.methodName=("DestroyCryptoKeyVersion" OR "UpdateCryptoKeyVersion" OR "SetIamPolicy")
    protoPayload.resourceName=~"^${local.ring_name}(/cryptoKeys/${var.kms_key_name}(/.*)?)?$"
  EOT
}

# Key rings and keys can never be deleted in Cloud KMS, and losing the key means OpenBao can never be unsealed again.
resource "google_kms_key_ring" "this" {
  name     = var.kms_key_ring_name
  project  = var.project_id
  location = var.region

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_kms_crypto_key" "this" {
  name            = var.kms_key_name
  key_ring        = google_kms_key_ring.this.id
  purpose         = "ENCRYPT_DECRYPT"
  rotation_period = var.rotation_period

  # 30 days in which a version scheduled for destruction can still be restored.
  destroy_scheduled_duration = "2592000s"

  lifecycle {
    prevent_destroy = true
  }
}

# On this key only. OpenBao encrypts and decrypts with it, and reads it when it starts (viewer).
resource "google_kms_crypto_key_iam_member" "this" {
  for_each = toset(["roles/cloudkms.cryptoKeyEncrypterDecrypter", "roles/cloudkms.viewer"])

  crypto_key_id = google_kms_crypto_key.this.id
  role          = each.value
  member        = local.openbao
}

resource "google_monitoring_notification_channel" "this" {
  project      = var.project_id
  display_name = "OpenBao unseal key"
  type         = "email"

  labels = {
    email_address = var.alert_email
  }
}

resource "google_monitoring_alert_policy" "this" {
  project      = var.project_id
  display_name = "OpenBao unseal key changed"
  combiner     = "OR"

  conditions {
    display_name = "A version of the unseal key, or the IAM policy of the key or its ring, changed"

    condition_matched_log {
      filter = local.alert_filter
    }
  }

  alert_strategy {
    notification_rate_limit {
      period = "300s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      The key that unseals OpenBao (`${local.key_name}`) had a version scheduled for destruction or changed (disabled, for example), or the IAM policy of the key or its ring was set.

      If you did not do this yourself:

      1. Restore the version: `gcloud kms keys versions restore VERSION --key=${var.kms_key_name} --keyring=${var.kms_key_ring_name} --location=${var.region} --project=${var.project_id}`. A restored version is disabled: enable it with `gcloud kms keys versions enable` and the same flags.
      2. Then find who did it, in the audit log entry that fired this alert (`protoPayload.authenticationInfo.principalEmail`).
    EOT
  }

  notification_channels = [google_monitoring_notification_channel.this.id]
}
