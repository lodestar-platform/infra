# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_kms_crypto_key.state
  to   = google_kms_crypto_key.this
}

moved {
  from = google_kms_key_ring.state
  to   = google_kms_key_ring.this
}

moved {
  from = google_storage_bucket_iam_member.admins
  to   = google_storage_bucket_iam_member.this
}

moved {
  from = google_storage_bucket.state
  to   = google_storage_bucket.this
}
