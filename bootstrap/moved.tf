# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = google_project_service.apis
  to   = google_project_service.this
}

moved {
  from = google_secret_manager_secret.github_app
  to   = google_secret_manager_secret.this
}

moved {
  from = google_secret_manager_secret_iam_member.github_app_planner
  to   = google_secret_manager_secret_iam_member.this
}
