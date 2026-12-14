# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_artifact_registry_repository_iam_member.reader
  to   = google_artifact_registry_repository_iam_member.this
}
