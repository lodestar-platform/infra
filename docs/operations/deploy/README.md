# Deploy

How a change reaches the cloud. Read the CI flow first (every change uses it), then its rollout (once, to switch it on),
then the by-hand procedures for state, import and hardening.

| Topic | Sections | When |
| --- | --- | --- |
| [ci-apply-flow.md](ci-apply-flow.md) | CI applies 1 to 5 | every change: how it works, approving, dry runs, the APPLY_MODE states, superseded runs |
| [ci-apply-rollout.md](ci-apply-rollout.md) | CI applies 8 to 10 | once: the bootstrap reminder, the rollout, risks not enforced by IAM |
| [state-import-apply.md](state-import-apply.md) | 11 | by hand: state, import, apply, recovery |
| [first-import.md](first-import.md) | the import runbook, 0 to 6 | once: the first import of the hand-built setup |
| [gke-hardening.md](gke-hardening.md) | 12, the hardening runbook, 0 to 6 | the GKE security baseline and the CI identity |

Where the other halves are: failures and force-unlock are in [debug.md](../debug.md), manual actions in
[operate.md](../operate.md), the applier's roles in [ci-applier-roles.md](../ci-applier-roles.md).

The section numbers keep their original gaps: CI applies 6 and 7 are in [debug.md](../debug.md).
