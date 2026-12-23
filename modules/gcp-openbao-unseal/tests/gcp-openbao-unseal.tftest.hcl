# Mock-provider tests: no credentials, no API calls. prevent_destroy is checked in tests/openbao-unseal.bats.
mock_provider "google" {}

variables {
  project_id     = "your-project-id"
  project_number = "123456789012"
  alert_email    = "your-alert-address"
}

run "key_ring_and_key_have_their_default_names" {
  command = plan

  assert {
    condition     = google_kms_key_ring.this.name == "openbao" && google_kms_key_ring.this.location == "europe-west1" && google_kms_key_ring.this.project == "your-project-id"
    error_message = "ring openbao in the region"
  }
  assert {
    condition     = google_kms_crypto_key.this.name == "unseal" && google_kms_crypto_key.this.purpose == "ENCRYPT_DECRYPT" && google_kms_crypto_key.this.rotation_period == "7776000s"
    error_message = "key unseal, ENCRYPT_DECRYPT, rotation 7776000s"
  }
  assert {
    condition     = google_kms_crypto_key.this.destroy_scheduled_duration == "2592000s"
    error_message = "a destruction takes effect after 30 days"
  }
  assert {
    condition     = output.key_ring == "openbao" && output.crypto_key == "unseal" && output.location == "europe-west1"
    error_message = "the outputs are names"
  }
}

run "only_the_serviceaccount_openbao_in_the_namespace_openbao_may_encrypt_and_decrypt_and_nothing_else" {
  command = plan

  assert {
    condition = length(google_kms_crypto_key_iam_member.this) == 2 && toset([for b in google_kms_crypto_key_iam_member.this : b.role]) == toset([
      "roles/cloudkms.cryptoKeyEncrypterDecrypter", "roles/cloudkms.viewer",
    ])
    error_message = "exactly two bindings: encrypt/decrypt and view"
  }
  assert {
    condition = alltrue([
      for b in google_kms_crypto_key_iam_member.this :
      b.member == "principal://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/your-project-id.svc.id.goog/subject/ns/openbao/sa/openbao"
    ])
    error_message = "the one Kubernetes ServiceAccount openbao/openbao"
  }
}

run "an_alert_fires_when_a_key_version_is_scheduled_for_destruction_or_disabled" {
  command = plan

  assert {
    condition = alltrue([
      for s in [
        "protoPayload.serviceName=\"cloudkms.googleapis.com\"",
        "\"DestroyCryptoKeyVersion\"", "\"UpdateCryptoKeyVersion\"", "\"SetIamPolicy\"",
        "protoPayload.resourceName=~\"^projects/your-project-id/locations/europe-west1/keyRings/openbao(/cryptoKeys/unseal(/.*)?)?$\"",
      ] : strcontains(google_monitoring_alert_policy.this.conditions[0].condition_matched_log[0].filter, s)
    ])
    error_message = "the filter names the three methods on this key and its ring only"
  }
  assert {
    condition     = google_monitoring_alert_policy.this.alert_strategy[0].notification_rate_limit[0].period == "300s"
    error_message = "a log-match alert needs a notification rate limit"
  }
  assert {
    condition     = strcontains(google_monitoring_alert_policy.this.documentation[0].content, "gcloud kms keys versions restore")
    error_message = "the text says what to do first"
  }
  assert {
    condition     = google_monitoring_notification_channel.this.type == "email" && nonsensitive(google_monitoring_notification_channel.this.labels["email_address"]) == "your-alert-address"
    error_message = "it notifies the given address"
  }
}

run "project_number_must_be_digits" {
  command = plan

  variables {
    project_number = "not-a-number"
  }

  expect_failures = [var.project_number]
}
