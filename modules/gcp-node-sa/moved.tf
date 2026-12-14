# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_project_iam_member.nodes
  to   = google_project_iam_member.this
}

moved {
  from = google_service_account.nodes
  to   = google_service_account.this
}
