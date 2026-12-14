# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_kms_crypto_key_iam_member.gke_agent
  to   = google_kms_crypto_key_iam_member.this
}

moved {
  from = google_kms_crypto_key.secrets
  to   = google_kms_crypto_key.this
}

moved {
  from = google_kms_key_ring.gke
  to   = google_kms_key_ring.this
}
