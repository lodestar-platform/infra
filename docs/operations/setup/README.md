# Setup

What is built once, to bring the platform up from nothing. Read the topics in this order; each one ends with the state
you should see before you go on.

| Step | Topic | Sections | Ends with |
| --- | --- | --- | --- |
| 1 | [workstation.md](workstation.md) | 1 | tools installed, `gcloud` and `gh` logged in |
| 2 | [gcp-foundation.md](gcp-foundation.md) | 2, 3, 4 | the project, the network and the node service account exist |
| 3 | [gke-cluster.md](gke-cluster.md) | 5 | the cluster is running |
| 4 | [github-identity.md](github-identity.md) | 6 | the GitHub identity and Workload Identity Federation work |
| 5 | [cluster-bootstrap-and-secrets.md](cluster-bootstrap-and-secrets.md) | 7, 8 | the cluster is bootstrapped and its secrets are in place |
| 6 | [github-apply-token.md](github-apply-token.md) | the token for `make github-apply` | you can make and use the one-day token |
| 7 | [github-settings-and-export.md](github-settings-and-export.md) | 9, 10 | the repository settings are applied and the live config is exported |
| 8 | [ci-identity.md](ci-identity.md) | the CI identity runbook, 0 to 11 | PR plans and weekly drift run in CI |
| 9 | [production-project-and-state.md](production-project-and-state.md) | the production runbook, 0 to 2 | the production project and its state bucket exist |
| 10 | [production-envs-prod.md](production-envs-prod.md) | the production runbook, 3 to 5 | `envs/prod` applied, the planner secrets set, the cluster reachable |
| 11 | [production-add-ons-and-checks.md](production-add-ons-and-checks.md) | the production runbook, 6, 7 | the add-ons run and the checks pass |
| 12 | [production-secrets-and-variables.md](production-secrets-and-variables.md) | the production runbook, 8, 9 | the secret values and the template variables are set |
| 13 | [openbao-unseal-key.md](openbao-unseal-key.md) | the OpenBao unseal key, 1 to 5 | the unseal key and its alert exist |
| 14 | [openbao-alerts.md](openbao-alerts.md) | the OpenBao alerts, 1 to 5 | OpenBao on the cluster is watched |
| 15 | [platform-backups.md](platform-backups.md) | the platform backups, 1 to 6 | the two backup buckets and their identities exist |
| 16 | [platform-alerts.md](platform-alerts.md) | the platform alerts, 1 to 6 | the platform on the cluster is watched |

Before you start: the legend, the conventions and the env files are in [the operations README](../README.md#0-how-to-use-this-runbook).

Next: [Deploy](../deploy/README.md).
