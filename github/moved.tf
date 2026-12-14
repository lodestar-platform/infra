# N6.2: each resource below was renamed to this (the only one of its type here). The first plan after the rename
# shows these moves and nothing else. Remove a block once every state that held the old address has been applied.

moved {
  from = github_actions_organization_permissions.org
  to   = github_actions_organization_permissions.this
}

moved {
  from = github_actions_organization_workflow_permissions.org
  to   = github_actions_organization_workflow_permissions.this
}
