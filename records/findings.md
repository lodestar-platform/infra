# Findings

## The CI moved to its new secret names and approval environments

The workflows now read only the `GCP_<ROOT>_<ROLE>_<THING>` secrets and variables and the single `APPLY_MODE` variable; the old `TF_*`, `GCP_CI_*`, `APPLY_*` and `APPLY_ENABLED` names are no longer read. The approval environments `infra-apply-apps` and `infra-apply-prod` became `apply-apps` and `apply-prod`, the applier's IAM binding and `github/repositories.tf` follow, and the apps jobs `plan` and `drift` became `plan-apps` and `drift-apps` (display names unchanged, so the ruleset's required checks do not change). Why: NAMING N8.2 and N8.5, class D and E of the naming plan. The live provider id `lodestar-infra-apply-<root>` stays (a Google resource id). The move completes only with the owner's sitting in `docs/ci-identity-runbook.md` section 11: the bootstrap apply, `make github-apply`, the two applier secrets in `apply-apps`, the old names deleted, a drift run. PR #N
