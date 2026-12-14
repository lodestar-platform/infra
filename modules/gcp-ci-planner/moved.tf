# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_billing_account_iam_member.viewer
  to   = google_billing_account_iam_member.this
}

moved {
  from = google_iam_workload_identity_pool.ci
  to   = google_iam_workload_identity_pool.this
}

moved {
  from = google_iam_workload_identity_pool_provider.ci
  to   = google_iam_workload_identity_pool_provider.this
}

moved {
  from = google_kms_crypto_key_iam_member.state
  to   = google_kms_crypto_key_iam_member.this
}

moved {
  from = google_project_iam_member.planner
  to   = google_project_iam_member.this
}

moved {
  from = google_project_service.cloudbilling
  to   = google_project_service.this
}

moved {
  from = google_service_account_iam_member.wif_by_id
  to   = google_service_account_iam_member.this
}

moved {
  from = google_service_account.planner
  to   = google_service_account.this
}

moved {
  from = google_storage_bucket_iam_member.state
  to   = google_storage_bucket_iam_member.this
}
