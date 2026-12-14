# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_iam_workload_identity_pool.github
  to   = google_iam_workload_identity_pool.this
}

moved {
  from = google_project_iam_custom_role.connect
  to   = google_project_iam_custom_role.this
}
